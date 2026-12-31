import AppKit
import FlutterMacOS
import PDFKit
import UniformTypeIdentifiers

struct DocumentPDFPage {
    let page: PDFPage
    let size: CGSize
    private let reference: CGPDFPage
    private let transform: CGAffineTransform

    init(_ page: PDFPage) throws {
        guard let reference = page.pageRef else { throw CocoaError(.fileReadCorruptFile) }
        self.page = page
        self.reference = reference
        let bounds = reference.getBoxRect(.cropBox).intersection(reference.getBoxRect(.mediaBox))
        size = DocumentPageLayout.upright(bounds.size, turn: reference.rotationAngle % 180 == 0 ? 0 : 1)
        guard size.width > 0, size.height > 0, max(size.width, size.height).isFinite else {
            throw CocoaError(.fileReadCorruptFile)
        }
        transform = reference.getDrawingTransform(
            .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: false
        )
    }

    func draw(in context: CGContext) {
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: size))
        context.concatenate(transform)
        context.drawPDFPage(reference)
        context.restoreGState()
    }

    func text() throws -> (turn: Int, glyphs: [DocumentGlyph])? {
        guard let string = page.string as NSString?, let attributed = page.attributedString,
              attributed.length == string.length else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        var lines: [[DocumentGlyph]] = [[]]
        var spaced = false
        var index = 0
        while index < string.length {
            if index % 512 == 0 { try Task.checkCancellation() }
            let range = string.rangeOfComposedCharacterSequence(at: index)
            defer { index = NSMaxRange(range) }
            let text = string.substring(with: range)
            if text.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains) {
                spaced = true
                if text.unicodeScalars.contains(where: CharacterSet.newlines.contains) { lines.append([]) }
                continue
            }
            guard let rect = page.selection(for: range)?.bounds(for: page).applying(transform),
                  rect.width > 0.1, rect.height > 0.1, !rect.intersection(bounds).isEmpty else { continue }
            let attributes = attributed.attributes(at: index, effectiveRange: nil)
            let font = attributes[.font] as? NSFont
            lines[lines.count - 1].append(DocumentGlyph(
                text: Self.unified(text), rect: rect, size: font?.pointSize ?? 0,
                bold: font.map { $0.fontDescriptor.symbolicTraits.contains(.bold) || Self.isBold($0.fontName) } ?? false,
                color: (attributes[.foregroundColor] as? NSColor).map(DocumentColor.init) ?? DocumentColor(),
                index: index, spaced: spaced
            ))
            spaced = false
        }
        lines.removeAll(where: \.isEmpty)
        guard !lines.isEmpty else { return nil }
        let turns = lines.map(Self.turn)
        var votes = [0, 0, 0, 0]
        for (line, turn) in zip(lines, turns) { if let turn { votes[turn] += line.count } }
        let turn = votes.indices.max { (votes[$0], -$0) < (votes[$1], -$1) }!
        let inverse = DocumentPageLayout.display(from: size, turn: turn).inverted()
        let height = DocumentPageLayout.upright(size, turn: turn).height
        return (turn, zip(lines, turns).filter { $1 == nil || $1 == turn }.flatMap(\.0).map { glyph in
            var glyph = glyph
            let rect = glyph.rect.applying(inverse)
            glyph.rect = CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
            return glyph
        })
    }

    private static func unified(_ text: String) -> String {
        text.unicodeScalars.contains { (0x2F00...0x2FDF).contains($0.value) } ? text.precomposedStringWithCompatibilityMapping : text
    }

    private static func isBold(_ name: String) -> Bool {
        name.range(of: "bold|heavy|black", options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func turn(_ line: [DocumentGlyph]) -> Int? {
        if line.contains(where: { $0.text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) } }) { return nil }
        var votes = [0, 0, 0, 0]
        for (first, second) in zip(line, line.dropFirst()) {
            let x = second.rect.midX - first.rect.midX
            let y = second.rect.midY - first.rect.midY
            if max(abs(x), abs(y)) > 2 * max(first.rect.width, first.rect.height) { continue }
            votes[abs(x) >= abs(y) ? (x >= 0 ? 0 : 2) : (y > 0 ? 1 : 3)] += 1
        }
        return votes.indices.filter { votes[$0] > 0 }.max { (votes[$0], -$0) < (votes[$1], -$1) }
    }
}

