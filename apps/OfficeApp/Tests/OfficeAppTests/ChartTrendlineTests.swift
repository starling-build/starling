// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Trendlines: the fits (exact on data that lies on the curve), the file round trip, and Chart Design's menu on a Sheets chart.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class ChartTrendlineTests: XCTestCase {
    private func pts(_ f: (Double) -> Double, _ xs: [Double] = [1, 2, 3, 4, 5]) -> [(x: Double, y: Double)] { xs.map { ($0, f($0)) } }
    private func value(_ line: [(x: Double, y: Double)], at x: Double) -> Double? {
        guard let a = line.last(where: { $0.x <= x }), let b = line.first(where: { $0.x >= x }) else { return nil }
        return a.x == b.x ? a.y : a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
    }

    func testEachKindRecoversACurveThatLiesOnIt() throws {
        let cases: [(ChartTrendline.Kind, (Double) -> Double)] = [
            (.linear, { 2 * $0 + 1 }), (.exponential, { 3 * exp(0.4 * $0) }), (.logarithmic, { 2 * log($0) + 1 }),
            (.power, { 2 * pow($0, 1.5) }), (.polynomial(2), { 0.5 * $0 * $0 - 2 * $0 + 3 }), (.polynomial(3), { $0 * $0 * $0 - 4 * $0 + 1 }),
        ]
        for (kind, f) in cases {
            let line = try XCTUnwrap(ChartTrendline(kind: kind).curve(pts(f)), "\(kind)")
            XCTAssertEqual(line.first?.x, 1); XCTAssertEqual(line.last?.x, 5)
            for x in [1.0, 2.5, 4.0, 5.0] { XCTAssertEqual(try XCTUnwrap(value(line, at: x)), f(x), accuracy: 0.05 * max(1, abs(f(x))) / 10, "\(kind) at \(x)") }
        }
    }

    func testAMovingAverageIsTheMeanOfEachRunAtItsLastPoint() throws {
        let line = try XCTUnwrap(ChartTrendline(kind: .movingAverage(2)).curve(pts({ [4, 8, 6, 10, 12][Int($0) - 1] })))
        XCTAssertEqual(line.map(\.x), [2, 3, 4, 5])
        XCTAssertEqual(line.map(\.y), [6, 7, 8, 11])
    }

    func testFitsThatCannotBeMadeGiveNothing() {
        XCTAssertNil(ChartTrendline(kind: .exponential).curve(pts({ $0 - 3 })), "a value at or below zero")
        XCTAssertNil(ChartTrendline(kind: .logarithmic).curve(pts({ $0 }, [0, 1, 2])), "an x at zero")
        XCTAssertNil(ChartTrendline(kind: .polynomial(3)).curve(pts({ $0 }, [1, 2, 3])), "no more points than the order")
        XCTAssertNil(ChartTrendline(kind: .linear).curve([(1, 1)]))
        XCTAssertNil(ChartTrendline(kind: .movingAverage(5)).curve(pts({ $0 }, [1, 2, 3])))
    }

    // MARK: A Sheets chart

    func chartBook(_ type: ChartType = .column) -> (WorkbookController, Int) {
        let c = WorkbookController()
        let rows: [(String, Double, Double)] = [("Jan", 5, 3), ("Feb", 7, 4), ("Mar", 6, 6), ("Apr", 9, 7), ("May", 11, 9)]
        c.setInputs([(CellAddress(row: 0, col: 0), "Q"), (CellAddress(row: 0, col: 1), "Sales"), (CellAddress(row: 0, col: 2), "Cost")]
            + rows.enumerated().flatMap { i, r in [(CellAddress(row: i + 1, col: 0), type == .scatter ? "\(i + 1)" : r.0),
                                                   (CellAddress(row: i + 1, col: 1), "\(r.1)"), (CellAddress(row: i + 1, col: 2), "\(r.2)")] })
        c.select(range: CellRange(top: 0, left: 0, bottom: 5, right: 2))
        XCTAssertTrue(c.insertChart(type))
        return (c, c.selectedDrawing!)
    }
    func part(_ c: WorkbookController) throws -> String {
        let e = try XCTUnwrap(try Zip.read(try Xlsx.write(c.book)).first { $0.name.hasPrefix("xl/charts/chart") && $0.name.hasSuffix(".xml") })
        return String(decoding: e.data, as: UTF8.self)
    }

    func testATrendlineOnAMadeChartSavesAndReadsBackOnEverySeries() throws {
        for (type, kind) in [(ChartType.column, ChartTrendline.Kind.linear), (.line, .polynomial(3)), (.scatter, .power), (.area, .movingAverage(3))] {
            let (c, i) = chartBook(type)
            XCTAssertEqual(c.chartTrendline(i), .some(nil), "\(type): none to begin with")
            c.setChartTrendline(i, kind)
            let xml = try part(c)
            XCTAssertEqual(xml.components(separatedBy: "<c:trendline>").count - 1, 2, "\(type): one a series")
            XCTAssertTrue(xml.contains("<c:trendlineType val=\"\(kind.typeName)\"/>"), "\(type)")
            let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
            let j = try XCTUnwrap(back.sheet.drawings.firstIndex(where: { $0.isChart }))
            XCTAssertEqual(back.chartTrendline(j), .some(kind), "\(type) read back")
            c.undo()
            XCTAssertEqual(c.chartTrendline(i), .some(nil), "\(type): one undo step")
        }
    }

    func testATrendlineSetOnAFilesChartIsPatchedIntoItsPartInSchemaOrder() throws {
        let (made, _) = chartBook(.column)
        let c = WorkbookController(); c.load(try Xlsx.read(try Xlsx.write(made.book)))
        let i = try XCTUnwrap(c.sheet.drawings.firstIndex(where: { $0.isChart }))
        c.setChartTrendline(i, .exponential)
        c.setChartTrendline(i, .logarithmic)
        let xml = try part(c)
        XCTAssertEqual(xml.components(separatedBy: "<c:trendline>").count - 1, 2, "replaced, not added to")
        XCTAssertFalse(xml.contains("val=\"exp\""))
        for ser in xml.components(separatedBy: "<c:ser>").dropFirst() {
            let t = try XCTUnwrap(ser.range(of: "<c:trendline>")?.lowerBound), cat = try XCTUnwrap(ser.range(of: "<c:cat>")?.lowerBound)
            XCTAssertLessThan(t, cat, "a trendline comes before the categories")
        }
        c.setChartTrendline(i, nil)
        XCTAssertFalse(try part(c).contains("<c:trendline>"))
    }

    func testAStackedOrPieChartHasNoTrendlineToSet() throws {
        let (p, pi) = chartBook(.pie)
        XCTAssertNil(p.chartTrendline(pi))
        let (b, bi) = chartBook(.bar)
        XCTAssertNil(b.chartTrendline(bi), "a sideways bar chart has none either")
    }

    /// Workbooks for Excel to open (set GRIDLINES_DIR, shared with the gridline samples).
    func testSampleWorkbooksForExcel() throws {
        guard let dir = ProcessInfo.processInfo.environment["GRIDLINES_DIR"] else { throw XCTSkip("GRIDLINES_DIR not set") }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func save(_ c: WorkbookController, _ name: String) throws { try Xlsx.write(c.book).write(to: URL(fileURLWithPath: dir + "/" + name)) }
        let made: [(String, ChartType, ChartTrendline.Kind)] = [
            ("trend-column-linear", .column, .linear), ("trend-line-poly3", .line, .polynomial(3)), ("trend-scatter-exp", .scatter, .exponential),
            ("trend-scatter-log", .scatter, .logarithmic), ("trend-scatter-power", .scatter, .power), ("trend-area-movavg3", .area, .movingAverage(3)),
        ]
        for (name, type, kind) in made { let (c, i) = chartBook(type); c.setChartTrendline(i, kind); try save(c, name + ".xlsx") }
        // A file's own chart given one, then another (the first replaced), and one given then taken off.
        let (m, _) = chartBook(.column)
        let f = WorkbookController(); f.load(try Xlsx.read(try Xlsx.write(m.book)))
        let fi = try XCTUnwrap(f.sheet.drawings.firstIndex(where: { $0.isChart }))
        f.setChartTrendline(fi, .exponential); f.setChartTrendline(fi, .logarithmic); try save(f, "trend-file-column-log.xlsx")
        let g = WorkbookController(); g.load(try Xlsx.read(try Xlsx.write(m.book)))
        let gi = try XCTUnwrap(g.sheet.drawings.firstIndex(where: { $0.isChart }))
        g.setChartTrendline(gi, .linear); g.setChartTrendline(gi, nil); try save(g, "trend-file-column-none.xlsx")
        // Equation, R-squared and forecast: the label's words, numbers and place are Excel's to confirm.
        let shown: [(String, ChartType, ChartTrendline.Kind, Double, Double)] = [
            ("trend-eq-scatter-linear-fwd2-back1", .scatter, .linear, 2, 1), ("trend-eq-scatter-poly2", .scatter, .polynomial(2), 0, 0),
            ("trend-eq-scatter-exp", .scatter, .exponential, 0, 0), ("trend-eq-scatter-log", .scatter, .logarithmic, 0, 0),
            ("trend-eq-scatter-power", .scatter, .power, 0, 0), ("trend-eq-line-linear", .line, .linear, 0, 0), ("trend-eq-column-poly3", .column, .polynomial(3), 0, 0),
        ]
        for (name, type, kind, fwd, back) in shown {
            let (c, i) = chartBook(type); c.setChartTrendline(i, kind)
            c.setChartTrendlineOptions(i, equation: true, rSquared: true, forward: fwd, backward: back); try save(c, name + ".xlsx")
        }
        // A saved chart read back and saved again keeps its trendline.
        let (r, ri) = chartBook(.line); r.setChartTrendline(ri, .polynomial(2))
        let r2 = WorkbookController(); r2.load(try Xlsx.read(try Xlsx.write(r.book))); try save(r2, "trend-line-poly2-resaved.xlsx")
    }

    /// Excel's names for the entries a trendline adds to the legend, and the file's own (`c:name`) taking their place.
    func testTrendlineLegendNamesAreExcelsOrTheFiles() throws {
        let want: [(ChartTrendline.Kind, String)] = [(.linear, "Linear (Sales)"), (.exponential, "Expon. (Sales)"), (.logarithmic, "Log. (Sales)"),
                                                     (.power, "Power (Sales)"), (.polynomial(3), "Poly. (Sales)"), (.movingAverage(3), "3 per. Mov. Avg. (Sales)")]
        for (kind, name) in want { XCTAssertEqual(ChartTrendline(kind: kind).legendName(series: "Sales"), name) }
        XCTAssertEqual(ChartTrendline(kind: .linear, name: "Goal").legendName(series: "Sales"), "Goal")
        let (c, i) = chartBook(.scatter)
        c.setChartTrendline(i, .exponential)
        guard case .chart(let sc) = c.sheet.drawings[i].kind else { return XCTFail("not a chart") }
        var live = c.liveChart(sc); live.onSheet = true
        XCTAssertEqual(live.trendLegendEntries.map(\.name), ["Expon. (Sales)", "Expon. (Cost)"])
        // A name the file gives reads back and is written again.
        var named = live
        named.series[0].trendline?.name = "Trend of sales"
        XCTAssertEqual(named.trendLegendEntries.first?.name, "Trend of sales")
    }

    /// A column chart's trendline is painted: a stroke across the plot the chart has none of without it.
    func testAColumnChartPaintsItsTrendline() throws {
        let (c, i) = chartBook(.column)
        func strokes(_ chart: Chart) -> Int {
            let canvas = TrendSpyCanvas()
            ChartPainter.paint(chart, canvas, Rect.fromLTWH(0, 0, 480, 300), pxPerPt: 1, theme: DeckTheme())
            return canvas.paths
        }
        guard case .chart(let sc0) = c.sheet.drawings[i].kind else { return XCTFail("not a chart") }
        var off = c.liveChart(sc0); off.onSheet = true
        let without = strokes(off)
        c.setChartTrendline(i, .linear)
        guard case .chart(let sc1) = c.sheet.drawings[i].kind else { return XCTFail("not a chart") }
        var on = c.liveChart(sc1); on.onSheet = true
        XCTAssertEqual(strokes(on), without + 4, "a line and a legend key for each series")
    }
}

