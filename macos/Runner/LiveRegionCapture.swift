import AppKit
import ScreenCaptureKit

private struct LiveCaptureSlice: @unchecked Sendable {
    let filter: SCContentFilter
    let config: SCStreamConfiguration
    let bounds: NSRect
    let displayID: CGDirectDisplayID
}

@MainActor
final class LiveRegionCapture {
    var onRecognized: ((Int, [ScreenCaptureService.OCRBlock]?, String?) -> Void)?
    var onUnavailable: ((String) -> Void)?
    var onFrame: ((NSRect) -> Void)?

    private final class ObserverBag {
        private var entries: [(NotificationCenter, NSObjectProtocol)] = []

        func add(_ center: NotificationCenter, token: NSObjectProtocol) {
            entries.append((center, token))
        }

        func clear() {
            for (center, token) in entries {
                center.removeObserver(token)
            }
            entries.removeAll()
        }

        deinit { clear() }
    }

    private let background = CGColor(gray: 0, alpha: 1)
    private var acceptedGeneration = 0
    private var captureTask: Task<Void, Never>?
    private var running = false
    private var targetDisplayID: CGDirectDisplayID?
    private let observers = ObserverBag()

    func start(
        source: [String: Any],
        region: MediaCaptureService.Region?,
        generation: Int
    ) async throws {
        try DisplayCapture.requireAuthorization()
        captureTask?.cancel()
        captureTask = nil
        acceptedGeneration = generation
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let kind = source["kind"] as? String else {
            throw GIFExporter.ExportError(message: "缺少采集方式。")
        }
        let built = try await build(kind: kind, source: source, region: region, content: content)
        targetDisplayID = built.displayID
        onFrame?(built.shade)
        running = true
        observeSystem()
        let isApplication = kind == CaptureTarget.application.rawValue
        var slices = built.slices
        var excludedIDs = built.excludedIDs
        if !isApplication {
            let currentExcluded = DisplayCapture.excludedWindowIDs(includingLiveOverlay: true)
            if currentExcluded != excludedIDs {
                let refreshed = try await Self.refreshSlices(slices)
                slices = refreshed.slices
                excludedIDs = refreshed.excludedIDs
            }
        }
        let initialSlices = slices
        let initialExcluded = excludedIDs
        captureTask = Task.detached { [weak self] in
            var activeSlices = initialSlices
            var activeExcluded = initialExcluded
            let clock = ContinuousClock()
            var recognizedFrames: [Data]?
            while !Task.isCancelled {
                let started = clock.now
                let nextCapture = started.advanced(by: .milliseconds(AppConstants.liveCaptureMinIntervalMs))
                do {
                    if !isApplication {
                        let currentExcluded = await MainActor.run {
                            DisplayCapture.excludedWindowIDs(includingLiveOverlay: true)
                        }
                        if currentExcluded != activeExcluded {
                            let refreshed = try await Self.refreshSlices(activeSlices)
                            activeSlices = refreshed.slices
                            activeExcluded = refreshed.excludedIDs
                        }
                    }
                    var captured: [(slice: LiveCaptureSlice, image: CGImage)] = []
                    for slice in activeSlices {
                        try Task.checkCancellation()
                        let image = try await SCScreenshotManager.captureImage(
                            contentFilter: slice.filter,
                            configuration: slice.config
                        )
                        guard image.width > 0, image.height > 0 else { continue }
                        captured.append((slice, image))
                    }
                    try Task.checkCancellation()
                    let frames = captured.compactMap { $0.image.dataProvider?.data as Data? }
                    let unchanged = frames.count == captured.count && frames == recognizedFrames
                    if !unchanged {
                        var blocks: [ScreenCaptureService.OCRBlock] = []
                        var pixels = 0
                        for (slice, image) in captured {
                            try Task.checkCancellation()
                            let found = try await ScreenCaptureService.recognizeParagraphs(image: image)
                            pixels += image.width * image.height
                            blocks += Self.screenBlocks(
                                found,
                                pixelSize: CGSize(width: image.width, height: image.height),
                                bounds: slice.bounds
                            )
                        }
                        let ordered = Self.readingOrder(blocks)
                        let elapsed = started.duration(to: clock.now).components
                        let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
                        LiveRegionLog.note("ocr ms=\(Int(milliseconds)) pixels=\(pixels) paragraphs=\(ordered.count)")
                        let active = await MainActor.run { [weak self] () -> Bool in
                            guard let self,
                                  generation == self.acceptedGeneration,
                                  self.running else { return false }
                            self.onRecognized?(generation, ordered, nil)
                            return true
                        }
                        guard active else { break }
                        recognizedFrames = frames
                    }
                } catch is CancellationError {
                    break
                } catch {
                    recognizedFrames = nil
                    let active = await MainActor.run { [weak self] () -> Bool in
                        guard let self,
                              generation == self.acceptedGeneration,
                              self.running else { return false }
                        self.onRecognized?(generation, nil, error.localizedDescription)
                        return true
                    }
                    guard active else { break }
                }
                let remaining = clock.now.duration(to: nextCapture)
                if remaining > .zero {
                    do {
                        try await Task.sleep(for: remaining)
                    } catch {
                        break
                    }
                }
            }
        }
    }

