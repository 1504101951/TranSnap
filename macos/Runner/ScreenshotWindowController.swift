import Cocoa
import CoreGraphics
import FlutterMacOS
import ImageIO
import Synchronization
import UniformTypeIdentifiers

private final class ScreenshotPixels {
    private static let frames = Mutex((next: Int64(0), images: [Int64: CGImage]()))
    let token: Int64

    init(_ image: CGImage) {
        token = Self.frames.withLock { frames in
            frames.next += 1
            frames.images[frames.next] = image
            return frames.next
        }
    }

    deinit {
        Self.frames.withLock { $0.images[token] = nil }
    }

    static func read(_ token: Int64) -> CFData? {
        let image = frames.withLock { $0.images[token] }
        return image?.dataProvider?.data
    }
}

@_cdecl("TranSnapCopyScreenshotPixels")
public func copyScreenshotPixels(_ token: Int64) -> Unmanaged<CFData>? {
    guard let pixels = ScreenshotPixels.read(token) else { return nil }
    return .passRetained(pixels)
}

final class ScreenshotWindowController: NSObject, NSWindowDelegate {
    private let pasteboard: NSPasteboard
    weak var bridge: MacPlatformBridge?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        super.init()
        keyRouter.onKeyEvent = { [weak self] event in
            self?.routeScreenshotKey(event) == true
        }
        keyRouter.onTapUnavailable = { [weak self] in
            guard let self else { return }
            self.message = "无法启用截图跨应用按键，请检查辅助功能权限后重新截图。"
            self.channel?.invokeMethod(AppConstants.screenshotChangedMethod, arguments: self.snapshot())
        }
    }
    private var engine: FlutterEngine?
    private var window: NSWindow?
    private var channel: FlutterMethodChannel?
    private var pendingStartup: WindowEngine.Startup?
    private var idleRelease: DispatchWorkItem?
    private var pendingCompact = false
    private var showRequested = false
    private var textInputActive = false
    private var hasNativeCursor = false
    private var capturing = false
    private var captureTask: Task<Void, Never>?
    private var sourceApplicationID: String?
    private var captureSources: [[String: Any]] = []
    private var targetPreviews: [NSWindow] = []
    private var previewSource: (kind: String, applicationID: String?)? {
        didSet {
            guard (oldValue == nil) != (previewSource == nil) else { return }
            MainActor.assumeIsolated { onCapturePreviewChanged?(hasCapturePreview) }
        }
    }

    var hasCapturePreview: Bool { previewSource != nil }

    private func clearTargetPreviews() {
        targetPreviews.forEach { $0.close() }
        targetPreviews.removeAll()
    }

    private func previewTarget(kind: String, applicationID: String?) {
        clearTargetPreviews()
        previewSource = (kind, applicationID)
        guard kind == CaptureTarget.application.rawValue else { return }
        let source = captureSources.first { $0["applicationID"] as? String == applicationID }
        let rects = (source?["windows"] as? [[String: CGFloat]])?.map {
            CGRect(x: $0["x"]!, y: $0["y"]!, width: $0["width"]!, height: $0["height"]!)
        }
        for screen in NSScreen.screens {
            let id = screen.displayID!
            guard id != selectedDisplayID else { continue }
            let panel = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            panel.identifier = AppConstants.captureControlWindowIdentifier
            panel.isReleasedWhenClosed = false
            OverlayWindowStyle.apply(panel, level: .statusBar, ignoresMouseEvents: true)
            let shade = CaptureShadeView(frame: NSRect(origin: .zero, size: screen.frame.size))
            shade.selection = shade.bounds
            let display = CGDisplayBounds(id)
            shade.contentRects = rects?.compactMap { rect in
                let clipped = rect.intersection(display)
                guard !clipped.isNull else { return nil }
                return CGRect(x: clipped.minX - display.minX, y: display.maxY - clipped.maxY,
                              width: clipped.width, height: clipped.height)
            }
            panel.contentView = shade
            targetPreviews.append(panel)
            panel.orderFrontRegardless()
        }
    }

    private var selectedDisplayID: CGDirectDisplayID = 0
    private var selectedScale: CGFloat = 1
    private var hasTranslationOverlays = false
    private var lastLoggedTranslationStatus: String?
    private var image: CGImage?
    private var sharedPixels: ScreenshotPixels?
    private var captureId: String? {
        didSet {
            hasTranslationOverlays = false
            sharedPixels = captureId == nil ? nil : image.map(ScreenshotPixels.init)
            guard let oldValue, oldValue != captureId else { return }
            bridge?.requestApplication(
                AppConstants.cancelScreenshotTranslationMethod, arguments: ["id": oldValue]
            ) { _ in }
        }
    }
    private static let staleCaptureFailure = FlutterError(
        code: AppConstants.staleCaptureError, message: "截图已关闭或被替换，请重新截图。", details: nil)
    private var capturedAt: Int64 = 0
    private var pixels = NSSize.zero
    private var displayFrame = NSRect(x: 0, y: 0, width: 1280, height: 800)
    private var initialCrop: NSRect?
    private var initialCropSelected = false
    private var message: String?
    private var freezeView = NSImageView()
    private var displaysFrozenScreen = true
    private let keyRouter = ScreenshotKeyRouter()
    let pins = PinOverlayController()
    var onCapturingChanged: ((Bool) -> Void)?
    var onFrozenEditorVisibleChanged: ((Bool) -> Void)?
    var onPrepareCapture: (@MainActor ([String: Any], Bool, MediaCaptureService.Region?) async throws -> Void)?
    var onPreviewLiveRegion: (@MainActor (NSScreen?) -> Void)?
    var onCancelLivePreview: (@MainActor () -> Void)?
    var onCapturePreviewChanged: (@MainActor (Bool) -> Void)?
    var onCaptureSources: (@MainActor (String?) async throws -> [[String: Any]])?
    var onActionCompleted: ((String) -> Void)?
    private var highlightedActionIds: [String] = []

    var liveCaptureID: String? { !capturing && displaysFrozenScreen && image != nil ? captureId : nil }

    func openImage() {
        guard !capturing, window?.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "打开图片进行标注、识别或翻译"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadImage { try Data(contentsOf: url) }
    }

    func openClipboardImage() {
        guard !capturing, window?.attachedSheet == nil else { return }
        guard let source = (pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first,
              let data = source.tiffRepresentation else {
            NSApp.activate()
            AlertPresenter.present(style: .informational, title: "剪贴板中没有可读取的图片", info: "请先复制图片，再从剪贴板打开。")
            return
        }
        loadImage { data }
    }

    func openDroppedImage(_ read: @escaping @Sendable () throws -> Data) {
        guard !capturing, window?.attachedSheet == nil else { return }
        loadImage(recognize: true, read)
    }

    private var recognizeOnOpen = false

    private func loadImage(recognize: Bool = false, _ read: @escaping @Sendable () throws -> Data) {
        MainActor.assumeIsolated { bridge?.capture.cancelCountdown() }
        cancelCapture()
        window?.orderOut(nil)
        displaysFrozenScreen = false
        recognizeOnOpen = recognize
        selectedDisplayID = 0
        selectedScale = NSScreen.main?.backingScaleFactor ?? 1
        displayFrame = NSScreen.main?.visibleFrame ?? displayFrame
        capturing = true
        onCapturingChanged?(true)
        captureTask = Task { @MainActor in
            defer {
                self.capturing = false
                self.captureTask = nil
                self.onCapturingChanged?(false)
            }
            let decoding = Task.detached { try Self.decodeImage(read()) }
            do {
                let decoded = try await withTaskCancellationHandler {
                    try await decoding.value
                } onCancel: { decoding.cancel() }
                try Task.checkCancellation()
                self.image = decoded
                self.pixels = NSSize(width: decoded.width, height: decoded.height)
                self.captureId = UUID().uuidString
                self.capturedAt = Int64(Date().timeIntervalSince1970 * 1000)
                self.initialCrop = NSRect(origin: .zero, size: self.pixels)
                self.initialCropSelected = true
                self.show(compact: false)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.message = error.localizedDescription
                self.show(compact: true)
            }
        }
    }

    static func decodeImage(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary),
              let context = CGContext(data: nil, width: decoded.width, height: decoded.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError,
                              userInfo: [NSLocalizedDescriptionKey: "无法解码图片，请选择系统支持的图片文件。"]) }
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
        try Task.checkCancellation()
        guard let image = context.makeImage() else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建图片像素。"])
        }
        return image
    }

    func closeForCapture() {
        if let window { window.close() }
        else {
            cancelCapture()
        }
    }

    func hideForCapture() {
        clearTargetPreviews()
        window?.orderOut(nil)
        onFrozenEditorVisibleChanged?(false)
    }

    func restoreAfterCapturePreparation() {
        guard liveCaptureID != nil else { return }
        if let source = previewSource { previewTarget(kind: source.kind, applicationID: source.applicationID) }
        onFrozenEditorVisibleChanged?(true)
        window?.makeKeyAndOrderFront(nil)
    }

    func capture(_ target: ScreenshotTarget = .pointerDisplay, tracking menu: NSMenu? = nil) {
        MainActor.assumeIsolated { bridge?.capture.cancelCountdown() }
        guard !capturing, window?.attachedSheet == nil else { return }
        captureId = nil
        displaysFrozenScreen = true
        capturing = true
        clearTargetPreviews()
        captureSources.removeAll()
        previewSource = nil
        sourceApplicationID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        onCapturingChanged?(true)
        if window?.isVisible == true {
            window?.orderOut(nil)
        }
        let captureStart = ContinuousClock.now
        captureTask = Task { @MainActor in
            defer {
                self.capturing = false
                self.captureTask = nil
                self.onCapturingChanged?(false)
            }
            let granted = await ScreenCaptureService.requestAccess()
            guard !Task.isCancelled else { return }
            guard granted else {
                self.image = nil
                self.captureId = nil
                self.initialCrop = nil
                self.message = AppConstants.screenRecordingRequiredMessage
                menu?.cancelTrackingWithoutAnimation()
                ScreenCaptureService.openScreenRecordingSettings()
                self.show(compact: true)
                return
            }
            do {
                let showsCursor = AppPreferencesSnapshot.current.screenshotIncludesCursor
                let frame = try await ScreenCaptureService.captureActiveDisplay(displayID: target.displayID, showsCursor: showsCursor)
                try Task.checkCancellation()
                menu?.cancelTrackingWithoutAnimation()
                let selection = target.selection(in: frame)
                self.selectedDisplayID = frame.displayID
                self.selectedScale = frame.scale
                self.image = frame.image
                self.captureId = UUID().uuidString
                self.capturedAt = Int64(Date().timeIntervalSince1970 * 1000)
                self.pixels = NSSize(width: frame.pixelWidth, height: frame.pixelHeight)
                self.displayFrame = frame.displayFrame
                self.initialCrop = selection.crop
                self.initialCropSelected = selection.selected
                self.message = nil
                let showStart = ContinuousClock.now
                self.show(compact: false)
                PerformanceLog.record("screenshot-show-sync", since: showStart)
                PerformanceLog.record("screenshot-to-show", since: captureStart)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.image = nil
                self.captureId = nil
                self.initialCrop = nil
                self.message = error.localizedDescription
                menu?.cancelTrackingWithoutAnimation()
                self.show(compact: true)
            }
        }
    }

    func cancelCapture() {
        pendingStartup?.cancel()
        pendingStartup = nil
        pendingCompact = false
        showRequested = false
        captureTask?.cancel()
        previewSource = nil
        clearTargetPreviews()
        captureSources.removeAll()
        if hasNativeCursor { NSCursor.arrow.set(); hasNativeCursor = false }
        removeScreenshotKeys()
        textInputActive = false
        image = nil
        captureId = nil
        message = nil
        initialCrop = nil
        freezeView.image = nil
        onFrozenEditorVisibleChanged?(false)
        channel?.invokeMethod(AppConstants.screenshotChangedMethod, arguments: snapshot())
    }

    func publishTranslation(_ state: [String: Any]) {
        guard let id = state["id"] as? String, id == captureId else { return }
        hasTranslationOverlays = (state["overlays"] as? [Any])?.isEmpty == false
        let status = state["status"] as? String ?? ""
        let key = "\(id)\n\(status)"
        if key != lastLoggedTranslationStatus {
            lastLoggedTranslationStatus = key
            let overlays = (state["overlays"] as? [Any])?.count ?? 0
            LiveRegionLog.note("screenshot status=\(status) phase=\(state["phase"] ?? "") overlays=\(overlays)")
        }
        for item in state["metrics"] as? [[String: Any]] ?? [] {
            let fields = ["blocks", "chars", "waitMs", "firstMs", "totalMs", "inflight", "outcome"]
                .map { "\($0)=\(item[$0] ?? "")" }
                .joined(separator: " ")
            LiveRegionLog.note("screenshot batch \(fields)")
        }
        channel?.invokeMethod(AppConstants.publishScreenshotTranslationMethod, arguments: state)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    func shutdown() {
        cancelCapture()
        releaseEngine()
        pins.closeAll()
    }

    private func releaseEngine() {
        idleRelease?.cancel()
        idleRelease = nil
        if let window { DockPresence.leave(window) }
        window?.delegate = nil
        window?.close()
        freezeView.removeFromSuperview()
        freezeView = NSImageView()
        channel?.setMethodCallHandler(nil)
        WindowEngine.shutDown(engine)
        window?.contentViewController = nil
        window = nil
        engine = nil
        channel = nil
    }

    func isCurrentCapture(_ id: String) -> Bool {
        captureId == id
    }

    private func recordHistory(id: String, payload: Data) {
        let arguments: [String: Any] = [
            "id": id, "bytes": FlutterStandardTypedData(bytes: payload), "capturedAt": capturedAt,
        ]
        bridge?.requestApplication(AppConstants.screenshotHistoryRecordingMethod) { [weak self] enabled in
            guard enabled as? Bool == true else { return }
            self?.bridge?.requestApplication(
                AppConstants.recordScreenshotHistoryMethod, arguments: arguments
            ) { _ in }
        }
    }

    private func snapshot() -> [String: Any] {
        var value: [String: Any] = [
            "canCaptureMedia": displaysFrozenScreen && image != nil,
            AppConstants.capabilitiesMethod: AppConstants.platformCapabilities,

            "directory": AppPreferences.store.string(forKey: AppConstants.screenshotSaveDirectoryKey) ?? "",
            "screenAccess": ScreenCaptureService.isAuthorized(),
            "capturedAt": capturedAt,
            "width": pixels.width,
            "height": pixels.height,
            "captureDisplayX": CGDisplayBounds(selectedDisplayID).minX,
            "captureDisplayY": CGDisplayBounds(selectedDisplayID).minY,
            "displayX": displayFrame.origin.x,
            "displayY": displayFrame.origin.y,
            "displayWidth": displayFrame.width,
            "displayHeight": displayFrame.height,
        ]
        if let screen = NSScreen.screens.first(where: { $0.displayID == selectedDisplayID }), displaysFrozenScreen {
            value["toolbarSafeX"] = screen.visibleFrame.minX - displayFrame.minX
            value["toolbarSafeY"] = displayFrame.maxY - screen.visibleFrame.maxY
            value["toolbarSafeWidth"] = screen.visibleFrame.width
            value["toolbarSafeHeight"] = screen.visibleFrame.height
        }
        if !displaysFrozenScreen {
            value["imageScale"] = selectedScale
            value["recognizeOnOpen"] = recognizeOnOpen
        }
        if let image, let captureId, let sharedPixels {
            value["id"] = captureId
            value[AppConstants.screenshotPixelTokenKey] = sharedPixels.token
            value["rowBytes"] = image.bytesPerRow
        }
        if let initialCrop {
            value["cropX"] = initialCrop.origin.x
            value["cropY"] = initialCrop.origin.y
            value["cropWidth"] = initialCrop.width
            value["cropHeight"] = initialCrop.height
            value["cropSelected"] = initialCropSelected
        }
        if let message { value["error"] = message }
        value.merge(toolbarPreferences()) { _, current in current }
        return value
    }

    private func toolbarPreferences() -> [String: Any] {
        AppPreferencesSnapshot.current.toolbarPayload
            .merging([
                AppConstants.stickerDirectoryKey: AppConstants.stickersURL.path,
                AppConstants.screenshotToolbarHighlightedKey: highlightedActionIds,
            ]) { current, _ in current }
    }

    func setHighlightedActions(_ ids: [String]) {
        guard highlightedActionIds != ids else { return }
        highlightedActionIds = ids
        toolbarPreferencesChanged()
    }

    func toolbarPreferencesChanged() {
        channel?.invokeMethod(AppConstants.screenshotToolbarChangedMethod, arguments: toolbarPreferences())
    }

    func seedCaptureForTesting(image: CGImage, id: String, width: CGFloat = 1, height: CGFloat = 1, showEditor: Bool = false) {
        self.displaysFrozenScreen = true
        self.image = image
        self.captureId = id
        self.pixels = NSSize(width: width, height: height)
        self.capturedAt = Int64(Date().timeIntervalSince1970 * 1000)
        self.message = nil
        if showEditor { show(compact: false) }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.argumentsDictionary
        switch call.method {
        case AppConstants.previewCaptureTargetMethod:
            guard let id = args["id"] as? String, id == liveCaptureID,
                  let expanded = args["expanded"] as? Bool,
                  let kind = args["kind"] as? String,
                  CaptureTarget(rawValue: kind) != nil else {
                result(FlutterMethodCall.badArgs("录制预览已失效。"))
                return
            }
            if expanded {
                previewTarget(kind: kind, applicationID: args["applicationID"] as? String)
            } else {
                previewSource = nil
                clearTargetPreviews()
            }
            result(nil)
        case AppConstants.captureSourcesMethod:
            guard let id = args["id"] as? String, id == liveCaptureID,
                  let sources = onCaptureSources else {
                result(FlutterMethodCall.badArgs("请在当前屏幕截图中选择录制应用。"))
                return
            }
            Task { @MainActor in
                do {
                    let values = try await sources(sourceApplicationID)
                    guard id == self.liveCaptureID else { throw CancellationError() }
                    self.captureSources = values
                    result(values)
                } catch {
                    result(FlutterError(code: AppConstants.captureFailedError, message: error.localizedDescription, details: nil))
                }
            }
        case AppConstants.previewLiveRegionMethod:
            guard let id = args["id"] as? String, id == liveCaptureID else {
                result(FlutterMethodCall.badArgs("请在当前屏幕截图中开始实时翻译。"))
                return
            }
            let screen = window?.screen
            Task { @MainActor in self.onPreviewLiveRegion?(screen) }
            result(nil)
        case AppConstants.cancelLivePreviewMethod:
            Task { @MainActor in self.onCancelLivePreview?() }
            result(nil)
        case AppConstants.prepareCaptureMethod:
            guard !capturing, let id = args["id"] as? String, id == liveCaptureID,
                  let kind = args["kind"] as? String, [CaptureTarget.region.rawValue, CaptureTarget.display.rawValue, CaptureTarget.application.rawValue].contains(kind),
                  let scrolling = args["scrolling"] as? Bool, !scrolling || kind == CaptureTarget.region.rawValue,
                  scrolling || args["live"] as? Bool == true || AppConstants.recordingDelays.contains(args["delay"] as? Int ?? -1),
                  let prepare = onPrepareCapture else {
                result(FlutterMethodCall.badArgs("请在当前屏幕截图中选择采集工具。"))
                return
            }
            Task { @MainActor in
                guard id == self.liveCaptureID else {
                    result(FlutterMethodCall.badArgs("截图已变化，请重新选择采集工具。"))
                    return
                }
                do {
                    var source = args
                    source["sourceID"] = selectedDisplayID
                    try await prepare(source, scrolling, kind == CaptureTarget.region.rawValue ? captureRegion(args) : nil)
                    if args["live"] as? Bool == true {
                        self.onActionCompleted?(AppConstants.screenshotLiveAction)
                    }
                    result(nil)
                } catch {
                    result(FlutterError(code: AppConstants.captureFailedError, message: error.localizedDescription, details: nil))
                }
            }
        case AppConstants.setResizeCursorMethod:
            let position: NSCursor.FrameResizePosition
            switch args["direction"] as? String {
            case AppConstants.resizeNorthWestSouthEast: position = .topLeft
            case AppConstants.resizeNorthEastSouthWest: position = .topRight
            default:
                result(FlutterMethodCall.badArgs("无效的拉伸光标方向。"))
                return
            }
            guard window?.isVisible == true else { result(nil); return }
            NSCursor.frameResize(position: position, directions: .all).set()
            hasNativeCursor = true
            result(nil)
        case AppConstants.setBrushCursorMethod:
            guard let diameter = args["diameter"] as? Double, diameter > 0 else {
                result(FlutterMethodCall.badArgs("无效的画笔光标直径。"))
                return
            }
            guard window?.isVisible == true else { result(nil); return }
            Self.brushCursor(diameter: CGFloat(diameter), argb: (args["color"] as? NSNumber)?.uint32Value).set()
            hasNativeCursor = true
            result(nil)
        case AppConstants.perfMarkMethod:
            guard let stage = args["stage"] as? String,
                  let ms = (args["ms"] as? NSNumber)?.doubleValue else {
                result(FlutterMethodCall.badArgs("perfMark 需要 stage/ms"))
                return
            }
            PerformanceLog.note(stage, milliseconds: ms)
            result(nil)
        case AppConstants.openStickerSettingsMethod:
            closeForCapture()
            MainActor.assumeIsolated { StatusBarController.shared.showSettings?() }
            result(nil)
        case AppConstants.saveDrawingPreferencesMethod:
            bridge?.routeWindowRequest(call, result: result)
        case AppConstants.saveRecordingOptionsMethod:
            bridge?.routeWindowRequest(call) { value in
                if !(value is FlutterError) { MainActor.assumeIsolated { StatusBarController.shared.refreshSettings?() } }
                result(value)
            }
        case AppConstants.getScreenshotMethod:
            result(snapshot())
        case AppConstants.showRecognizedTextMethod:
            guard let id = args["id"] as? String, id == captureId else { result(Self.staleCaptureFailure); return }
            guard let text = args["text"] as? String, let codes = args["codes"] as? [[String: String]] else {
                result(FlutterMethodCall.badArgs("缺少识别结果。")); return
            }
            let point = NSEvent.mouseLocation
            bridge?.emitSelectionCaptured(text: text, gesture: AppConstants.showRecognizedTextMethod,
                x: point.x, y: point.y, sourcePID: ProcessInfo.processInfo.processIdentifier,
                sourceAppName: nil, captureId: id, codes: codes)
            result(nil)
        case AppConstants.recognizeBlocksMethod:
            guard let id = args["id"] as? String, id == captureId else {
                result(Self.staleCaptureFailure)
                return
            }
            guard let payload = (args["bytes"] as? FlutterStandardTypedData)?.data else {
                result(FlutterMethodCall.badArgs("缺少识别图片。"))
                return
            }
            Task { @MainActor in
                let started = ContinuousClock.now
                defer { PerformanceLog.record("screenshot-ocr-blocks", since: started) }
                do {
                    let blocks = try await Task.detached { try await ScreenCaptureService.recognizeBlocks(png: payload) }.value
                    LiveRegionLog.note("screenshot ocr ms=\(Self.milliseconds(since: started)) paragraphs=\(blocks.count)")
                    guard id == self.captureId else {
                        result(Self.staleCaptureFailure)
                        return
                    }
                    result(blocks.map(\.channelValue))
                } catch {
                    LiveRegionLog.note("screenshot ocr ms=\(Self.milliseconds(since: started)) failed")
                    result(FlutterError(code: AppConstants.ocrFailedError, message: error.localizedDescription, details: nil))
                }
            }
        case AppConstants.recognizeTextMethod:
            guard let id = args["id"] as? String, id == captureId else {
                result(Self.staleCaptureFailure)
                return
            }
            guard let payload = (args["bytes"] as? FlutterStandardTypedData)?.data else {
                result(FlutterMethodCall.badArgs("缺少识别图片。"))
                return
            }
            Task { @MainActor in
                let started = ContinuousClock.now
                defer { PerformanceLog.record("screenshot-ocr-text", since: started) }
                do {
                    let image = try await Task.detached { try ScreenCaptureService.decodeImage(png: payload) }.value
                    async let text = ScreenCaptureService.recognizeText(image: image)
                    async let codes = ScreenCaptureService.detectCodes(image: image)
                    let recognizedText = try await text
                    let detectedCodes = try await codes
                    guard id == self.captureId else {
                        result(Self.staleCaptureFailure)
                        return
                    }
                    result(["text": recognizedText, "codes": detectedCodes])
                    self.onActionCompleted?(AppConstants.screenshotOcrCopyAction)
                } catch {
                    result(FlutterError(code: AppConstants.ocrFailedError, message: error.localizedDescription, details: nil))
                }
            }
        case AppConstants.openLinkMethod:
            guard let id = args["id"] as? String, id == captureId else {
                result(Self.staleCaptureFailure)
                return
            }
            WebLink.open(args["url"] as? String, result: result)
        case AppConstants.copyTextMethod:
            guard let text = args["text"] as? String, !text.isEmpty else {
                result(FlutterError(code: AppConstants.ocrEmptyError, message: "没有可复制的文字。", details: nil))
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            result(nil)
        case AppConstants.prewarmTranslationMethod:
            bridge?.requestApplication(
                AppConstants.prewarmTranslationMethod, arguments: nil, result: result
            )
        case AppConstants.translateScreenshotBlocksMethod:
            guard let id = args["id"] as? String, id == captureId else {
                result(Self.staleCaptureFailure); return
            }
            guard let blocks = args["blocks"] as? [[String: Any]] else {
                result(FlutterMethodCall.badArgs("缺少识别段落。"))
                return
            }
            LiveRegionLog.note("screenshot translate start paragraphs=\(blocks.count)")
            let started = ContinuousClock.now
            bridge?.requestApplication(
                AppConstants.translateScreenshotBlocksMethod,
                arguments: ["id": id, "blocks": blocks]
            ) { reply in
                let outcome = reply is FlutterError ? "failed" : "accepted"
                LiveRegionLog.note("screenshot translate \(outcome) ms=\(Self.milliseconds(since: started))")
                if !(reply is FlutterError) {
                    Task { @MainActor in self.onActionCompleted?(AppConstants.screenshotOcrTranslateAction) }
                }
                result(reply)
            }
        case AppConstants.closeScreenshotMethod:
            closeForCapture(); result(nil)
        case AppConstants.requestScreenAccessMethod:
            Task { @MainActor in
                let granted = await ScreenCaptureService.requestAccess()
                if !granted {
                    ScreenCaptureService.openScreenRecordingSettings()
                }
                result(self.snapshot())
            }
        case AppConstants.copyScreenshotMethod, AppConstants.saveScreenshotMethod, AppConstants.pinScreenshotMethod:
            export(call.method, arguments: args, result: result)
        case AppConstants.screenshotTextInputMethod:
            guard let active = args["active"] as? Bool else {
                result(FlutterMethodCall.badArgs("缺少文字编辑状态。"))
                return
            }
            if let id = args["id"] as? String, id == captureId {
                textInputActive = active
            }
            result(nil)
        case AppConstants.revealFileMethod:
            guard let path = args["path"] as? String else {
                result(FlutterMethodCall.badArgs("缺少文件路径。"))
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func export(_ method: String, arguments args: [String: Any], result: @escaping FlutterResult) {
        guard let id = args["id"] as? String, id == captureId else {
            result(Self.staleCaptureFailure)
            return
        }
        guard let rgba = (args[AppConstants.screenshotRGBAKey] as? FlutterStandardTypedData)?.data,
              let width = args[AppConstants.screenshotWidthKey] as? Int, width > 0,
              let height = args[AppConstants.screenshotHeightKey] as? Int, height > 0,
              width <= Int.max / height / 4, rgba.count == width * height * 4 else {
            result(FlutterMethodCall.badArgs("截图像素数据与宽高不匹配。"))
            return
        }
        let exportStart = ContinuousClock.now
        let saving = method == AppConstants.saveScreenshotMethod
        let copying = method == AppConstants.copyScreenshotMethod
        let copies = copying || (saving && args["copy"] as? Bool == true)
        let name = args["name"] as? String ?? "screenshot.png"
        let basePath = saving ? AppPreferences.store.string(forKey: AppConstants.screenshotSaveDirectoryKey) : nil
        var origin: NSPoint?
        if method == AppConstants.pinScreenshotMethod {
            guard let x = args["x"] as? NSNumber, let y = args["y"] as? NSNumber else {
                result(FlutterMethodCall.badArgs("贴图缺少选区坐标。"))
                return
            }
            origin = NSPoint(x: x.doubleValue, y: y.doubleValue)
        }
        let encoding = Task.detached(priority: .userInitiated) {
            let start = ContinuousClock.now
            defer { PerformanceLog.record("export-encode", since: start) }
            guard let provider = CGDataProvider(data: rgba as CFData),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let image = CGImage(
                    width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
                  ) else { throw PNGEncoding.failure }
            return try PNGEncoding.data(image)
        }
        Task { @MainActor in
            defer {
                if copying { PerformanceLog.record("export-copy", since: exportStart) }
                if saving { PerformanceLog.record("export-save", since: exportStart) }
            }
            let encoded = await encoding.result
            guard id == self.captureId else {
                result(Self.staleCaptureFailure)
                return
            }
            guard case let .success(payload) = encoded else {
                result(FlutterError(code: copying ? AppConstants.copyFailedError : AppConstants.saveFailedError,
                                    message: PNGEncoding.failure.localizedDescription, details: nil))
                return
            }
            var reply: String?
            if saving {
                do {
                    let url = try await Task.detached {
                        let directory = try ScreenshotStorage.datedDirectory(basePath: basePath, category: .screenshot)
                        return try ScreenshotStorage.save(payload, directory: directory, name: name)
                    }.value
                    guard id == self.captureId else { result(url.path); return }
                    reply = url.path
                } catch {
                    result(FlutterError(code: AppConstants.saveFailedError, message: error.localizedDescription, details: nil))
                    return
                }
            }
            if copies, !PNGPasteboard.write(payload, to: self.pasteboard) {
                result(FlutterError(code: AppConstants.copyFailedError, message: "无法复制截图，请重试。", details: nil))
                return
            }
            if let origin {
                guard let pinId = self.pins.pin(png: payload, origin: origin) else {
                    result(FlutterError(code: AppConstants.saveFailedError, message: "无法解码贴图内容，请重试。", details: nil))
                    return
                }
                self.window?.orderOut(nil)
                reply = pinId
            }
            self.recordHistory(id: id, payload: payload)
            result(reply)
        }
    }

    private func show(compact: Bool) {
        pendingCompact = compact
        let overlay = compact || displaysFrozenScreen
        if engine == nil {
            showRequested = true
            guard pendingStartup == nil else { return }
            startEngine()
            return
        }
        if let old = window, old.styleMask.contains(.nonactivatingPanel) != overlay {
            let content = old.contentViewController!
            old.contentViewController = nil
            old.delegate = nil
            DockPresence.leave(old)
            old.close()
            window = makeWindow(content: content, overlay: overlay)
        }
        let frame = compact
            ? NSRect(x: displayFrame.midX - 220, y: displayFrame.midY - 90, width: 440, height: 180)
            : overlay ? displayFrame : Self.imageResultFrame(pixels: pixels, scale: selectedScale, visible: displayFrame)
        if let window {
            if !overlay {
                window.title = pixels.width > 0 && pixels.height > 0
                    ? "图片 · \(Int(pixels.width)) × \(Int(pixels.height))" : "图片"
                window.contentMinSize = AppConstants.longScreenshotResultMinimumSize
            }
            NativeGlassFactory.applyAppearance(to: window)
            window.setFrame(frame, display: true)
        }
        installFreezeImage(compact: compact)
        window?.displayIfNeeded()
        channel?.invokeMethod(AppConstants.screenshotChangedMethod, arguments: snapshot())
        onFrozenEditorVisibleChanged?(displaysFrozenScreen && !compact)
        if overlay {
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
            window?.orderFrontRegardless()
            window?.makeKey()
        } else if let window {
            WindowEngine.present(window)
        }
        installScreenshotKeys()
    }

    private func scheduleIdleRelease() {
        idleRelease?.cancel()
        let release = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.idleRelease = nil
            guard self.pendingStartup == nil, !self.capturing, !self.showRequested, self.captureId == nil,
                  self.window?.isVisible != true else { return }
            self.releaseEngine()
        }
        idleRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + AppConstants.screenshotEngineIdleReleaseDelay, execute: release)
    }

    func prewarm() {
        guard engine == nil, pendingStartup == nil else { return }
        startEngine()
    }

    private func startEngine() {
        pendingStartup = WindowEngine.start(
            name: AppConstants.screenshotEngineName, entrypoint: AppConstants.screenshotEntrypoint,
            channel: AppConstants.screenshotChannel,
            handler: { [weak self] call, result in self?.handle(call, result: result) },
            completion: { [weak self] started in
                guard let self else { return }
                self.pendingStartup = nil
                guard let started else {
                    self.cancelCapture()
                    WindowEngine.reportStartFailure("截图预览")
                    return
                }
                self.engine = started.engine
                self.channel = started.channel
                let flutter = started.flutter
                flutter.view.wantsLayer = true
                flutter.view.layer?.isOpaque = false
                flutter.view.layer?.backgroundColor = CGColor.clear
                self.window = self.makeWindow(
                    content: flutter,
                    overlay: self.showRequested ? self.pendingCompact || self.displaysFrozenScreen : true)
                self.freezeView.imageScaling = .scaleAxesIndependently
                self.freezeView.wantsLayer = true
                if !self.showRequested { self.scheduleIdleRelease() }
                guard self.showRequested, !self.capturing else { return }
                self.showRequested = false
                self.show(compact: self.pendingCompact)
            })
    }

    private func makeWindow(content: NSViewController, overlay: Bool) -> ScreenshotPanel {
        let style: NSWindow.StyleMask = overlay
            ? [.borderless, .fullSizeContentView, .nonactivatingPanel] : AppConstants.captureResultWindowStyle
        let panel = ScreenshotPanel(contentRect: displayFrame, styleMask: style, backing: .buffered, defer: false)
        panel.identifier = AppConstants.captureControlWindowIdentifier
        panel.onEscape = { [weak self] in
            self?.channel?.invokeMethod(AppConstants.escapePressedMethod, arguments: nil)
        }
        panel.onUndo = { [weak self] in self?.channel?.invokeMethod(AppConstants.undoPressedMethod, arguments: nil) }
        panel.onRedo = { [weak self] in self?.channel?.invokeMethod(AppConstants.redoPressedMethod, arguments: nil) }
        panel.title = overlay ? "" : (pixels.width > 0 && pixels.height > 0
            ? "图片 · \(Int(pixels.width)) × \(Int(pixels.height))" : "图片")
        panel.isFloatingPanel = overlay
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        if overlay {
            OverlayWindowStyle.apply(panel, level: .statusBar)
        } else {
            panel.level = .normal
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isOpaque = true
            panel.hasShadow = true
            panel.backgroundColor = NSColor(name: nil) { appearance in
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let value: CGFloat = dark ? 28.0 / 255.0 : 233.0 / 255.0
                return NSColor(srgbRed: value, green: value, blue: value, alpha: 1)
            }
            panel.contentMinSize = AppConstants.longScreenshotResultMinimumSize
        }
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentViewController = content
        NativeGlassFactory.applyAppearance(to: panel)
        return panel
    }

    static func imageResultFrame(pixels: NSSize, scale: CGFloat, visible: NSRect) -> NSRect {
        let style = AppConstants.captureResultWindowStyle
        let available = NSWindow.contentRect(forFrameRect: visible, styleMask: style)
        let reservedWidth = AppConstants.resultWindowCanvasPadding * 2
        let reservedHeight = AppConstants.resultWindowCanvasPadding * 2 + AppConstants.resultWindowBarHeight
        let minSize = AppConstants.longScreenshotResultMinimumSize
        let size = NSSize(width: min(available.width, max(minSize.width, pixels.width / scale + reservedWidth)),
                          height: min(available.height, max(minSize.height, pixels.height / scale + reservedHeight)))
        let frame = NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: size), styleMask: style)
        return NSRect(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2,
                      width: frame.width, height: frame.height)
    }

    private func installFreezeImage(compact: Bool) {
        guard let host = window?.contentView else { return }
        freezeView.frame = host.bounds
        freezeView.autoresizingMask = [.width, .height]
        if freezeView.superview !== host {
            host.addSubview(freezeView, positioned: .below, relativeTo: nil)
        }
        guard !compact, displaysFrozenScreen, let image else {
            freezeView.image = nil
            freezeView.isHidden = true
            return
        }
        freezeView.isHidden = false
        freezeView.image = NSImage(cgImage: image, size: displayFrame.size)
    }

    private func captureRegion(_ args: [String: Any]) throws -> MediaCaptureService.Region {
        guard let x = args["x"] as? Double, let y = args["y"] as? Double,
              let width = args["width"] as? Double, let height = args["height"] as? Double,
              [x, y, width, height].allSatisfy({ $0.isFinite }), x >= 0, y >= 0,
              width >= 32, height >= 64, x + width <= pixels.width, y + height <= pixels.height else {
            throw GIFExporter.ExportError(message: "请在单个显示器内选择至少32×64像素的区域。")
        }
        return MediaCaptureService.Region(displayID: selectedDisplayID,
            rect: CGRect(x: x, y: y, width: width, height: height), scale: selectedScale,
            edges: .init(top: 0, bottom: 0, automatic: true))
    }

    static func brushCursor(diameter: CGFloat, argb: UInt32?) -> NSCursor {
        let border: CGFloat = argb == nil ? 2 : 1
        let side = diameter + border * 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let circle = NSRect(x: border, y: border, width: diameter, height: diameter)
            if let argb {
                NSColor(srgbRed: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                        blue: CGFloat(argb & 0xFF) / 255, alpha: 1).setFill()
                NSBezierPath(ovalIn: circle).fill()
            } else {
                let outer = NSBezierPath(ovalIn: circle.insetBy(dx: -1.5, dy: -1.5))
                outer.lineWidth = 1
                NSColor.black.setStroke()
                outer.stroke()
            }
            let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -0.5, dy: -0.5))
            ring.lineWidth = 1
            NSColor.white.setStroke()
            ring.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }

    static func toolbarSlot(for binding: SelectionMonitor.HotKeyBinding) -> (modifiers: Int, digit: Int)? {
        ScreenshotKeyRouter.toolbarSlot(for: binding)
    }

    func filterScreenshotEvent(_ event: CGEvent) -> CGEvent? {
        ScreenshotKeyRouter.filter(event) { [weak self] key in
            self?.routeScreenshotKey(key) == true
        }
    }

    func handleGlobalHotKey(_ binding: SelectionMonitor.HotKeyBinding) -> Bool {
        guard window?.isVisible == true,
              window?.attachedSheet == nil,
              displaysFrozenScreen || window?.isKeyWindow == true,
              !textInputActive,
              let id = captureId,
              let slot = Self.toolbarSlot(for: binding) else {
            return false
        }
        channel?.invokeMethod(
            AppConstants.screenshotToolbarSlotMethod,
            arguments: ["id": id, "modifiers": slot.modifiers, "digit": slot.digit]
        )
        return true
    }

    func routeScreenshotKey(_ event: NSEvent) -> Bool {
        guard window?.isVisible == true, window?.attachedSheet == nil,
              displaysFrozenScreen || window?.isKeyWindow == true else { return false }
        if let id = captureId, bridge?.recognitionCaptureId == id {
            if event.type == .keyDown && event.keyCode == AppConstants.escapeKeyCode {
                bridge?.invalidateSelection(eventType: AppConstants.escapePressedMethod)
                return true
            }
            return event.type == .keyDown && [AppConstants.returnKeyCode, AppConstants.keypadEnterKeyCode].contains(event.keyCode)
        }
        if !textInputActive, hasTranslationOverlays, let id = captureId, event.charactersIgnoringModifiers == " " {
            channel?.invokeMethod(AppConstants.peekScreenshotOriginalMethod, arguments: ["id": id, "held": event.type == .keyDown])
            return true
        }
        guard event.type == .keyDown else { return false }
        if textInputActive && event.keyCode != AppConstants.escapeKeyCode { return false }
        if [AppConstants.returnKeyCode, AppConstants.keypadEnterKeyCode, AppConstants.tabKeyCode].contains(event.keyCode),
           let input = window?.firstResponder as? NSTextInputClient, input.hasMarkedText() {
            return false
        }
        if [AppConstants.returnKeyCode, AppConstants.keypadEnterKeyCode].contains(event.keyCode),
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           let id = captureId {
            if !event.isARepeat {
                channel?.invokeMethod(AppConstants.confirmScreenshotMethod, arguments: ["id": id])
            }
            return true
        }
        if event.keyCode == AppConstants.escapeKeyCode {
            (window as? ScreenshotPanel)?.onEscape?()
            return true
        }
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            if event.modifierFlags.contains(.shift) {
                (window as? ScreenshotPanel)?.onRedo?()
            } else {
                (window as? ScreenshotPanel)?.onUndo?()
            }
            return true
        }
        if let direction = AppConstants.arrowKeyDirections[event.keyCode],
           event.modifierFlags.intersection([.command, .control]).isEmpty,
           let id = captureId {
            channel?.invokeMethod(AppConstants.nudgeScreenshotCropMethod, arguments: [
                "id": id, "dx": direction.dx, "dy": direction.dy,
                "shift": event.modifierFlags.contains(.shift),
                "option": event.modifierFlags.contains(.option),
            ])
            return true
        }
        if AppConstants.deleteKeyCodes.contains(event.keyCode),
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let id = captureId {
            if !event.isARepeat {
                channel?.invokeMethod(AppConstants.deleteScreenshotSelectionMethod, arguments: ["id": id])
            }
            return true
        }
        if event.keyCode == AppConstants.tabKeyCode,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           let id = captureId {
            if !event.isARepeat {
                channel?.invokeMethod(AppConstants.screenshotToolbarTabMethod, arguments: ["id": id])
            }
            return true
        }
        guard let id = captureId,
              let slot = AppConstants.screenshotToolbarSlotKeyCodes.firstIndex(of: event.keyCode),
              !event.modifierFlags.contains(.shift) else {
            return false
        }
        let flags = event.modifierFlags
        let modifiers = (flags.contains(.control) ? 1 : 0)
            | (flags.contains(.option) ? 2 : 0)
            | (flags.contains(.command) ? 8 : 0)
        if !event.isARepeat {
            channel?.invokeMethod(
                AppConstants.screenshotToolbarSlotMethod,
                arguments: ["id": id, "modifiers": modifiers, "digit": slot + 1]
            )
        }
        return true
    }

    private func installScreenshotKeys() {
        keyRouter.install(global: displaysFrozenScreen)
    }

    private func removeScreenshotKeys() {
        keyRouter.remove()
    }

    deinit {
        keyRouter.remove()
    }
}

final class ScreenshotPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == AppConstants.escapeKeyCode {
            onEscape?()
            return
        }
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            if event.modifierFlags.contains(.shift) {
                onRedo?()
            } else {
                onUndo?()
            }
            return
        }
        super.keyDown(with: event)
    }
}

extension ScreenshotWindowController {
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { DockPresence.leave(window) }
        cancelCapture()
        scheduleIdleRelease()
    }
}

enum ScreenshotTarget {
    case pointerDisplay
    case display(CGDirectDisplayID)

    var displayID: CGDirectDisplayID? {
        switch self {
        case .pointerDisplay: nil
        case .display(let id): id
        }
    }

    func selection(in frame: ScreenCaptureService.FreezeFrame) -> (crop: NSRect?, selected: Bool) {
        switch self {
        case .pointerDisplay:
            return (frame.windowCrop, false)
        case .display:
            return (NSRect(x: 0, y: 0, width: frame.pixelWidth, height: frame.pixelHeight), true)
        }
    }
}
