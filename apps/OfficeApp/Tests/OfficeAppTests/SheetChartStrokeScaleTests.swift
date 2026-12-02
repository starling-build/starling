// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// A sheet chart's strokes are the widths in points the file states, on the page: Excel for Windows' print of a 2.25 pt combination
/// line has `2.25 w` (ours `1.6875`, the painter's scale of 0.75), a gridline 0.75 (ours 0.5625).
final class SheetChartStrokeScaleTests: XCTestCase {
    private final class WidthCanvas: Canvas {
        var widths: [(color: Color, width: Double)] = []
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
        func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) { if paint.style == .stroke { widths.append((paint.color, paint.strokeWidth)) } }
        func drawPaint(_ paint: Paint) {}
        func drawRect(_ rect: Rect, _ paint: Paint) {}
        func drawRRect(_ rrect: RRect, _ paint: Paint) {}
        func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
        func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
        func drawOval(_ rect: Rect, _ paint: Paint) {}
        func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) {}
        func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
        func drawPath(_ path: Path, _ paint: Paint) { if paint.style == .stroke { widths.append((paint.color, paint.strokeWidth)) } }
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

    func testTheWrapperDrawsStrokesFourThirdsAsWideAndLeavesFillsAndThePaintAsTheyWere() {
        let base = WidthCanvas(), wrapped = PointStrokeCanvas(base)
        let p = Paint(); p.style = .stroke; p.strokeWidth = 2.25; p.color = Color(0xFFED7D31)
        wrapped.drawLine(Offset(0, 0), Offset(10, 0), p)
        wrapped.drawPath(Path(), p)
        XCTAssertEqual(base.widths.map(\.width), [3.0, 3.0])
        XCTAssertEqual(p.strokeWidth, 2.25, accuracy: 1e-6, "the painter's paint is put back")
        p.style = .fill
        wrapped.drawPath(Path(), p)
        XCTAssertEqual(base.widths.count, 2, "a fill is not a stroke")
    }

    /// The sheet's own painter call, as `SheetGrid` makes it: a 2.25 pt line series comes out 2.25 pt wide once the wrapper is in.
    func testASheetLineSeriesIsItsStatedWidthInPoints() throws {
        let ns = "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
        let pts = (0 ..< 4).map { "<c:pt idx=\"\($0)\"><c:v>\($0 + 1)</c:v></c:pt>" }.joined()
        let cats = (0 ..< 4).map { "<c:pt idx=\"\($0)\"><c:v>C\($0)</c:v></c:pt>" }.joined()
        let xml = """
        <c:chartSpace \(ns)><c:chart><c:autoTitleDeleted val="1"/><c:plotArea><c:lineChart><c:grouping val="standard"/>
        <c:ser><c:idx val="0"/><c:order val="0"/><c:spPr><a:ln w="28575"><a:solidFill><a:srgbClr val="ED7D31"/></a:solidFill></a:ln></c:spPr><c:marker><c:symbol val="none"/></c:marker>
        <c:cat><c:strRef><c:f>S!$A$1:$A$4</c:f><c:strCache><c:ptCount val="4"/>\(cats)</c:strCache></c:strRef></c:cat>
        <c:val><c:numRef><c:f>S!$B$1:$B$4</c:f><c:numCache><c:ptCount val="4"/>\(pts)</c:numCache></c:numRef></c:val></c:ser>
        <c:axId val="1"/><c:axId val="2"/></c:lineChart><c:catAx><c:axId val="1"/><c:axPos val="b"/><c:crossAx val="2"/></c:catAx>
        <c:valAx><c:axId val="2"/><c:axPos val="l"/><c:majorGridlines/><c:crossAx val="1"/></c:valAx></c:plotArea></c:chart></c:chartSpace>
        """
        var chart = try XCTUnwrap(ChartXML.read(XCTUnwrap(XNode.parse(Data(xml.utf8))), color: { n in n.first("a:srgbClr")?["val"].flatMap { Int($0, radix: 16) }.map { Color(0xFF000000 | $0) } }))
        chart.onSheet = true
        func widths(_ wrap: Bool) -> [Double] {
            let base = WidthCanvas()
            ChartPainter.paint(chart, wrap ? PointStrokeCanvas(base) : base, Rect.fromLTWH(0, 0, 400, 250), pxPerPt: 0.75, theme: DeckTheme())
            XCTAssertFalse(base.widths.isEmpty, "something is stroked")
            // (The series' orange: not the grey gridlines and axes.)
            var orange: [Double] = []
            for stroke in base.widths where stroke.color.red > 200 && stroke.color.blue < 80 { orange.append(stroke.width) }
            return orange
        }
        XCTAssertEqual(widths(false).first ?? 0, 1.6875, accuracy: 0.01, "the painter alone: 2.25 pt at a scale of 0.75")
        XCTAssertEqual(widths(true).first ?? 0, 2.25, accuracy: 0.01, "through the wrapper, the stated 2.25 pt")
    }
}
