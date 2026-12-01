// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// Format Painter in Slides: a shape's look and its text's look go to the next shape picked (once, or until Esc when
/// double-clicked), and a text's look alone goes to the text selected next; what it paints saves.
final class SlideFormatPainterTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func shell() -> (WidgetTester, DeckController) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        let deck = ui.state(SlidesShellState.self)!.session.deck!
        deck.slides[deck.current].shapes.removeAll()
        return (ui, deck)
    }

    private func box(_ deck: DeckController, _ text: String, y: Double) throws -> SlideShape {
        let b = deck.addTextBox(at: Rect.fromLTWH(50, y, 300, 60))
        try XCTUnwrap(b.text).load(RichDocument(paragraphs: [RichParagraph(text: text)]))
        b.frame = Rect.fromLTWH(50, y, 300, 60)
        return b
    }

    private func styled(_ deck: DeckController) throws -> (SlideShape, SlideShape) {
        let a = try box(deck, "Source", y: 20), b = try box(deck, "Target", y: 120)
        a.fill = Color(0xFFFF0000); a.outline = Color(0xFF0000FF); a.outlineWidth = 3; a.outlineDash = "dash"
        let c = try XCTUnwrap(a.text)
        c.selectAll()
        c.applyCharStyle { $0.bold = true; $0.italic = true; $0.fontSize = 28 }
        return (a, b)
    }

    func testAShapesLookAndItsTextGoToTheNextShapePicked() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let (a, b) = try styled(deck)
        deck.selectShapes([a])
        XCTAssertTrue(deck.copyFormat(editing: nil))
        XCTAssertTrue(deck.formatPainterOn)
        deck.selectShapes([b])
        XCTAssertEqual(b.fill, Color(0xFFFF0000))
        XCTAssertEqual(b.outline, Color(0xFF0000FF))
        XCTAssertEqual(b.outlineWidth, 3)
        XCTAssertEqual(b.outlineDash, "dash")
        let run = try XCTUnwrap(b.text?.document.paragraphs[0].runs.first?.style)
        XCTAssertTrue(run.bold); XCTAssertTrue(run.italic); XCTAssertEqual(run.fontSize, 28)
        XCTAssertEqual(b.text?.document.paragraphs[0].text, "Target", "the words stay")
        XCTAssertFalse(deck.formatPainterOn, "one use")
        deck.undo()
        XCTAssertNil(b.fill, "one undo step puts the shape back")
    }

    func testDoubleClickedPainterStaysOnUntilEscAndPaintedLooksSave() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let (a, b) = try styled(deck)
        let c = try box(deck, "Third", y: 220)
        deck.selectShapes([a])
        deck.copyFormat(editing: nil)
        deck.formatPainterSticky = true
        deck.selectShapes([b])
        deck.selectShapes([c])
        XCTAssertTrue(deck.formatPainterOn)
        XCTAssertEqual(b.outlineWidth, 3); XCTAssertEqual(c.outlineWidth, 3)
        deck.cancelFormatPainter()
        XCTAssertFalse(deck.formatPainterOn)
        let xml = String(decoding: try XCTUnwrap(Zip.read(try Pptx.write(deck)).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "w=\"38100\"").count - 1, 3, "all three outlines are 3 pt")
        XCTAssertEqual(xml.components(separatedBy: "prstDash val=\"dash\"").count - 1, 3, xml)
    }

    func testTheSourceShapeIsNotPaintedAndATextLookWaitsForText() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let (a, b) = try styled(deck)
        deck.selectShapes([a])
        deck.copyFormat(editing: nil)
        deck.selectShapes([a])
        XCTAssertTrue(deck.formatPainterOn, "picking the source again paints nothing")
        deck.cancelFormatPainter()
        // The look of text being edited: painted on the next selection, not on picking a shape.
        let src = try XCTUnwrap(a.text)
        src.selectAll()
        XCTAssertTrue(deck.copyFormat(editing: src))
        deck.selectShapes([b])
        XCTAssertNil(b.fill)
        XCTAssertTrue(deck.formatPainterOn, "a text look is not given to a shape")
        let dst = try XCTUnwrap(b.text)
        dst.moveTo(RichPosition(paragraph: 0, offset: 2), extend: false)
        XCTAssertTrue(deck.paintText(in: dst), "a bare click paints its word")
        XCTAssertFalse(deck.formatPainterOn)
        XCTAssertTrue(dst.document.paragraphs[0].runs.contains { $0.style.bold && $0.style.fontSize == 28 })
    }

    func testTheRibbonOffersFormatPainterInSlides() throws {
        let (ui, _) = shell()
        defer { ui.dispose() }
        ui.pump()
        XCTAssertTrue(ui.has(text: "Format Painter") || ui.has(tip: "Format Painter"), ui.texts().joined(separator: "|"))
    }

    /// The ribbon button: one press loads it, a second press at once keeps it on, Esc puts it down.
    func testTheButtonLoadsKeepsAndEscPutsDown() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        // Held still: whether a second press is "at once" must not depend on how fast the machine pumps frames.
        ui.state(SlidesShellState.self)!.session.painterClock = { 100 }
        let (a, b) = try styled(deck)
        deck.selectShapes([a])
        ui.pump()
        XCTAssertTrue(ui.tap(text: "Format Painter") || ui.tap(tip: "Format Painter"))
        XCTAssertTrue(deck.formatPainterOn)
        XCTAssertTrue(ui.tap(text: "Painting…") || ui.tap(tip: "Painting…") || ui.tap(text: "Format Painter") || ui.tap(tip: "Format Painter"))
        XCTAssertTrue(deck.formatPainterSticky, "pressed twice at once it stays on")
        deck.selectShapes([b])
        XCTAssertEqual(b.outlineWidth, 3)
        XCTAssertTrue(deck.formatPainterOn)
        ui.pump()
        ui.press(.escape)
        XCTAssertFalse(deck.formatPainterOn)
    }

    /// A second press after a pause is not "at once": it puts the painter down.
    func testASlowSecondPressPutsItDown() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        var t = 100.0
        ui.state(SlidesShellState.self)!.session.painterClock = { t }
        let (a, _) = try styled(deck)
        deck.selectShapes([a])
        ui.pump()
        XCTAssertTrue(ui.tap(text: "Format Painter") || ui.tap(tip: "Format Painter"))
        XCTAssertTrue(deck.formatPainterOn)
        t += 2
        XCTAssertTrue(ui.tap(text: "Painting…") || ui.tap(tip: "Painting…") || ui.tap(text: "Format Painter") || ui.tap(tip: "Format Painter"))
        XCTAssertFalse(deck.formatPainterOn)
        XCTAssertFalse(deck.formatPainterSticky)
    }

    /// A deck for PowerPoint to open and print (FORMAT_PAINTER_SAMPLE=<path>): a styled source and three boxes painted from it.
    func testSample() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let (a, b) = try styled(deck)
        a.shadow = CharShadow(color: Color(Int64(0x80000000)), dx: 3, dy: 3, blur: 4)
        let c = try box(deck, "Third", y: 220), d = try box(deck, "Fourth", y: 320)
        deck.selectShapes([a])
        deck.copyFormat(editing: nil)
        deck.formatPainterSticky = true
        deck.selectShapes([b]); deck.selectShapes([c]); deck.selectShapes([d])
        if let path = ProcessInfo.processInfo.environment["FORMAT_PAINTER_SAMPLE"] { try Pptx.write(deck).write(to: URL(fileURLWithPath: path)) }
    }
}
