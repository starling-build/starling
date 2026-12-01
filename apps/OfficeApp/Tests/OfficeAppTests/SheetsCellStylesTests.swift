// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FlutterSwiftBridge
import Flutter
@testable import OfficeApp

/// X-FM-6: Home > Cell Styles. A style gives a cell its look and is saved as a real named cell style.
final class SheetsCellStylesTests: XCTestCase {
    private func controller() -> WorkbookController {
        let c = WorkbookController()
        c.setInput("12", at: CellAddress("A1")!)
        c.setInput("x", at: CellAddress("B1")!)
        c.select(CellAddress("A1")!)
        return c
    }

    private func styles(_ data: Data) throws -> String {
        String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "xl/styles.xml" }).data, as: UTF8.self)
    }

    func testGoodGivesTheCellItsLookAndName() throws {
        let c = controller()
        c.applyCellStyle("Good")
        let s = c.style(at: CellAddress("A1")!)
        XCTAssertEqual(s.namedStyle, "Good")
        XCTAssertEqual(s.fill, 0xC6EFCE)
        XCTAssertEqual(s.color, 0x006100)
        XCTAssertNil(c.style(at: CellAddress("B1")!).namedStyle, "only the selection")
    }

    func testAStyleKeepsAlignmentAndAddsToOneUndoStep() throws {
        let c = controller()
        c.setStyle { $0.hAlign = .right; $0.wrap = true; $0.bold = true }
        c.applyCellStyle("Heading 1")
        let s = c.style(at: CellAddress("A1")!)
        XCTAssertEqual(s.hAlign, .right)
        XCTAssertTrue(s.wrap)
        XCTAssertTrue(s.bold, "Heading 1 is bold")
        XCTAssertEqual(s.fontSize, 15)
        XCTAssertEqual(s.borders.kinds["bottom"], "thick")
        c.undo()
        XCTAssertNil(c.style(at: CellAddress("A1")!).namedStyle)
        XCTAssertEqual(c.style(at: CellAddress("A1")!).hAlign, .right)
    }

    func testNormalTakesTheStyleOff() throws {
        let c = controller()
        c.applyCellStyle("Bad")
        c.applyCellStyle("Normal")
        let s = c.style(at: CellAddress("A1")!)
        XCTAssertNil(s.namedStyle)
        XCTAssertNil(s.fill)
        XCTAssertNil(s.color)
    }

    func testTheStyleIsSavedAsARealCellStyle() throws {
        let c = controller()
        c.applyCellStyle("Good")
        c.select(CellAddress("B1")!)
        c.applyCellStyle("20% - Accent2")
        let x = try styles(try Xlsx.write(c.book))
        XCTAssertTrue(x.containsSubstring("<cellStyle name=\"Good\" xfId=\"1\" builtinId=\"26\"/>"), x)
        XCTAssertTrue(x.containsSubstring("<cellStyle name=\"20% - Accent2\" xfId=\"2\" builtinId=\"34\"/>"), x)
        XCTAssertTrue(x.containsSubstring("<cellStyleXfs count=\"3\">"), x)
        XCTAssertTrue(x.containsSubstring("<cellStyles count=\"3\">"), x)
        XCTAssertTrue(x.containsSubstring("<cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/>"), x)
        // The cell formats point at them.
        XCTAssertTrue(x.containsSubstring("xfId=\"1\""), x)
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(back.style(back.sheets[0].cells[CellAddress("A1")!]!.style).namedStyle, "Good")
        XCTAssertEqual(back.style(back.sheets[0].cells[CellAddress("B1")!]!.style).namedStyle, "20% - Accent2")
    }

    func testBoldOnAStyledCellKeepsItsNameAndTheStyleItsLook() throws {
        let c = controller()
        c.applyCellStyle("Bad")
        c.setStyle { $0.bold = true }
        XCTAssertEqual(c.style(at: CellAddress("A1")!).namedStyle, "Bad")
        let back = try Xlsx.read(try Xlsx.write(c.book))
        let s = back.style(back.sheets[0].cells[CellAddress("A1")!]!.style)
        XCTAssertEqual(s.namedStyle, "Bad")
        XCTAssertTrue(s.bold)
        XCTAssertEqual(s.fill, 0xFFC7CE)
        // The style's own definition is the unmodified one (not bold).
        let x = try styles(try Xlsx.write(c.book))
        let styleXfs = try XCTUnwrap(x.components(separatedBy: "<cellStyleXfs").dropFirst().first?.components(separatedBy: "</cellStyleXfs>").first)
        let own = try XCTUnwrap(styleXfs.components(separatedBy: "<xf ").last)
        let fontId = try XCTUnwrap(Int(try XCTUnwrap(own.components(separatedBy: "fontId=\"").dropFirst().first).prefix { $0 != "\"" }))
        let fonts = try XCTUnwrap(x.components(separatedBy: "<fonts").dropFirst().first?.components(separatedBy: "</fonts>").first)
        let font = fonts.components(separatedBy: "<font>").dropFirst().map { String($0) }[fontId]
        XCTAssertFalse(font.containsSubstring("<b/>"), "Bad's own font is not bold: " + font)
        XCTAssertTrue(font.containsSubstring("9C0006"), font)
    }

    func testAFileStylesNameIsKeptAndNormalClearsIt() throws {
        let c = controller()
        c.applyCellStyle("Input")
        let saved = try Xlsx.write(c.book)
        let d = WorkbookController()
        d.load(try Xlsx.read(saved))
        XCTAssertEqual(d.style(at: CellAddress("A1")!).namedStyle, "Input")
        d.select(CellAddress("A1")!)
        d.applyCellStyle("Normal")
        let x = try styles(try Xlsx.write(d.book))
        XCTAssertFalse(x.containsSubstring("builtinId=\"20\"") && x.containsSubstring("xfId=\"1\" applyNumberFormat"), "A1 is Normal again")
        let back = try Xlsx.read(try Xlsx.write(d.book))
        XCTAssertNil(back.style(back.sheets[0].cells[CellAddress("A1")!]!.style).namedStyle)
    }

    func testEveryBuiltInStyleHasItsOwnNumberAndName() {
        let ids = CellStyleCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "the builtinIds are unique")
        XCTAssertEqual(CellStyleCatalog.entry(named: "Heading 1")?.id, 16)
        XCTAssertEqual(CellStyleCatalog.entry(named: "Accent6")?.id, 49)
        XCTAssertEqual(CellStyleCatalog.entry(named: "60% - Accent3")?.id, 40)
        XCTAssertEqual(CellStyleCatalog.entry(named: "Total")?.id, 25)
        XCTAssertEqual(CellStyleCatalog.entry(named: "Percent")?.id, 5)
    }

    /// (Set CELLSTYLES_SAMPLE to keep a workbook that wears every built-in style, to open it in Excel.)
    func testSampleWorkbookForExcel() throws {
        guard let out = ProcessInfo.processInfo.environment["CELLSTYLES_SAMPLE"] else { return }
        let c = WorkbookController()
        for (i, e) in CellStyleCatalog.all.enumerated() {
            let a = CellAddress(row: i, col: 0)
            c.setInput(e.group == .number ? "1234.5" : e.name, at: a)
            c.select(a)
            c.applyCellStyle(e.name)
        }
        try Xlsx.write(c.book).write(to: URL(fileURLWithPath: out))
    }
}
