import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The PivotTable Analyze tab: the field under the active cell, Refresh, Change Data Source and Select PivotTable.
final class SheetsPivotAnalyzeTests: XCTestCase {
    /// Region, Product, Sales over A1:C7; Sales, Region (no Product) over A10:B14.
    private func book() -> WorkbookController {
        let wc = WorkbookController()
        let rows: [[String]] = [["Region", "Product", "Sales"], ["East", "Pen", "10"], ["West", "Pen", "20"], ["East", "Ink", "5"],
                                ["East", "Pen", "30"], ["West", "Ink", "8"], ["North", "Pen", "7"]]
        var inputs: [(CellAddress, String)] = []
        for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: c), v)) } }
        let other: [[String]] = [["sales", "REGION"], ["100", "East"], ["1", "South"], ["2", "South"], ["50", "East"]]
        for (r, row) in other.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: 9 + r, col: c), v)) } }
        wc.setInputs(inputs)
        XCTAssertNil(wc.insertPivotTable(source: "Sheet1!A1:C7", rows: [0], cols: [], data: [PivotDataField(field: 2, function: .sum)], filters: [],
                                         origin: CellAddress("F1")!, newSheet: false))
        return wc
    }
    private func v(_ wc: WorkbookController, _ a: String) -> CellValue { wc.sheet.value(CellAddress(a)!) }

    func testActiveField() {
        let wc = book()
        wc.select(CellAddress("G2")!)
        XCTAssertEqual(wc.pivotIndex(at: wc.active), 0)
        XCTAssertEqual(wc.pivotActiveField(0), .value(0))
        wc.select(CellAddress("G1")!)
        XCTAssertEqual(wc.pivotActiveField(0), .value(0), "the value's heading")
        wc.select(CellAddress("F3")!)
        XCTAssertEqual(wc.pivotActiveField(0), .axis(0), "a row label")
        wc.select(CellAddress("F5")!)
        XCTAssertNil(wc.pivotActiveField(0), "the grand total row has no field")
        XCTAssertNil(wc.pivotIndex(at: CellAddress("H1")!))
        XCTAssertEqual(wc.pivotName(0), "PivotTable1")
    }

    func testRefreshOne() {
        let wc = book()
        wc.setInputs([(CellAddress("C2")!, "110")])
        XCTAssertEqual(v(wc, "G2"), .number(45))
        XCTAssertTrue(wc.refreshPivot(0))
        XCTAssertEqual(v(wc, "G2"), .number(145))
        wc.undo()
        XCTAssertEqual(v(wc, "G2"), .number(45))
    }

    func testChangeDataSourceFollowsHeadings() throws {
        let wc = book()
        XCTAssertEqual(wc.pivotSourceText(0), "Sheet1!$A$1:$C$7")
        // No sheet named: the old source's sheet. Headings match without case, wherever their columns are.
        XCTAssertNil(wc.changePivotSource(0, to: "$A$10:$B$14"))
        XCTAssertEqual(wc.sheet.pivots[0].source, "Sheet1!A10:B14")
        XCTAssertEqual(wc.sheet.pivots[0].made?.rows, [1])
        XCTAssertEqual(wc.sheet.pivots[0].made?.data.map(\.field), [0])
        XCTAssertEqual(v(wc, "F2"), .text("East")); XCTAssertEqual(v(wc, "G2"), .number(150))
        XCTAssertEqual(v(wc, "F3"), .text("South")); XCTAssertEqual(v(wc, "G3"), .number(3))
        XCTAssertEqual(v(wc, "F4"), .text("Grand Total")); XCTAssertEqual(v(wc, "G4"), .number(153))
        XCTAssertEqual(v(wc, "F5"), .empty, "the old table's last row is cleared")
        let saved = Dictionary(try Zip.read(try Xlsx.write(wc.book)).map { ($0.name, String(decoding: $0.data, as: UTF8.self)) }, uniquingKeysWith: { a, _ in a })
        XCTAssertTrue(try XCTUnwrap(saved["xl/pivotCache/pivotCacheDefinition1.xml"]).contains("<worksheetSource ref=\"A10:B14\" sheet=\"Sheet1\"/>"))
        wc.undo()
        XCTAssertEqual(wc.sheet.pivots[0].source, "Sheet1!A1:C7")
        XCTAssertEqual(v(wc, "G2"), .number(45))
    }

    func testChangeDataSourceProblems() {
        let wc = book()
        XCTAssertEqual(wc.changePivotSource(0, to: "B1:C7"), .needsRowField, "Region is gone, and it was the only row field")
        XCTAssertEqual(wc.changePivotSource(0, to: "Nowhere!A1:C7"), .noSource)
        XCTAssertEqual(wc.changePivotSource(0, to: "A1:H7"), .sourceNeedsHeaders, "a column with no heading")
        XCTAssertEqual(wc.sheet.pivots[0].source, "Sheet1!A1:C7", "nothing changed")
    }

    func testChangeDataSourceOverItself() {
        let wc = book()
        wc.setInputs([(CellAddress("D1")!, "Extra"), (CellAddress("E1")!, "More"), (CellAddress("D2")!, "1"), (CellAddress("E2")!, "1")])
        XCTAssertEqual(wc.changePivotSource(0, to: "A1:G7"), .destinationInsideSource)
    }

    func testSelectPivot() {
        let wc = book()
        wc.select(CellAddress("G3")!)
        wc.selectPivot(0)
        XCTAssertEqual(wc.selection, CellRange("F1:G5"))
    }

    /// The tab shows while the active cell is in the pivot, with its buttons; it leaves when the cell does.
    func testTabFollowsTheActiveCell() {
        let session = OfficeSession(kind: .workbook)
        let wc = session.workbook!
        let rows: [[String]] = [["Region", "Sales"], ["East", "10"], ["West", "20"]]
        var inputs: [(CellAddress, String)] = []
        for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: c), v)) } }
        wc.setInputs(inputs)
        XCTAssertNil(wc.insertPivotTable(source: "Sheet1!A1:B3", rows: [0], cols: [], data: [PivotDataField(field: 1, function: .sum)], filters: [],
                                         origin: CellAddress("E1")!, newSheet: false))
        func labels(_ tab: RibbonTab) -> [String] {
            let t = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: Center(child:
                SizedBox(width: 1600, height: 200, child: Ribbon(session: session, tab: tab, collapsed: false, onTab: { _ in }, onCollapse: {})))))
            defer { t.dispose() }
            return t.semantics().compactMap(\.label)
        }
        wc.select(CellAddress("A1")!)
        XCTAssertFalse(labels(.home).contains(RibbonTab.pivotAnalyze.title))
        wc.select(CellAddress("F2")!)
        let shown = labels(.pivotAnalyze)
        XCTAssertTrue(shown.contains(RibbonTab.pivotAnalyze.title))
        for b in ["Sum of Sales", "Refresh", "Change Data Source", "Field Settings", "Insert Slicer", "Field List"] { XCTAssertTrue(shown.contains { $0.hasSuffix(b) }, b) }
    }
}