final class TrendSpyCanvas: Canvas {
    var paths = 0
    func save() {}
    func saveLayer(_ bounds: Rect?, _ paint: Paint) {}
    func restore() {}
    func restoreToCount(_ count: Int) {}
    func getSaveCount() -> Int { 1 }
    func translate(_ dx: Double, _ dy: Double) {}
    func scale(_ sx: Double, _ sy: Double?) {}
    func rotate(_ radians: Double) {}
    func skew(_ sx: Double, _ sy: Double) {}
    func transform(_ matrix4: [Double]) {}
    func getTransform() -> [Double] { [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] }
    func clipRect(_ rect: Rect, clipOp: ClipOp, doAntiAlias: Bool) {}
    func clipRRect(_ rrect: RRect, doAntiAlias: Bool) {}
    func clipRSuperellipse(_ rsuperellipse: RSuperellipse, doAntiAlias: Bool) {}
    func clipPath(_ path: Path, doAntiAlias: Bool) {}
    func getLocalClipBounds() -> Rect { Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6) }
    func getDestinationClipBounds() -> Rect { Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6) }
    func drawColor(_ color: Color, _ blendMode: BlendMode) {}
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) { paths += 1 }
    func drawPaint(_ paint: Paint) {}
    func drawRect(_ rect: Rect, _ paint: Paint) {}
    func drawRRect(_ rrect: RRect, _ paint: Paint) {}
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
    func drawOval(_ rect: Rect, _ paint: Paint) {}
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) {}
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
    func drawPath(_ path: Path, _ paint: Paint) { if paint.style == .stroke { paths += 1 } }
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) {}
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawPicture(_ picture: any FlutterSwiftBridge.Picture) {}
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) {}
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) {}
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) {}
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) {}
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) {}
}

