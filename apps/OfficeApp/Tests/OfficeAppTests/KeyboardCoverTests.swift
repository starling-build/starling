// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// U-TOUCH-4: the iPad's on-screen keyboard rising must not cover the text being typed, in Word, a Slides text box
// and a Sheets cell. There is no keyboard in a test: OfficeKeyboard.coverForTesting stands in for its inset.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

final class KeyboardCoverTests: XCTestCase {
    static let view = Size(1024, 768)
    static let cover = 350.0
    /// Where the keyboard's top is, in the window.
    static var keyboardTop: Double { view.height - cover }

    override func setUp() { super.setUp(); SystemDisplay.update(DisplaySettings(touchFirst: true)) }
    override func tearDown() { OfficeKeyboard.coverForTesting = nil; SystemDisplay.resetForTesting(); super.tearDown() }

    func app(_ home: Widget) -> WidgetTester {
        WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: KeyboardRoom(child: home), title: "Test"), size: Self.view)
    }
    func settle(_ ui: WidgetTester) { for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); ui.pump() } }
    func raise(_ ui: WidgetTester) { OfficeKeyboard.coverForTesting = Self.cover; settle(ui) }

    func testTheAppAreaEndsAboveTheKeyboard() throws {
        let ui = app(SizedBox(expand: ()))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is SizedBox }?.findRenderObject() as? RenderBox)
        XCTAssertEqual(box.size.height, Self.view.height)
        raise(ui)
        XCTAssertEqual(box.size.height, Self.keyboardTop)
        OfficeKeyboard.coverForTesting = 0; settle(ui)
        XCTAssertEqual(box.size.height, Self.view.height)
    }

    func testWordScrollsTheCaretAboveTheKeyboard() throws {
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        let c = try XCTUnwrap(ui.state(OfficeShellState.self)).session.controller
        for i in 0 ..< 14 { c.insertText("Line \(i) of the text being typed"); c.insertParagraphBreak() }
        c.insertText("The caret")
        let ed = try XCTUnwrap(ui.state(RichEditableState.self))
        ed.focusNode.requestFocus()
        settle(ui)
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        func caretBottom() throws -> Double { box.localToGlobal(Offset(0, try XCTUnwrap(ed.caretRectOnScreen(c.caret)).bottom)).dy }
        let before = try caretBottom()
        XCTAssertLessThan(before, Self.view.height, "the caret starts in view")
        XCTAssertGreaterThan(before, Self.keyboardTop, "where the keyboard will cover it")
        raise(ui)
        XCTAssertLessThan(try caretBottom(), Self.keyboardTop)
    }

    func testASlidesTextBoxPansAboveTheKeyboard() throws {
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        let tb = deck.addTextBox(text: "Typed near the bottom", at: Rect.fromLTWH(200, deck.slideSize.height - 60, 300, 30))
        settle(ui)
        let canvas = try XCTUnwrap(ui.state(SlideCanvasState.self))
        let centre = canvas.screenPoint(tb.frame.center)
        XCTAssertGreaterThan(centre.dy, Self.keyboardTop, "the box starts where the keyboard will cover it")
        ui.tap(at: centre); settle(ui)
        let typing = ui.elements().compactMap { ($0 as? StatefulElement)?.state as? RichEditableState }.first { $0.focusNode.hasFocus }
        XCTAssertNotNil(typing, "the tap types into the box")
        let scale = deck.viewPercent
        raise(ui)
        XCTAssertEqual(deck.viewPercent, scale, "the slide keeps its size, not refitted to the room left")
        XCTAssertLessThan(canvas.screenPoint(tb.frame.bottomCenter).dy, Self.keyboardTop)
        OfficeKeyboard.coverForTesting = 0; settle(ui)
        XCTAssertEqual(deck.viewPan, .zero, "the keyboard gone, the slide fits again")
    }

    /// U-TOUCH-6 (iPad 147b): with the keyboard up the zoom box read "0%", and the Select/Paste menu stayed where the
    /// caret was before the slide panned, over the notes.
    func testASlidesEditMenuFollowsTheCaretAndTheZoomKeepsItsPercent() throws {
        var menu: Rect?
        OfficeScene.main.editMenuRequested = { x, y, w, h, _, _ in menu = Rect.fromLTWH(x, y, w, h) }
        OfficeScene.main.editMenuDismissed = { menu = nil }
        defer { OfficeScene.main.editMenuRequested = nil; OfficeScene.main.editMenuDismissed = nil }
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        let tb = deck.addTextBox(text: "Typed near the bottom", at: Rect.fromLTWH(200, deck.slideSize.height - 60, 300, 30))
        settle(ui)
        let canvas = try XCTUnwrap(ui.state(SlideCanvasState.self))
        let centre = canvas.screenPoint(tb.frame.center)
        ui.tap(at: centre); settle(ui)
        ui.tap(at: centre); ui.tap(at: centre); settle(ui)   // a second tap in place: the word, and the menu
        let shown = try XCTUnwrap(menu, "the double tap shows the edit menu")
        XCTAssertGreaterThan(shown.top, Self.keyboardTop)
        let percent = deck.viewPercent
        XCTAssertGreaterThan(percent, 0)
        raise(ui)
        XCTAssertEqual(deck.viewPercent, percent, "the zoom box keeps the size drawn, not 0%")
        let moved = try XCTUnwrap(menu, "the menu stays up")
        let box = canvas.screenPoint(tb.frame.center)
        XCTAssertLessThan(moved.bottom, Self.keyboardTop, "the menu rose with the slide")
        XCTAssertLessThan(abs(moved.center.dy - box.dy), 30, "the menu is by the text, not where it was")
    }

    /// The iPad in landscape: the keyboard leaves the slide a strip a little taller than its margins, whose own fit is
    /// a few percent. The zoom box shows the size drawn (held from before the keyboard), not that.
    func testASlidesZoomKeepsItsPercentInAThinStrip() throws {
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        let tb = deck.addTextBox(text: "Typed", at: Rect.fromLTWH(200, 200, 300, 30))
        settle(ui)
        let canvas = try XCTUnwrap(ui.state(SlideCanvasState.self))
        let area = try XCTUnwrap(ui.elements().first { $0.widget is SlideCanvas }?.findRenderObject() as? RenderBox)
        ui.tap(at: canvas.screenPoint(tb.frame.center)); settle(ui)
        let percent = deck.viewPercent
        OfficeKeyboard.coverForTesting = area.size.height - 80; settle(ui)   // the canvas gives up what it covers
        XCTAssertEqual(area.size.height, 80, accuracy: 1, "the strip the keyboard leaves")
        XCTAssertEqual(deck.viewPercent, percent)
    }

    func testASheetsCellScrollsAboveTheKeyboard() throws {
        let ui = app(SheetsShell(initialPath: nil, onSwitch: { _, _ in }))
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        let box = try XCTUnwrap(ui.elements().first { $0.widget is SheetGrid }?.findRenderObject() as? RenderBox)
        // The lowest row wholly in view: there the keyboard covers it.
        var row = 1
        while row < 500, grid.rect(CellAddress(row: row + 1, col: 1)).bottom < grid.size.height { row += 1 }
        XCTAssertLessThan(row, 500, "no row ever ends below the grid: it is \(grid.size) tall and row 500 is \(grid.rect(CellAddress(row: 500, col: 1)))")
        let a = CellAddress(row: row, col: 1)
        func bottom() -> Double { box.localToGlobal(Offset(0, grid.rect(a).bottom)).dy }
        XCTAssertGreaterThan(bottom(), Self.keyboardTop)
        wb.select(a); ui.pump()
        grid.beginEdit(replace: "4"); settle(ui)
        raise(ui)
        XCTAssertTrue(grid.isEditing)
        XCTAssertLessThan(bottom(), Self.keyboardTop)
    }
}
