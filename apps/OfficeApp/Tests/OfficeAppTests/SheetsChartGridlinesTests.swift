// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Chart Design → Horizontal and Vertical Gridlines on a Sheets chart: made here, from a file, and in the part a save writes.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsChartGridlinesTests: XCTestCase {
    private func chartBook(_ type: ChartType = .column) -> (WorkbookController, Int) {
        let c = WorkbookController()
        c.setInputs([(CellAddress(row: 0, col: 0), "Q"), (CellAddress(row: 0, col: 1), "Sales"), (CellAddress(row: 0, col: 2), "Cost"),
                     (CellAddress(row: 1, col: 0), "Jan"), (CellAddress(row: 1, col: 1), "5"), (CellAddress(row: 1, col: 2), "3"),
                     (CellAddress(row: 2, col: 0), "Feb"), (CellAddress(row: 2, col: 1), "7"), (CellAddress(row: 2, col: 2), "4")])
        c.select(range: CellRange(top: 0, left: 0, bottom: 2, right: 2))
        XCTAssertTrue(c.insertChart(type))
        return (c, c.selectedDrawing!)
    }

    private func part(_ c: WorkbookController) throws -> String {
        let ents = try Zip.read(try Xlsx.write(c.book))
        let e = try XCTUnwrap(ents.first { $0.name.hasPrefix("xl/charts/chart") && $0.name.hasSuffix(".xml") })
        return String(decoding: e.data, as: UTF8.self)
    }

    /// The text of the axis element (`c:catAx`, `c:valAx`) that has `id` as its first child.
    private func axis(_ xml: String, id: String) -> String? {
        for tag in ["catAx", "valAx"] {
            var from = xml.startIndex
            while let a = xml.findRange(of: "<c:\(tag)>", in: from ..< xml.endIndex), let b = xml.findRange(of: "</c:\(tag)>", in: a.upperBound ..< xml.endIndex) {
                from = b.upperBound
                if xml[a.upperBound...].hasPrefix("<c:axId val=\"\(id)\"/>") { return String(xml[a.lowerBound ..< b.upperBound]) }
            }
        }
        return nil
    }

    func testAColumnChartHasHorizontalGridlinesAndTakesVerticalOnesToo() throws {
        let (c, i) = chartBook()
        XCTAssertEqual(c.chartGridlines(i)?.horizontal, true)
        XCTAssertEqual(c.chartGridlines(i)?.vertical, false)
        c.setChartGridlines(i, horizontal: true, vertical: true)
        XCTAssertEqual(c.chartGridlines(i)?.vertical, true)
        let xml = try part(c)
        XCTAssertTrue(try XCTUnwrap(axis(xml, id: "500000001")).containsSubstring("<c:majorGridlines>"), "the category axis draws them")
        XCTAssertTrue(try XCTUnwrap(axis(xml, id: "500000002")).containsSubstring("<c:majorGridlines>"))
        c.undo()
        XCTAssertEqual(c.chartGridlines(i)?.vertical, false, "one undo step")
        c.setChartGridlines(i, horizontal: false, vertical: false)
        let off = try part(c)
        XCTAssertFalse(off.containsSubstring("<c:majorGridlines"))
    }

    func testABarChartsValueAxisGridlinesAreTheVerticalOnes() throws {
        let (c, i) = chartBook(.bar)
        XCTAssertEqual(c.chartGridlines(i)?.vertical, true, "a bar chart's value axis runs along the bottom")
        XCTAssertEqual(c.chartGridlines(i)?.horizontal, false)
        c.setChartGridlines(i, horizontal: true, vertical: false)
        let xml = try part(c)
        XCTAssertTrue(try XCTUnwrap(axis(xml, id: "500000001")).containsSubstring("<c:majorGridlines>"), "horizontal lines come from the category axis")
        XCTAssertFalse(try XCTUnwrap(axis(xml, id: "500000002")).containsSubstring("<c:majorGridlines"))
    }

    func testAScatterChartsVerticalGridlinesComeFromItsXAxis() throws {
        let (c, i) = chartBook(.scatter)
        c.setChartGridlines(i, horizontal: true, vertical: false)
        XCTAssertFalse(try XCTUnwrap(axis(try part(c), id: "500000001")).containsSubstring("<c:majorGridlines"))
        c.setChartGridlines(i, horizontal: true, vertical: true)
        XCTAssertTrue(try XCTUnwrap(axis(try part(c), id: "500000001")).containsSubstring("<c:majorGridlines"))
    }

    func testAPieHasNoGridlinesToSet() {
        let (c, i) = chartBook(.pie)
        XCTAssertNil(c.chartGridlines(i))
        c.setChartGridlines(i, horizontal: true, vertical: true)
        XCTAssertNil(c.chartGridlines(i))
    }

    func testGridlinesSetOnAFilesChartSurviveASaveAndReadBack() throws {
        let (made, _) = chartBook()
        let c = WorkbookController(); c.load(try Xlsx.read(try Xlsx.write(made.book)))
        let i = try XCTUnwrap(c.sheet.drawings.firstIndex(where: { $0.isChart }))
        c.setChartGridlines(i, horizontal: false, vertical: true)
        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        let j = try XCTUnwrap(back.sheet.drawings.firstIndex(where: { $0.isChart }))
        XCTAssertEqual(back.chartGridlines(j)?.horizontal, false)
        XCTAssertEqual(back.chartGridlines(j)?.vertical, true)
    }

    /// The part patch itself: an axis already as asked keeps its gridlines' own look; a new one goes after `c:axPos`; one taken off goes whole.
    func testThePatchKeepsTheLookOfGridlinesItLeavesAndPlacesNewOnes() {
        let look = "<c:majorGridlines><c:spPr><a:ln w=\"9525\"><a:solidFill><a:srgbClr val=\"FF0000\"/></a:solidFill></a:ln></c:spPr></c:majorGridlines>"
        func part(valGrid: String, catGrid: String) -> String {
            "<c:plotArea><c:barChart><c:ser><c:idx val=\"0\"/></c:ser><c:axId val=\"11\"/><c:axId val=\"22\"/></c:barChart>"
            + "<c:catAx><c:axId val=\"11\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"b\"/>\(catGrid)<c:numFmt formatCode=\"General\" sourceLinked=\"1\"/><c:crossAx val=\"22\"/></c:catAx>"
            + "<c:valAx><c:axId val=\"22\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"l\"/>\(valGrid)<c:numFmt formatCode=\"General\" sourceLinked=\"1\"/><c:crossAx val=\"11\"/></c:valAx></c:plotArea>"
        }
        let kept = ChartPartPatch.gridlines(part(valGrid: look, catGrid: ""), ChartGridEdit(value: true, category: true))
        XCTAssertTrue(kept.containsSubstring(look), "the value axis' own gridlines stay as they were")
        XCTAssertTrue(kept.containsSubstring("<c:axPos val=\"b\"/><c:majorGridlines/><c:numFmt"), "the new ones follow the axis position")
        let gone = ChartPartPatch.gridlines(part(valGrid: look, catGrid: "<c:majorGridlines />"), ChartGridEdit(value: false, category: false))
        XCTAssertFalse(gone.containsSubstring("<c:majorGridlines"), "a long one and a short one with a space both go")
        XCTAssertTrue(gone.containsSubstring("<c:axPos val=\"l\"/><c:numFmt"), "nothing else of the axis moves")
    }

    /// A chart picked on the sheet opens Chart Design, whose Horizontal and Vertical Gridlines buttons work; with nothing picked, the tab goes.
    func testChartDesignOpensForAPickedChartAndItsGridlineButtonsWork() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"), size: Size(1280, 800))
        let shell = try XCTUnwrap(ui.state(SheetsShellState.self))
        let wb = shell.wb
        wb.setInputs([(CellAddress(row: 0, col: 0), "Q"), (CellAddress(row: 0, col: 1), "Sales"),
                      (CellAddress(row: 1, col: 0), "Jan"), (CellAddress(row: 1, col: 1), "5"),
                      (CellAddress(row: 2, col: 0), "Feb"), (CellAddress(row: 2, col: 1), "7")])
        XCTAssertFalse(ui.has(text: "Chart Design"), "no chart, no tab")
        wb.select(range: CellRange(top: 0, left: 0, bottom: 2, right: 1))
        XCTAssertTrue(wb.insertChart(.column))
        let i = try XCTUnwrap(wb.selectedChartIndex)
        ui.pump()
        XCTAssertTrue(ui.has(text: "Chart Design"), "the tab shows for a chart")
        XCTAssertTrue(ui.has(text: "Vertical Gridlines"), "and opens by itself")
        XCTAssertFalse(wb.chartGridlines(i)?.vertical ?? true)
        XCTAssertTrue(ui.tap(text: "Vertical Gridlines"))
        XCTAssertEqual(wb.chartGridlines(i)?.vertical, true)
        XCTAssertTrue(ui.tap(text: "Horizontal Gridlines"))
        XCTAssertEqual(wb.chartGridlines(i)?.horizontal, false)
        wb.selectedDrawing = nil
        wb._notify(selectionOnly: true)
        ui.pump()
        XCTAssertFalse(ui.has(text: "Vertical Gridlines"), "no chart picked, no Chart Design")
    }

    /// An empty `c:title` (autoTitleDeleted 0) is Excel's placeholder: it prints "Chart Title" above the plot (excel-win/cb-1.png).
    func testAnEmptyTitleElementReadsAsTheChartTitlePlaceholder() throws {
        func chart(series: Int, title: String, deleted: Int) throws -> Chart {
            let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
            let ser = (0 ..< series).map { i in
                "<c:ser><c:idx val=\"\(i)\"/><c:order val=\"\(i)\"/><c:tx><c:strRef><c:f>S!$\(["B", "C"][i])$1</c:f><c:strCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>\(["Sales", "Cost"][i])</c:v></c:pt></c:strCache></c:strRef></c:tx><c:val><c:numRef><c:f>S!$B$2:$B$3</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>5</c:v></c:pt><c:pt idx=\"1\"><c:v>7</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser>"
            }.joined()
            let xml = "<c:chartSpace \(ns)><c:chart>\(title)<c:autoTitleDeleted val=\"\(deleted)\"/><c:plotArea><c:barChart><c:barDir val=\"col\"/><c:grouping val=\"clustered\"/>\(ser)<c:axId val=\"1\"/><c:axId val=\"2\"/></c:barChart><c:catAx><c:axId val=\"1\"/><c:axPos val=\"b\"/><c:crossAx val=\"2\"/></c:catAx><c:valAx><c:axId val=\"2\"/><c:axPos val=\"l\"/><c:crossAx val=\"1\"/></c:valAx></c:plotArea></c:chart></c:chartSpace>"
            return try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { _ in nil }))
        }
        XCTAssertEqual(try chart(series: 2, title: "<c:title/>", deleted: 0).title, "Chart Title")
        XCTAssertEqual(try chart(series: 2, title: "<c:title><c:overlay val=\"0\"/></c:title>", deleted: 0).title, "Chart Title")
        XCTAssertNil(try chart(series: 2, title: "", deleted: 1).title, "no title element and autoTitleDeleted: none")
        XCTAssertNil(try chart(series: 2, title: "", deleted: 0).title, "no title element: none")
    }

    /// Chart Design → Switch Row/Column: a column of values per series becomes a row of values per series, the old names become the
    /// category labels and the old labels the names; twice is the chart it was; one undo step; a chart of scattered series is left alone.
    func testSwitchRowColumnTurnsTheSeriesBlockAndBack() throws {
        let (c, i) = chartBook()
        let before = try XCTUnwrap(c.chartSeries(i))
        XCTAssertEqual(before.count, 2, "refs: \(before)")
        XCTAssertTrue(c.switchChartRowColumn(i))
        let after = try XCTUnwrap(c.chartSeries(i))
        XCTAssertEqual(after.map(\.name), ["Sheet1!$A$2", "Sheet1!$A$3"])
        XCTAssertEqual(after.map(\.val), ["Sheet1!$B$2:$C$2", "Sheet1!$B$3:$C$3"])
        XCTAssertEqual(after.map(\.cat), Array(repeating: "Sheet1!$B$1:$C$1", count: 2))
        guard case .chart(let sc) = c.sheet.drawings[i].kind else { return XCTFail("not a chart") }
        let live = c.liveChart(sc)
        XCTAssertEqual(live.series.map(\.name), ["Jan", "Feb"])
        XCTAssertEqual(live.categories, ["Sales", "Cost"])
        XCTAssertEqual(live.series[0].values, [5, 3])
        XCTAssertTrue(c.switchChartRowColumn(i))
        XCTAssertEqual(c.chartSeries(i)?.map(\.val), before.map(\.val))
        XCTAssertEqual(c.chartSeries(i)?.map(\.name), before.map(\.name))
        XCTAssertEqual(c.chartSeries(i)?.map(\.cat), before.map(\.cat))
        c.undo(); c.undo()
        XCTAssertEqual(c.chartSeries(i)?.map(\.val), before.map(\.val))
        // Series that are not one block of cells cannot be turned.
        XCTAssertTrue(c.setChartSeries(i, [ChartSeriesRef(source: 0, name: before[0].name, cat: before[0].cat, val: "Sheet1!$B$2:$B$3"),
                                          ChartSeriesRef(source: 1, name: before[1].name, cat: before[1].cat, val: "Sheet1!$C$3:$C$3")]))
        XCTAssertNil(c.switchedChartSeries(i))
        XCTAssertFalse(c.switchChartRowColumn(i))
    }

    /// A kept chart switches too, and the switch survives a save.
    func testSwitchRowColumnOnAFilesChartSurvivesASave() throws {
        let (made, _) = chartBook()
        let c = WorkbookController(); c.load(try Xlsx.read(try Xlsx.write(made.book)))
        let i = try XCTUnwrap(c.sheet.drawings.firstIndex(where: { $0.isChart }))
        XCTAssertTrue(c.switchChartRowColumn(i))
        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        let j = try XCTUnwrap(back.sheet.drawings.firstIndex(where: { $0.isChart }))
        XCTAssertEqual(back.chartSeries(j)?.map(\.val), ["Sheet1!$B$2:$C$2", "Sheet1!$B$3:$C$3"])
    }

    /// Workbooks for Excel to open (set GRIDLINES_DIR): vertical lines added to a made-here column chart, and a file's chart re-saved with
    /// its horizontal lines off and vertical on; a bar chart with horizontal ones added; a scatter chart with both.
    func testSampleWorkbooksForExcel() throws {
        guard let dir = ProcessInfo.processInfo.environment["GRIDLINES_DIR"] else { throw XCTSkip("GRIDLINES_DIR not set") }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func save(_ c: WorkbookController, _ name: String) throws { try Xlsx.write(c.book).write(to: URL(fileURLWithPath: dir + "/" + name)) }
        let (a, ai) = chartBook(); a.setChartGridlines(ai, horizontal: true, vertical: true); try save(a, "column-both.xlsx")
        let (m, _) = chartBook()
        let f = WorkbookController(); f.load(try Xlsx.read(try Xlsx.write(m.book)))
        let fi = try XCTUnwrap(f.sheet.drawings.firstIndex(where: { $0.isChart }))
        f.setChartGridlines(fi, horizontal: false, vertical: true); try save(f, "column-file-vertical-only.xlsx")
        let (b, bi) = chartBook(.bar); b.setChartGridlines(bi, horizontal: true, vertical: true); try save(b, "bar-both.xlsx")
        let (s, si) = chartBook(.scatter); s.setChartGridlines(si, horizontal: true, vertical: true); try save(s, "scatter-both.xlsx")
        let (n, ni) = chartBook(); n.setChartGridlines(ni, horizontal: false, vertical: false); try save(n, "column-none.xlsx")
        // Switch Row/Column: a made chart, one switched twice (the chart it was), a file's own chart switched and saved, a bar chart.
        let (w, wi) = chartBook(); XCTAssertTrue(w.switchChartRowColumn(wi)); try save(w, "switch-column-made.xlsx")
        let (w2, w2i) = chartBook(); XCTAssertTrue(w2.switchChartRowColumn(w2i)); XCTAssertTrue(w2.switchChartRowColumn(w2i)); try save(w2, "switch-twice.xlsx")
        let (wm, _) = chartBook()
        let wf = WorkbookController(); wf.load(try Xlsx.read(try Xlsx.write(wm.book)))
        let wfi = try XCTUnwrap(wf.sheet.drawings.firstIndex(where: { $0.isChart }))
        XCTAssertTrue(wf.switchChartRowColumn(wfi)); try save(wf, "switch-file-chart.xlsx")
        let (wb2, wb2i) = chartBook(.bar); XCTAssertTrue(wb2.switchChartRowColumn(wb2i)); try save(wb2, "switch-bar.xlsx")
    }
}
