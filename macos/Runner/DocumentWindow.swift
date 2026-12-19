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

struct DocumentText: Sendable {
    typealias Block = ScreenCaptureService.OCRBlock

    let size: CGSize
    let blocks: [Block]

    struct Line {
        let text: String
        let rect: CGRect
        var columns = false
    }

    static func paragraphs(_ input: [Line]) -> [Block] {
        var lines = input.sorted { $0.rect.minY < $1.rect.minY }
        var start = 0
        while start < lines.count {
            let limit = lines[start].rect.minY + 1
            var end = start + 1
            while end < lines.count && lines[end].rect.minY <= limit { end += 1 }
            lines[start..<end].sort { $0.rect.minX < $1.rect.minX }
            start = end
        }
        func hasMarker(_ text: String) -> Bool {
            text.range(of: #"^(?:[•*]|-(?![0-9])|[0-9]+(?:\)|\.(?![0-9])))"#, options: .regularExpression) != nil
        }
        var result: [Block] = []
        var previous = CGRect.zero
        var previousColumns = false
        for (index, line) in lines.enumerated() {
            let rect = line.rect
            guard !line.text.isEmpty, rect.height > 0 else { continue }
            let height = max(rect.height, previous.height)
            let gap = rect.minY - previous.maxY
            let columns = line.columns ||
                (index + 1 < lines.count && abs(lines[index + 1].rect.minY - rect.minY) <= 1) ||
                (previous.height > 0 && abs(previous.minY - rect.minY) <= 1)
            defer {
                previous = rect
                previousColumns = columns
            }
            guard let last = result.last, !columns, !previousColumns,
                  gap >= -height * 0.25, gap <= height * 0.8,
                  abs(previous.minX - rect.minX) <= height,
                  min(previous.height, rect.height) >= height * 0.65,
                  !hasMarker(line.text), !hasMarker(last.text) else {
                result.append(Block(text: line.text, rect: rect))
                continue
            }
            let cjk = ScreenCaptureService.isCJK(UInt32(last.text.utf16.last!)) &&
                ScreenCaptureService.isCJK(UInt32(line.text.utf16.first!))
            result[result.count - 1] = Block(
                text: last.text + (cjk ? "" : " ") + line.text, rect: last.rect.union(rect)
            )
        }
        return result
    }
}

private struct DocumentPDFPage {
    let page: PDFPage
    let reference: CGPDFPage
    let bounds: CGRect
    let size: CGSize
    let transform: CGAffineTransform

    init(_ page: PDFPage, scale: CGFloat, longestEdge: Int?) throws {
        guard let reference = page.pageRef else { throw CocoaError(.fileReadCorruptFile) }
        self.page = page
        self.reference = reference
        bounds = reference.getBoxRect(.cropBox).intersection(reference.getBoxRect(.mediaBox))
        let rotated = reference.rotationAngle % 180 != 0
        let width = rotated ? bounds.height : bounds.width
        let height = rotated ? bounds.width : bounds.height
        let edge = max(width, height)
        guard width > 0, height > 0, edge.isFinite else { throw CocoaError(.fileReadCorruptFile) }
        let ratio = (longestEdge.map { CGFloat($0) } ?? min(edge * scale, 3072)) / edge
        size = CGSize(width: max(1, (width * ratio).rounded()), height: max(1, (height * ratio).rounded()))
        transform = reference.getDrawingTransform(
            .cropBox, rect: CGRect(x: 0, y: 0, width: width, height: height), rotate: 0, preserveAspectRatio: false
        ).concatenating(CGAffineTransform(scaleX: size.width / width, y: size.height / height))
    }

