import AppKit
import CoreGraphics
import Darwin
import FlutterMacOS
import NaturalLanguage
import OSLog
import ScreenCaptureKit
import UniformTypeIdentifiers

extension FlutterMethodCall {
    var argumentsDictionary: [String: Any] { arguments as? [String: Any] ?? [:] }

    static func badArgs(_ message: String) -> FlutterError {
        FlutterError(code: AppConstants.badArgsError, message: message, details: nil)
    }
}

enum DockPresence {
    private static var holders = Set<ObjectIdentifier>()

    static func enter(_ holder: AnyObject) {
        holders.insert(ObjectIdentifier(holder))
        apply()
    }

    static func leave(_ holder: AnyObject) {
        holders.remove(ObjectIdentifier(holder))
        apply()
    }

    private static func apply() {
        let policy: NSApplication.ActivationPolicy = holders.isEmpty ? .accessory : .regular
        if NSApp.activationPolicy() != policy { _ = NSApp.setActivationPolicy(policy) }
    }
}

enum CaptureStartupLog {
    private static let logger = Logger(subsystem: "TranSnap", category: "CaptureStartup")

    static func record(_ stage: String, since start: ContinuousClock.Instant) {
        let duration = start.duration(to: .now).components
        let milliseconds = Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1_000_000_000_000_000
        logger.notice("stage=\(stage, privacy: .public) duration_ms=\(milliseconds, privacy: .public)")
    }
}

enum PerformanceLog {
    private static let logger = Logger(subsystem: "TranSnap", category: "Performance")

    static func record(_ stage: String, since start: ContinuousClock.Instant) {
        let duration = start.duration(to: .now).components
        note(stage, milliseconds: Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1_000_000_000_000_000)
    }

    static func note(_ stage: String, milliseconds: Double) {
        logger.notice("stage=\(stage, privacy: .public) duration_ms=\(milliseconds, privacy: .public)")
    }
}

enum LiveRegionLog {
    private static let logger = Logger(subsystem: "TranSnap", category: "LiveRegion")

