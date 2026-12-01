// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FlutterSwiftBridge
import Flutter
@testable import OfficeApp

/// X-CE-2: formula entry: the AutoSum menu, and array formulas entered with Ctrl+Shift+Enter.
final class SheetsFormulaEntryTests: XCTestCase {
    private func column() -> (WorkbookController, () -> String?) {
        let c = WorkbookController()
        for (a, v) in [("A1", "2"), ("A2", "4"), ("A3", "9"), ("B5", "1"), ("C5", "3")] { c.setInput(v, at: CellAddress(a)!) }
        var started: String?
        c.onCommand = { if case .startFormula(let f) = $0 { started = f } }
        return (c, { started })
    }

    func testAutoSumMenuOffersExcelsFiveAndMoreFunctions() {
        XCTAssertEqual(Ribbon.autoSumChoices.map(\.title), ["Sum", "Average", "Count Numbers", "Max", "Min"])
        XCTAssertEqual(Ribbon.autoSumChoices.map(\.function), ["SUM", "AVERAGE", "COUNT", "MAX", "MIN"])
    }

    func testAverageSumsTheNumbersAboveTheCell() {
        let (c, started) = column()
        c.select(CellAddress("A4")!)
        Ribbon._autoSum(c, function: "AVERAGE")
        XCTAssertEqual(started(), "=AVERAGE(A1:A3)")
    }

    func testMaxAndCountTakeTheNumbersToTheLeftWhenNoneAreAbove() {
        let (c, started) = column()
        c.select(CellAddress("D5")!)
        Ribbon._autoSum(c, function: "MAX")
        XCTAssertEqual(started(), "=MAX(B5:C5)")
        Ribbon._autoSum(c, function: "COUNT")
        XCTAssertEqual(started(), "=COUNT(B5:C5)")
    }

    func testMinWithNothingAroundOpensTheFunction() {
        let (c, started) = column()
        c.select(CellAddress("F10")!)
        Ribbon._autoSum(c, function: "MIN")
        XCTAssertEqual(started(), "=MIN(")
    }

    func testPlainAutoSumStaysSum() {
        let (c, started) = column()
        c.select(CellAddress("A4")!)
        Ribbon._autoSum(c)
        XCTAssertEqual(started(), "=SUM(A1:A3)")
    }

    // MARK: Array entry (Ctrl+Shift+Enter)

    private func values() -> WorkbookController {
        let c = WorkbookController()
        for (a, v) in [("A1", "1"), ("A2", "2"), ("A3", "3")] { c.setInput(v, at: CellAddress(a)!) }
        return c
    }
    private func val(_ c: WorkbookController, _ a: String) -> CellValue { c.engine.value(c.activeSheet, CellAddress(a)!) }

    func testAnArrayFormulaInOneCellIsFixedToThatCellAndShownInBraces() {
        let c = values()
        c.setArrayFormula("=A1:A3*2", over: CellRange("B1")!)
        let cell = c.sheet.cells[CellAddress("B1")!]
        XCTAssertEqual(cell?.arrayRef, "B1")
        XCTAssertEqual(cell?.isLegacyArray, true)
        XCTAssertEqual(val(c, "B1"), .number(2))          // one value, not a spill
        XCTAssertNil(c.sheet.cells[CellAddress("B1")!]?.spillRange)
        XCTAssertEqual(c.barText(CellAddress("B1")!), "{=A1:A3*2}")
        XCTAssertEqual(c.input(CellAddress("B1")!), "=A1:A3*2")
        // A formula typed the ordinary way is no array formula and shows no braces.
        c.setInput("=SUM(A1:A3)", at: CellAddress("C1")!)
        XCTAssertEqual(c.barText(CellAddress("C1")!), "=SUM(A1:A3)")
    }

    func testAnArrayFormulaFillsTheSelectedRange() {
        let c = values()
        c.setInput("junk", at: CellAddress("B2")!)
        c.setArrayFormula("=A1:A3*10", over: CellRange("B1:B3")!)
        XCTAssertEqual([val(c, "B1"), val(c, "B2"), val(c, "B3")], [.number(10), .number(20), .number(30)])
        XCTAssertEqual(c.sheet.cells[CellAddress("B1")!]?.arrayRef, "B1:B3")
        // The source changes; the range follows.
        c.setInput("5", at: CellAddress("A3")!)
        XCTAssertEqual(val(c, "B3"), .number(50))
        // One undo step takes the whole entry back (the edit of A3 first).
        c.undo()
        c.undo()
        XCTAssertNil(c.sheet.cells[CellAddress("B1")!]?.arrayRef)
        XCTAssertEqual(c.sheet.cells[CellAddress("B2")!]?.input, "junk")
    }

