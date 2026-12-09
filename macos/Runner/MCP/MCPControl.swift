import AppKit
import ApplicationServices
import Carbon

@MainActor
final class MCPControl {
    static let shared = MCPControl()

    private struct Target {
        let app: NSRunningApplication
        let appName: String
        let element: AXUIElement?
        var point: CGPoint?
        let displayIndex: Int?
        var window: MCPAccessibility.Window?
        var axWindow: AXUIElement?

        var pid: pid_t { app.processIdentifier }
        @MainActor var accessibilityWindow: AXUIElement? {
            axWindow ?? (window == nil ? MCPAccessibility.currentWindow(AXUIElementCreateApplication(pid)) : nil)
        }
    }

    private typealias DragSample = (point: CGPoint, target: Target)
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? = {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), AppConstants.mcpWindowLocationSymbol).map {
            unsafeBitCast($0, to: SetWindowLocation.self)
        }
    }()

    private var session: (mode: MCPControlMode, startedAt: Date)?
    private var lastActionAt = Date.distantPast
    private var lastUserInputAt = Date.distantPast
    private var approved: Set<String> = []
    private var requestMode: MCPControlMode?
    private var inputMonitor: Any?
    private var sessionTimer: Timer?
    private var borders: [NSWindow] = []

    private var preview: MCPPreview?
    var indicatorWindowIDs: [CGWindowID] { borders.map { CGWindowID($0.windowNumber) } + (preview?.windowIDs ?? []) }

    func perform(_ request: MCPToolRequest) async -> MCPToolReply {
        let mode = AppPreferencesSnapshot.current.mcpControlMode
        guard mode != .off else {
            endSession()
            return .failed(message: AppConstants.mcpDisabledMessage)
        }
        guard requestMode == nil else { return .failed(message: AppConstants.mcpControlBusyMessage) }
        switch request {
        case .openApp, .quitApp: break
        default:
            guard AXIsProcessTrusted() else { return .failed(message: AppConstants.mcpAccessibilityPermissionMessage) }
        }
        if let session, session.mode != mode { endSession() }
        requestMode = mode
        userInterrupted = false
        defer { requestMode = nil }
        do throws(MCPFailure) {
            try checkAction()
            let result: (message: String, image: MCPImageTarget, screenshot: Bool)
            switch request {
            case .openApp(let app, let background, let screenshot):
                result = (try await openApp(app, background: background), .display(0), screenshot)
            case .quitApp(let app, let screenshot):
                result = (try await quitApp(app), .display(0), screenshot)
            case .click(let target, let button, let count, let screenshot):
                let found = try await act(on: target, action: "click") { [self] found in
                    try await click(found, button: button, count: count)
                }.get()
                result = (found.message, target.image ?? .display(found.target.displayIndex ?? 0), screenshot)
            case .typeText(let text, let target, let screenshot):
                let found = try await act(on: target, action: "type_text") { [self] found in
                    try await type(text, into: found)
                }.get()
                result = (found.message, target?.image ?? .display(found.target.displayIndex ?? 0), screenshot)
            case .pressKey(let keys, let app, let target, let screenshot):
                let found = try await pressKeys(keys, app: app, location: target).get()
                result = (found.message, target?.image ?? .display(found.target.displayIndex ?? 0), screenshot)
            case .scroll(let target, let direction, let amount, let screenshot):
                let found = try await act(on: target, action: "scroll") { [self] found in
                    try await scroll(found, direction: direction, amount: amount)
                }.get()
                result = (found.message, target.image ?? .display(found.target.displayIndex ?? 0), screenshot)
            case .drag(let image, let reference, let strokes, let delay, let screenshot):
                let found = try await drag(strokes, image: image, reference: reference, stepDelayMs: delay,
                                           displays: MCPToolRunner.displays()).get()
                result = (found.message, image, screenshot)
            default:
                preconditionFailure("MCPControl 只执行操作类请求")
            }
            try checkAction()
            lastActionAt = Date()
            guard result.screenshot else { return .done(message: result.message, png: nil) }
            try? await Task.sleep(for: .seconds(AppConstants.controlSettleDelay))
            try checkAction()
            let png = await screenshot(result.image)
            try checkAction()
            return .done(message: png == nil ? result.message + " " + AppConstants.mcpScreenshotUnavailableMessage : result.message, png: png)
        } catch {
            return .failed(message: error.message)
        }
    }

    private func act(
        on target: MCPPointTarget?, action: String,
        body: (Target) async throws -> String
    ) async -> Result<(message: String, target: Target), MCPFailure> {
        let found: Target
        switch resolve(target, displays: MCPToolRunner.displays()) {
        case .success(let value): found = value
        case .failure(let failure): return .failure(failure)
        }
        do {
            try await admit(found)
            try checkAction()
            previewTarget(found)
            try validateWindow(found)
            defer { log(action: action, app: found.app, target: target) }
            let message = try await body(found)
            return .success((message, found))
        } catch let failure as MCPFailure {
            return .failure(failure)
        } catch is CancellationError {
            return .failure(MCPFailure(AppConstants.mcpCancelledMessage))
        } catch {
            return .failure(MCPFailure(AppConstants.mcpInterruptedMessage))
        }
    }

    private func resolve(_ target: MCPPointTarget?, displays: [MCPToolRunner.Display]) -> Result<Target, MCPFailure> {
        switch target {
        case .none:
            guard let app = NSWorkspace.shared.frontmostApplication else {
                return .failure(MCPFailure(AppConstants.mcpAppNotRunningMessage("frontmost")))
            }
            let focused = AXAttribute.element(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute)
            return MCPAccessibility.allowed(app).map {
                Target(app: app, appName: $0, element: focused, point: nil, displayIndex: nil,
                       axWindow: MCPAccessibility.currentWindow(AXUIElementCreateApplication(app.processIdentifier)))
            }
        case .ref(let ref):
            return MCPAccessibility.resolve(ref).flatMap { found in
                guard let app = NSRunningApplication(processIdentifier: found.pid) else {
                    return .failure(MCPFailure(AppConstants.mcpStaleRefMessage(ref)))
                }
                let frame = AXWalk.frame(found.element)
                let center = frame.map { CGPoint(x: $0.midX, y: $0.midY) }
                let index = frame.flatMap { MCPToolRunner.standardRect($0, displays: displays)?.displayIndex }
                return MCPAccessibility.allowed(app).map {
                    let axWindow = MCPAccessibility.containingWindow(found.element)
                    return Target(app: app, appName: $0, element: found.element, point: center, displayIndex: index,
                                  window: axWindow.flatMap { MCPAccessibility.Window.containing($0, pid: found.pid) }, axWindow: axWindow)
                }
            }
        case .point(.display(let index), let x, let y, let reference):
            guard displays.indices.contains(index) else {
                return .failure(MCPFailure(AppConstants.mcpDisplayOutOfRangeMessage(index: index, count: displays.count)))
            }
            guard let point = MCPToolRunner.globalPoint(x: x, y: y, reference: reference, display: displays[index]) else {
                let size = reference == .standard
                    ? (displays[index].info.standardWidth, displays[index].info.standardHeight)
                    : (displays[index].info.lowWidth, displays[index].info.lowHeight)
                return .failure(MCPFailure(AppConstants.mcpRectangleOutOfRangeMessage(
                    reference: reference.rawValue, display: index, width: size.0, height: size.1
                )))
            }
            return windowTarget(id: CGWindowID(exactly: Self.windowNumber(at: point)) ?? 0, point: point, displays: displays)
        case .point(.window(let id), let x, let y, let reference):
            return windowTarget(id: id, point: nil, displays: displays).flatMap { target in
                do throws(MCPFailure) {
                    var target = target
                    guard let window = target.window else { throw MCPFailure(AppConstants.mcpWindowNotFoundMessage(windowID: id)) }
                    let size = MCPToolRunner.windowPixelSize(bounds: window.bounds, displays: displays, detail: reference)
                    target.point = try Self.windowPoint(MCPDragPoint(x: Double(x), y: Double(y)), window: window, size: size)
                    return .success(target)
                } catch { return .failure(error) }
            }
        }
    }

    private func windowTarget(id: CGWindowID, point: CGPoint?, displays: [MCPToolRunner.Display]) -> Result<Target, MCPFailure> {
        guard let window = MCPAccessibility.Window.lookup(id), let app = NSRunningApplication(processIdentifier: window.pid) else {
            return .failure(MCPFailure(id == 0 ? AppConstants.mcpNoWindowAtPointMessage : AppConstants.mcpWindowNotFoundMessage(windowID: id)))
        }
        return MCPAccessibility.allowed(app).map { name in
            return Target(app: app, appName: name, element: nil, point: point,
                          displayIndex: MCPToolRunner.standardRect(window.bounds, displays: displays)?.displayIndex,
                          window: window, axWindow: window.axElement(in: MCPAccessibility.appWindows(pid: window.pid)))
        }
    }

    private static func windowPoint(_ sample: MCPDragPoint, window: MCPAccessibility.Window, size: CGSize) throws(MCPFailure) -> CGPoint {
        guard let point = MCPToolRunner.globalPoint(x: sample.x, y: sample.y, imageSize: size, bounds: window.bounds) else {
            throw MCPFailure(AppConstants.mcpWindowPointMessage(id: window.id, x: sample.x, y: sample.y, size: size))
        }
        return point
    }

    private static func windowNumber(at point: CGPoint) -> Int {
        guard let primary = NSScreen.screens.first else { return 0 }
        let location = NSPoint(x: point.x, y: primary.frame.maxY - point.y)
        let indicators = Set(shared.indicatorWindowIDs)
        var number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0)
        while number > 0, indicators.contains(CGWindowID(number)) {
            number = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: number)
        }
        return number
    }

    static func visibleWindow(at point: CGPoint) -> MCPAccessibility.Window? {
        CGWindowID(exactly: windowNumber(at: point)).flatMap(MCPAccessibility.Window.lookup)
    }

    private func openApp(_ requested: String, background: Bool) async throws(MCPFailure) -> String {
        let target = try MCPAccessibility.resolveAppTarget(requested).get()
        let detail = background ? "打开应用（后台）：\(target.name)" : "打开应用：\(target.name)"
        try await admit(appName: target.name, key: approvalKey(target), detail: detail)
        if !background, target.running?.isActive != true { try await waitForUserIdle() }
        try checkAction()
        guard !MCPAccessibility.isBlockedBundleID(target.bundleID) else {
            throw MCPFailure(AppConstants.mcpBlockedAppMessage(target.name))
        }

        let action = background ? "open_background" : "open"
        let previewStatus = background ? "打开应用 · 后台请求" : "打开应用 · 前台打开"
        if let app = target.running, !app.isTerminated {
            _ = try MCPAccessibility.allowed(app).get()
            guard app.activationPolicy == .regular else { throw MCPFailure(AppConstants.mcpAppNotRegularMessage(target.name)) }
            if !background {
                if app.isHidden { _ = app.unhide() }
                try await makeFrontmost(app)
            }
            showAppPreview(app, name: target.name, action: previewStatus)
            log(action: action, app: app, location: "")
            return background ? "\(target.name) is already running in background." : "Activated \(target.name)."
        }

        guard let url = target.url, let bundle = Bundle(url: url), bundle.bundleIdentifier == target.bundleID else {
            throw MCPFailure(AppConstants.mcpAppNotFoundMessage(requested))
        }
        guard MCPAccessibility.isRegularBundle(at: url) else {
            throw MCPFailure(AppConstants.mcpAppNotRegularMessage(target.name))
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !background
        monitoringUserInput = !background
        defer { monitoringUserInput = false }
        let app: NSRunningApplication
        do {
            app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            try checkAction()
            throw MCPFailure(AppConstants.mcpAppOpenFailedMessage(target.name, reason: error.localizedDescription))
        }
        log(action: action, app: app, location: "")
        try checkAction()
        showAppPreview(app, name: target.name, action: previewStatus)
        return background ? "Opened \(target.name) in background." : "Opened \(target.name)."
    }

    private func quitApp(_ requested: String) async throws(MCPFailure) -> String {
        let target = try MCPAccessibility.resolveAppTarget(requested).get()
        guard !MCPAccessibility.isQuitBlocked(bundleID: target.bundleID) else {
            throw MCPFailure(AppConstants.mcpAppQuitBlockedMessage(target.name))
        }
        guard let app = target.running else { throw MCPFailure(AppConstants.mcpAppNotRunningMessage(requested)) }
        try await admit(appName: target.name, key: approvalKey(target), detail: "优雅退出应用：\(target.name)")
        try checkAction()
        _ = try MCPAccessibility.allowed(app).get()
        guard !MCPAccessibility.isQuitBlocked(bundleID: app.bundleIdentifier) else {
            throw MCPFailure(AppConstants.mcpAppQuitBlockedMessage(target.name))
        }
        guard app.activationPolicy == .regular else { throw MCPFailure(AppConstants.mcpAppNotRegularMessage(target.name)) }
        guard !app.isTerminated else { throw MCPFailure(AppConstants.mcpAppNotRunningMessage(requested)) }
        showAppPreview(app, name: target.name, action: "退出应用 · 后台请求")
        guard app.terminate() else {
            log(action: "quit_pending", app: app, location: "")
            throw MCPFailure(AppConstants.mcpAppQuitTimeoutMessage(target.name))
        }
        defer { log(action: app.isTerminated ? "quit" : "quit_pending", app: app, location: "") }
        let deadline = ContinuousClock.now + .seconds(AppConstants.controlQuitTimeout)
        while !app.isTerminated {
            try checkAction()
            let now = ContinuousClock.now
            guard now < deadline else { throw MCPFailure(AppConstants.mcpAppQuitTimeoutMessage(target.name)) }
            try? await Task.sleep(until: min(deadline, now + AppConstants.controlQuitPollInterval), clock: .continuous)
        }
        try checkAction()
        return "Quit \(target.name)."
    }

    private func showAppPreview(_ app: NSRunningApplication, name: String, action: String) {
        let target = Target(app: app, appName: name, element: nil, point: nil, displayIndex: nil)
        previewTarget(target, action: action)
    }

    private func approvalKey(_ target: MCPAccessibility.AppResolution) -> String {
        if let bundleID = target.bundleID { return bundleID.lowercased() }
        if let app = target.running { return "pid \(app.processIdentifier)" }
        return target.url?.path ?? target.name
    }

    private func admit(_ target: Target) async throws(MCPFailure) {
        let key = target.app.bundleIdentifier?.lowercased() ?? "pid \(target.app.processIdentifier)"
        try await admit(appName: target.appName, key: key, detail: description(of: target), near: target.point)
        _ = try MCPAccessibility.allowed(target.app).get()
    }

    private func admit(appName: String, key: String, detail: String, near point: CGPoint? = nil) async throws(MCPFailure) {
        try checkAction()
        guard let requestMode else { throw MCPFailure(AppConstants.mcpInterruptedMessage) }
        beginSessionIfNeeded(mode: requestMode)
        if requestMode == .full || approved.contains(key) { return }
        let allowed = await MCPControlApproval.ask(appName: appName, detail: detail, near: point)
        try checkAction()
        guard allowed else { throw MCPFailure(AppConstants.mcpDeniedMessage(appName)) }
        approved.insert(key)
    }

    private func previewTarget(_ target: Target, action: String? = nil) {
        if preview == nil { preview = MCPPreview() }
        preview?.select(app: target.app, window: target.accessibilityWindow, number: target.window?.id, action: action)
    }

    private func validateWindow(_ target: Target, menu: Bool = false) throws(MCPFailure) {
        if !menu, let window = target.accessibilityWindow, AXAttribute.value(window, kAXMinimizedAttribute) as? Bool == true {
            throw MCPFailure(AppConstants.mcpWindowMinimizedMessage)
        }
        if let expected = target.window {
            guard let current = MCPAccessibility.Window.lookup(expected.id), current.pid == target.pid,
                  current.bounds == expected.bounds else { throw MCPFailure(AppConstants.mcpWindowChangedMessage) }
        }
    }

    private func description(of target: Target) -> String {
        if let element = target.element {
            let role = AXAttribute.string(element, kAXRoleAttribute).map(AXWalk.normalizedRole) ?? "element"
            let name = AXAttribute.string(element, kAXTitleAttribute) ?? AXAttribute.string(element, kAXDescriptionAttribute) ?? ""
            return name.isEmpty ? role : "\(role)「\(name)」"
        }
        guard let point = target.point else { return "焦点元素" }
        return "坐标 (\(Int(point.x)), \(Int(point.y)))"
    }

    private func click(_ target: Target, button: MCPMouseButton, count: Int) async throws -> String {
        let route = try await performClick(target, button: button, count: count)
        return "Clicked \(description(of: target)) in \(target.appName) via \(route.rawValue)."
    }

    private func hit(at point: CGPoint, target: Target, retryDeadline: inout ContinuousClock.Instant?) async throws -> (element: AXUIElement?, region: MCPHitRegion) {
        while true {
            let hit = MCPAccessibility.hit(at: point, pid: target.pid, window: target.axWindow, number: target.window?.id)
            guard hit.region.needsRetry else { return hit }
            let deadline = retryDeadline ?? (.now + AppConstants.controlWebTreeWait)
            retryDeadline = deadline
            guard ContinuousClock.now < deadline else { return hit }
            try await Task.sleep(until: min(deadline, .now + AppConstants.controlWebTreePoll), clock: .continuous)
            try checkAction()
            _ = try MCPAccessibility.allowed(target.app).get()
            try validateWindow(target)
        }
    }

    private func performClick(_ target: Target, button: MCPMouseButton, count: Int) async throws -> MCPInputRoute {
        var deadline: ContinuousClock.Instant?
        let hit: (element: AXUIElement?, region: MCPHitRegion)
        if let point = target.point {
            hit = try await self.hit(at: point, target: target, retryDeadline: &deadline)
        } else {
            hit = (nil, .native)
        }
        let element = target.element ?? hit.element
        if let element { try checkMenuItem(element) }
        let canPress = count == 1 && element != nil && (hit.region.usesWebInput || target.element != nil)
        var route = MCPInputRoute.click(canPress: canPress, region: hit.region, supportsWindow: Self.setWindowLocation != nil)
        if route == .accessibility, let element {
            let action = button == .left ? kAXPressAction : kAXShowMenuAction
            let result = AXUIElementPerformAction(element, action as CFString)
            if result != .success {
                guard result == .actionUnsupported || result == .notImplemented else { throw MCPFailure(AppConstants.mcpEventFailedMessage) }
                route = .click(canPress: false, region: hit.region, supportsWindow: Self.setWindowLocation != nil)
            }
        }
        if route != .accessibility {
            guard let point = target.point, let window = target.window else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
            if route == .foreground {
                try await borrowForeground(of: target) {
                    try self.requireVisible(window, at: point)
                    try self.postClick(at: point, window: nil, button: button, count: count)
                }
            } else {
                try postClick(at: point, window: window, button: button, count: count)
            }
        }
        preview?.status = "点击 · \(route.label)"
        if let point = target.point { preview?.mark([[point]]) }
        return route
    }

    private func type(_ text: String, into target: Target) async throws -> String {
        var element = target.element
        var focusRoute: MCPInputRoute?
        if element == nil, target.point != nil {
            focusRoute = try await performClick(target, button: .left, count: 1)
            try await Task.sleep(for: .seconds(AppConstants.controlSettleDelay))
            try checkAction()
            _ = try MCPAccessibility.allowed(target.app).get()
            element = AXAttribute.element(AXUIElementCreateApplication(target.pid), kAXFocusedUIElementAttribute)
        }
        let focus = focusRoute.map { " (click via \($0.rawValue))" } ?? ""
        if let element {
            if target.element != nil {
                AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            } else {
                try requireKeyboardFocus(target)
            }
            if AXAttribute.string(element, kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
               let before = AXAttribute.string(element, kAXValueAttribute),
               let selection = AXAttribute.value(element, kAXSelectedTextRangeAttribute),
               CFGetTypeID(selection) == AXValueGetTypeID() {
                var range = CFRange()
                if AXValueGetValue(selection as! AXValue, .cfRange, &range),
                   let expected = Self.replacementValue(before, range: range, text: text),
                   AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success,
                   AXAttribute.string(element, kAXValueAttribute) == expected {
                    preview?.status = "输入文字 · 无障碍"
                    return "Typed \(text.count) characters into \(target.appName) via accessibility\(focus)."
                }
            }
        }
        try requireKeyboardFocus(target)
        try await deliver(Self.unicodeEvents(text), to: target.app)
        preview?.status = "输入文字 · 进程投递"
        return "Typed \(text.count) characters into \(target.appName) via process delivery\(focus)."
    }

    private func requireKeyboardFocus(_ target: Target) throws(MCPFailure) {
        guard target.element != nil || target.axWindow != nil || target.window != nil else { return }
        let app = AXUIElementCreateApplication(target.pid)
        let focused = AXAttribute.element(app, kAXFocusedUIElementAttribute)
        if let element = target.element, focused != element {
            throw MCPFailure(AppConstants.mcpFocusMismatchMessage)
        }
        let focusedWindow = focused.flatMap(MCPAccessibility.containingWindow) ?? AXAttribute.element(app, kAXFocusedWindowAttribute)
        if let window = target.axWindow {
            guard focusedWindow == window else { throw MCPFailure(AppConstants.mcpFocusMismatchMessage) }
        } else if let window = target.window {
            guard let focusedWindow, MCPAccessibility.Window.containing(focusedWindow, pid: target.pid)?.id == window.id else {
                throw MCPFailure(AppConstants.mcpFocusMismatchMessage)
            }
        }
    }

    static func replacementValue(_ before: String, range: CFRange, text: String) -> String? {
        let source = before as NSString
        guard range.location >= 0, range.location <= source.length, range.length >= 0,
              range.length <= source.length - range.location else { return nil }
        return source.replacingCharacters(in: NSRange(location: range.location, length: range.length), with: text)
    }

    private func pressKeys(_ keys: String, app name: String?, location: MCPPointTarget?) async -> Result<(message: String, target: Target), MCPFailure> {
        guard let combo = MCPKeyCombo(keys) else { return .failure(MCPFailure(AppConstants.mcpInvalidKeysMessage(keys))) }
        guard !combo.isForbidden else { return .failure(MCPFailure(AppConstants.mcpForbiddenKeysMessage(keys))) }
        do {
            let target: Target
            if let location {
                target = try resolve(location, displays: MCPToolRunner.displays()).get()
            } else {
                let root = try MCPAccessibility.resolveRoot(name.map(MCPAppTarget.app) ?? .frontmost).get()
                guard let app = NSRunningApplication(processIdentifier: root.pid) else {
                    throw MCPFailure(AppConstants.mcpAppNotRunningMessage(name ?? "frontmost"))
                }
                target = Target(app: app, appName: root.appName, element: nil, point: nil, displayIndex: nil)
            }
            try await admit(target)
            previewTarget(target)
            let item = combo.flags.contains(.maskCommand) ? try await menuItem(matching: combo, pid: target.pid) : nil
            let route = MCPInputRoute.key(command: combo.flags.contains(.maskCommand), matchingMenu: item != nil)
            try checkAction()
            _ = try MCPAccessibility.allowed(target.app).get()
            try validateWindow(target, menu: route == .menu)
            defer { log(action: "press_key", app: target.app, target: location) }
            if let item {
                try checkMenuItem(item)
                guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else {
                    throw MCPFailure(AppConstants.mcpMenuFailedMessage)
                }
            } else if route == .foreground {
                try await borrowForeground(of: target) {
                    try self.checkAction()
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
                        throw MCPFailure(AppConstants.mcpActivationFailure(app: target.appName, result: .success))
                    }
                    try self.requireKeyboardFocus(target)
                    for event in combo.events() { Self.post(event) }
                }
            } else {
                try requireKeyboardFocus(target)
                try await deliver(combo.events(), to: target.app)
            }
            preview?.status = "按键 · \(route.label)"
            return .success(("Pressed \(keys) in \(target.appName) via \(route.rawValue).", target))
        } catch let failure as MCPFailure {
            return .failure(failure)
        } catch is CancellationError {
            return .failure(MCPFailure(AppConstants.mcpCancelledMessage))
        } catch {
            return .failure(MCPFailure(AppConstants.mcpInterruptedMessage))
        }
    }

    private func menuItem(matching combo: MCPKeyCombo, pid: pid_t) async throws -> AXUIElement? {
        guard let bar = AXAttribute.element(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) else { return nil }
        var nodes = [bar]
        var seen = Set<AXUIElement>()
        while let node = nodes.popLast() {
            guard seen.insert(node).inserted else { continue }
            if AXAttribute.string(node, kAXRoleAttribute) == kAXMenuItemRole, MCPMenuShortcut(node).matches(combo) {
                return node
            }
            nodes.append(contentsOf: AXAttribute.elements(node, kAXChildrenAttribute).reversed())
            await Task.yield()
            try checkAction()
        }
        return nil
    }

    private func checkMenuItem(_ element: AXUIElement) throws(MCPFailure) {
        guard AXAttribute.string(element, kAXRoleAttribute) == kAXMenuItemRole else { return }
        if let forbidden = MCPMenuShortcut(element).forbiddenKeys {
            throw MCPFailure(AppConstants.mcpForbiddenKeysMessage(forbidden))
        }
        if AXAttribute.value(element, kAXEnabledAttribute) as? Bool == false {
            throw MCPFailure(AppConstants.mcpMenuDisabledMessage)
        }
    }

    private func scroll(_ target: Target, direction: MCPScrollDirection, amount: Int) async throws -> String {
        guard let point = target.point else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
        let lines = Int32(amount)
        let (vertical, horizontal): (Int32, Int32) = switch direction {
        case .up: (lines, 0)
        case .down: (-lines, 0)
        case .left: (0, lines)
        case .right: (0, -lines)
        }
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0) else {
            throw MCPFailure(AppConstants.mcpInterruptedMessage)
        }
        guard let window = target.window else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
        let route = MCPInputRoute.mouse(supportsWindow: Self.setWindowLocation != nil)
        if route == .process {
            event.setIntegerValueField(AppConstants.mcpScrollWindowField, value: Int64(window.id))
            Self.post(event, at: point, window: window)
        } else {
            try await borrowForeground(of: target) {
                try self.requireVisible(window, at: point)
                Self.post(Self.mouseEvent(.mouseMoved, at: point, button: .left))
                Self.post(event, at: point, window: nil)
            }
        }
        preview?.status = "滚动 · \(route.label)"
        return "Scrolled \(direction.rawValue) \(amount) lines in \(target.appName) via \(route.rawValue)."
    }

    private func drag(
        _ strokes: [[MCPDragPoint]], image: MCPImageTarget, reference: MCPDetail, stepDelayMs: Int, displays: [MCPToolRunner.Display]
    ) async -> Result<(message: String, target: Target), MCPFailure> {
        var targets: [CGWindowID: Target] = [:]
        var applications = Set<pid_t>()
        var orderedTargets: [Target] = []
        var mapped: [[DragSample]] = []
        var web = false
        var retryDeadline: ContinuousClock.Instant?
        do {
            let fixed: Target?
            let project: (MCPDragPoint) throws -> CGPoint
            switch image {
            case .window(let id):
                let target = try windowTarget(id: id, point: nil, displays: displays).get()
                guard let window = target.window else { throw MCPFailure(AppConstants.mcpWindowNotFoundMessage(windowID: id)) }
                let size = MCPToolRunner.windowPixelSize(bounds: window.bounds, displays: displays, detail: reference)
                project = { try Self.windowPoint($0, window: window, size: size) }
                fixed = target
            case .display(let index):
                guard displays.indices.contains(index) else {
                    throw MCPFailure(AppConstants.mcpDisplayOutOfRangeMessage(index: index, count: displays.count))
                }
                project = { try Self.dragPoint($0, reference: reference, display: displays[index]) }
                fixed = nil
            }
            for (index, stroke) in strokes.enumerated() {
                guard stroke.count >= 2 else { throw MCPFailure(AppConstants.mcpDragMissingSegmentMessage(stroke: index + 1)) }
                var points: [DragSample] = []
                for sample in stroke {
                    let point = try project(sample)
                    let id = fixed?.window?.id ?? CGWindowID(exactly: Self.windowNumber(at: point)) ?? 0
                    let target: Target
                    if let cached = targets[id] {
                        target = cached
                    } else {
                        var found = try fixed ?? windowTarget(id: id, point: point, displays: displays).get()
                        found.point = point
                        targets[id] = found
                        target = found
                        if applications.insert(target.pid).inserted { orderedTargets.append(target) }
                    }
                    if !web {
                        web = try await hit(at: point, target: target, retryDeadline: &retryDeadline).region.usesWebInput
                    }
                    points.append((point, target))
                    await Task.yield()
                    try checkAction()
                }
                mapped.append(points)
            }
            guard let first = mapped.first?.first?.target, let lastStroke = mapped.last, let landing = lastStroke.last else {
                throw MCPFailure(AppConstants.mcpDragStartMessage(at: 0))
            }
            for target in orderedTargets { try await admit(target) }
            try checkAction()
            let route = MCPInputRoute.drag(web: web, crossApplication: applications.count > 1, supportsWindow: Self.setWindowLocation != nil)
            let finalTarget = route == .foreground ? landing.target : lastStroke[0].target
            previewTarget(finalTarget, action: "拖拽 · \(route.label)")
            let location = "\(image) \(strokes[0][0]) \(reference.rawValue) via \(route.rawValue)"
            defer {
                for target in orderedTargets { log(action: "drag", app: target.app, location: location) }
            }
            let execute = {
                try await self.draw(mapped, stepDelayMs: stepDelayMs, route: route, previewID: finalTarget.window?.id)
            }
            if route == .foreground {
                try await borrowForeground(of: first, execute)
            } else {
                try await execute()
            }
            try checkAction()
            preview?.mark(mapped.map { $0.filter { $0.target.window?.id == finalTarget.window?.id }.map(\.point) })
            return .success(("Dragged in \(orderedTargets.map(\.appName).joined(separator: ", ")) via \(route.rawValue).", first))
        } catch let failure as MCPFailure {
            return .failure(failure)
        } catch is CancellationError {
            return .failure(MCPFailure(AppConstants.mcpCancelledMessage))
        } catch {
            return .failure(MCPFailure(AppConstants.mcpInterruptedMessage))
        }
    }

    static func dragPoint(_ sample: MCPDragPoint, reference: MCPDetail, display: MCPToolRunner.Display) throws(MCPFailure) -> CGPoint {
        guard let point = MCPToolRunner.globalPoint(x: sample.x, y: sample.y, reference: reference, display: display) else {
            let info = display.info
            throw MCPFailure(AppConstants.mcpDragOutOfRangeMessage(
                x: sample.x, y: sample.y, reference: reference, display: info.displayIndex,
                width: reference == .standard ? info.standardWidth : info.lowWidth,
                height: reference == .standard ? info.standardHeight : info.lowHeight
            ))
        }
        return point
    }

    private func draw(_ strokes: [[DragSample]], stepDelayMs: Int, route: MCPInputRoute, previewID: CGWindowID?) async throws {
        func validate(_ sample: DragSample) throws(MCPFailure) {
            try checkAction()
            _ = try MCPAccessibility.allowed(sample.target.app).get()
            guard !sample.target.app.isTerminated, let expected = sample.target.window else {
                throw MCPFailure(AppConstants.mcpWindowChangedMessage)
            }
            if route == .foreground { try requireVisible(expected, at: sample.point) }
        }

        for (index, stroke) in strokes.enumerated() {
            let target = stroke[0].target
            let window = route == .process ? target.window : nil
            do throws(MCPFailure) {
                if index > 0 { try? await Task.sleep(for: .milliseconds(AppConstants.mcpDragStrokePauseMs)) }
                let start = stroke[0].point
                try validate(stroke[0])
                try validateWindow(target)
                guard let down = Self.mouseEvent(.leftMouseDown, at: start, button: .left, window: window),
                      let up = Self.mouseEvent(.leftMouseUp, at: start, button: .left, window: window) else {
                    throw MCPFailure(AppConstants.mcpEventFailedMessage)
                }
                if route == .foreground { Self.post(Self.mouseEvent(.mouseMoved, at: start, button: .left)) }
                Self.post(down, at: start, window: window)
                if let window, window.id == previewID { preview?.mark([[start]]) }
                var lastPoint = start
                defer {
                    let release = route == .foreground && inputInterrupted ? CaptureGeometry.cgPoint(fromAppKitPoint: NSEvent.mouseLocation) : lastPoint
                    Self.post(up, at: release, window: window)
                }
                for sample in stroke.dropFirst() {
                    if stepDelayMs > 0 {
                        try? await Task.sleep(for: .milliseconds(stepDelayMs))
                    } else {
                        await Task.yield()
                    }
                    try validate(sample)
                    let point = sample.point
                    guard let event = Self.mouseEvent(.leftMouseDragged, at: point, button: .left, window: window) else {
                        throw MCPFailure(AppConstants.mcpEventFailedMessage)
                    }
                    Self.post(event, at: point, window: window)
                    lastPoint = point
                }
            } catch {
                throw MCPFailure(AppConstants.mcpDragFailureMessage(error.message, completed: index, total: strokes.count))
            }
        }
    }

    private var userInterrupted = false
    private var monitoringUserInput = false
    private var inputInterrupted: Bool { userInterrupted || Task.isCancelled }

    private func checkAction() throws(MCPFailure) {
        guard !Task.isCancelled else { throw MCPFailure(AppConstants.mcpCancelledMessage) }
        let mode = AppPreferencesSnapshot.current.mcpControlMode
        guard mode == requestMode else {
            endSession()
            throw MCPFailure(mode == .off ? AppConstants.mcpDisabledMessage : AppConstants.mcpInterruptedMessage)
        }
        guard !userInterrupted else { throw MCPFailure(AppConstants.mcpInterruptedMessage) }
    }

    private func borrowForeground(of target: Target, _ body: () async throws -> Void) async throws {
        try await waitForUserIdle()
        let app = target.app
        _ = try MCPAccessibility.allowed(app).get()
        try validateWindow(target)
        let previous = NSWorkspace.shared.frontmostApplication
        let original = CGEvent(source: nil)?.location
        monitoringUserInput = true
        preview?.setBorrowed(true)
        borders = NSScreen.screens.map(MCPControlBorder.window)
        borders.forEach { $0.orderFrontRegardless() }
        defer {
            monitoringUserInput = false
            borders.forEach { $0.orderOut(nil) }
            borders = []
            preview?.setBorrowed(false)
        }
        var actionError: Error?
        do {
            try await makeFrontmost(app)
            try checkAction()
            _ = try MCPAccessibility.allowed(app).get()
            if let point = target.point, let number = target.window?.id, let window = target.axWindow,
               Self.windowNumber(at: point) != Int(number) {
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            try await body()
            try checkAction()
        } catch {
            actionError = error
        }
        if !inputInterrupted {
            if let original { Self.post(Self.mouseEvent(.mouseMoved, at: original, button: .left)) }
            if let previous, previous.processIdentifier != app.processIdentifier,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                try await makeFrontmost(previous)
            }
        }
        if let actionError { throw actionError }
    }

    private func makeFrontmost(_ app: NSRunningApplication) async throws(MCPFailure) {
        try checkAction()
        let pid = app.processIdentifier
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != pid else { return }
        let result = AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        let name = app.localizedName ?? "pid \(pid)"
        guard result == .success else {
            throw MCPFailure(AppConstants.mcpActivationFailure(app: name, result: result))
        }
        try? await Task.sleep(for: .seconds(AppConstants.controlActivationDelay))
        try checkAction()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            throw MCPFailure(AppConstants.mcpActivationFailure(app: name, result: .success))
        }
    }

    private func deliver(_ events: [CGEvent], to app: NSRunningApplication) async throws(MCPFailure) {
        guard !events.isEmpty else { throw MCPFailure(AppConstants.mcpEventFailedMessage) }
        for (index, event) in events.enumerated() {
            if event.type == .keyDown {
                if index > 0 { await Task.yield() }
                try checkAction()
                _ = try MCPAccessibility.allowed(app).get()
                guard !app.isTerminated else { throw MCPFailure(AppConstants.mcpAppNotRunningMessage(app.localizedName ?? "")) }
            }
            event.postToPid(app.processIdentifier)
        }
    }

    private func waitForUserIdle() async throws(MCPFailure) {
        let deadline = Date().addingTimeInterval(AppConstants.controlUserWaitLimit)
        while Date().timeIntervalSince(lastUserInputAt) < AppConstants.controlUserIdleInterval {
            try checkAction()
            guard Date() < deadline else { throw MCPFailure(AppConstants.mcpUserBusyMessage) }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try checkAction()
    }

    private func beginSessionIfNeeded(mode: MCPControlMode) {
        guard session == nil else { return }
        let startedAt = Date()
        session = (mode, startedAt)
        lastActionAt = startedAt
        lastUserInputAt = startedAt
        approved = []
        StatusBarController.shared.setControlActive(true) { [weak self] in self?.endSession() }
        inputMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [
                .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved,
                .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            ]
        ) { [weak self] event in
            guard !SyntheticEvent.isMarked(event) else { return }
            guard event.type != .keyDown || event.keyCode != AppConstants.escapeKeyCode else { return }
            Task { @MainActor in
                guard let self, self.session?.startedAt == startedAt else { return }
                self.lastUserInputAt = Date()
                if self.monitoringUserInput { self.userInterrupted = true }
            }
        }
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkLimits() }
        }
    }

    private func checkLimits() {
        guard let session else { return }
        let now = Date()
        if MCPControlLimits.expired(startedAt: session.startedAt, lastActionAt: lastActionAt, now: now) { endSession() }
    }

    func endSession() {
        userInterrupted = true
        guard session != nil else { return }
        session = nil
        preview?.close()
        preview = nil
        approved = []
        borders.forEach { $0.orderOut(nil) }
        borders = []
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        inputMonitor = nil
        sessionTimer?.invalidate()
        sessionTimer = nil
        StatusBarController.shared.setControlActive(false, stop: nil)
        MCPControlApproval.dismiss()
    }

    private func requireVisible(_ window: MCPAccessibility.Window, at point: CGPoint) throws(MCPFailure) {
        try checkAction()
        guard let current = Self.visibleWindow(at: point), current.id == window.id,
              current.pid == window.pid, current.bounds == window.bounds,
              let app = NSRunningApplication(processIdentifier: window.pid) else { throw MCPFailure(AppConstants.mcpWindowChangedMessage) }
        _ = try MCPAccessibility.allowed(app).get()
    }

    private func postClick(at point: CGPoint, window: MCPAccessibility.Window?, button: MCPMouseButton, count: Int) throws(MCPFailure) {
        let (down, up): (CGEventType, CGEventType) = button == .left ? (.leftMouseDown, .leftMouseUp) : (.rightMouseDown, .rightMouseUp)
        if window == nil { Self.post(Self.mouseEvent(.mouseMoved, at: point, button: .left)) }
        for click in 1...count {
            try checkAction()
            guard let press = Self.mouseEvent(down, at: point, button: button, window: window, count: click),
                  let release = Self.mouseEvent(up, at: point, button: button, window: window, count: click) else {
                throw MCPFailure(AppConstants.mcpEventFailedMessage)
            }
            Self.post(press, at: point, window: window)
            Self.post(release, at: point, window: window)
        }
    }

    private static func mouseEvent(_ type: CGEventType, at point: CGPoint, button: MCPMouseButton,
                                   window: MCPAccessibility.Window? = nil, count: Int = 1) -> CGEvent? {
        if let window {
            guard let eventType = NSEvent.EventType(rawValue: UInt(type.rawValue)) else { return nil }
            let local = CGPoint(x: point.x - window.bounds.minX, y: window.bounds.maxY - point.y)
            return NSEvent.mouseEvent(with: eventType, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: Int(window.id), context: nil, eventNumber: 0, clickCount: count,
                                      pressure: type == .leftMouseUp || type == .rightMouseUp ? 0 : 1)?.cgEvent
        }
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button == .left ? .left : .right)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        return event
    }

    private static func post(_ event: CGEvent, at point: CGPoint, window: MCPAccessibility.Window?) {
        event.location = point
        if let window {
            SyntheticEvent.mark(event)
            setWindowLocation!(event, CGPoint(x: point.x - window.bounds.minX, y: point.y - window.bounds.minY))
            event.postToPid(window.pid)
        } else {
            post(event)
        }
    }

    private static func post(_ event: CGEvent?) {
        guard let event else { return }
        SyntheticEvent.mark(event)
        event.post(tap: .cghidEventTap)
    }

    static func unicodeEvents(_ text: String) -> [CGEvent] {
        let units = Array(text.utf16)
        var events: [CGEvent] = []
        var start = 0
        while start < units.count {
            var end = min(start + AppConstants.mcpUnicodeChunkLength, units.count)
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            let chunk = Array(units[start..<end])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { return [] }
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                SyntheticEvent.mark(event)
                events.append(event)
            }
            start = end
        }
        return events
    }

    private func screenshot(_ image: MCPImageTarget) async -> Data? {
        let options = MCPCaptureOptions(output: .image, detail: .standard, includePositions: false)
        let request: MCPToolRequest = switch image {
        case .window(let id): .captureWindow(windowID: id, options: options)
        case .display(let index): .captureScreen(displayIndex: index, options: options)
        }
        guard case .image(let png, _) = await MCPToolRunner.run(request) else { return nil }
        return png
    }

    private func log(action: String, app: NSRunningApplication, target: MCPPointTarget?) {
        let where_: String = switch target {
        case .none: "focused"
        case .ref(let ref): ref
        case .point(let image, let x, let y, let reference): "\(image) (\(x),\(y)) \(reference.rawValue)"
        }
        log(action: action, app: app, location: where_)
    }

    private func log(action: String, app: NSRunningApplication, location: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))\t\(app.bundleIdentifier ?? app.localizedName ?? "")\t\(action)\t\(location)\n"
        let url = AppConstants.applicationSupportURL.appendingPathComponent(AppConstants.controlLogFileName)
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

