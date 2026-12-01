import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

final class TableColumnBorderClickTests: XCTestCase {
    private func settle(_ ui: WidgetTester) { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }

    private func writerWithTable(rows: Int = 3) throws -> (WidgetTester, RichDocumentController, RenderBox, RichEditableState) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"),
                              size: Size(1280, 800))
        let c = ui.state(OfficeShellState.self)!.session.controller
        c.insertText("Before"); c.insertParagraphBreak(); c.insertTable(rows: rows, columns: 3)
        settle(ui)
        let st = try XCTUnwrap(ui.state(RichEditableState.self))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        return (ui, c, box, st)
    }

    private func cells(_ c: RichDocumentController) -> Int { c.document.paragraphs.filter { $0.cell != nil }.count }

    /// User report (2026-12-01): a click on a table's right-most border (or any column border) made the table vanish
    /// from the page: the click starts a column drag, and ending one that changed nothing threw the table's lines away
    /// without laying them out again. A press that moves without moving the border is the same case.
    func testAClickOnAColumnBorderLeavesTheTableOnThePage() throws {
        for back in [false, true] {
            let (ui, c, box, st) = try writerWithTable()
            defer { ui.dispose() }
            let lastCol = try XCTUnwrap(c.document.paragraphs.indices.first { c.document.paragraphs[$0].cell?.column == 2 })
            let r = try XCTUnwrap(st.caretRectOnScreen(RichPosition(paragraph: lastCol, offset: 0)))
            let shot = try XCTUnwrap(ui.png())
            // The right border: the last spot right of the last column's text where a press starts a column resize.
            var edge: Offset? = nil
            var x = r.left
            while x < r.left + 400 {
                if st.isColumnBorder(at: Offset(x, r.center.dy)) { edge = box.localToGlobal(Offset(x, r.center.dy)) }
                x += 0.5
            }
            let at = try XCTUnwrap(edge, "the table's right border")
            // A click, or a press that moves without moving the border (the widths it previews are the ones it had).
            ui.drag(from: at, to: at, steps: back ? 3 : 0, kind: .mouse); settle(ui)
            XCTAssertEqual(cells(c), 9)
            XCTAssertEqual(ui.png(), shot, "back \(back): the page looks as it did, table and all")
        }
    }
}
