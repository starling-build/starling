import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// X-FM-3: Excel's pattern fills (Format Cells > Fill: Pattern Color and Pattern Style). A file keeps
/// `<patternFill patternType fgColor bgColor>` as it was (it was saved as a solid fill of the averaged colour),
/// the screen draws the 8x8 hatch, and paper keeps the colour Excel's 600 dpi print averages to.
final class SheetsPatternFillTests: XCTestCase {
    private let a1 = CellAddress(row: 0, col: 0)

    private func styles(_ c: WorkbookController) throws -> String {
        let entry = try XCTUnwrap(Zip.read(try Xlsx.write(c.book)).first { $0.name == "xl/styles.xml" })
        return String(decoding: entry.data, as: UTF8.self)
    }

    func testTheShownColourIsTheAverageOfTheTile() {
        XCTAssertEqual(CellPattern.kinds.count, 17)
        for (k, _) in CellPattern.kinds { XCTAssertEqual(CellPattern.rows[k]?.count, 8, k) }
        // lightUp (Excel's own tile): 16 of 64 pixels; darkGrid: half.
        XCTAssertEqual(CellPattern(kind: "lightUp").coverage, 0.25, accuracy: 1e-9)
        XCTAssertEqual(CellPattern(kind: "darkGrid").coverage, 0.5, accuracy: 1e-9)
        // Excel's greys print a step lighter than their names: 75% Gray is a checkerboard, 6.25% two pixels in 64.
        XCTAssertEqual(CellPattern(kind: "darkGray").coverage, 0.5, accuracy: 1e-9)
        XCTAssertEqual(CellPattern(kind: "gray0625").coverage, 2.0 / 64, accuracy: 1e-9)
        // Automatic: black lines on white.
        let gray = CellPattern(kind: "darkGray").shown
        XCTAssertEqual(gray >> 16, gray & 0xFF)
        XCTAssertTrue((0x7E ... 0x81).contains(gray & 0xFF), String(gray, radix: 16))
    }

    func testFillAndPatternStayInStep() {
        var s = CellStyle()
        s.pattern = CellPattern(kind: "lightUp", color: 0xFF0000, background: 0xFFFF00)
        XCTAssertEqual(s.fill, s.pattern?.shown, "the fill is the colour the pattern averages to")
        s.fill = 0x00B0F0
        XCTAssertNil(s.pattern, "a solid fill from the ribbon replaces the pattern")
        XCTAssertEqual(s.fill, 0x00B0F0)
    }

    func testAPatternIsSavedAsItsPatternFillAndReadBack() throws {
        let c = WorkbookController()
        c.setInput("x", at: a1); c.select(a1)
        c.setStyle { $0.pattern = CellPattern(kind: "lightUp", color: 0xFF0000, background: 0xFFFF00) }
        let b2 = CellAddress(row: 1, col: 1)
        c.setInput("y", at: b2); c.select(b2)
        c.setStyle { $0.pattern = CellPattern(kind: "darkGrid") }
        let xml = try styles(c)
        XCTAssertTrue(xml.containsSubstring("<patternFill patternType=\"lightUp\"><fgColor rgb=\"FFFF0000\"/><bgColor rgb=\"FFFFFF00\"/></patternFill>"), xml)
        XCTAssertTrue(xml.containsSubstring("<patternFill patternType=\"darkGrid\"/>"), xml)
        let c2 = WorkbookController(); c2.load(try Xlsx.read(try Xlsx.write(c.book)))
        XCTAssertEqual(c2.style(at: a1).pattern, CellPattern(kind: "lightUp", color: 0xFF0000, background: 0xFFFF00))
        XCTAssertEqual(c2.style(at: b2).pattern, CellPattern(kind: "darkGrid"))
        XCTAssertEqual(c2.style(at: b2).fill, CellPattern(kind: "darkGrid").shown)
    }