enum MCPControlLimits {
    static func expired(startedAt: Date, lastActionAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(startedAt) >= AppConstants.controlSessionLimit
            || now.timeIntervalSince(lastActionAt) >= AppConstants.controlIdleLimit
    }
}

extension MCPInputRoute {
    static func mouse(supportsWindow: Bool) -> Self {
        supportsWindow ? .process : .foreground
    }

    static func click(canPress: Bool, region: MCPHitRegion, supportsWindow: Bool) -> Self {
        if canPress && region != .emptyGroup { return .accessibility }
        return region.usesWebInput ? .foreground : mouse(supportsWindow: supportsWindow)
    }

    static func drag(web: Bool, crossApplication: Bool, supportsWindow: Bool) -> Self {
        web || crossApplication ? .foreground : mouse(supportsWindow: supportsWindow)
    }

    static func key(command: Bool, matchingMenu: Bool) -> Self {
        guard command else { return .process }
        return matchingMenu ? .menu : .foreground
    }
}

struct MCPMenuShortcut {
    let character: String?
    let virtualKey: Int?
    let modifiers: UInt32?

    private var flags: CGEventFlags? {
        guard let modifiers else { return nil }
        let mask = AXMenuItemModifiers(rawValue: modifiers)
        var flags: CGEventFlags = mask.contains(.noCommand) ? [] : .maskCommand
        if mask.contains(.shift) { flags.insert(.maskShift) }
        if mask.contains(.option) { flags.insert(.maskAlternate) }
        if mask.contains(.control) { flags.insert(.maskControl) }
        return flags
    }

