import AppKit
import UniformTypeIdentifiers

enum MenuDrop: Equatable {
    case text(String)
    case image(URL)
    case imageData(Data)
    case document([URL], ignored: Bool)

    static func files(_ urls: [URL]) -> MenuDrop? {
        if let pdf = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }) {
            return .document([pdf], ignored: urls.count > 1)
        }
        guard !urls.isEmpty, urls.allSatisfy({
            $0.isFileURL && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
        }) else { return nil }
        if urls.count == 1 { return .image(urls[0]) }
        let ordered = urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        return .document(ordered, ignored: false)
    }

    private static func fileDrop(_ board: NSPasteboard) -> MenuDrop? {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return self.files(files ?? [])
    }

    static func action(_ board: NSPasteboard) -> String? {
        if board.types?.contains(.fileURL) == true {
            return switch fileDrop(board) {
            case .document(let urls, _) where urls.count > 1: "松手翻译这 \(urls.count) 张图片"
            case .document: "松手翻译这份 PDF"
            case .image: "松手识别并翻译图片"
            default: nil
            }
        }
        return switch board.availableType(from: [.png, .tiff, .string]) {
        case .png, .tiff: "松手识别并翻译图片"
        case .string: "松手翻译这段文字"
        default: nil
        }
    }

    static func read(_ board: NSPasteboard) -> MenuDrop? {
        if board.types?.contains(.fileURL) == true { return fileDrop(board) }
        if let type = board.availableType(from: [.png, .tiff]), let data = board.data(forType: type),
           CGImageSourceCreateWithData(data as CFData, nil) != nil {
            return .imageData(data)
        }
        guard let text = board.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .text(text)
    }
}

@MainActor
final class MenuDropView: NSView {
    var receive: ((MenuDrop, NSPoint) -> Void)?
    var hint: ((String?) -> Void)?

    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let action = MenuDrop.action(sender.draggingPasteboard)
        (superview as? NSStatusBarButton)?.highlight(action != nil)
        hint?(action)
        return action == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        (superview as? NSStatusBarButton)?.highlight(false)
        hint?(nil)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { draggingExited(sender) }
        guard let payload = MenuDrop.read(sender.draggingPasteboard), let window else { return false }
        let rect = window.convertToScreen(convert(bounds, to: nil))
        let anchor = NSPoint(x: rect.midX, y: rect.minY)
        DispatchQueue.main.async { [weak self] in self?.receive?(payload, anchor) }
        return true
    }
}

@MainActor
final class MenuDropHint {
    static let title = "拖到这里翻译"
    static let detail = "支持 PDF、图片和文字"
    nonisolated static let activationHeight: CGFloat = 160
    private static let fade: TimeInterval = 0.16
    private static let solid = color(light: 0xFCFCFD, dark: 0x2A2B2F)
    private static let titleColor = color(light: 0x000000, dark: 0xFFFFFF)
    private static let detailColor = color(light: 0x676C75, dark: 0xA0A5AE)

    private let icon: () -> NSWindow?
    private var monitor: Any?
    private var watch: Timer?
    private var pressed: (location: NSPoint, change: Int)?
    private var action: String?
    private var shown = false
    private let label = NSTextField(labelWithString: "")
    private let content = NSView()
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        OverlayWindowStyle.apply(panel, level: .popUpMenu,
                                 collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle],
                                 hasShadow: true, ignoresMouseEvents: true)
        panel.hidesOnDeactivate = false
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.borderWidth = 0.5
        content.addSubview(label)
        panel.contentView = content
        panel.alphaValue = 0
        return panel
    }()

    init(icon: @escaping () -> NSWindow?) {
        self.icon = icon
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
            let type = event.type
            let location = NSEvent.mouseLocation
            MainActor.assumeIsolated { self?.track(type, at: location) }
        }
    }

    nonisolated static func invites(from start: NSPoint, to point: NSPoint, screen: NSRect) -> Bool {
        let edge = screen.maxY - activationHeight
        let columns = screen.minX...screen.maxX
        let startedInside = columns.contains(start.x) && start.y >= edge && start.y <= screen.maxY
        return columns.contains(point.x) && point.y >= edge && point.y <= screen.maxY && !startedInside
    }

    nonisolated static func frame(size: NSSize, icon: NSRect, visible: NSRect) -> NSRect {
        let area = visible.insetBy(dx: 8, dy: 0)
        let x = min(max(icon.midX - size.width / 2, area.minX), max(area.minX, area.maxX - size.width))
        return NSRect(x: x.rounded(), y: (icon.minY - 6 - size.height).rounded(), width: size.width, height: size.height)
    }

    func over(_ action: String?) {
        self.action = action
        checkEnd()
        guard shown || action != nil else { return }
        refresh(at: NSEvent.mouseLocation)
    }

    private func track(_ type: NSEvent.EventType, at location: NSPoint) {
        guard type == .leftMouseDragged else {
            pressed = (location, NSPasteboard(name: .drag).changeCount)
            return
        }
        refresh(at: location)
    }

    private func refresh(at location: NSPoint) {
        if action != nil { return show() }
        guard let pressed, let screen = icon()?.screen,
              Self.invites(from: pressed.location, to: location, screen: screen.frame),
              NSPasteboard(name: .drag).changeCount != pressed.change else { return hide() }
        show()
    }

    private func show() {
        guard let icon = icon(), let screen = icon.screen else { return }
        layout(NativeGlassFactory.resolvedAppearance() ?? NSApp.effectiveAppearance)
        panel.setFrame(Self.frame(size: content.frame.size, icon: icon.frame, visible: screen.visibleFrame), display: true)
        panel.invalidateShadow()
        guard !shown else { return }
        shown = true
        panel.orderFrontRegardless()
        animate(to: 1)
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkEnd() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func checkEnd() {
        let cancelled = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(AppConstants.escapeKeyCode))
        guard cancelled || NSEvent.pressedMouseButtons & 1 == 0 else { return }
        pressed = nil
        action = nil
        hide()
    }

    private func hide() {
        guard shown else { return }
        shown = false
        watch?.invalidate()
        watch = nil
        animate(to: 0)
    }

    private func animate(to alpha: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.alphaValue = alpha
            if alpha == 0 { panel.orderOut(nil) }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fade
            panel.animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.shown else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    private func layout(_ appearance: NSAppearance) {
        panel.appearance = appearance
        appearance.performAsCurrentDrawingAppearance {
            content.layer?.backgroundColor = Self.solid.cgColor
            content.layer?.borderColor = Self.titleColor.withAlphaComponent(0.10).cgColor
        }
        let text = NSMutableAttributedString(string: action ?? Self.title, attributes: [
            .font: AppFonts.font(.ui, size: 13, weight: .semibold), .foregroundColor: Self.titleColor,
        ])
        if action == nil {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = 17
            style.maximumLineHeight = 17
            text.append(NSAttributedString(string: "\n" + Self.detail, attributes: [
                .font: AppFonts.font(.ui, size: 12), .foregroundColor: Self.detailColor, .paragraphStyle: style,
            ]))
        }
        label.maximumNumberOfLines = 2
        label.attributedStringValue = text
        let size = label.fittingSize
        label.frame = NSRect(origin: NSPoint(x: 12, y: 8), size: size)
        content.setFrameSize(NSSize(width: size.width + 24, height: size.height + 16))
    }

    private static func color(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }
}
