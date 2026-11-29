import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// A finger in the slide show (iPad): a tap and a swipe to the left go on, a swipe to the right goes back, and a hold raises
/// Back / End Show / Next, because a finger has no Escape, no right button and no arrow keys. A mouse keeps its own ways.
final class SlideShowTouchTests: XCTestCase {
    private func show(slides: Int = 4, onEnd: @escaping () -> Void = {}) throws -> (WidgetTester, SlideShowState) {
        let deck = DeckController()
        for _ in 1 ..< slides { _ = deck.addSlide() }
        deck.select(0)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlideShowView(deck: deck, images: SlideTextCache(), start: 0, onEnd: onEnd), title: "Test"),
                              size: Size(deck.slideSize.width, deck.slideSize.height))
        return (ui, try XCTUnwrap(ui.state(SlideShowState.self)))
    }

    func testTheStepAFingerTakesFollowsItsTravel() {
        let o = Offset(300, 200)
        XCTAssertEqual(SlideShowState.touchStep(from: o, to: o), .tap)
        XCTAssertEqual(SlideShowState.touchStep(from: o, to: Offset(305, 204)), .tap, "a finger drifts a little in a tap")
        XCTAssertEqual(SlideShowState.touchStep(from: o, to: Offset(200, 210)), .next, "a swipe to the left goes on")
        XCTAssertEqual(SlideShowState.touchStep(from: o, to: Offset(400, 190)), .previous, "a swipe to the right goes back")
        XCTAssertEqual(SlideShowState.touchStep(from: o, to: Offset(310, 340)), .none, "a drag downwards is neither")
        XCTAssertEqual(SlideShowState.touchStep(from: o, to: Offset(330, 200)), .none, "a short drag is neither")
    }

    func testATapGoesOnAndSwipesGoBothWays() throws {
        let (ui, state) = try show()
        ui.tap(at: Offset(50, 50), kind: .touch)
        XCTAssertEqual(state._at, 1, "a tap goes on")
        ui.drag(from: Offset(400, 300), to: Offset(150, 300), kind: .touch)
        XCTAssertEqual(state._at, 2, "a swipe to the left goes on")
        ui.drag(from: Offset(150, 300), to: Offset(400, 300), kind: .touch)
        XCTAssertEqual(state._at, 1, "a swipe to the right goes back; it used to go on, as the press alone decided")
        ui.drag(from: Offset(150, 300), to: Offset(400, 300), kind: .touch)
        XCTAssertEqual(state._at, 0)
    }

    func testAHoldRaisesTheControlsAndEndShowEndsTheShow() throws {
        var ended = false
        let (ui, state) = try show { ended = true }
        ui.tap(at: Offset(50, 50), kind: .touch)
        XCTAssertEqual(state._at, 1)
        XCTAssertFalse(state._controlsShown)
        ui.drag(from: Offset(50, 50), to: Offset(50, 50), steps: 0, kind: .touch, whileHeld: {
            RunLoop.current.run(until: Date().addingTimeInterval(TouchMenuTrigger.holdDelay + 0.3))
        })
        XCTAssertTrue(state._controlsShown, "a finger held still raises the controls")
        XCTAssertEqual(state._at, 1, "lifting the finger that raised them does not also go on")
        XCTAssertTrue(ui.has(text: "End Show"))
        ui.tap(text: "Back"); ui.pump()
        XCTAssertEqual(state._at, 0, "Back goes back one slide")
        XCTAssertTrue(state._controlsShown)
        ui.tap(text: "Next"); ui.pump()
        XCTAssertEqual(state._at, 1)
        ui.tap(text: "End Show"); ui.pump()
        XCTAssertTrue(ended, "End Show leaves the show without a keyboard")
    }

    func testATouchAwayFromTheControlsPutsThemAwayWithoutGoingOn() throws {
        let (ui, state) = try show()
        ui.drag(from: Offset(50, 50), to: Offset(50, 50), steps: 0, kind: .touch, whileHeld: {
            RunLoop.current.run(until: Date().addingTimeInterval(TouchMenuTrigger.holdDelay + 0.3))
        })
        XCTAssertTrue(state._controlsShown)
        ui.tap(at: Offset(50, 50), kind: .touch)
        XCTAssertFalse(state._controlsShown)
        XCTAssertEqual(state._at, 0, "the touch that puts them away is not a step")
        ui.tap(at: Offset(50, 50), kind: .touch)
        XCTAssertEqual(state._at, 1, "and the next one is")
    }

    func testAMouseKeepsItsWays() throws {
        let (ui, state) = try show()
        ui.tap(at: Offset(50, 50), kind: .mouse)
        XCTAssertEqual(state._at, 1, "a click goes on at the press")
        ui.tap(at: Offset(50, 50), buttons: kSecondaryMouseButton, kind: .mouse)
        XCTAssertEqual(state._at, 0, "a right click goes back")
        XCTAssertFalse(state._controlsShown)
    }

    private func strokes(_ state: SlideShowState) -> Int { state._ink.values.reduce(0) { $0 + $1.count } }

    /// Every target the bar and the corner button offer a finger, by key, with its size.
    private func targets(_ ui: WidgetTester) -> [(String, Size)] {
        ui.elements().compactMap { e in
            guard let id = (e.widget.key as? ValueKey<String>)?.value,
                  id.hasPrefix("show-bar-") || id.hasPrefix("show-pen-") || id == "show-controls",
                  let box = e.findRenderObject() as? RenderBox, box.hasSize else { return nil }
            return (id, box.size)
        }
    }

    /// iPad: with the pen in hand a hold draws a dot and only a second finger raised the controls, so nothing on screen
    /// told a finger how to put the pen down or end the show. A button in the corner now does, and names the tool in hand.
    func testWithThePenInHandAFingerHasAButtonToPutItDownAndEndTheShow() throws {
        var ended = false
        let (ui, state) = try show { ended = true }
        ui.tap(at: Offset(50, 50), kind: .touch)
        XCTAssertEqual(state._at, 1)
        let handle = try XCTUnwrap(ui.centre(id: "show-controls"), "a finger on the show leaves a button in the corner")
        state.setTool(.pen); ui.pump()
        XCTAssertTrue(ui.has(text: "\u{2022}\u{2022}\u{2022}  Pen"), "the button names the tool in hand")
        ui.drag(from: Offset(300, 200), to: Offset(400, 260), kind: .touch)
        XCTAssertEqual(strokes(state), 1, "one finger draws")
        ui.tap(at: handle, kind: .touch); ui.pump()
        XCTAssertTrue(state._controlsShown, "the button raises the controls with the pen in hand")
        XCTAssertEqual(strokes(state), 1, "and draws nothing")
        ui.tap(at: try XCTUnwrap(ui.centre(id: "show-bar-Pen")), kind: .touch); ui.pump()
        XCTAssertEqual(state._tool, .arrow, "Pen pressed again puts the pen down")
        ui.tap(at: try XCTUnwrap(ui.centre(id: "show-bar-End Show")), kind: .touch); ui.pump()
        XCTAssertTrue(state._askingInk || ended, "End Show is a finger's way out (with ink drawn, it first asks whether to keep it)")
    }

    func testTheButtonPutsTheControlsAwayAgainAndAMouseOnlyShowNeverShowsIt() throws {
        let (ui, state) = try show()
        ui.tap(at: Offset(50, 50), kind: .mouse)
        XCTAssertFalse(ui.has(id: "show-controls"), "a show driven by a mouse keeps a clean screen")
        ui.tap(at: Offset(50, 50), kind: .touch)
        let handle = try XCTUnwrap(ui.centre(id: "show-controls"))
        ui.tap(at: handle, kind: .touch); ui.pump()
        XCTAssertTrue(state._controlsShown)
        let at = state._at
        ui.tap(at: handle, kind: .touch); ui.pump()
        XCTAssertFalse(state._controlsShown, "pressed again it puts them away")
        XCTAssertEqual(state._at, at, "and the press is not a step")
    }

    /// Apple's smallest target for a finger is 44 points: the pen colours were 24-point dots.
    func testEveryTargetOnTheBarIsAtLeast44Points() throws {
        let (ui, state) = try show()
        ui.tap(at: Offset(50, 50), kind: .touch)
        state.setTool(.pen); ui.pump()
        ui.drag(from: Offset(300, 200), to: Offset(400, 260), kind: .touch)
        ui.tap(at: try XCTUnwrap(ui.centre(id: "show-controls")), kind: .touch); ui.pump()
        let found = targets(ui)
        for id in ["show-controls", "show-bar-Back", "show-bar-End Show", "show-bar-Next", "show-bar-All Slides", "show-bar-Zoom", "show-bar-Laser",
                   "show-bar-Pen", "show-bar-Highlighter", "show-bar-Eraser", "show-bar-Erase All on Slide",
                   "show-pen-Red", "show-pen-Blue", "show-pen-Green", "show-pen-Black"] {
            let size = try XCTUnwrap(found.first { $0.0 == id }?.1, "\(id) is on screen")
            XCTAssertGreaterThanOrEqual(size.width, 44, "\(id) \(size)")
            XCTAssertGreaterThanOrEqual(size.height, 44, id)
        }
        // A finger 18 points off the blue dot's centre (outside the dot, inside the target) still picks blue.
        let blue = try XCTUnwrap(ui.centre(id: "show-pen-Blue"))
        ui.tap(at: Offset(blue.dx, blue.dy - 18), kind: .touch); ui.pump()
        XCTAssertEqual(state._penColor, ShowInkStroke.penColors[1].color)
    }

    /// iPad check of #3560: a hardware keyboard's G, arrows and Esc never reached the show, because on iOS keys arrive
    /// only through a responder the host must claim and nothing claimed it when the show started. The show now asks.
    func testTheShowClaimsTheHardwareKeyboardWhenItStartsAndOnATouch() throws {
        var claims = 0
        let saved = SoftKeyboard.handler
        SoftKeyboard.handler = SoftKeyboard.Handler(show: {}, hide: {}, isVisible: { false }, claimHardwareKeys: { claims += 1 })
        defer { SoftKeyboard.handler = saved }
        let (ui, _) = try show()
        XCTAssertGreaterThanOrEqual(claims, 1, "starting the show claims the keys")
        let before = claims
        ui.tap(at: Offset(50, 50), kind: .touch)
        XCTAssertGreaterThan(claims, before, "and a touch on it claims them again (a text box's keyboard may have taken them)")
    }

    /// With a tool in hand the bar stays up: it is how the tool is changed, and a bar that went away under a late tap
    /// turned that tap into a step. With the arrow it still goes after a while.
    func testTheBarStaysUpWhileAToolIsInHand() throws {
        let saved = SlideShowState.controlsHideDelay
        SlideShowState.controlsHideDelay = 0.2
        defer { SlideShowState.controlsHideDelay = saved }
        let (ui, state) = try show()
        ui.tap(at: Offset(50, 50), kind: .touch)
        ui.tap(at: try XCTUnwrap(ui.centre(id: "show-controls")), kind: .touch); ui.pump()
        ui.tap(at: try XCTUnwrap(ui.centre(id: "show-bar-Pen")), kind: .touch); ui.pump()
        XCTAssertEqual(state._tool, .pen)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5)); ui.pump()
        XCTAssertTrue(state._controlsShown, "the pen in hand keeps the bar up")
        ui.tap(at: try XCTUnwrap(ui.centre(id: "show-bar-Pen")), kind: .touch); ui.pump()
        XCTAssertEqual(state._tool, .arrow)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5)); ui.pump()
        XCTAssertFalse(state._controlsShown, "with the arrow the bar goes after a while")
    }
}