    private var characterCode: CGKeyCode? {
        switch character {
        case " ": CGKeyCode(kVK_Space)
        case "\u{1b}": CGKeyCode(kVK_Escape)
        case "\r": CGKeyCode(kVK_Return)
        case "\t": CGKeyCode(kVK_Tab)
        default: character.flatMap { MCPKeyCombo($0)?.keyCode }
        }
    }

    func matches(_ combo: MCPKeyCombo) -> Bool {
        guard combo.flags.contains(.maskCommand), combo.flags == flags else { return false }
        let key = characterCode ?? virtualKey.flatMap(CGKeyCode.init(exactly:))
        return key == combo.keyCode
    }

    var forbiddenKeys: String? {
        let codes = [characterCode, virtualKey.flatMap(CGKeyCode.init(exactly:))].compactMap { $0 }
        return codes.compactMap { MCPKeyCombo.forbiddenKeys(key: $0, flags: flags ?? .maskCommand) }.first
    }
}

extension MCPMenuShortcut {
    init(_ element: AXUIElement) {
        self.init(character: AXAttribute.string(element, kAXMenuItemCmdCharAttribute),
                  virtualKey: AXAttribute.value(element, kAXMenuItemCmdVirtualKeyAttribute) as? Int,
                  modifiers: AXAttribute.value(element, kAXMenuItemCmdModifiersAttribute) as? UInt32)
    }
}

