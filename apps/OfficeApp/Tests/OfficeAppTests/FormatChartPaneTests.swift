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
        XCTAssertFalse(ChartFormat.elements(.sample(.pie)).contains { $0.0 >= 0 || $0.0 == ChartFormat.valueAxis }, "a pie has no series or axes to format")
    }

    /// The S-CH-1 lab deck for PowerPoint (CHART_LAB_OUT=<path>.pptx): slides 1-4 hold charts saved once, read back and
    /// edited (each saved through its own chart part); slide 5's chart is added after the reload and written new.
    func testWriteChartEditsLab() throws {
        guard let out = ProcessInfo.processInfo.environment["CHART_LAB_OUT"] else { throw XCTSkip("no CHART_LAB_OUT") }
        let first = DeckController()
        _ = first.addSlide(.blank)
        let types: [ChartType] = [.bar, .bar, .column, .column]
        for (k, t) in types.enumerated() {
            if k > 0 { _ = first.addSlide(.blank) }
            _ = first.addChart(t)
        }
        while first.slides.count > types.count { first.deleteSlide(0) }
        let (state, theme, package) = try Pptx.read(try Pptx.write(first))
        let d = DeckController()
        d.load(state, theme: theme, package: package)
        XCTAssertEqual(d.slides.count, 4)
        func chart(_ k: Int) throws -> SlideShape { try XCTUnwrap(d.slides[k].shapes.first { $0.chart != nil }) }
        func edit(_ k: Int, _ change: (inout Chart) -> Void) throws {
            let s = try chart(k)
            var c = try XCTUnwrap(s.chart)
            change(&c)
            d.setChart(s, c)
        }
        typealias E = ChartElements
        try edit(0) { c in
            ChartFormat.setFill(&c, 0, Color(0xFFC0_0000))
            ChartFormat.setBorder(&c, 1, Color(0xFF00_0000), width: 2)
            c.valueMin = 0; c.valueMax = 6; c.valueStep = 1.5; c.valueReversed = true
        }
        try edit(1) { c in
            c.categoryReversed = true
            E.setLegend(&c, "b")
            E.setAxisTitle(&c, .horizontal, true); E.setAxisTitle(&c, .vertical, true)
            E.setLabels(&c, shown: true, at: "inEnd")
            E.setGrid(&c, lines: .horizontal, true)
            for (e, pt) in [(ChartFormat.chartArea, 14.0), (ChartFormat.chartTitle, 28), (ChartFormat.legend, 9),
                            (ChartFormat.valueAxis, 16), (ChartFormat.categoryAxis, 8)] { ChartFormat.setSize(&c, e, pt) }
        }
        try edit(2) { c in c = E.switched(c) }
        try edit(3) { c in c = E.moved(E.removed(c, 1), 1, by: -1) }
        d.select(d.slides.count - 1)
        _ = d.addSlide(.blank)
        let fresh = d.addChart(.column)
        var c = try XCTUnwrap(fresh.chart)
        ChartFormat.setFill(&c, 1, Color(0xFF00_B050))
        ChartFormat.setBorder(&c, 0, Color(0xFF00_20C0), width: 3)
        c.valueMax = 8; c.valueStep = 2; c.categoryReversed = true
        ChartFormat.setSize(&c, ChartFormat.legend, 20); ChartFormat.setSize(&c, ChartFormat.categoryAxis, 16)
        d.setChart(fresh, c)
        for t in [ChartType.line, .area] {
            _ = d.addSlide(.blank)
            let s = d.addChart(t)
            var g = try XCTUnwrap(s.chart)
            E.setGrid(&g, lines: .vertical, true)
            d.setChart(s, g)
        }
        let labels = [
            "1 kept bar: Series 1 fill red C00000; Series 2 black 2 pt border; value axis 0 to 6, major unit 1.5, values in reverse order",
            "2 kept bar: categories in reverse order; legend at bottom; both axis titles; data labels Inside End; horizontal gridlines (category, Primary Major Horizontal); text sizes: chart 14, title 28, legend 9, value axis labels 16, category axis labels 8",
            "3 kept column: Switch Row/Column (categories are now Series 1-3, four series Category 1-4)",
            "4 kept column: Select Data: Series 2 removed, then Series 3 moved up (order: Series 3, Series 1; colours kept)",
            "5 new column: Series 2 fill green 00B050; Series 1 blue 0020C0 3 pt border; value axis max 8, major unit 2; legend 20 pt, category axis labels 16 pt; categories in reverse order (Category 4 at the left)",
            "6 new line: vertical gridlines (category, Primary Major Vertical) added",
            "7 new area: vertical gridlines (category, Primary Major Vertical) added",
        ]
        for (k, t) in labels.enumerated() {
            d.select(k)
            d.addTextBox(text: t, at: Rect.fromLTWH(40, 10, d.slideSize.width - 80, 50))
        }
        let data = try Pptx.write(d)
        try data.write(to: URL(fileURLWithPath: out))
        // Five charts, each in a part of its own: the new one must not take the name a kept one holds.
        let (back, _, pkg) = try Pptx.read(data)
        // Every series says how its outline looks, including the ones Switch Row/Column adds (PowerPoint draws a
        // series with no a:ln in a black line).
        for (name, bytes) in pkg.parts where name.hasPrefix("ppt/charts/") && name.hasSuffix(".xml") {
            let xml = String(decoding: bytes, as: UTF8.self)
            let sers = xml.components(separatedBy: "<c:ser>").dropFirst()
            XCTAssertFalse(sers.isEmpty, name)
            for ser in sers { XCTAssertTrue(ser.components(separatedBy: "</c:ser>")[0].containsSubstring("<a:ln"), name) }
        }
        XCTAssertEqual(back.slides.map { $0.shapes.compactMap(\.chart).map(\.type) }, [[.bar], [.bar], [.column], [.column], [.column], [.line], [.area]])
        XCTAssertTrue(back.slides[5...].allSatisfy { $0.shapes.compactMap(\.chart).first?.categoryGrid == true })
        XCTAssertEqual(back.slides[4].shapes.compactMap(\.chart).first?.series[1].color, Color(0xFF00_B050))
        let sized = try XCTUnwrap(back.slides[1].shapes.compactMap(\.chart).first)
        XCTAssertEqual([sized.textSize, sized.titleSize, sized.legendSize, sized.valueLabelSize, sized.categoryLabelSize], [14, 28, 9, 16, 8])
        let fresh5 = try XCTUnwrap(back.slides[4].shapes.compactMap(\.chart).first)
        XCTAssertEqual([fresh5.legendSize, fresh5.categoryLabelSize], [20, 16])
    }

    /// The hidden-series lab deck for PowerPoint (HIDE_LAB_OUT=<path>.pptx): Select Data's unticked boxes on kept and new
    /// charts, one of them hidden, saved, reloaded and shown again.
    func testWriteHiddenSeriesLab() throws {
        guard let out = ProcessInfo.processInfo.environment["HIDE_LAB_OUT"] else { throw XCTSkip("no HIDE_LAB_OUT") }
        let first = DeckController()
        _ = first.addSlide(.blank)
        _ = first.addChart(.column)
        _ = first.addSlide(.blank)
        _ = first.addChart(.line)
        while first.slides.count > 2 { first.deleteSlide(0) }
        func reload(_ deck: DeckController) throws -> DeckController {
            let (state, theme, package) = try Pptx.read(try Pptx.write(deck))
            let d = DeckController()
            d.load(state, theme: theme, package: package)
            return d
        }
        var d = try reload(first)
        func edit(_ k: Int, _ change: (inout Chart) -> Void) throws {
            let s = try XCTUnwrap(d.slides[k].shapes.first { $0.chart != nil })
            var c = try XCTUnwrap(s.chart)
            change(&c)
            d.setChart(s, c)
        }
        typealias E = ChartElements
        try edit(0) { c in c = E.hidden(c, 1) }
        try edit(1) { c in c = E.hidden(E.hidden(c, 0), 1) }
        d = try reload(d)
        XCTAssertEqual(d.slides[1].shapes.compactMap(\.chart).first?.filtered.map(\.series.name), ["Series 1", "Series 3"])
        try edit(1) { c in c = E.shown(c, 1) }
        d.select(1)
        _ = d.addSlide(.blank)
        let fresh = d.addChart(.column)
        var c = try XCTUnwrap(fresh.chart)
        c = E.hidden(c, 2)
        d.setChart(fresh, c)
        let labels = [
            "1 kept column: Series 2 hidden (Select Data: Series 2 unticked; Series 1 and 3 drawn in their own colours)",
            "2 kept line: Series 1 and 3 hidden, saved, reopened, Series 3 shown again (drawn: Series 2, Series 3; Series 1 unticked)",
            "3 new column: Series 3 hidden (drawn: Series 1, Series 2)",
        ]
        for (k, t) in labels.enumerated() {
            d.select(k)
            d.addTextBox(text: t, at: Rect.fromLTWH(40, 10, d.slideSize.width - 80, 50))
        }
        let data = try Pptx.write(d)
        try data.write(to: URL(fileURLWithPath: out))
        let (back, _, _) = try Pptx.read(data)
        let charts = back.slides.map { $0.shapes.compactMap(\.chart).first }
        XCTAssertEqual(charts.map { $0?.series.map(\.name) ?? [] }, [["Series 1", "Series 3"], ["Series 2", "Series 3"], ["Series 1", "Series 2"]])
        XCTAssertEqual(charts.map { $0?.filtered.map(\.series.name) ?? [] }, [["Series 2"], ["Series 1"], ["Series 3"]])
    }
}
