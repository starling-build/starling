import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// The Draw tab: a pen, a highlighter and an eraser on the slide in edit view, saved as InkML.
final class SlidesDrawTests: XCTestCase {
    private func canvas(_ deck: DeckController) throws -> (WidgetTester, SlideCanvasState) {
        let c = SlideCanvas(deck: deck, cache: SlideTextCache(), active: nil, onEdit: { _ in },
                            onShortcut: { _, _ in false }, spellChecker: nil, onContextMenu: nil)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: c, title: "Test"))
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        ui.pump()
        let state = try XCTUnwrap(ui.state(SlideCanvasState.self))
        // The shell rebuilds the canvas whenever the deck changes; with no shell here, this does.
        deck.addListener({ [weak state] in state?.setState {} }, owner: self)
        return (ui, state)
    }

    private func ink(_ deck: DeckController) -> [SlideShape] { deck.currentSlide.shapes.filter { DeckController.isInk($0) } }

    /// A stroke across the slide, in slide points, with the given kind of pointer.
    private func stroke(_ ui: WidgetTester, _ state: SlideCanvasState, from a: Offset, to b: Offset, kind: PointerDeviceKind = .stylus) {
        ui.pump()   // the draw layer is there once the canvas has rebuilt for the tool
        ui.drag(from: state.screenPoint(a), to: state.screenPoint(b), steps: 6, kind: kind)
        ui.pump()
    }

    func testThePenDrawsAStrokeAsOneShapeAndOneUndoTakesItOff() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        let before = deck.currentSlide.shapes.count
        deck.setDrawTool(.pen)
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 180))
        XCTAssertEqual(ink(deck).count, 1, "one drag, one stroke")
        XCTAssertEqual(deck.currentSlide.shapes.count, before + 1)
        let shape = try XCTUnwrap(ink(deck).first)
        XCTAssertEqual(shape.frame.left, 100, accuracy: 1)
        XCTAssertEqual(shape.frame.right, 300, accuracy: 1)
        XCTAssertEqual(shape.outlineWidth, ShowInkStroke.penWidth, accuracy: 0.01)
        XCTAssertTrue(deck.selection.isEmpty, "a drawing tool selects nothing")
        deck.undo()
        XCTAssertEqual(deck.currentSlide.shapes.count, before, "one undo takes the whole stroke off")
    }

    func testWithNoToolTheSameDragDrawsNothing() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 180))
        XCTAssertTrue(ink(deck).isEmpty)
    }

    func testTheHighlighterIsHalfSeenThroughAndWide() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.highlighter)
        deck.setDrawColor(Color(0xFFFFE600))
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 100))
        let shape = try XCTUnwrap(ink(deck).first)
        XCTAssertEqual(shape.outline?.a ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(shape.outlineWidth, ShowInkStroke.highlighterWidth, accuracy: 0.01)
    }

    func testTheWeightAndColourChosenAreTheOnesDrawn() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.pen)
        deck.setDrawColor(Color(0xFFE81123))
        deck.setDrawWeight(6)
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 100))
        let shape = try XCTUnwrap(ink(deck).first)
        XCTAssertEqual(shape.outline, Color(0xFFE81123))
        XCTAssertEqual(shape.outlineWidth, 6, accuracy: 0.01)
        XCTAssertEqual(deck.highlighterWeight, ShowInkStroke.highlighterWidth, "the highlighter keeps its own width")
    }

    func testTheEraserTakesTheStrokeItTouchesAndNoOtherAndOneUndoBringsItBack() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.pen)
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 100))
        stroke(ui, state, from: Offset(100, 300), to: Offset(300, 300))
        XCTAssertEqual(ink(deck).count, 2)
        deck.setDrawTool(.eraser)
        stroke(ui, state, from: Offset(200, 90), to: Offset(200, 110))
        XCTAssertEqual(ink(deck).count, 1, "the stroke it crossed is gone")
        XCTAssertEqual(ink(deck).first?.frame.top ?? 0, 300, accuracy: 1, "the other is left")
        deck.undo()
        XCTAssertEqual(ink(deck).count, 2, "one undo for the whole erasing drag")
    }

    func testAFingerDrawsWhenTouchDrawsAndPansWhenItDoesNot() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.pen)
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 100), kind: .touch)
        XCTAssertEqual(ink(deck).count, 1, "by default a finger draws")
        deck.setDrawWithTouch(false)
        stroke(ui, state, from: Offset(100, 300), to: Offset(300, 300), kind: .touch)
        XCTAssertEqual(ink(deck).count, 1, "with Draw with Touch off a finger draws nothing")
        stroke(ui, state, from: Offset(100, 300), to: Offset(300, 300), kind: .stylus)
        XCTAssertEqual(ink(deck).count, 2, "the pen still does")
    }

    func testClearSlideInkTakesAllOfItAndOnlyIt() throws {
        let deck = DeckController()
        let box = deck.addShape(.rect)
        deck.setDrawTool(.pen)
        let (ui, state) = try canvas(deck)
        stroke(ui, state, from: Offset(100, 400), to: Offset(300, 400))
        stroke(ui, state, from: Offset(100, 450), to: Offset(300, 450))
        XCTAssertTrue(deck.hasInkOnSlide)
        XCTAssertTrue(deck.clearInk())
        XCTAssertTrue(ink(deck).isEmpty)
        XCTAssertTrue(deck.currentSlide.shapes.contains { $0 === box }, "the slide's own shapes stay")
        XCTAssertFalse(deck.clearInk())
    }

    func testAStrokeIsSavedAsInkMLAndReadBackWhereItWas() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.pen)
        deck.setDrawColor(Color(0xFF0063B1))
        stroke(ui, state, from: Offset(120, 140), to: Offset(360, 260))
        let data = try Pptx.write(deck)
        let (loaded, theme, package) = try Pptx.read(data)
        let inkPart = try XCTUnwrap(package.parts.keys.first { $0.hasPrefix("ppt/ink/") }, "the stroke is an InkML part")
        let xml = String(decoding: try XCTUnwrap(package.parts[inkPart]), as: UTF8.self)
        XCTAssertTrue(xml.contains("<inkml:trace"))
        XCTAssertTrue(xml.contains("#0063B1"), "its colour is the brush's")
        XCTAssertEqual(package.overrides[inkPart], "application/inkml+xml")
        let slide = String(decoding: try XCTUnwrap(package.parts["ppt/slides/slide1.xml"]), as: UTF8.self)
        XCTAssertTrue(slide.contains("p:contentPart"), "the slide names the part, as PowerPoint's ink does")
        XCTAssertTrue(slide.contains("mc:Fallback"), "and carries the freeform for readers without InkML")

        let back = DeckController(); back.load(loaded, theme: theme, package: package)
        let strokes = back.slides[0].shapes.filter { DeckController.isInk($0) }
        XCTAssertEqual(strokes.count, 1)
        let shape = try XCTUnwrap(strokes.first)
        XCTAssertEqual(shape.frame.left, 120, accuracy: 0.5)
        XCTAssertEqual(shape.frame.top, 140, accuracy: 0.5)
        XCTAssertEqual(shape.frame.width, 240, accuracy: 0.5)
        XCTAssertEqual(shape.frame.height, 120, accuracy: 0.5)
        let pts = DeckController.strokes(of: shape).first?.points ?? []
        XCTAssertGreaterThan(pts.count, 3, "the trace's points came back")
    }

    func testAHighlighterReadFromAFileReportsAsOneAndAPenDoesNot() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.highlighter)
        deck.setDrawColor(Color(0xFFFFE600))
        stroke(ui, state, from: Offset(100, 100), to: Offset(300, 100))
        deck.setDrawTool(.pen)
        deck.setDrawColor(Color(0xFF0063B1))
        stroke(ui, state, from: Offset(100, 300), to: Offset(300, 340))
        let (loaded, theme, package) = try Pptx.read(try Pptx.write(deck))
        let back = DeckController(); back.load(loaded, theme: theme, package: package)
        let read = back.slides[0].shapes.filter { DeckController.isInk($0) }.flatMap { DeckController.strokes(of: $0) }
        XCTAssertEqual(read.count, 2)
        XCTAssertEqual(read.filter(\.highlighter).count, 1, "the see-through stroke is the highlighter")
        XCTAssertEqual(read.first(where: \.highlighter)?.points.first?.dy ?? 0, 100, accuracy: 0.5)
    }

    /// The web build's Int is 32 bits: the colour maths of ink is done in Int64, and comes out the same.
    func testThePaletteMakesHalfAndFullAlphaColoursWithTheSameRGB() {
        let yellow = Color(0xFFFFE600)
        XCTAssertEqual(DrawPalette.highlighter(yellow).toARGB32() & 0xFFFFFFFF, 0x80FFE600 & 0xFFFFFFFF)
        XCTAssertEqual(DrawPalette.opaque(DrawPalette.highlighter(yellow)), yellow)
        XCTAssertEqual(DrawPalette.opaque(Color(0x80E81123)).toARGB32() & 0xFFFFFFFF, 0xFFE81123 & 0xFFFFFFFF)
    }

    /// The numbers in InkML are written without String(format:), which the web build cannot link: same digits as before.
    func testInkMLWritesItsBrushInCentimetresToFourPlaces() {
        let s = ShowInkStroke(points: [Offset(10, 10), Offset(50, 30)], color: Color(0x80FFE600), width: 12, highlighter: true)
        let xml = InkML.document(s, bounds: Rect.fromLTWH(10, 10, 40, 20))
        XCTAssertTrue(xml.contains("name=\"width\" value=\"0.4233\" units=\"cm\""), xml)
        XCTAssertTrue(xml.contains("1411 706"), "the second point: 40 pt, 20 pt in thousandths of a cm")
    }

    func testAMovedStrokeIsSavedWhereItWasMovedTo() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setDrawTool(.pen)
        stroke(ui, state, from: Offset(100, 100), to: Offset(200, 160))
        let shape = try XCTUnwrap(ink(deck).first)
        shape.frame = shape.frame.shift(Offset(250, 120))
        deck._changed()
        let (loaded, theme, package) = try Pptx.read(try Pptx.write(deck))
        let back = DeckController(); back.load(loaded, theme: theme, package: package)
        let read = try XCTUnwrap(back.slides[0].shapes.first { DeckController.isInk($0) })
        XCTAssertEqual(read.frame.left, 350, accuracy: 0.5)
        XCTAssertEqual(read.frame.top, 220, accuracy: 0.5)
    }
}