struct MCPKeyCombo: Equatable {
    let keyCode: CGKeyCode
    let flags: CGEventFlags

    private static let keys: [String: Int] = {
        var map: [String: Int] = [
            "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "esc": kVK_Escape,
            "escape": kVK_Escape, "delete": kVK_Delete, "backspace": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
            "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
            ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
            "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
        ]
        let letters: [Int] = [
            kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I,
            kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
            kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
        ]
        for (offset, code) in letters.enumerated() { map[String(UnicodeScalar(UInt8(97 + offset)))] = code }
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (digit, code) in digits.enumerated() { map[String(digit)] = code }
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (offset, code) in functions.enumerated() { map["f\(offset + 1)"] = code }
        return map
    }()

    private static let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand, "shift": .maskShift, "opt": .maskAlternate,
        "option": .maskAlternate, "alt": .maskAlternate, "ctrl": .maskControl, "control": .maskControl,
    ]

    init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        var flags: CGEventFlags = []
        var key: Int?
        for part in parts {
            if let flag = Self.modifiers[part] {
                flags.insert(flag)
            } else if let code = Self.keys[part], key == nil {
                key = code
            } else {
                return nil
            }
        }
        guard let key else { return nil }
        self.keyCode = CGKeyCode(key)
        self.flags = flags
    }

    var isForbidden: Bool {
        Self.forbiddenKeys(key: keyCode, flags: flags) != nil
    }

    static func forbiddenKeys(key: CGKeyCode, flags: CGEventFlags) -> String? {
        guard flags.contains(.maskCommand) else { return nil }
        if key == CGKeyCode(kVK_ANSI_Q) { return AppConstants.mcpQuitShortcut }
        if key == CGKeyCode(kVK_Escape), flags.contains(.maskAlternate) { return AppConstants.mcpForceQuitShortcut }
        return nil
    }

    func events() -> [CGEvent] {
        [true, false].compactMap { down in
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down) else { return nil }
            event.flags = down ? flags : []
            SyntheticEvent.mark(event)
            return event
        }
    }
}