    static func note(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

enum AppPreferences {
    static let isTestHost = ProcessInfo.processInfo.environment[AppConstants.testHostEnvironmentKey] != nil

    static let store: UserDefaults = {
        guard isTestHost else { return .standard }
        UserDefaults.standard.removePersistentDomain(forName: AppConstants.testPreferencesSuite)
        let store = UserDefaults(suiteName: AppConstants.testPreferencesSuite)!
        let captures = FileManager.default.temporaryDirectory.appendingPathComponent(AppConstants.testPreferencesSuite)
        store.set(captures.path, forKey: AppConstants.screenshotSaveDirectoryKey)
        return store
    }()

    static var current: [String: Any] {
        var preferences = store.dictionary(forKey: AppConstants.preferencesKey) ?? [:]
        let key = AppConstants.glassOpacityKey
        let range = AppConstants.glassOpacityRange
        if let number = preferences[key] as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite {
            preferences[key] = min(range.upperBound, max(range.lowerBound, number.doubleValue))
        } else {
            preferences[key] = AppConstants.glassOpacityDefault
        }
        return preferences
    }

    static func withDefaultShortcuts(_ stored: [String: Any]) -> [String: Any] {
        GlobalHotKey.allCases.reduce(into: stored) { preferences, purpose in
            preferences[purpose.preferenceKey] = preferences[purpose.preferenceKey] ?? purpose.defaultShortcut
        }
    }

    static func normalizeShortcuts() {
        guard let normalized = normalizedShortcuts(current) else { return }
        store.set(normalized, forKey: AppConstants.preferencesKey)
    }

    static func normalizedShortcuts(_ stored: [String: Any]) -> [String: Any]? {
        var preferences = stored
        var changed = false
        for purpose in GlobalHotKey.allCases {
            let codeKey = "\(purpose.preferenceKey)KeyCode"
            let modifiersKey = "\(purpose.preferenceKey)Modifiers"
            let labelKey = "\(purpose.preferenceKey)Label"
            guard let keyCode = (preferences[codeKey] as? UInt32) ?? (preferences[codeKey] as? Int).flatMap(UInt32.init(exactly:)) else { continue }
            if let modifiers = (preferences[modifiersKey] as? UInt32) ?? (preferences[modifiersKey] as? Int).flatMap(UInt32.init(exactly:)),
               let label = preferences[labelKey] as? String,
               let shortcut = ShortcutNames.shortcut(.init(keyCode: keyCode, modifiers: modifiers), label: label) {
                preferences[purpose.preferenceKey] = shortcut
            }
            for key in [codeKey, modifiersKey, labelKey] { preferences.removeValue(forKey: key) }
            changed = true
        }
        if let columns = preferences[AppConstants.screenshotToolbarColumnsKey] as? [[String: Any]],
           columns.contains(where: { $0["modifiers"] is Int }) {
            preferences[AppConstants.screenshotToolbarColumnsKey] = columns.map { column in
                guard let bits = column["modifiers"] as? Int else { return column }
                return column.merging(["modifiers": ShortcutNames.names(bits: bits)]) { _, new in new }
            }
            changed = true
        }
        return changed ? preferences : nil
    }
}

enum LanguageDetection {
    static func candidates(_ text: String, hints: [String: Double]) -> [String: Any] {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageHints = Dictionary(uniqueKeysWithValues: hints.map { (NLLanguage(rawValue: $0.key), $0.value) })
        recognizer.processString(text)
        let ranked = recognizer.languageHypotheses(withMaximum: AppConstants.languageDetectionCandidates)
            .sorted { $0.value > $1.value }
        let chinese = ranked.contains { Locale.Language(identifier: $0.key.rawValue).languageCode?.identifier == "zh" }
        let scripts = chinese ? AppConstants.chineseScriptTransforms.filter {
            text.applyingTransform(StringTransform($0.transform), reverse: false) == text
        }.map(\.script) : []
        return [
            "candidates": ranked.map { ["code": $0.key.rawValue, "confidence": $0.value] },
            "unchangedScripts": scripts,
        ]
    }
}

enum PNGEncoding {
    static let failure = GIFExporter.ExportError(message: "无法编码图片。")

    static func data(_ image: CGImage, scale: CGFloat? = nil) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw failure
        }
        let properties = scale.map { scale -> CFDictionary in
            let dpi = 72.0 * Double(max(scale, 1))
            return [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
        }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw failure }
        return data as Data
    }
}

enum DisplayCapture {
    static func requireAuthorization() throws {
        guard ScreenCaptureService.isAuthorized() else { throw GIFExporter.ExportError(message: AppConstants.screenRecordingRequiredMessage) }
    }