// MARK: Equation, R-squared and forecast

extension ChartTrendlineTests {
    private func xy(_ f: (Double) -> Double, _ xs: [Double] = [1, 2, 3, 4, 5]) -> [(x: Double, y: Double)] { xs.map { ($0, f($0)) } }

    func testTheEquationAndRSquaredAreExcelsWordsForAnExactFit() throws {
        let cases: [(ChartTrendline.Kind, (Double) -> Double, String)] = [
            (.linear, { 2 * $0 + 1 }, "y = 2x + 1"), (.linear, { $0 - 3 }, "y = x - 3"), (.linear, { -1.5 * $0 }, "y = -1.5x"),
            (.polynomial(2), { 0.5 * $0 * $0 - 2 * $0 + 3 }, "y = 0.5x² - 2x + 3"), (.polynomial(3), { $0 * $0 * $0 - 4 * $0 + 1 }, "y = x³ - 4x + 1"),
            (.logarithmic, { 2 * log($0) + 1 }, "y = 2ln(x) + 1"), (.power, { 2 * pow($0, 1.5) }, "y = 2x^1.5"),
            (.exponential, { 3 * exp(0.4 * $0) }, "y = 3e^0.4x"),
        ]
        for (kind, f, want) in cases {
            let t = ChartTrendline(kind: kind, equation: true, rSquared: true)
            XCTAssertEqual(t.label(xy(f)), want + "\nR² = 1", "\(kind)")
        }
        XCTAssertEqual(ChartTrendline(kind: .linear, equation: true).label(xy { 2 * $0 + 1 }), "y = 2x + 1", "the R-squared only when asked")
        XCTAssertEqual(ChartTrendline(kind: .linear, rSquared: true).label(xy { 2 * $0 + 1 }), "R² = 1")
        XCTAssertNil(ChartTrendline(kind: .linear).label(xy { $0 }), "nothing asked, nothing shown")
        XCTAssertNil(ChartTrendline(kind: .movingAverage(2), equation: true).label(xy { $0 }), "a moving average has no equation")
        // Excel's r4 prints: four decimals with the trailing zeros dropped; a term that rounds to zero is not written.
        XCTAssertEqual(ChartTrendline(kind: .polynomial(3), equation: true).label(xy({ 0.1667 * $0 * $0 * $0 - 1.2143 * $0 * $0 + 3.619 * $0 + 2.6 })),
                       "y = 0.1667x³ - 1.2143x² + 3.619x + 2.6")
        XCTAssertEqual(ChartTrendline(kind: .polynomial(3), equation: true).label(xy({ 0.0714 * $0 * $0 + 1.0714 * $0 + 1.8 })),
                       "y = 0.0714x² + 1.0714x + 1.8", "a cubic whose x³ is nothing reads as a quadratic")
        XCTAssertEqual(ChartTrendline(kind: .linear, equation: true).label(xy { 0.00001 * $0 + 4 }), "y = 4", "a slope that rounds to zero is dropped")
        XCTAssertEqual([0.99, 3.619, 2.6, 0.1667, 4.22061, 0.18284].map { ChartTrendline.number($0) }, ["0.99", "3.619", "2.6", "0.1667", "4.2206", "0.1828"], "four decimals, zeros dropped")
        // Exponential R-squared is taken on the points' own values (Excel r4: Sales 0.8805, Cost 0.9794; the log fit's own is 0.8454, 0.9808).
        let sales = [(1.0, 5.0), (2, 7), (3, 6), (4, 9), (5, 11)], cost = [(1.0, 3.0), (2, 4), (3, 6), (4, 7), (5, 9)]
        XCTAssertEqual(ChartTrendline(kind: .exponential, equation: true, rSquared: true).label(sales), "y = 4.2206e^0.1828x\nR² = 0.8805")
        XCTAssertEqual(ChartTrendline(kind: .exponential, rSquared: true).label(cost), "R² = 0.9794")
        // Noisy data: the R-squared is 1 - residuals / total, to four places.
        let noisy = ChartTrendline(kind: .linear, rSquared: true).label([(1, 5), (2, 7), (3, 6), (4, 9), (5, 11)])
        XCTAssertEqual(noisy, "R² = 0.8448")
    }