enum MCPControlBorder {
    static func window(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        OverlayWindowStyle.apply(window,
            level: .screenSaver, collectionBehavior: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle],
            ignoresMouseEvents: true)
        window.isReleasedWhenClosed = false
        window.contentView = BorderView(frame: CGRect(origin: .zero, size: screen.frame.size))
        return window
    }

    private final class BorderView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            AppConstants.controlBorderColor.setStroke()
            let inset = AppConstants.controlBorderWidth / 2
            let path = NSBezierPath(rect: bounds.insetBy(dx: inset, dy: inset))
            path.lineWidth = AppConstants.controlBorderWidth
            path.stroke()
        }
    }
}

@MainActor
enum MCPControlApproval {
    private static var panel: NSPanel?
    private static var pending: (id: UUID, continuation: CheckedContinuation<Bool, Never>)?
    private static var countdownTask: Task<Void, Never>?

    static func ask(appName: String, detail: String, near point: CGPoint?) async -> Bool {
        dismiss()
        let screen = point.flatMap { location in
            NSScreen.screens.first { $0.displayID.map { CGDisplayBounds($0).contains(location) } ?? false }
        } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return false }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                pending = (id, continuation)
                let totalSeconds = max(1, Int(AppConstants.controlApprovalTimeout.rounded()))
                let built = makePanel(appName: appName, detail: detail, initialSeconds: totalSeconds)
                let panel = built.panel
                let countdownLabel = built.countdownLabel
                let visible = screen.visibleFrame
                panel.setFrameOrigin(NSPoint(
                    x: visible.midX - panel.frame.width / 2,
                    y: visible.maxY - AppConstants.controlPanelTopInset - panel.frame.height
                ))
                panel.orderFrontRegardless()
                self.panel = panel
                countdownTask = Task { @MainActor in
                    for remaining in stride(from: totalSeconds - 1, through: 0, by: -1) {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled, self.panel === panel else { return }
                        if remaining == 0 {
                            finish(false)
                            return
                        }
                        countdownLabel.stringValue = countdownText(remaining)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                guard pending?.id == id else { return }
                MCPControlApproval.dismiss()
            }
        }
    }

    static func dismiss() { finish(false) }

    private static func countdownText(_ remaining: Int) -> String {
        "将在 \(remaining) 秒后自动拒绝"
    }

    private static func finish(_ allowed: Bool) {
        countdownTask?.cancel()
        countdownTask = nil
        panel?.orderOut(nil)
        panel = nil
        pending?.continuation.resume(returning: allowed)
        pending = nil
    }

    private static func makePanel(
        appName: String,
        detail: String,
        initialSeconds: Int
    ) -> (panel: NSPanel, countdownLabel: NSTextField) {
        let panel = ApprovalPanel(
            contentRect: CGRect(x: 0, y: 0, width: AppConstants.controlPanelWidth, height: 140),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        OverlayWindowStyle.apply(panel, level: .floating, hasShadow: true)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        NativeGlassFactory.applyAppearance(to: panel)

        let title = NSTextField(labelWithString: "允许模型操作 \(appName)？")
        title.font = AppFonts.font(.title, size: NSFont.systemFontSize, weight: .bold)
        title.textColor = .labelColor

        let body = NSTextField(wrappingLabelWithString: "动作：\(detail)")
        body.font = AppFonts.font(.ui, size: NSFont.systemFontSize)
        body.textColor = .labelColor

        let countdownLabel = NSTextField(labelWithString: countdownText(initialSeconds))
        countdownLabel.font = AppFonts.font(.ui, size: 11, monospacedDigits: true)
        countdownLabel.textColor = .secondaryLabelColor

        let deny = NSButton(title: "拒绝", target: Handler.shared, action: #selector(Handler.deny))
        deny.bezelStyle = .rounded
        let allow = NSButton(title: "本次会话允许", target: Handler.shared, action: #selector(Handler.allow))
        allow.bezelStyle = .rounded
        allow.keyEquivalent = "\r"

        let buttons = NSStackView(views: [NSView(), deny, allow])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [title, body, countdownLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(
            top: AppConstants.controlPanelPadding, left: AppConstants.controlPanelPadding,
            bottom: AppConstants.controlPanelPadding, right: AppConstants.controlPanelPadding
        )
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: AppConstants.controlPanelWidth),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * AppConstants.controlPanelPadding),
        ])
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        panel.contentView = NativeGlassFactory.makeGlassContainer(
            content: content,
            size: size,
            cornerRadius: AppConstants.controlPanelCornerRadius
        )
        panel.setContentSize(size)
        return (panel, countdownLabel)
    }

    private final class ApprovalPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }

        override func cancelOperation(_ sender: Any?) { MCPControlApproval.finish(false) }
    }

    @MainActor
    private final class Handler: NSObject {
        static let shared = Handler()
        @objc func deny() { MCPControlApproval.finish(false) }
        @objc func allow() { MCPControlApproval.finish(true) }
    }
}
