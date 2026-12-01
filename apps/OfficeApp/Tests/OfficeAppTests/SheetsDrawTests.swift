// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The Draw tab in Sheets: a pen, a highlighter and an eraser on the sheet, each stroke a drawing of its own that is saved as
// Excel saves its ink (an InkML part named by a contentPart) and read back where it was.

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

final class SheetsDrawTests: XCTestCase {
    private func open() throws -> (WidgetTester, WorkbookController, SheetGridState, RenderBox) {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        let w = SheetGrid(controller: c, zoom: 1, onEditText: { _ in }, onShortcut: { _, _ in false }, onStatus: { _ in },
                          onContextMenu: { _, _ in })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: w, title: "Test"), size: Size(1200, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        let el = try XCTUnwrap(ui.elements().first { $0.widget is SheetGrid })
        return (ui, c, try XCTUnwrap(ui.state(SheetGridState.self)), try XCTUnwrap(el.findRenderObject() as? RenderBox))
    }

    private func ink(_ c: WorkbookController) -> [SheetDrawing] { c.sheet.drawings.filter { if case .ink = $0.kind { return true } else { return false } } }

    /// A drag across the cells, `a` to `b` in the grid's own coordinates, by the given kind of pointer.
    private func stroke(_ ui: WidgetTester, _ box: RenderBox, from a: Offset, to b: Offset, kind: PointerDeviceKind = .stylus) {
        ui.pump()
        ui.drag(from: box.localToGlobal(a), to: box.localToGlobal(b), steps: 6, kind: kind)
        ui.pump()
    }

    func testThePenDrawsAStrokeAsOneDrawingAndOneUndoTakesItOff() throws {
        let (ui, c, _, box) = try open()
        c.inkTool = .pen
        stroke(ui, box, from: Offset(200, 100), to: Offset(320, 160))
        XCTAssertEqual(ink(c).count, 1, "one drag, one stroke")
        let f = c.sheet.frame(try XCTUnwrap(ink(c).first).anchor)
        // (The drag is 120 × 60 screen pixels: 90 × 45 points at the sheet's 96-dpi-to-72 scale.)
        XCTAssertEqual(f.width, 90, accuracy: 3, "its frame is the stroke's bounds")
        XCTAssertEqual(f.height, 45, accuracy: 3)
        c.undo()
        XCTAssertTrue(ink(c).isEmpty, "one undo takes the whole stroke off")
        c.redo()
        XCTAssertEqual(ink(c).count, 1)
    }

    func testWithNoToolTheSameDragDrawsNothing() throws {
        let (ui, c, _, box) = try open()
        stroke(ui, box, from: Offset(200, 100), to: Offset(320, 160))
        XCTAssertTrue(ink(c).isEmpty)
    }

    func testTheHighlighterIsHalfSeenThroughAndWideAndThePenKeepsItsOwnWeight() throws {
        let (ui, c, _, box) = try open()
        c.inkTool = .highlighter
        c.inkColor = Color(0xFFFFE600)
        stroke(ui, box, from: Offset(200, 100), to: Offset(320, 100))
        guard case .ink(let hi)? = ink(c).first?.kind else { return XCTFail("no highlighter stroke") }
        XCTAssertEqual(hi.strokes[0].color.a, 0.5, accuracy: 0.01)
        XCTAssertEqual(hi.strokes[0].width, c.highlighterWeight, accuracy: 0.01)
        XCTAssertNotEqual(c.highlighterWeight, c.penWeight)
    }

    func testTheEraserTakesTheStrokeItTouchesAndNoOtherAndOneUndoBringsItBack() throws {
        let (ui, c, _, box) = try open()
        c.inkTool = .pen
        stroke(ui, box, from: Offset(200, 100), to: Offset(320, 100))
        stroke(ui, box, from: Offset(200, 300), to: Offset(320, 300))
        XCTAssertEqual(ink(c).count, 2)
        c.inkTool = .eraser
        stroke(ui, box, from: Offset(260, 90), to: Offset(260, 110))
        XCTAssertEqual(ink(c).count, 1, "the stroke it crossed is gone")
        c.undo()
        XCTAssertEqual(ink(c).count, 2, "one undo for the whole erasing drag")
    }

    func testAFingerWithTheEraserTakesADiagonalStrokeItCrosses() throws {
        let (ui, c, _, box) = try open()
        c.inkTool = .pen
        stroke(ui, box, from: Offset(450, 300), to: Offset(650, 360), kind: .touch)
        stroke(ui, box, from: Offset(450, 420), to: Offset(650, 420), kind: .touch)
        XCTAssertEqual(ink(c).count, 2)
        c.inkTool = .eraser
        stroke(ui, box, from: Offset(550, 280), to: Offset(550, 370), kind: .touch)
        XCTAssertEqual(ink(c).count, 1, "the stroke the finger crossed is gone; the one it stopped short of stays")
    }

    func testAFingerDrawsWhenTouchDrawsAndDoesNotWhenItDoesNot() throws {
        let (ui, c, _, box) = try open()
        c.inkTool = .pen
        stroke(ui, box, from: Offset(200, 100), to: Offset(320, 100), kind: .touch)
        XCTAssertEqual(ink(c).count, 1, "by default a finger draws")
        c.inkWithTouch = false
        stroke(ui, box, from: Offset(200, 300), to: Offset(320, 300), kind: .touch)
        XCTAssertEqual(ink(c).count, 1, "with Draw with Touch off a finger draws nothing")
        stroke(ui, box, from: Offset(200, 300), to: Offset(320, 300), kind: .stylus)
        XCTAssertEqual(ink(c).count, 2, "the pen still does")
    }

