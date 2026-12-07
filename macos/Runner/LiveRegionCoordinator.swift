import AppKit
import FlutterMacOS
import QuartzCore

enum CharRevealBatch {
    static func batchBase(previous: String, current: String) -> Int {
        guard !current.isEmpty else { return 0 }
        if previous == current { return current.count }
        if !previous.isEmpty && current.hasPrefix(previous) { return previous.count }
        return 0
    }

    static func stagger(
        revealingCount: Int,
        baseStagger: TimeInterval = AppConstants.charRevealStagger,
        maxSpread: TimeInterval = AppConstants.charRevealMaxSpread
    ) -> TimeInterval {
        guard revealingCount > 0 else { return 0 }
        return min(baseStagger, maxSpread / Double(revealingCount))
    }

    static func totalDuration(
        revealingCount: Int,
        charDuration: TimeInterval = AppConstants.charRevealDuration,
        baseStagger: TimeInterval = AppConstants.charRevealStagger,
        maxSpread: TimeInterval = AppConstants.charRevealMaxSpread
    ) -> TimeInterval {
        guard revealingCount > 0 else { return 0 }
        let step = stagger(revealingCount: revealingCount, baseStagger: baseStagger, maxSpread: maxSpread)
        return charDuration + step * Double(revealingCount - 1)
    }

    static func progress(
        elapsed: TimeInterval,
        index: Int,
        stagger: TimeInterval,
        charDuration: TimeInterval = AppConstants.charRevealDuration
    ) -> CGFloat {
        let delay = Double(index) * stagger
        guard charDuration > 0 else { return elapsed >= delay ? 1 : 0 }
        let ratio = (elapsed - delay) / charDuration
        return CGFloat(min(1, max(0, ratio)))
    }

    static func blurRadius(progress: CGFloat, maxBlur: CGFloat = AppConstants.charRevealBlur) -> CGFloat {
        let clamped = min(1, max(0, progress))
        return maxBlur * (1 - clamped)
    }
}

private final class LiveRevealLinkTarget: NSObject {
    weak var owner: LiveFitTextView?

    init(owner: LiveFitTextView) {
        self.owner = owner
    }

    @objc func step(_ link: CADisplayLink) {
        MainActor.assumeIsolated {
            guard let owner else {
                link.invalidate()
                return
            }
            owner.stepReveal()
        }
    }
}

final class LiveFitTextView: NSView {
    var isReduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var text = "" {
        didSet {
            guard text != oldValue else { return }
            let base = CharRevealBatch.batchBase(previous: oldValue, current: text)
            let count = text.count - base
            if text.isEmpty || count <= 0 || isReduceMotion() {
                stopReveal()
                revealedBase = text.count
            } else {
                revealedBase = base
                batchStagger = CharRevealBatch.stagger(revealingCount: count)
                batchDuration = CharRevealBatch.totalDuration(revealingCount: count)
                batchStartedAt = CACurrentMediaTime()
                ensureDisplayLink()
            }
            needsDisplay = true
        }
    }

