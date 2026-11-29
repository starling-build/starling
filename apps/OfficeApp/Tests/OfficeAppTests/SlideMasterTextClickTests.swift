// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// With the platform's text input on (Mac and iPad), one click on the master title in Slide Master crashed: the
/// editor's text-input connection still held the controller the view had swapped out and freed.
final class SlideMasterTextClickTests: XCTestCase {
    private var _wasEnabled = false
    private var _wasSender: ((String, Data?, PlatformMessageResponseCallback?) -> Void)? = nil

    override func setUp() {
        super.setUp()
        _wasEnabled = TextInputChannel.enabled
        _wasSender = PlatformDispatcher.instance.platformMessageSender
        TextInputChannel.enabled = true
        PlatformDispatcher.instance.platformMessageSender = { _, _, reply in reply?(nil) }
    }

    override func tearDown() {
        TextInputChannel.enabled = _wasEnabled
        PlatformDispatcher.instance.platformMessageSender = _wasSender
        super.tearDown()
    }

    private final class Holder: ChangeNotifier {
        var controller: RichDocumentController
        init(_ c: RichDocumentController) { controller = c }
        func swap(_ c: RichDocumentController) { controller = c; notifyListeners() }
    }

    /// The editor is focused on one controller, given another, and the first is freed: typing goes to the new one.
    func testSwappedControllerTakesTheTyping() throws {
        var first: RichDocumentController? = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Old ")]))
        let holder = Holder(first!)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: AnimatedBuilder(animation: holder, builder: { _, _ in
                                            SizedBox(width: 800, height: 600, child: RichEditable(controller: holder.controller, autofocus: true))
                                        }), title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertGreaterThanOrEqual(TextInputChannel.activeClient, 0, "the editor is attached to the plugin")
        let second = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "New ")]))
        holder.swap(second)
        // The new connection takes the channel; its listener starts on the next turn of the main loop.
        for _ in 0 ..< 2 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        weak var gone = first
        first = nil
        XCTAssertNil(gone, "the old controller is freed")
        second.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false)
        ui.pump()
        XCTAssertTrue(TextInputChannel.playTyping("x"))
        ui.pump()
        XCTAssertEqual(second.document.paragraphs[0].text, "New x")
    }

    /// The whole Slides window: open Slide Master and click the master title.
    func testClickingTheMasterTitleStartsEditing() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)).session
        let deck = try XCTUnwrap(session.deck)
        session.onMasterView?(true)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(deck.inMasterView)
        let title = try XCTUnwrap(deck.currentSlide.shapes.first { $0.text != nil }, "the master has a title placeholder")
        let canvas = try XCTUnwrap(ui.state(SlideCanvasState.self))
        let at = canvas.screenPoint(title.frame.center)
        for _ in 0 ..< 2 {   // one click selects, the next one is in the text
            ui.click(at: at)
            for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        XCTAssertTrue(deck.inMasterView)
        XCTAssertGreaterThanOrEqual(TextInputChannel.activeClient, 0, "the master title's editor has the plugin")
    }

    private func _masterShell(_ size: Size) throws -> (WidgetTester, OfficeSession, DeckController) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }),
                                        title: "Test"), size: size)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)).session
        let deck = try XCTUnwrap(session.deck)
        session.onMasterView?(true)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(deck.inMasterView)
        return (ui, session, deck)
    }

    private func _undoChord(_ ui: WidgetTester) {
        let main: Int64 = KeyModifiers.primary == .meta ? 0xFFE7 : 0xFFE3
        func send(_ l: Int64, _ t: KeyEventType) {
            FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: t, physical: 0, logical: l, character: nil, synthesized: false))
        }
        send(main, .down); send(0x7A, .down); send(0x7A, .up); send(main, .up)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    /// iPad: a hardware ⌘Z in Master view undoes the last edit there, a shape edit and a text edit alike.
    func testIPadUndoChordInMasterView() throws {
        SystemDisplay.update(DisplaySettings(touchFirst: true))
        defer { SystemDisplay.resetForTesting() }
        let (ui, session, deck) = try _masterShell(Size(1024, 800))
        defer { ui.dispose() }
        let title = try XCTUnwrap(deck.currentSlide.shapes.first { $0.phType == "title" || $0.phType == "ctrTitle" })
        let was = title.frame
        deck.selectShapes([title])
        deck.nudgeSelection(dx: 10, dy: 0)
        ui.pump()
        XCTAssertNotEqual(title.frame, was)
        _undoChord(ui)
        XCTAssertEqual(deck.currentSlide.shapes.first { $0.id == title.id }?.frame, was, "⌘Z undid the move")
        // In the title's text: tap to select, tap again to edit, a font from the ribbon, ⌘Z.
        let canvas = try XCTUnwrap(ui.state(SlideCanvasState.self))
        let at = canvas.screenPoint(title.frame.center)
        for _ in 0 ..< 2 { ui.click(at: at); for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        let c = session.controller
        c.insertText("Click to edit Master title style")
        c.selectAll()
        let before = c.document
        c.setFontFamily("Georgia")
        ui.pump()
        XCTAssertNotEqual(c.document, before)
        _undoChord(ui)
        XCTAssertEqual(deck.currentSlide.shapes.first { $0.id == title.id }?.text?.document, before, "⌘Z undid the font")
    }

    /// Rename on the Slide Master tab names a layout, as PowerPoint's box does.
    func testRenameLayoutSaysLayoutName() throws {
        let (ui, session, deck) = try _masterShell(Size(1280, 800))
        defer { ui.dispose() }
        deck.select(try XCTUnwrap(deck.slides.firstIndex { $0.masterRole?.kind == .layout }))
        session.onLayoutName?()
        ui.pump(); ui.pump()
        XCTAssertNotNil(ui.centre(ofText: "Layout name:"))
        XCTAssertNil(ui.centre(ofText: "Section name:"))
    }

    /// On an iPad (touch, a narrow window) the Slide Master tab still reaches the theme's Colors and Fonts.
    func testIPadSlideMasterTabReachesColorsAndFonts() throws {
        SystemDisplay.update(DisplaySettings(touchFirst: true))
        defer { SystemDisplay.resetForTesting() }
        let (ui, _, _) = try _masterShell(Size(1024, 800))
        defer { ui.dispose() }
        XCTAssertTrue(ui.ribbonReaches("Close Master View", width: 1024))
        XCTAssertTrue(ui.ribbonReaches("Colors", width: 1024))
        XCTAssertTrue(ui.ribbonReaches("Fonts", width: 1024))
    }
    /// iPad: entered from the ribbon, ⌘Z undoes a move in Master view, and after Close Master View with a
    /// change made the undo arrow is live (it stayed grey: the restored history came after the last notice).
    func testIPadUndoArrowAfterCloseMasterView() throws {
        SystemDisplay.update(DisplaySettings(touchFirst: true))
        defer { SystemDisplay.resetForTesting() }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }),
                                        title: "Test"), size: Size(1024, 800))
        defer { ui.dispose() }
        func settle() { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        settle()
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)).session
        let deck = try XCTUnwrap(session.deck)
        ui.tap(text: "View"); settle()
        ui.tap(text: "Slide Master"); settle()
        XCTAssertTrue(deck.inMasterView)
        XCTAssertFalse(session.summary.canUndo, "nothing to undo on entering")
        func title() throws -> SlideShape { try XCTUnwrap(deck.currentSlide.shapes.first { $0.phType == "title" }) }
        let was = try title().frame
        deck.selectShapes([try title()]); deck.nudgeSelection(dx: 10, dy: 0); settle()
        _undoChord(ui)
        XCTAssertEqual(try title().frame, was, "⌘Z undid the move")
        deck.selectShapes([try title()]); deck.nudgeSelection(dx: 10, dy: 0); settle()
        session.onMasterView?(false); settle()
        XCTAssertFalse(deck.inMasterView)
        XCTAssertTrue(deck.canUndo)
        XCTAssertTrue(session.summary.canUndo, "the undo arrow is live after Close Master View")
    }

}
