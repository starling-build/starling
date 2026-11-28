import XCTest
@testable import OfficeApp
import Flutter
import FlutterSwiftBridge

/// S-CH-1: editing a chart that came from a file changes only what was edited in its own part.
final class ChartPartPatcherTests: XCTestCase {
    private func part(_ c: Chart) -> String {
        ChartXML.chartSpace(c).replacingOccurrences(of: "<c:chart>", with: "<c:style val=\"42\"/><c:chart>")
    }
    private func readBack(_ xml: String) -> Chart? {
        guard let n = XNode.parse(Data(xml.utf8)) else { return nil }
        let space = ChartXML.canonical(n)
        var c = ChartXML.read(space, color: { _ in nil })
        c?.filtered = ChartXML.filtered(space, color: { _ in nil })
        return c
    }

    func testSelectDataHidesAndShowsASeriesAsPowerPointKeepsIt() throws {
        let c = Chart(type: .column, categories: ["a", "b"],
                      series: [ChartSeries(name: "S1", values: [1, 2]), ChartSeries(name: "S2", values: [3, 4]),
                               ChartSeries(name: "S3", values: [5, 6])])
        let xml = part(c).replacingOccurrences(of: "<c:idx val=\"1\"/><c:order val=\"1\"/>",
                                               with: "<c:idx val=\"1\"/><c:order val=\"1\"/><c:spPr><a:solidFill><a:srgbClr val=\"123456\"/></a:solidFill></c:spPr>")
        let old = try XCTUnwrap(readBack(xml))
        XCTAssertTrue(old.filtered.isEmpty)
        // Hide S2: it leaves the drawn series for the group's hidden list, its formulas in c15:formulaRef.
        let hid = ChartElements.hidden(old, 1)
        XCTAssertEqual(hid.series.map(\.name), ["S1", "S3"])
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: hid))
        XCTAssertTrue(r.writes.isEmpty)
        XCTAssertTrue(r.xml.contains("<c15:filteredBarSeries><c15:ser><c:idx val=\"1\"/><c:order val=\"1\"/>"), r.xml)
        XCTAssertTrue(r.xml.contains("<c15:sqref>Sheet1!$C$1</c15:sqref>"), r.xml)
        XCTAssertTrue(r.xml.contains("<c15:sqref>Sheet1!$C$2:$C$3</c15:sqref>"), r.xml)
        XCTAssertFalse(r.xml.contains("<c:f>Sheet1!$C$1</c:f>"), r.xml)
        XCTAssertEqual(r.xml.components(separatedBy: "<c:ser>").count - 1, 2)
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertEqual(back.series.map(\.name), ["S1", "S3"])
        XCTAssertEqual(back.series.map(\.values), [[1, 2], [5, 6]])
        XCTAssertEqual(back.filtered.map(\.series.name), ["S2"])
        XCTAssertEqual(back.filtered.map(\.at), [1])
        XCTAssertEqual(back.filtered.first?.series.values, [3, 4])
        XCTAssertEqual(ChartElements.pinned(back.series).map(\.autoIndex), [0, 2], "S3 keeps its colour while S2 is hidden")
        // Show it again: back between S1 and S3 with its own fill, its formulas in c:f.
        let shown = ChartElements.shown(back, 0)
        XCTAssertEqual(shown.series.map(\.name), ["S1", "S2", "S3"])
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: back, new: shown))
        XCTAssertFalse(r2.xml.contains("c15:filtered"), r2.xml)
        XCTAssertFalse(r2.xml.contains("c15:sqref"), r2.xml)
        let back2 = try XCTUnwrap(readBack(r2.xml))
        XCTAssertEqual(back2.series.map(\.name), ["S1", "S2", "S3"])
        XCTAssertTrue(back2.filtered.isEmpty)
        let sers = r2.xml.components(separatedBy: "<c:ser>").dropFirst()
        XCTAssertEqual(sers.map { String($0.prefix(37)) }, ["<c:idx val=\"0\"/><c:order val=\"0\"/><c:", "<c:idx val=\"1\"/><c:order val=\"1\"/><c:",
                                                            "<c:idx val=\"2\"/><c:order val=\"2\"/><c:"])
        XCTAssertTrue(sers.dropFirst().first!.contains("123456"), "S2's own fill came back with it")
        XCTAssertTrue(r2.xml.contains("<c:f>Sheet1!$C$1</c:f>"), r2.xml)
        // A new chart writes its hidden series the same way, and its workbook keeps their cells.
        let fresh = ChartXML.chartSpace(hid)
        XCTAssertTrue(fresh.hasPrefix("<?xml"), String(fresh.prefix(60)))
        XCTAssertTrue(fresh.contains("<c15:filteredBarSeries>"), fresh)
        let freshBack = try XCTUnwrap(readBack(fresh))
        XCTAssertEqual(freshBack.series.map(\.name), ["S1", "S3"])
        XCTAssertEqual(freshBack.filtered.map(\.series.name), ["S2"])
        XCTAssertEqual(freshBack.filtered.map(\.at), [1])
        let book = try XCTUnwrap(Xlsx.read(try ChartXML.workbook(hid)))
        XCTAssertEqual(book.sheets.first?.cells[CellAddress(row: 0, col: 2)]?.input, "S2")
    }

    func testTitleLegendAndDataPatchKeepsTheRest() throws {
        var old = Chart.sample(.column)
        old.title = "Sales"
        let xml = part(old)
        XCTAssertTrue(xml.contains("<c:style val=\"42\"/>"))
        var new = old
        new.title = "Revenue"
        new.legend = true; new.legendPosition = "r"
        new.categories = ["A", "B", "C", "D", "E"]
        new.series = [ChartSeries(name: "One", values: [1, 2, 3, 4, 5]), ChartSeries(name: "Two", values: [5, 4, nil, 2, 1]),
                      ChartSeries(name: "Three", values: [2, 2, 2, 2, 2])]
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertFalse(r.writes.isEmpty)
        XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"), "what the user did not touch stays")
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertEqual(back.title, "Revenue")
        XCTAssertEqual(back.legendPosition, "r")
        XCTAssertEqual(back.categories, new.categories)
        XCTAssertEqual(back.series.map(\.name), ["One", "Two", "Three"])
        XCTAssertEqual(back.series[1].values, [5, 4, nil, 2, 1])
        XCTAssertEqual(back.type, .column)
        // Fewer series, no title, no legend.
        var less = new
        less.title = nil; less.legend = false
        less.series = [new.series[0]]
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: new, new: less))
        let b2 = try XCTUnwrap(readBack(r2.xml))
        XCTAssertNil(b2.title)
        XCTAssertFalse(b2.legend)
        XCTAssertEqual(b2.series.count, 1)
        XCTAssertTrue(r2.xml.contains("<c:style val=\"42\"/>"))
    }

    func testTypeChangeKeepsTheDataAndTheRest() throws {
        let old = Chart.sample(.column)
        let xml = part(old)
        for type in [ChartType.bar, .line, .area, .pie, .doughnut, .scatter, .radar] {
            var new = old; new.type = type
            let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new), "\(type)")
            XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"))
            let back = try XCTUnwrap(readBack(r.xml), "\(type) reads")
            XCTAssertEqual(back.type, type)
            XCTAssertEqual(back.series[0].values, old.series[0].values, "\(type)")
            // And back again (a pie kept one series, so the others' cells are gone: that one is written fresh).
            if type.isPie { continue }
            let again = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: new, new: old))
            XCTAssertEqual(readBack(again.xml)?.type, .column)
        }
    }

    /// A pie turned into a column chart gets new axes; they say "no minor ticks" outright, as PowerPoint's own do.
    func testNewAxesStateTheirTickMarks() throws {
        let old = Chart.sample(.pie)
        var new = old; new.type = .column
        let r = try XCTUnwrap(ChartPartPatcher.patch(part(old), old: old, new: new))
        for axis in ["c:catAx", "c:valAx"] {
            let a = try XCTUnwrap(r.xml.range(of: "<\(axis)>"))
            let body = String(r.xml[a.upperBound...].prefix { _ in true })
            let end = try XCTUnwrap(body.range(of: "</\(axis)>"))
            let text = String(body[..<end.lowerBound])
            XCTAssertTrue(text.contains("<c:minorTickMark val=\"none\"/>"), axis)
            XCTAssertTrue(text.contains("<c:majorTickMark val=\"out\"/>"), axis)
            XCTAssertTrue(text.contains("<c:tickLblPos val=\"nextTo\"/>"), axis)
            XCTAssertLessThan(try XCTUnwrap(text.range(of: "<c:tickLblPos")).lowerBound, try XCTUnwrap(text.range(of: "<c:crossAx")).lowerBound)
        }
    }

    /// The deck path: a chart read from a file, edited, saved: one chart part (patched), one workbook, the new data.
    func testEditedFileChartSavesThroughItsOwnPart() throws {
        let deck = DeckController()
        deck.slides[0].shapes.removeAll()
        deck.addChart(.column)
        var (state, theme, package) = try Pptx.read(Pptx.write(deck))
        // Something of the file's own that this app does not model.
        let key = try XCTUnwrap(package.parts.keys.first { $0.hasPrefix("ppt/charts/") && $0.hasSuffix(".xml") && !$0.contains("_rels") })
        var xml = try XCTUnwrap(String(data: package.parts[key] ?? Data(), encoding: .utf8))
        let at = try XCTUnwrap(xml.range(of: "<c:chart>"))
        xml.replaceSubrange(at, with: "<c:style val=\"42\"/><c:chart>")
        package.parts[key] = Data(xml.utf8)
        let file = DeckController(); file.load(state, theme: theme, package: package)
        let shape = try XCTUnwrap(file.currentSlide.shapes.first { $0.chart != nil })
        var c = try XCTUnwrap(shape.chart)
        c.title = "Edited"; c.categories = ["x", "y"]; c.series = [ChartSeries(name: "S", values: [7, 8])]
        file.setChart(shape, c)
        let (back, backTheme, out) = try Pptx.read(Pptx.write(file))
        let got = DeckController(); got.load(back, theme: backTheme, package: out)
        let g = try XCTUnwrap(got.currentSlide.shapes.first { $0.chart != nil }?.chart)
        XCTAssertEqual(g.title, "Edited")
        XCTAssertEqual(g.categories, ["x", "y"])
        XCTAssertEqual(g.series[0].values, [7, 8])
        let parts = out.parts.keys.filter { $0.hasPrefix("ppt/charts/") && $0.hasSuffix(".xml") && !$0.contains("_rels") }
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(out.parts.keys.filter { $0.hasPrefix("ppt/embeddings/") }.count, 1)
        let text = String(data: out.parts[parts[0]] ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("<c:style val=\"42\"/>"), "the file's own styling is kept")
    }

    private func ser(_ idx: Int, _ col: String, _ name: String, _ vals: [Int]) -> String {
        let pts = vals.enumerated().map { "<c:pt idx=\"\($0.offset)\"><c:v>\($0.element)</c:v></c:pt>" }.joined()
        return "<c:ser><c:idx val=\"\(idx)\"/><c:order val=\"\(idx)\"/><c:tx><c:strRef><c:f>'資料'!$\(col)$1</c:f><c:strCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>\(name)</c:v></c:pt></c:strCache></c:strRef></c:tx><c:spPr><a:ln w=\"9525\"/></c:spPr><c:cat><c:strRef><c:f>'資料'!$A$2:$A$3</c:f><c:strCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>a</c:v></c:pt><c:pt idx=\"1\"><c:v>b</c:v></c:pt></c:strCache></c:strRef></c:cat><c:val><c:numRef><c:f>'資料'!$\(col)$2:$\(col)$3</c:f><c:numCache><c:formatCode>General</c:formatCode><c:ptCount val=\"2\"/>\(pts)</c:numCache></c:numRef></c:val></c:ser>"
    }

    /// A chart as PowerPoint writes it: two chart groups, a worksheet with its own name, a legend and a title.
    private var twoGroupPart: String {
        "<?xml version=\"1.0\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><c:chart><c:title><c:tx><c:rich><a:bodyPr/><a:p><a:r><a:rPr lang=\"en-US\" sz=\"2000\"/><a:t>T</a:t></a:r></a:p></c:rich></c:tx><c:overlay val=\"0\"/></c:title><c:autoTitleDeleted val=\"0\"/><c:plotArea><c:lineChart><c:grouping val=\"standard\"/>"
            + ser(0, "B", "S0", [1, 2]) + "<c:axId val=\"1\"/><c:axId val=\"2\"/></c:lineChart><c:lineChart><c:grouping val=\"standard\"/>"
            + ser(1, "C", "S1", [3, 4]) + "<c:axId val=\"3\"/><c:axId val=\"4\"/></c:lineChart><c:catAx><c:axId val=\"1\"/><c:axPos val=\"b\"/><c:crossAx val=\"2\"/></c:catAx><c:valAx><c:axId val=\"2\"/><c:axPos val=\"l\"/><c:crossAx val=\"1\"/></c:valAx><c:valAx><c:axId val=\"4\"/><c:axPos val=\"r\"/><c:crossAx val=\"3\"/></c:valAx><c:catAx><c:axId val=\"3\"/><c:delete val=\"1\"/><c:axPos val=\"b\"/><c:crossAx val=\"4\"/></c:catAx></c:plotArea><c:legend><c:legendPos val=\"b\"/></c:legend></c:chart></c:chartSpace>"
    }

    func testDataEditKeepsIdsSheetNameAndTheOtherSeries() throws {
        let xml = twoGroupPart
        let old = try XCTUnwrap(readBack(xml))
        var new = old
        new.categories = old.categories + ["c"]
        new.series = old.series.map { var x = $0; x.values.append(9); return x }
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r.xml.contains("'資料'!$B$2:$B$4"), "the file's own sheet and cells")
        XCTAssertFalse(r.xml.contains("Sheet1"))
        XCTAssertEqual(r.xml.components(separatedBy: "<c:idx val=\"0\"/>").count, 2)
        XCTAssertEqual(r.xml.components(separatedBy: "<c:idx val=\"1\"/>").count, 2)
        XCTAssertTrue(r.xml.contains("<c:legend>") && r.xml.contains("sz=\"2000\""), "legend and title stay")
        XCTAssertTrue(r.writes.allSatisfy { $0.sheet == "資料" })
    }

    func testDataEditKeepsAnUnnamedSeriesUnnamed() throws {
        let named = twoGroupPart
        var xml = named
        while let a = xml.range(of: "<c:tx>"), let b = xml.range(of: "</c:tx>", range: a.upperBound ..< xml.endIndex) {
            xml.removeSubrange(a.lowerBound ..< b.upperBound)
        }
        let old = try XCTUnwrap(readBack(xml))
        var new = old
        new.categories = old.categories + ["c"]
        new.series = old.series.map { var x = $0; x.values.append(9); return x }
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertFalse(r.xml.contains("<c:tx>"), "no name invented for a series the file left unnamed")
        // A name the user typed is written.
        new.series[0].name = "Sales"
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r2.xml.contains("Sales"))
    }

    func testNewTitleCarriesItsHostDefaultStyle() throws {
        let bare = "<c:chartSpace><c:chart><c:autoTitleDeleted val=\"1\"/><c:plotArea><c:barChart/></c:plotArea></c:chart></c:chartSpace>"
        let ppt = ChartPartPatch.title(bare, .set("T"), style: .powerPoint)
        XCTAssertTrue(ppt.contains("<a:defRPr sz=\"1862\" b=\"0\""), "PowerPoint: 18.6 pt regular")
        XCTAssertTrue(ppt.contains("<a:lumMod val=\"65000\"/><a:lumOff val=\"35000\"/>"), "tx1 at 65 %")
        let xl = ChartPartPatch.title(bare, .set("T"))
        XCTAssertTrue(xl.contains("<a:defRPr sz=\"1400\" b=\"0\""), "Excel: 14 pt regular")
        XCTAssertTrue(ppt.contains("<a:t>T</a:t>") && ppt.contains("autoTitleDeleted val=\"0\""))
        // An existing title keeps its own look.
        let own = "<c:chartSpace><c:chart><c:title><c:tx><c:rich><a:p><a:r><a:rPr sz=\"3000\"/><a:t>Old</a:t></a:r></a:p></c:rich></c:tx></c:title><c:plotArea><c:barChart/></c:plotArea></c:chart></c:chartSpace>"
        let kept = ChartPartPatch.title(own, .set("New"), style: .powerPoint)
        XCTAssertTrue(kept.contains("sz=\"3000\"") && !kept.contains("1862"))
    }

    /// The Edit Data pane's four buttons, as it applies them, against a file chart.
    func testEditDataPaneButtonsOnAFileChart() throws {
        let xml = twoGroupPart
        let old = try XCTUnwrap(readBack(xml))
        func idxs(_ x: String) -> [String] {
            x.components(separatedBy: "<c:idx val=\"").dropFirst().map { String($0.prefix(while: { $0 != "\"" })) }
        }
        // Add Series: a fresh id, its own column in the file's sheet, the others untouched.
        var add = old
        add.series.append(ChartSeries(name: "Series 2", values: Array(repeating: nil, count: add.categories.count)))
        let a = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: add))
        XCTAssertEqual(Set(idxs(a.xml)).count, idxs(a.xml).count, "ids stay unique")
        XCTAssertEqual(idxs(a.xml).count, 3)
        XCTAssertTrue(a.xml.contains("Series 2"))
        XCTAssertTrue(a.writes.allSatisfy { $0.sheet == "資料" })
        XCTAssertEqual(readBack(a.xml)?.series.count, 2)
        // Add Row, then Remove Row.
        var row = old
        row.categories.append("Category 3")
        for i in row.series.indices { row.series[i].values.append(nil) }
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: row))
        XCTAssertEqual(readBack(r.xml)?.categories.count, old.categories.count + 1)
        var less = old
        less.categories.removeLast()
        for i in less.series.indices { less.series[i].values.removeLast() }
        let l = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: less))
        XCTAssertEqual(readBack(l.xml)?.categories.count, old.categories.count - 1)
        XCTAssertTrue(l.xml.contains("<c:legend>"), "legend stays")
        // Remove Series: from a two-series chart back to one.
        let two = try XCTUnwrap(readBack(a.xml))
        var one = two
        one.series.removeLast()
        let o = try XCTUnwrap(ChartPartPatcher.patch(a.xml, old: two, new: one))
        XCTAssertEqual(readBack(o.xml)?.series.count, 1)
        XCTAssertEqual(Set(idxs(o.xml)).count, idxs(o.xml).count)
    }

    /// A file pie chart becomes a column chart, keeps its series, and can take more series after.
    func testPieFileChartBecomesColumnAndGrows() throws {
        var pie = Chart(type: .pie, categories: ["a", "b", "c"], series: [ChartSeries(name: "Share", values: [1, 2, 3])])
        pie.title = "Pie"
        let xml = part(pie)
        let old = try XCTUnwrap(readBack(xml))
        XCTAssertEqual(old.type, .pie)
        var col = old.converted(to: .column)
        let c1 = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: col))
        let back = try XCTUnwrap(readBack(c1.xml))
        XCTAssertEqual(back.type, .column)
        XCTAssertEqual(back.series.map(\.values), [[1, 2, 3]])
        XCTAssertEqual(back.series.map(\.name), ["Share"])
        XCTAssertTrue(c1.xml.contains("<c:style val=\"42\"/>"), "the file's own part, not a fresh chart")
        col.series.append(ChartSeries(name: "More", values: [4, 5, 6]))
        let c2 = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: col))
        let b2 = try XCTUnwrap(readBack(c2.xml))
        XCTAssertEqual(b2.series.map(\.values), [[1, 2, 3], [4, 5, 6]])
        XCTAssertEqual(b2.series.map(\.name), ["Share", "More"])
        XCTAssertEqual(Set(c2.xml.components(separatedBy: "<c:idx val=\"").dropFirst().map { $0.prefix(while: { $0 != "\"" }) }).count, 2)
    }

    func testLegendPositionChangeOnAFileChart() throws {
        var c = Chart(type: .column, categories: ["a", "b"], series: [ChartSeries(name: "S", values: [1, 2])])
        c.legend = true; c.legendPosition = "r"
        let xml = part(c)
        let old = try XCTUnwrap(readBack(xml))
        for pos in ["t", "l", "b"] {
            var new = old; new.legendPosition = pos
            let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
            XCTAssertEqual(readBack(r.xml)?.legendPosition, pos)
            XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"))
        }
    }

    /// Add Chart Element: category gridlines, a hidden category axis and an overlaid title save into the file's part
    /// and read back, the rest untouched.
    func testAddChartElementEditsOnAFileChart() throws {
        var c = Chart(type: .column, categories: ["a", "b"], series: [ChartSeries(name: "S", values: [1, 2])])
        c.title = "T"
        let xml = part(c)
        let old = try XCTUnwrap(readBack(xml))
        XCTAssertFalse(old.categoryGrid); XCTAssertFalse(old.categoryAxisDeleted); XCTAssertFalse(old.titleOverlay)
        var new = old
        ChartElements.setGrid(&new, lines: .vertical, true)
        ChartElements.setAxis(&new, .horizontal, shown: false)
        ChartElements.setTitle(&new, .overlay)
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertTrue(back.categoryGrid); XCTAssertTrue(back.categoryAxisDeleted); XCTAssertTrue(back.titleOverlay)
        XCTAssertFalse(back.valueAxisDeleted)
        XCTAssertEqual(back.title, "T")
        XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"))
        // And back off again.
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: back, new: old))
        let back2 = try XCTUnwrap(readBack(r2.xml))
        XCTAssertFalse(back2.categoryGrid); XCTAssertFalse(back2.categoryAxisDeleted); XCTAssertFalse(back2.titleOverlay)
    }

    /// Gridlines added to a file chart carry a line: the chart's own gridlines' look, else Office's light grey one.
    /// (PowerPoint prints a bare `c:majorGridlines` as a dark 0.5 pt line: chart-fonts slide 2.)
    func testAddedGridlinesTakeTheChartsGridlineLook() throws {
        func gridlines(_ xml: String) -> [String] {
            xml.components(separatedBy: "<c:majorGridlines").dropFirst().map { $0.components(separatedBy: "</c:majorGridlines>")[0] }
        }
        let c = Chart(type: .column, categories: ["a", "b"], series: [ChartSeries(name: "S", values: [1, 2])])
        let xml = part(c).replacingOccurrences(of: "<a:lumMod val=\"15000\"/><a:lumOff val=\"85000\"/>", with: "<a:lumMod val=\"25000\"/><a:lumOff val=\"75000\"/>")
        let old = try XCTUnwrap(readBack(xml))
        XCTAssertTrue(old.valueGrid); XCTAssertFalse(old.categoryGrid)
        var new = old
        ChartElements.setGrid(&new, lines: .vertical, true)
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        let both = gridlines(r.xml)
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual(both[0], both[1], "the category gridlines look like the value ones")
        XCTAssertTrue(both[1].contains("<a:lumMod val=\"25000\"/>"))
        // No gridlines to copy: Office's new ones, 0.75 pt in the text colour at 15 %.
        var none = old
        none.valueGrid = false
        let bare = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: none))
        XCTAssertTrue(gridlines(bare.xml).isEmpty)
        let backBare = try XCTUnwrap(readBack(bare.xml))
        var both2 = backBare
        both2.valueGrid = true; both2.categoryGrid = true
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(bare.xml, old: backBare, new: both2))
        let lines = gridlines(r2.xml)
        XCTAssertEqual(lines.count, 2)
        for l in lines {
            XCTAssertTrue(l.contains("<a:ln") && l.contains("w=\"9525\"") && l.contains("<a:schemeClr val=\"tx1\"><a:lumMod val=\"15000\"/><a:lumOff val=\"85000\"/>"), l)
        }
        XCTAssertTrue(try XCTUnwrap(readBack(r2.xml)).categoryGrid)
    }

    /// A fresh chart's own writer keeps the same three.
    func testFreshChartWritesCategoryGridAndOverlay() throws {
        var c = Chart(type: .column, categories: ["a", "b"], series: [ChartSeries(name: "S", values: [1, 2])])
        c.title = "T"; c.titleOverlay = true; c.categoryGrid = true
        let back = try XCTUnwrap(readBack(ChartXML.chartSpace(c)))
        XCTAssertTrue(back.categoryGrid); XCTAssertTrue(back.titleOverlay)
    }

    /// On a bar chart the horizontal axis and the vertical gridlines are the value side.
    func testChartElementsMapBarAxesAndOfficeChoices() {
        var bar = Chart(type: .bar, categories: ["a"], series: [ChartSeries(name: "S", values: [1])])
        ChartElements.setAxis(&bar, .horizontal, shown: false)
        XCTAssertTrue(bar.valueAxisDeleted); XCTAssertFalse(bar.categoryAxisDeleted)
        ChartElements.setGrid(&bar, lines: .horizontal, true)
        XCTAssertTrue(bar.categoryGrid)
        ChartElements.setAxisTitle(&bar, .vertical, true)
        XCTAssertEqual(bar.categoryAxisTitle, "Axis Title"); XCTAssertNil(bar.valueAxisTitle)
        XCTAssertEqual(ChartElements.labelPlaces(bar).map { $0.1 }, ["ctr", "inEnd", "inBase", "outEnd"])
        bar.stacked = true
        XCTAssertFalse(ChartElements.labelPlaces(bar).map { $0.1 }.contains("outEnd"))
        ChartElements.setLabels(&bar, shown: true, at: "inEnd")
        XCTAssertTrue(bar.dataLabels); XCTAssertEqual(ChartElements.labelPlace(bar), "inEnd")
        ChartElements.setTitle(&bar, .above)
        XCTAssertEqual(bar.title, "S"); XCTAssertFalse(bar.titleOverlay)
        ChartElements.setTable(&bar, .noKeys)
        XCTAssertEqual(ChartElements.tablePlace(bar), .noKeys)
        ChartElements.setLegend(&bar, "b")
        XCTAssertTrue(bar.legend); XCTAssertEqual(bar.legendPosition, "b")
        ChartElements.setLegend(&bar, nil)
        XCTAssertFalse(bar.legend)
    }

    /// Switch Row/Column: the part reads the same cells the other way (no workbook change), keeps the series' looks and
    /// the rest, and switching back gives the first references again.
    func testSwitchRowColumnOnAFileChart() throws {
        let c = Chart(type: .column, categories: ["a", "b", "c"],
                      series: [ChartSeries(name: "S1", values: [1, 2, 3]), ChartSeries(name: "S2", values: [4, 5, 6])])
        let xml = part(c)
        let old = try XCTUnwrap(readBack(xml))
        XCTAssertTrue(ChartElements.canSwitch(old))
        let new = ChartElements.switched(old)
        XCTAssertEqual(new.categories, ["S1", "S2"])
        XCTAssertEqual(new.series.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(new.series.map(\.values), [[1, 4], [2, 5], [3, 6]])
        XCTAssertTrue(ChartElements.isSwitch(old, new))
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r.writes.isEmpty)
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertEqual(back.categories, new.categories)
        XCTAssertEqual(back.series.map(\.name), new.series.map(\.name))
        XCTAssertEqual(back.series.map(\.values), new.series.map(\.values))
        XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"))
        // Series "a" reads row 2 across the old value columns, named by A2, over the old name cells B1:C1.
        XCTAssertTrue(r.xml.contains("Sheet1!$B$2:$C$2"), r.xml)
        XCTAssertTrue(r.xml.contains("Sheet1!$A$2<"), r.xml)
        XCTAssertTrue(r.xml.contains("Sheet1!$B$1:$C$1"), r.xml)
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: back, new: ChartElements.switched(back)))
        XCTAssertTrue(r2.writes.isEmpty)
        let again = try XCTUnwrap(readBack(r2.xml))
        XCTAssertEqual(again.series.map(\.values), old.series.map(\.values))
        XCTAssertTrue(r2.xml.contains("Sheet1!$B$2:$B$4"), r2.xml)
        XCTAssertEqual(r2.xml.components(separatedBy: "<c:ser>").count - 1, 2)
    }

    func testSelectDataMovesAndRemovesSeriesWithTheirOwnNodes() throws {
        let c = Chart(type: .column, categories: ["a", "b"],
                      series: [ChartSeries(name: "S1", values: [1, 2]), ChartSeries(name: "S2", values: [3, 4]),
                               ChartSeries(name: "S3", values: [5, 6])])
        // S2 gets a fill of its own, which must travel with it.
        let xml = part(c).replacingOccurrences(of: "<c:idx val=\"1\"/><c:order val=\"1\"/>",
                                               with: "<c:idx val=\"1\"/><c:order val=\"1\"/><c:spPr><a:solidFill><a:srgbClr val=\"123456\"/></a:solidFill></c:spPr>")
        XCTAssertTrue(xml.contains("123456"))
        let old = try XCTUnwrap(readBack(xml))
        // Move S3 up: S1, S3, S2.
        let up = ChartElements.moved(old, 2, by: -1)
        XCTAssertEqual(ChartElements.picked(old, up), [0, 2, 1])
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: up))
        XCTAssertTrue(r.writes.isEmpty)
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertEqual(back.series.map(\.name), ["S1", "S3", "S2"])
        XCTAssertEqual(back.series.map(\.values), [[1, 2], [5, 6], [3, 4]])
        XCTAssertEqual(ChartElements.pinned(back.series).map(\.autoIndex), [0, 2, 1], "each series keeps its number, so its colour")
        let ids = r.xml.components(separatedBy: "<c:ser>").dropFirst().map { $0.prefix(40) }
        XCTAssertEqual(ids.map { String($0.prefix(37)) }, ["<c:idx val=\"0\"/><c:order val=\"0\"/><c:", "<c:idx val=\"2\"/><c:order val=\"1\"/><c:",
                                                           "<c:idx val=\"1\"/><c:order val=\"2\"/><c:"])
        XCTAssertTrue(r.xml.components(separatedBy: "<c:ser>").last!.contains("123456"), "S2's own fill moved with it")
        // Remove S1: S3, S2, each with its own cells.
        let gone = ChartElements.removed(back, 0)
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: back, new: gone))
        XCTAssertTrue(r2.writes.isEmpty)
        let back2 = try XCTUnwrap(readBack(r2.xml))
        XCTAssertEqual(back2.series.map(\.name), ["S3", "S2"])
        XCTAssertEqual(back2.series.map(\.values), [[5, 6], [3, 4]])
        XCTAssertTrue(r2.xml.contains("Sheet1!$D$2:$D$3"), r2.xml)
        XCTAssertFalse(r2.xml.contains("Sheet1!$B$2:$B$3"), r2.xml)
        // Anything else in the data is not a pick.
        var edited = up; edited.series[1].values[0] = 9
        XCTAssertNil(ChartElements.picked(old, edited))
    }

    func testTypeChangeKeepsIdsCellsAndTheSecondAxis() throws {
        var xml = twoGroupPart
        xml = xml.replacingOccurrences(of: "<c:lineChart>", with: "<c:barChart><c:barDir val=\"col\"/>", options: [], range: xml.range(of: "<c:lineChart>"))
        xml = xml.replacingOccurrences(of: "</c:lineChart>", with: "</c:barChart>", options: [], range: xml.range(of: "</c:lineChart>"))
        var old = try XCTUnwrap(readBack(xml))
        old.type = .column
        var new = old; new.type = .line
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r.writes.isEmpty, "a type change leaves the workbook alone")
        XCTAssertTrue(r.xml.contains("'資料'!$B$2:$B$3"))
        XCTAssertTrue(r.xml.contains("<c:legend>"))
        XCTAssertEqual(r.xml.components(separatedBy: "<c:idx val=\"1\"/>").count, 2)
        XCTAssertTrue(r.xml.contains("<c:axId val=\"4\"/><c:axPos val=\"r\"/>") || r.xml.contains("<c:axPos val=\"r\"/>"), "the second value axis stays at the right")
    }

    func testWorkbookEditKeepsASecondSheetAndAFormula() throws {
        let book = Workbook(sheets: [Worksheet(name: "資料"), Worksheet(name: "Notes")])
        book.sheets[0].cells[CellAddress(row: 0, col: 1)] = Cell(input: "S0", value: .text("S0"))
        book.sheets[0].cells[CellAddress(row: 1, col: 1)] = Cell(input: "1", value: .number(1))
        book.sheets[1].cells[CellAddress(row: 0, col: 0)] = Cell(input: "7", value: .number(7))
        book.sheets[1].cells[CellAddress(row: 1, col: 0)] = Cell(input: "=A1*2")
        let data = try Xlsx.write(book)
        let writes = [ChartPartPatcher.CellWrite(sheet: "資料", row: 1, col: 1, value: .number(5)),
                      ChartPartPatcher.CellWrite(sheet: "資料", row: 2, col: 1, value: .number(6))]
        let out = try XCTUnwrap(ChartPartPatcher.apply(writes, to: data))
        let back = try Xlsx.read(out)
        XCTAssertEqual(back.sheets.map(\.name), ["資料", "Notes"])
        XCTAssertEqual(back.sheets[0].cells[CellAddress(row: 1, col: 1)]?.value, .number(5))
        XCTAssertEqual(back.sheets[0].cells[CellAddress(row: 2, col: 1)]?.value, .number(6))
        XCTAssertEqual(back.sheets[1].cells[CellAddress(row: 1, col: 0)]?.input, "=A1*2", "the formula is still a formula")
        XCTAssertEqual(back.sheets[1].cells[CellAddress(row: 0, col: 0)]?.value, .number(7))
    }

    /// Format pane: a bar chart's value axis bounds, unit and order, its category order, and a series' fill and border,
    /// saved into the part with the rest kept; automatic again takes them back out.
    func testFormatPaneEditsOnAFileChart() throws {
        let c = Chart(type: .bar, categories: ["a", "b"], series: [ChartSeries(name: "S", values: [1, 2]), ChartSeries(name: "T", values: [3, 4])])
        let xml = part(c)
        func read(_ x: String) -> Chart? {
            guard let n = XNode.parse(Data(x.utf8)) else { return nil }
            return ChartXML.read(ChartXML.canonical(n), color: { f in
                f.first("a:srgbClr")?["val"].flatMap { Int($0, radix: 16) }.map { Color(Int64(0xFF00_0000) | Int64($0)) }
            })
        }
        let old = try XCTUnwrap(read(xml))
        var new = old
        new.valueMin = 0; new.valueMax = 10; new.valueStep = 2.5; new.valueReversed = true; new.categoryReversed = true
        ChartFormat.setFill(&new, 1, Color(0xFF12_3456))
        ChartFormat.setBorder(&new, 0, Color(0xFFFF_0000), width: 2)
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"))
        XCTAssertTrue(r.writes.isEmpty)
        XCTAssertTrue(r.xml.contains("<c:majorUnit val=\"2.5\"/>"), "the major unit")
        XCTAssertTrue(r.xml.contains("<c:orientation val=\"maxMin\"/><c:max val=\"10\"/><c:min val=\"0\"/>"), "schema order in c:scaling")
        let back = try XCTUnwrap(read(r.xml))
        XCTAssertEqual(back.valueMin, 0); XCTAssertEqual(back.valueMax, 10); XCTAssertEqual(back.valueStep, 2.5)
        XCTAssertTrue(back.valueReversed); XCTAssertTrue(back.categoryReversed)
        XCTAssertEqual(back.series[1].color, Color(0xFF12_3456))
        XCTAssertEqual(back.series[0].outline, Color(0xFFFF_0000)); XCTAssertEqual(back.series[0].outlineWidth, 2)
        XCTAssertNil(back.series[1].outline)
        // Automatic again: bounds and unit gone, the order forward, the fill the style's, the border none.
        var auto = back
        auto.valueMin = nil; auto.valueMax = nil; auto.valueStep = nil; auto.valueReversed = false; auto.categoryReversed = false
        ChartFormat.setFill(&auto, 1, nil)
        ChartFormat.setBorder(&auto, 0, nil)
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: back, new: auto))
        XCTAssertFalse(r2.xml.contains("c:majorUnit")); XCTAssertFalse(r2.xml.contains("<c:max ")); XCTAssertFalse(r2.xml.contains("maxMin"))
        XCTAssertFalse(r2.xml.contains("123456"))
        let back2 = try XCTUnwrap(read(r2.xml))
        XCTAssertNil(back2.series[0].outline)
        // A fresh chart's own writer saves the same.
        let fresh = try XCTUnwrap(read(ChartXML.chartSpace(new)))
        XCTAssertEqual(fresh.valueMax, 10); XCTAssertTrue(fresh.valueReversed); XCTAssertTrue(fresh.categoryReversed)
        XCTAssertEqual(fresh.series[0].outline, Color(0xFFFF_0000)); XCTAssertEqual(fresh.series[0].outlineWidth, 2)
    }

    func testFormatPaneFontSizesOnAFileChart() throws {
        var c = Chart(type: .column, categories: ["a", "b"], series: [ChartSeries(name: "S", values: [1, 2])])
        c.title = "Sales"; c.legend = true
        // The file's title states its own run size and face: the size changes, the face stays.
        let xml = part(c).replacingOccurrences(of: "<a:rPr lang=\"en-US\"/><a:t>Sales", with: "<a:rPr lang=\"en-US\" sz=\"1400\"><a:latin typeface=\"Georgia\"/></a:rPr><a:t>Sales")
        XCTAssertTrue(xml.contains("Georgia"))
        let old = try XCTUnwrap(readBack(xml))
        var new = old
        ChartFormat.setSize(&new, ChartFormat.chartTitle, 24)
        ChartFormat.setSize(&new, ChartFormat.legend, 9)
        ChartFormat.setSize(&new, ChartFormat.valueAxis, 10)
        ChartFormat.setSize(&new, ChartFormat.categoryAxis, 16)
        ChartFormat.setSize(&new, ChartFormat.chartArea, 13)
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r.xml.contains("<c:style val=\"42\"/>"))
        XCTAssertTrue(r.xml.contains("Georgia"), "the title's face stays")
        XCTAssertFalse(r.xml.contains("sz=\"1400\""), "the title run takes the new size")
        XCTAssertTrue(r.xml.contains("</c:txPr><c:crossAx"), "an axis' text goes ahead of c:crossAx")
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertEqual(back.titleSize, 24); XCTAssertEqual(back.legendSize, 9)
        XCTAssertEqual(back.valueLabelSize, 10); XCTAssertEqual(back.categoryLabelSize, 16); XCTAssertEqual(back.textSize, 13)
        XCTAssertEqual(ChartFormat.size(back, ChartFormat.legend), 9)
        XCTAssertEqual(ChartFormat.size(back, ChartFormat.chartArea), 13)
        // A fresh chart's own writer saves the same.
        let fresh = try XCTUnwrap(readBack(ChartXML.chartSpace(new)))
        XCTAssertEqual(fresh.titleSize, 24); XCTAssertEqual(fresh.legendSize, 9)
        XCTAssertEqual(fresh.valueLabelSize, 10); XCTAssertEqual(fresh.categoryLabelSize, 16); XCTAssertEqual(fresh.textSize, 13)
        // A pie offers the chart's text, title and legend.
        var pie = Chart(type: .pie, categories: ["a"], series: [ChartSeries(name: "S", values: [1])])
        pie.title = "P"; pie.legend = true
        XCTAssertEqual(ChartFormat.elements(pie).map(\.0), [ChartFormat.chartArea, ChartFormat.chartTitle, ChartFormat.legend])
    }

    func testColumnCategoriesInReverseOrderKeepTheirData() throws {
        var c = Chart(type: .column, categories: ["a", "b", "c"], series: [ChartSeries(name: "S", values: [1, 2, 3])])
        c.series[0].cellLabels = [0: "first"]
        XCTAssertTrue(ChartFormat.canReverseCategories(c))
        let xml = part(c)
        let old = try XCTUnwrap(readBack(xml))
        var new = old
        new.categoryReversed = true
        let r = try XCTUnwrap(ChartPartPatcher.patch(xml, old: old, new: new))
        XCTAssertTrue(r.writes.isEmpty)
        // Read back, the data stays in its own order (an edit or save must not reverse the cells) ...
        let back = try XCTUnwrap(readBack(r.xml))
        XCTAssertTrue(back.categoryReversed)
        XCTAssertEqual(back.categories, ["a", "b", "c"]); XCTAssertEqual(back.series[0].values, [1, 2, 3])
        // ... and only the drawing runs right to left, the first point's own settings following it.
        let drawn = back.drawnRightToLeft()
        XCTAssertEqual(drawn.categories, ["c", "b", "a"]); XCTAssertEqual(drawn.series[0].values, [3, 2, 1])
        XCTAssertFalse(drawn.categoryReversed)
        // A data edit on the reversed chart writes the cells in their own order.
        var edited = back
        edited.series[0].values = [1, 2, 4]
        let r2 = try XCTUnwrap(ChartPartPatcher.patch(r.xml, old: back, new: edited))
        XCTAssertEqual(try XCTUnwrap(readBack(r2.xml)).series[0].values, [1, 2, 4])
        var mine = c; mine.categoryReversed = true
        XCTAssertEqual(mine.drawnRightToLeft().series[0].cellLabels, [2: "first"])
    }
}