    private var revealedBase = 0
    private var batchStagger: TimeInterval = 0
    private var batchDuration: TimeInterval = 0
    private var batchStartedAt: TimeInterval?
    private var displayLink: CADisplayLink?
    private var fitted: (text: String, size: NSSize, font: NSFont)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopReveal()
        } else if revealedBase < text.count, batchStartedAt != nil, !isReduceMotion() {
            ensureDisplayLink()
        }
    }

    func reset() {
        stopReveal()
        revealedBase = 0
        fitted = nil
        text = ""
    }

    private func ensureDisplayLink() {
        guard window != nil, displayLink == nil else { return }
        let link = displayLink(target: LiveRevealLinkTarget(owner: self), selector: #selector(LiveRevealLinkTarget.step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopReveal() {
        displayLink?.invalidate()
        displayLink = nil
        batchStartedAt = nil
    }

    fileprivate func stepReveal() {
        guard !isReduceMotion(),
              revealedBase < text.count,
              let batchStartedAt else {
            stopReveal()
            revealedBase = text.count
            needsDisplay = true
            return
        }
        if CACurrentMediaTime() - batchStartedAt >= batchDuration {
            stopReveal()
            revealedBase = text.count
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let colors = overlayColors()
        let radius = min(AppConstants.liveOverlayCornerRadius, min(bounds.width, bounds.height) / 2)
        let cardPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        colors.background.setFill()
        cardPath.fill()
        if bounds.width > 4 && bounds.height > 4 {
            colors.border.setStroke()
            let strokePath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, radius - 0.5), yRadius: max(0, radius - 0.5))
            strokePath.lineWidth = 1
            strokePath.stroke()
        }

        let padX = min(AppConstants.liveOverlayPadding.width, bounds.width * 0.12)
        let padY = min(AppConstants.liveOverlayPadding.height, bounds.height * 0.12)
        let contentRect = bounds.insetBy(dx: padX, dy: padY)
        guard !text.isEmpty, contentRect.width > 1, contentRect.height > 1 else { return }

        let fitted = fittedFont(in: contentRect.size)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: fitted,
            .foregroundColor: colors.text,
            .paragraphStyle: style,
        ]
        let measured = (text as NSString).boundingRect(
            with: NSSize(width: contentRect.width, height: 10_000),
            options: [.usesLineFragmentOrigin],
            attributes: baseAttributes
        )
        let drawRect: NSRect
        if measured.height <= contentRect.height {
            let originY = contentRect.minY + (contentRect.height - measured.height) / 2
            drawRect = NSRect(
                x: contentRect.minX,
                y: originY,
                width: contentRect.width,
                height: max(1, contentRect.maxY - originY)
            )
        } else {
            drawRect = contentRect
        }

        let drawOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        let animatingElapsed: TimeInterval? = {
            guard !isReduceMotion(),
                  revealedBase < text.count,
                  let batchStartedAt else { return nil }
            let elapsed = CACurrentMediaTime() - batchStartedAt
            if elapsed >= batchDuration {
                stopReveal()
                revealedBase = text.count
                return nil
            }
            return elapsed
        }()

        NSGraphicsContext.saveGraphicsState()
        cardPath.addClip()
        defer { NSGraphicsContext.restoreGraphicsState() }

        guard let elapsed = animatingElapsed else {
            (text as NSString).draw(
                with: drawRect,
                options: drawOptions,
                attributes: baseAttributes
            )
            return
        }

        let attributed = NSMutableAttributedString(string: text, attributes: baseAttributes)
        var cursor = text.index(text.startIndex, offsetBy: revealedBase)
        var offset = 0
        while cursor < text.endIndex {
            let next = text.index(after: cursor)
            let range = NSRange(cursor..<next, in: text)
            let t = CharRevealBatch.progress(elapsed: elapsed, index: offset, stagger: batchStagger)
            let color = colors.text.withAlphaComponent(t)
            attributed.addAttribute(.foregroundColor, value: color, range: range)
            let blur = CharRevealBatch.blurRadius(progress: t)
            if blur > 0.01 && t > 0.001 {
                let shadow = NSShadow()
                shadow.shadowColor = color
                shadow.shadowOffset = .zero
                shadow.shadowBlurRadius = blur
                attributed.addAttribute(.shadow, value: shadow, range: range)
            }
            cursor = next
            offset += 1
        }
        attributed.draw(with: drawRect, options: drawOptions)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private func overlayColors() -> (background: NSColor, text: NSColor, border: NSColor) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if dark {
            return (
                NSColor(srgbRed: 28.0 / 255.0, green: 28.0 / 255.0, blue: 30.0 / 255.0, alpha: 1),
                NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1),
                NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14)
            )
        }
        return (
            NSColor(srgbRed: 249.0 / 255.0, green: 249.0 / 255.0, blue: 251.0 / 255.0, alpha: 1),
            NSColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1),
            NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10)
        )
    }

    private func fittedFont(in availableSize: NSSize) -> NSFont {
        if let fitted, fitted.text == text, fitted.size == availableSize { return fitted.font }
        let floorSize = min(AppConstants.liveOverlayMinFontSize, max(6, availableSize.height * 0.85))
        var low = floorSize
        var high = max(floorSize, availableSize.height)
        var best = floorSize
        while high - low > 0.5 {
            let size = (low + high) / 2
            let font = AppFonts.font(.body, size: size, weight: .semibold)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            let rect = (text as NSString).boundingRect(
                with: NSSize(width: availableSize.width, height: 10_000),
                options: [.usesLineFragmentOrigin],
                attributes: [.font: font, .paragraphStyle: style]
            )
            if rect.height <= availableSize.height + 0.5, rect.width <= availableSize.width + 0.5 {
                best = size
                low = size
            } else {
                high = size
            }
        }
        let font = AppFonts.font(.body, size: best, weight: .semibold)
        fitted = (text, availableSize, font)
        return font
    }
}

