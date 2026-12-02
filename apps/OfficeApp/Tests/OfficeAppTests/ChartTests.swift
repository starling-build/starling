import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

final class ChartTests: XCTestCase {
    private func reread(_ c: Chart) throws -> Chart {
        let node = try XCTUnwrap(XNode.parse(Data(ChartXML.chartSpace(c).utf8)))
        return try XCTUnwrap(ChartXML.read(node, color: { _ in nil }))
    }

    /// An axis title's size is written only when it was stated, so a stated 13.3 pt survives a round trip and an unstated one stays unstated.
    func testAStatedAxisTitleSizeSurvivesARoundTripAndAnUnstatedOneStaysUnstated() throws {
        var c = Chart.sample(.column)
        c.valueAxisTitle = "Units"
        c.categoryAxisTitle = "Quarter"
        c.valueAxisTitleSize = 13.3
        let back = try reread(c)
        XCTAssertEqual(back.valueAxisTitleSize, 13.3)
        XCTAssertNil(back.categoryAxisTitleSize)
    }

    func testEveryKindSurvivesItsOwnXML() throws {
        for type in ChartType.allCases {
            var c = Chart.sample(type)
            c.dataLabels = true
            c.legend = type != .scatter
            if type.hasAxes {
                c.valueAxisTitle = "Units"
                c.categoryAxisTitle = "Quarter"
            }
            var back = try reread(c)
            if type.isPie { back.series = Array(back.series.prefix(1)) }
            XCTAssertEqual(back, c, "\(type)")
        }
    }

    /// Excel's box of a 3-D area at right angles, from Windows lab view3d's prints (480 x 288 pt, its room 398.4 x 224.6 pt):
    /// the front 340.0 x 96.7 pt, its depth 57.2 across, for two series; 297.2 x 126.8 and 101.0 for four; hPercent 100 makes the
    /// front 170.5 high.
    func testA3DAreaAtRightAnglesStandsInItsRoomAsExcelPrintsIt() {
        let two = ChartPainter.area3DRightBox(roomW: 398.4, roomH: 224.6, series: 2, categories: 4, depth: 1, heightPercent: nil, rotX: 15, rotY: 20)
        XCTAssertEqual(two.width, 340.0, accuracy: 1.5)
        XCTAssertEqual(two.height, 96.7, accuracy: 1.5)
        XCTAssertEqual(two.dx, 57.2, accuracy: 1.5)
        let four = ChartPainter.area3DRightBox(roomW: 398.4, roomH: 224.6, series: 4, categories: 4, depth: 1, heightPercent: nil, rotX: 15, rotY: 20)
        XCTAssertEqual(four.width, 297.2, accuracy: 1.5)
        XCTAssertEqual(four.height, 126.8, accuracy: 2)
        XCTAssertEqual(four.dx, 101.0, accuracy: 1.5)
        let tall = ChartPainter.area3DRightBox(roomW: 398.4, roomH: 224.6, series: 2, categories: 4, depth: 1, heightPercent: 100, rotX: 15, rotY: 20)
        XCTAssertEqual(tall.height, 170.5, accuracy: 1.5)
    }

    func testStackingAndBlanks() throws {
        var c = Chart.sample(.column)
        c.stacked = true
        c.percent = true
        c.series[1].values[2] = nil
        XCTAssertEqual(try reread(c), c)
    }

    func testTheWorkbookHoldsTheTable() throws {
        let book = PptxPackage(try Zip.read(try ChartXML.workbook(Chart.sample(.column))))
        let sheet = String(data: try XCTUnwrap(book.parts["xl/worksheets/sheet1.xml"]), encoding: .utf8)!
        XCTAssertTrue(sheet.contains("<c r=\"B1\" t=\"inlineStr\"><is><t xml:space=\"preserve\">Series 1</t>"))
        XCTAssertTrue(sheet.contains("<c r=\"A5\" t=\"inlineStr\"><is><t xml:space=\"preserve\">Category 4</t>"))
        XCTAssertTrue(sheet.contains("<c r=\"D5\"><v>5</v></c>"))
        XCTAssertNotNil(book.parts["xl/workbook.xml"])
    }

    func testAxisScaleIsRound() {
        let s = ChartPainter.scale(0, 5)
        XCTAssertEqual(s.lo, 0); XCTAssertEqual(s.hi, 6); XCTAssertEqual(s.step, 1)
        // 8.2 plus headroom: up the page 0 to 9 by ones (line-chart's), across
        // it 0 to 10 by twos (bar-chart's), as PowerPoint draws them.
        XCTAssertEqual(ChartPainter.scale(0, 8.2).hi, 9)
        XCTAssertEqual(ChartPainter.scale(0, 8.2).step, 1)
        XCTAssertEqual(ChartPainter.scale(0, 8.2, intervals: 8).hi, 10)
        XCTAssertEqual(ChartPainter.scale(0, 8.2, intervals: 8).step, 2)
        // Up to ten steps up the page: 435,043 runs to 500,000 by 50,000 in
        // Word's print of zh-2a241df1 (nine steps made it 100,000).
        XCTAssertEqual(ChartPainter.scale(0, 435_043).step, 50_000)
        XCTAssertEqual(ChartPainter.scale(0, 435_043).hi, 500_000)
        XCTAssertEqual(ChartPainter.label(2.5, percent: false), "2.5")
        XCTAssertEqual(ChartPainter.label(0.3, percent: true), "30%")
    }

    /// Bounds the file fixes are the axis's, its step ten intervals at
    /// most (0 to 1 by 0.1); they survive the chart's own XML.
    func testFixedBoundsAreTheAxis() throws {
        let s = ChartPainter.fixedScale(auto: ChartPainter.scale(0, 1.02), min: 0, max: 1, step: nil)
        XCTAssertEqual(s.lo, 0); XCTAssertEqual(s.hi, 1); XCTAssertEqual(s.step, 0.1, accuracy: 1e-12)
        let open = ChartPainter.fixedScale(auto: ChartPainter.scale(0, 550), min: 300, max: nil, step: nil)
        XCTAssertEqual(open.lo, 300); XCTAssertEqual(open.hi, 600, "the open end the automatic one")
        XCTAssertEqual(ChartPainter.fixedScale(auto: ChartPainter.scale(0, 5), min: nil, max: nil, step: 2.5).hi, 7.5)
        var c = Chart.sample(.column)
        c.valueMin = 0; c.valueMax = 1; c.valueStep = 0.25
        XCTAssertEqual(try reread(c), c)
    }