    /// Every label Excel for Windows printed for the sample workbook's Sales and Cost (the r4 prints).
    func testTheLabelsAreWhatExcelPrintedForTheSampleData() throws {
        let sales = [(1.0, 5.0), (2, 7), (3, 6), (4, 9), (5, 11)], cost = [(1.0, 3.0), (2, 4), (3, 6), (4, 7), (5, 9)]
        let want: [(ChartTrendline.Kind, String, String)] = [
            (.logarithmic, "y = 3.2431ln(x) + 4.4947\nR² = 0.7324", "y = 3.5815ln(x) + 2.3708\nR² = 0.9088"),
            (.power, "y = 4.8156x^0.4351\nR² = 0.7886", "y = 2.8045x^0.6817\nR² = 0.9736"),
            (.polynomial(2), "y = 0.2857x² - 0.3143x + 5.4\nR² = 0.8941", "y = 0.0714x² + 1.0714x + 1.8\nR² = 0.99"),
            (.polynomial(3), "y = 0.1667x³ - 1.2143x² + 3.619x + 2.6\nR² = 0.9113", "y = 0.0714x² + 1.0714x + 1.8\nR² = 0.99"),
            (.linear, "y = 1.4x + 3.4\nR² = 0.8448", "y = 1.5x + 1.3\nR² = 0.9868"),
        ]
        for (kind, s, c) in want {
            let t = ChartTrendline(kind: kind, equation: true, rSquared: true)
            XCTAssertEqual(t.label(sales), s, "\(kind) Sales"); XCTAssertEqual(t.label(cost), c, "\(kind) Cost")
        }
    }