@MainActor
final class LiveTextOverlay {
    private var panels: [(screen: NSRect, panel: NSPanel)] = []
    private var appearanceObserver: AppearanceObserver?

    func open() {
        close()
        for screen in NSScreen.screens {
            let panel = FloatingOverlayPanel.makePanel(
                frame: screen.frame,
                level: .floating,
                ignoresMouseEvents: true,
                identifier: AppConstants.liveOverlayWindowIdentifier
            )
            panel.contentView = NSView(frame: NSRect(origin: .zero, size: frameSize(screen.frame)))
            panel.orderFrontRegardless()
            panels.append((screen.frame, panel))
        }
        appearanceObserver = AppearanceObserver { [weak self] in
            self?.syncAppearance()
        }
    }

    private func frameSize(_ frame: NSRect) -> NSSize {
        NSSize(width: frame.width, height: frame.height)
    }

    private func syncAppearance() {
        for item in panels {
            NativeGlassFactory.applyAppearance(to: item.panel)
            for case let label as LiveFitTextView in item.panel.contentView?.subviews ?? [] {
                label.needsDisplay = true
            }
        }
    }

    nonisolated static func matchSlots(
        previousFrames: [NSRect],
        previousTexts: [String],
        newItems: [(text: String, rect: NSRect)]
    ) -> [Int?] {
        var candidates: [(newIndex: Int, oldIndex: Int, score: Double)] = []
        for (newIdx, item) in newItems.enumerated() {
            for (oldIdx, oldFrame) in previousFrames.enumerated() {
                let threshold = max(max(oldFrame.width, item.rect.width), max(oldFrame.height, item.rect.height)) * 0.65
                let dist = hypot(item.rect.midX - oldFrame.midX, item.rect.midY - oldFrame.midY)
                let overlaps = !oldFrame.intersection(item.rect).isEmpty
                guard overlaps || dist <= threshold else { continue }
                let oldText = oldIdx < previousTexts.count ? previousTexts[oldIdx] : ""
                let textBonus: Double
                if !oldText.isEmpty && oldText == item.text {
                    textBonus = 10_000
                } else if !oldText.isEmpty && (item.text.hasPrefix(oldText) || oldText.hasPrefix(item.text)) {
                    textBonus = 5_000
                } else {
                    textBonus = 0
                }
                candidates.append((newIdx, oldIdx, textBonus - dist))
            }
        }
        candidates.sort { $0.score > $1.score }
        var assigned = Array<Int?>(repeating: nil, count: newItems.count)
        var usedOld = Set<Int>()
        for candidate in candidates {
            guard assigned[candidate.newIndex] == nil, !usedOld.contains(candidate.oldIndex) else { continue }
            assigned[candidate.newIndex] = candidate.oldIndex
            usedOld.insert(candidate.oldIndex)
        }
        return assigned
    }

