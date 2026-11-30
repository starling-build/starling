import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// X-CF-1: Manage Rules. Order by priority, delete, Stop If True; each one undo step; a save keeps them.
final class SheetsManageRulesTests: XCTestCase {
    /// ICU's data before the first text is laid out in the process (the ribbon test lays out a whole shell): the first class
    /// to run loads it, so a run filtered to this class, or ahead of the other text classes, is not left without it.
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
    }

    private func controller() -> WorkbookController {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "Data")]))
        var red = DxfStyle(); red.fill = 0xFFC7CE
        _ = c.addConditionalFormat(CFSpec(kind: .cellIs(op: "greaterThan", "5", nil), look: red), on: [CellRange("A1:A9")!])
        _ = c.addConditionalFormat(CFSpec(kind: .top(rank: 3, percent: false, bottom: false), look: red), on: [CellRange("B1:B9")!])
        _ = c.addConditionalFormat(CFSpec(kind: .dataBar(0x638EC6)), on: [CellRange("C1:C9")!])
        return c
    }
    private func reopen(_ c: WorkbookController) throws -> WorkbookController {
        let again = WorkbookController()
        again.load(try Xlsx.read(try Xlsx.write(c.book)))
        return again
    }

    func testRowsListByPriorityInPlainWords() {
        let rows = controller().conditionalRuleRows()
        XCTAssertEqual(rows.map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar"])
        XCTAssertEqual(rows.map { $0.applies }, ["A1:A9", "B1:B9", "C1:C9"])
    }

    func testMovingARuleDownSwapsOrderAndUndoes() throws {
        let c = controller()
        c.moveConditionalRule(c.conditionalRuleRows()[0], up: false)
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Top 3", "Cell value > 5", "Data bar"])
        XCTAssertEqual(try reopen(c).conditionalRuleRows().map { $0.summary }, ["Top 3", "Cell value > 5", "Data bar"])
        c.undo()
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar"])
        c.moveConditionalRule(c.conditionalRuleRows()[0], up: true)   // already first: nothing
        XCTAssertEqual(c.conditionalRuleRows().first?.summary, "Cell value > 5")
    }

    func testStopIfTrueToggleSurvivesASave() throws {
        let c = controller()
        c.setConditionalStopIfTrue(c.conditionalRuleRows()[1], true)
        XCTAssertEqual(try reopen(c).conditionalRuleRows().map { $0.stopIfTrue }, [false, true, false])
        c.setConditionalStopIfTrue(c.conditionalRuleRows()[1], false)
        XCTAssertEqual(c.conditionalRuleRows().map { $0.stopIfTrue }, [false, false, false])
    }

    func testDeleteRemovesOneRuleOnly() throws {
        let c = controller()
        c.deleteConditionalRule(c.conditionalRuleRows()[1])
        XCTAssertEqual(try reopen(c).conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Data bar"])
        c.undo()
        XCTAssertEqual(c.conditionalRuleRows().count, 3)
    }

    func testTheDialogButtonsReachTheController() throws {
        let c = controller()
        var closed = false
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: ManageRulesDialog(controller: c, onClose: { closed = true }), title: "T"), size: Size(1280, 800))
        XCTAssertTrue(ui.tap(text: "Top 3"))
        XCTAssertTrue(ui.tap(id: "cf-rule-up"))
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Top 3", "Cell value > 5", "Data bar"])
        XCTAssertTrue(ui.tap(id: "cf-rule-stop"))
        XCTAssertEqual(c.conditionalRuleRows().first?.stopIfTrue, true)
        XCTAssertTrue(ui.tap(id: "cf-rule-delete"))
        XCTAssertEqual(c.conditionalRuleRows().count, 2)
        XCTAssertFalse(closed)
    }

    func testTheRibbonButtonOpensTheDialog() throws {
        // A window wide enough for the whole Home tab with its captions on every platform: at 1280 the Mac's text is wider
        // than Linux's, the tab folds its groups to icons, and "Conditional Formatting" is then a tooltip, not text to tap.
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "t"), size: Size(1920, 800))
        XCTAssertTrue(ui.tap(text: "Conditional Formatting"))
        XCTAssertTrue(ui.tap(text: "Manage Rules…"))
        ui.pump()
        XCTAssertNotNil(ui.state(ManageRulesDialogState.self))
    }

    // X-CF-4: the 2010 icon sets live in the extension list; Manage Rules lists, orders, stops and deletes them too.
    private func withX14(sparkline: Bool = true) -> WorkbookController {
        let c = controller()
        if sparkline {
            c.sheet.keptElements.append(("extLst", "<extLst><ext uri=\"{05C60535-1F16-4fd2-B633-F4F36F0B64E0}\" xmlns:x14=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><x14:sparklineGroups xmlns:xm=\"http://schemas.microsoft.com/office/excel/2006/main\"><x14:sparklineGroup displayEmptyCellsAs=\"gap\"><x14:colorSeries rgb=\"FF376092\"/><x14:sparklines><x14:sparkline><xm:f>Data!A1:E1</xm:f><xm:sqref>F1</xm:sqref></x14:sparkline></x14:sparklines></x14:sparklineGroup></x14:sparklineGroups></ext><ext uri=\"{FCE2AD5D-F65C-4FA6-A056-5C36A1767C68}\" xmlns:x15=\"http://schemas.microsoft.com/office/spreadsheetml/2010/11/main\"><x15:dataModel/></ext></extLst>"))
        }
        XCTAssertNil(c.addConditionalFormat(CFSpec(kind: .iconSet("3Stars")), on: [CellRange("D1:D9")!]))
        return c
    }

    func testA2010IconSetIsListedWithTheOthers() throws {
        let c = withX14()
        let rows = c.conditionalRuleRows()
        XCTAssertEqual(rows.map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar", "Icon set"])
        XCTAssertEqual(rows.last?.applies, "D1:D9")
        XCTAssertEqual(rows.last?.ext, true)
        XCTAssertEqual(try reopen(c).conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar", "Icon set"])
    }

    func testA2010IconSetMovesAndStopsAndASaveKeepsIt() throws {
        let c = withX14()
        c.moveConditionalRule(c.conditionalRuleRows()[3], up: true)
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Icon set", "Data bar"])
        c.setConditionalStopIfTrue(c.conditionalRuleRows()[2], true)
        let again = try reopen(c)
        XCTAssertEqual(again.conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Icon set", "Data bar"])
        XCTAssertEqual(again.conditionalRuleRows().map { $0.stopIfTrue }, [false, false, true, false])
        c.undo(); c.undo()
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar", "Icon set"])
    }

    func testDeletingA2010IconSetKeepsTheOtherExtensions() throws {
        let c = withX14()
        c.deleteConditionalRule(c.conditionalRuleRows()[3])
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar"])
        let ext = c.sheet.keptElements.filter { $0.name == "extLst" }.map { $0.text }.joined()
        XCTAssertFalse(ext.containsSubstring("x14:conditionalFormatting"))
        XCTAssertTrue(ext.containsSubstring("<xm:sqref>F1</xm:sqref>"))
        XCTAssertTrue(ext.containsSubstring("<x15:dataModel/>"))
        XCTAssertEqual(try reopen(c).conditionalRuleRows().count, 3)
        c.undo()
        XCTAssertEqual(c.conditionalRuleRows().last?.summary, "Icon set")
    }

    func testDeletingTheOnly2010IconSetLeavesNoEmptyExtension() {
        let c = withX14(sparkline: false)
        c.deleteConditionalRule(c.conditionalRuleRows()[3])
        XCTAssertFalse(c.sheet.keptElements.contains { $0.name == "extLst" })
    }

    func testTheDialogPicksA2010IconSet() {
        let c = withX14()
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: ManageRulesDialog(controller: c, onClose: {}), title: "T"), size: Size(1280, 800))
        XCTAssertTrue(ui.tap(text: "Icon set"))
        XCTAssertTrue(ui.tap(id: "cf-rule-delete"))
        XCTAssertEqual(c.conditionalRuleRows().map { $0.summary }, ["Cell value > 5", "Top 3", "Data bar"])
    }

    /// For the Excel check: set STARLING_UI_CHECK_DIR and the book is written there.
    func testSaveForExcel() throws {
        guard let dir = ProcessInfo.processInfo.environment["STARLING_UI_CHECK_DIR"] else { throw XCTSkip("no check folder") }
        let c = controller()
        for r in 0 ..< 9 { for col in 0 ... 2 { c.setInput("\((r + 1) * (col + 1))", at: CellAddress(row: r, col: col)) } }
        c.moveConditionalRule(c.conditionalRuleRows()[2], up: true)
        c.setConditionalStopIfTrue(c.conditionalRuleRows()[0], true)
        c.deleteConditionalRule(c.conditionalRuleRows()[2])
        try Xlsx.write(c.book).write(to: URL(fileURLWithPath: dir + "/cf-manage-rules.xlsx"))
        // X-CF-4: a 2010 set moved up one, stopped, and a second one deleted.
        let x = withX14()
        XCTAssertNil(x.addConditionalFormat(CFSpec(kind: .iconSet("5Boxes")), on: [CellRange("E1:E9")!]))
        for r in 0 ..< 9 { for col in 0 ... 4 { x.setInput("\((r + 1) * (col + 1))", at: CellAddress(row: r, col: col)) } }
        x.moveConditionalRule(x.conditionalRuleRows()[3], up: true)
        x.setConditionalStopIfTrue(x.conditionalRuleRows()[2], true)
        x.deleteConditionalRule(x.conditionalRuleRows()[4])
        try Xlsx.write(x.book).write(to: URL(fileURLWithPath: dir + "/cf-manage-x14.xlsx"))
    }
}
