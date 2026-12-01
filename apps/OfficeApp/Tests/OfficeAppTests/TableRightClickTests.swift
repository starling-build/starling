import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// User report (2026-12-01): a right-click just outside a table made the whole table disappear. The right-click menu,
/// too tall to fit above or below the click, was pushed up over the pointer with Delete Table under it, and a menu
/// item ran on a right-click as well as a left one, so the next click at that spot deleted the table.
final class TableRightClickTests: XCTestCase {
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

    /// Beside a row low enough that the menu, too tall to fit above or below, is pushed up with Delete Table under the
    /// pointer: a second right-click there (a hand moves a few points) leaves the table alone, and so does a left
    /// click at the very point the menu opened from.
    func testASecondClickWhereTheMenuOpenedDoesNotDeleteTheTable() throws {
        for (button, nudge) in [(kSecondaryButton, 8.0), (kSecondaryButton, 0.0), (kPrimaryButton, 0.0)] {
            let (ui, c, box, st) = try writerWithTable(rows: 8)
            defer { ui.dispose() }
            let rows = c.document.paragraphs.indices.filter { c.document.paragraphs[$0].cell?.column == 0 }
            let rects = try rows.map { try XCTUnwrap(st.caretRectOnScreen(RichPosition(paragraph: $0, offset: 0))) }
            ui.click(at: box.localToGlobal(Offset(rects[0].left + 20, rects[0].top + 4)), buttons: kSecondaryButton, kind: .mouse); settle(ui)
            let item = try XCTUnwrap(ui.centre(ofText: "Delete Table"))
            ui.press(.escape); settle(ui)
            // The row level with Delete Table, clicked in the margin left of the table.
            let row = try XCTUnwrap(rects.min { abs(box.localToGlobal($0.center).dy - item.dy) < abs(box.localToGlobal($1.center).dy - item.dy) })
            let at = box.localToGlobal(Offset(row.left - 14, row.center.dy))
            XCTAssertLessThan(abs(at.dy - item.dy), 12, "a row sits level with Delete Table")
            ui.click(at: at, buttons: kSecondaryButton, kind: .mouse); settle(ui)
            XCTAssertTrue(ui.has(text: "Delete Table"), "the menu opens with the table's commands")
            ui.click(at: Offset(at.dx + nudge, at.dy), buttons: button, kind: .mouse); settle(ui)
            ui.press(.escape); settle(ui)
            XCTAssertEqual(cells(c), 24, "button \(button), \(nudge) pt over: the table is still there")
        }
    }

    /// A right-click on a menu item does not run it: only a left click (or a tap) does, as in Word.
    func testARightClickOnAMenuItemDoesNotRunIt() throws {
        let (ui, c, box, st) = try writerWithTable()
        defer { ui.dispose() }
        let first = try XCTUnwrap(c.document.paragraphs.indices.first { c.document.paragraphs[$0].cell != nil })
        let r = try XCTUnwrap(st.caretRectOnScreen(RichPosition(paragraph: first, offset: 0)))
        ui.click(at: box.localToGlobal(Offset(r.left + 20, r.top + 4)), buttons: kSecondaryButton, kind: .mouse); settle(ui)
        let item = try XCTUnwrap(ui.centre(ofText: "Delete Table"))
        ui.click(at: item, buttons: kSecondaryButton, kind: .mouse); settle(ui)
        XCTAssertEqual(cells(c), 9)
        ui.click(at: item, buttons: kPrimaryButton, kind: .mouse); settle(ui)
        XCTAssertEqual(cells(c), 0, "a left click still runs it")
        c.undo(); settle(ui)
        XCTAssertEqual(cells(c), 9, "undo brings the table back")
    }
}