    nonisolated static func screenBlocks(
        _ found: [ScreenCaptureService.OCRBlock],
        pixelSize: CGSize,
        bounds: NSRect
    ) -> [ScreenCaptureService.OCRBlock] {
        let scaleX = bounds.width / pixelSize.width
        let scaleY = bounds.height / pixelSize.height
        let screen = { (rect: CGRect) in
            NSRect(
                x: bounds.minX + rect.minX * scaleX,
                y: bounds.maxY - rect.maxY * scaleY,
                width: rect.width * scaleX,
                height: rect.height * scaleY
            )
        }
        return found.map { block in
            ScreenCaptureService.OCRBlock(
                text: block.text,
                rect: screen(block.rect),
                segments: block.segments.map {
                    ScreenCaptureService.OCRSegment(start: $0.start, end: $0.end, rect: screen($0.rect))
                }
            )
        }
    }

    nonisolated static func readingOrder(_ blocks: [ScreenCaptureService.OCRBlock]) -> [ScreenCaptureService.OCRBlock] {
        guard blocks.count > 1 else { return blocks }
        let byTop = blocks.sorted { lhs, rhs in
            if lhs.rect.maxY != rhs.rect.maxY { return lhs.rect.maxY > rhs.rect.maxY }
            if lhs.rect.minX != rhs.rect.minX { return lhs.rect.minX < rhs.rect.minX }
            if lhs.rect.minY != rhs.rect.minY { return lhs.rect.minY > rhs.rect.minY }
            if lhs.rect.width != rhs.rect.width { return lhs.rect.width < rhs.rect.width }
            return lhs.text < rhs.text
        }
        var lines: [[ScreenCaptureService.OCRBlock]] = []
        var anchorMaxY = byTop[0].rect.maxY
        var currentLine: [ScreenCaptureService.OCRBlock] = []
        for block in byTop {
            if currentLine.isEmpty {
                anchorMaxY = block.rect.maxY
                currentLine.append(block)
            } else if anchorMaxY - block.rect.maxY <= 1 {
                currentLine.append(block)
            } else {
                lines.append(currentLine)
                anchorMaxY = block.rect.maxY
                currentLine = [block]
            }
        }
        if !currentLine.isEmpty { lines.append(currentLine) }
        return lines.flatMap { line in
            line.sorted { lhs, rhs in
                if lhs.rect.minX != rhs.rect.minX { return lhs.rect.minX < rhs.rect.minX }
                if lhs.rect.maxY != rhs.rect.maxY { return lhs.rect.maxY > rhs.rect.maxY }
                if lhs.rect.minY != rhs.rect.minY { return lhs.rect.minY > rhs.rect.minY }
                if lhs.rect.width != rhs.rect.width { return lhs.rect.width < rhs.rect.width }
                return lhs.text < rhs.text
            }
        }
    }

    func pause(generation: Int) async {
        acceptedGeneration = generation
        running = false
        captureTask?.cancel()
        captureTask = nil
    }

    func resume(source: [String: Any], region: MediaCaptureService.Region?, generation: Int) async throws {
        try await start(source: source, region: region, generation: generation)
    }

    func stop() async {
        running = false
        acceptedGeneration += 1
        captureTask?.cancel()
        captureTask = nil
        removeObservers()
    }

    private func fail(_ message: String) {
        guard running else { return }
        running = false
        captureTask?.cancel()
        captureTask = nil
        onUnavailable?(message)
    }

