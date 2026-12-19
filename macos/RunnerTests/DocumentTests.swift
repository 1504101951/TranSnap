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

    @MainActor
    func testPDFTextLayerAndBounds() async throws {
        let pdf = PDFDocument()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
        view.string = "TranSnap document"
        let parsed = try XCTUnwrap(PDFDocument(data: view.dataWithPDF(inside: view.bounds)))
        pdf.insert(try XCTUnwrap(parsed.page(at: 0)), at: 0)
        XCTAssertTrue(pdf.write(to: url))
        let reader = try DocumentReader(urls: [url], scale: 1)
        let text = try await reader.page(1)
        XCTAssertEqual(text.blocks.map(\.text), ["TranSnap document"])
        let block = try XCTUnwrap(text.blocks.first)
        XCTAssertTrue(CGRect(origin: .zero, size: text.size).contains(block.rect))
        XCTAssertLessThan(block.rect.midY, text.size.height / 2)
        let png = try await reader.render(1, longestEdge: 3072)
        let image = try ScreenCaptureService.decodeImage(png: png)
        XCTAssertEqual(max(image.width, image.height), 3072)
        let scaled = try DocumentReader(urls: [url], scale: 2)
        let larger = try await scaled.page(1)
        XCTAssertEqual(larger.size.width, text.size.width * 2)
        let largerBlock = try XCTUnwrap(larger.blocks.first)
        XCTAssertEqual(largerBlock.rect, block.rect.applying(CGAffineTransform(scaleX: 2, y: 2)))
        do {
            _ = try await reader.page(2)
            XCTFail("无效页码不应读取成功")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadInvalidFileName)
        }
    }

    @MainActor
    func testCroppedRotatedTextMatchesRenderedInk() async throws {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        view.string = "TranSnap document"
        view.textColor = .black
        view.backgroundColor = .white
        let pdf = try XCTUnwrap(PDFDocument(data: view.dataWithPDF(inside: view.bounds)))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        page.setBounds(CGRect(x: 2, y: 20, width: 280, height: 140), for: .cropBox)
        for angle in [0, 90, 180, 270] {
            page.rotation = angle
            XCTAssertTrue(pdf.write(to: url))
            let reader = try DocumentReader(urls: [url], scale: 2)
            let text = try await reader.page(1)
            let block = try XCTUnwrap(text.blocks.first)
            XCTAssertEqual(block.text, view.string)
            let png = try await reader.render(1, longestEdge: 560)
            let image = try ScreenCaptureService.decodeImage(png: png)
            XCTAssertEqual(text.size, CGSize(width: image.width, height: image.height))
            let context = try XCTUnwrap(CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ))
            context.draw(image, in: CGRect(origin: .zero, size: text.size))
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            var ink = CGRect.null
            for y in 0..<image.height {
                for x in 0..<image.width where pixels[y * image.width + x] < 128 {
                    ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            XCTAssertFalse(ink.isEmpty)
            XCTAssertTrue(block.rect.integral.contains(ink), "\(angle)° · \(block.rect) · \(ink)")
        }
    }

    func testPixelRectFlipsAfterScaleAndCropOffset() {
        let box = CGRect(x: 18, y: 40, width: 90, height: 12)
        let transform = CGAffineTransform(scaleX: 2, y: 2).translatedBy(x: -8, y: -10)
        XCTAssertEqual(DocumentReader.pixels(box, transform: transform, height: 200),
                       CGRect(x: 20, y: 116, width: 180, height: 24))
    }

    func testTextLinesFollowWindowsParagraphsReadingOrderAndJoinThresholds() {
        func row(_ text: String, _ x: CGFloat, _ y: CGFloat, height: CGFloat = 10) -> DocumentText.Line {
            DocumentText.Line(text: text, rect: CGRect(x: x, y: y, width: 100, height: height))
        }
        let joined = DocumentText.paragraphs([row("中文API!", 0, 12), row("Hello", 0, 0)])
        XCTAssertEqual(joined.map(\.text), ["Hello 中文API!"])
        XCTAssertEqual(joined.first?.rect, CGRect(x: 0, y: 0, width: 100, height: 22))
        let table = DocumentText.paragraphs([row("right", 120, 0), row("left", 0, 1), row("row2", 0, 13)])
        XCTAssertEqual(table.map(\.text), ["left", "right", "row2"])
        let list = ["• 第一", "- 二", "* 三", "1) text", "12. last"]
        XCTAssertEqual(DocumentText.paragraphs(list.enumerated().map {
            row($0.element, 0, CGFloat($0.offset * 12))
        }).map(\.text), list)
        let lines = [row("中", 0, 0), row("文", 10, 18), row("分", 10, 36.01),
                     row("开", 10, 48, height: 6.49), row("行", 40, 60)]
        XCTAssertEqual(DocumentText.paragraphs(lines).map(\.text), ["中文", "分", "开", "行"])
        let decimals = [row("-2°C", 0, 0), row("12.5%", 0, 12), row("1.0.8", 0, 24)]
        XCTAssertEqual(DocumentText.paragraphs(decimals).map(\.text), ["-2°C 12.5% 1.0.8"])
    }
}
