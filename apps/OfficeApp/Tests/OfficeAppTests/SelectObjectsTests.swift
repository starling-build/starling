// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// W-ED-4: Home > Select > Select Objects. While on, a drag on the page boxes the floating objects wholly inside it and a
/// click takes the one under it; no text is selected; Escape ends it.
final class SelectObjectsTests: XCTestCase {
    func testABoxSelectsTheFloatingObjectsInsideIt() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1280, 800))
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        for n in 0 ..< 3 {
            c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: TextBoxInsert.nextShapeNumber(in: c.document), page: (x, y)) }
            XCTAssertTrue(c.placePendingShape(x: 80 + Double(n) * 140, y: 200, width: 100, height: 60, at: RichPosition(paragraph: 0, offset: 0)))
        }
        var shapes = c.document.paragraphs.indices.filter { c.document.paragraphs[$0].image?.float != nil }
        XCTAssertEqual(shapes.count, 3)
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let editor = try XCTUnwrap(ui.state(RichEditableState.self))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        // Left to right as drawn (each new shape went in before the last one).
        shapes.sort { editor.imageRectOnScreen($0)!.left < editor.imageRectOnScreen($1)!.left }
        let rects = try shapes.map { try XCTUnwrap(editor.imageRectOnScreen($0)) }
        XCTAssertLessThan(rects[0].right, rects[1].left); XCTAssertLessThan(rects[1].right, rects[2].left)

        c.selectingObjects = true
        ui.pump()
        // A box round the first two, starting and ending on bare page.
        let from = Offset(rects[0].left - 10, rects[0].top - 10), to = Offset(rects[1].right + 10, rects[1].bottom + 10)
        ui.drag(from: box.localToGlobal(from), to: box.localToGlobal(to), kind: .mouse)
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [shapes[0], shapes[1]].sorted(), "the two boxed shapes, not the third")
        XCTAssertTrue(c.selectingObjects, "the mode stays on until Escape")

        // A click takes the one under it alone.
        let mid = Offset((rects[2].left + rects[2].right) / 2, (rects[2].top + rects[2].bottom) / 2)
        ui.tap(at: box.localToGlobal(mid), kind: .mouse)
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [shapes[2]])

        // A box that holds only part of a shape takes nothing and leaves the selection as it was.
        ui.drag(from: box.localToGlobal(Offset(rects[0].left + 20, rects[0].top - 10)), to: box.localToGlobal(Offset(rects[0].right + 10, rects[0].bottom + 10)), kind: .mouse)
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [shapes[2]])

        let text = try XCTUnwrap(c.document.paragraphs.indices.first { c.document.paragraphs[$0].image == nil })
        XCTAssertFalse(c.pickObjects([text]), "a paragraph with no floating object is not picked")
    }
}
