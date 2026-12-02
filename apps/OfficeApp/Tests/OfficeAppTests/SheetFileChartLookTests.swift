// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// A file's own chart in a sheet looks as Excel prints it: category gridlines only where its axis has them (a date axis at its major unit,
/// not at every date; `tickMarkSkip` marks), and a trendline in the dash the file gives it.
final class SheetFileChartLookTests: XCTestCase {
    private let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""

    private func paint(_ xml: String) throws -> FileChartSpyCanvas {
        var c = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { n in n.first("a:srgbClr")?["val"].flatMap { Int($0, radix: 16) }.map { Color(0xFF000000 | $0) } }))
        c.onSheet = true
        let canvas = FileChartSpyCanvas()
        ChartPainter.paint(c, canvas, Rect.fromLTWH(0, 0, 400, 300), pxPerPt: 1, theme: DeckTheme())
        return canvas
    }

    private func lineChart(axis: String) -> String {
        let cats = (0 ..< 10).map { "<c:pt idx=\"\($0)\"><c:v>\(43466 + $0 * 10)</c:v></c:pt>" }.joined()
        let vals = [8, 11, 8, 11, 10, 8, 7, 9, 12, 6].enumerated().map { "<c:pt idx=\"\($0.offset)\"><c:v>\($0.element)</c:v></c:pt>" }.joined()
        return """
        <c:chartSpace \(ns)><c:chart><c:autoTitleDeleted val="1"/><c:plotArea><c:lineChart><c:grouping val="standard"/>
        <c:ser><c:idx val="0"/><c:order val="0"/><c:cat><c:numRef><c:numCache><c:formatCode>yyyy-mm-dd</c:formatCode><c:ptCount val="10"/>\(cats)</c:numCache></c:numRef></c:cat>
        <c:val><c:numRef><c:numCache><c:ptCount val="10"/>\(vals)</c:numCache></c:numRef></c:val></c:ser><c:axId val="1"/><c:axId val="2"/></c:lineChart>
        \(axis)<c:valAx><c:axId val="2"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:axPos val="l"/><c:crossAx val="1"/></c:valAx></c:plotArea></c:chart></c:chartSpace>
        """
    }

    /// A date axis whose major unit is one month: its gridlines stand on the first of each month (1 Jan, 1 Feb, 1 Mar, 1 Apr), the 1st of a month
    /// that falls between two 10-day categories between them, not one line at every date (tdf137917's print).
    func testADateAxisHasItsGridlinesAtItsMajorUnit() throws {
        let date = "<c:dateAx><c:axId val=\"1\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:axPos val=\"b\"/><c:majorGridlines/><c:numFmt formatCode=\"yyyy\\-mm\\-dd\" sourceLinked=\"1\"/><c:crossAx val=\"2\"/><c:auto val=\"1\"/><c:baseTimeUnit val=\"days\"/><c:majorUnit val=\"1\"/><c:majorTimeUnit val=\"months\"/></c:dateAx>"
        let xs = try paint(lineChart(axis: date)).verticals.sorted()
        XCTAssertEqual(xs.count, 4, "\(xs)")
        // 1 Jan is category 0, 1 Apr category 9, 1 Feb 3.1 and 1 Mar 5.9 of the 9 gaps between them.
        let span = xs[3] - xs[0]
        XCTAssertEqual((xs[1] - xs[0]) / span, 3.1 / 9, accuracy: 0.001)
        XCTAssertEqual((xs[2] - xs[0]) / span, 5.9 / 9, accuracy: 0.001)
    }

    func testADateAxisWithoutGridlinesHasNone() throws {
        let date = "<c:dateAx><c:axId val=\"1\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:axPos val=\"b\"/><c:numFmt formatCode=\"yyyy\\-mm\\-dd\" sourceLinked=\"1\"/><c:crossAx val=\"2\"/><c:auto val=\"1\"/><c:baseTimeUnit val=\"days\"/><c:majorUnit val=\"1\"/><c:majorTimeUnit val=\"months\"/></c:dateAx>"
        XCTAssertEqual(try paint(lineChart(axis: date)).verticals.count, 0)
    }

    func testACategoryAxisWithGridlinesStillHasThemAtEveryCategory() throws {
        let cat = "<c:catAx><c:axId val=\"1\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:axPos val=\"b\"/><c:majorGridlines/><c:crossAx val=\"2\"/></c:catAx>"
        XCTAssertEqual(try paint(lineChart(axis: cat)).verticals.count, 11)
    }

    func testTickMarkSkipSpacesTheCategoryGridlines() throws {
        let cat = "<c:catAx><c:axId val=\"1\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:axPos val=\"b\"/><c:majorGridlines/><c:crossAx val=\"2\"/><c:tickMarkSkip val=\"3\"/></c:catAx>"
        XCTAssertEqual(try paint(lineChart(axis: cat)).verticals.count, 4)
    }

    func testATrendlineIsDrawnInTheDashTheFileNamesForIt() throws {
        func chart(_ dash: String) -> String {
            let xs = (0 ..< 5).map { "<c:pt idx=\"\($0)\"><c:v>\($0)</c:v></c:pt>" }.joined()
            let ys = [8, 4, 5, 6, 7].enumerated().map { "<c:pt idx=\"\($0.offset)\"><c:v>\($0.element)</c:v></c:pt>" }.joined()
            return """
            <c:chartSpace \(ns)><c:chart><c:autoTitleDeleted val="1"/><c:plotArea><c:scatterChart><c:scatterStyle val="lineMarker"/>
            <c:ser><c:idx val="0"/><c:order val="0"/><c:spPr><a:ln w="12700"><a:solidFill><a:srgbClr val="0000FF"/></a:solidFill></a:ln></c:spPr><c:marker><c:symbol val="none"/></c:marker>
            <c:trendline><c:spPr><a:ln w="50800" cap="rnd"><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill>\(dash)</a:ln></c:spPr><c:trendlineType val="poly"/><c:order val="2"/></c:trendline>
            <c:xVal><c:numRef><c:numCache><c:ptCount val="5"/>\(xs)</c:numCache></c:numRef></c:xVal><c:yVal><c:numRef><c:numCache><c:ptCount val="5"/>\(ys)</c:numCache></c:numRef></c:yVal></c:ser>
            <c:axId val="1"/><c:axId val="2"/></c:scatterChart><c:valAx><c:axId val="1"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:axPos val="b"/><c:crossAx val="2"/></c:valAx>
            <c:valAx><c:axId val="2"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:axPos val="l"/><c:crossAx val="1"/></c:valAx></c:plotArea></c:chart></c:chartSpace>
            """
        }
        let red = Color(0xFFFF0000)
        let all = try paint(chart("")).strokes
        XCTAssertTrue(all.contains { $0.color == red }, "\(all.map { "\($0.color) \($0.contours)" })")
        let solid = all.first { $0.color == red }
        let dotted = try paint(chart("<a:prstDash val=\"sysDot\"/>")).strokes.first { $0.color == red }
        XCTAssertEqual(solid?.contours, 1)
        XCTAssertGreaterThan(dotted?.contours ?? 0, 10)
    }
}

/// Records the long level lines (the gridlines) and every paragraph with where it was drawn.
private final class FileChartSpyCanvas: Canvas {
    var verticals: [Double] = []
    var strokes: [(color: Color, contours: Int)] = []
    var texts: [(paragraph: any Paragraph, at: Offset)] = []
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
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) { if abs(p1.dx - p2.dx) < 0.01, abs(p1.dy - p2.dy) > 50 { verticals.append(p1.dx) } }
    func drawPaint(_ paint: Paint) {}
    func drawRect(_ rect: Rect, _ paint: Paint) {}
    func drawRRect(_ rrect: RRect, _ paint: Paint) {}
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
    func drawOval(_ rect: Rect, _ paint: Paint) {}
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) {}
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
    func drawPath(_ path: Path, _ paint: Paint) {
        guard paint.style == .stroke else { return }
        var n = 0
        for _ in path.computeMetrics() { n += 1 }
        strokes.append((paint.color, n))
    }
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) {}
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawPicture(_ picture: any FlutterSwiftBridge.Picture) {}
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) { texts.append((paragraph, offset)) }
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) {}
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) {}
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) {}
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) {}
}