    func testClearInkTakesAllOfItAndOnlyIt() throws {
        let (ui, c, _, box) = try open()
        XCTAssertTrue(c.insertShape("rect", textBox: false, x: 20, y: 20, width: 40, height: 40))
        let others = c.sheet.drawings.count
        c.inkTool = .pen
        stroke(ui, box, from: Offset(200, 400), to: Offset(320, 400))
        stroke(ui, box, from: Offset(200, 450), to: Offset(320, 450))
        XCTAssertTrue(c.hasInk)
        XCTAssertTrue(c.clearInk())
        XCTAssertEqual(c.sheet.drawings.count, others, "the sheet's own drawings stay")
        XCTAssertFalse(c.clearInk())
        c.undo()
        XCTAssertEqual(ink(c).count, 2)
    }

    func testAStrokeIsSavedAsInkMLAndReadBackWhereItWas() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.inkTool = .pen
        c.inkColor = Color(0xFF0063B1)
        XCTAssertTrue(c.addInk(points: [Offset(100, 80), Offset(160, 110), Offset(220, 140)]))
        let was = c.sheet.frame(c.sheet.drawings[0].anchor)
        let data = try Xlsx.write(c.book)
        let entries = try Zip.read(data)
        let part = try XCTUnwrap(entries.first { $0.name.hasPrefix("xl/ink/") }, "the stroke is an InkML part")
        let xml = String(decoding: part.data, as: UTF8.self)
        XCTAssertTrue(xml.contains("<inkml:trace"))
        XCTAssertTrue(xml.contains("#0063B1"), "its colour is the brush's")
        let types = String(decoding: try XCTUnwrap(entries.first { $0.name == "[Content_Types].xml" }).data, as: UTF8.self)
        XCTAssertTrue(types.contains("application/inkml+xml"))
        let drawing = String(decoding: try XCTUnwrap(entries.first { $0.name.hasPrefix("xl/drawings/drawing") && !$0.name.contains("_rels") }).data, as: UTF8.self)
        XCTAssertTrue(drawing.contains("contentPart"), "the sheet names the part, as Excel's ink does")
        XCTAssertTrue(drawing.contains("mc:Fallback"), "and carries the stroke as a shape for readers without InkML")

        let back = try Xlsx.read(data)
        let read = back.sheets[0].drawings.filter { if case .ink = $0.kind { return true } else { return false } }
        XCTAssertEqual(read.count, 1)
        let f = back.sheets[0].frame(read[0].anchor)
        XCTAssertEqual(f.x, was.x, accuracy: 1)
        XCTAssertEqual(f.y, was.y, accuracy: 1)
        XCTAssertEqual(f.width, was.width, accuracy: 1)
        guard case .ink(let ink) = read[0].kind else { return XCTFail() }
        XCTAssertEqual(ink.strokes.count, 1)
        XCTAssertGreaterThan(ink.strokes[0].offsets.count, 2, "the trace's points came back")
        XCTAssertEqual(ink.strokes[0].color.toARGB32() & 0xFFFFFF, 0x0063B1)
    }

    func testAMovedStrokeIsSavedWhereItWasMovedToAndASecondSaveKeepsIt() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.inkTool = .pen
        XCTAssertTrue(c.addInk(points: [Offset(100, 80), Offset(220, 140)]))
        let first = try Xlsx.read(try Xlsx.write(c.book))
        let moved = WorkbookController()
        moved.load(first)
        let ws = moved.sheet
        let f = ws.frame(ws.drawings[0].anchor)
        ws.drawings[0].anchor = ws.anchor(x: f.x + 150, y: f.y + 90, width: f.width, height: f.height)
        ws.drawingsEdited = true
        let again = try Xlsx.read(try Xlsx.write(moved.book))
        let g = again.sheets[0].frame(again.sheets[0].drawings[0].anchor)
        XCTAssertEqual(g.x, f.x + 150, accuracy: 1)
        XCTAssertEqual(g.y, f.y + 90, accuracy: 1)
        guard case .ink(let ink) = again.sheets[0].drawings[0].kind else { return XCTFail("the second save kept the ink") }
        XCTAssertEqual(ink.strokes.count, 1)
    }

    /// The InkML written for a box is in cm to four places, with no String(format:): the same digits the other apps write.
    func testTheInkMLOfASheetStrokeIsInCentimetres() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.penWeight = 2.83465
        c.inkTool = .pen
        XCTAssertTrue(c.addInk(points: [Offset(10, 10), Offset(50, 30)]))
        let entries = try Zip.read(try Xlsx.write(c.book))
        let xml = String(decoding: try XCTUnwrap(entries.first { $0.name.hasPrefix("xl/ink/") }).data, as: UTF8.self)
        XCTAssertTrue(xml.contains("name=\"width\" value=\"0.1000\" units=\"cm\""), xml)
        XCTAssertTrue(xml.contains("1411 706"), "the second point: 40 pt, 20 pt in thousandths of a cm")
    }

    func testPickingAToolLetsGoOfTheSelectionAndAShapeWaitingToBeDrawn() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.pendingShape = ("rect", false)
        c.inkTool = .pen
        XCTAssertNil(c.pendingShape)
    }
}