    /// chartex's stock chart: its series' lines none, Close marked by 3pt
    /// dots, and high-low lines in the text's dark grey, 0.75pt.
    func testAStockChartsHighLowLinesAndHiddenLinesAreRead() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        func ser(_ i: Int, _ name: String, marker: String) -> String {
            "<c:ser><c:idx val=\"\(i)\"/><c:order val=\"\(i)\"/><c:tx><c:v>\(name)</c:v></c:tx><c:spPr><a:ln w=\"19050\"><a:noFill/></a:ln></c:spPr>\(marker)"
                + "<c:val><c:numRef><c:numCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>\(10 * (i + 1))</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser>"
        }
        let xml = """
        <c:chartSpace \(ns)><c:chart><c:plotArea><c:stockChart>
        \(ser(0, "High", marker: "<c:marker><c:symbol val=\"none\"/></c:marker>"))\(ser(1, "Low", marker: "<c:marker><c:symbol val=\"none\"/></c:marker>"))
        \(ser(2, "Close", marker: "<c:marker><c:symbol val=\"dot\"/><c:size val=\"3\"/></c:marker>"))
        <c:hiLowLines><c:spPr><a:ln w="9525"><a:solidFill><a:srgbClr val="404040"/></a:solidFill></a:ln></c:spPr></c:hiLowLines>
        <c:axId val="1"/><c:axId val="2"/></c:stockChart><c:dateAx><c:axId val="1"/><c:axPos val="b"/></c:dateAx><c:valAx><c:axId val="2"/><c:axPos val="l"/></c:valAx>
        </c:plotArea></c:chart></c:chartSpace>
        """
        let c = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { _ in Color(0xFF404040) }))
        XCTAssertEqual(c.type, .line)
        XCTAssertEqual(c.series.map(\.lineHidden), [true, true, true])
        XCTAssertEqual(c.series.map(\.marker), ["none", "none", "dot"])
        XCTAssertEqual(c.series[2].markerSize, 3)
        XCTAssertEqual(c.highLowLines, HighLowLines(color: Color(0xFF404040), width: 0.75))
    }

    /// bab9be95 p15: error bars (`c:errBars`) are read by kind, and they reach the value axis' range (60% to 85%, not 64% to 82%).
    func testErrorBarsAreReadByKindAndWidenTheAxis() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        func lit(_ v: [Double]) -> String {
            "<c:numLit><c:ptCount val=\"\(v.count)\"/>" + v.enumerated().map { "<c:pt idx=\"\($0.offset)\"><c:v>\($0.element)</c:v></c:pt>" }.joined() + "</c:numLit>"
        }
        func chart(_ bars: String) throws -> Chart {
            let xml = "<c:chartSpace \(ns)><c:chart><c:plotArea><c:barChart><c:barDir val=\"col\"/><c:ser><c:idx val=\"0\"/><c:order val=\"0\"/>"
                + bars + "<c:val>\(lit([10, 20, 30]))</c:val></c:ser><c:axId val=\"1\"/><c:axId val=\"2\"/></c:barChart>"
                + "<c:catAx><c:axId val=\"1\"/><c:axPos val=\"b\"/></c:catAx><c:valAx><c:axId val=\"2\"/><c:axPos val=\"l\"/></c:valAx></c:plotArea></c:chart></c:chartSpace>"
            return try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { _ in Color(0xFF404040) }))
        }
        let cust = try chart("<c:errBars><c:errBarType val=\"both\"/><c:errValType val=\"cust\"/><c:noEndCap val=\"1\"/><c:plus>\(lit([1, 2, 3]))</c:plus><c:minus>\(lit([0.5, 0, 1]))</c:minus></c:errBars>")
        XCTAssertEqual(cust.series[0].errBars?.plus, [1, 2, 3])
        XCTAssertEqual(cust.series[0].errBars?.minus, [0.5, 0, 1])
        XCTAssertEqual(cust.series[0].errBars?.noCap, true)
        let pct = try chart("<c:errBars><c:errBarType val=\"plus\"/><c:errValType val=\"percentage\"/><c:val val=\"10\"/></c:errBars>")
        XCTAssertEqual(pct.series[0].errBars?.plus, [1, 2, 3])
        XCTAssertEqual(pct.series[0].errBars?.minus, [])
        let fixed = try chart("<c:errBars><c:errBarType val=\"both\"/><c:errValType val=\"fixedVal\"/><c:val val=\"4\"/></c:errBars>")
        XCTAssertEqual(fixed.series[0].errBars?.minus, [4, 4, 4])
        let sd = try chart("<c:errBars><c:errBarType val=\"both\"/><c:errValType val=\"stdDev\"/><c:val val=\"1\"/></c:errBars>")
        // (Excel's print: a standard deviation's bars are one span, the series' mean (20) less and plus one deviation (10), on every point.)
        XCTAssertEqual(try XCTUnwrap(sd.series[0].errBars?.spans.first ?? nil).lo, 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(sd.series[0].errBars?.spans.last ?? nil).hi, 30, accuracy: 1e-9)
        XCTAssertNil(try chart("").series[0].errBars)
    }

    func testScatterAndLineErrorBarsAreReadAlongTheirDirection() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\""
        func lit(_ v: [Double]) -> String {
            "<c:numLit><c:ptCount val=\"\(v.count)\"/>" + v.enumerated().map { "<c:pt idx=\"\($0.offset)\"><c:v>\($0.element)</c:v></c:pt>" }.joined() + "</c:numLit>"
        }
        func eb(_ dir: String, _ v: Int) -> String {
            "<c:errBars>\(dir)<c:errBarType val=\"both\"/><c:errValType val=\"fixedVal\"/><c:val val=\"\(v)\"/></c:errBars>"
        }
        let scatter = "<c:chartSpace \(ns)><c:chart><c:plotArea><c:scatterChart><c:scatterStyle val=\"lineMarker\"/><c:ser><c:idx val=\"0\"/><c:order val=\"0\"/>"
            + eb("<c:errDir val=\"x\"/>", 3) + eb("<c:errDir val=\"y\"/>", 5) + "<c:xVal>\(lit([1, 2, 3]))</c:xVal><c:yVal>\(lit([10, 20, 30]))</c:yVal></c:ser>"
            + "<c:axId val=\"1\"/><c:axId val=\"2\"/></c:scatterChart><c:valAx><c:axId val=\"1\"/><c:axPos val=\"b\"/></c:valAx><c:valAx><c:axId val=\"2\"/><c:axPos val=\"l\"/></c:valAx></c:plotArea></c:chart></c:chartSpace>"
        let c = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(scatter.utf8))), color: { _ in nil }))
        XCTAssertEqual(c.series[0].xErrBars?.plus, [3, 3, 3])
        XCTAssertEqual(c.series[0].errBars?.plus, [5, 5, 5])
        let line = "<c:chartSpace \(ns)><c:chart><c:plotArea><c:lineChart><c:ser><c:idx val=\"0\"/><c:order val=\"0\"/>" + eb("", 2)
            + "<c:val>\(lit([1, 2, 3]))</c:val></c:ser><c:axId val=\"1\"/><c:axId val=\"2\"/></c:lineChart><c:catAx><c:axId val=\"1\"/><c:axPos val=\"b\"/></c:catAx><c:valAx><c:axId val=\"2\"/><c:axPos val=\"l\"/></c:valAx></c:plotArea></c:chart></c:chartSpace>"
        let l = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(line.utf8))), color: { _ in nil }))
        XCTAssertEqual(l.series[0].errBars?.minus, [2, 2, 2])
        XCTAssertNil(l.series[0].xErrBars)
    }

    /// zh-547fc43c's charts: the unit over the columns is the category
    /// axis's title, placed at the chart's top left and read across; the
    /// line of rates over them shows its values, one moved.
    func testAPlacedAxisTitleAndALinesValuesAreRead() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        func val(_ a: String, _ b: String) -> String {
            "<c:val><c:numRef><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>\(a)</c:v></c:pt><c:pt idx=\"1\"><c:v>\(b)</c:v></c:pt></c:numCache></c:numRef></c:val>"
        }
        let xml = """
        <c:chartSpace \(ns)><c:chart><c:plotArea>
        <c:barChart><c:barDir val="col"/><c:ser><c:idx val="0"/><c:order val="0"/>\(val("28.4", "28.8"))</c:ser><c:axId val="1"/><c:axId val="2"/></c:barChart>
        <c:lineChart><c:ser><c:idx val="1"/><c:order val="1"/><c:dLbls><c:dLbl><c:idx val="1"/><c:layout><c:manualLayout><c:x val="0.028"/><c:y val="0.05"/></c:manualLayout></c:layout><c:showVal val="1"/></c:dLbl>
        <c:txPr><a:bodyPr/><a:p><a:pPr><a:defRPr sz="1000"/></a:pPr></a:p></c:txPr><c:dLblPos val="t"/><c:showVal val="1"/></c:dLbls>\(val("2.9", "4.7"))</c:ser><c:axId val="1"/><c:axId val="2"/></c:lineChart>
        <c:catAx><c:axId val="1"/><c:delete val="0"/><c:axPos val="b"/><c:title><c:tx><c:rich><a:bodyPr rot="0" vert="horz"/><a:p><a:r><a:rPr sz="1000"/><a:t>亿元</a:t></a:r></a:p></c:rich></c:tx>
        <c:layout><c:manualLayout><c:xMode val="edge"/><c:yMode val="edge"/><c:x val="0.0147"/><c:y val="0.0369"/></c:manualLayout></c:layout><c:overlay val="0"/></c:title><c:crossAx val="2"/></c:catAx>
        <c:valAx><c:axId val="2"/><c:delete val="0"/><c:axPos val="l"/><c:crossAx val="1"/></c:valAx></c:plotArea></c:chart></c:chartSpace>
        """
        let c = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { _ in nil }))
        XCTAssertEqual(c.categoryAxisTitle, "亿元")
        XCTAssertEqual(c.categoryAxisTitleAt, PlacedAxisTitle(at: Offset(0.0147, 0.0369), size: 10))
        XCTAssertNil(c.valueAxisTitleAt)
        let line = try XCTUnwrap(c.lineSeries.first)
        XCTAssertTrue(line.valueLabels)
        XCTAssertEqual(line.labelNudges, [1: Offset(0.028, 0.05)])
        XCTAssertEqual(line.labelSize, 10)
    }

    /// What an old chart states about its look: slices' own colours, a
    /// plot's fill and place, axes deleted, no gridlines, its labels'
    /// number format — and no title from a series with no name.
    func testAChartsOwnLookIsRead() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        let val = "<c:val><c:numRef><c:numCache><c:formatCode>0</c:formatCode><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>79.63</c:v></c:pt><c:pt idx=\"1\"><c:v>4</c:v></c:pt></c:numCache></c:numRef></c:val>"
        let bar = """
        <c:chartSpace \(ns)><c:chart><c:plotArea><c:layout><c:manualLayout><c:layoutTarget val="inner"/><c:xMode val="edge"/><c:yMode val="edge"/><c:x val="0.1"/><c:y val="0.2"/><c:w val="0.8"/><c:h val="0.7"/></c:manualLayout></c:layout>
        <c:barChart><c:barDir val="col"/><c:ser><c:idx val="0"/><c:order val="0"/><c:dLbls><c:showVal val="1"/></c:dLbls>\(val)</c:ser></c:barChart>
        <c:catAx><c:delete val="1"/><c:axPos val="b"/></c:catAx><c:valAx><c:delete val="1"/><c:axPos val="l"/></c:valAx>
        <c:spPr><a:solidFill><a:srgbClr val="D9D9D9"/></a:solidFill></c:spPr></c:plotArea></c:chart></c:chartSpace>
        """
        let c = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(bar.utf8))), color: { _ in Color(0xFFD9D9D9) }))
        XCTAssertNil(c.title, "a series with no name gives no title")
        XCTAssertEqual(c.plotLayout, Rect.fromLTWH(0.1, 0.2, 0.8, 0.7))
        XCTAssertTrue(c.plotLayoutInner)
        XCTAssertTrue(c.valueAxisDeleted && c.categoryAxisDeleted)
        XCTAssertFalse(c.valueGrid)
        XCTAssertEqual(c.plotFill, Color(0xFFD9D9D9))
        XCTAssertEqual(ChartPainter.dataLabel(c, 79.63), "80")
        let pie = """
        <c:chartSpace \(ns)><c:chart><c:plotArea><c:pieChart><c:ser><c:idx val="0"/><c:order val="0"/>
        <c:dPt><c:idx val="0"/><c:spPr><a:solidFill><a:srgbClr val="5B9BD5"/></a:solidFill></c:spPr></c:dPt>
        <c:dPt><c:idx val="1"/><c:spPr><a:solidFill><a:schemeClr val="accent2"/></a:solidFill></c:spPr></c:dPt>\(val)</c:ser></c:pieChart></c:plotArea></c:chart></c:chartSpace>
        """
        let p = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(pie.utf8))), color: { _ in Color(0xFF5B9BD5) }))
        XCTAssertEqual(p.pointColors, [0: Color(0xFF5B9BD5)], "the theme's own cycle keeps following the theme")
        XCTAssertTrue(ChartXML.chartSpace(p).contains("<c:dPt><c:idx val=\"0\"/><c:bubble3D val=\"0\"/><c:spPr><a:solidFill><a:srgbClr val=\"5B9BD5\"/>"),
                      "written back as its own colour")
    }

    /// A chart's own text size is its labels' and legend's, and an
    /// unsized title's is 1.2 of it, bold where nothing says otherwise.
    func testTheChartsTextSizeSetsItsText() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        let xml = """
        <c:chartSpace \(ns)><c:chart><c:title><c:overlay val="0"/></c:title><c:plotArea><c:barChart><c:barDir val="bar"/>
        <c:ser><c:idx val="0"/><c:order val="0"/><c:tx><c:v>Sales</c:v></c:tx><c:val><c:numRef><c:numCache><c:ptCount val="1"/><c:pt idx="0"><c:v>8</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser>
        </c:barChart></c:plotArea></c:chart><c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz="1800"/></a:pPr></a:p></c:txPr></c:chartSpace>
        """
        let c = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { _ in nil }))
        XCTAssertEqual(c.textSize, 18)
        XCTAssertNil(c.titleSize, "the title's own size is unsaid: 1.2 of the chart's when drawn")
        XCTAssertTrue(c.titleBold)
        XCTAssertEqual(try reread(c).textSize, 18, "written back")
    }

    /// A monochrome style shades its series from one accent — the cooper
    /// deck's style 12 is accent 2, four series shaded and tinted out from
    /// the middle — and survives the chart's own XML.
    func testAMonochromeStyleShadesOneAccent() throws {
        var c = Chart.sample(.column)
        c.style = 12
        XCTAssertEqual(c.monochromeAccent, 2)
        let maroon = Color(0xFF9F2936)
        let accents = [Color(0xFFF07F09), maroon, Color(0xFFFFFFFF), Color(0xFF000000), Color(0xFFF6C0AA), Color(0xFF902430)]
        let four = (0 ..< 4).map { Chart.monochrome($0, of: 4, maroon) }
        XCTAssertEqual(four[0], Color(0xFF7C1E28), "PowerPoint's (124, 30, 40)")
        XCTAssertEqual(four[3], Color(0xFFCFB0B1), "PowerPoint's (207, 176, 177)")
        XCTAssertEqual(c.color(series: 0, accents: accents), Chart.monochrome(0, of: c.series.count, maroon))
        let back = try reread(c)
        XCTAssertEqual(back.style, 12)
        XCTAssertNil(back.series[0].color, "no fill of its own: the style colours it")
        var plain = Chart.sample(.column)
        plain.style = 2
        XCTAssertNil(plain.monochromeAccent)
    }

    func testCellTypingIsOneUndoStep() {
        let deck = SlidesSample.make()
        let shape = deck.slides.flatMap(\.shapes).first { $0.chart != nil }!
        let before = shape.chart!
        var c = before
        for text in ["7", "7.", "7.5"] {
            c.series[0].values[0] = Double(text)
            deck.setChart(shape, c, coalesce: "cell 0:0")
        }
        XCTAssertEqual(shape.chart?.series[0].values[0], 7.5)
        deck.undo()
        XCTAssertEqual(shape.chart, before)
    }

    /// A chart's relationships part written with Windows line endings comes
    /// back from an unedited save byte for byte.
    func testAChartRelsPartSurvivesASaveByteForByte() throws {
        var package = PptxPackage(try Zip.read(try Pptx.write(SlidesSample.make())))
        let part = try XCTUnwrap(package.parts.keys.first { $0.hasPrefix("ppt/charts/") && $0.hasSuffix(".xml") })
        let rels = Pptx.relsPath(part)
        let crlf = Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n"
            + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId9\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/oleObject\""
            + " Target=\"file:///C:\\book.xlsx\" TargetMode=\"External\"/></Relationships>").utf8)
        package.parts[rels] = crlf
        var entries: [ZipEntry] = []
        for (k, v) in package.parts.sorted(by: { $0.key < $1.key }) { entries.append(ZipEntry(name: k, data: v)) }
        let (state, theme, pkg) = try Pptx.read(try Zip.write(entries))
        let out = PptxPackage(try Zip.read(try PptxWriter.write(state, theme: theme, package: pkg)))
        XCTAssertEqual(out.parts[rels], crlf)
    }

    func testDeckRoundTripAndKeepingUnlessEdited() throws {
        let deck = SlidesSample.make()
        let data = try Pptx.write(deck)
        var package = PptxPackage(try Zip.read(data))
        // Mark the written chart part: kept, the mark survives a save.
        let part = try XCTUnwrap(package.parts.keys.first { $0.hasPrefix("ppt/charts/") && $0.hasSuffix(".xml") })
        let xml = String(data: package.parts[part]!, encoding: .utf8)!
        package.parts[part] = Data(xml.replacingOccurrences(of: "<c:roundedCorners val=\"0\"/>",
                                                            with: "<c:roundedCorners val=\"0\"/><c:style val=\"42\"/>").utf8)
        var entries: [ZipEntry] = []
        for (k, v) in package.parts { entries.append(ZipEntry(name: k, data: v)) }
        var (state, theme, pkg) = try Pptx.read(try Zip.write(entries))
        let s = try XCTUnwrap(state.slides.firstIndex { $0.shapes.contains { $0.chart != nil } })
        let i = state.slides[s].shapes.firstIndex { $0.chart != nil }!
        XCTAssertEqual(state.slides[s].shapes[i].chart, Chart.sample(.column))

        func charts(_ state: DeckState) throws -> [String: String] {
            let out = PptxPackage(try Zip.read(try PptxWriter.write(state, theme: theme, package: pkg)))
            var found: [String: String] = [:]
            for (k, v) in out.parts where k.hasPrefix("ppt/charts/") && k.hasSuffix(".xml") {
                found[k] = String(data: v, encoding: .utf8)
            }
            return found
        }
        let kept = try charts(state)
        XCTAssertEqual(kept.count, 1)
        XCTAssertTrue(kept.values.first!.contains("<c:style val=\"42\"/>"), "unedited: the part as read")

        var edited = state.slides[s].shapes[i].chart!
        edited.series[0].values[0] = 9
        state.slides[s].shapes[i].kind = .chart(edited)
        let fresh = try charts(state)
        XCTAssertEqual(fresh.count, 1)
        XCTAssertTrue(fresh.values.first!.contains("<c:style val=\"42\"/>"), "edited: the file's part, patched")
        XCTAssertTrue(fresh.values.first!.contains("<c:v>9</c:v>"))
    }

    /// A waterfall with an empty subtotals element reads as steps, its legend
    /// without a Total until a slide asks for PowerPoint's.
    func testAWaterfallChartSurvivesItsXML() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="3"><cx:pt idx="0">A</cx:pt><cx:pt idx="1">B</cx:pt><cx:pt idx="2">C</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="3"><cx:pt idx="0">13</cx:pt><cx:pt idx="1">2</cx:pt><cx:pt idx="2">-5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="waterfall"><cx:dataId val="0"/><cx:layoutPr><cx:subtotals/></cx:layoutPr></cx:series></cx:plotAreaRegion></cx:plotArea><cx:legend pos="t"/></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.categories, ["A", "B", "C"])
        XCTAssertEqual(c.waterfallTotals, [])
        XCTAssertTrue(c.chartex)
        XCTAssertFalse(c.waterfallLegendTotal)
    }

    /// A funnel with no category cells counts its points 1, 2, 3… in the category axis's own number format
    /// ("0.00E+00" prints 1.00E+00 in PowerPoint), its ticks inward, its value labels on without a visibility.
    func testAFunnelCountsItsCategoriesInTheAxisFormat() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">4</cx:pt><cx:pt idx="1">5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataLabels/><cx:dataId val="0"/></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:majorTickMarks type="in"/><cx:numFmt formatCode="0.00E+00" sourceLinked="0"/></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.categories, ["1.00E+00", "2.00E+00"])
        XCTAssertTrue(c.funnel)
        XCTAssertTrue(c.funnelTicks)
        XCTAssertTrue(c.dataLabels)
    }

    /// On a slide a funnel stands where PowerPoint prints chartex-lab2's: its axis 1.56 pt below the room's top and 2.44 above
    /// its foot, its widest bar 2.66 pt in from the right.
    func testAFunnelOnASlideStandsWherePowerPointPrintsIt() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="2"><cx:pt idx="0">one</cx:pt><cx:pt idx="1">two</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">9</cx:pt><cx:pt idx="1">5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard var c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        func paint(_ c: Chart) -> (axis: (Offset, Offset)?, right: Double?) {
            let canvas = BoxDotCanvas()
            ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
            return (canvas.lines.first { $0.0.dx == $0.1.dx && $0.1.dy - $0.0.dy > 100 }, canvas.rects.map(\.right).max())
        }
        let off = paint(c)
        c.onSlide = true
        let on = paint(c)
        guard let a = off.axis, let b = on.axis, let r0 = off.right, let r1 = on.right else { return XCTFail("no axis or bars") }
        // (In a 400 by 300 frame with no title: the room 6.8 to 295.9 and to 396.0, so the axis 8.36 to 293.46, the bar to 393.34.)
        _ = (a, r0)
        XCTAssertEqual(b.0.dy, 8.36, accuracy: 0.05)
        XCTAssertEqual(b.1.dy, 293.46, accuracy: 0.05)
        XCTAssertEqual(r1, 393.34, accuracy: 0.05)
    }

    /// A funnel point's label keeps its own box (fill and 1.5 pt edge, drawn around the text's line) and its own size and
    /// weight, as PowerPoint prints chartex-lab2 page 29.
    func testAFunnelPointLabelKeepsItsBoxSizeAndWeight() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">9</cx:pt><cx:pt idx="1">5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataLabels pos="ctr"><cx:visibility seriesName="0" categoryName="0" value="1"/><cx:dataLabel idx="0"><cx:spPr><a:solidFill><a:srgbClr val="FFFF00"/></a:solidFill><a:ln w="19050"><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill></a:ln></cx:spPr><cx:visibility seriesName="0" categoryName="0" value="1"/></cx:dataLabel><cx:dataLabel idx="1"><cx:txPr><a:bodyPr/><a:p><a:pPr><a:defRPr sz="1800" b="1"/></a:pPr></a:p></cx:txPr><cx:visibility seriesName="0" categoryName="0" value="1"/></cx:dataLabel></cx:dataLabels><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        let rgb: (XNode) -> Color? = { $0.first("a:srgbClr")?["val"].flatMap(PptxTheme.hex) }
        guard let c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!, color: rgb) else { return XCTFail("not read") }
        let boxed = c.cxLabelPoints[0], big = c.cxLabelPoints[1]
        XCTAssertEqual(boxed?.fill, PptxTheme.hex("FFFF00"))
        XCTAssertEqual(boxed?.line, PptxTheme.hex("FF0000"))
        XCTAssertEqual(boxed?.lineWidth ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(big?.size, 18)
        XCTAssertEqual(big?.bold, true)
        XCTAssertNil(big?.fill)
        // Painted: one yellow box behind the boxed label, no wider than its text's line.
        let canvas = BoxDotCanvas()
        ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
        XCTAssertTrue(canvas.rects.contains { $0.width > 2 && $0.width < 20 && $0.height < 20 })
    }

    /// A funnel label set "t" stands on its bar, its line box's foot on the bar's top edge; set "b" it hangs under
    /// the bar, its line box's top on the bar's foot (chartex-lab2 p27, p28). The second point's label is boxed so
    /// its line box is drawn; the first point keeps the labels off the plot's edges.
    func testAFunnelLabelAboveOrBelowItsBarTouchesTheBarEdge() {
        for (pos, above) in [("t", true), ("b", false)] {
            let xml = """
            <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="3"><cx:pt idx="0">9</cx:pt><cx:pt idx="1">5</cx:pt><cx:pt idx="2">3</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataLabels pos="\(pos)"><cx:visibility seriesName="0" categoryName="0" value="1"/><cx:dataLabel idx="1"><cx:spPr><a:solidFill><a:srgbClr val="FFFF00"/></a:solidFill></cx:spPr><cx:visibility seriesName="0" categoryName="0" value="1"/></cx:dataLabel></cx:dataLabels><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
            """
            let rgb: (XNode) -> Color? = { $0.first("a:srgbClr")?["val"].flatMap(PptxTheme.hex) }
            guard var c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!, color: rgb) else { return XCTFail("not read") }
            c.onSlide = true
            let canvas = BoxDotCanvas()
            ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
            let bars = canvas.rects.filter { $0.height > 20 }.sorted { $0.top < $1.top }
            guard bars.count == 3, let box = canvas.rects.first(where: { $0.height < 20 }) else { return XCTFail("\(pos): \(canvas.rects)") }
            if above { XCTAssertEqual(box.bottom, bars[1].top, accuracy: 0.01) } else { XCTAssertEqual(box.top, bars[1].bottom, accuracy: 0.01) }
        }
    }

    /// A funnel on a slide gives its names a third of the plot: a longer name keeps the words that fit and ends
    /// in " …", centred in that room (lab fn-names p6, p9). Off a slide the name stays whole.
    func testAFunnelOnASlideCutsANameWiderThanAThirdOfThePlot() {
        let long = Array(repeating: "Overlong", count: 12).joined(separator: " ")
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="2"><cx:pt idx="0">\(long)</cx:pt><cx:pt idx="1">B</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">9</cx:pt><cx:pt idx="1">5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:catScaling gapWidth="0.06"/><cx:tickLabels/></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        var widths: [Bool: Double] = [:]
        for onSlide in [false, true] {
            guard var c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
            c.onSlide = onSlide
            let canvas = BoxDotCanvas()
            ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
            widths[onSlide] = canvas.texts.map(\.width).max() ?? 0
        }
        XCTAssertGreaterThan(widths[false]!, 400 / 2)
        XCTAssertLessThan(widths[true]!, 400 / 3)
    }

    /// A funnel on a slide leaves out a centred label wider than its bar (lab fn-names p8, p9; chartex-lab2 p23, p24).
    func testAFunnelOnASlideDropsALabelWiderThanItsBar() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">100000</cx:pt><cx:pt idx="1">1000</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataLabels pos="ctr"><cx:visibility seriesName="0" categoryName="0" value="1"/></cx:dataLabels><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        var drawn: [Bool: Int] = [:]
        for onSlide in [false, true] {
            guard var c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
            c.onSlide = onSlide
            let canvas = BoxDotCanvas()
            ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
            drawn[onSlide] = canvas.texts.count
        }
        XCTAssertEqual(drawn[false]! - drawn[true]!, 1, "only the narrow bar's label goes")
    }

    /// A cx: category axis's own text size (its txPr) sizes the funnel's names (lab fn-names p7, 16 pt).
    func testACxCategoryAxisTextSizeSizesTheNames() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="1"><cx:pt idx="0">9</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:catScaling gapWidth="0.06"/><cx:tickLabels/><cx:txPr><a:bodyPr/><a:p><a:pPr><a:defRPr/></a:pPr><a:endParaRPr lang="en-US" sz="1600"/></a:p></cx:txPr></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        let space = XNode.parse(Data(xml.utf8))!
        guard var c = ChartXML.readChartex(space) else { return XCTFail("not read") }
        ChartXML.applyCxTextSizes(&c, space: space, style: nil)
        XCTAssertEqual(c.categoryLabelSize, 16)
    }

    /// A waterfall's two axis titles keep their own sizes: lab fn-names p12, a 14 pt "Cumulative change" over a 9 pt
    /// "Entry", both as PowerPoint prints them.
    func testAWaterfallsAxisTitlesKeepTheirOwnSizes() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">5</cx:pt><cx:pt idx="1">-3</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="waterfall"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:catScaling gapWidth="0.5"/><cx:title><cx:tx><cx:txData><cx:v>Entry</cx:v></cx:txData></cx:tx><cx:txPr><a:p><a:r><a:rPr sz="900"/><a:t>Entry</a:t></a:r></a:p></cx:txPr></cx:title></cx:axis><cx:axis id="1"><cx:valScaling/><cx:title><cx:tx><cx:txData><cx:v>Cumulative change</cx:v></cx:txData></cx:tx><cx:txPr><a:p><a:r><a:rPr sz="1400"/><a:t>Cumulative change</a:t></a:r></a:p></cx:txPr></cx:title></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readWaterfall(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.categoryAxisTitle, "Entry")
        XCTAssertEqual(c.cxCategoryTitleSize, 9)
        XCTAssertEqual(c.axisTitleSize, 14)
    }

    /// A funnel's data labels: the series' own (category and value, ", " between), a point's own format, and a hidden one.
    func testAFunnelReadsItsPointLabels() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">6</cx:pt><cx:pt idx="1">5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="funnel"><cx:dataLabels pos="ctr"><cx:visibility seriesName="0" categoryName="1" value="1"/><cx:separator>, </cx:separator><cx:dataLabel idx="0"><cx:numFmt formatCode="0.00%" sourceLinked="0"/><cx:visibility seriesName="0" categoryName="0" value="1"/></cx:dataLabel><cx:dataLabelHidden idx="1"/></cx:dataLabels><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readChartex(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertTrue(c.dataLabels)
        XCTAssertTrue(c.cxLabel.category)
        XCTAssertEqual(c.cxLabelPoints[0]?.format, "0.00%")
        XCTAssertEqual(c.cxLabelPoints[0]?.category, false)
        XCTAssertEqual(c.cxLabelPoints[1]?.hidden, true)
    }

    /// A chartex box-and-whisker chart reads as its samples by category,
    /// its quartiles Excel's exclusive ones: chartex's first box runs
    /// -24 to 23.5 about -7 in Word's print.
    func testABoxAndWhiskerChartIsItsSamples() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="10"><cx:pt idx="0">A</cx:pt><cx:pt idx="1">A</cx:pt><cx:pt idx="2">A</cx:pt><cx:pt idx="3">A</cx:pt><cx:pt idx="4">A</cx:pt><cx:pt idx="5">A</cx:pt><cx:pt idx="6">A</cx:pt><cx:pt idx="7">A</cx:pt><cx:pt idx="8">A</cx:pt><cx:pt idx="9">B</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="10"><cx:pt idx="0">-7</cx:pt><cx:pt idx="1">-10</cx:pt><cx:pt idx="2">-28</cx:pt><cx:pt idx="3">47</cx:pt><cx:pt idx="4">11</cx:pt><cx:pt idx="5">-24</cx:pt><cx:pt idx="6">-24</cx:pt><cx:pt idx="7">36</cx:pt><cx:pt idx="8">10</cx:pt><cx:pt idx="9">5</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:title><cx:tx><cx:rich><a:p><a:r><a:t>boxes</a:t></a:r></a:p></cx:rich></cx:tx></cx:title><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="boxWhisker"><cx:tx><cx:txData><cx:v>S1</cx:v></cx:txData></cx:tx><cx:dataId val="0"/><cx:layoutPr><cx:statistics quartileMethod="exclusive"/></cx:layoutPr></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:catScaling gapWidth="1"/></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readBoxWhisker(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.title, "boxes")
        XCTAssertEqual(c.categories, ["A", "B"])
        XCTAssertEqual(c.series.map(\.name), ["S1"])
        XCTAssertEqual(c.boxes?[0][1], [5])
        let a = c.boxes![0][0]
        XCTAssertEqual(ChartXML.quartile(a, 0.25, inclusive: false), -24)
        XCTAssertEqual(ChartXML.quartile(a, 0.5, inclusive: false), -7)
        XCTAssertEqual(ChartXML.quartile(a, 0.75, inclusive: false), 23.5)
        XCTAssertFalse(c.legend)
        let funnel = xml.replacingOccurrences(of: "boxWhisker", with: "funnel")
        XCTAssertNil(ChartXML.readBoxWhisker(XNode.parse(Data(funnel.utf8))!), "another chartex kind keeps its picture")
    }

    /// Samples with no category column are one category PowerPoint labels "1".
    func testBoxWhiskerSamplesWithNoCategoriesAreCategoryOne() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="3"><cx:pt idx="0">1</cx:pt><cx:pt idx="1">2</cx:pt><cx:pt idx="2">9</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="boxWhisker"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readBoxWhisker(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.categories, ["1"])
        XCTAssertEqual(c.boxes?[0][0], [1, 2, 9])
    }

    /// Two series' boxes in one category, as PowerPoint's print of bw-spacing p2 has them: the group (slot over 1 + gap)
    /// starts gap / 2 in, the boxes group / 1.95 apart and 0.905 of that wide; the means joined across categories,
    /// the non-outlier points dotted without data labels, the outliers unstroked.
    func testATreemapOrdersItsTiesAsPowerPointDoes() {
        // chartex-lab2 p8: PowerPoint prints item21 before item20 (both 12) and every other tie in file order,
        // which is Microsoft's std::sort (introsort, insertion sort at 32 or fewer) with "larger first".
        let v: [Double] = [20, 21, 21, 19, 19, 20, 17, 18, 18, 16, 16, 17, 14, 15, 15, 13, 13, 14, 11, 12, 12, 10, 10, 11,
                           8, 9, 9, 7, 7, 8, 5, 6, 6, 4, 4, 5, 2, 3, 3, 1]
        XCTAssertEqual(ChartPainter.msvcSorted(Array(v.indices)) { v[$0] > v[$1] },
                       [1, 2, 0, 5, 3, 4, 7, 8, 6, 11, 9, 10, 13, 14, 12, 17, 15, 16, 20, 19, 18, 23, 21, 22, 25, 26, 24,
                        29, 27, 28, 31, 32, 30, 35, 33, 34, 37, 38, 36, 39])
        // Short lists keep ties in file order.
        XCTAssertEqual(ChartPainter.msvcSorted([3, 5, 3, 5, 1]) { $0 > $1 }, [5, 5, 3, 3, 1])
    }

    func testABoxWhiskerSpacesItsSeriesAsPowerPointDoes() {
        func ser(_ id: Int) -> String {
            "<cx:series layoutId=\"boxWhisker\"><cx:dataId val=\"\(id)\"/><cx:layoutPr><cx:visibility meanLine=\"1\" meanMarker=\"0\" nonoutliers=\"1\" outliers=\"1\"/></cx:layoutPr></cx:series>"
        }
        func data(_ id: Int) -> String {
            let vals = [1, 4, 5, 6, 9, 2, 3, 4, 5, 6]
            let cats = (0..<10).map { "<cx:pt idx=\"\($0)\">\($0 < 5 ? "A" : "B")</cx:pt>" }.joined()
            let pts = vals.enumerated().map { "<cx:pt idx=\"\($0.offset)\">\($0.element)</cx:pt>" }.joined()
            return "<cx:data id=\"\(id)\"><cx:strDim type=\"cat\"><cx:lvl ptCount=\"10\">\(cats)</cx:lvl></cx:strDim><cx:numDim type=\"val\"><cx:lvl ptCount=\"10\">\(pts)</cx:lvl></cx:numDim></cx:data>"
        }
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData>\(data(0))\(data(1))</cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion>\(ser(0))\(ser(1))</cx:plotAreaRegion><cx:axis id="0"><cx:catScaling gapWidth="1"/></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readBoxWhisker(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertTrue(c.boxPoints && c.boxMeanLine)
        XCTAssertEqual(c.boxLabels, 0)
        let canvas = BoxDotCanvas()
        ChartPainter._boxes(c, canvas, Rect.fromLTWH(0, 0, 1125, 100), k: 1, theme: DeckTheme(), vpos: { 100 - $0 })
        // Slots of 562.5, groups of 281.25 from 140.625: boxes 144.23 apart, 130.53 wide.
        let first = canvas.rects.map { ($0.left * 100).rounded() / 100 }
        XCTAssertEqual(first, [140.63, 703.13, 284.86, 847.36])
        XCTAssertEqual(canvas.rects[0].width, 281.25 / 1.95 * 0.905, accuracy: 1e-9)
        // Each series' two means joined: A's 5 to B's 4.
        let joins = canvas.lines.filter { $0.0.dx != $0.1.dx && $0.0.dy != $0.1.dy }
        XCTAssertEqual(joins.count, 2)
        XCTAssertEqual(joins[0].0.dy, 95, accuracy: 1e-9)
        XCTAssertEqual(joins[0].1.dy, 96, accuracy: 1e-9)
        XCTAssertFalse(canvas.dots.isEmpty)
    }

    /// With its non-outlier points shown, a box-whisker dots each distinct value inside the whiskers but their ends' own copies,
    /// unstroked, on the box's middle (PowerPoint's print of chartex-lab2 p18: 6 4 7 5 6 8 9 3 4 dotted at 4 to 8).
    func testABoxWhiskerDotsItsNonOutlierPoints() {
        let pts = [6, 4, 7, 5, 6, 8, 9, 3, 4].enumerated().map { "<cx:pt idx=\"\($0.offset)\">\($0.element)</cx:pt>" }.joined()
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="9">\(pts)</cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="boxWhisker"><cx:dataLabels><cx:visibility value="1"/></cx:dataLabels><cx:dataId val="0"/><cx:layoutPr><cx:visibility meanLine="0" meanMarker="0" nonoutliers="1" outliers="1"/><cx:statistics quartileMethod="exclusive"/></cx:layoutPr></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readBoxWhisker(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.boxLabels, 2)
        let canvas = BoxDotCanvas()
        ChartPainter._boxes(c, canvas, Rect.fromLTWH(0, 0, 300, 100), k: 1, theme: DeckTheme(), vpos: { 100 - $0 })
        XCTAssertEqual(canvas.dots.map { 100 - $0.dy }, [4, 5, 6, 7, 8])
        XCTAssertEqual(Set(canvas.dots.map(\.dx)).count, 1, "all on the box's middle")
    }

    /// A `cx:` chart's legend row on a slide: 7.08 pt keys whose foot stands 14.4 above the frame's at any height, the row taking
    /// 28.8 pt from the plot; at the top where the file puts it (PowerPoint's print of lab cx-legend: baselines 14.9 above the
    /// foot of frames 200 to 450 pt high, plot feet 51.54 above it; a top legend's baseline 102.19, plot 120.78, on a titled 398.4).
    func testACxStylePartsCategoryAxisSizeSizesBothAxesButNotTheLegend() {
        // (lab cx-legsize p15: a 16 pt category axis in the style part prints both axes at 16, the legend at 9.)
        let space = XNode.parse(Data(#"<cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chart><cx:legend pos="b"/></cx:chart></cx:chartSpace>"#.utf8))!
        let style = XNode.parse(Data(#"<cs:chartStyle xmlns:cs="http://schemas.microsoft.com/office/drawing/2012/chartStyle" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cs:categoryAxis><cs:lnRef idx="0"/><cs:defRPr sz="1600"/></cs:categoryAxis></cs:chartStyle>"#.utf8))!
        var c = Chart(type: .bar, categories: [], series: [])
        ChartXML.applyCxTextSizes(&c, space: space, style: style)
        XCTAssertEqual(c.categoryLabelSize, 16)
        XCTAssertEqual(c.valueLabelSize, 16)
        XCTAssertNil(c.legendSize)
        var plain = Chart(type: .bar, categories: [], series: [])
        ChartXML.applyCxTextSizes(&plain, space: space, style: nil)
        XCTAssertNil(plain.categoryLabelSize)
        XCTAssertNil(plain.valueLabelSize)
    }

    func testACxLegendRowOnASlideStandsWherePowerPointPrintsIt() {
        func chart(_ pos: String) -> Chart? {
            let pts = [1, 4, 5, 6, 9].enumerated().map { "<cx:pt idx=\"\($0.offset)\">\($0.element)</cx:pt>" }.joined()
            let xml = """
            <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:numDim type="val"><cx:lvl ptCount="5">\(pts)</cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="boxWhisker"><cx:tx><cx:txData><cx:v>S</cx:v></cx:txData></cx:tx><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea><cx:legend pos="\(pos)"/></cx:chart></cx:chartSpace>
            """
            guard var c = ChartXML.readBoxWhisker(XNode.parse(Data(xml.utf8))!) else { return nil }
            c.onSlide = true
            return c
        }
        guard let bottom = chart("b"), let top = chart("t") else { return XCTFail("not read") }
        XCTAssertEqual(top.legendPosition, "t")
        func key(_ c: Chart, height h: Double) -> Rect? {
            let canvas = BoxDotCanvas()
            ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, h), pxPerPt: 1, theme: DeckTheme())
            return canvas.rects.first { abs($0.width - 7.08) < 0.01 && abs($0.height - 7.08) < 0.01 }
        }
        for h in [200.0, 398.4] {
            guard let r = key(bottom, height: h) else { return XCTFail("no 7.08 pt key at \(h)") }
            XCTAssertEqual(r.bottom, h - 14.4, accuracy: 0.3)
        }
        guard let r = key(top, height: 398.4) else { return XCTFail("no 7.08 pt key at the top") }
        XCTAssertLessThan(r.bottom, 100)
        // (In other sizes the key stays 7.08 and the row, 1.2 of the size high but never under 14.16, grows up from its foot,
        // the key in its middle: lab cx-legsize in PowerPoint's print, key feet 14.4, 14.4, 14.52, 16.92 and 19.32 above the
        // frame's at 7, 9, 12, 16 and 20 pt; a top row's key 2.52 lower at 16 than at 9.)
        for (size, above) in [(7.0, 14.4), (9, 14.4), (12, 14.52), (16, 16.92), (20, 19.32)] {
            var sized = bottom
            sized.legendSize = size
            guard let r = key(sized, height: 398.4) else { return XCTFail("no 7.08 pt key at \(size) pt") }
            XCTAssertEqual(398.4 - r.bottom, above, accuracy: 0.15, "\(size) pt")
        }
        var top16 = top
        top16.legendSize = 16
        guard let r16 = key(top16, height: 398.4) else { return XCTFail("no 7.08 pt key at the top at 16 pt") }
        XCTAssertEqual(r16.bottom - r.bottom, 2.52, accuracy: 0.1)
    }

    /// A `cx:` chart's category names on a slide: their baseline 14.96 pt under the plot's foot at 9 pt (PowerPoint's prints of
    /// lo-forum-mso-de-138303's waterfall, chartex-lab2's waterfall and box-whiskers, lab cx-legend's twelve; ours were 16.65).
    func testACxChartsCategoryNamesStandWherePowerPointPrintsThem() {
        let pts = [1, 4, 5, 6, 9].enumerated().map { "<cx:pt idx=\"\($0.offset)\">\($0.element)</cx:pt>" }.joined()
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="5"><cx:pt idx="0">A</cx:pt><cx:pt idx="1">A</cx:pt><cx:pt idx="2">A</cx:pt><cx:pt idx="3">A</cx:pt><cx:pt idx="4">A</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="5">\(pts)</cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="boxWhisker"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:catScaling/><cx:tickLabels/></cx:axis><cx:axis id="1"><cx:valScaling/><cx:majorGridlines/><cx:tickLabels/></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard var c = ChartXML.readBoxWhisker(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        c.onSlide = true
        let canvas = BoxDotCanvas()
        ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
        // The plot's foot: the lowest gridline across it.
        guard let foot = canvas.lines.filter({ $0.0.dy == $0.1.dy && abs($0.0.dx - $0.1.dx) > 100 }).map(\.0.dy).max(),
              let name = canvas.baselines.max() else { return XCTFail("no plot or names") }
        XCTAssertEqual(name - foot, 14.96, accuracy: 0.1)
    }

    /// A single-level treemap on a slide lays strips along the shorter side, a strip growing while its last item gets less
    /// far from square as width / height - 1: PowerPoint's print of chartex-lab2 p4 sets 9,8,6,5,4,3,2,1 in 901 by 220 pt
    /// side by side, one to a strip (taking 3 into 4's strip would make 3 wider than tall).
    func testATreemapStripGrowsWhileItsLastItemGetsSquarer() {
        let r = ChartPainter._treemapStrips([9, 8, 6, 5, 4, 3, 2, 1], in: Rect.fromLTWH(0, 0, 901, 220))
        XCTAssertEqual(r.prefix(5).map { $0.height }, [220, 220, 220, 220, 220])
        XCTAssertEqual(r[4].width, 4.0 / 38 * 901, accuracy: 1e-6)
        XCTAssertEqual(r.reduce(0) { $0 + $1.width * $1.height }, 901 * 220, accuracy: 1e-6)
    }

    /// A group's name stands once, on its first row, and covers the rows below it; a sunburst runs equal sizes later row first.
    func testASunburstGroupNameCoversItsRows() {
        func xml(_ kind: String) -> String {
            """
            <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="4"><cx:pt idx="0">A</cx:pt><cx:pt idx="1">B</cx:pt><cx:pt idx="2">C</cx:pt></cx:lvl><cx:lvl ptCount="4"><cx:pt idx="0">First</cx:pt><cx:pt idx="3">Fourth</cx:pt></cx:lvl><cx:lvl ptCount="4"><cx:pt idx="0">Best</cx:pt></cx:lvl></cx:strDim><cx:numDim type="size"><cx:lvl ptCount="4"><cx:pt idx="0">3</cx:pt><cx:pt idx="1">3</cx:pt><cx:pt idx="2">2</cx:pt><cx:pt idx="3">1</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="\(kind)"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
            """
        }
        guard let sun = ChartXML.readSunburst(XNode.parse(Data(xml("sunburst").utf8))!),
              let tree = ChartXML.readSunburst(XNode.parse(Data(xml("treemap").utf8))!, treemap: true) else { return XCTFail("not read") }
        XCTAssertEqual(sun.sunburst?.map(\.name), ["Best"])
        XCTAssertEqual(sun.sunburst?[0].children.map(\.name), ["First", "Fourth"])
        XCTAssertEqual(sun.sunburst?[0].children[0].children.map(\.name), ["B", "A", "C"])
        XCTAssertEqual(tree.sunburst?[0].children[0].children.map(\.name), ["A", "B", "C"])
    }

    /// A waterfall's axis titles are read: the category axis's under the plot, the value axis's up its side (PowerPoint's print).
    func testAWaterfallReadsItsAxisTitles() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="2"><cx:pt idx="0">a</cx:pt><cx:pt idx="1">b</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">4</cx:pt><cx:pt idx="1">-3</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="waterfall"><cx:dataId val="0"/></cx:series></cx:plotAreaRegion><cx:axis id="0"><cx:catScaling gapWidth="0"/><cx:title><cx:tx><cx:txData><cx:v>Entry</cx:v></cx:txData></cx:tx><cx:txPr><a:p><a:r><a:rPr sz="900"/><a:t>Entry</a:t></a:r></a:p></cx:txPr></cx:title></cx:axis><cx:axis id="1"><cx:valScaling/><cx:title><cx:tx><cx:txData><cx:v>Change</cx:v></cx:txData></cx:tx></cx:title></cx:axis></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readWaterfall(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.categoryAxisTitle, "Entry")
        XCTAssertEqual(c.valueAxisTitle, "Change")
        XCTAssertEqual(c.axisTitleSize, 9)
    }

    /// A pareto's labels set "inEnd" stand inside the columns' tops (PowerPoint's print of chartex-lab pareto-gapwidth).
    func testAChartexColumnLabelsSetInEndAreRead() {
        let xml = """
        <cx:chartSpace xmlns:cx="http://schemas.microsoft.com/office/drawing/2014/chartex"><cx:chartData><cx:data id="0"><cx:strDim type="cat"><cx:lvl ptCount="2"><cx:pt idx="0">a</cx:pt><cx:pt idx="1">b</cx:pt></cx:lvl></cx:strDim><cx:numDim type="val"><cx:lvl ptCount="2"><cx:pt idx="0">4</cx:pt><cx:pt idx="1">3</cx:pt></cx:lvl></cx:numDim></cx:data></cx:chartData><cx:chart><cx:plotArea><cx:plotAreaRegion><cx:series layoutId="clusteredColumn"><cx:dataLabels pos="inEnd"><cx:visibility value="1"/></cx:dataLabels><cx:dataId val="0"/></cx:series></cx:plotAreaRegion></cx:plotArea></cx:chart></cx:chartSpace>
        """
        guard let c = ChartXML.readClusteredColumn(XNode.parse(Data(xml.utf8))!) else { return XCTFail("not read") }
        XCTAssertEqual(c.barLabelPos, "inEnd")
    }

    /// A chart this app cannot draw reads as nothing, so the frame keeps
    /// its own picture. (Every single kind is drawn since surfaces were,
    /// 5c5d43a4. An area under a line on one pair of axes is drawn too, since
    /// bc0dd4262 — chart-tdf140489's; an area beside a pie is still left alone.)
    func testAKindThisAppCannotDrawIsKept() {
        let ser = "<c:ser><c:val><c:numLit><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>1</c:v></c:pt></c:numLit></c:val></c:ser><c:axId val=\"1\"/><c:axId val=\"2\"/>"
        let combo = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:areaChart>\(ser)</c:areaChart><c:lineChart>\(ser)</c:lineChart></c:plotArea></c:chart></c:chartSpace>"
        XCTAssertNotNil(ChartXML.read(XNode.parse(Data(combo.utf8))!, color: { _ in nil }), "an area under a line on one pair of axes is drawn (bc0dd4262)")
        let odd = combo.replacingOccurrences(of: "<c:lineChart>\(ser)</c:lineChart>", with: "<c:pieChart>\(ser)</c:pieChart>")
        XCTAssertNil(ChartXML.read(XNode.parse(Data(odd.utf8))!, color: { _ in nil }))
        XCTAssertNotNil(ChartXML.read(XNode.parse(Data(combo.replacingOccurrences(of: "<c:lineChart>\(ser)</c:lineChart>", with: "").utf8))!, color: { _ in nil }), "the area alone is drawn")
    }

    /// Columns with a line over them on the same axes are one chart: the
    /// line's series kept beside the columns', with its marks, and written
    /// back as a line chart on those axes.
    func testAColumnAndLineCombinationIsAChart() throws {
        let combo = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><c:chart><c:plotArea><c:barChart><c:barDir val=\"col\"/><c:ser><c:val><c:numLit><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>5</c:v></c:pt><c:pt idx=\"1\"><c:v>6</c:v></c:pt></c:numLit></c:val></c:ser><c:axId val=\"1\"/><c:axId val=\"2\"/></c:barChart><c:lineChart><c:ser><c:tx><c:v>Then</c:v></c:tx><c:spPr><a:ln><a:noFill/></a:ln></c:spPr><c:marker><c:symbol val=\"circle\"/><c:size val=\"8\"/></c:marker><c:dPt><c:idx val=\"1\"/><c:marker><c:symbol val=\"none\"/></c:marker></c:dPt><c:val><c:numLit><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>3</c:v></c:pt><c:pt idx=\"1\"><c:v>9</c:v></c:pt></c:numLit></c:val></c:ser><c:axId val=\"1\"/><c:axId val=\"2\"/></c:lineChart></c:plotArea></c:chart></c:chartSpace>"
        let c = try XCTUnwrap(ChartXML.read(XNode.parse(Data(combo.utf8))!, color: { _ in nil }))
        XCTAssertEqual(c.type, .column)
        XCTAssertEqual(c.lineSeries.count, 1)
        XCTAssertEqual(c.lineSeries[0].values, [3, 9])
        XCTAssertEqual(c.lineSeries[0].marker, "circle")
        XCTAssertEqual(c.lineSeries[0].markerSize, 8)
        XCTAssertTrue(c.lineSeries[0].lineHidden)
        XCTAssertEqual(c.lineSeries[0].unmarked, [1])
        XCTAssertNil(c.title, "two series: no title from a name")
        let back = try reread(c)
        XCTAssertEqual(back.lineSeries.map(\.values), c.lineSeries.map(\.values))
        XCTAssertEqual(back.lineSeries.first?.unmarked, [1])
    }

    /// A radar chart is read and drawn: its style, and its series' lines
    /// not taken for outlines.
    func testARadarChartIsAChart() throws {
        let radar = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><c:chart><c:plotArea><c:radarChart><c:radarStyle val=\"filled\"/><c:ser><c:spPr><a:ln w=\"28575\"><a:solidFill><a:srgbClr val=\"FF0000\"/></a:solidFill></a:ln></c:spPr><c:val><c:numLit><c:ptCount val=\"3\"/><c:pt idx=\"0\"><c:v>1</c:v></c:pt><c:pt idx=\"1\"><c:v>2</c:v></c:pt><c:pt idx=\"2\"><c:v>3</c:v></c:pt></c:numLit></c:val></c:ser></c:radarChart></c:plotArea></c:chart></c:chartSpace>"
        let c = try XCTUnwrap(ChartXML.read(XNode.parse(Data(radar.utf8))!, color: { _ in Color(0xFFFF0000) }))
        XCTAssertEqual(c.type, .radar)
        XCTAssertTrue(c.radarFilled)
        XCTAssertNil(c.series[0].outline)
        XCTAssertTrue(c.plainText, "no colour given: the theme's text colour")
    }

    func testADoughnutIsAPieWithAHole() throws {
        let doughnut = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:doughnutChart><c:varyColors val=\"1\"/><c:ser><c:val><c:numLit><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>1</c:v></c:pt><c:pt idx=\"1\"><c:v>3</c:v></c:pt></c:numLit></c:val></c:ser><c:firstSliceAng val=\"0\"/><c:holeSize val=\"75\"/></c:doughnutChart></c:plotArea></c:chart></c:chartSpace>"
        let c = try XCTUnwrap(ChartXML.read(XNode.parse(Data(doughnut.utf8))!, color: { _ in nil }))
        XCTAssertEqual(c.type, .doughnut)
        XCTAssertEqual(c.holeSize, 75)
        XCTAssertFalse(c.type.hasAxes)
        let xml = ChartXML.chartSpace(c)
        XCTAssertTrue(xml.contains("<c:doughnutChart>") && xml.contains("<c:holeSize val=\"75\"/>"))
        XCTAssertEqual(try reread(c), c)
    }
    func testAPiePointsOwnLabelTextIsRead() throws {
        // zh-61aaad09's pie writes its labels out, "109646, 15.85%": Word
        // prints them as they stand, where ours drew the percent alone, "16%".
        let pie = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><c:chart><c:plotArea><c:pieChart><c:varyColors val=\"1\"/><c:ser><c:dLbls><c:dLbl><c:idx val=\"0\"/><c:tx><c:rich><a:bodyPr/><a:p><a:r><a:t>109646, 15.85%</a:t></a:r></a:p></c:rich></c:tx><c:dLblPos val=\"bestFit\"/><c:showVal val=\"1\"/><c:showPercent val=\"1\"/></c:dLbl><c:showVal val=\"0\"/><c:showPercent val=\"0\"/></c:dLbls><c:val><c:numLit><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>109646</c:v></c:pt><c:pt idx=\"1\"><c:v>582054</c:v></c:pt></c:numLit></c:val></c:ser></c:pieChart></c:plotArea></c:chart></c:chartSpace>"
        let c = try XCTUnwrap(ChartXML.read(XNode.parse(Data(pie.utf8))!, color: { _ in nil }))
        XCTAssertEqual(c.pieLabels?.texts[0], "109646, 15.85%")
        XCTAssertNil(c.pieLabels?.texts[1])
    }


    /// An axis whose labels say 12 pt outright is a size of its own on a sheet (Excel's default there is 9), so scaling
    /// the stated sizes for a sheet keeps it at 12 x the scale, where an unstated size stays the default.
    func testAnAxisStating12PtIsASizeOfItsOwnOnASheet() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        func read(_ axisSize: String) throws -> Chart {
            let xml = """
            <c:chartSpace \(ns)><c:chart><c:plotArea><c:barChart><c:barDir val="col"/>
            <c:ser><c:idx val="0"/><c:order val="0"/><c:tx><c:v>S</c:v></c:tx><c:val><c:numRef><c:numCache><c:ptCount val="1"/><c:pt idx="0"><c:v>8</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser>
            <c:axId val="1"/><c:axId val="2"/></c:barChart><c:catAx><c:axId val="1"/><c:axPos val="b"/></c:catAx>
            <c:valAx><c:axId val="2"/><c:axPos val="l"/>\(axisSize)</c:valAx></c:plotArea></c:chart><c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr><a:solidFill><a:schemeClr val="tx1"><a:lumMod val="65000"/><a:lumOff val="35000"/></a:schemeClr></a:solidFill></a:defRPr></a:pPr></a:p></c:txPr></c:chartSpace>
            """
            return try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { _ in nil }))
        }
        let stated = try read("<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz=\"1200\"/></a:pPr></a:p></c:txPr>")
        XCTAssertEqual(stated.statedTextScaled(by: 0.75).valueLabelSize ?? 0, 9, accuracy: 0.001)
        XCTAssertNil(try read("").statedTextScaled(by: 0.75).valueLabelSize)
    }
}

