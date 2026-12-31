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

    private func raster(_ size: CGSize, draw: (CGContext) -> Void) throws -> DocumentRaster {
        try DocumentRaster(size: size, scale: 2) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(gray: 0, alpha: 1)
            draw(context)
        }
    }

    func testStretchedGlyphsShrinkToInkSoAdjacentCellsStaySeparate() throws {
        let raster = try raster(CGSize(width: 200, height: 40)) { context in
            context.fill(CGRect(x: 11, y: 11, width: 8, height: 8))
            context.fill(CGRect(x: 30, y: 0, width: 1, height: 40))
            context.fill(CGRect(x: 36, y: 11, width: 8, height: 8))
        }
        let stretched = [
            DocumentGlyph(text: "左", rect: CGRect(x: 10, y: 10, width: 17.5, height: 10), size: 10, index: 0, spaced: false),
            DocumentGlyph(text: "右", rect: CGRect(x: 27.5, y: 10, width: 17.5, height: 10), size: 10, index: 1, spaced: false),
        ]
        XCTAssertEqual(paragraphs(stretched, split: raster.ruled), ["左右"])
        let refined = raster.refined(stretched)
        XCTAssertEqual(refined[0].rect.maxX, 19.6, accuracy: 0.6)
        XCTAssertEqual(refined[1].rect.minX, 35.4, accuracy: 0.6)
        XCTAssertEqual(paragraphs(refined, split: raster.ruled), ["左", "右"])
    }

    func testGlyphBoundsCoveringNextCellOrLineReturnToOwnInk() throws {
        let inks = [CGRect(x: 21, y: 11, width: 8, height: 8), CGRect(x: 51, y: 11, width: 8, height: 8),
                    CGRect(x: 61, y: 11, width: 8, height: 8), CGRect(x: 11, y: 51, width: 8, height: 8)]
        let raster = try raster(CGSize(width: 100, height: 70)) { context in
            inks.forEach { context.fill($0) }
            context.fill(CGRect(x: 40, y: 0, width: 1, height: 46))
        }
        let own = inks.map { $0.insetBy(dx: -1, dy: -1) }
        let stretched = [own[0].union(own[1]), own[1], own[2].union(own[3]), own[3]].enumerated().map { index, rect in
            DocumentGlyph(text: ["款", "更", "新", "单"][index], rect: rect, size: 10, index: index, spaced: false)
        }
        let refined = raster.refined(stretched)
        for (glyph, rect) in zip(refined, own) {
            XCTAssertEqual(glyph.rect.midX, rect.midX, accuracy: 0.6)
            XCTAssertEqual(glyph.rect.midY, rect.midY, accuracy: 0.6)
        }
        XCTAssertEqual(paragraphs(refined, split: raster.ruled), ["款", "更新", "单"])
    }

    func testTranslationUsesSpaceAboveBeforeShrinking() throws {
        func layout(rule: CGFloat?) throws -> DocumentPageLayout {
            let raster = try raster(CGSize(width: 100, height: 60)) { context in
                context.fill(CGRect(x: 11, y: 25, width: 38, height: 8))
                context.fill(CGRect(x: 0, y: 40, width: 100, height: 1))
                if let rule { context.fill(CGRect(x: 0, y: rule, width: 100, height: 1)) }
            }
            let lines = DocumentParagraph.lines(glyphs("原文内容", x: 10, y: 24), split: { _, _ in false })
            return DocumentPageLayout(size: CGSize(width: 100, height: 60), turn: 0,
                                      paragraphs: DocumentParagraph.group(lines, split: { _, _ in false }), raster: raster)
        }
        let text = [0: DocumentTranslation(text: "two short lines here")]
        let roomy = try XCTUnwrap(layout(rule: 8).regions(text)[0])
        let tight = try XCTUnwrap(layout(rule: 21).regions(text)[0])
        XCTAssertGreaterThan(roomy.bounds.height, tight.bounds.height)
        XCTAssertGreaterThan(roomy.bounds.minY, 9)
        XCTAssertLessThanOrEqual(roomy.bounds.maxY, 40.5)
    }

    func testRegionsCoverWholeTranslationAndOnlyReplacedTerms() throws {
        let raster = try raster(CGSize(width: 400, height: 200)) { $0.fill(CGRect(x: 21, y: 21, width: 78, height: 8)) }
        let paragraphs = DocumentParagraph.group(
            DocumentParagraph.lines(glyphs("返回cards列", x: 20, y: 20), split: { _, _ in false }), split: { _, _ in false }
        )
        let layout = DocumentPageLayout(size: CGSize(width: 400, height: 200), turn: 0, paragraphs: paragraphs, raster: raster)
        let term = try XCTUnwrap(DocumentTerm([2, 7, 2, 4]))
        let region = try XCTUnwrap(layout.regions([0: DocumentTranslation(text: "返回卡片列", terms: [term])])[0])
        XCTAssertEqual(region.source, [CGRect(x: 40, y: 20, width: 50, height: 10)])
        XCTAssertEqual(region.target.count, 1)
        XCTAssertEqual(region.target[0].minX, 40, accuracy: 0.5)
        XCTAssertEqual(region.target[0].width, 20, accuracy: 3)
        XCTAssertEqual(region.bounds.maxX - region.target[0].maxX, 10, accuracy: 3.5)
        let long = String(repeating: "long translation ", count: 12)
        let wrapped = try XCTUnwrap(layout.regions([0: DocumentTranslation(text: long)])[0])
        XCTAssertGreaterThan(wrapped.bounds.width, 200)
        XCTAssertGreaterThan(wrapped.bounds.height, 20)
        XCTAssertTrue(wrapped.target.isEmpty)
        XCTAssertNil(DocumentTerm([2, 2, 2, 4]))
    }

    func testReplacedTermKeepsOriginalGlyphsStrikethroughAndRowPitch() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        let output = url.deletingPathExtension().appendingPathExtension("out.pdf")
        defer { [url, output].forEach { try? FileManager.default.removeItem(at: $0) } }
        var box = CGRect(x: 0, y: 0, width: 240, height: 120)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        for (index, text) in ["返回 order 列表并等待", "系统更新库存信息"].enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 12), NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor.red.cgColor,
            ]))
            let baseline = 80 - CGFloat(index) * 20
            context.textPosition = CGPoint(x: 20, y: baseline)
            CTLineDraw(line, context)
            guard index == 0 else { continue }
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 20, y: baseline + 4, width: CTLineGetTypographicBounds(line, nil, nil, nil), height: 1))
        }
        context.endPDFPage()
        context.closePDF()
        let reader = try DocumentReader(urls: [url])
        let layout = try await reader.page(1)
        XCTAssertEqual(layout.blocks.map(\.text), ["返回 order 列表并等待系统更新库存信息"])
        let block = try XCTUnwrap(layout.blocks.first)
        XCTAssertEqual(try XCTUnwrap(block.pitch), 20, accuracy: 0.5)
        let term = try XCTUnwrap(DocumentTerm([3, 8, 3, 5]))
        let translation = DocumentTranslation(text: "返回 订单 列表并等待系统更新库存信息", terms: [term])
        let fitted = DocumentText.fit(translation, in: block)
        XCTAssertEqual(fitted.scale, 1)
        XCTAssertEqual(fitted.lines.count, 2)
        XCTAssertEqual(fitted.lines[1].origin.y - fitted.lines[0].origin.y, 20, accuracy: 0.5)
        let white = DocumentColor(red: 255, green: 255, blue: 255)
        let original = try pixels(await reader.render(1, longestEdge: 960))
        let replaced = try pixels(await reader.render(1, longestEdge: 960, translations: [0: translation]))
        let untouched = Int(block.segments[1].rect.maxX * 4) - 1
        let height = Int(block.rows[0].rect.minY * 4)...Int(block.rows[0].rect.maxY * 4)
        for x in 80...untouched {
            XCTAssertEqual(replaced.ink(column: x, height, on: white), original.ink(column: x, height, on: white), accuracy: 0.05)
        }
        let region = try XCTUnwrap(layout.regions([0: translation])[0]?.target.first)
        let columns = Int(region.minX * 4) + 2...Int(region.maxX * 4) - 2
        let stroke = Int((120 - 84.5) * 4)
        XCTAssertGreaterThanOrEqual(replaced.ink(row: stroke, columns, on: white), DocumentRaster.solid)
        try await reader.export([(1, [0: translation])], to: output)
        let text = try XCTUnwrap(PDFDocument(url: output)?.string)
        XCTAssertTrue(text.contains("订单"))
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
        let short = DocumentText.fit(DocumentTranslation(text: "名称"), in: name)
        XCTAssertEqual(short.size, 12)
        XCTAssertEqual(short.lines.count, 1)
        let long = String(repeating: "很长的译文内容", count: 6)
        let fitted = DocumentText.fit(DocumentTranslation(text: long), in: name)
        XCTAssertLessThan(fitted.size, 12)
        XCTAssertLessThanOrEqual(fitted.bounds.maxY, 100)
        XCTAssertTrue(fitted.lines.allSatisfy { $0.origin.x + $0.width <= 140 })
        XCTAssertEqual(fitted.lines.reduce(0) { $0 + CTLineGetStringRange($1.line).length }, (long as NSString).length)
        let texts = [long, "项目的值", "模式", "第二个单元格"].enumerated().reduce(into: [:]) {
            $0[$1.offset] = DocumentTranslation(text: $1.element)
        }
        let before = try pixels(await reader.render(1, longestEdge: 800))
        let after = try pixels(await reader.render(1, longestEdge: 800, translations: texts))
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
            let replaced = ink(try pixels(await reader.render(1, longestEdge: 560, translations: [0: DocumentTranslation(text: "TranSnap")])))
            XCTAssertTrue(rect.integral.contains(replaced), "\(angle)° · \(rect) · \(replaced)")
            XCTAssertLessThan(max(replaced.width, replaced.height), max(original.width, original.height))
        }
    }
}