    func apply(_ chips: [[String: Any]]) {
        var grouped: [[(text: String, rect: NSRect)]] = panels.map { _ in [] }
        for chip in chips {
            guard let text = chip["text"] as? String,
                  let x = chip["x"] as? Double,
                  let y = chip["y"] as? Double,
                  let width = chip["width"] as? Double,
                  let height = chip["height"] as? Double,
                  width > 1, height > 1 else { continue }
            let rect = NSRect(x: x, y: y, width: width, height: height)
            let center = NSPoint(x: rect.midX, y: rect.midY)
            guard let index = panels.firstIndex(where: { $0.screen.contains(center) }) else { continue }
            grouped[index].append((text, rect.offsetBy(dx: -panels[index].screen.minX, dy: -panels[index].screen.minY)))
        }
        for (index, items) in grouped.enumerated() {
            guard let canvas = panels[index].panel.contentView else { continue }
            let allViews = canvas.subviews.compactMap { $0 as? LiveFitTextView }
            let activeViews = allViews.filter { !$0.isHidden }
            var idleViews = allViews.filter(\.isHidden)

            let matches = Self.matchSlots(
                previousFrames: activeViews.map(\.frame),
                previousTexts: activeViews.map(\.text),
                newItems: items
            )
            let usedOldIndices = Set(matches.compactMap { $0 })
            for (oldIdx, view) in activeViews.enumerated() where !usedOldIndices.contains(oldIdx) {
                view.reset()
                view.isHidden = true
                idleViews.append(view)
            }

            for (newIdx, item) in items.enumerated() {
                let targetView: LiveFitTextView
                if let matchedIdx = matches[newIdx] {
                    targetView = activeViews[matchedIdx]
                } else if let recycled = idleViews.popLast() {
                    recycled.reset()
                    targetView = recycled
                } else {
                    let created = LiveFitTextView(frame: .zero)
                    canvas.addSubview(created)
                    targetView = created
                }
                if targetView.frame != item.rect { targetView.frame = item.rect }
                targetView.text = item.text
                targetView.isHidden = false
            }
        }
    }

    func clear() {
        apply([])
    }

    func close() {
        appearanceObserver?.stop()
        appearanceObserver = nil
        for item in panels {
            for case let label as LiveFitTextView in item.panel.contentView?.subviews ?? [] {
                label.reset()
            }
            item.panel.orderOut(nil)
        }
        panels = []
    }
}

enum LiveRecordingState: Equatable {
    case disabled
    case pending
    case starting
    case started
}

@MainActor
struct LiveRegionRuntime {
    var hasPendingCapture: () -> Bool
    var liveRecordingEnabled: () -> Bool
    var preparePreview: () -> Void
    var openOverlay: () -> Void
    var applyOverlay: ([[String: Any]]) -> Void
    var clearOverlay: () -> Void
    var closeOverlay: () -> Void
    var hideScreenshot: () -> Void
    var restoreScreenshot: () -> Void
    var closeScreenshot: () -> Void
    var showControls: (String, NSScreen?) -> Void
    var setPaused: (Bool) -> Void
    var setDetail: (String) -> Void
    var hideControls: () -> Void
    var setShade: (NSRect?) -> Void
    var setLiveAbort: (Bool, (() -> Void)?) -> Void
    var command: (LiveRegionAction, Int, String?) async throws -> Void
    var captureStart: ([String: Any], MediaCaptureService.Region?, Int) async throws -> Void
    var capturePause: (Int) async -> Void
    var captureResume: ([String: Any], MediaCaptureService.Region?, Int) async throws -> Void
    var captureStop: () async -> Void
    var selectRegion: (MediaCaptureService.Region) throws -> Void
    var startRecording: ([String: Any], Int) async throws -> Void
    var setRecordingPaused: (Bool) async throws -> Void
    var stopRecording: () async throws -> Void
    var cancelRecording: () async -> Void
}

