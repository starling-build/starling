import XCTest
import OfficeText
@testable import OfficeApp

/// W-OB-5: Chart Design > Chart Styles in Word. A style writes into the chart part what Word writes for it (the table
/// is Word's own output), takes out what the style does not show, is one undo step and is ticked as current after.
final class WordChartStylesTests: XCTestCase {
    private func inserted(_ type: ChartType) throws -> (RichDocumentController, ImageAttachment, Chart) {
        WriterCharts.installHooks()
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        c.onKeptPartChange = { [unowned c] path, data in WordChartEdit.partChanged(path, data, in: c.document) }
        XCTAssertTrue(WordChartInsert.insert(type, into: c))
        let i = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image != nil || !$0.inlineImages.isEmpty })
        let image = try XCTUnwrap(WordChartEdit.image(c.document, index: i, inline: c.document.paragraphs[i].inlineImages.keys.first))
        let chart = try XCTUnwrap(WordChartEdit.chart(image, in: c.document))
        return (c, image, chart)
    }

    private func part(_ c: RichDocumentController, _ image: ImageAttachment) throws -> XNode {
        try XCTUnwrap(XNode.parse(try XCTUnwrap(c.document.keptParts[try XCTUnwrap(WordChartEdit.partPath(image))])))
    }

    func testColumnStylesAreWordsAndUndo() throws {
        let (c, image, chart) = try inserted(.column)
        let styles = WordChartEdit.styles(of: image, chart: chart, in: c)
        XCTAssertEqual(styles.map(\.name), (1 ... 14).map { "Style \($0)" })
        let before = c.document.keptParts[try XCTUnwrap(WordChartEdit.partPath(image))]

        // Word's Style 2 (202): wide gaps, value labels at the bars' ends, no value axis, gridlines from the categories.
        styles[1].apply()
        var space = try part(c, image)
        var plot = try XCTUnwrap(space.first("c:chart")?.first("c:plotArea"))
        var bar = try XCTUnwrap(plot.first("c:barChart"))
        XCTAssertEqual(bar.first("c:gapWidth")?["val"], "444")
        XCTAssertEqual(bar.first("c:overlap")?["val"], "-90")
        XCTAssertEqual(plot.first("c:valAx")?.first("c:delete")?["val"], "1")
        XCTAssertNil(plot.first("c:valAx")?.first("c:majorGridlines"))
        XCTAssertNotNil(plot.first("c:catAx")?.first("c:majorGridlines"))
        XCTAssertEqual(bar.all("c:ser").first?.first("c:dLbls")?.first("c:showVal")?["val"], "1")
        // The series keep the palette's colours, in order, and the schema's order of children.
        let fills = bar.all("c:ser").map { $0.first("c:spPr")?.descendant("a:schemeClr")?["val"] }
        XCTAssertEqual(fills.first, "accent1")
        XCTAssertEqual(fills.dropFirst().first, "accent2")
        let names = bar.children.map(\.name)
        XCTAssertLessThan(names.lastIndex(of: "c:ser")!, names.firstIndex(of: "c:gapWidth")!)
        XCTAssertLessThan(names.firstIndex(of: "c:gapWidth")!, names.firstIndex(of: "c:axId")!)
        XCTAssertEqual(WordChartEdit.styles(of: image, chart: try XCTUnwrap(WriterCharts.chart(image.id)), in: c).firstIndex { $0.current }, 1,
                       "Style 2 ticked")

        // Word's style part, so its gallery ticks Style 2: word/charts/styleN.xml (N the chart's number), id 202,
        // reached from the chart's relationships, with its content type.
        let path = try XCTUnwrap(WordChartEdit.partPath(image))
        let relsPath = path.replacingAll("charts/", with: "charts/_rels/") + ".rels"
        let relsBefore = c.document.keptParts[relsPath]
        let stylePath = path.replacingAll("charts/chart", with: "charts/style")
        let style = try XCTUnwrap(XNode.parse(try XCTUnwrap(c.document.keptParts[stylePath])))
        XCTAssertEqual(style.name, "cs:chartStyle")
        XCTAssertEqual(style["id"], "202")
        XCTAssertEqual(style.children.count, 31)
        XCTAssertEqual(c.document.keptPartTypes[stylePath], "application/vnd.ms-office.chartstyle+xml")
        let rels = try XCTUnwrap(XNode.parse(try XCTUnwrap(c.document.keptParts[relsPath]))).relationships()
        XCTAssertEqual(rels.filter { $0["Type"] == WordChartStyles.styleRelType }.map { $0["Target"] }, [String(stylePath.split(separator: "/").last!)])
        XCTAssertEqual(Set(rels.compactMap { $0["Id"] }).count, rels.count)

        // Style 1 (201) back: the value axis and its gridlines return, the labels go.
        styles[0].apply()
        space = try part(c, image)
        plot = try XCTUnwrap(space.first("c:chart")?.first("c:plotArea"))
        bar = try XCTUnwrap(plot.first("c:barChart"))
        XCTAssertEqual(bar.first("c:gapWidth")?["val"], "219")
        XCTAssertEqual(plot.first("c:valAx")?.first("c:delete")?["val"], "0")
        XCTAssertNotNil(plot.first("c:valAx")?.first("c:majorGridlines"))
        XCTAssertNil(plot.first("c:catAx")?.first("c:majorGridlines"))
        XCTAssertNil(bar.all("c:ser").first?.first("c:dLbls"))

        XCTAssertEqual(try XCTUnwrap(XNode.parse(try XCTUnwrap(c.document.keptParts[stylePath])))["id"], "201")
        XCTAssertEqual(c.document.keptParts[relsPath], relsBefore, "the style part reused, no second relationship")

        c.undo(); c.undo()
        XCTAssertNil(c.document.keptParts[stylePath])
        XCTAssertEqual(XNode.parse(try XCTUnwrap(c.document.keptParts[relsPath]))?.relationships().count, 1)
        XCTAssertEqual(c.document.keptParts[try XCTUnwrap(WordChartEdit.partPath(image))], before, "each style one undo step")
    }

    func testPieStylesColourEverySliceAndDropTheLegend() throws {
        let (c, image, chart) = try inserted(.pie)
        let styles = WordChartEdit.styles(of: image, chart: chart, in: c)
        XCTAssertEqual(styles.count, 12)
        for (k, s) in styles.enumerated() {
            s.apply()
            let space = try part(c, image)
            let ser = try XCTUnwrap(space.descendant("c:pieChart")?.first("c:ser"))
            let n = chart.categories.count
            let dpts = ser.all("c:dPt")
            XCTAssertEqual(dpts.count, n, "Style \(k + 1): a c:dPt per slice")
            XCTAssertEqual(dpts.map { $0.first("c:idx")?["val"] }, (0 ..< n).map { String($0) })
            XCTAssertEqual(dpts.first?.descendant("a:schemeClr")?["val"], "accent1")
            let row = try XCTUnwrap(WordChartStyles.pie[WordChartStyles.ids(.pie)[k]])
            let dropsLegend = row.contains { $0.0 == "legend" && $0.1 == nil }
            XCTAssertEqual(space.first("c:chart")?.first("c:legend") == nil, dropsLegend, "Style \(k + 1) legend")
        }
    }

    /// Every kind the app inserts has Word's gallery (sizes from Word's lab: the style values each kind starts at, cut
    /// where a value writes what another kind's Style 1 writes), and each style picked is the one ticked after, the
    /// style part included (Word's pie Style 1 and Style 12 write the same chart part: the style part tells them apart).
    func testEveryKindOffersWordsGalleryAndTicksThePick() throws {
        let sizes: [(ChartType, Int)] = [(.column, 14), (.bar, 11), (.line, 13), (.pie, 12), (.area, 10), (.scatter, 11),
                                         (.doughnut, 11), (.radar, 5)]
        for (type, n) in sizes {
            let (c, image, _) = try inserted(type)
            XCTAssertEqual(WordChartEdit.styles(of: image, chart: try XCTUnwrap(WriterCharts.chart(image.id)), in: c).count, n, type.name)
            for k in [n - 1, 0] {
                WordChartEdit.styles(of: image, chart: try XCTUnwrap(WriterCharts.chart(image.id)), in: c)[k].apply()
                let now = WordChartEdit.styles(of: image, chart: try XCTUnwrap(WriterCharts.chart(image.id)), in: c)
                XCTAssertEqual(now.firstIndex { $0.current }, k, "\(type.name) Style \(k + 1) ticked")
            }
        }
    }

    /// Word's line Style 13 gives each series its own marker, in Word's order of automatic markers.
    func testLineStyle13MarksEachSeriesInWordsOrder() throws {
        let (c, image, chart) = try inserted(.line)
        WordChartEdit.styles(of: image, chart: chart, in: c)[12].apply()
        let line = try XCTUnwrap(try part(c, image).descendant("c:lineChart"))
        let symbols = line.all("c:ser").map { $0.first("c:marker")?.first("c:symbol")?["val"] }
        XCTAssertEqual(Array(symbols.prefix(3)), ["diamond", "square", "triangle"])
    }

    /// A kind Word's lab has no table for (stacked column) offers no styles rather than a wrong gallery.
    func testStackedColumnOffersNoStyles() throws {
        let (c, image, chart) = try inserted(.column)
        let path = try XCTUnwrap(WordChartEdit.partPath(image))
        let xml = String(decoding: try XCTUnwrap(c.document.keptParts[path]), as: UTF8.self)
        let stacked = xml.replacingAll("<c:grouping val=\"clustered\"/>", with: "<c:grouping val=\"stacked\"/>")
        XCTAssertNotEqual(stacked, xml)
        c.setKeptParts([(path, Data(stacked.utf8))], label: "test")
        XCTAssertTrue(WordChartEdit.styles(of: image, chart: chart, in: c).isEmpty)
    }
}
