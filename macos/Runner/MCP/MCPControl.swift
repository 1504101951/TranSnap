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
        let point: CGPoint?
        let displayIndex: Int?
    }

    private var session: (mode: MCPControlMode, startedAt: Date)?
    private var lastActionAt = Date.distantPast
    private var lastUserInputAt = Date.distantPast
    private var approved: Set<String> = []
    private var requestMode: MCPControlMode?
    private var inputMonitor: Any?
    private var sessionTimer: Timer?
    private var borders: [NSWindow] = []

    var indicatorWindowIDs: [CGWindowID] { borders.map { CGWindowID($0.windowNumber) } }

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
            let result: (message: String, displayIndex: Int?, screenshot: Bool)
            switch request {
            case .openApp(let app, let background, let screenshot):
                result = (try await openApp(app, background: background), nil, screenshot)
            case .quitApp(let app, let screenshot):
                result = (try await quitApp(app), nil, screenshot)
            case .click(let target, let button, let count, let screenshot):
                let found = try await act(on: target, action: "click") { [self] found in
                    try await click(found, button: button, count: count)
                }.get()
                result = (found.message, found.target.displayIndex, screenshot)
            case .typeText(let text, let target, let screenshot):
                let found = try await act(on: target, action: "type_text") { [self] found in
                    try await type(text, into: found)
                }.get()
                result = (found.message, found.target.displayIndex, screenshot)
            case .pressKey(let keys, let app, let screenshot):
                let found = try await pressKeys(keys, app: app).get()
                result = (found.message, found.target.displayIndex, screenshot)
            case .scroll(let target, let direction, let amount, let screenshot):
                let found = try await act(on: target, action: "scroll") { [self] found in
                    try await scroll(found, direction: direction, amount: amount)
                }.get()
                result = (found.message, found.target.displayIndex, screenshot)
            case .drag(let index, let reference, let strokes, let delay, let screenshot):
                let found = try await drag(strokes, displayIndex: index, reference: reference, stepDelayMs: delay,
                                           displays: MCPToolRunner.displays()).get()
                result = (found.message, found.target.displayIndex, screenshot)
            default:
                preconditionFailure("MCPControl 只执行操作类请求")
            }
            try checkAction()
            lastActionAt = Date()
            guard result.screenshot else { return .done(message: result.message, png: nil) }
            try? await Task.sleep(for: .seconds(AppConstants.controlSettleDelay))
            try checkAction()
            let png = await screenshot(displayIndex: result.displayIndex ?? 0)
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
            let message = try await body(found)
            log(action: action, app: found.app, target: target)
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
            return MCPAccessibility.allowed(app).map { Target(app: app, appName: $0, element: focused, point: nil, displayIndex: nil) }
        case .ref(let ref):
            return MCPAccessibility.resolve(ref).flatMap { found in
                guard let app = NSRunningApplication(processIdentifier: found.pid) else {
                    return .failure(MCPFailure(AppConstants.mcpStaleRefMessage(ref)))
                }
                let frame = AXWalk.frame(found.element)
                let center = frame.map { CGPoint(x: $0.midX, y: $0.midY) }
                let index = frame.flatMap { MCPToolRunner.standardRect($0, displays: displays)?.displayIndex }
                return MCPAccessibility.allowed(app).map {
                    Target(app: app, appName: $0, element: found.element, point: center, displayIndex: index)
                }
            }
        case .point(let index, let x, let y, let reference):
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
            guard let app = Self.application(at: point) else { return .failure(MCPFailure(AppConstants.mcpNoWindowAtPointMessage)) }
            return MCPAccessibility.allowed(app).map { Target(app: app, appName: $0, element: nil, point: point, displayIndex: index) }
        }
    }

    private static func windowNumber(at point: CGPoint) -> Int {
        guard let primary = NSScreen.screens.first else { return 0 }
        return NSWindow.windowNumber(
            at: NSPoint(x: point.x, y: primary.frame.maxY - point.y), belowWindowWithWindowNumber: 0
        )
    }

    static func application(at point: CGPoint, windowNumber: Int? = nil) -> NSRunningApplication? {
        let number = windowNumber ?? Self.windowNumber(at: point)
        guard number > 0,
              let windows = CGWindowListCopyWindowInfo([.optionIncludingWindow, .excludeDesktopElements], CGWindowID(number)) as? [[String: Any]],
              let pid = windows.first?[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        return NSRunningApplication(processIdentifier: pid)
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
        if let app = target.running, !app.isTerminated {
            _ = try MCPAccessibility.allowed(app).get()
            guard app.activationPolicy == .regular else { throw MCPFailure(AppConstants.mcpAppNotRegularMessage(target.name)) }
            if !background {
                if app.isHidden { _ = app.unhide() }
                guard app.isActive || app.activate() else {
                    throw MCPFailure(AppConstants.mcpAppOpenFailedMessage(target.name, reason: "macOS refused activation"))
                }
            }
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
        monitoringUserInput = true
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
        monitoringUserInput = true
        defer { monitoringUserInput = false }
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
        if let element = target.element, count == 1 {
            let action = button == .left ? kAXPressAction : kAXShowMenuAction
            if AXUIElementPerformAction(element, action as CFString) == .success {
                return "Clicked \(description(of: target)) in \(target.appName) via accessibility (background)."
            }
        }
        guard let point = target.point else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
        try await borrowForeground(of: target.app) {
            try self.postClick(at: point, in: target.app, button: button, count: count)
        }
        return "Clicked at (\(Int(point.x)), \(Int(point.y))) in \(target.appName) with the pointer."
    }

    private func type(_ text: String, into target: Target) async throws -> String {
        var element = target.element
        if element == nil, let point = target.point {
            try await borrowForeground(of: target.app) { try self.postClick(at: point, in: target.app, button: .left, count: 1) }
            try checkAction()
            element = AXAttribute.element(AXUIElementCreateApplication(target.app.processIdentifier), kAXFocusedUIElementAttribute)
        }
        if let element {
            AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            var settable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success, settable.boolValue,
               AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
                return "Typed \(text.count) characters into \(target.appName) via accessibility (background)."
            }
        }
        try await deliver(Self.unicodeEvents(text), to: target.app)
        return "Typed \(text.count) characters into \(target.appName) with key events."
    }

    private func pressKeys(_ keys: String, app name: String?) async -> Result<(message: String, target: Target), MCPFailure> {
        guard let combo = MCPKeyCombo(keys) else { return .failure(MCPFailure(AppConstants.mcpInvalidKeysMessage(keys))) }
        guard !combo.isForbidden else { return .failure(MCPFailure(AppConstants.mcpForbiddenKeysMessage(keys))) }
        let root = MCPAccessibility.resolveRoot(name.map(MCPAppTarget.app) ?? .frontmost)
        guard case .success(let found) = root, let app = NSRunningApplication(processIdentifier: found.pid) else {
            if case .failure(let failure) = root { return .failure(failure) }
            return .failure(MCPFailure(AppConstants.mcpAppNotRunningMessage(name ?? "frontmost")))
        }
        let target = Target(app: app, appName: found.appName, element: nil, point: nil, displayIndex: nil)
        do {
            try await admit(target)
            try await deliver(combo.events(), to: app)
        } catch let failure as MCPFailure {
            return .failure(failure)
        } catch is CancellationError {
            return .failure(MCPFailure(AppConstants.mcpCancelledMessage))
        } catch {
            return .failure(MCPFailure(AppConstants.mcpInterruptedMessage))
        }
        log(action: "press_key", app: app, target: nil)
        return .success(("Pressed \(keys) in \(found.appName).", target))
    }

    private func scroll(_ target: Target, direction: MCPScrollDirection, amount: Int) async throws -> String {
        guard let point = target.point else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
        try await waitForUserIdle()
        try checkPoint(point, in: target.app)
        let original = CGEvent(source: nil)?.location ?? point
        defer { Self.post(Self.mouseEvent(.mouseMoved, at: original, button: .left)) }
        Self.post(Self.mouseEvent(.mouseMoved, at: point, button: .left))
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
        event.location = point
        Self.post(event)
        return "Scrolled \(direction.rawValue) \(amount) lines in \(target.appName)."
    }

    private func drag(
        _ strokes: [[MCPDragPoint]], displayIndex: Int, reference: MCPDetail, stepDelayMs: Int, displays: [MCPToolRunner.Display]
    ) async -> Result<(message: String, target: Target), MCPFailure> {
        guard displays.indices.contains(displayIndex) else {
            return .failure(MCPFailure(AppConstants.mcpDisplayOutOfRangeMessage(index: displayIndex, count: displays.count)))
        }
        var targets: [Target] = []
        var windows: Set<Int> = []
        var applications: Set<pid_t> = []
        var mapped: [[CGPoint]] = []
        do {
            for (index, stroke) in strokes.enumerated() {
                guard stroke.count >= 2 else { throw MCPFailure(AppConstants.mcpDragMissingSegmentMessage(stroke: index + 1)) }
                var points: [CGPoint] = []
                for sample in stroke {
                    let point = try Self.dragPoint(sample, reference: reference, display: displays[displayIndex])
                    points.append(point)
                    let window = Self.windowNumber(at: point)
                    if windows.insert(window).inserted {
                        guard let app = Self.application(at: point, windowNumber: window) else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
                        let name = try MCPAccessibility.allowed(app).get()
                        if applications.insert(app.processIdentifier).inserted {
                            targets.append(Target(app: app, appName: name, element: nil, point: point, displayIndex: displayIndex))
                        }
                    }
                    await Task.yield()
                    try checkAction()
                }
                mapped.append(points)
            }
            guard let first = targets.first, let start = strokes.first?.first else { throw MCPFailure(AppConstants.mcpDragStartMessage(at: 0)) }
            for target in targets {
                try await admit(target)
            }
            try await borrowForeground(of: first.app) {
                try await self.draw(mapped, stepDelayMs: stepDelayMs, applications: applications)
            }
            let location = "display \(displayIndex) (\(start.x),\(start.y)) \(reference.rawValue)"
            log(action: "drag", app: first.app, location: location)
            return .success(("Dragged in \(targets.map(\.appName).joined(separator: ", ")).", first))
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

    private func draw(_ strokes: [[CGPoint]], stepDelayMs: Int, applications: Set<pid_t>) async throws {
        var lastWindow: Int?
        func checkTarget(at point: CGPoint) throws(MCPFailure) {
            try checkAction()
            let window = Self.windowNumber(at: point)
            guard window != lastWindow else { return }
            guard let app = Self.application(at: point, windowNumber: window) else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
            let name = try MCPAccessibility.allowed(app).get()
            guard applications.contains(app.processIdentifier) else { throw MCPFailure(AppConstants.mcpDeniedMessage(name)) }
            lastWindow = window
        }

        for (index, stroke) in strokes.enumerated() {
            do throws(MCPFailure) {
                if index > 0 { try? await Task.sleep(for: .milliseconds(AppConstants.mcpDragStrokePauseMs)) }
                let start = stroke[0]
                try checkTarget(at: start)
                guard let move = Self.mouseEvent(.mouseMoved, at: start, button: .left),
                      let down = Self.mouseEvent(.leftMouseDown, at: start, button: .left),
                      let up = Self.mouseEvent(.leftMouseUp, at: start, button: .left) else {
                    throw MCPFailure(AppConstants.mcpEventFailedMessage)
                }
                Self.post(move)
                Self.post(down)
                var lastPoint = start
                defer {
                    up.location = lastPoint
                    Self.post(up)
                }
                for point in stroke.dropFirst() {
                    if stepDelayMs > 0 {
                        try? await Task.sleep(for: .milliseconds(stepDelayMs))
                    } else {
                        await Task.yield()
                    }
                    try checkTarget(at: point)
                    guard let event = Self.mouseEvent(.leftMouseDragged, at: point, button: .left) else {
                        throw MCPFailure(AppConstants.mcpEventFailedMessage)
                    }
                    Self.post(event)
                    lastPoint = point
                }
            } catch {
                throw MCPFailure(AppConstants.mcpDragFailureMessage(error.message, completed: index, total: strokes.count))
            }
        }
    }

    private var userInterrupted = false
    private var monitoringUserInput = false

    private func checkAction() throws(MCPFailure) {
        guard !Task.isCancelled else { throw MCPFailure(AppConstants.mcpCancelledMessage) }
        let mode = AppPreferencesSnapshot.current.mcpControlMode
        guard mode == requestMode else {
            endSession()
            throw MCPFailure(mode == .off ? AppConstants.mcpDisabledMessage : AppConstants.mcpInterruptedMessage)
        }
        guard !userInterrupted else { throw MCPFailure(AppConstants.mcpInterruptedMessage) }
    }

    private func borrowForeground(of app: NSRunningApplication, _ body: () async throws -> Void) async throws {
        try await waitForUserIdle()
        _ = try MCPAccessibility.allowed(app).get()
        let previous = NSWorkspace.shared.frontmostApplication
        let original = CGEvent(source: nil)?.location
        monitoringUserInput = true
        defer {
            monitoringUserInput = false
            if !userInterrupted, !Task.isCancelled {
                if let original { Self.post(Self.mouseEvent(.mouseMoved, at: original, button: .left)) }
                if let previous, previous.processIdentifier != app.processIdentifier,
                   previous.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                    previous.activate()
                }
            }
        }
        if previous?.processIdentifier != app.processIdentifier {
            guard app.activate() else { throw MCPFailure(AppConstants.mcpInterruptedMessage) }
            try await Task.sleep(for: .seconds(AppConstants.controlActivationDelay))
        }
        try checkForeground(of: app)
        try await body()
        try checkAction()
    }

    private func deliver(_ events: [CGEvent], to app: NSRunningApplication) async throws {
        let send = {
            try self.checkForeground(of: app)
            for event in events { event.post(tap: .cghidEventTap) }
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier else {
            try await waitForUserIdle()
            return try send()
        }
        try await borrowForeground(of: app) { try send() }
    }

    private func checkForeground(of app: NSRunningApplication) throws(MCPFailure) {
        try checkAction()
        _ = try MCPAccessibility.allowed(app).get()
        guard !app.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            throw MCPFailure(AppConstants.mcpInterruptedMessage)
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
        approved = []
        borders = NSScreen.screens.map(MCPControlBorder.window)
        borders.forEach { $0.orderFrontRegardless() }
        StatusBarController.shared.setControlActive(true) { [weak self] in self?.endSession() }
        inputMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [
                .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved,
                .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            ]
        ) { [weak self] event in
            guard !SyntheticEvent.isMarked(event) else { return }
            let escape = event.type == .keyDown && event.keyCode == AppConstants.escapeKeyCode
            Task { @MainActor in
                guard let self, self.session?.startedAt == startedAt else { return }
                self.lastUserInputAt = Date()
                if self.monitoringUserInput { self.userInterrupted = true }
                if escape { self.endSession() }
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

    private func checkPoint(_ point: CGPoint, in app: NSRunningApplication) throws(MCPFailure) {
        try checkAction()
        guard let current = Self.application(at: point) else { throw MCPFailure(AppConstants.mcpNoWindowAtPointMessage) }
        _ = try MCPAccessibility.allowed(current).get()
        guard !app.isTerminated, current.processIdentifier == app.processIdentifier else {
            throw MCPFailure(AppConstants.mcpInterruptedMessage)
        }
    }

    private func postClick(at point: CGPoint, in app: NSRunningApplication, button: MCPMouseButton, count: Int) throws(MCPFailure) {
        try checkPoint(point, in: app)
        let (down, up): (CGEventType, CGEventType) = button == .left ? (.leftMouseDown, .leftMouseUp) : (.rightMouseDown, .rightMouseUp)
        Self.post(Self.mouseEvent(.mouseMoved, at: point, button: .left))
        for click in 1...count {
            guard !userInterrupted else { throw MCPFailure(AppConstants.mcpInterruptedMessage) }
            for type in [down, up] {
                let event = Self.mouseEvent(type, at: point, button: button)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(click))
                Self.post(event)
            }
        }
    }

    private static func mouseEvent(_ type: CGEventType, at point: CGPoint, button: MCPMouseButton) -> CGEvent? {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button == .left ? .left : .right)
    }

    private static func post(_ event: CGEvent?) {
        guard let event else { return }
        SyntheticEvent.mark(event)
        event.post(tap: .cghidEventTap)
    }

    static func unicodeEvents(_ text: String) -> [CGEvent] {
        let units = Array(text.utf16)
        return stride(from: 0, to: units.count, by: 20).flatMap { start -> [CGEvent] in
            let chunk = Array(units[start..<min(start + 20, units.count)])
            return [true, false].compactMap { down in
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { return nil }
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                SyntheticEvent.mark(event)
                return event
            }
        }
    }

    private func screenshot(displayIndex: Int) async -> Data? {
        guard await ScreenCaptureService.requestAccess(),
              let id = NSScreen.screens.indices.contains(displayIndex) ? NSScreen.screens[displayIndex].displayID : nil,
              let image = try? await ScreenCaptureService.captureDisplayImage(
                  displayID: id, showsCursor: false, excludingWindowIDs: Set(indicatorWindowIDs),
                  excludingBundleIDs: MCPAccessibility.blockedBundleIDs()
              ).image,
              case .image(let png, _) = try? await MCPImageOutput.reply(
                  image, options: MCPCaptureOptions(output: .image, detail: .standard, includePositions: false)
              ) else { return nil }
        return png
    }

    private func log(action: String, app: NSRunningApplication, target: MCPPointTarget?) {
        let where_: String = switch target {
        case .none: "focused"
        case .ref(let ref): ref
        case .point(let index, let x, let y, let reference): "display \(index) (\(x),\(y)) \(reference.rawValue)"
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
        guard flags.contains(.maskCommand) else { return false }
        return keyCode == CGKeyCode(kVK_ANSI_Q) || (keyCode == CGKeyCode(kVK_Escape) && flags.contains(.maskAlternate))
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
        "将在 \(remaining) 秒后自动拒绝 · 按 Esc 停止电脑控制"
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

        override func cancelOperation(_ sender: Any?) {
            MCPControl.shared.endSession()
        }
    }

    @MainActor
    private final class Handler: NSObject {
        static let shared = Handler()
        @objc func deny() { MCPControlApproval.finish(false) }
        @objc func allow() { MCPControlApproval.finish(true) }
    }
}
