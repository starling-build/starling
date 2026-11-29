import XCTest
@testable import OfficeApp

/// The Design tab's layouts: report form, subtotals, blank lines and grand totals, laid out and written.
final class SheetsPivotLayoutTests: XCTestCase {
    private let src: PivotSource = {
        let wc = WorkbookController()
        let rows: [[String]] = [["Region", "Product", "Sales"], ["East", "Pen", "10"], ["West", "Pen", "20"], ["East", "Ink", "5"],
                                ["East", "Pen", "30"], ["West", "Ink", "8"], ["North", "Pen", "7"]]
        var inputs: [(CellAddress, String)] = []
        for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: c), v)) } }
        wc.setInputs(inputs)
        return PivotSource.read("Sheet1!A1:C7", book: wc.book)!
    }()

    private func spec(_ form: PivotForm, _ sub: PivotSubtotals = .top, cols: [Int] = [], blank: Bool = false) -> PivotSpec {
        var s = PivotSpec(name: "PivotTable1", rows: cols.isEmpty ? [0, 1] : [0], cols: cols, data: [PivotDataField(field: 2, function: .sum)],
                          filters: [], origin: CellAddress("F1")!)
        s.form = form; s.subtotals = sub; s.blankRows = blank
        return s
    }
    /// The table as text, a line per row, cells joined by "|".
    private func grid(_ lay: PivotLayout) -> [String] {
        let r = lay.location
        return (r.top ... r.bottom).map { y in
            (r.left ... r.right).map { x in
                switch lay.cells[CellAddress(row: y, col: x)] {
                case .text(let t)?: return t
                case .number(let n)?: return PivotCalc.numText(n)
                default: return ""
                }
            }.joined(separator: "|")
        }
    }
    private func items(_ lay: PivotLayout) -> [String] {
        lay.rowItems.map { ($0.t ?? "") + "/\($0.r)/" + $0.x.map(String.init).joined(separator: ",") }
    }

    func testCompactIsAsBefore() {
        let lay = PivotCalc.layout(spec(.compact), src)
        XCTAssertEqual(grid(lay), ["Row Labels|Sum of Sales", "East|45", "Ink|5", "Pen|40", "North|7", "Pen|7", "West|28", "Ink|8", "Pen|20", "Grand Total|80"])
        XCTAssertEqual(items(lay), ["/0/0", "/1/0", "/1/1", "/0/1", "/1/1", "/0/2", "/1/0", "/1/1", "grand/0/0"])
        XCTAssertEqual(lay.subheadingLines, [1: 0, 4: 0, 6: 0])
    }

    func testTabular() {
        let lay = PivotCalc.layout(spec(.tabular), src)
        XCTAssertEqual(grid(lay), ["Region|Product|Sum of Sales", "East|Ink|5", "|Pen|40", "East Total||45", "North|Pen|7", "North Total||7",
                                   "West|Ink|8", "|Pen|20", "West Total||28", "Grand Total||80"])
        XCTAssertEqual(items(lay), ["/0/0,0", "/1/1", "default/0/0", "/0/1,1", "default/0/1", "/0/2,0", "/1/1", "default/0/2", "grand/0/0"])
        XCTAssertEqual(lay.firstDataCol, 2)
        XCTAssertEqual(lay.subtotalLines, [3: 0, 5: 0, 8: 0])
        XCTAssertTrue(lay.buttons.contains(CellAddress("G1")!))
    }

    func testOutlineWithoutSubtotals() {
        let lay = PivotCalc.layout(spec(.outline, .none), src)
        XCTAssertEqual(grid(lay), ["Region|Product|Sum of Sales", "East||", "|Ink|5", "|Pen|40", "North||", "|Pen|7", "West||", "|Ink|8", "|Pen|20", "Grand Total||80"])
    }

    func testCompactBottomSubtotalsAndBlankLines() {
        let lay = PivotCalc.layout(spec(.compact, .bottom, blank: true), src)
        XCTAssertEqual(grid(lay).prefix(7), ["Row Labels|Sum of Sales", "East|", "Ink|5", "Pen|40", "East Total|45", "|", "North|"])
        XCTAssertEqual(items(lay).prefix(5), ["/0/0", "/1/0", "/1/1", "default/0/0", "blank/0/0"])
    }

    func testGrandTotalsOff() {
        var s = spec(.compact, cols: [1])
        s.grandTotalRow = false; s.grandTotalColumn = false
        let lay = PivotCalc.layout(s, src)
        XCTAssertEqual(grid(lay), ["Sum of Sales|Column Labels|", "Row Labels|Ink|Pen", "East|5|40", "North||7", "West|8|20"])
        XCTAssertEqual(lay.grandTotalCols, 0)
        let xml = PivotWriter.table(s, src, lay, cacheId: 1, style: "PivotStyleLight16")
        XCTAssertTrue(xml.contains(" rowGrandTotals=\"0\" colGrandTotals=\"0\""), xml)
        XCTAssertFalse(xml.contains("t=\"grand\""))
    }

    func testWrittenFormReadsBack() {
        for form in PivotForm.allCases {
            for sub in PivotSubtotals.allCases {
                var s = spec(form, sub, blank: true)
                s.grandTotalColumn = false
                let lay = PivotCalc.layout(s, src)
                let xml = PivotWriter.table(s, src, lay, cacheId: 1, style: "PivotStyleLight16")
                guard let back = XNode.parse(Data(xml.utf8)).flatMap({ PivotsXML.spec($0) }) else { XCTFail("\(form) \(sub)"); continue }
                XCTAssertEqual(back.form, form)
                XCTAssertEqual(back.subtotals, form == .tabular && sub == .top ? .bottom : sub, "\(form)")
                XCTAssertTrue(back.blankRows); XCTAssertFalse(back.grandTotalColumn); XCTAssertTrue(back.grandTotalRow)
            }
        }
    }

    func testStyleInfoIsPatchedIntoAFilePart() {
        let part = "<pivotTableDefinition><location ref=\"A1:B3\"/><pivotFields count=\"1\"><pivotField><extLst/></pivotField></pivotFields><dataFields count=\"1\"><dataField fld=\"0\"/></dataFields><extLst><ext/></extLst></pivotTableDefinition>"
        let info = SheetPivot.styleInfo("PivotStyleMedium2", rowStripes: true)
        let added = PivotsXML.withStyleInfo(part, info)
        XCTAssertTrue(added.contains("</dataFields>" + info + "<extLst><ext/>"), added)
        let again = PivotsXML.withStyleInfo(added, SheetPivot.styleInfo("PivotStyleDark1"))
        XCTAssertTrue(again.contains("name=\"PivotStyleDark1\""))
        XCTAssertFalse(again.contains("Medium2"))
    }
}
