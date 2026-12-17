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
        XCTAssertEqual(text, "TranSnap document")
        do {
            _ = try await reader.page(2)
            XCTFail("无效页码不应读取成功")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadInvalidFileName)
        }
    }
}