    static func display(_ displayID: CGDirectDisplayID?, in content: SCShareableContent) throws -> SCDisplay {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw GIFExporter.ExportError(message: "捕获目标已不可用，请重新选择。")
        }
        return display
    }

    static func excludedWindowIDs(
        from entries: [(isVisible: Bool, windowNumber: Int, identifier: NSUserInterfaceItemIdentifier?)],
        includingLiveOverlay: Bool
    ) -> Set<CGWindowID> {
        Set(entries.compactMap { entry -> CGWindowID? in
            guard entry.isVisible, entry.windowNumber > 0 else { return nil }
            if entry.identifier == AppConstants.captureControlWindowIdentifier {
                return CGWindowID(entry.windowNumber)
            }
            if includingLiveOverlay && entry.identifier == AppConstants.liveOverlayWindowIdentifier {
                return CGWindowID(entry.windowNumber)
            }
            return nil
        })
    }

    @MainActor
    static func excludedWindowIDs(includingLiveOverlay: Bool) -> Set<CGWindowID> {
        excludedWindowIDs(
            from: NSApp.windows.map { ($0.isVisible, $0.windowNumber, $0.identifier) },
            includingLiveOverlay: includingLiveOverlay
        )
    }

    @MainActor
    static func displayFilter(
        displayID: CGDirectDisplayID,
        includingLiveOverlay: Bool
    ) async throws -> (filter: SCContentFilter, excludedIDs: Set<CGWindowID>) {
        let excludedIDs = excludedWindowIDs(includingLiveOverlay: includingLiveOverlay)
        let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let display = try display(displayID, in: all)
        let excluded = all.windows.filter { excludedIDs.contains($0.windowID) }
        guard excluded.count == excludedIDs.count else { throw GIFExporter.ExportError(message: "无法排除采集控制窗口，请重新开始。") }
        return (SCContentFilter(display: display, excludingWindows: excluded), excludedIDs)
    }

    @MainActor
    static func excludedWindows(includingLiveOverlay: Bool) async throws -> [SCWindow] {
        let ids = excludedWindowIDs(includingLiveOverlay: includingLiveOverlay)
        let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let windows = all.windows.filter { ids.contains($0.windowID) }
        guard windows.count == ids.count else { throw GIFExporter.ExportError(message: "无法排除采集控制窗口，请重新开始。") }
        return windows
    }

    @MainActor
    static func controlWindows() async throws -> [SCWindow] {
        try await excludedWindows(includingLiveOverlay: false)
    }

    static func ownApplications(in content: SCShareableContent) throws -> [SCRunningApplication] {
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        guard !own.isEmpty else { throw GIFExporter.ExportError(message: "无法排除采集控制窗口，请重新开始。") }
        return own
    }

    static func crop(_ region: MediaCaptureService.Region, in filter: SCContentFilter) throws -> CGRect {
        guard abs(CGFloat(filter.pointPixelScale) - region.scale) < 0.01 else {
            throw GIFExporter.ExportError(message: "显示器缩放已改变，请重新框选。")
        }
        let crop = CGRect(x: region.rect.minX / region.scale, y: region.rect.minY / region.scale,
                          width: region.rect.width / region.scale, height: region.rect.height / region.scale)
        guard CGRect(origin: .zero, size: filter.contentRect.size).contains(crop) else {
            throw GIFExporter.ExportError(message: "选区超出当前显示器，请重新框选。")
        }
        return crop
    }

    static func requireMinimumSize(width: Int, height: Int) throws {
        guard width >= 32, height >= 64 else { throw GIFExporter.ExportError(message: "选区至少需要32×64像素。") }
    }
}

enum PNGPasteboard {
    static func write(_ png: Data, to pasteboard: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}

enum WebLink {
    static func url(from raw: String) -> URL? {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              AppConstants.openableLinkSchemes.contains(scheme),
              url.host?.isEmpty == false
        else { return nil }
        return url
    }

    static func open(_ raw: String?, result: FlutterResult) {
        guard let raw, let url = url(from: raw) else {
            result(FlutterError(code: AppConstants.badArgsError, message: "只能打开 http 或 https 链接。", details: nil))
            return
        }
        result(NSWorkspace.shared.open(url))
    }
}

enum SyntheticEvent {
    static func mark(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: AppConstants.syntheticEventTag)
    }

    static func isMarked(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == AppConstants.syntheticEventTag
    }
}

