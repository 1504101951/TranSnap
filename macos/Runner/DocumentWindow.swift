import AppKit
import FlutterMacOS
import PDFKit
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

    static func read(_ board: NSPasteboard) -> MenuDrop? {
        if board.types?.contains(.fileURL) == true {
            let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            return self.files(files ?? [])
        }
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
    private var payload: MenuDrop?

    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        payload = MenuDrop.read(sender.draggingPasteboard)
        (superview as? NSStatusBarButton)?.highlight(payload != nil)
        return payload == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        payload = nil
        (superview as? NSStatusBarButton)?.highlight(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { draggingExited(sender) }
        guard let payload, let window else { return false }
        let rect = window.convertToScreen(convert(bounds, to: nil))
        let anchor = NSPoint(x: rect.midX, y: rect.minY)
        DispatchQueue.main.async { [weak self] in self?.receive?(payload, anchor) }
        return true
    }
}

actor DocumentReader {
    let name: String
    let count: Int
    private let urls: [URL]
    private let pdf: PDFDocument?
    private let scale: CGFloat

    init(urls: [URL], scale: CGFloat) throws {
        self.urls = urls
        self.scale = scale
        guard let first = urls.first else { throw CocoaError(.fileReadNoSuchFile) }
        name = first.lastPathComponent
        if first.pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: first), !document.isLocked, document.pageCount > 0 else {
                throw NSError(domain: AppConstants.errorDomain, code: NSFileReadCorruptFileError,
                              userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF，请确认文档未加密且包含可读取的页面。"])
            }
            pdf = document
            count = document.pageCount
        } else {
            pdf = nil
            count = urls.count
        }
    }

    func page(_ number: Int) async throws -> String {
        try Task.checkCancellation()
        guard (1...count).contains(number) else { throw CocoaError(.fileReadInvalidFileName) }
        let image: CGImage
        if let pdf {
            guard let page = pdf.page(at: number - 1) else { throw CocoaError(.fileReadCorruptFile) }
            if let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: "\n\n")
            }
            let bounds = page.bounds(for: .cropBox)
            let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
            guard let rendered = page.thumbnail(of: size, for: .cropBox)
                .cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw CocoaError(.fileReadCorruptFile) }
            image = rendered
        } else {
            image = try ScreenshotWindowController.decodeImage(Data(contentsOf: urls[number - 1]))
        }
        try Task.checkCancellation()
        return try await ScreenCaptureService.recognizeText(image: image)
    }
}

@MainActor
final class DocumentWindow {
    private weak var bridge: MacPlatformBridge?
    private var reader: DocumentReader?
    private var request: Task<Void, Never>?
    private var opening: Task<Void, Never>?
    private var id: String?
    private lazy var window = AuxiliaryWindowController(
        engineName: AppConstants.documentEntrypoint,
        entrypoint: AppConstants.documentEntrypoint,
        title: "翻译文档",
        size: AppConstants.documentSize,
        minSize: AppConstants.documentMinimumSize,
        onClose: { [weak self] in self?.cancel() }
    )

    init(bridge: MacPlatformBridge) {
        self.bridge = bridge
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.title = "翻译文档"
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        guard case let .document(urls, ignored) = MenuDrop.files(panel.urls) else {
            AlertPresenter.present(style: .informational, title: "请选择一份 PDF 或多张图片。", info: "")
            return
        }
        open(urls, ignored: ignored)
    }

    func open(_ urls: [URL], ignored: Bool) {
        if ignored {
            AlertPresenter.present(style: .informational, title: "一次只能翻译一个文档", info: "仅处理第一份 PDF。")
        }
        opening?.cancel()
        let scale = NSScreen.main?.backingScaleFactor ?? 1
        opening = Task { [weak self] in
            do {
                let reader = try await Task.detached { try DocumentReader(urls: urls, scale: scale) }.value
                guard !Task.isCancelled, let self else { return }
                self.window.close()
                self.cancel()
                self.reader = reader
                self.id = UUID().uuidString
                self.window.routeRequest = { [weak self] call, result in
                    self?.handle(call, result)
                }
                self.window.show()
            } catch {
                if !Task.isCancelled {
                    AlertPresenter.present(title: "无法打开文档", info: error.localizedDescription)
                }
            }
        }
    }

    private func cancel() {
        request?.cancel()
        request = nil
        reader = nil
        guard let id else { return }
        self.id = nil
        bridge?.requestApplication(AppConstants.cancelDocumentMethod, arguments: ["id": id]) { _ in }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        switch call.method {
        case AppConstants.documentInfoMethod:
            guard let reader, let id else { result(FlutterMethodCall.badArgs("文档已关闭。")); return }
            result(["id": id, "count": reader.count, "name": reader.name])
        case AppConstants.readDocumentPageMethod:
            let args = call.argumentsDictionary
            guard let reader, let id, args["id"] as? String == id, let number = args["number"] as? Int else {
                result(FlutterMethodCall.badArgs("无效的文档或页码。"))
                return
            }
            request = Task {
                do {
                    let text = try await reader.page(number)
                    if !Task.isCancelled { result(text) }
                } catch {
                    if !Task.isCancelled {
                        result(FlutterError(code: AppConstants.ocrFailedError, message: error.localizedDescription, details: nil))
                    }
                }
            }
        case AppConstants.closeDocumentMethod:
            result(nil)
            window.close()
        default:
            bridge?.routeWindowRequest(call, result: result)
        }
    }
}
