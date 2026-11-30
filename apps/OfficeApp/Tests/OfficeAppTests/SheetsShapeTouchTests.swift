// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1 on the iPad (starling-bd's check, 2026-11-29): the shape typed in stays in sight above the on-screen keyboard,
// the keyboard's first letter opens the selected shape (asking for capitals), a second tap on a selected shape types in
// it, a shape's text is edited single spaced, and the draw hint goes once the shape is drawn.

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

final class SheetsShapeTouchTests: XCTestCase {
    private func open() throws -> (WidgetTester, WorkbookController, SheetGridState) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        return (ui, wb, grid)
    }

    private func global(_ ui: WidgetTester, _ p: Offset) throws -> Offset {
        let el = try XCTUnwrap(ui.elements().first { $0.widget is SheetGrid })
        let box = try XCTUnwrap(el.findRenderObject() as? RenderBox)
        return box.localToGlobal(p)
    }

    // iPad check (starling-bd, 2026-11-29): the shape typed in stays in sight when the on-screen keyboard rises.
    func testTheKeyboardRisingKeepsTheShapeBeingTypedInInSight() throws {
        let keyboard = ValueNotifier<Double>(0)
        let shell = SheetsShell(initialPath: nil, onSwitch: { _, _ in })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: AnimatedBuilder(animation: keyboard, builder: { _, child in
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: keyboard.value), child: child!)
        }, child: shell), title: "Test"), size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        ui.pump()
        let tall = grid.size.height
        // A text box low on the sheet: in sight now, under the keyboard once it rises.
        XCTAssertTrue(wb.insertShape("rect", textBox: true, x: 100, y: tall * 0.75 / grid.scale, width: 144, height: 36))
        ui.pump()
        XCTAssertTrue(grid.beginShapeEdit(0, typing: "S"))
        ui.pump()
        XCTAssertEqual(grid.scrollY, 0)
        keyboard.value = 450
        ui.pump(); ui.pump()
        XCTAssertLessThan(grid.size.height, tall - 400)
        let r = grid.drawingRect(wb.sheet.drawings[0].anchor)
        XCTAssertGreaterThan(grid.scrollY, 0)
        XCTAssertLessThanOrEqual(r.bottom, grid.size.height + 0.5)
        XCTAssertGreaterThanOrEqual(r.top, grid.headerHeight - 0.5)
    }

    /// With the ribbon open the strip above the keyboard is a few rows: a shape taller than it is scrolled to the
    /// line being typed (its top, in a new shape), not to its bottom, and typing onto new lines keeps that line in sight.
    func testATallShapeIsScrolledToTheLineBeingTypedNotItsBottom() throws {
        let keyboard = ValueNotifier<Double>(0)
        let shell = SheetsShell(initialPath: nil, onSwitch: { _, _ in })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: AnimatedBuilder(animation: keyboard, builder: { _, child in
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: keyboard.value), child: child!)
        }, child: shell), title: "Test"), size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        ui.pump()
        let tall = grid.size.height
        // A text box far taller than the strip the keyboard will leave, starting half way down the view.
        XCTAssertTrue(wb.insertShape("rect", textBox: true, x: 100, y: tall * 0.5 / grid.scale, width: 200, height: tall / grid.scale))
        ui.pump()
        XCTAssertTrue(grid.beginShapeEdit(0, typing: "S"))
        ui.pump(); ui.pump()
        keyboard.value = tall - grid.headerHeight - 66 * grid.scale     // about three rows of cells left above the keyboard
        ui.pump(); ui.pump(); ui.pump()
        let strip = grid.size.height - grid.headerHeight
        let shape = grid.drawingRect(wb.sheet.drawings[0].anchor)
        XCTAssertGreaterThan(shape.height, strip * 2)
        func caretInSight(_ what: String) throws {
            let k = try XCTUnwrap(grid._shapeEdit?.caret, what)
            let top = shape.top + k.top, bottom = shape.top + k.bottom
            XCTAssertGreaterThanOrEqual(top, grid.headerHeight - 0.5, what)
            XCTAssertLessThanOrEqual(bottom, grid.size.height + 0.5, what)
        }
        try caretInSight("the first line")
        XCTAssertGreaterThan(shape.bottom, grid.size.height, "the shape's bottom is left under the keyboard")
        for _ in 0 ..< 6 { ui.press(.enter); ui.type("line") }
        // (The scroll to the caret follows the editor's paint, on the next turn of the main queue.)
        for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)); ui.pump() }
        let moved = grid.drawingRect(wb.sheet.drawings[0].anchor)
        let k = try XCTUnwrap(grid._shapeEdit?.caret)
        XCTAssertGreaterThanOrEqual(moved.top + k.top, grid.headerHeight - 0.5, "the seventh line")
        XCTAssertLessThanOrEqual(moved.top + k.bottom, grid.size.height + 0.5, "the seventh line")
    }

    /// The editor's box on the screen.
    private func editorBox(_ ui: WidgetTester) throws -> Rect {
        let el = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable })
        let box = try XCTUnwrap(el.findRenderObject() as? RenderBox)
        return Rect.fromLTWH(0, 0, box.size.width, box.size.height)
    }

    /// Lines typed past the bottom of a shape whose text overflows (vertOverflow="overflow") are shown below it, as
    /// Excel shows them, and followed; a shape set to clip (Excel's own new shapes) cuts them off and is not left behind.
    func testLinesPastAShapesBottomShowWhenItsTextOverflowsAndAreCutOffWhenItClips() throws {
        for clips in [false, true] {
            let (ui, wb, grid) = try open()
            XCTAssertTrue(wb.insertShape("rect", textBox: true, x: 100, y: 50, width: 144, height: 36))
            if !clips {
                // (The file's setting: text may overflow the shape.)
                let raw = try XCTUnwrap(wb.sheet.drawings[0].raw)
                wb.sheet.drawings[0].raw = raw.replacingOccurrences(of: "vertOverflow=\"clip\"", with: "vertOverflow=\"overflow\"")
                let old = try XCTUnwrap(wb.shapeText(0))
                var new = old; new.paragraphs[0].text = "A"; new.paragraphs[0].runs[0].length = 1
                XCTAssertTrue(wb.setShapeText(0, old: old, new: new))
            }
            guard case .shape(let s) = wb.sheet.drawings[0].kind else { return XCTFail("not a shape") }
            XCTAssertEqual(s.clipsText, clips)
            ui.pump()
            XCTAssertTrue(grid.beginShapeEdit(0, typing: "S"))
            ui.pump()
            for _ in 0 ..< 40 { ui.press(.enter); ui.type("line") }
            for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)); ui.pump() }
            let shape = grid.drawingRect(wb.sheet.drawings[0].anchor)
            let edit = try editorBox(ui)
            let k = try XCTUnwrap(grid._shapeEdit?.caret)
            if clips {
                XCTAssertEqual(edit.height, shape.height, accuracy: 1, "the editor stays the shape's size")
                XCTAssertGreaterThanOrEqual(shape.bottom, grid.headerHeight, "the shape is still in sight")
                XCTAssertLessThanOrEqual(shape.bottom, grid.size.height + 0.5)
            } else {
                XCTAssertGreaterThan(edit.height, shape.height * 10, "the overflowing lines are drawn below the shape")
                XCTAssertGreaterThan(k.top, shape.height, "the caret is past the shape's bottom")
                XCTAssertGreaterThanOrEqual(shape.top + k.top, grid.headerHeight - 0.5, "and in sight")
                XCTAssertLessThanOrEqual(shape.top + k.bottom, grid.size.height + 0.5, "and in sight")
            }
        }
    }

    func testTheKeyboardsFirstLetterOpensTheSelectedShape() throws {
        let (ui, wb, grid) = try open()
        XCTAssertTrue(wb.insertShape("rect", textBox: true, x: 100, y: 50, width: 144, height: 36))
        ui.pump()
        // (What the touch keyboard sends the grid while the shape is selected: its text, not a key.)
        grid.textInputValue = TextEditingValue(text: "S", selection: TextSelection(offset: 1))
        ui.pump()
        XCTAssertNil(grid.edit)
        XCTAssertEqual(grid._shapeEdit?.text.document.paragraphs.map(\.text), ["S"])
    }

    func testASecondTapOnASelectedShapeTypesInIt() throws {
        let (ui, wb, grid) = try open()
        XCTAssertTrue(wb.insertShape("ellipse", x: 100, y: 50, width: 120, height: 80))
        wb.select(CellAddress("A1")!)
        ui.pump()
        let at = try global(ui, grid.drawingRect(wb.sheet.drawings[0].anchor).center)
        ui.tap(at: at)
        ui.pump()
        XCTAssertEqual(wb.selectedDrawing, 0)
        XCTAssertNil(grid._shapeEdit)
        grid._lastShapeClick = nil          // (a slow second tap: no double tap)
        ui.tap(at: at)
        ui.pump()
        XCTAssertNotNil(grid._shapeEdit)
        XCTAssertNil(grid.edit)
    }

    func testShapeTextIsSingleSpacedWithNoSpaceAfter() throws {
        let (_, wb, _) = try open()
        XCTAssertTrue(wb.insertShape("rect", textBox: true, x: 100, y: 50, width: 144, height: 36))
        let p = try XCTUnwrap(wb.shapeText(0)?.paragraphs.first)
        XCTAssertEqual(p.style.spaceAfter, 0)
        XCTAssertEqual(p.style.lineSpacing, 1.0)
    }

    func testTheDrawHintGoesOnceTheShapeIsDrawn() throws {
        let (ui, wb, grid) = try open()
        wb.pendingShape = ("rect", false)
        wb.onCommand?(.status("Drag on the sheet to draw the shape"))
        ui.pump()
        XCTAssertTrue(ui.texts().contains { $0.containsSubstring("Drag on the sheet") })
        ui.tap(at: try global(ui, Offset(grid.headerWidth + 200, grid.headerHeight + 150)), kind: .mouse)
        ui.pump()
        XCTAssertEqual(wb.sheet.drawings.count, 1)
        XCTAssertFalse(ui.texts().contains { $0.containsSubstring("Drag on the sheet") })
    }
}