enum CaptureGeometry {
    private static var primaryScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main
    }

    static func appKitRect(fromCGWindowBounds cgBounds: CGRect) -> NSRect {
        let top = primaryScreen?.frame.maxY ?? cgBounds.maxY
        return NSRect(
            x: cgBounds.origin.x,
            y: top - cgBounds.origin.y - cgBounds.height,
            width: cgBounds.width,
            height: cgBounds.height
        )
    }

    static func cgPoint(fromAppKitPoint point: NSPoint) -> CGPoint {
        return CGPoint(x: point.x, y: (primaryScreen?.frame.maxY ?? point.y) - point.y)
    }

    static func pixelCrop(
        window: NSRect,
        displayFrame: NSRect,
        pixelWidth: Int,
        pixelHeight: Int
    ) -> NSRect? {
        let intersection = window.intersection(displayFrame)
        guard intersection.width >= 32, intersection.height >= 32 else { return nil }
        let scaleX = CGFloat(pixelWidth) / max(displayFrame.width, 1)
        let scaleY = CGFloat(pixelHeight) / max(displayFrame.height, 1)
        return NSRect(
            x: (intersection.minX - displayFrame.minX) * scaleX,
            y: (displayFrame.maxY - intersection.maxY) * scaleY,
            width: intersection.width * scaleX,
            height: intersection.height * scaleY
        )
    }

    static func frontmostWindowPixelCrop(
        displayFrame: NSRect,
        pixelWidth: Int,
        pixelHeight: Int,
        excludedWindowIDs: Set<CGWindowID> = []
    ) -> NSRect? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return frontmostWindowPixelCrop(
            from: info,
            displayFrame: displayFrame,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            excludedWindowIDs: excludedWindowIDs
        )
    }

    static func frontmostWindowPixelCrop(
        from info: [[String: Any]],
        displayFrame: NSRect,
        pixelWidth: Int,
        pixelHeight: Int,
        excludedWindowIDs: Set<CGWindowID> = []
    ) -> NSRect? {
        for window in info {
            let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
            if excludedWindowIDs.contains(number) { continue }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            if layer != 0 { continue }
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 1
            if alpha < 0.05 { continue }
            guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? CGFloat,
                  let y = bounds["Y"] as? CGFloat,
                  let width = bounds["Width"] as? CGFloat,
                  let height = bounds["Height"] as? CGFloat else { continue }
            let appKit = appKitRect(fromCGWindowBounds: CGRect(x: x, y: y, width: width, height: height))
            if let crop = pixelCrop(
                window: appKit,
                displayFrame: displayFrame,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight
            ) {
                return crop
            }
        }
        return nil
    }
}

enum StickerImage {
    struct Unreadable: LocalizedError {
        var errorDescription: String? { "无法读取这张图片，请换一张 png、jpg、gif、heic 或 webp 图片。" }
    }

    static func normalized(url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Unreadable() }
        return try downscaled(image, maxPixels: AppConstants.stickerMaxPixels)
    }

    static func downscaled(_ image: CGImage, maxPixels: Int) throws -> CGImage {
        let long = max(image.width, image.height)
        guard long > maxPixels else { return image }
        let scale = Double(maxPixels) / Double(long)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw Unreadable() }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else { throw Unreadable() }
        return scaled
    }
}

enum AXAttribute {
    static func copy(_ element: AXUIElement, _ name: String) -> (error: AXError, value: CFTypeRef?) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (error, value)
    }

    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        let result = copy(element, name)
        return result.error == .success ? result.value : nil
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        value(element, name) as? String
    }

    static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = value(element, name) else { return nil }
        return asElement(value)
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let array = value(element, name) as? [AnyObject] else { return [] }
        return array.compactMap(asElement)
    }

    private static func asElement(_ value: AnyObject) -> AXUIElement? {
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

enum AlertPresenter {
    @discardableResult
    static func present(
        style: NSAlert.Style = .warning,
        title: String,
        info: String? = nil,
        buttons: [String] = []
    ) -> NSApplication.ModalResponse {
        let alert = NativeGlassFactory.applyAppearance(to: NSAlert())
        alert.alertStyle = style
        alert.messageText = title
        if let info { alert.informativeText = info }
        buttons.forEach { alert.addButton(withTitle: $0) }
        return AppFonts.prepare(alert).runModal()
    }
}

enum OverlayWindowStyle {
    static func apply(
        _ window: NSWindow,
        level: NSWindow.Level,
        collectionBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary],
        hasShadow: Bool = false,
        ignoresMouseEvents: Bool = false
    ) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = hasShadow
        window.ignoresMouseEvents = ignoresMouseEvents
        window.level = level
        window.collectionBehavior = collectionBehavior
    }
}
