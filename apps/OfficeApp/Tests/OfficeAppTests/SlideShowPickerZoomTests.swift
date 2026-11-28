import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The slide show's slide picker (every slide of the show; pick one to go there) and zoom (into part of a slide, pan it,
/// links followed where they show).
final class SlideShowPickerZoomTests: XCTestCase {
    private func show(slides: Int = 4, presenter: Bool = false, setup: (DeckController) -> Void = { _ in },
                      onEnd: @escaping () -> Void = {}) throws -> (WidgetTester, SlideShowState, DeckController) {
        let deck = DeckController()
        for _ in 1 ..< slides { _ = deck.addSlide() }
        deck.select(0)
        setup(deck)
        let size = presenter ? Size(1600, 900) : Size(deck.slideSize.width, deck.slideSize.height)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlideShowView(deck: deck, images: SlideTextCache(), start: 0, presenter: presenter, onEnd: onEnd),
                                        title: "Test"), size: size)
        return (ui, try XCTUnwrap(ui.state(SlideShowState.self)), deck)
    }

    private func key(_ ui: WidgetTester, _ c: Character) {
        let k = Int64(c.asciiValue!)
        for t in [KeyEventType.down, .up] {
            _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: t, physical: 0, logical: k, character: t == .down ? String(c) : nil, synthesized: false))
        }
        ui.pump()
    }

    func testGOpensThePickerAndTheArrowsAndEnterGoThere() throws {
        var ended = 0
        let (ui, state, _) = try show { ended += 1 }
        key(ui, "g")
        XCTAssertTrue(state._picking, "G opens the picker")
        XCTAssertTrue(ui.has(text: "All slides"))
        XCTAssertEqual(state._pickAt, 0, "it opens on the slide showing")
        ui.press(.right); ui.press(.right); ui.pump()
        XCTAssertEqual(state._pickAt, 2)
        XCTAssertEqual(state._at, 0, "the arrows choose in the picker; the show stays where it is")
        ui.press(.enter); ui.pump()
        XCTAssertEqual(state._at, 2, "Enter goes to the slide chosen")
        XCTAssertFalse(state._picking)
        key(ui, "g")
        XCTAssertEqual(state._pickAt, 2)
        ui.press(.escape); ui.pump()
        XCTAssertFalse(state._picking, "Esc closes the picker")
        XCTAssertEqual(ended, 0, "and does not end the show")
        XCTAssertEqual(state._at, 2)
    }

    func testAClickInThePickerGoesToThatSlide() throws {
        let (ui, state, _) = try show()
        key(ui, "g")
        ui.tap(text: "4"); ui.pump()
        XCTAssertEqual(state._at, 3)
        XCTAssertFalse(state._picking)
        XCTAssertFalse(ui.has(text: "All slides"))
    }

    func testThePresenterViewsSeeAllTakesTheKeysToo() throws {
        let (ui, state, _) = try show(presenter: true)
        key(ui, "g")
        XCTAssertTrue(state._seeAll, "G opens the presenter view's See all slides")
        ui.press(.right); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertEqual(state._at, 1)
        XCTAssertFalse(state._seeAll)
    }

    /// Zoomed twice on the middle, a click lands on the slide point under it in the zoomed view: a link there is followed,
    /// and a click with no link under it does not move the show on.
    func testZoomedLinksAreFollowedWhereTheyShowAndAClickDoesNotGoOn() throws {
        var ended = 0
        let (ui, state, deck) = try show(setup: { deck in
            let s = deck.slideSize
            let target = deck.addShape(.rect, frame: Rect.fromLTWH(s.width / 2 + 20, s.height / 2 + 10, 40, 40))
            target.link = "action:ppaction://hlinkshowjump?jump=lastslide"
        }, onEnd: { ended += 1 })
        let s = deck.slideSize
        key(ui, "+")
        XCTAssertEqual(state._zoom, 2)
        XCTAssertEqual(state._zoomCenter.dx, s.width / 2, accuracy: 0.01)
        // Unzoomed this point is 80 pt right of the middle, past the shape; at 2x it is 40 pt right, on it.
        ui.tap(at: Offset(s.width / 2 + 80, s.height / 2 + 120)); ui.pump()
        XCTAssertEqual(state._at, 0, "a click with no link under it, zoomed, stays")
        XCTAssertEqual(state._zoom, 2)
        ui.tap(at: Offset(s.width / 2 + 80, s.height / 2 + 50)); ui.pump()
        XCTAssertEqual(state._at, 3, "the link under the zoomed point is followed")
        XCTAssertEqual(state._zoom, 1, "another slide is seen whole")
        key(ui, "+"); key(ui, "+")
        XCTAssertEqual(state._zoom, 4)
        key(ui, "-")
        XCTAssertEqual(state._zoom, 2)
        ui.press(.escape); ui.pump()
        XCTAssertEqual(state._zoom, 1, "the first Esc lets go of the zoom")
        XCTAssertEqual(ended, 0)
        ui.press(.escape); ui.pump()
        XCTAssertEqual(ended, 1)
    }

    func testADragPansTheZoomedSlideAndStaysOnIt() throws {
        let (ui, state, deck) = try show()
        let s = deck.slideSize
        key(ui, "+")
        ui.drag(from: Offset(s.width / 2, s.height / 2), to: Offset(s.width / 2 - 100, s.height / 2)); ui.pump()
        XCTAssertEqual(state._zoomCenter.dx, s.width / 2 + 50, accuracy: 1, "dragging left by 100 px at 2x moves the view 50 pt right")
        XCTAssertEqual(state._at, 0, "a drag is no click")
        ui.drag(from: Offset(s.width / 2, s.height / 2), to: Offset(-2000, s.height / 2)); ui.pump()
        XCTAssertEqual(state._zoomCenter.dx, s.width * 3 / 4, accuracy: 0.01, "the view stops at the slide's edge")
        ui.press(.right); ui.pump()
        XCTAssertEqual(state._at, 1)
        XCTAssertEqual(state._zoom, 1)
    }

    func testZoomPressedZoomsOnThePointClicked() throws {
        let (ui, state, deck) = try show()
        let s = deck.slideSize
        state.pickZoom(); ui.pump()
        ui.tap(at: Offset(s.width * 0.7, s.height * 0.6)); ui.pump()
        XCTAssertEqual(state._zoom, 2)
        XCTAssertEqual(state._at, 0, "the click that zooms does not go on")
        XCTAssertEqual(state._zoomCenter.dx, s.width * 0.7, accuracy: 0.5)
        XCTAssertEqual(state._zoomCenter.dy, s.height * 0.6, accuracy: 0.5)
        XCTAssertFalse(state._zoomPicking)
    }

    /// Pen strokes drawn while zoomed land on the slide point under the pointer.
    func testInkDrawnWhileZoomedLandsUnderThePointer() throws {
        let (ui, state, deck) = try show()
        let s = deck.slideSize
        key(ui, "+")
        state.setTool(.pen); ui.pump()
        ui.drag(from: Offset(s.width / 2, s.height / 2), to: Offset(s.width / 2 + 100, s.height / 2)); ui.pump()
        let stroke = try XCTUnwrap(state._ink[0]?.first)
        XCTAssertEqual(stroke.points.first!.dx, s.width / 2, accuracy: 0.5)
        XCTAssertEqual(stroke.points.last!.dx, s.width / 2 + 50, accuracy: 0.5)
    }
}
