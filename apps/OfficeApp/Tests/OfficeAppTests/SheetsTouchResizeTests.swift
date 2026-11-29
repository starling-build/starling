// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A finger resizes a column or row from the border of a header that is
// already selected, as Excel on the iPad does, and reaches it from half a
// touch target away. On a header that is not selected the same press selects,
// and the border is as narrow as a pointer's.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsTouchResizeTests: XCTestCase {
    private func shell() throws -> (WidgetTester, WorkbookController, SheetGridState, RenderBox) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        ui.pump()
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let box = try XCTUnwrap(grid.context?.findRenderObject() as? RenderBox)
        return (ui, wb, grid, box)
    }

    func testTheReachRule() {
        let g = SheetGridState()
        XCTAssertEqual(g._borderReach(touch: false, selected: true, size: 64), 4)
        XCTAssertEqual(g._borderReach(touch: true, selected: false, size: 64), 4)
        XCTAssertEqual(g._borderReach(touch: true, selected: true, size: 64), DisplaySettings.touchTarget / 2)
        XCTAssertEqual(g._borderReach(touch: true, selected: true, size: 20, pointer: 3), 10, "never past the header's middle")
    }

    func testAFingerDragsTheBorderOfASelectedColumn() throws {
        let (ui, wb, grid, box) = try shell()
        wb.select(range: CellRange(top: 0, left: 1, bottom: CellAddress.maxRows - 1, right: 1), active: CellAddress("B1")!)
        ui.pump()
        let w = grid.cols.size(1)
        let edge = grid.colX(2), y = grid.headerHeight / 2
        let p = box.localToGlobal(Offset(edge - 14, y))
        ui.drag(from: p, to: Offset(p.dx + 40, p.dy), steps: 6, kind: .touch)
        XCTAssertEqual(grid.cols.size(1), w + 40, accuracy: 1.5, "14 pt inside the border still takes it")
    }

    func testAFingerOnAnUnselectedColumnSelectsItInstead() throws {
        let (ui, wb, grid, box) = try shell()
        wb.select(CellAddress("A1")!)
        ui.pump()
        let w = grid.cols.size(1)
        let p = box.localToGlobal(Offset(grid.colX(2) - 14, grid.headerHeight / 2))
        ui.tap(at: p, kind: .touch)
        XCTAssertEqual(grid.cols.size(1), w, accuracy: 0.001)
        XCTAssertEqual(wb.selection.left, 1)
        XCTAssertEqual(wb.selection.bottom, CellAddress.maxRows - 1, "the tap selected column B")
    }

    func testAFingerDragsTheBorderOfASelectedRow() throws {
        let (ui, wb, grid, box) = try shell()
        wb.select(range: CellRange(top: 2, left: 0, bottom: 2, right: CellAddress.maxCols - 1), active: CellAddress("A3")!)
        ui.pump()
        let h = grid.rows.size(2)
        let p = box.localToGlobal(Offset(grid.headerWidth / 2, grid.rowY(3) - 6))
        ui.drag(from: p, to: Offset(p.dx, p.dy + 30), steps: 6, kind: .touch)
        XCTAssertEqual(grid.rows.size(2), h + 30, accuracy: 1.5)
    }

    /// Just under a selected row's bottom border, in the next row: the finger still takes that border.
    func testAFingerJustUnderASelectedRowTakesItsBorder() throws {
        let (ui, wb, grid, box) = try shell()
        wb.select(range: CellRange(top: 2, left: 0, bottom: 2, right: CellAddress.maxCols - 1), active: CellAddress("A3")!)
        ui.pump()
        let h = grid.rows.size(2), below = grid.rows.size(3)
        let p = box.localToGlobal(Offset(grid.headerWidth / 2, grid.rowY(3) + 5))
        ui.drag(from: p, to: Offset(p.dx, p.dy + 30), steps: 6, kind: .touch)
        XCTAssertEqual(grid.rows.size(2), h + 30, accuracy: 1.5)
        XCTAssertEqual(grid.rows.size(3), below, accuracy: 0.001)
    }

    /// A finger held on a selected row's header, where the border's reach covers it all, opens the rows' menu
    /// and leaves the row's height alone (iPad, 2026-11-29: no menu came).
    func testAHoldOnASelectedRowHeaderOpensItsMenu() throws {
        let (ui, wb, grid, box) = try shell()
        wb.select(range: CellRange(top: 2, left: 0, bottom: 2, right: CellAddress.maxCols - 1), active: CellAddress("A3")!)
        ui.pump()
        let h = grid.rows.size(2)
        XCTAssertFalse(ui.has(text: "Unhide"))
        let p = box.localToGlobal(Offset(grid.headerWidth / 2, grid.rowY(2) + h - 3))
        ui.drag(from: p, to: p, steps: 0, kind: .touch,
                whileHeld: { RunLoop.main.run(until: Date().addingTimeInterval(0.8)) })
        ui.pump()
        XCTAssertTrue(ui.has(text: "Unhide"), "the rows' menu is up")
        XCTAssertEqual(grid.rows.size(2), h, accuracy: 0.001)
    }
}