@MainActor
final class LiveRegionCoordinator {
    private let runtime: LiveRegionRuntime
    private var generation = 0
    private var running = false
    private var ended = false
    private var paused = false
    private var busy = false
    private var source: [String: Any] = [:]
    private var region: MediaCaptureService.Region?
    private var recordingState: LiveRecordingState = .disabled
    private var screenshotPendingClose = false

    init(runtime: LiveRegionRuntime) {
        self.runtime = runtime
    }

    convenience init(bridge: MacPlatformBridge, controls: CaptureWindowController) {
        let overlay = LiveTextOverlay()
        let capture = LiveRegionCapture()
        let runtime = LiveRegionRuntime(
            hasPendingCapture: { controls.hasPendingCapture },
            liveRecordingEnabled: { AppPreferencesSnapshot.current.liveRecording },
            preparePreview: { controls.prepareControls() },
            openOverlay: { overlay.open() },
            applyOverlay: { overlay.apply($0) },
            clearOverlay: { overlay.clear() },
            closeOverlay: { overlay.close() },
            hideScreenshot: { [weak bridge] in bridge?.screenshot.hideForCapture() },
            restoreScreenshot: { [weak bridge] in bridge?.screenshot.restoreAfterCapturePreparation() },
            closeScreenshot: { [weak bridge] in bridge?.screenshot.closeForCapture() },
            showControls: { id, screen in controls.showLiveControls(id: id, screen: screen) },
            setPaused: { controls.setLivePaused($0) },
            setDetail: { controls.setLiveDetail($0) },
            hideControls: { controls.hideLiveControls() },
            setShade: { controls.setLiveShade($0) },
            setLiveAbort: { active, abort in StatusBarController.shared.setLiveAbort(active, abort: abort) },
            command: { [weak bridge] action, generation, failure in
                try await Self.sendCommand(bridge: bridge, action: action, generation: generation, failure: failure)
            },
            captureStart: { source, region, generation in
                try await capture.start(source: source, region: region, generation: generation)
            },
            capturePause: { generation in
                await capture.pause(generation: generation)
            },
            captureResume: { source, region, generation in
                try await capture.resume(source: source, region: region, generation: generation)
            },
            captureStop: {
                await capture.stop()
            },
            selectRegion: { region in
                try controls.service.select(region)
            },
            startRecording: { source, delay in
                try await controls.service.startRecording(source, delay: delay)
            },
            setRecordingPaused: { paused in
                try await controls.service.setPaused(paused)
            },
            stopRecording: {
                try await controls.service.stop()
            },
            cancelRecording: {
                await controls.service.cancel()
            }
        )
        self.init(runtime: runtime)
        capture.onRecognized = { [weak bridge] generation, blocks, failure in
            Self.sendOcr(bridge: bridge, generation: generation, blocks: blocks, failure: failure)
        }
        capture.onUnavailable = { [weak self] message in
            Task { await self?.unavailable(message) }
        }
        capture.onFrame = { [weak controls] frame in
            controls?.setLiveShade(frame)
        }
        controls.onLivePause = { [weak self] paused in
            Task { paused ? await self?.pause() : await self?.resume() }
        }
        controls.onLiveStop = { [weak self] in
            Task { await self?.end() }
        }
        controls.onLiveCancel = { [weak self] in
            Task { await self?.discard() }
        }
    }

    func preview(on screen: NSScreen?) {
        runtime.preparePreview()
    }

    func cancelPreview() {}

