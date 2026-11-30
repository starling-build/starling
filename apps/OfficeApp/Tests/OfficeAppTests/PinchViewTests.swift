import XCTest
@testable import OfficeApp
@testable import OfficeText

/// Pinching a Writer page on a touch screen: the point between the fingers stays between them, and a page zoomed wider than the
/// window pans sideways (the ruler with it).
final class PinchViewTests: XCTestCase {
    func testTheContentPointUnderTheFingersStaysThereWhenTheZoomDoubles() {
        let start = 24.0, mid = 300.0, scroll = 500.0
        let under = PinchView.canvas(mid: mid, start: start, scroll: scroll)
        let after = PinchView.zoomed(scroll: scroll, ratio: 2, mid: mid, start: start)
        // The point under the fingers is now twice as far into the (doubled) content, and still under `mid`.
        XCTAssertEqual(PinchView.canvas(mid: mid, start: start, scroll: after), under * 2, accuracy: 1e-9)
    }

    func testNoZoomChangeIsNoScrollChange() {
        XCTAssertEqual(PinchView.zoomed(scroll: 123, ratio: 1, mid: 400, start: 24), 123, accuracy: 1e-9)
    }

    func testZoomingOutAboutTheTopLeavesTheTopAlone() {
        // The fingers on the first line (content y 0 at the padding): zooming out keeps it at the same place.
        let scroll = PinchView.zoomed(scroll: 0, ratio: 0.5, mid: 24, start: 24)
        XCTAssertEqual(scroll, 0, accuracy: 1e-9)
    }

    func testAPageNarrowerThanTheWindowDoesNotPan() {
        XCTAssertEqual(PinchView.range(extent: 800, gutter: 24, viewport: 1000), 0)
    }

    func testAPageWiderThanTheWindowPansByTheExcessAndItsGutters() {
        XCTAssertEqual(PinchView.range(extent: 2400, gutter: 24, viewport: 1000), 1448)
        XCTAssertEqual(PinchView.clamped(-30, range: 1448), 0)
        XCTAssertEqual(PinchView.clamped(5000, range: 1448), 1448)
        XCTAssertEqual(PinchView.clamped(300, range: 0), 0)
    }

    func testTheRulerMovesWithThePagesScrolledSideways() {
        let setup = PageSetup.letter
        let still = RulerGeometry(setup: setup, px: 4, pad: 24, width: 1000)
        let panned = RulerGeometry(setup: setup, px: 4, pad: 24, width: 1000, scrollX: 150)
        XCTAssertEqual(panned.originX, still.originX - 150, accuracy: 1e-9)
        XCTAssertEqual(panned.x(0), still.x(0) - 150, accuracy: 1e-9)
        // A marker's pixel is read back as the same points however far the page is scrolled.
        XCTAssertEqual(panned.points(panned.x(36)), 36, accuracy: 1e-9)
    }
}
