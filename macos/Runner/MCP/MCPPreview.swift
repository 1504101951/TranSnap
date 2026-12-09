import AppKit
import VideoToolbox
import ScreenCaptureKit
import SwiftUI

private typealias Metrics = AppConstants.ControlPreview

@MainActor
final class MCPPreview: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    private final class Panel: NSPanel {
        var exitFullScreen: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown, event.keyCode == AppConstants.escapeKeyCode, let exitFullScreen {
                exitFullScreen()
            } else {
                super.sendEvent(event)
            }
        }
    }

    private let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var shade: NSPanel?
    private var stream: SCStream?
    private var captureTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var preferencesObserver: AppearanceObserver?
    private var targetWindow: AXUIElement?
    private var targetApp: NSRunningApplication?
    private var targetID: CGWindowID?
    private var screen: NSScreen?
    private var compactFrame: CGRect = .zero
    private var gestureStart: (frame: CGRect, pointer: CGPoint)?
    private var borrowed = false
    private var targetFrame = Metrics.initialTargetFrame
    @Published var hovering = false
    @Published private(set) var heading = ""
    @Published var status = ""
    @Published private(set) var placeholder = ""
    @Published private(set) var image: CGImage?
    @Published private(set) var full = false
    @Published private(set) var marks: [[CGPoint]] = []
    @Published private(set) var markedAt = Date.distantPast

    var windowIDs: [CGWindowID] { [panel, shade].compactMap { $0.flatMap { CGWindowID(exactly: $0.windowNumber) } } }
    var reducedMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override init() {
        super.init()
        OverlayWindowStyle.apply(panel, level: .floating, hasShadow: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.contentView = NSHostingView(rootView: PreviewCard(preview: self))
        NativeGlassFactory.applyAppearance(to: panel)
        preferencesObserver = AppearanceObserver { [weak self] in
            guard let self else { return }
            NativeGlassFactory.applyAppearance(to: self.panel)
            if let app = self.targetApp, MCPAccessibility.isBlocked(pid: app.processIdentifier, bundleID: app.bundleIdentifier) {
                self.clearTarget()
            }
        }
    }

    func select(app: NSRunningApplication, window: AXUIElement?, number: CGWindowID?, action: String?) {
        let changed = targetApp != app || targetWindow != window || targetID != number
        if let action { status = action } else if changed { status = "" }
        guard changed else { return }
        stopStream()
        targetApp = app
        targetWindow = window
        targetID = number
        marks = []
        let record = number.flatMap(MCPAccessibility.Window.lookup)
        let frame = window.flatMap(AXWalk.frame) ?? record?.bounds
        let title = window.flatMap { AXAttribute.string($0, kAXTitleAttribute) } ?? record?.title
        heading = Self.heading(appName: app.localizedName, windowTitle: title)
        placeholder = "等待窗口画面"
        layout(for: frame ?? targetFrame)
        captureTask = Task { [weak self] in
            guard let self else { return }
            var requestedRate = 0
            while !Task.isCancelled {
                let rate = AppPreferencesSnapshot.current.mcpPreviewFrameRate
                let nextCheck = ContinuousClock.now + .seconds(1) / rate
                let state = self.targetState()
                guard state != .closed else { self.clearTarget(); return }
                if !self.borrowed && !self.panel.isVisible { self.show() }
                if state == .minimized {
                    self.disconnect(showing: "窗口已最小化")
                } else if !ScreenCaptureService.isAuthorized() {
                    self.disconnect(showing: "需要屏幕录制权限")
                } else if (self.stream == nil && self.startTask == nil) || rate != requestedRate {
                    self.disconnect()
                    requestedRate = rate
                    self.startTask = Task {
                        do {
                            try await self.startCapture(app: app, window: window, number: number, rate: rate)
                        } catch {
                            guard !Task.isCancelled else { return }
                            self.disconnect(showing: "窗口不可用")
                        }
                        if !Task.isCancelled { self.startTask = nil }
                    }
                } else if let frame = window.flatMap(AXWalk.frame), frame != self.targetFrame {
                    self.layout(for: frame)
                }
                try? await Task.sleep(until: nextCheck, clock: .continuous)
            }
        }
    }

    private func targetState(captureUnavailable: Bool = false) -> MCPPreviewTargetState {
        guard let app = targetApp, !app.isTerminated,
              !MCPAccessibility.isBlocked(pid: app.processIdentifier, bundleID: app.bundleIdentifier) else { return .closed }
        var minimized: CFTypeRef?
        let result = targetWindow.map { AXUIElementCopyAttributeValue($0, kAXMinimizedAttribute as CFString, &minimized) }
        let exists = !captureUnavailable && (targetID.map { MCPAccessibility.Window.lookup($0)?.pid == app.processIdentifier } ?? (targetWindow != nil))
        return Self.targetState(axResult: result, minimized: minimized as? Bool == true, windowExists: exists)
    }

    static func targetState(axResult: AXError?, minimized: Bool, windowExists: Bool) -> MCPPreviewTargetState {
        if axResult == .invalidUIElement { return .closed }
        if axResult == .success && minimized { return .minimized }
        return windowExists ? .available : .closed
    }

    private func startCapture(app: NSRunningApplication, window: AXUIElement?, number: CGWindowID?, rate: Int) async throws {
        let windows = try await ScreenCaptureService.visibleWindows()
        try Task.checkCancellation()
        _ = try MCPAccessibility.allowed(app).get()
        let frame = window.flatMap(AXWalk.frame)
        let title = window.flatMap { AXAttribute.string($0, kAXTitleAttribute) }
        let matches = windows.filter { candidate in
            guard candidate.owningApplication?.processID == app.processIdentifier else { return false }
            if let number { return candidate.windowID == number }
            return frame == candidate.frame && (title?.isEmpty != false || candidate.title == title)
        }
        guard matches.count == 1, let match = matches.first else {
            captureUnavailable()
            return
        }
        if match.frame != targetFrame { layout(for: match.frame) }
        heading = Self.heading(appName: app.localizedName, windowTitle: match.title)
        let (filter, config) = ScreenCaptureService.windowConfiguration(match)
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(rate))
        config.ignoreShadowsSingleWindow = true
        let pixelWidth = (screen?.backingScaleFactor ?? 1) * max(fullFrame().width, Metrics.maximumWidth)
        let scale = min(1, pixelWidth / CGFloat(config.width))
        config.width = max(1, Int((CGFloat(config.width) * scale).rounded()))
        config.height = max(1, Int((CGFloat(config.height) * scale).rounded()))
        config.scalesToFit = true
        let source = SCStream(filter: filter, configuration: config, delegate: self)
        try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        stream = source
        try await source.startCapture()
        if Task.isCancelled { try? await source.stopCapture() }
    }

    static func heading(appName: String?, windowTitle: String?) -> String {
        [appName, windowTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in captureUnavailable(stream) }
    }

    nonisolated func streamDidBecomeInactive(_ stream: SCStream) {
        Task { @MainActor in captureUnavailable(stream) }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            guard stream === self.stream, let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first, let raw = info[.status] as? Int, let state = SCFrameStatus(rawValue: raw) else { return }
            if state == .stopped { captureUnavailable(stream); return }
            if state == .blank || state == .suspended {
                image = nil
                placeholder = "窗口不可用"
                return
            }
            guard state == .complete || state == .started, let buffer = sampleBuffer.imageBuffer else { return }
            var frame: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &frame) == noErr else { return }
            image = frame
            if !placeholder.isEmpty { placeholder = "" }
        }
    }

    private func captureUnavailable(_ source: SCStream? = nil) {
        guard source == nil || stream === source else { return }
        if targetState(captureUnavailable: true) == .minimized {
            disconnect(showing: "窗口已最小化")
        } else {
            clearTarget()
        }
    }

    private func clearTarget() {
        panel.orderOut(nil)
        shade?.orderOut(nil)
        shade = nil
        panel.exitFullScreen = nil
        full = false
        hovering = false
        gestureStart = nil
        compactFrame = .zero
        targetFrame = Metrics.initialTargetFrame
        stopStream()
        targetApp = nil
        targetWindow = nil
        targetID = nil
        marks = []
        heading = ""
        status = ""
        placeholder = "窗口不可用"
    }

    func mark(_ strokes: [[CGPoint]]) {
        marks = strokes.map { stroke in stroke.map { point in
            CGPoint(x: (point.x - targetFrame.minX) / targetFrame.width, y: (point.y - targetFrame.minY) / targetFrame.height)
        } }
        markedAt = Date()
        let timestamp = markedAt
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Metrics.markDuration))
            if self?.markedAt == timestamp { self?.marks = [] }
        }
    }

    private func disconnect(showing message: String? = nil) {
        startTask?.cancel()
        startTask = nil
        if let stream {
            self.stream = nil
            Task { try? await stream.stopCapture() }
        }
        if image != nil { image = nil }
        if let message, placeholder != message { placeholder = message }
    }

    private func stopStream() {
        captureTask?.cancel()
        captureTask = nil
        disconnect()
    }

    func close() {
        clearTarget()
        preferencesObserver?.stop()
        panel.contentView = nil
    }

    static func compactSize(width: CGFloat, aspect: CGFloat, visible: CGSize) -> CGSize {
        fittedSize(width: min(Metrics.maximumWidth, max(Metrics.minimumWidth, width)), aspect: aspect, visible: visible)
    }

    private static func fittedSize(width: CGFloat, aspect: CGFloat, visible: CGSize) -> CGSize {
        let controls = Metrics.gap + Metrics.barHeight
        let width = min(width, visible.width, max(0, visible.height - controls) * aspect)
        return CGSize(width: width, height: width / aspect + controls)
    }

    private func panelFrame() -> CGRect {
        (full ? fullFrame() : compactFrame).insetBy(dx: -Metrics.drawingInset, dy: -Metrics.drawingInset)
    }

    private func layout(for frame: CGRect) {
        targetFrame = frame
        let display = MCPToolRunner.standardRect(frame, displays: MCPToolRunner.displays())?.displayIndex
        let nextScreen = display.flatMap { NSScreen.screens.indices.contains($0) ? NSScreen.screens[$0] : nil } ?? NSScreen.main
        guard let nextScreen else { return }
        let visible = nextScreen.visibleFrame
        let moved = screen != nextScreen
        screen = nextScreen
        let size = Self.compactSize(width: compactFrame.isEmpty ? Metrics.initialWidth : compactFrame.width, aspect: frame.width / frame.height, visible: visible.size)
        let origin = moved || compactFrame.isEmpty ? CGPoint(x: visible.maxX - size.width - Metrics.screenInset, y: visible.minY + Metrics.screenInset) : compactFrame.origin
        compactFrame = constrained(CGRect(origin: origin, size: size), in: visible)
        if full { shade?.setFrame(nextScreen.frame, display: true) }
        panel.setFrame(panelFrame(), display: true)
    }

    private func constrained(_ frame: CGRect, in visible: CGRect) -> CGRect {
        CGRect(x: min(max(frame.minX, visible.minX), visible.maxX - frame.width),
               y: min(max(frame.minY, visible.minY), visible.maxY - frame.height), width: frame.width, height: frame.height)
    }

    func drag(resize: Bool, translation: CGSize) {
        guard !full, let visible = screen?.visibleFrame else { return }
        let pointer = NSEvent.mouseLocation
        let start = gestureStart ?? (frame: compactFrame, pointer: CGPoint(x: pointer.x - translation.width, y: pointer.y + translation.height))
        gestureStart = start
        var frame = start.frame
        let dx = pointer.x - start.pointer.x
        if resize {
            frame.size = Self.compactSize(width: frame.width + dx, aspect: targetFrame.width / targetFrame.height, visible: visible.size)
            frame.origin.y = start.frame.maxY - frame.height
        } else {
            frame.origin.x += dx
            frame.origin.y += pointer.y - start.pointer.y
        }
        compactFrame = constrained(frame, in: visible)
        panel.setFrame(panelFrame(), display: true)
    }

    func finishDrag() { gestureStart = nil }

    private func fullFrame() -> CGRect {
        guard let visible = screen?.frame.insetBy(dx: Metrics.fullHorizontalInset, dy: Metrics.fullVerticalInset) else { return compactFrame }
        let aspect = targetFrame.width / targetFrame.height
        let size = Self.fittedSize(width: visible.width, aspect: aspect, visible: visible.size)
        return CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
    }

    func toggleFull() {
        guard let screen else { return }
        full.toggle()
        if full {
            let shade = FloatingOverlayPanel.makePanel(frame: screen.frame, ignoresMouseEvents: false)
            shade.backgroundColor = Metrics.shadeColor
            shade.contentView = NSHostingView(rootView: Color.clear.contentShape(Rectangle()).onTapGesture { [weak self] in self?.toggleFull() })
            shade.orderFrontRegardless()
            self.shade = shade
            panel.exitFullScreen = { [weak self] in self?.toggleFull() }
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.exitFullScreen = nil
            shade?.orderOut(nil)
            shade = nil
        }
        let frame = panelFrame()
        if reducedMotion {
            panel.setFrame(frame, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { group in
                group.duration = Metrics.fullDuration
                panel.animator().setFrame(frame, display: true)
            }
        }
    }

    func setBorrowed(_ value: Bool) {
        guard borrowed != value else { return }
        borrowed = value
        panel.ignoresMouseEvents = value
        if !value { panel.orderOut(nil); return }
        hovering = false
        shade?.orderOut(nil)
        if reducedMotion { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup { group in
            group.duration = Metrics.appearDuration
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.borrowed else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    private func show() {
        guard targetApp != nil, !compactFrame.isEmpty else { return }
        let frame = panelFrame()
        let animate = !reducedMotion
        panel.alphaValue = animate ? 0 : 1
        panel.setFrame(animate ? frame.offsetBy(dx: 0, dy: -Metrics.appearOffset) : frame, display: true)
        shade?.orderFrontRegardless()
        if full { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        guard animate else { return }
        NSAnimationContext.runAnimationGroup { group in
            group.duration = Metrics.appearDuration
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
    }
}

private struct PreviewCard: View {
    @ObservedObject var preview: MCPPreview
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let card = RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
    private var orange: Color { Color(nsColor: Metrics.orange) }

    private func drag(resize: Bool = false) -> some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { preview.drag(resize: resize, translation: $0.translation) }
            .onEnded { _ in preview.finishDrag() }
    }

    var body: some View {
        VStack(spacing: Metrics.gap) {
            picture
            controlBar
        }
        .padding(Metrics.drawingInset)
    }

    private var picture: some View {
        ZStack {
            if let image = preview.image {
                Image(decorative: image, scale: 1).resizable()
            } else {
                Rectangle().fill(.background)
                Text(preview.placeholder).foregroundStyle(.secondary)
            }
            if !preview.marks.isEmpty {
                TimelineView(.animation(paused: reduceMotion)) { clock in
                    Canvas { context, size in
                        let elapsed = clock.date.timeIntervalSince(preview.markedAt)
                        guard elapsed < Metrics.markDuration else { return }
                        let progress = reduceMotion ? 0 : max(0, elapsed / Metrics.markDuration)
                        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
                        let color = Color(nsColor: NativeGlassFactory.resolvedAccentNSColor(for: appearance)).opacity(1 - progress)
                        for stroke in preview.marks {
                            let points = stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                            guard let first = points.first else { continue }
                            if points.count == 1 {
                                let radius = Metrics.markMinRadius + progress * (Metrics.markMaxRadius - Metrics.markMinRadius)
                                context.stroke(Path(ellipseIn: CGRect(x: first.x - radius, y: first.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(color), lineWidth: Metrics.markLineWidth)
                            } else {
                                var path = Path()
                                path.addLines(points)
                                context.stroke(path, with: .color(color), lineWidth: Metrics.markLineWidth)
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(card)
        .contentShape(card)
        .gesture(drag(), including: preview.full ? .none : .all)
        .overlay {
            card.inset(by: -Metrics.borderWidth / 2)
                .stroke(orange, lineWidth: Metrics.borderWidth)
                .shadow(color: orange.opacity(Metrics.glowOpacity), radius: Metrics.glowRadius)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            if preview.hovering && !preview.full {
                Image(systemName: "arrow.down.right")
                    .resizable().scaledToFit()
                    .frame(width: Metrics.resizeSize, height: Metrics.resizeSize)
                    .contentShape(Rectangle())
                    .gesture(drag(resize: true))
                    .padding([.bottom, .trailing], Metrics.resizeInset)
            }
        }
        .onHover { preview.hovering = $0 }
    }

    private var controlBar: some View {
        HStack(spacing: 0) {
            statusDot
            VStack(alignment: .leading, spacing: 0) {
                Text(preview.heading).font(.system(size: Metrics.titleSize, weight: .medium))
                    .foregroundStyle(.primary)
                Text(preview.status).font(.system(size: Metrics.statusSize))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.gap)
            .allowsHitTesting(false)
            fullButton
            stopButton.padding(.leading, Metrics.buttonGap)
        }
        .padding(.leading, Metrics.leadingInset)
        .padding(.trailing, Metrics.trailingInset)
        .frame(height: Metrics.barHeight)
        .background {
            Capsule().fill(.clear).contentShape(Capsule())
                .gesture(drag(), including: preview.full ? .none : .all)
        }
        .background {
            if reduceTransparency {
                Capsule().fill(Color(nsColor: scheme == .dark ? Metrics.barDark : Metrics.barLight))
            } else {
                Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
            }
        }
    }

    private var statusDot: some View {
        TimelineView(.animation(paused: reduceMotion)) { clock in
            let elapsed = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Metrics.breathPeriod)
            let phase = reduceMotion ? 0 : (1 - cos(2 * .pi * elapsed / Metrics.breathPeriod)) / 2
            let spread = Metrics.haloMin + (Metrics.haloMax - Metrics.haloMin) * phase
            Circle().fill(orange)
                .background { Circle().inset(by: -spread).fill(orange.opacity(Metrics.haloOpacity)) }
        }
        .frame(width: Metrics.dotSize, height: Metrics.dotSize)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var fullButton: some View {
        Button(action: preview.toggleFull) {
            Image(systemName: preview.full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: Metrics.fullIconSize))
                .frame(width: Metrics.buttonSize, height: Metrics.buttonSize)
                .glassEffect(.regular, in: Circle())
                .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preview.full ? "退出全屏" : "全屏")
        .help(preview.full ? "退出全屏" : "全屏")
    }

    private var stopButton: some View {
        Button { MCPControl.shared.endSession() } label: {
            HStack {
                Image(systemName: "stop.fill").resizable().frame(width: Metrics.stopIconSize, height: Metrics.stopIconSize)
                Text("停止").font(.system(size: Metrics.titleSize))
            }
            .fixedSize()
            .foregroundStyle(Color(nsColor: Metrics.stopForeground))
            .padding(.horizontal, Metrics.stopInset)
            .frame(height: Metrics.buttonSize)
            .background(Color(nsColor: Metrics.stopColor), in: Capsule())
            .frame(height: Metrics.hitSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