    func begin(source: [String: Any], region: MediaCaptureService.Region?) async throws {
        guard !running, !runtime.hasPendingCapture() else {
            throw GIFExporter.ExportError(message: "请先结束或放弃当前采集。")
        }
        self.source = source
        self.region = region
        generation += 1
        let token = generation
        running = true
        ended = false
        paused = false
        recordingState = runtime.liveRecordingEnabled() ? .pending : .disabled
        let displayID = (source["sourceID"] as? NSNumber)?.uint32Value
        let screen = NSScreen.screens.first { $0.displayID == displayID }
        runtime.openOverlay()
        runtime.hideScreenshot()
        screenshotPendingClose = true
        runtime.showControls("live-\(token)", screen)
        runtime.setLiveAbort(true) { [weak self] in
            Task { await self?.end() }
        }
        do {
            try await runtime.command(.start, token, nil)
            guard running else {
                finishScreenshotPreparation()
                return
            }
            if paused {
                finishScreenshotPreparation()
                return
            }
            try await runtime.captureStart(source, region, token)
            guard running else {
                await runtime.captureStop()
                finishScreenshotPreparation()
                return
            }
            if paused {
                await runtime.capturePause(generation)
                finishScreenshotPreparation()
                return
            }
            if recordingState == .pending {
                try await startPendingRecording()
                guard running else {
                    await cancelRecording()
                    finishScreenshotPreparation()
                    return
                }
                if paused {
                    try await runtime.setRecordingPaused(true)
                    finishScreenshotPreparation()
                    return
                }
            }
        } catch {
            guard running else {
                await cancelRecording()
                finishScreenshotPreparation()
                throw error
            }
            generation += 1
            await runtime.captureStop()
            await cancelRecording()
            if token != generation {
                try? await runtime.command(.discard, generation, nil)
            }
            running = false
            paused = false
            screenshotPendingClose = false
            runtime.closeOverlay()
            runtime.restoreScreenshot()
            runtime.setLiveAbort(false, nil)
            runtime.setShade(nil)
            runtime.hideControls()
            throw error
        }
        guard running, !paused else { return }
        finishScreenshotPreparation()
        if generation == token {
            runtime.showControls("live-\(token)", screen)
        }
    }

    func pause() async {
        guard running, !ended else { return }
        if busy {
            runtime.setPaused(paused)
            return
        }
        busy = true
        defer { busy = false }
        paused = true
        generation += 1
        await runtime.capturePause(generation)
        runtime.clearOverlay()
        if recordingState == .started {
            await pauseRecording(true)
        }
        runtime.setPaused(true)
        try? await runtime.command(.pause, generation, nil)
    }

    func resume() async {
        guard running, !ended else { return }
        if busy {
            runtime.setPaused(paused)
            return
        }
        busy = true
        defer { busy = false }
        paused = false
        generation += 1
        let token = generation
        do {
            try await runtime.command(.resume, token, nil)
            guard running, !paused, generation == token else { return }
            try await runtime.captureResume(source, region, token)
            guard running, !paused, generation == token else { return }
            switch recordingState {
            case .disabled, .starting:
                break
            case .pending:
                try await startPendingRecording()
                guard running, !paused, generation == token else {
                    if !running {
                        await cancelRecording()
                    } else if paused {
                        try await runtime.setRecordingPaused(true)
                    }
                    finishScreenshotPreparation()
                    return
                }
                finishScreenshotPreparation()
            case .started:
                try await runtime.setRecordingPaused(false)
            }
            runtime.setPaused(false)
        } catch {
            await unavailable(error.localizedDescription)
        }
    }

    func end() async {
        guard running, !ended, !busy else { return }
        busy = true
        defer { busy = false }
        generation += 1
        ended = true
        running = false
        paused = false
        await runtime.captureStop()
        await stopRecording()
        finishScreenshotPreparation()
        runtime.hideControls()
        runtime.setShade(nil)
        runtime.closeOverlay()
        runtime.setLiveAbort(false, nil)
        try? await runtime.command(.end, generation, nil)
    }