// A finger stretches a selection by its corner grips; the bottom-right one fills only after Drag to Fill.
final class SheetsTouchGripTests: XCTestCase {
    private func shell() throws -> (WidgetTester, WorkbookController, SheetGridState, RenderBox) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.setInputs([(CellAddress("B2")!, "1"), (CellAddress("B3")!, "2")])
        wb.select(range: CellRange(CellAddress("B2")!, CellAddress("B3")!), active: CellAddress("B2")!)
        ui.pump()
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let box = try XCTUnwrap(grid.context?.findRenderObject() as? RenderBox)
        return (ui, wb, grid, box)
    }

    func testTheGripRule() {
        let r = Rect.fromLTRB(100, 100, 200, 140)
        XCTAssertEqual(SheetGridState.gripHit(r, Offset(195, 150), reach: 22), .bottomRight)
        XCTAssertEqual(SheetGridState.gripHit(r, Offset(90, 95), reach: 22), .topLeft)
        XCTAssertNil(SheetGridState.gripHit(r, Offset(150, 120), reach: 22))
    }

    func testTheBottomRightGripStretchesTheSelection() throws {
        let (ui, wb, grid, box) = try shell()
        let p = box.localToGlobal(Offset(grid.colX(2) + 6, grid.rowY(3) + 6))
        let to = box.localToGlobal(Offset(grid.colX(3) + 20, grid.rowY(5) + 5))
        ui.drag(from: p, to: to, steps: 8, kind: .touch)
        XCTAssertEqual(wb.selection.a1, "B2:D6")
        XCTAssertEqual(wb.sheet.cells[CellAddress("B4")!]?.value.number, nil, "nothing was filled")
    }

    func testTheTopLeftGripStretchesItTheOtherWay() throws {
        let (ui, wb, grid, box) = try shell()
        let p = box.localToGlobal(Offset(grid.colX(1) - 4, grid.rowY(1) - 4))
        let to = box.localToGlobal(Offset(grid.colX(0) + 10, grid.rowY(0) + 5))
        ui.drag(from: p, to: to, steps: 8, kind: .touch)
        XCTAssertEqual(wb.selection.a1, "A1:B3")
    }

    func testDragToFillMakesTheCornerTheFillHandleOnce() throws {
        let (ui, wb, grid, box) = try shell()
        ui.tap(at: box.localToGlobal(Offset(grid.colX(1) + 10, grid.rowY(1) + 5)), kind: .touch)
        wb.select(range: CellRange(CellAddress("B2")!, CellAddress("B3")!), active: CellAddress("B2")!)
        grid.beginTouchFill()
        let p = box.localToGlobal(Offset(grid.colX(2), grid.rowY(3)))
        let to = box.localToGlobal(Offset(grid.colX(2) - 10, grid.rowY(5) + 5))
        ui.drag(from: p, to: to, steps: 8, kind: .touch)
        XCTAssertEqual(wb.sheet.cells[CellAddress("B5")!]?.value.number, 4, "the series 1, 2 filled on to 3, 4")
        XCTAssertFalse(grid.touchFill, "one drag, then the grips are back")
    }
}

// A number cell opens the touch keyboard on its numbers; text and formula cells on its letters.
final class SheetsNumberKeyboardTests: XCTestCase {
    func testWhichCellsTakeANumber() {
        let wb = WorkbookController()
        wb.setInputs([(CellAddress("A1")!, "12.5"), (CellAddress("A2")!, "Total"), (CellAddress("A3")!, "=A1*2")])
        let cells = wb.sheet.cells, book = wb.book
        XCTAssertTrue(SheetGridState.takesNumber(cells[CellAddress("A1")!], book: book))
        XCTAssertFalse(SheetGridState.takesNumber(cells[CellAddress("A2")!], book: book))
        XCTAssertFalse(SheetGridState.takesNumber(cells[CellAddress("A3")!], book: book), "a formula starts with letters")
        XCTAssertFalse(SheetGridState.takesNumber(nil, book: book))
    }

    func testTheConfigAsksForTheNumbersKeyboard() {
        let n = TextInputChannel.config(multiline: false, number: true)["inputType"] as? [String: Any]
        XCTAssertEqual(n?["name"] as? String, "TextInputType.number")
        XCTAssertEqual(n?["signed"] as? Bool, true, "signed: iOS's numbers-and-punctuation keyboard, which keeps its return key")
        let t = TextInputChannel.config(multiline: false)["inputType"] as? [String: Any]
        XCTAssertEqual(t?["name"] as? String, "TextInputType.text")
    }
}