    /// What Excel wrote (lab xfm3-pattern, F and G columns): a background of indexed 64 is drawn black; lines of indexed 64 are automatic.
    func testIndexedSixtyFourIsABlackBackgroundButAutomaticLines() throws {
        let c = WorkbookController()
        c.setInput("x", at: a1); c.select(a1)
        c.setStyle { $0.pattern = CellPattern(kind: "lightUp") }
        var entries = try Zip.read(try Xlsx.write(c.book))
        let i = try XCTUnwrap(entries.firstIndex { $0.name == "xl/styles.xml" })
        let xml = String(decoding: entries[i].data, as: UTF8.self)
            .replacingOccurrences(of: "<patternFill patternType=\"lightUp\"/>",
                                  with: "<patternFill patternType=\"lightUp\"><fgColor indexed=\"64\"/><bgColor indexed=\"64\"/></patternFill>")
        entries[i] = ZipEntry(name: entries[i].name, data: Data(xml.utf8))
        let c2 = WorkbookController(); c2.load(try Xlsx.read(try Zip.write(entries)))
        XCTAssertEqual(c2.style(at: a1).pattern, CellPattern(kind: "lightUp", color: nil, background: 0x000000))
    }

    func testASolidFillStaysSolid() throws {
        let c = WorkbookController()
        c.setInput("x", at: a1); c.select(a1)
        c.setStyle { $0.fill = 0x92D050 }
        XCTAssertTrue(try styles(c).containsSubstring("<patternFill patternType=\"solid\"><fgColor rgb=\"FF92D050\"/>"))
        let c2 = WorkbookController(); c2.load(try Xlsx.read(try Xlsx.write(c.book)))
        XCTAssertNil(c2.style(at: a1).pattern)
        XCTAssertEqual(c2.style(at: a1).fill, 0x92D050)
    }

    func testTheFillTabSetsPatternStyleAndColour() {
        var s = CellStyle(); s.fill = 0xFFFF00
        let old = CellFormatEdit.start(of: s)
        var new = old
        XCTAssertEqual(old.fill, 0xFFFF00); XCTAssertNil(old.pattern)
        new.pattern = "darkUp"; new.patternColor = 0x0070C0
        CellFormatEdit.between(old, new).apply(to: &s)
        XCTAssertEqual(s.pattern, CellPattern(kind: "darkUp", color: 0x0070C0, background: 0xFFFF00), "the background colour stays under the pattern")
        // Reopened, the dialog shows the background, style and colour apart.
        let again = CellFormatEdit.start(of: s)
        XCTAssertEqual(again.fill, 0xFFFF00); XCTAssertEqual(again.pattern, "darkUp"); XCTAssertEqual(again.patternColor, 0x0070C0)
        // Solid: the Pattern Color fills the cell.
        var solid = again; solid.pattern = "solid"
        CellFormatEdit.between(again, solid).apply(to: &s)
        XCTAssertNil(s.pattern); XCTAssertEqual(s.fill, 0x0070C0)
        // None: back to the background colour alone.
        var t = CellStyle(); t.pattern = CellPattern(kind: "lightGrid", background: 0x00B050)
        let o = CellFormatEdit.start(of: t); var none = o; none.pattern = nil
        CellFormatEdit.between(o, none).apply(to: &t)
        XCTAssertNil(t.pattern); XCTAssertEqual(t.fill, 0x00B050)
    }

    /// The hatch on screen, pixel for pixel: lightUp in red on yellow, one tile at 1 px a pixel.
    func testTheGridDrawsTheTile() throws {
        let p = CellPattern(kind: "lightUp", color: 0xFF0000, background: 0xFFFF00)
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, 16, 16))
        CellPatterns.paint(canvas, p, in: Rect.fromLTWH(0, 0, 16, 16))
        let image = try XCTUnwrap(recorder.endRecording().toImageSync(width: 16, height: 16))
        let rgba = [UInt8](try image.toByteData(format: .rawRgba))
        let rows = try XCTUnwrap(CellPattern.rows["lightUp"])
        for y in 0 ..< 16 {
            for x in 0 ..< 16 {
                let at = (y * 16 + x) * 4
                let on = rows[y % 8] >> UInt8(x % 8) & 1 == 1
                XCTAssertEqual(Array(rgba[at ..< at + 3]), on ? [255, 0, 0] : [255, 255, 0], "pixel \(x),\(y)")
            }
        }
    }
}
