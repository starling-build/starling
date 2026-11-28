import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// S-CH-1: Chart Design > Format Chart opens the chart's Format pane, which fits the window and edits the chart.
final class FormatChartPaneTests: XCTestCase {
    func testThePaneOpensFitsAndEditsTheSelectedChart() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1440, 932))
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)?.session)
        let deck = try XCTUnwrap(session.deck)
        let shape = deck.addChart(.bar)
        ui.pump()
        XCTAssertFalse(ui.has(id: "fmtchart.element"))
        session.onChartFormat?()
        ui.pump()
        XCTAssertTrue(ui.has(id: "fmtchart.element"))
        XCTAssertEqual(ui.overflowingFlexes(), 0)

        // Series 1 is picked first: untick Automatic and it takes the colour it is drawn in.
        let shown = try XCTUnwrap(shape.chart).color(series: 0, accents: deck.theme.accents)
        XCTAssertTrue(ui.tap(id: "fmtchart.fill.auto"))
        XCTAssertEqual(deck.selectedChart?.chart?.series[0].color, shown)
        // Give it a border, then take it off again.
        XCTAssertTrue(ui.tap(id: "fmtchart.border.none"))
        XCTAssertNotNil(deck.selectedChart?.chart?.series[0].outline)
        XCTAssertTrue(ui.tap(id: "fmtchart.border.none"))
        XCTAssertNil(deck.selectedChart?.chart?.series[0].outline)
        XCTAssertEqual(ui.overflowingFlexes(), 0)

        // Deselecting the chart closes the pane.
        deck.selectShapes([])
        ui.pump()
        XCTAssertFalse(ui.has(id: "fmtchart.element"))
    }

    func testElementsFollowTheChartKind() {
        XCTAssertEqual(ChartFormat.elements(.sample(.bar)).suffix(2).map(\.1), ["Horizontal (Value) Axis", "Vertical (Category) Axis"])
        XCTAssertEqual(ChartFormat.elements(.sample(.column)).suffix(2).map(\.1), ["Vertical (Value) Axis", "Horizontal (Category) Axis"])
        XCTAssertTrue(ChartFormat.elements(.sample(.pie)).isEmpty)
    }
}
