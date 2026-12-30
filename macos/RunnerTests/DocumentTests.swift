import AppKit
import PDFKit
import XCTest
@testable import TranSnap

final class DocumentTests: XCTestCase {
    func testDropRoutesFilesAndSortsImagePageNumbers() {
        let urls = ["p10.PNG", "p2.jpeg", "p1.jpg", "a.PDF", "b.pdf", "bad.txt"]
            .map { URL(fileURLWithPath: "/tmp/" + $0) }
        XCTAssertNil(MenuDrop.files([]))
        XCTAssertNil(MenuDrop.files([urls[5]]))
        XCTAssertEqual(MenuDrop.files([urls[1]]), .image(urls[1]))
        XCTAssertEqual(MenuDrop.files(Array(urls.prefix(3))), .document([urls[2], urls[1], urls[0]], ignored: false))
        XCTAssertEqual(MenuDrop.files([urls[3]]), .document([urls[3]], ignored: false))
        XCTAssertEqual(MenuDrop.files([urls[1], urls[3], urls[4]]), .document([urls[3]], ignored: true))
    }

    @MainActor
    func testDropRejectsEmptyTextAndAcceptsImageBytes() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("  ", forType: .string)
        XCTAssertNil(MenuDrop.read(board))
        board.clearContents()
        board.setString("Hello", forType: .string)
        XCTAssertEqual(MenuDrop.read(board), .text("Hello"))
        board.clearContents()
        let image = try XCTUnwrap(ScreenCaptureService.prewarmImage())
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        board.setData(png, forType: .png)
        XCTAssertEqual(MenuDrop.read(board), .imageData(png))
    }

    func testDropActionFollowsContentTypeAndFileExtension() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func action(_ names: [String]) -> String? {
            board.clearContents()
            board.writeObjects(names.map { URL(fileURLWithPath: "/tmp/" + $0) as NSURL })
            return MenuDrop.action(board)
        }
        XCTAssertEqual(action(["a.pdf"]), "松手翻译这份 PDF")
        XCTAssertEqual(action(["a.pdf", "b.png"]), "松手翻译这份 PDF")
        XCTAssertEqual(action(["a.png"]), "松手识别并翻译图片")
        XCTAssertEqual(action(["a.png", "b.jpg"]), "松手翻译这 2 张图片")
        XCTAssertNil(action(["a.zip"]))
        board.clearContents()
        XCTAssertNil(MenuDrop.action(board))
        board.setString("Hello", forType: .string)
        XCTAssertEqual(MenuDrop.action(board), "松手翻译这段文字")
    }

    func testDropHintAppearsOnlyWhenDragEntersTopOfScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let start = NSPoint(x: 400, y: 300)
        XCTAssertTrue(MenuDropHint.invites(from: start, to: NSPoint(x: 700, y: 740), screen: screen))
        XCTAssertTrue(MenuDropHint.invites(from: start, to: NSPoint(x: 700, y: 900), screen: screen))
        XCTAssertFalse(MenuDropHint.invites(from: start, to: NSPoint(x: 700, y: 739), screen: screen))
        XCTAssertFalse(MenuDropHint.invites(from: NSPoint(x: 400, y: 860), to: NSPoint(x: 700, y: 890), screen: screen))
        XCTAssertFalse(MenuDropHint.invites(from: start, to: NSPoint(x: 1500, y: 890), screen: screen))
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 870)
        let size = NSSize(width: 180, height: 50)
        XCTAssertEqual(MenuDropHint.frame(size: size, icon: NSRect(x: 1000, y: 870, width: 30, height: 30), visible: visible),
                       NSRect(x: 925, y: 814, width: 180, height: 50))
        XCTAssertEqual(MenuDropHint.frame(size: size, icon: NSRect(x: 1405, y: 870, width: 30, height: 30), visible: visible).maxX, 1432)
    }

    private func glyphs(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat = 10, bold: Bool = false) -> [DocumentGlyph] {
        text.enumerated().compactMap { index, character in
            character == " " ? nil : DocumentGlyph(
                text: String(character), rect: CGRect(x: x + CGFloat(index) * size, y: y, width: size, height: size),
                size: size, bold: bold, index: index,
                spaced: index > 0 && Array(text)[index - 1] == " "
            )
        }
    }

    private func paragraphs(_ glyphs: [DocumentGlyph], split: (CGRect, CGRect) -> Bool = { _, _ in false }) -> [String] {
        DocumentParagraph.group(DocumentParagraph.lines(glyphs, split: split), split: split).map(\.text)
    }

    func testCellsSplitAtOneAndHalfCharacterGapOrRule() {
        XCTAssertEqual(paragraphs(glyphs("左格", x: 0, y: 0) + glyphs("右格", x: 35, y: 0)), ["左格右格"])
        XCTAssertEqual(paragraphs(glyphs("左格", x: 0, y: 0) + glyphs("右格", x: 35.1, y: 0)), ["左格", "右格"])
        XCTAssertEqual(paragraphs(glyphs("左格", x: 0, y: 0) + glyphs("右格", x: 22, y: 0)) { _, next in next.minX == 22 },
                       ["左格", "右格"])
    }

    func testWrappedLinesJoinWhileListsHeadingsAndColumnsStaySeparate() {
        XCTAssertEqual(paragraphs(glyphs("这是一句话", x: 0, y: 0) + glyphs("的后半", x: 0, y: 24)), ["这是一句话的后半"])
        XCTAssertEqual(paragraphs(glyphs("这是一句话", x: 0, y: 0) + glyphs("的后半", x: 0, y: 24.1)), ["这是一句话", "的后半"])
        XCTAssertEqual(paragraphs(glyphs("Hello big", x: 0, y: 0) + glyphs("world", x: 0, y: 14)), ["Hello big world"])
        XCTAssertEqual(paragraphs(glyphs("缩进首行文字", x: 20, y: 0) + glyphs("第二行的文字内容", x: 0, y: 14)), ["缩进首行文字第二行的文字内容"])
        XCTAssertEqual(paragraphs(glyphs("• 第一项", x: 0, y: 0) + glyphs("• 第二项", x: 0, y: 14)), ["• 第一项", "• 第二项"])
        XCTAssertEqual(paragraphs(glyphs("小标题", x: 0, y: 0, bold: true) + glyphs("正文内容", x: 0, y: 14)), ["小标题", "正文内容"])
        XCTAssertEqual(paragraphs(glyphs("短行", x: 0, y: 0) + glyphs("很长很长的另一段", x: 0, y: 14)), ["短行", "很长很长的另一段"])
        let columns = glyphs("左栏一行", x: 0, y: 0) + glyphs("右栏一行", x: 100, y: 0)
            + glyphs("左栏二行", x: 0, y: 14) + glyphs("右栏二行", x: 100, y: 14)
        XCTAssertEqual(paragraphs(columns), ["左栏一行左栏二行", "右栏一行右栏二行"])
    }

    func testRecognizedFontSizeFollowsTextWidthWithinLineHeight() {
        func size(_ text: String, _ width: CGFloat, _ height: CGFloat) -> CGFloat {
            DocumentParagraph.fontSize(text, lines: [CGRect(x: 0, y: 0, width: width, height: height)])
        }
        XCTAssertEqual(size("项目背景", 52, 17), 13, accuracy: 0.01)
        XCTAssertEqual(size("项目背景", 52, 20), 13, accuracy: 0.01)
        XCTAssertEqual(size("项目背景", 200, 20), 18, accuracy: 0.01)
        XCTAssertEqual(size("项目背景", 10, 20), 12, accuracy: 0.01)
    }

    private func tablePDF() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setStrokeColor(gray: 0, alpha: 1)
        for y in [160, 200, 240] { context.strokeLineSegments(between: [CGPoint(x: 40, y: y), CGPoint(x: 360, y: y)]) }
        for x in [40, 140, 360] { context.strokeLineSegments(between: [CGPoint(x: x, y: 160), CGPoint(x: x, y: 240)]) }
        func text(_ value: String, _ x: CGFloat, _ y: CGFloat) {
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
            ])), context)
        }
        text("Name", 48, 214)
        text("Value of the item", 148, 214)
        text("Mode", 48, 174)
        text("Second cell", 148, 174)
        context.endPDFPage()
        context.closePDF()
        return url
    }

    private func pixels(_ png: Data) throws -> DocumentRaster {
        let image = try ScreenCaptureService.decodeImage(png: png)
        let size = CGSize(width: image.width, height: image.height)
        return try DocumentRaster(size: size, scale: 1) { $0.draw(image, in: CGRect(origin: .zero, size: size)) }
    }

    func testTranslatedTableKeepsRulesShrinksTextAndExportsSelectablePDF() async throws {
        let url = try tablePDF()
        let output = url.deletingPathExtension().appendingPathExtension("out.pdf")
        defer { [url, output].forEach { try? FileManager.default.removeItem(at: $0) } }
        let reader = try DocumentReader(urls: [url])
        let layout = try await reader.page(1)
        XCTAssertEqual(layout.blocks.map(\.text), ["Name", "Value of the item", "Mode", "Second cell"])
        let name = layout.blocks[0]
        XCTAssertEqual(name.size, 12)
        XCTAssertLessThanOrEqual(name.box.maxX, 140)
        XCTAssertLessThanOrEqual(name.box.maxY, 100)
        XCTAssertGreaterThanOrEqual(name.cover.minY, 60)
        let short = DocumentText.fit("名称", in: name)
        XCTAssertEqual(short.size, 12)
        XCTAssertEqual(short.lines.count, 1)
        let long = String(repeating: "很长的译文内容", count: 6)
        let fitted = DocumentText.fit(long, in: name)
        XCTAssertLessThan(fitted.size, 12)
        XCTAssertLessThanOrEqual(fitted.bottom, 100)
        XCTAssertTrue(fitted.lines.allSatisfy { $0.origin.x + $0.width <= 140 })
        XCTAssertEqual(fitted.lines.reduce(0) { $0 + CTLineGetStringRange($1.line).length }, (long as NSString).length)
        let texts = [0: long, 1: "项目的值", 2: "模式", 3: "第二个单元格"]
        let before = try pixels(await reader.render(1, longestEdge: 800))
        let after = try pixels(await reader.render(1, longestEdge: 800, texts: texts))
        let white = DocumentColor(red: 255, green: 255, blue: 255)
        for x in [80, 280, 720] {
            XCTAssertEqual(after.ink(column: x, 125...435, on: white), before.ink(column: x, 125...435, on: white), accuracy: 0.01)
        }
        try await reader.export([(1, texts)], to: output)
        let pdf = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertEqual(pdf.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 400, height: 300))
        XCTAssertTrue(try XCTUnwrap(pdf.string).contains("第二个单元格"))
    }

    func testShortCellsInOneTextRunStayHorizontal() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = NSFont.systemFont(ofSize: 12)
        for (index, text) in ["类型", "背景", "范围", "目标"].enumerated() {
            context.textPosition = CGPoint(x: 40, y: 250 - CGFloat(index) * 50)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), context)
        }
        context.endPDFPage()
        context.closePDF()
        let layout = try await DocumentReader(urls: [url]).page(1)
        XCTAssertEqual(layout.turn, 0)
        XCTAssertEqual(layout.blocks.map(\.text), ["类型", "背景", "范围", "目标"])
    }

    @MainActor
    func testPDFTextLayerRenderSizeAndInvalidPage() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
        view.string = "TranSnap document"
        try view.dataWithPDF(inside: view.bounds).write(to: url)
        let reader = try DocumentReader(urls: [url])
        let layout = try await reader.page(1)
        XCTAssertEqual(layout.blocks.map(\.text), ["TranSnap document"])
        let block = try XCTUnwrap(layout.blocks.first)
        XCTAssertTrue(CGRect(origin: .zero, size: layout.size).contains(block.rect))
        XCTAssertLessThan(block.rect.midY, layout.size.height / 2)
        let image = try ScreenCaptureService.decodeImage(png: await reader.render(1, longestEdge: 3072))
        XCTAssertEqual(max(image.width, image.height), 3072)
        do {
            _ = try await reader.page(2)
            XCTFail("无效页码不应读取成功")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadInvalidFileName)
        }
    }

    @MainActor
    func testCroppedRotatedTextMatchesRenderedInkAndIsReplacedInPlace() async throws {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        view.string = "TranSnap document"
        view.textColor = .black
        view.backgroundColor = .white
        let pdf = try XCTUnwrap(PDFDocument(data: view.dataWithPDF(inside: view.bounds)))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        page.setBounds(CGRect(x: 2, y: 20, width: 280, height: 140), for: .cropBox)
        func ink(_ raster: DocumentRaster) -> CGRect {
            var result = CGRect.null
            for y in 0..<raster.height {
                for x in 0..<raster.width where raster.color(x, y).green < 128 {
                    result = result.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            return result
        }
        for angle in [0, 90, 180, 270] {
            page.rotation = angle
            XCTAssertTrue(pdf.write(to: url))
            let reader = try DocumentReader(urls: [url])
            let layout = try await reader.page(1)
            XCTAssertEqual(layout.blocks.map(\.text), [view.string], "\(angle)°")
            let value = try XCTUnwrap((layout.channelValue["blocks"] as? [[String: Any]])?.first)
            let rect = try CGRect(x: XCTUnwrap(value["x"] as? Double), y: XCTUnwrap(value["y"] as? Double),
                                  width: XCTUnwrap(value["width"] as? Double), height: XCTUnwrap(value["height"] as? Double))
                .applying(CGAffineTransform(scaleX: 2, y: 2))
            let original = ink(try pixels(await reader.render(1, longestEdge: 560)))
            XCTAssertFalse(original.isEmpty)
            XCTAssertTrue(rect.integral.contains(original), "\(angle)° · \(rect) · \(original)")
            let replaced = ink(try pixels(await reader.render(1, longestEdge: 560, texts: [0: "TranSnap"])))
            XCTAssertTrue(rect.integral.contains(replaced), "\(angle)° · \(rect) · \(replaced)")
            XCTAssertLessThan(max(replaced.width, replaced.height), max(original.width, original.height))
        }
    }
}