    func discard() async {
        guard (running || ended || windowVisible), !busy else { return }
        busy = true
        defer { busy = false }
        generation += 1
        let token = generation
        running = false
        ended = false
        paused = false
        await runtime.captureStop()
        await cancelRecording()
        finishScreenshotPreparation()
        runtime.hideControls()
        runtime.setShade(nil)
        runtime.closeOverlay()
        runtime.setLiveAbort(false, nil)
        try? await runtime.command(.discard, token, nil)
    }

    private func unavailable(_ message: String) async {
        guard running || ended else { return }
        generation += 1
        running = false
        ended = true
        paused = false
        await runtime.captureStop()
        await stopRecording()
        finishScreenshotPreparation()
        runtime.hideControls()
        runtime.setShade(nil)
        runtime.closeOverlay()
        runtime.setLiveAbort(false, nil)
        try? await runtime.command(.captureFailed, generation, message)
    }

    private func startPendingRecording() async throws {
        recordingState = .starting
        do {
            if let region { try runtime.selectRegion(region) }
            try await runtime.startRecording(source, 0)
            recordingState = .started
        } catch {
            recordingState = .disabled
            throw error
        }
    }

    private func finishScreenshotPreparation() {
        guard screenshotPendingClose else { return }
        screenshotPendingClose = false
        runtime.closeScreenshot()
    }

    private func pauseRecording(_ paused: Bool) async {
        guard recordingState == .started else { return }
        do {
            try await runtime.setRecordingPaused(paused)
        } catch {
            LiveRegionLog.note("record pause=\(paused) error=\(error.localizedDescription)")
        }
    }

    private func stopRecording() async {
        let current = recordingState
        recordingState = .disabled
        guard current == .started else { return }
        do {
            try await runtime.stopRecording()
        } catch {
            LiveRegionLog.note("record stop error=\(error.localizedDescription)")
        }
    }

    private func cancelRecording() async {
        let current = recordingState
        recordingState = .disabled
        guard current == .started || current == .starting else { return }
        await runtime.cancelRecording()
    }

    private var windowVisible: Bool { running || ended }

    private static func sendCommand(
        bridge: MacPlatformBridge?,
        action: LiveRegionAction,
        generation: Int,
        failure: String?
    ) async throws {
        guard let bridge else {
            throw GIFExporter.ExportError(message: "实时翻译通道不可用。")
        }
        var arguments: [String: Any] = ["action": action.rawValue, "generation": generation]
        if let failure { arguments["failure"] = failure }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            bridge.requestApplication(AppConstants.liveRegionCommandMethod, arguments: arguments) { result in
                if let error = result as? FlutterError {
                    continuation.resume(throwing: GIFExporter.ExportError(message: error.message ?? error.code))
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private static func sendOcr(
        bridge: MacPlatformBridge?,
        generation: Int,
        blocks: [ScreenCaptureService.OCRBlock]?,
        failure: String?
    ) {
        var arguments: [String: Any] = ["generation": generation]
        if let blocks { arguments["blocks"] = blocks.map(\.channelValue) }
        if let failure { arguments["failure"] = failure }
        bridge?.requestApplication(AppConstants.liveRegionOcrMethod, arguments: arguments) { _ in }
    }

    func publish(_ state: [String: Any]) {
        guard let raw = state["phase"] as? String, let phase = LiveRegionPhase(rawValue: raw),
              let status = state["status"] as? String,
              let overlays = state["overlays"] as? [[String: Any]],
              let metrics = state["metrics"] as? [[String: Any]] else {
            preconditionFailure("实时翻译快照缺少可识别的字段")
        }
        for item in metrics {
            let fields = ["blocks", "chars", "waitMs", "firstMs", "totalMs", "inflight", "outcome"]
                .map { "\($0)=\(item[$0] ?? "")" }
                .joined(separator: " ")
            LiveRegionLog.note("batch \(fields)")
        }
        let runningNow = phase == .running
        runtime.applyOverlay(runningNow ? overlays : [])
        runtime.setDetail(runningNow ? status : "")
    }
}