actor DocumentReader {
    let name: String
    let count: Int
    private let urls: [URL]
    private let pdf: PDFDocument?
    private var layouts: [Int: DocumentPageLayout] = [:]
    private static let analysisEdge: CGFloat = 3072
    private static let analysisScale: CGFloat = 2
    private static let copyScale: CGFloat = 4
    private static let copyEdge: CGFloat = 8192

    init(urls: [URL]) throws {
        self.urls = urls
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

    private func pdfPage(_ number: Int) throws -> DocumentPDFPage? {
        try Task.checkCancellation()
        guard (1...count).contains(number) else { throw CocoaError(.fileReadInvalidFileName) }
        guard let pdf else { return nil }
        guard let page = pdf.page(at: number - 1) else { throw CocoaError(.fileReadCorruptFile) }
        return try DocumentPDFPage(page)
    }

    func page(_ number: Int) async throws -> DocumentPageLayout {
        let layout = try await analyze(number)
        layouts[number] = layout
        return layout
    }

    private func analyze(_ number: Int) async throws -> DocumentPageLayout {
        guard let page = try pdfPage(number) else {
            let image = try original(number)
            return try await recognize(image, size: CGSize(width: image.width, height: image.height), scale: 1)
        }
        let scale = min(Self.analysisScale, Self.analysisEdge / max(page.size.width, page.size.height))
        guard let (turn, glyphs) = try page.text() else {
            return try await recognize(try Self.bitmap(page.size, scale: scale, draw: page.draw), size: page.size, scale: scale)
        }
        let display = DocumentPageLayout.display(from: page.size, turn: turn).inverted()
        let raster = try DocumentRaster(size: DocumentPageLayout.upright(page.size, turn: turn), scale: scale) { context in
            context.concatenate(display)
            page.draw(in: context)
        }
        let lines = DocumentParagraph.lines(raster.refined(glyphs), split: raster.ruled)
        return DocumentPageLayout(size: page.size, turn: turn,
                                  paragraphs: DocumentParagraph.group(lines, split: raster.ruled), raster: raster)
    }

    private func recognize(_ image: CGImage, size: CGSize, scale: CGFloat) async throws -> DocumentPageLayout {
        try Task.checkCancellation()
        let paragraphs = try await ScreenCaptureService.documentParagraphs(image: image).map { paragraph in
            var paragraph = paragraph
            paragraph.lines = paragraph.lines.map { $0.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)) }
            paragraph.size /= scale
            for index in paragraph.segments.indices {
                paragraph.segments[index].rect = paragraph.segments[index].rect.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            }
            return paragraph
        }
        let raster = try DocumentRaster(size: size, scale: min(scale, Self.analysisEdge / max(size.width, size.height))) {
            $0.draw(image, in: CGRect(origin: .zero, size: size))
        }
        return DocumentPageLayout(size: size, paragraphs: paragraphs, raster: raster)
    }

    private func original(_ number: Int) throws -> CGImage {
        try ScreenshotWindowController.decodeImage(Data(contentsOf: urls[number - 1]))
    }

    private static func bitmap(_ size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) throws -> CGImage {
        let width = max(1, (size.width * scale).rounded())
        let height = max(1, (size.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw CocoaError(.fileReadCorruptFile) }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: width / size.width, y: height / size.height)
        draw(context)
        guard let image = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    @concurrent
    func render(_ number: Int, longestEdge: Int, translations: [Int: DocumentTranslation] = [:]) async throws -> Data {
        guard (1...3072).contains(longestEdge) else { throw CocoaError(.fileReadCorruptFile) }
        let image = try await displayImage(number, longestEdge: longestEdge, translations: translations)
        try Task.checkCancellation()
        return try PNGEncoding.data(image)
    }

    private func displayImage(_ number: Int, longestEdge: Int, translations: [Int: DocumentTranslation]) throws -> CGImage {
        let layout = layouts[number]
        if let page = try pdfPage(number) {
            return try Self.bitmap(page.size, scale: CGFloat(longestEdge) / max(page.size.width, page.size.height)) {
                page.draw(in: $0)
                layout?.draw(translations, in: $0) { context, _ in page.draw(in: context) }
            }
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
        guard let layout, !translations.isEmpty else { return preview }
        return try Self.bitmap(layout.size, scale: CGFloat(preview.width) / layout.size.width) {
            let page = CGRect(origin: .zero, size: layout.size)
            $0.draw(preview, in: page)
            layout.draw(translations, in: $0) { context, _ in context.draw(preview, in: page) }
        }
    }

    private static func copy(_ area: CGRect, of image: CGImage, in page: CGRect, to context: CGContext) {
        let horizontal = CGFloat(image.width) / page.width
        let vertical = CGFloat(image.height) / page.height
        let pixels = CGRect(x: area.minX * horizontal, y: (page.height - area.maxY) * vertical,
                            width: area.width * horizontal, height: area.height * vertical).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !pixels.isEmpty, let part = image.cropping(to: pixels) else { return }
        context.draw(part, in: CGRect(x: pixels.minX / horizontal, y: page.height - pixels.maxY / vertical,
                                      width: pixels.width / horizontal, height: pixels.height / vertical))
    }

    func regions(_ number: Int, translations: [Int: DocumentTranslation]) throws -> [Int: DocumentRegion] {
        guard let layout = layouts[number] else { throw CocoaError(.fileReadInvalidFileName) }
        return layout.regions(translations)
    }

    func export(_ pages: [(number: Int, translations: [Int: DocumentTranslation])], to url: URL) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        guard let context = CGContext(file as CFURL, mediaBox: nil, nil) else { throw CocoaError(.fileWriteUnknown) }
        for (number, translations) in pages {
            guard let layout = layouts[number] else { throw CocoaError(.fileReadInvalidFileName) }
            let page = try pdfPage(number)
            let image = try page == nil ? original(number) : nil
            var box = CGRect(origin: .zero, size: layout.size)
            context.beginPDFPage([
                kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size),
            ] as CFDictionary)
            page?.draw(in: context)
            if let image { context.draw(image, in: box) }
            let copied = try image ?? (translations.values.contains { !$0.terms.isEmpty } ? page.map {
                try Self.bitmap(layout.size, scale: min(Self.copyScale, Self.copyEdge / max(layout.size.width, layout.size.height)), draw: $0.draw)
            } : nil)
            layout.draw(translations, in: context) { context, area in
                if let copied { Self.copy(area, of: copied, in: box, to: context) }
            }
            context.endPDFPage()
            await Task.yield()
        }
        context.closePDF()
        try Task.checkCancellation()
        try Data(contentsOf: file, options: .mappedIfSafe).write(to: url, options: .atomic)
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
        guard FrontPrompt.run(panel.runModal) == .OK else { return }
        guard case let .document(urls, ignored) = MenuDrop.files(panel.urls) else {
            FrontPrompt.run {
                AlertPresenter.present(style: .informational, title: "请选择一份 PDF 或多张图片。", info: "")
            }
            return
        }
        open(urls, ignored: ignored)
    }

    func open(_ urls: [URL], ignored: Bool) {
        if ignored {
            FrontPrompt.run {
                AlertPresenter.present(style: .informational, title: "一次只能翻译一个文档", info: "仅处理第一份 PDF。")
            }
        }
        opening?.cancel()
        opening = Task { [weak self] in
            do {
                let reader = try await Task.detached { try DocumentReader(urls: urls) }.value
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
                    FrontPrompt.run {
                        AlertPresenter.present(title: "无法打开文档", info: error.localizedDescription)
                    }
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
        case AppConstants.readDocumentPageMethod, AppConstants.renderDocumentPageMethod, AppConstants.locateDocumentTextMethod:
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
                        let png = try await reader.render(
                            number, longestEdge: args["longestEdge"] as? Int ?? 0,
                            translations: DocumentTranslation.values(args)
                        )
                        if !Task.isCancelled { result(FlutterStandardTypedData(bytes: png)) }
                    } else if call.method == AppConstants.locateDocumentTextMethod {
                        let regions = try await reader.regions(number, translations: DocumentTranslation.values(args))
                        if !Task.isCancelled { result(regions.mapValues(\.channelValue)) }
                    } else {
                        let page = try await reader.page(number)
                        if !Task.isCancelled {
                            result(page.channelValue)
                        }
                    }
                } catch {
                    if !Task.isCancelled {
                        result(FlutterError(code: AppConstants.ocrFailedError, message: error.localizedDescription, details: nil))
                    }
                }
            }
        case AppConstants.exportDocumentMethod:
            let args = call.argumentsDictionary
            guard let reader, let id, args["id"] as? String == id, let name = args["suggestedName"] as? String,
                  let pages = args["pages"] as? [[String: Any]] else {
                result(FlutterMethodCall.badArgs("无效的文档或页码。"))
                return
            }
            export(pages.compactMap { page in
                guard let number = page["number"] as? Int else { return nil }
                return (number, DocumentTranslation.values(page))
            }, from: reader, name: name, result)
        case AppConstants.closeDocumentMethod:
            result(nil)
            window.close()
        default:
            bridge?.routeWindowRequest(call, result: result)
        }
    }

    private func export(_ pages: [(number: Int, translations: [Int: DocumentTranslation])], from reader: DocumentReader, name: String,
                        _ result: @escaping FlutterResult) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.pdf]
        guard FrontPrompt.run(panel.runModal) == .OK, let url = panel.url else { result(nil); return }
        let key = UUID()
        requests[key] = Task { [weak self] in
            defer { self?.requests[key] = nil }
            do {
                try await reader.export(pages, to: url)
                result(url.path)
            } catch {
                result(FlutterError(code: AppConstants.saveFailedError, message: error.localizedDescription, details: nil))
            }
        }
    }
}
