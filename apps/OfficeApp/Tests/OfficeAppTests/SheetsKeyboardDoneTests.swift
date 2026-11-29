// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The iPad's on-screen keyboard return key ("done") in a Sheets cell: it reaches the grid as the text-input plugin's
// action, not as a key, and must do what Return does: commit the cell and choose the next one down.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsKeyboardDoneTests: XCTestCase {
    func testDoneCommitsTheCellAndMovesDown() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "T"),
                              size: Size(1024, 768))
        defer { ui.dispose() }
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.select(CellAddress("B2")!); ui.pump()
        grid.beginEdit(replace: "42"); ui.pump()
        XCTAssertTrue(grid.isEditing)
        grid.textInputPerformAction("TextInputAction.done"); ui.pump()
        XCTAssertFalse(grid.isEditing, "the cell is committed")
        XCTAssertEqual(wb.input(CellAddress("B2")!), "42")
        XCTAssertEqual(wb.active, CellAddress("B3")!, "and the next one down chosen, as Return does")
        // Not editing: done moves down too, as Return does on a chosen cell.
        grid.textInputPerformAction("TextInputAction.done"); ui.pump()
        XCTAssertEqual(wb.active, CellAddress("B4")!)
    }
}
