import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// The Slides canvas by finger (iPad): one finger moves and draws, two fingers turn the selected shape,
/// pinch the view or pan it.
final class SlideTouchCanvasTests: XCTestCase {
    // An iPad: touch-first from the start, so handles have their finger reach before the first touch.
    override func setUp() { super.setUp(); SystemDisplay.update(DisplaySettings(touchFirst: true)) }
    override func tearDown() { SystemDisplay.resetForTesting(); super.tearDown() }

    private func canvas(_ deck: DeckController, onEdit: @escaping (SlideShape?) -> Void = { _ in }) throws -> (WidgetTester, SlideCanvasState) {
        // The canvas is rebuilt on every deck change, as the shell does (the view zoom is the deck's).
        let cache = SlideTextCache()
        let c = AnimatedBuilder(animation: deck, builder: { _, _ in
            SlideCanvas(deck: deck, cache: cache, active: nil, onEdit: onEdit,
                        onShortcut: { _, _ in false }, modifiers: { [] }, spellChecker: nil)
        })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: c, title: "Test"))
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        ui.pump()
        return (ui, try XCTUnwrap(ui.state(SlideCanvasState.self)))
    }

    /// Two touch pointers pressed at `from`, moved together in `steps` to `to`, then lifted (first finger first).
    /// Each finger hit-tests where it lands, as the shell's touch events do.
    private func twoFingers(_ ui: WidgetTester, from: (Offset, Offset), to: (Offset, Offset), steps: Int = 8) {
        let ids = [901, 902]
        var hits: [HitTestResult] = []
        func send(_ i: Int, _ e: PointerEvent) {
            LastPointerKind.note(e)
            for entry in hits[i].path { entry.target.handleEvent(e.transformed(entry.transform), entry: entry) }
        }
        let starts = [from.0, from.1], ends = [to.0, to.1]
        for i in 0 ..< 2 {
            let hit = HitTestResult()
            _ = ui.renderView.hitTest(hit, position: starts[i])
            hits.append(hit)
            send(i, PointerDownEvent(pointer: ids[i], kind: .touch, position: starts[i], buttons: kPrimaryButton))
        }
        var last = starts
        for k in 1 ... steps {
            let t = Double(k) / Double(steps)
            for i in 0 ..< 2 {
                let p = Offset(starts[i].dx + (ends[i].dx - starts[i].dx) * t, starts[i].dy + (ends[i].dy - starts[i].dy) * t)
                send(i, PointerMoveEvent(pointer: ids[i], kind: .touch, position: p, delta: p - last[i], buttons: kPrimaryButton))
                last[i] = p
            }
            ui.pump()
        }
        for i in 0 ..< 2 { send(i, PointerUpEvent(pointer: ids[i], kind: .touch, position: ends[i])) }
        ui.pump()
    }

    private func shape(_ deck: DeckController, _ r: Rect) -> SlideShape {
        let s = deck.addShape(.rect)
        s.frame = r
        deck.selectShapes([])
        return s
    }

    func testAFingerDragMovesAShape() throws {
        let deck = DeckController()
        let a = shape(deck, Rect.fromLTWH(100, 100, 150, 100))
        let (ui, state) = try canvas(deck)
        let origin = a.frame
        let p = state.screenPoint(a.frame.center)
        ui.drag(from: p, to: state.screenPoint(Offset(a.frame.center.dx + 60, a.frame.center.dy + 30)), kind: .touch)
        XCTAssertGreaterThan(a.frame.left, origin.left + 40)
        XCTAssertTrue(deck.isSelected(a))
    }

    func testAFingerDrawsTheShapePicked() throws {
        let deck = DeckController()
        let n = deck.currentSlide.shapes.count
        deck.beginInsert(.ellipse)
        let (ui, state) = try canvas(deck)
        ui.drag(from: state.screenPoint(Offset(100, 380)), to: state.screenPoint(Offset(340, 500)), steps: 6, kind: .touch)
        XCTAssertEqual(deck.currentSlide.shapes.count, n + 1)
        XCTAssertEqual(try XCTUnwrap(deck.currentSlide.shapes.last).frame.width, 240, accuracy: 7)
        XCTAssertNil(deck.pendingInsert)
    }

    func testPinchOnTheSlideZoomsAroundTheFingersAndSelectsNothing() throws {
        let deck = DeckController()
        let a = shape(deck, Rect.fromLTWH(300, 250, 150, 100))
        let (ui, state) = try canvas(deck)
        let fit = deck.viewFitScale
        XCTAssertGreaterThan(fit, 0)
        // Fingers either side of the shape, on the empty slide; spread to twice their distance.
        let c = state.screenPoint(Offset(375, 300))
        let l = state.screenPoint(Offset(250, 300)), r = state.screenPoint(Offset(500, 300))
        twoFingers(ui, from: (l, r), to: (Offset(2 * l.dx - c.dx, c.dy), Offset(2 * r.dx - c.dx, c.dy)))
        let scale = try XCTUnwrap(deck.viewScale, "a pinch leaves fit")
        XCTAssertEqual(scale / fit, 2, accuracy: 0.05)
        let after = state.screenPoint(Offset(375, 300))
        XCTAssertEqual(after.dx, c.dx, accuracy: 2, "the slide point between the fingers stays under them")
        XCTAssertEqual(after.dy, c.dy, accuracy: 2)
        XCTAssertFalse(deck.isSelected(a), "the first finger's marquee is dropped, not left selecting")
        XCTAssertEqual(a.frame.left, 300, accuracy: 0.01)
    }

    func testPinchingBackToNearFitSnapsToFit() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        let c = state.screenPoint(Offset(480, 270))
        twoFingers(ui, from: (Offset(c.dx - 60, c.dy), Offset(c.dx + 60, c.dy)),
                   to: (Offset(c.dx - 120, c.dy), Offset(c.dx + 120, c.dy)))
        XCTAssertNotNil(deck.viewScale)
        twoFingers(ui, from: (Offset(c.dx - 120, c.dy), Offset(c.dx + 120, c.dy)),
                   to: (Offset(c.dx - 61, c.dy), Offset(c.dx + 61, c.dy)))
        XCTAssertNil(deck.viewScale, "close to fit is fit")
        XCTAssertEqual(deck.viewPan, .zero)
    }

    func testTwoFingersTogetherPanAZoomedSlide() throws {
        let deck = DeckController()
        let (ui, state) = try canvas(deck)
        deck.setViewZoom(percent: 300)
        ui.pump()
        let q = Offset(480, 270)
        let before = state.screenPoint(q)
        twoFingers(ui, from: (Offset(before.dx - 50, before.dy), Offset(before.dx + 50, before.dy)),
                   to: (Offset(before.dx - 10, before.dy + 30), Offset(before.dx + 90, before.dy + 30)))
        let after = state.screenPoint(q)
        XCTAssertEqual(after.dx - before.dx, 40, accuracy: 2)
        XCTAssertEqual(after.dy - before.dy, 30, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(deck.viewScale), 300 * DeckController.pxPerPercent, accuracy: 0.01, "a pan does not zoom")
    }

    func testTwoFingersTurningTurnTheSelectedShapeAndLeaveTheView() throws {
        let deck = DeckController()
        let a = shape(deck, Rect.fromLTWH(300, 200, 200, 120))
        deck.selectShapes([a])
        let (ui, state) = try canvas(deck)
        let c = state.screenPoint(a.frame.center)
        let r = 60.0, t = 30.0 * Double.pi / 180
        twoFingers(ui, from: (Offset(c.dx - r, c.dy), Offset(c.dx + r, c.dy)),
                   to: (Offset(c.dx - r * cos(t), c.dy - r * sin(t)), Offset(c.dx + r * cos(t), c.dy + r * sin(t))))
        XCTAssertEqual(a.rotation, 30, accuracy: 1)
        XCTAssertNil(deck.viewScale, "a twist does not zoom")
        deck.undo()
        XCTAssertEqual(a.rotation, 0, accuracy: 0.01, "the twist is one undo step")
    }

    func testAFingerOnTheCornerHandleResizesTheShape() throws {
        let deck = DeckController()
        let a = shape(deck, Rect.fromLTWH(300, 200, 200, 120))
        deck.selectShapes([a])
        let (ui, state) = try canvas(deck)
        // The fingertip lands a little outside the drawn bottom-right handle, inside its 44 pt reach.
        let corner = state.screenPoint(Offset(500, 320))
        ui.drag(from: Offset(corner.dx + 12, corner.dy + 12), to: Offset(corner.dx + 72, corner.dy + 52), kind: .touch)
        XCTAssertEqual(a.frame.left, 300, accuracy: 0.01, "the opposite corner stays")
        XCTAssertGreaterThan(a.frame.width, 220)
        XCTAssertGreaterThan(a.frame.height, 130)
    }

    func testAFingerDrawsALine() throws {
        let deck = DeckController()
        let n = deck.currentSlide.shapes.count
        deck.beginInsert(.line)
        let (ui, state) = try canvas(deck)
        ui.drag(from: state.screenPoint(Offset(120, 420)), to: state.screenPoint(Offset(420, 480)), steps: 6, kind: .touch)
        XCTAssertEqual(deck.currentSlide.shapes.count, n + 1)
        let s = try XCTUnwrap(deck.currentSlide.shapes.last)
        XCTAssertEqual(s.preset, .line)
        XCTAssertEqual(abs(s.frame.width), 300, accuracy: 7)
    }

    func testTappingAPlaceholderByFingerStartsTyping() throws {
        let deck = DeckController()
        let ph = try XCTUnwrap(deck.currentSlide.shapes.first { $0.text != nil })
        var edited: SlideShape? = nil
        let (ui, state) = try canvas(deck) { edited = $0 }
        ui.tap(at: state.screenPoint(ph.frame.center), kind: .touch)
        XCTAssertTrue(edited === ph, "the keyboard comes up in the tapped placeholder")
    }
}