extension ChartTests {
    /// A Word bar chart's data table (Quick Layout 5) stands under the value axis, 11 pt in from the chart's left, right
    /// and foot, not under the plot alone: Word's print of lab wobql2's q-bar-5 (table 83.0-493.0 x 281.4-335.5 in a
    /// 432 x 252 chart at 72, 94.5), its categories' row one line deep.
    func testAWordBarChartsDataTableSpansTheChart() throws {
        var c = Chart.sample(.bar)
        c.onSlide = false
        c = try XCTUnwrap(ChartQuickLayout.layouts(for: c).first { $0.name == "Layout 5" }).applied(to: c)
        XCTAssertNotNil(c.dataTable)
        let canvas = BoxDotCanvas()
        ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 432, 252), pxPerPt: 1, theme: DeckTheme())
        let across = canvas.lines.filter { abs($0.0.dy - $0.1.dy) < 0.01 && $0.0.dy > 150 }
        XCTAssertEqual(across.map { min($0.0.dx, $0.1.dx) }.min() ?? 0, 11, accuracy: 0.5)
        XCTAssertEqual(across.map { max($0.0.dx, $0.1.dx) }.max() ?? 0, 421, accuracy: 0.5)
        XCTAssertEqual(across.map(\.0.dy).max() ?? 0, 241, accuracy: 0.5)
        let ys = Set(across.map { ($0.0.dy * 10).rounded() / 10 }).sorted()
        XCTAssertEqual(ys.count, 5, "the outline's top, under the categories, between the three series and the foot")
        XCTAssertEqual(ys[1] - ys[0], 11, accuracy: 0.3, "the categories' row one 9 pt line deep")
    }
}

private final class BoxDotCanvas: Canvas {
    var dots: [Offset] = []
    var rects: [Rect] = []
    var lines: [(Offset, Offset)] = []
    var stroked = 0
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
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) { lines.append((p1, p2)) }
    func drawPaint(_ paint: Paint) {}
    func drawRect(_ rect: Rect, _ paint: Paint) { rects.append(rect) }
    func drawRRect(_ rrect: RRect, _ paint: Paint) {}
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
    func drawOval(_ rect: Rect, _ paint: Paint) {}
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) { if paint.style == .fill { dots.append(c) } }
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
    func drawPath(_ path: Path, _ paint: Paint) {}
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) {}
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawPicture(_ picture: any FlutterSwiftBridge.Picture) {}
    var baselines: [Double] = []
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) {
        baselines.append(offset.dy + paragraph.alphabeticBaseline)
        texts.append((offset.dx, paragraph.longestLine))
    }
    var texts: [(x: Double, width: Double)] = []
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) {}
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) {}
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) {}
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) {}
}
