import XCTest
@testable import OfficeApp

/// The built-in pivot styles (ECMA-376's presetTableStyles), by the parts of a pivot made here.
final class SheetsPivotStyleTests: XCTestCase {
    /// Region, Product, Sales over A1:C7, and a pivot of Sales by Region then Product at F1.
    private func pivot(cols: [Int] = []) -> WorkbookController {
        let wc = WorkbookController()
        let rows: [[String]] = [["Region", "Product", "Sales"], ["East", "Pen", "10"], ["West", "Pen", "20"], ["East", "Ink", "5"],
                                ["East", "Pen", "30"], ["West", "Ink", "8"], ["North", "Pen", "7"]]
        var inputs: [(CellAddress, String)] = []
        for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: c), v)) } }
        wc.setInputs(inputs)
        XCTAssertNil(wc.insertPivotTable(source: "Sheet1!A1:C7", rows: cols.isEmpty ? [0, 1] : [0], cols: cols,
                                         data: [PivotDataField(field: 2, function: .sum)], filters: [],
                                         origin: CellAddress("F1")!, newSheet: false))
        return wc
    }
    private let theme = Xlsx._themeColors(nil)          // Office 2013: accent1 4472C4
    /// Accent 1 at the style's tints (Excel's print of PivotStyleLight16 over 5B9BD5 is DDEBF7 and 9BC2E6).
    private let light = Xlsx._tinted(0x4472C4, 0.79998), rule = Xlsx._tinted(0x4472C4, 0.39998)
    private func look(_ wc: WorkbookController, _ a: String) -> TableCellLook? {
        PivotStyles.look(wc.sheet.pivots[0], CellAddress(a)!, theme: theme)
    }

    func testOuterItemsAreSubheadings() {
        let wc = pivot()
        let p = wc.sheet.pivots[0]
        XCTAssertEqual(p.ref, CellRange("F1:G10"))
        XCTAssertEqual(p.subheadingRows, [1: 0, 4: 0, 6: 0])        // East, North, West on lines of their own
    }

    func testRepeatAllItemLabels() {
        let wc = pivot()
        XCTAssertNil(wc.setPivotLayout(sheet: wc.sheet, pivot: 0) { $0.form = .tabular; $0.repeatLabels = true })
        func text(_ a: String) -> String? { wc.sheet.cells[CellAddress(a)!].map { NumberFormat.display($0.value, "General", width: 255).text } }
        XCTAssertEqual(text("F2"), "East"); XCTAssertEqual(text("G2"), "Ink")
        XCTAssertEqual(text("F3"), "East"); XCTAssertEqual(text("G3"), "Pen")    // repeated, not left blank
        XCTAssertEqual(text("F4"), "East Total")
        XCTAssertNil(wc.setPivotLayout(sheet: wc.sheet, pivot: 0) { $0.form = .outline })
        XCTAssertEqual(text("F2"), "East"); XCTAssertNil(text("G2"))              // the heading line stays as it was
        XCTAssertEqual(text("F3"), "East"); XCTAssertEqual(text("G3"), "Ink")
        // The file: fillDownLabels on the outer row field, read back the same.
        let p = wc.sheet.pivots[0], src = PivotSource.read(p.source!, book: wc.book)!
        let xml = PivotWriter.table(p.made!, src, PivotCalc.layout(p.made!, src), cacheId: 1, style: "PivotStyleLight16")
        XCTAssertTrue(xml.containsSubstring("<x14:pivotField fillDownLabels=\"1\"/>"))
        XCTAssertEqual(PivotsXML.spec(XNode.parse(Data(xml.utf8))!)?.repeatLabels, true)
        XCTAssertNil(wc.setPivotLayout(sheet: wc.sheet, pivot: 0) { $0.repeatLabels = false })
        XCTAssertNil(text("F3"))
    }

    func testLight16() {
        let wc = pivot()
        let head = look(wc, "F1")
        XCTAssertEqual(head?.fill, light); XCTAssertEqual(head?.bold, true); XCTAssertEqual(head?.bottom, rule)
        let east = look(wc, "F2")
        XCTAssertEqual(east?.bold, true); XCTAssertEqual(east?.bottom, rule); XCTAssertNil(east?.fill)
        let ink = look(wc, "F3")
        XCTAssertEqual(ink?.bold, false); XCTAssertNil(ink?.fill); XCTAssertNil(ink?.bottom)
        let total = look(wc, "G10")
        XCTAssertEqual(total?.fill, light); XCTAssertEqual(total?.bold, true); XCTAssertEqual(total?.top, rule)
        XCTAssertNil(look(wc, "H1"))                       // outside
    }

    func testBandedRows() {
        let wc = pivot()
        wc.sheet.pivots[0].rowStripes = true
        XCTAssertEqual(look(wc, "G2")?.fill, 0xD9D9D9)     // the first band: white darkened 15%
        XCTAssertNil(look(wc, "G3")?.fill)                 // the second is plain
        XCTAssertEqual(look(wc, "G4")?.fill, 0xD9D9D9)
    }

    func testMediumAndDarkStyles() {
        let wc = pivot()
        wc.sheet.pivots[0].style = "PivotStyleMedium9"
        XCTAssertEqual(look(wc, "F1")?.fill, 0x4472C4); XCTAssertEqual(look(wc, "F1")?.color, 0xFFFFFF)
        wc.sheet.pivots[0].style = "PivotStyleDark2"
        XCTAssertNotNil(look(wc, "F1")?.fill)
        wc.sheet.pivots[0].style = "PivotStyleNoSuchThing"
        XCTAssertNil(look(wc, "F1"))
    }

    func testGrandTotalColumn() {
        let wc = pivot(cols: [1])
        XCTAssertEqual(wc.sheet.pivots[0].grandTotalColumns, 1)
        XCTAssertEqual(wc.sheet.pivots[0].ref.right, CellAddress("I1")!.col)
    }

    func testDesignTabActionsUndo() {
        let wc = pivot()
        wc.select(CellAddress("A1")!); XCTAssertNil(wc.activePivot)   // the source, not the pivot
        wc.select(CellAddress("F2")!)
        XCTAssertEqual(wc.activePivot, 0)
        XCTAssertNil(wc.setPivotLayout(sheet: wc.sheet, pivot: 0) { $0.form = .tabular; $0.grandTotalRow = false })
        XCTAssertEqual(wc.sheet.pivots[0].made?.form, .tabular)
        XCTAssertFalse(wc.sheet.pivots[0].grandTotalRow)
        XCTAssertEqual(wc.sheet.pivots[0].labelColumns, 2)
        wc.setPivotStyle(sheet: wc.sheet, pivot: 0) { $0.style = "PivotStyleDark3"; $0.rowStripes = true }
        XCTAssertEqual(wc.sheet.pivots[0].style, "PivotStyleDark3")
        wc.undo()
        XCTAssertEqual(wc.sheet.pivots[0].style, "PivotStyleLight16"); XCTAssertFalse(wc.sheet.pivots[0].rowStripes)
        wc.undo()
        XCTAssertEqual(wc.sheet.pivots[0].made?.form, .compact)
        XCTAssertTrue(wc.sheet.pivots[0].grandTotalRow)
    }

    func testClearAllLeavesAnEmptyPivotAndUndoes() {
        let wc = pivot()
        XCTAssertNil(wc.clearPivot(sheet: wc.sheet, pivot: 0))
        let p = wc.sheet.pivots[0]
        XCTAssertEqual(p.made?.isEmpty, true)
        XCTAssertEqual(p.ref, CellRange("F1:H18"))                  // Excel's empty pivot: 3 columns by 18 rows
        XCTAssertEqual(wc.sheet.cells[CellAddress("G10")!]?.input, "")
        XCTAssertNil(look(wc, "F1"))                                 // no style drawn
        // Excel's empty pivot is a grey frame of blank cells: 999999 outside, white between the cells.
        func borders(_ a: String) -> CellStyle.Borders { wc.book.style(wc.sheet.cells[CellAddress(a)!]?.style ?? 0).borders }
        let corner = borders("F1"), inner = borders("G10"), last = borders("H18")
        XCTAssertEqual(corner.colors["left"], 0x999999); XCTAssertEqual(corner.colors["top"], 0x999999); XCTAssertFalse(corner.right)
        XCTAssertEqual(inner.colors["left"], 0xFFFFFF); XCTAssertEqual(inner.colors["top"], 0xFFFFFF); XCTAssertFalse(inner.bottom)
        XCTAssertEqual(last.colors["right"], 0x999999); XCTAssertEqual(last.colors["bottom"], 0x999999)
        XCTAssertNil(wc.sheet.cells[CellAddress("I1")!])
        wc.select(CellAddress("G5")!); XCTAssertEqual(wc.activePivot, 0)
        let src = PivotSource.read(p.source!, book: wc.book)!
        let xml = PivotWriter.table(p.made!, src, PivotCalc.layout(p.made!, src), cacheId: 1, style: "PivotStyleLight16")
        XCTAssertTrue(xml.containsSubstring("<location ref=\"F1:H18\" firstHeaderRow=\"1\" firstDataRow=\"1\" firstDataCol=\"0\"/>"))
        XCTAssertFalse(xml.containsSubstring("<rowFields")); XCTAssertFalse(xml.containsSubstring("<dataFields"))
        wc.undo()
        XCTAssertEqual(wc.sheet.pivots[0].ref, CellRange("F1:G10"))
        XCTAssertEqual(wc.sheet.cells[CellAddress("G10")!]?.value, .number(80))
    }

    func testGalleryHoldsEveryBuiltInStyle() {
        XCTAssertEqual(PivotStyles.builtIn("Light").count, 28)
        XCTAssertEqual(PivotStyles.builtIn("Medium").count, 28)
        XCTAssertEqual(PivotStyles.builtIn("Dark").count, 28)
        XCTAssertEqual(PivotStyles.builtIn("Light").first, "PivotStyleLight1")
        XCTAssertEqual(PivotStyles.swatch("PivotStyleMedium9", theme: theme), 0x4472C4)
    }
}
