import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// Pages come out as pixels headless, with no GPU (W-AGENT-1 task 2): what `--paint-pages --png` and the agent
/// session's `render` write.
final class PagePainterTests: XCTestCase {
    private func painter(_ texts: [String]) -> PagePainter {
        let doc = RichDocument(paragraphs: texts.map { RichParagraph(text: $0) })
        return PagePainter(document: doc, setup: .letter, theme: headlessWordTheme())
    }

    private func darkPixels(_ painter: PagePainter, page: Int, scale: Double) throws -> Int {
        let image = try XCTUnwrap(painter.image(page: page, scale: scale))
        defer { image.dispose() }
        let rgba = try image.toByteData(format: .rawRgba)
        XCTAssertEqual(rgba.count, image.width * image.height * 4)
        var dark = 0
        var i = 0
        while i + 3 < rgba.count {
            if Int(rgba[i]) + Int(rgba[i + 1]) + Int(rgba[i + 2]) < 3 * 128 { dark += 1 }
            i += 4
        }
        return dark
    }

    func testAPageWithTextHasInkAndAnEmptyPageHasNone() throws {
        XCTAssertEqual(try darkPixels(painter([""]), page: 0, scale: 1), 0, "a blank page is white paper")
        XCTAssertGreaterThan(try darkPixels(painter(["Starling Office writes this page."]), page: 0, scale: 1), 50)
    }

    func testThePngHasThePagesPixelSizeAndIsTheSameEveryTime() throws {
        let p = painter(["One", "Two"])
        let size = p.pixelSize(page: 0, scale: 1.5)
        let rect = p.layout.pageRect(0)
        XCTAssertEqual(size.width, Int((rect.width * 1.5).rounded()))
        XCTAssertEqual(size.height, Int((rect.height * 1.5).rounded()))
        let png = try XCTUnwrap(p.png(page: 0, scale: 1.5))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "PNG signature")
        // IHDR: width and height, big-endian, at bytes 16 and 20
        func be32(_ at: Int) -> Int { png[at ..< at + 4].reduce(0) { $0 << 8 | Int($1) } }
        XCTAssertEqual(be32(16), size.width)
        XCTAssertEqual(be32(20), size.height)
        XCTAssertEqual(png, painter(["One", "Two"]).png(page: 0, scale: 1.5), "deterministic")
    }

    func testAPageThatDoesNotExistGivesNil() {
        let p = painter(["One"])
        XCTAssertEqual(p.pageCount, 1)
        XCTAssertNil(p.png(page: 1, scale: 1))
        XCTAssertNil(p.png(page: -1, scale: 1))
    }
}
