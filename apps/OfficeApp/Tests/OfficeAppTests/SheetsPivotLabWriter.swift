import XCTest
@testable import OfficeApp

/// Writes the Excel lab for the pivot Design tab, Clear All, table style precedence and Edit Links into $PIVOT_LAB_OUT
/// (a folder). Skipped without it.
final class SheetsPivotLabWriter: XCTestCase {
    private func data(_ wc: WorkbookController) {
        let rows: [[String]] = [["Region", "Product", "Quarter", "Sales"], ["East", "Pen", "Q1", "10"], ["West", "Pen", "Q2", "20"],
                                ["East", "Ink", "Q1", "5"], ["East", "Pen", "Q2", "30"], ["West", "Ink", "Q1", "8"], ["North", "Pen", "Q2", "7"],
                                ["North", "Ink", "Q1", "4"], ["West", "Pen", "Q1", "12"]]
        var inputs: [(CellAddress, String)] = []
        for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: c), v)) } }
        wc.setInputs(inputs)
    }
    private func add(_ wc: WorkbookController, cols: [Int] = [], _ layout: (inout PivotSpec) -> Void, style: ((inout SheetPivot) -> Void)? = nil) throws {
        wc.activeSheet = 0
        XCTAssertNil(wc.insertPivotTable(source: "Sheet1!A1:D9", rows: [0, 1], cols: cols, data: [PivotDataField(field: 3, function: .sum)],
                                         filters: [], origin: CellAddress("A3")!, newSheet: true))
        XCTAssertNil(wc.setPivotLayout(sheet: wc.sheet, pivot: 0, layout))
        if let style { wc.setPivotStyle(sheet: wc.sheet, pivot: 0, style) }
    }
    private func save(_ wc: WorkbookController, _ dir: String, _ name: String) throws {
        try Xlsx.write(wc.book).write(to: URL(fileURLWithPath: dir + "/" + name))
    }

    func testWriteLab() throws {
        guard let dir = ProcessInfo.processInfo.environment["PIVOT_LAB_OUT"] else { throw XCTSkip("PIVOT_LAB_OUT not set") }
        // 1. Report layouts, subtotals, blank rows and grand totals: one pivot a sheet (Sheet2 on), each laid out as the sheet's tab says.
        let forms = WorkbookController()
        data(forms)
        try add(forms) { _ in }                                                         // compact, subtotals at top
        try add(forms) { $0.form = .outline }
        try add(forms) { $0.form = .tabular }
        try add(forms) { $0.form = .outline; $0.subtotals = .bottom }
        try add(forms) { $0.form = .compact; $0.subtotals = .none }
        try add(forms) { $0.blankRows = true }
        try add(forms) { $0.form = .tabular; $0.blankRows = true; $0.subtotals = .bottom }
        try add(forms) { $0.grandTotalRow = false }
        try add(forms, cols: [2]) { _ in }                                              // grand totals on for rows and columns
        try add(forms, cols: [2]) { $0.grandTotalColumn = false }                       // "On for Rows Only"
        try add(forms, cols: [2]) { $0.grandTotalRow = false }                          // "On for Columns Only"
        try add(forms, cols: [2]) { $0.form = .tabular }
        try save(forms, dir, "lab1-pivot-layouts.xlsx")
        // 2. Styles: a sample of the gallery, with banded rows and columns, row and column headers off.
        let styles = WorkbookController()
        data(styles)
        for (name, rows, cols, rowH, colH) in [("PivotStyleLight1", false, false, true, true), ("PivotStyleLight16", true, false, true, true),
                                                ("PivotStyleLight22", false, true, true, true), ("PivotStyleMedium2", true, true, true, true),
                                                ("PivotStyleMedium9", true, false, false, true), ("PivotStyleMedium15", false, false, true, false),
                                                ("PivotStyleDark2", true, false, true, true), ("PivotStyleDark7", false, true, true, true)] {
            try add(styles, cols: [2], { $0.form = name.hasSuffix("2") ? .tabular : .compact }) {
                $0.style = name; $0.rowStripes = rows; $0.colStripes = cols; $0.rowHeaders = rowH; $0.colHeaders = colH
            }
        }
        try save(styles, dir, "lab2-pivot-styles.xlsx")
        // 3. Clear All: an empty pivot on Sheet2 (from A3).
        let empty = WorkbookController()
        data(empty)
        try add(empty) { _ in }
        XCTAssertNil(empty.clearPivot(sheet: empty.sheet, pivot: 0))
        try save(empty, dir, "lab3-pivot-clear-all.xlsx")
        // 4. Table style against a cell's own format: Medium2 with a header cell in its own white font and a body cell in its own
        //    red bold, beside Light9 and Medium9 (the tints Excel prints, DAE3F3 or D9E1F2).
        let tables = WorkbookController()
        data(tables)
        XCTAssertNil(tables.createTable(CellRange("A1:D9")!, hasHeaders: true, style: "TableStyleMedium2"))
        tables.setStyle({ $0.color = 0xFFFFFF }, range: CellRange("B1:B1")!)
        tables.setStyle({ $0.color = 0xFF0000; $0.bold = true }, range: CellRange("D3:D3")!)
        tables.setStyle({ $0.fill = 0xFFFF00 }, range: CellRange("A4:A4")!)
        var inputs: [(CellAddress, String)] = []
        for (r, row) in [["Name", "Score"], ["Ann", "3"], ["Bo", "4"], ["Cy", "5"]].enumerated() {
            for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: 6 + c), v)); inputs.append((CellAddress(row: r, col: 9 + c), v)) }
        }
        tables.setInputs(inputs)
        XCTAssertNil(tables.createTable(CellRange("G1:H4")!, hasHeaders: true, style: "TableStyleLight9"))
        XCTAssertNil(tables.createTable(CellRange("J1:K4")!, hasHeaders: true, style: "TableStyleMedium9"))
        try save(tables, dir, "lab4-table-own-format.xlsx")
        // 5. Edit Links: two linked books, then Break Link on the first, and Change Source of the first to Budget.xlsx.
        let linked = try SheetsEditLinksTests.linked()
        try linked.write(to: URL(fileURLWithPath: dir + "/lab5a-links.xlsx"))
        let broken = WorkbookController(); broken.load(try Xlsx.read(linked)); broken.breakLink(0)
        try save(broken, dir, "lab5b-links-break-first.xlsx")
        let changed = WorkbookController(); changed.load(try Xlsx.read(linked)); XCTAssertTrue(changed.changeLinkSource(0, to: "Budget.xlsx"))
        try save(changed, dir, "lab5c-links-change-source.xlsx")
    }
}
