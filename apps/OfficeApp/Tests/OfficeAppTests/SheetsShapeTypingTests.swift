// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1 part 2: typing in a shape on the sheet. Typing with a shape selected types in it, a double click
// on a shape opens its text, and Escape or a press on the cells saves what was typed (one undo step).

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

final class SheetsShapeTypingTests: XCTestCase {
    private func open() throws -> (WidgetTester, WorkbookController, SheetGridState) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        return (ui, wb, grid)
    }

    /// Where a point of the grid's own is in the window.
    private func global(_ ui: WidgetTester, _ p: Offset) throws -> Offset {
        let el = try XCTUnwrap(ui.elements().first { $0.widget is SheetGrid })
        let box = try XCTUnwrap(el.findRenderObject() as? RenderBox)
        return box.localToGlobal(p)
    }

    private func editors(_ ui: WidgetTester) -> Int { ui.elements().filter { $0.widget is RichEditable }.count }

    func testTypingWithATextBoxSelectedTypesInIt() throws {
        let (ui, wb, grid) = try open()
        XCTAssertTrue(wb.insertShape("rect", textBox: true, x: 100, y: 50, width: 144, height: 36))
        ui.pump()
        let before = editors(ui)
        grid.focus.requestFocus(); ui.pump()
        ui.type("Hi")
        XCTAssertNotNil(grid._shapeEdit)
        XCTAssertEqual(editors(ui), before + 1)
        ui.type(" there")
        XCTAssertEqual(grid._shapeEdit?.text.document.paragraphs.map(\.text), ["Hi there"])
        ui.press(.escape)
        XCTAssertNil(grid._shapeEdit)
        XCTAssertEqual(editors(ui), before)
        XCTAssertEqual(wb.shapeText(0)?.paragraphs.map(\.text), ["Hi there"])
        XCTAssertEqual(wb.selectedDrawing, 0)          // the shape still selected, as Excel leaves it
        guard case .shape(let s) = wb.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        XCTAssertEqual(s.paragraphs.first?.runs.map(\.text).joined(), "Hi there")
        wb.undo()
        XCTAssertEqual(wb.shapeText(0)?.paragraphs.map(\.text), [""])
    }

    func testDoubleClickOnAShapeTypesInItAndAPressOnTheCellsSaves() throws {
        let (ui, wb, grid) = try open()
        XCTAssertTrue(wb.insertShape("ellipse", x: 100, y: 50, width: 120, height: 80))
        wb.select(CellAddress("A1")!)
        ui.pump()
        let r = grid.drawingRect(wb.sheet.drawings[0].anchor)
        ui.doubleClick(at: try global(ui, r.center))
        XCTAssertNotNil(grid._shapeEdit)
        ui.type("Sales")
        // A press on the cells, well away from the shape.
        ui.click(at: try global(ui, Offset(r.right + 200, r.bottom + 200)))
        XCTAssertNil(grid._shapeEdit)
        XCTAssertEqual(wb.shapeText(0)?.paragraphs.map(\.text), ["Sales"])

        // The text saved with the book, and read back.
        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(wb.book)))
        XCTAssertEqual(back.shapeText(0)?.paragraphs.map(\.text), ["Sales"])
    }

    func testALineTakesNoText() throws {
        let (ui, wb, grid) = try open()
        XCTAssertTrue(wb.insertShape("straightConnector1", x: 100, y: 50, width: 120, height: 0))
        ui.pump()
        grid.focus.requestFocus(); ui.pump()
        ui.type("x")
        XCTAssertNil(grid._shapeEdit)
        XCTAssertEqual(wb.sheet.drawings.count, 1)
    }

    func testShapeFormatTabColoursTheShape() throws {
        let (ui, wb, _) = try open()
        XCTAssertFalse(ui.texts().contains("Shape Format"))
        XCTAssertTrue(wb.insertShape("rect", x: 100, y: 50, width: 120, height: 80))
        ui.pump()
        XCTAssertTrue(ui.tap(text: "Shape Format"))
        ui.pump()
        XCTAssertTrue(ui.tap(tip: "Shape Fill"))
        ui.pump()
        XCTAssertTrue(ui.tap(text: "No Fill"))
        ui.pump()
        guard case .shape(let s) = wb.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        XCTAssertNil(s.fill)
        // A press on the cells leaves the shape: the tab goes with it.
        wb.select(CellAddress("A1")!); wb.selectedDrawing = nil; wb._notify(selectionOnly: true)
        ui.pump()
        XCTAssertFalse(ui.texts().contains("Shape Format"))
    }
}