    func testAnOrdinaryEntryOverAnArrayFormulaMakesItOrdinary() {
        let c = values()
        c.setArrayFormula("=SUM(A1:A3*2)", over: CellRange("B1")!)
        XCTAssertEqual(val(c, "B1"), .number(12))
        c.setInput("=SUM(A1:A3*3)", at: CellAddress("B1")!)
        XCTAssertNil(c.sheet.cells[CellAddress("B1")!]?.arrayRef)
        XCTAssertEqual(c.barText(CellAddress("B1")!), "=SUM(A1:A3*3)")
    }

    func testAnArrayFormulaIsSavedAsALegacyOneAndReadsBackAsOne() throws {
        let c = values()
        c.setArrayFormula("=A1:A3*10", over: CellRange("B1:B3")!)
        let data = try Xlsx.write(c.book)
        let parts = try Zip.read(data)
        let sheet = String(decoding: try XCTUnwrap(parts.first { $0.name == "xl/worksheets/sheet1.xml" }).data, as: UTF8.self)
        // The range, and no dynamic-array marker: Excel shows it as {=A1:A3*10}, not as a spilling formula.
        XCTAssertTrue(sheet.containsSubstring("<f t=\"array\" ref=\"B1:B3\">A1:A3*10</f>"), sheet)
        XCTAssertFalse(sheet.containsSubstring("cm=\""), sheet)
        XCTAssertNil(parts.first { $0.name == "xl/metadata.xml" })
        let back = WorkbookController()
        back.load(try Xlsx.read(data))
        XCTAssertEqual(back.sheet.cells[CellAddress("B1")!]?.isLegacyArray, true)
        XCTAssertEqual(back.barText(CellAddress("B1")!), "{=A1:A3*10}")
        XCTAssertEqual(back.engine.value(0, CellAddress("B3")!), .number(30))
    }

    /// FORMULAENTRY_SAMPLE=<path>: a workbook for Excel to open (test/xlsx-excel.sh): array formulas over one cell and a range.
    func testSampleWorkbookForExcel() throws {
        guard let path = ProcessInfo.processInfo.environment["FORMULAENTRY_SAMPLE"], !path.isEmpty else { throw XCTSkip("FORMULAENTRY_SAMPLE not set") }
        let c = values()
        c.setArrayFormula("=SUM(A1:A3*2)", over: CellRange("C1")!)
        c.setArrayFormula("=A1:A3*10", over: CellRange("D1:D3")!)
        c.setInput("=SUM(A1:A3)", at: CellAddress("E1")!)
        try Xlsx.write(c.book).write(to: URL(fileURLWithPath: path))
    }

    // MARK: The keys, through the whole shell

    private func shell(_ test: XCTestCase) throws -> (WidgetTester, SheetsShellState) {
        let path = NSTemporaryDirectory() + "formula-entry-\(getpid()).xlsx"
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "Data")]))
        c.setInputs([(CellAddress("A1")!, "1"), (CellAddress("A2")!, "2"), (CellAddress("A3")!, "3")])
        try Xlsx.write(c.book).write(to: URL(fileURLWithPath: path))
        addTeardownBlock { try? FileManager.default.removeItem(atPath: path) }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SheetsShell(initialPath: path, onSwitch: { _, _ in }), title: "T"), size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        return (ui, try XCTUnwrap(ui.state(SheetsShellState.self)))
    }
    private func key(_ type: KeyEventType, _ logical: Int64) {
        _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: type, physical: 0, logical: logical, character: nil, synthesized: false))
    }

    func testCtrlShiftEnterEntersTheEditAsAnArrayFormula() throws {
        let (ui, shell) = try shell(self)
        shell.wb.select(range: CellRange("B1:B3")!, active: CellAddress("B1")!)
        ui.pump()
        ui.type("=A1:A3*2"); ui.pump()
        key(.down, 0xFFE3); key(.down, 0xFFE1); key(.down, 0x1_0000_000D); key(.up, 0x1_0000_000D); key(.up, 0xFFE1); key(.up, 0xFFE3)
        ui.pump()
        XCTAssertEqual(shell.wb.sheet.cells[CellAddress("B1")!]?.arrayRef, "B1:B3")
        XCTAssertEqual(shell.wb.engine.value(shell.wb.activeSheet, CellAddress("B2")!), .number(4))
        XCTAssertEqual(shell.wb.barText(CellAddress("B1")!), "{=A1:A3*2}")
    }

    func testAltEqualsStartsTheSum() throws {
        let (ui, shell) = try shell(self)
        shell.wb.select(CellAddress("A4")!)
        ui.pump()
        key(.down, 0xFFE9); key(.down, 0x3D); key(.up, 0x3D); key(.up, 0xFFE9)
        ui.pump()
        XCTAssertEqual(shell.wb.sheet.cells[CellAddress("A4")!]?.input ?? "", "")
        XCTAssertEqual(ui.state(SheetsShellState.self)?._grid?.edit.map { String($0.text) }, "=SUM(A1:A3)")
    }
}