    private func observeSystem() {
        removeObservers()
        observers.add(
            NotificationCenter.default,
            token: NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.noteScreens() }
            }
        )
        observers.add(
            NSWorkspace.shared.notificationCenter,
            token: NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.fail("屏幕已锁定或进入睡眠。") }
            }
        )
        observers.add(
            DistributedNotificationCenter.default(),
            token: DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.fail("屏幕已锁定或进入睡眠。") }
            }
        )
    }

    private func noteScreens() {
        guard running, let targetDisplayID else { return }
        let ids = NSScreen.screens.compactMap(\.displayID)
        if !ids.contains(targetDisplayID) {
            fail("目标显示器已移除。")
        }
    }

    private func removeObservers() {
        observers.clear()
    }

    @MainActor
    private static func refreshSlices(
        _ slices: [LiveCaptureSlice]
    ) async throws -> (slices: [LiveCaptureSlice], excludedIDs: Set<CGWindowID>) {
        var updated: [LiveCaptureSlice] = []
        var excludedIDs: Set<CGWindowID> = []
        for slice in slices {
            let built = try await DisplayCapture.displayFilter(
                displayID: slice.displayID,
                includingLiveOverlay: true
            )
            excludedIDs = built.excludedIDs
            updated.append(LiveCaptureSlice(
                filter: built.filter,
                config: slice.config,
                bounds: slice.bounds,
                displayID: slice.displayID
            ))
        }
        return (updated, excludedIDs)
    }

    private func build(
        kind: String,
        source: [String: Any],
        region: MediaCaptureService.Region?,
        content: SCShareableContent
    ) async throws -> (slices: [LiveCaptureSlice], shade: NSRect, displayID: CGDirectDisplayID, excludedIDs: Set<CGWindowID>) {
        if kind == CaptureTarget.application.rawValue {
            guard let applicationID = source["applicationID"] as? String else {
                throw GIFExporter.ExportError(message: "请选择要翻译的应用。")
            }
            let apps = content.applications.filter { $0.bundleIdentifier == applicationID }
            guard applicationID != Bundle.main.bundleIdentifier, !apps.isEmpty,
                  content.windows.contains(where: {
                      $0.isOnScreen && $0.frame.width > 0 && $0.frame.height > 0 &&
                      $0.owningApplication?.bundleIdentifier == applicationID
                  }) else {
                throw GIFExporter.ExportError(message: "所选应用已退出或没有可识别的可见窗口。")
            }
            let filters = content.displays.map { display in
                (display, SCContentFilter(display: display, including: apps, exceptingWindows: []))
            }
            let canvas = try ApplicationCaptureCanvas(displays: filters.map {
                .init(id: $0.0.displayID, frame: $0.0.frame, scale: CGFloat($0.1.pointPixelScale))
            })
            var slices: [LiveCaptureSlice] = []
            for (display, filter) in filters {
                filter.includeMenuBar = false
                let config = baseConfig(
                    width: max(1, Int((display.frame.width * CGFloat(filter.pointPixelScale)).rounded())),
                    height: max(1, Int((display.frame.height * CGFloat(filter.pointPixelScale)).rounded()))
                )
                config.backgroundColor = background
                slices.append(
                    LiveCaptureSlice(
                        filter: filter,
                        config: config,
                        bounds: CaptureGeometry.appKitRect(fromCGWindowBounds: display.frame),
                        displayID: display.displayID
                    )
                )
            }
            let sourceID = (source["sourceID"] as? NSNumber)?.uint32Value ?? filters[0].0.displayID
            return (slices, CaptureGeometry.appKitRect(fromCGWindowBounds: canvas.bounds), sourceID, [])
        }
        let displayID = kind == CaptureTarget.region.rawValue
            ? region?.displayID
            : (source["sourceID"] as? NSNumber)?.uint32Value
        let display = try DisplayCapture.display(displayID, in: content)
        let excludedIDs = DisplayCapture.excludedWindowIDs(includingLiveOverlay: true)
        let excluded = try await DisplayCapture.excludedWindows(includingLiveOverlay: true)
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        var crop: CGRect?
        if kind == CaptureTarget.region.rawValue, let region {
            crop = try DisplayCapture.crop(region, in: filter)
        }
        let scale = CGFloat(filter.pointPixelScale)
        let size = crop?.size ?? filter.contentRect.size
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        try DisplayCapture.requireMinimumSize(width: width, height: height)
        let config = baseConfig(width: width, height: height)
        if let crop { config.sourceRect = crop }
        var target = display.frame
        let actual = crop ?? CGRect(origin: .zero, size: filter.contentRect.size)
        target.origin.x += actual.minX
        target.origin.y += actual.minY
        target.size = actual.size
        let bounds = CaptureGeometry.appKitRect(fromCGWindowBounds: target)
        return ([LiveCaptureSlice(filter: filter, config: config, bounds: bounds, displayID: display.displayID)], bounds, display.displayID, excludedIDs)
    }

    private func baseConfig(width: Int, height: Int) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.showsCursor = false
        config.capturesAudio = false
        config.captureMicrophone = false
        config.scalesToFit = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        return config
    }
}