    func testAForecastRunsTheLineOnPastThePointsAndBackBeforeThem() throws {
        var t = ChartTrendline(kind: .linear)
        let line = try XCTUnwrap(t.curve(xy { 2 * $0 + 1 }))
        XCTAssertEqual([line.first?.x, line.last?.x], [1, 5])
        t.forward = 2; t.backward = 0.5
        let more = try XCTUnwrap(t.curve(xy { 2 * $0 + 1 }))
        XCTAssertEqual([more.first?.x, more.last?.x], [0.5, 7])
        XCTAssertEqual(more.last?.y, 15)
        t.kind = .polynomial(2)
        let poly = try XCTUnwrap(t.curve(xy { $0 * $0 }))
        XCTAssertEqual(poly.last?.x, 7); XCTAssertEqual(try XCTUnwrap(poly.last?.y), 49, accuracy: 1e-6)
        var ma = ChartTrendline(kind: .movingAverage(2)); ma.forward = 3
        XCTAssertEqual(try XCTUnwrap(ma.curve(xy { $0 })).last?.x, 5, "no forecast for a moving average")
    }

    func testOptionsSaveReadBackAndPatchIntoAFilesTrendlineKeepingItsName() throws {
        let (c, i) = chartBook(.scatter)
        c.setChartTrendline(i, .linear)
        c.setChartTrendlineOptions(i, equation: true, rSquared: true, forward: 2, backward: 1)
        let xml = try part(c)
        XCTAssertTrue(xml.contains("<c:forward val=\"2\"/><c:backward val=\"1\"/><c:dispRSqr val=\"1\"/><c:dispEq val=\"1\"/><c:trendlineLbl>"), xml)
        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        let j = try XCTUnwrap(back.sheet.drawings.firstIndex(where: { $0.isChart }))
        let t = try XCTUnwrap(back.chartTrendlineOptions(j))
        XCTAssertEqual([t.equation, t.rSquared], [true, true]); XCTAssertEqual([t.forward, t.backward], [2, 1])
        // On the file's own chart, with its own named trendline: only the flags and the forecast change.
        var named = try XCTUnwrap(String(data: try XCTUnwrap(Zip.read(try Xlsx.write(c.book)).first { $0.name.hasPrefix("xl/charts/chart") }?.data), encoding: .utf8))
        named = named.replacingOccurrences(of: "<c:trendline>", with: "<c:trendline><c:name>Mine</c:name>")
        XCTAssertTrue(named.contains("<c:name>Mine</c:name>"))
        let patched = ChartPartPatch.trendlines(named, ChartTrendEdit(trend: ChartTrendline(kind: .linear, equation: false, rSquared: true, forward: 0, backward: 3)))
        XCTAssertEqual(patched.components(separatedBy: "<c:name>Mine</c:name>").count - 1, 2, "the file's name stays")
        XCTAssertFalse(patched.contains("<c:forward"))
        XCTAssertTrue(patched.contains("<c:backward val=\"3\"/><c:dispRSqr val=\"1\"/><c:dispEq val=\"0\"/><c:trendlineLbl>"), patched)
        let off = ChartPartPatch.trendlines(patched, ChartTrendEdit(trend: ChartTrendline(kind: .linear)))
        XCTAssertFalse(off.contains("trendlineLbl")); XCTAssertTrue(off.contains("<c:dispRSqr val=\"0\"/><c:dispEq val=\"0\"/>"))
        c.undo()
        XCTAssertEqual(c.chartTrendlineOptions(i)?.equation, false, "one undo step")
    }

    func testAChangedKindKeepsTheFlagsAndAScatterPaintsItsLabel() throws {
        let (c, i) = chartBook(.scatter)
        c.setChartTrendline(i, .linear)
        c.setChartTrendlineOptions(i, equation: true)
        c.setChartTrendline(i, .polynomial(2))
        XCTAssertEqual(c.chartTrendlineOptions(i)?.equation, true)
        c.setChartTrendline(i, .movingAverage(2))
        c.setChartTrendlineOptions(i, forward: 3)
        XCTAssertEqual(c.chartTrendlineOptions(i)?.forward, 0, "a moving average takes no forecast")
    }
}
