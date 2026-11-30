// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// A floating picture turns under two fingers (iPad), as a Slides shape does: past a few degrees of twist the picture
/// follows the fingers, one undo step; a pinch that only wobbles does not turn it.
final class PictureTwistTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    override func setUp() { super.setUp(); SystemDisplay.update(DisplaySettings(touchFirst: true)) }
    override func tearDown() { SystemDisplay.resetForTesting(); super.tearDown() }

    private func editor(floating: Bool = true) throws -> (WidgetTester, RichDocumentController, Rect) {
        var image = ImageAttachment(data: png, width: 120, height: 80)
        if floating {
            var f = ImageFloat()
            f.x = 100; f.y = 60; f.horizontalFrom = "page"; f.verticalFrom = "page"
            image.float = f
        }
        let c = RichDocumentController(document: RichDocument(paragraphs: [
            RichParagraph(text: "one two three four five six"), RichParagraph(image: image), RichParagraph(text: "seven eight")]))
        var rect: Rect?
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SizedBox(width: 1200, height: 800, child: RichEditable(
            controller: c, onBoxRect: { rect = $0 })), title: "T"), size: Size(1280, 900))
        c.selectImage(at: 1)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        let r = try XCTUnwrap(rect)
        let topLeft = box.localToGlobal(Offset(r.left, r.top))
        return (ui, c, Rect.fromLTWH(topLeft.dx, topLeft.dy, r.width, r.height))
    }

    /// Two touch fingers a `gap` apart about `centre`, turned together by `degrees` in `steps`, then lifted.
    private func twist(_ ui: WidgetTester, about centre: Offset, gap: Double = 160, degrees: Double, steps: Int = 10) {
        let ids = [951, 952]
        var hits: [HitTestResult] = []
        func send(_ i: Int, _ e: PointerEvent) {
            LastPointerKind.note(e)
            for entry in hits[i].path { entry.target.handleEvent(e.transformed(entry.transform), entry: entry) }
        }
        func at(_ i: Int, _ deg: Double) -> Offset {
            let a = deg * Double.pi / 180, sign = i == 0 ? -1.0 : 1.0
            return Offset(centre.dx + sign * gap / 2 * cos(a), centre.dy + sign * gap / 2 * sin(a))
        }
        for i in 0 ..< 2 {
            let hit = HitTestResult()
            _ = ui.renderView.hitTest(hit, position: at(i, 0))
            hits.append(hit)
            send(i, PointerDownEvent(pointer: ids[i], kind: .touch, position: at(i, 0), buttons: kPrimaryButton))
        }
        var last = [at(0, 0), at(1, 0)]
        for k in 1 ... steps {
            for i in 0 ..< 2 {
                let p = at(i, degrees * Double(k) / Double(steps))
                send(i, PointerMoveEvent(pointer: ids[i], kind: .touch, position: p, delta: p - last[i], buttons: kPrimaryButton))
                last[i] = p
            }
            ui.pump()
        }
        for i in 0 ..< 2 { send(i, PointerUpEvent(pointer: ids[i], kind: .touch, position: last[i])) }
        ui.pump()
    }

    func testTwoFingersTurnAFloatingPicture() throws {
        let (ui, c, r) = try editor()
        defer { ui.dispose() }
        XCTAssertEqual(c.objectRotation(at: 1), 0)
        twist(ui, about: r.center, degrees: 40)
        XCTAssertEqual(c.objectRotation(at: 1), 40, accuracy: 1.5, "it turned with the fingers")
        XCTAssertEqual(c.selectedImageIndex, 1, "and stays selected")
    }

    func testTurningTheOtherWayTurnsItBack() throws {
        let (ui, c, r) = try editor()
        defer { ui.dispose() }
        twist(ui, about: r.center, degrees: -30)
        XCTAssertEqual(c.objectRotation(at: 1), 330, accuracy: 1.5, "anticlockwise is 360 less")
    }

    func testATurnIsOneUndoStep() throws {
        let (ui, c, r) = try editor()
        defer { ui.dispose() }
        twist(ui, about: r.center, degrees: 50)
        XCTAssertEqual(c.objectRotation(at: 1), 50, accuracy: 1.5)
        c.undo()
        XCTAssertEqual(c.objectRotation(at: 1), 0, accuracy: 0.001, "one undo puts it back")
    }

    func testAWobbleUnderTheThresholdDoesNotTurnIt() throws {
        let (ui, c, r) = try editor()
        defer { ui.dispose() }
        twist(ui, about: r.center, degrees: 4)
        XCTAssertEqual(c.objectRotation(at: 1), 0, "four degrees is a pinch that wobbled, not a twist")
    }

    func testAPictureInLineWithTheTextDoesNotTurnByFingers() throws {
        let (ui, c, r) = try editor(floating: false)
        defer { ui.dispose() }
        twist(ui, about: r.center, degrees: 40)
        XCTAssertEqual(c.objectRotation(at: 1), 0, "an object in a line turns by quarters, from the ribbon")
    }
}
