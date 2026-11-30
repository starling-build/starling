import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The pen, highlighter, eraser and laser in the slide show. Ink stays on its slide while the show runs; when the show
/// ends the presenter keeps it (freeform shapes on the slides, one undo) or discards it (the deck as it was).
final class SlideShowInkTests: XCTestCase {
    private func show(slides: Int = 3, presenter: Bool = false, onEnd: @escaping () -> Void = {}) throws -> (WidgetTester, SlideShowState, DeckController) {
        let deck = DeckController()
        for _ in 1 ..< slides { _ = deck.addSlide() }
        deck.select(0)
        let size = presenter ? Size(1600, 900) : Size(deck.slideSize.width, deck.slideSize.height)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlideShowView(deck: deck, images: SlideTextCache(), start: 0, presenter: presenter, onEnd: onEnd),
                                        title: "Test"), size: size)
        return (ui, try XCTUnwrap(ui.state(SlideShowState.self)), deck)
    }

    /// Cmd (Mac) or Ctrl (elsewhere) with a letter.
    private func chord(_ ui: WidgetTester, _ letter: Character) {
        let main: Int64 = KeyModifiers.primary == .meta ? 0xFFE7 : 0xFFE3
        let k = Int64(letter.asciiValue!)
        for (t, key) in [(KeyEventType.down, main), (.down, k), (.up, k), (.up, main)] {
            _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: t, physical: 0, logical: key, character: nil, synthesized: false))
        }
        ui.pump()
    }

    private func letter(_ ui: WidgetTester, _ c: Character) {
        let k = Int64(c.asciiValue!)
        for t in [KeyEventType.down, .up] {
            _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: t, physical: 0, logical: k, character: t == .down ? String(c) : nil, synthesized: false))
        }
        ui.pump()
    }

    private func shapes(_ deck: DeckController) -> Int { deck.slides.map(\.shapes.count).reduce(0, +) }

    func testThePenDrawsOnTheSlideAndTheInkStaysOnItsSlide() throws {
        let (ui, state, _) = try show()
        chord(ui, "p")
        XCTAssertEqual(state._tool, .pen)
        ui.drag(from: Offset(100, 100), to: Offset(300, 200)); ui.pump()
        XCTAssertEqual(state._at, 0, "a stroke with the pen is no click: the show stays")
        let stroke = try XCTUnwrap(state._ink[0]?.first)
        XCTAssertGreaterThan(stroke.points.count, 2)
        XCTAssertEqual(stroke.points.first!.dx, 100, accuracy: 0.5, "the show fills the window: a pixel is a point")
        XCTAssertEqual(stroke.points.last!.dy, 200, accuracy: 0.5)
        XCTAssertFalse(stroke.highlighter)
        ui.press(.right); ui.pump()
        XCTAssertEqual(state._at, 1, "the keys still move on with the pen in hand")
        XCTAssertNil(state._ink[1])
        ui.press(.left); ui.pump()
        XCTAssertEqual(state._ink[0]?.count, 1, "the ink is still on slide 1 on coming back")
        chord(ui, "i")
        XCTAssertEqual(state._tool, .highlighter)
        ui.drag(from: Offset(100, 300), to: Offset(400, 300)); ui.pump()
        XCTAssertEqual(state._ink[0]?.last?.highlighter, true)
        XCTAssertEqual(state._ink[0]?.last?.width, ShowInkStroke.highlighterWidth)
    }

    func testEscPutsThePenDownThenAsksAndDiscardLeavesTheDeckAsItWas() throws {
        var ended = 0
        let (ui, state, deck) = try show { ended += 1 }
        let before = shapes(deck)
        chord(ui, "p")
        ui.drag(from: Offset(100, 100), to: Offset(300, 200)); ui.pump()
        ui.press(.escape); ui.pump()
        XCTAssertEqual(state._tool, .arrow, "the first Esc puts the pen down")
        XCTAssertEqual(ended, 0)
        ui.press(.escape); ui.pump()
        XCTAssertTrue(state._askingInk, "ending a show with ink on it asks")
        XCTAssertEqual(ended, 0)
        XCTAssertTrue(ui.has(text: "Keep your ink annotations?"))
        ui.tap(text: "Discard"); ui.pump()
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(shapes(deck), before, "discarded ink leaves the slides alone")
    }

    func testKeepTurnsTheInkIntoFreeformsThatOneUndoTakesOff() throws {
        var ended = 0
        let (ui, state, deck) = try show { ended += 1 }
        let before = shapes(deck)
        chord(ui, "p")
        ui.drag(from: Offset(100, 100), to: Offset(300, 200)); ui.pump()
        ui.press(.right); ui.pump()
        ui.drag(from: Offset(50, 400), to: Offset(250, 420)); ui.pump()
        ui.drag(from: Offset(60, 60), to: Offset(90, 90)); ui.pump()
        ui.press(.escape); ui.press(.escape); ui.pump()
        XCTAssertTrue(state._askingInk)
        ui.press(.enter); ui.pump()
        XCTAssertEqual(ended, 1, "Enter keeps the ink and ends the show")
        XCTAssertEqual(shapes(deck), before + 3, "each stroke is a shape on its own slide")
        let kept = try XCTUnwrap(deck.slides[1].shapes.last)
        guard case .opaque(let o) = kept.kind else { return XCTFail("kept ink is a freeform") }
        XCTAssertNotNil(o.freeform)
        XCTAssertEqual(kept.outline, ShowInkStroke.penColors[0].color)
        XCTAssertEqual(kept.frame.left, 60, accuracy: 0.5)
        XCTAssertEqual(kept.frame.top, 60, accuracy: 0.5)
        deck.undo()
        XCTAssertEqual(shapes(deck), before, "one undo takes all the kept ink off")
    }

    func testKeptInkSurvivesSavingAndOpeningAgain() throws {
        let deck = DeckController()
        let stroke = ShowInkStroke(points: [Offset(100, 100), Offset(200, 150), Offset(260, 120)], color: ShowInkStroke.highlighterColor,
                                   width: ShowInkStroke.highlighterWidth, highlighter: true)
        let added = deck.keepInk([0: [stroke]])
        XCTAssertEqual(added.count, 1)
        let (state, theme, package) = try Pptx.read(try Pptx.write(deck))
        let back = DeckController(); back.load(state, theme: theme, package: package)
        let shape = try XCTUnwrap(back.slides[0].shapes.last, "a deck never read from a file saved the kept ink; it used to be dropped")
        // Ink is saved as InkML, as PowerPoint's is: read back, it is a content part drawn from its traces.
        guard case .opaque(let o) = shape.kind, o.label == "Ink" else { return XCTFail("read back as ink") }
        XCTAssertEqual(shape.frame.left, 100, accuracy: 0.1)
        XCTAssertEqual(shape.frame.width, 160, accuracy: 0.1)
        let read = try XCTUnwrap(DeckController.strokes(of: shape).first)
        XCTAssertEqual(read.width, ShowInkStroke.highlighterWidth, accuracy: 0.05)
        XCTAssertEqual(read.color.a, 0.5, accuracy: 0.01, "the highlighter stays half seen through")
    }

    func testEClearsTheSlideAndTheEraserTakesOneStroke() throws {
        let (ui, state, _) = try show()
        chord(ui, "p")
        ui.drag(from: Offset(100, 100), to: Offset(300, 100)); ui.pump()
        ui.drag(from: Offset(100, 300), to: Offset(300, 300)); ui.pump()
        XCTAssertEqual(state._ink[0]?.count, 2)
        chord(ui, "e")
        XCTAssertEqual(state._tool, .eraser)
        ui.tap(at: Offset(200, 101)); ui.pump()
        XCTAssertEqual(state._ink[0]?.count, 1, "the eraser takes the stroke it touches")
        XCTAssertEqual(state._ink[0]?.first?.points.first?.dy ?? 0, 300, accuracy: 0.5)
        XCTAssertEqual(state._at, 0)
        letter(ui, "e")
        XCTAssertTrue(state._ink[0]?.isEmpty ?? true, "E clears the slide's ink")
        XCTAssertFalse(state.hasInk)
    }

    func testTheLaserFollowsThePointerAndAClickStillGoesOn() throws {
        let (ui, state, _) = try show()
        chord(ui, "l")
        XCTAssertEqual(state._tool, .laser)
        state._pointLaser(Offset(120, 80), size: try XCTUnwrap(state._showRect).size)
        XCTAssertEqual(state._laser, Offset(120, 80))
        ui.tap(at: Offset(400, 300)); ui.pump()
        XCTAssertEqual(state._at, 1, "the laser points; a click still moves the show on")
        XCTAssertFalse(state.hasInk)
        chord(ui, "l")
        XCTAssertEqual(state._tool, .arrow, "the same chord puts the laser down")
        XCTAssertNil(state._laser)
    }

    func testAShowWithNoInkEndsWithoutAsking() throws {
        var ended = 0
        let (ui, state, _) = try show { ended += 1 }
        ui.press(.escape); ui.pump()
        XCTAssertFalse(state._askingInk)
        XCTAssertEqual(ended, 1)
    }

    /// In the presenter view the show is a pane, not the window: a click and a stroke are mapped through the pane.
    func testThePresenterPaneMapsClicksAndInkToTheSlide() throws {
        let deck = DeckController()
        _ = deck.addSlide(); _ = deck.addSlide()
        deck.select(0)
        let target = deck.addShape(.rect, frame: Rect.fromLTWH(400, 300, 40, 40))
        target.link = "action:ppaction://hlinkshowjump?jump=lastslide"
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlideShowView(deck: deck, images: SlideTextCache(), start: 0, presenter: true, onEnd: {}),
                                        title: "Test"), size: Size(1600, 900))
        let state = try XCTUnwrap(ui.state(SlideShowState.self))
        let pane = try XCTUnwrap(state._showRect)
        XCTAssertGreaterThan(pane.left, 0)
        let k = min(pane.width / deck.slideSize.width, pane.height / deck.slideSize.height)
        let left = pane.left + ((pane.width - (deck.slideSize.width * k).rounded()) / 2).rounded()
        let top = pane.top + ((pane.height - (deck.slideSize.height * k).rounded()) / 2).rounded()
        func onSlide(_ x: Double, _ y: Double) -> Offset { Offset(left + x * k, top + y * k) }
        chord(ui, "p")
        ui.drag(from: onSlide(100, 100), to: onSlide(200, 150)); ui.pump()
        let stroke = try XCTUnwrap(state._ink[0]?.first)
        XCTAssertEqual(stroke.points.first!.dx, 100, accuracy: 1)
        XCTAssertEqual(stroke.points.last!.dy, 150, accuracy: 1)
        chord(ui, "p")
        ui.tap(at: onSlide(420, 320)); ui.pump()
        XCTAssertEqual(state._at, 2, "the link under the click in the pane is followed; the click used to be mapped through the whole window")
    }
}
