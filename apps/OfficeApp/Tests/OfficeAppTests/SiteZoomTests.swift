import XCTest
@testable import OfficeApp

final class SiteZoomTests: XCTestCase {
    func testStepsGoUpAndDownAndStopAtTheEnds() {
        XCTAssertEqual(SiteZoom.zoomedIn(from: 1.0), 1.25)
        XCTAssertEqual(SiteZoom.zoomedIn(from: 1.1), 1.25)
        XCTAssertEqual(SiteZoom.zoomedIn(from: 3.0), 3.0)
        XCTAssertEqual(SiteZoom.zoomedOut(from: 1.0), 0.75)
        XCTAssertEqual(SiteZoom.zoomedOut(from: 1.1), 1.0)
        XCTAssertEqual(SiteZoom.zoomedOut(from: 0.5), 0.5)
    }

    func testFitModesUseTheRoom() {
        let page = (width: 816.0, height: 1056.0)
        XCTAssertEqual(SiteZoom.fitWidth.scale(room: (width: 1224, height: 700), page: page), 1.5, accuracy: 0.001)
        // Fit page is limited by the height here.
        XCTAssertEqual(SiteZoom.fitPage.scale(room: (width: 1224, height: 528), page: page), 0.5, accuracy: 0.001)
        XCTAssertEqual(SiteZoom.percent(1.25).scale(room: (width: 10, height: 10), page: page), 1.25)
        // Never beyond the range.
        XCTAssertEqual(SiteZoom.fitWidth.scale(room: (width: 9000, height: 700), page: page), 3.0)
    }

    func testPinchAndWheelAreClamped() {
        XCTAssertEqual(SiteZoom.pinched(from: 1.0, by: 1.5), 1.5, accuracy: 0.001)
        XCTAssertEqual(SiteZoom.pinched(from: 2.5, by: 2.0), 3.0)
        XCTAssertEqual(SiteZoom.pinched(from: 0.6, by: 0.5), 0.5)
        XCTAssertGreaterThan(SiteZoom.wheeled(from: 1.0, deltaY: -100), 1.0)   // wheel up zooms in
        XCTAssertLessThan(SiteZoom.wheeled(from: 1.0, deltaY: 100), 1.0)
        XCTAssertEqual(SiteZoom.wheeled(from: 3.0, deltaY: -500), 3.0)
    }

    func testLabel() {
        XCTAssertEqual(SiteZoom.label(1.25), "125%")
        XCTAssertEqual(SiteZoom.label(0.5), "50%")
    }

    func testPostListIsNewestFirstAndKeepsSiteOrderForTies() {
        let manifest = SiteManifest(title: "T", base: "/", home: "a", pages: [
            SiteNode(slug: "a", title: "A", children: [SiteNode(slug: "c", title: "C", date: "2026-11-01")], date: "2026-10-01"),
            SiteNode(slug: "b", title: "B", date: "2026-12-02"),
            SiteNode(slug: "d", title: "D"),
            SiteNode(slug: "e", title: "E", date: "2026-11-01"),
        ])
        XCTAssertEqual(manifest.postsNewestFirst().map(\.slug), ["b", "c", "e", "a", "d"])
    }

    func testComputedDatesAreWrittenIntoTheManifestWithoutOverridingOwnDates() {
        let manifest = SiteManifest(title: "T", base: "/", home: "a", pages: [
            SiteNode(slug: "a", title: "A", children: [SiteNode(slug: "c", title: "C")]),
            SiteNode(slug: "b", title: "B", date: "2020-01-01"),
        ])
        let out = manifest.withDates(["a": "2026-01-01", "b": "2026-02-02", "c": "2026-03-03"])
        XCTAssertEqual(out.node("a")?.date, "2026-01-01")
        XCTAssertEqual(out.node("c")?.date, "2026-03-03")
        XCTAssertEqual(out.node("b")?.date, "2020-01-01")
    }
}