    func image() throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.fileReadCorruptFile) }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.concatenate(transform)
        context.drawPDFPage(reference)
        guard let image = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    func text() throws -> DocumentText? {
        guard let selection = page.selection(for: bounds) else { return nil }
        var lines: [DocumentText.Line] = []
        for line in selection.selectionsByLine() {
            try Task.checkCancellation()
            guard let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            let box = line.bounds(for: page).intersection(bounds)
            guard !box.isEmpty else { continue }
            let rect = DocumentReader.pixels(box, transform: transform, height: size.height)
            lines.append(DocumentText.Line(text: text, rect: rect, columns: hasColumns(line, height: rect.height)))
        }
        return lines.isEmpty ? nil : DocumentText(size: size, blocks: DocumentText.paragraphs(lines))
    }

    private func hasColumns(_ line: PDFSelection, height: CGFloat) -> Bool {
        var last: CGFloat?
        for index in 0..<line.numberOfTextRanges(on: page) {
            let range = line.range(at: index, on: page)
            for position in range.location..<NSMaxRange(range) {
                let rect = page.characterBounds(at: position).applying(transform)
                if rect.isEmpty { continue }
                if let last, rect.minX - last > 2 * height { return true }
                last = rect.maxX
            }
        }
        return false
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

    static func pixels(_ rect: CGRect, transform: CGAffineTransform, height: CGFloat) -> CGRect {
        let box = rect.applying(transform)
        return CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
    }

    private func pdfPage(_ number: Int, longestEdge: Int? = nil) throws -> DocumentPDFPage? {
        try Task.checkCancellation()
        guard (1...count).contains(number) else { throw CocoaError(.fileReadInvalidFileName) }
        guard let pdf else { return nil }
        guard let page = pdf.page(at: number - 1) else { throw CocoaError(.fileReadCorruptFile) }
        return try DocumentPDFPage(page, scale: scale, longestEdge: longestEdge)
    }

    func page(_ number: Int) async throws -> DocumentText {
        let image: CGImage
        if let page = try pdfPage(number) {
            if let text = try page.text() { return text }
            image = try page.image()
        } else {
            image = try ScreenshotWindowController.decodeImage(Data(contentsOf: urls[number - 1]))
        }
        try Task.checkCancellation()
        let size = CGSize(width: image.width, height: image.height)
        let blocks = try await ScreenCaptureService.recognizeParagraphs(image: image, forDocument: true)
        return DocumentText(size: size, blocks: blocks)
    }

    @concurrent
    func render(_ number: Int, longestEdge: Int) async throws -> Data {
        guard (1...3072).contains(longestEdge) else { throw CocoaError(.fileReadCorruptFile) }
        let image = try await displayImage(number, longestEdge: longestEdge)
        try Task.checkCancellation()
        return try PNGEncoding.data(image)
    }

    private func displayImage(_ number: Int, longestEdge: Int) throws -> CGImage {
        if let page = try pdfPage(number, longestEdge: longestEdge) {
            return try page.image()
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestEdge,
        ]
        guard let source = CGImageSourceCreateWithURL(urls[number - 1] as CFURL, nil),
              let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return preview
    }
}

@MainActor
final class DocumentWindow {
    private weak var bridge: MacPlatformBridge?
    private var reader: DocumentReader?
    private var requests: [UUID: Task<Void, Never>] = [:]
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
        for request in requests.values { request.cancel() }
        requests.removeAll()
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
        case AppConstants.readDocumentPageMethod, AppConstants.renderDocumentPageMethod:
            let args = call.argumentsDictionary
            guard let reader, let id, args["id"] as? String == id, let number = args["number"] as? Int else {
                result(FlutterMethodCall.badArgs("无效的文档或页码。"))
                return
            }
            let key = UUID()
            requests[key] = Task { [weak self] in
                defer { self?.requests[key] = nil }
                do {
                    if call.method == AppConstants.renderDocumentPageMethod {
                        let png = try await reader.render(number, longestEdge: args["longestEdge"] as? Int ?? 0)
                        if !Task.isCancelled { result(FlutterStandardTypedData(bytes: png)) }
                    } else {
                        let page = try await reader.page(number)
                        if !Task.isCancelled {
                            result(["width": page.size.width, "height": page.size.height,
                                    "blocks": page.blocks.map(\.channelValue)] as [String: Any])
                        }
                    }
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
