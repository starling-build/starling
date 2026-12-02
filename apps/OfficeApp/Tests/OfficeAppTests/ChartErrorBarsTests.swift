// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Error bars: the rules' reach, the file round trip, and Chart Design's menu on a Sheets chart.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class ChartErrorBarsTests: XCTestCase {
    func testEachRuleReachesAsExcelsDoes() throws {
        let v: [Double?] = [2, 4, nil, 6]
        XCTAssertEqual(ChartErrSpec.reach(kind: "fixedVal", amount: 1.5, values: v), [1.5, 1.5, nil, 1.5])
        XCTAssertEqual(ChartErrSpec.reach(kind: "percentage", amount: 5, values: v), [0.1, 0.2, nil, 0.3])
        // Sample deviation of 2, 4, 6 is 2; the error is that over the square root of the count.
        XCTAssertEqual(ChartErrSpec.reach(kind: "stdDev", amount: 1, values: v), [2, 2, nil, 2])
        XCTAssertEqual(ChartErrSpec.reach(kind: "stdDev", amount: 2, values: v)?.first ?? nil, 4)
        XCTAssertEqual(try XCTUnwrap(ChartErrSpec.reach(kind: "stdErr", amount: 1, values: v)?.first ?? nil), 2 / 3.0.squareRoot(), accuracy: 1e-12)
        XCTAssertNil(ChartErrSpec.reach(kind: "stdDev", amount: 1, values: [3]), "a deviation needs two points")
    }

    /// Excel's print of err-line-stddev: Sales (mean 7.6, sample deviation 2.408) spans 5.19 to 10.01 on every category, Cost (mean 5.8, 2.387) 3.41 to 8.19.
    func testStandardDeviationBarsAreCentredOnTheSeriesMeanNotOnEachPoint() throws {
        let sales = ChartErrBars.make(ChartErrSpec(kind: .stdDev), values: [5, 7, 6, 9, 11])
        XCTAssertTrue(sales.plus.isEmpty && sales.minus.isEmpty)
        XCTAssertEqual(sales.spans.count, 5)
        for sp in sales.spans { XCTAssertEqual(try XCTUnwrap(sp).lo, 7.6 - 2.408319, accuracy: 1e-5); XCTAssertEqual(try XCTUnwrap(sp).hi, 7.6 + 2.408319, accuracy: 1e-5) }
        let two = ChartErrBars.make(ChartErrSpec(kind: .stdDev, amount: 2), values: [3, 4, 6, 7, 9])
        XCTAssertEqual(try XCTUnwrap(two.spans[0]).lo, 5.8 - 2 * 2.387467, accuracy: 1e-5)
        XCTAssertEqual(two.segments(0, value: 3).count, 1, "one span, capped at both ends")
        XCTAssertEqual(two.segments(0, value: 3).first?.capFrom, true)
        // The others stay offsets from each point (standard error 1.077 for Sales).
        let se = ChartErrBars.make(ChartErrSpec(kind: .stdErr), values: [5, 7, 6, 9, 11])
        XCTAssertTrue(se.spans.isEmpty)
        XCTAssertEqual(try XCTUnwrap(se.plus[1]), 1.0770, accuracy: 1e-3)
        XCTAssertEqual(se.segments(1, value: 7).map(\.from), [7, 7]); XCTAssertEqual(se.segments(1, value: 7).map(\.to)[0], 8.077, accuracy: 1e-3)
    }

    /// Every chart type that takes bars draws them.
    func testEveryChartTypePaintsItsBars() throws {
        for type in [ChartType.column, .bar, .line, .area, .scatter] {
            let (c, i) = chartBook(type)
            func strokes() throws -> Int {
                var chart = try live(c, i); chart.onSheet = true
                let canvas = TrendSpyCanvas()
                ChartPainter.paint(chart, canvas, Rect.fromLTWH(0, 0, 480, 300), pxPerPt: 1, theme: DeckTheme())
                return canvas.paths
            }
            let without = try strokes()
            for kind in [ChartErrSpec.Kind.fixedVal, .stdDev] {
                c.setChartErrorBars(i, ChartErrSpec(kind: kind))
                // 2 series x 5 points, x bars as well on a scatter: a path each way from the point for a fixed amount (a gridline may come or go
                // with the axis' range), a single span for a standard deviation.
                let drawn = try strokes() - without, points = type == .scatter ? 20 : 10
                if kind == .stdDev { XCTAssertEqual(drawn, points, "\(type) \(kind)") } else { XCTAssertGreaterThanOrEqual(drawn, 2 * points, "\(type) \(kind)") }
            }
        }
    }

    func testTheElementIsWrittenInSchemaOrder() {
        XCTAssertEqual(ChartErrSpec(kind: .percentage).xml(dir: "y"),
                       "<c:errBars><c:errDir val=\"y\"/><c:errBarType val=\"both\"/><c:errValType val=\"percentage\"/><c:noEndCap val=\"0\"/><c:val val=\"5\"/>\(ChartErrSpec.look)</c:errBars>")
        XCTAssertFalse(ChartErrSpec(kind: .stdErr).xml(dir: nil).contains("<c:val"), "a standard error has no amount")
        XCTAssertFalse(ChartErrSpec(kind: .fixedVal).xml(dir: nil).contains("errDir"))
    }

    private func chartBook(_ type: ChartType = .column) -> (WorkbookController, Int) {
        let c = WorkbookController()
        let rows: [(String, Double, Double)] = [("Jan", 5, 3), ("Feb", 7, 4), ("Mar", 6, 6), ("Apr", 9, 7), ("May", 11, 9)]
        c.setInputs([(CellAddress(row: 0, col: 0), "Q"), (CellAddress(row: 0, col: 1), "Sales"), (CellAddress(row: 0, col: 2), "Cost")]
            + rows.enumerated().flatMap { i, r in [(CellAddress(row: i + 1, col: 0), type == .scatter ? "\(i + 1)" : r.0),
                                                   (CellAddress(row: i + 1, col: 1), "\(r.1)"), (CellAddress(row: i + 1, col: 2), "\(r.2)")] })
        c.select(range: CellRange(top: 0, left: 0, bottom: 5, right: 2))
        XCTAssertTrue(c.insertChart(type))
        return (c, c.selectedDrawing!)
    }
    private func part(_ c: WorkbookController) throws -> String {
        let e = try XCTUnwrap(try Zip.read(try Xlsx.write(c.book)).first { $0.name.hasPrefix("xl/charts/chart") && $0.name.hasSuffix(".xml") })
        return String(decoding: e.data, as: UTF8.self)
    }
    private func live(_ c: WorkbookController, _ i: Int) throws -> Chart {
        guard case .chart(let sc) = c.sheet.drawings[i].kind else { throw XCTSkip("not a chart") }
        return c.liveChart(sc)
    }

    func testBarsOnAMadeChartAreWorkedOutFromTheCellsAndSaveAndReadBack() throws {
        for type in [ChartType.column, .bar, .line, .area, .scatter] {
            let (c, i) = chartBook(type)
            XCTAssertEqual(c.chartErrorBars(i), .some(nil), "\(type): none to begin with")
            c.setChartErrorBars(i, ChartErrSpec(kind: .percentage))
            let sales = try XCTUnwrap(try live(c, i).series.first?.errBars)
            let reach = sales.plus.compactMap { $0 }
            XCTAssertEqual(reach.count, 5, "\(type)")
            for (r, want) in zip(reach, [0.25, 0.35, 0.3, 0.45, 0.55]) { XCTAssertEqual(r, want, accuracy: 1e-9, "\(type): 5% of each value") }
            let xml = try part(c)
            XCTAssertEqual(xml.components(separatedBy: "<c:errBars>").count - 1, type == .scatter ? 4 : 2, "\(type): bars on each series")
            XCTAssertEqual(xml.contains("<c:errDir"), type == .scatter, "\(type)")
            let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
            let j = try XCTUnwrap(back.sheet.drawings.firstIndex(where: { $0.isChart }))
            XCTAssertEqual(back.chartErrorBars(j), .some(ChartErrSpec(kind: .percentage)), "\(type) read back")
            // The cells change, the bars follow.
            c.setInputs([(CellAddress(row: 1, col: 1), "100")])
            XCTAssertEqual(try XCTUnwrap(try live(c, i).series.first?.errBars?.plus.first ?? nil), 5, accuracy: 1e-9, "\(type): follows the cells")
            c.undo(); c.undo()
            XCTAssertEqual(c.chartErrorBars(i), .some(nil), "\(type): one undo step")
        }
    }

    func testBarsSetOnAFilesChartArePatchedBeforeItsValuesAndAfterItsTrendline() throws {
        let (made, _) = chartBook(.column)
        let c = WorkbookController(); c.load(try Xlsx.read(try Xlsx.write(made.book)))
        let i = try XCTUnwrap(c.sheet.drawings.firstIndex(where: { $0.isChart }))
        c.setChartTrendline(i, .linear)
        c.setChartErrorBars(i, ChartErrSpec(kind: .stdDev))
        c.setChartErrorBars(i, ChartErrSpec(kind: .fixedVal))
        let xml = try part(c)
        XCTAssertEqual(xml.components(separatedBy: "<c:errBars>").count - 1, 2, "replaced, not added to")
        XCTAssertFalse(xml.contains("stdDev"))
        for ser in xml.components(separatedBy: "<c:ser>").dropFirst() {
            let t = try XCTUnwrap(ser.range(of: "<c:trendline>")?.lowerBound), e = try XCTUnwrap(ser.range(of: "<c:errBars>")?.lowerBound)
            let cat = try XCTUnwrap(ser.range(of: "<c:cat>")?.lowerBound)
            XCTAssertLessThan(t, e); XCTAssertLessThan(e, cat)
        }
        c.setChartErrorBars(i, nil)
        XCTAssertFalse(try part(c).contains("<c:errBars>"))
        XCTAssertTrue(try part(c).contains("<c:trendline>"), "the trendline stays")
    }

    func testAStackedOrPieChartHasNoBarsToSet() throws {
        let (p, pi) = chartBook(.pie)
        XCTAssertNil(p.chartErrorBars(pi))
        let (s, si) = chartBook(.column)
        _ = s.editChart(si) { $0.stacked = true }
        XCTAssertNil(s.chartErrorBars(si))
    }

    /// Workbooks for Excel to open (set GRIDLINES_DIR, shared with the other samples).
    func testSampleWorkbooksForExcel() throws {
        guard let dir = ProcessInfo.processInfo.environment["GRIDLINES_DIR"] else { throw XCTSkip("GRIDLINES_DIR not set") }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func save(_ c: WorkbookController, _ name: String) throws { try Xlsx.write(c.book).write(to: URL(fileURLWithPath: dir + "/" + name)) }
        let made: [(String, ChartType, ChartErrSpec.Kind)] = [
            ("err-column-percent", .column, .percentage), ("err-bar-fixed", .bar, .fixedVal), ("err-line-stddev", .line, .stdDev),
            ("err-area-stderr", .area, .stdErr), ("err-scatter-percent", .scatter, .percentage), ("err-scatter-fixed", .scatter, .fixedVal),
        ]
        for (name, type, kind) in made { let (c, i) = chartBook(type); c.setChartErrorBars(i, ChartErrSpec(kind: kind)); try save(c, name + ".xlsx") }
        let (m, _) = chartBook(.column)
        let f = WorkbookController(); f.load(try Xlsx.read(try Xlsx.write(m.book)))
        let fi = try XCTUnwrap(f.sheet.drawings.firstIndex(where: { $0.isChart }))
        f.setChartTrendline(fi, .linear); f.setChartErrorBars(fi, ChartErrSpec(kind: .stdDev)); f.setChartErrorBars(fi, ChartErrSpec(kind: .fixedVal))
        try save(f, "err-file-column-fixed-trend.xlsx")
    }
}
