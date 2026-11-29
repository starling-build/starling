// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// Word objects by touch on the iPad: a finger held on a picture, shape, chart or diagram selects that object (not the
/// word under it) and opens the menu a right click does; held on the selected object it opens the menu without moving it.
final class WordTouchObjectsTests: XCTestCase {
    private func settle(_ ui: WidgetTester) { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
    private func hold(_ ui: WidgetTester, _ p: Offset) {
        ui.drag(from: p, to: p, steps: 0, kind: .touch, whileHeld: { RunLoop.main.run(until: Date().addingTimeInterval(0.8)) })
    }

    /// Text, then a floating shape drawn over it, then nothing selected.
    private func page(menu: @escaping (Offset) -> Void) throws -> (WidgetTester, RichDocumentController, RichEditableState, Int) {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "one two three four five six seven")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true, pageSetup: .letter,
                                                                                                    onContextMenu: menu)),
                                        title: "T"), size: Size(1280, 800))
        settle(ui)
        c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: 1, page: (x, y)) }
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        ui.drag(from: box.localToGlobal(Offset(200, 260)), to: box.localToGlobal(Offset(340, 360)), steps: 6, kind: .touch)
        settle(ui)
        let i = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.float != nil })
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        settle(ui)
        XCTAssertNil(c.selectedImageIndex)
        return (ui, c, try XCTUnwrap(ui.state(RichEditableState.self)), i)
    }

    func testAHeldFingerOnAShapeSelectsTheShapeAndOpensTheMenu() throws {
        var opened = 0
        let (ui, c, state, i) = try page { _ in opened += 1 }
        defer { ui.dispose() }
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        hold(ui, box.localToGlobal(r.center))
        settle(ui)
        XCTAssertEqual(opened, 1, "the long press opens the menu")
        XCTAssertEqual(c.selectedImageIndex, i, "the shape is selected, not a word under it")
    }

    func testAHeldFingerOnTheSelectedShapeOpensTheMenuWithoutMovingIt() throws {
        var opened = 0
        let (ui, c, state, i) = try page { _ in opened += 1 }
        defer { ui.dispose() }
        c.selectImage(at: i)
        settle(ui)
        let before = try XCTUnwrap(c.document.paragraphs[i].image?.float)
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        hold(ui, box.localToGlobal(r.center))
        settle(ui)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(c.selectedImageIndex, i)
        XCTAssertEqual(c.document.paragraphs[i].image?.float, before, "not moved")

        // A finger that drags the selected shape still moves it, and opens no menu.
        let p = box.localToGlobal(r.center)
        ui.drag(from: p, to: Offset(p.dx + 60, p.dy + 30), steps: 6, kind: .touch)
        settle(ui)
        XCTAssertEqual(opened, 1)
        XCTAssertNotEqual(c.document.paragraphs.first { $0.image?.float != nil }?.image?.float, before, "the drag moved it")
    }
}
