import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// X-CE-2: Formulas > Insert Function and its Function Arguments page.
final class SheetsInsertFunctionTests: XCTestCase {
    override func setUp() { FunctionCatalog.recent = FunctionCatalog.defaultRecent }

    private func controller() -> WorkbookController {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "Data")]))
        c.setInputs([(CellAddress("A1")!, "2"), (CellAddress("A2")!, "3"), (CellAddress("A3")!, "5")])
        c.select(CellAddress("B1")!)
        return c
    }

    /// The dialog lists only what the calculator can work out, and every function it can is in a category.
    func testTheCatalogueMatchesTheCalculator() {
        let known = Set(SheetFunctions.table.keys)
        for e in FunctionCatalog.entries {
            XCTAssertTrue(known.contains(e.name), "\(e.name) is listed but not calculated")
            XCTAssertTrue(FunctionCatalog.categories.contains(e.category), "\(e.name): \(e.category)")
            XCTAssertFalse(e.summary.isEmpty, e.name)
        }
        XCTAssertNil(FunctionCatalog.byName["XLSX_CHECK_EVAL"], "internal checks stay out of the dialog")
        XCTAssertEqual(FunctionCatalog.byName["VLOOKUP"]?.syntax, "VLOOKUP(lookup_value,table_array,col_index_num,range_lookup)")
        XCTAssertEqual(FunctionCatalog.functions(in: "Most Recently Used").map(\.name), FunctionCatalog.defaultRecent)
        let logical = FunctionCatalog.functions(in: "Logical").map(\.name)
        XCTAssertEqual(logical, logical.sorted())
        XCTAssertTrue(logical.contains("IF") && logical.contains("IFERROR"))
    }

    /// Search puts names that start with the text first, then descriptions that hold every word.
    func testSearch() {
        XCTAssertEqual(FunctionCatalog.search("vlook").first?.name, "VLOOKUP")
        let avg = FunctionCatalog.search("average").map(\.name)
        XCTAssertEqual(Array(avg.prefix(5)), ["AVERAGE", "AVERAGEA", "AVERAGEIF", "AVERAGEIFS", "AVEDEV"].filter { avg.prefix(5).contains($0) })
        XCTAssertTrue(FunctionCatalog.search("standard deviation").contains { $0.name == "STDEV.S" })
        XCTAssertTrue(FunctionCatalog.search("  ").isEmpty)

        var m = InsertFunctionModel()
        XCTAssertEqual(m.category, "Most Recently Used")
        XCTAssertEqual(m.selected, "SUM")
        m.search("payment for a loan")
        XCTAssertEqual(m.category, "Recommended")
        XCTAssertEqual(m.selected, "PMT")
        XCTAssertEqual(m.categories.first, "Recommended")
        m.search("zzqq no such words")
        XCTAssertEqual(m.selected, "PMT", "a search with no match leaves the list")
        m.pick(category: "Text")
        XCTAssertEqual(m.selected, "CHAR")
    }

    /// The argument boxes: a list (number1, number2, ...) grows a box as the last is filled; the formula
    /// keeps the boxes up to the last filled one.
    func testArguments() {
        var a = FunctionArgumentsModel(FunctionCatalog.byName["SUM"]!)
        XCTAssertEqual(a.labels, ["number1", "number2"])
        XCTAssertTrue(a.required(0)); XCTAssertFalse(a.required(1))
        a.set(0, "A1:A3")
        XCTAssertEqual(a.values.count, 2)
        a.set(1, "10")
        XCTAssertEqual(a.labels, ["number1", "number2", "number3"])
        XCTAssertEqual(a.formula, "=SUM(A1:A3,10)")

        var v = FunctionArgumentsModel(FunctionCatalog.byName["VLOOKUP"]!)
        XCTAssertEqual(v.values.count, 4)
        v.set(0, "x"); v.set(2, "2")
        XCTAssertEqual(v.formula, "=VLOOKUP(x,,2)")
        XCTAssertEqual(FunctionArgumentsModel(FunctionCatalog.byName["TODAY"]!).formula, "=TODAY()")
    }

    /// OK writes the formula into the active cell as one undo step and puts the function first in the recent list.
    func testInsertWritesTheCell() {
        let c = controller()
        var a = FunctionArgumentsModel(FunctionCatalog.byName["MAX"]!)
        a.set(0, "A1:A3")
        XCTAssertEqual(c.functionPreview("A1:A3"), "2", "a range box shows its first value until arrays are shown")
        XCTAssertEqual(c.functionPreview(a.formula), "5")
        c.insertFunction(a)
        XCTAssertEqual(c.input(CellAddress("B1")!), "=MAX(A1:A3)")
        XCTAssertEqual(c.sheet.value(CellAddress("B1")!), .number(5))
        XCTAssertEqual(FunctionCatalog.recent.first, "MAX")
        XCTAssertEqual(FunctionCatalog.recent.count, 10)
        c.undo()
        XCTAssertEqual(c.input(CellAddress("B1")!), "")
    }

    /// The dialog: search, pick, OK to Function Arguments, type, OK.
    func testTheDialogRunsIt() {
        let c = controller()
        var closed = false
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: InsertFunctionDialog(controller: c, onClose: { closed = true }), title: "T"), size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        let st = ui.state(InsertFunctionDialogState.self)!
        st.query.text = "sum"
        st.go(); ui.pump()
        XCTAssertEqual(st.model.selected, "SUM")
        st.pick(function: "SUMSQ"); ui.pump()
        st.ok(); ui.pump()
        XCTAssertEqual(st.arguments?.entry.name, "SUMSQ")
        st.type(0, "A1:A2"); ui.pump()
        XCTAssertEqual(st.arguments?.formula, "=SUMSQ(A1:A2)")
        st.ok()
        XCTAssertTrue(closed)
        XCTAssertEqual(c.sheet.value(CellAddress("B1")!), .number(13))
    }

    /// Shift+F3 on the grid opens it, as in Excel.
    func testShiftF3OpensIt() {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "T"), size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        XCTAssertNil(ui.state(InsertFunctionDialogState.self))
        func key(_ type: KeyEventType, _ logical: Int64) {
            _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: type, physical: 0, logical: logical, character: nil, synthesized: false))
        }
        key(.down, 0xFFE1); key(.down, 0xFFC0); key(.up, 0xFFC0); key(.up, 0xFFE1)
        ui.pump()
        XCTAssertNotNil(ui.state(InsertFunctionDialogState.self))
    }

    /// The whole app at the Mac's 1440 x 932: Formulas > Insert Function, search "max", Go, OK, type the range, OK.
    /// SCREEN_MARKS_DIR writes the marks the Mac script (test/labs/xce2/xce2.script) clicks.
    func testTheWholeAppInsertsAFunction() throws {
        let size = Size(1440, 932)
        // C1:C3 = 2, 3, 5; the file opens on A1, where the formula goes.
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "Data")]))
        c.setInputs([(CellAddress("C1")!, "2"), (CellAddress("C2")!, "3"), (CellAddress("C3")!, "5")])
        let path = NSTemporaryDirectory() + "xce2-ui-\(getpid()).xlsx"
        try Xlsx.write(c.book).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SheetsShell(initialPath: path, onSwitch: { _, _ in }), title: "Test"), size: size)
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let shell = try XCTUnwrap(ui.state(SheetsShellState.self))
        var lines = ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "Formulas")); ui.pump()
        lines += ["# Formulas tab"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "Insert Function")); ui.pump()
        lines += ["# Insert Function open"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(id: "if-search")); ui.type("max")
        XCTAssertTrue(ui.tap(id: "if-go")); ui.pump()
        lines += ["# searched max"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertEqual(ui.state(InsertFunctionDialogState.self)?.model.selected, "MAX")
        XCTAssertTrue(ui.tap(text: "OK")); ui.pump()
        lines += ["# Function Arguments"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(id: "fa-arg-0")); ui.type("C1:C3"); ui.pump()
        lines += ["# typed C1:C3"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertNotNil(ui.centre(ofText: "Formula result = 5"))
        XCTAssertTrue(ui.tap(text: "OK")); ui.pump()
        XCTAssertNil(ui.state(InsertFunctionDialogState.self))
        XCTAssertEqual(shell.wb.input(CellAddress("A1")!), "=MAX(C1:C3)")
        XCTAssertEqual(shell.wb.sheet.value(CellAddress("A1")!), .number(5))
        if let dir = ProcessInfo.processInfo.environment["SCREEN_MARKS_DIR"], !dir.isEmpty {
            try Xlsx.write(c.book).write(to: URL(fileURLWithPath: dir + "/xce2.xlsx"))
            FileManager.default.createFile(atPath: dir + "/sheets-insert-function-1440x932.txt", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
        }
    }
}
