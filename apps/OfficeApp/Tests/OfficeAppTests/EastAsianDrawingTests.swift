// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// W-CH-4, against Word for Windows' print of the sample (east-asian-sample.docx): the marks over a run set with emphasis
/// are drawn (a dot, a ring, a comma, over each character), a run set horizontal in vertical stands turned and takes a tall
/// line, and a fitted group puts its spacing after every character but the last.
final class EastAsianDrawingTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    private func laidOut(_ doc: RichDocument) -> (RichLayout, RichTextTheme, RichDocument) {
        let onWin = DocxFormat.wordOnWindows, was = RichTextTheme.wordWindowsPages
        DocxFormat.wordOnWindows = true; RichTextTheme.wordWindowsPages = true
        var doc = doc
        doc.readFromFile = true
        doc.usesEastAsianLayout = true
        doc.compatibilityMode = 15
        let theme = RichTextTheme(fontFamily: OfficeFonts.serif)
        theme.wordRules = true
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        let layout = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        layout.pageSetup = .letter
        layout.width = PageSetup.letter.columnWidth * theme.pixelsPerPoint
        layout.ensureLaidOut(doc)
        DocxFormat.wordOnWindows = onWin; RichTextTheme.wordWindowsPages = was
        return (layout, theme, doc)
    }

    private func controller(_ text: String) -> RichDocumentController {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: text)]))
        c.selectAll()
        c.applyCharStyle { $0.fontSize = 12; $0.fontFamily = "MS Mincho"; $0.eastAsiaFontFamily = "MS Mincho" }
        return c
    }

    private func marks(_ kind: String) -> MarkSpyCanvas {
        let c = controller("重要")
        c.applyCharStyle { $0.emphasis = kind.isEmpty ? nil : kind }
        let (layout, _, doc) = laidOut(c.document)
        let onWin = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = onWin }
        let canvas = MarkSpyCanvas()
        layout.paint(canvas, visible: layout.pageRect(0), document: doc, selection: nil, caret: nil)
        return canvas
    }

    /// The marks stand over the first line's text inside the paragraph's rows: a mark above them is cut at the rows' edge
    /// (the Word print has each clear above its character, and the line room for them).
    func testOverMarksStandInsideTheParagraphsRows() {
        for kind in ["circle"] {
            let canvas = marks(kind)
            XCTAssertFalse(canvas.circles.isEmpty)
            for m in canvas.circles {
                XCTAssertGreaterThanOrEqual(m.absoluteY - m.radius, canvas.clipTop - 0.01, "\(kind) mark cut at the row's top: \(m)")
            }
        }
    }

    /// Word sets the over-dot as a "．" text glyph (a line of the page's text in its PDF), one over each character, not a shape:
    /// drawn as a circle it was two lines lost on xb docx-837e72c4 (100.0 -> 93.1).
    func testDotMarksAreTextGlyphsOverEachCharacter() {
        let canvas = marks("dot"), plain = marks("")
        XCTAssertTrue(canvas.circles.filter { !$0.stroked }.isEmpty, "\(canvas.circles)")
        XCTAssertEqual(canvas.paragraphs - plain.paragraphs, 2)
    }

    func testCircleMarksAreRings() {
        let canvas = marks("circle")
        let rings = canvas.circles.filter { $0.stroked }
        XCTAssertEqual(rings.count, 2, "\(canvas.circles)")
        XCTAssertTrue(rings.allSatisfy { $0.radius > 1 })
    }

    func testCommaMarksAreStrokes() {
        let canvas = marks("comma")
        XCTAssertEqual(canvas.paths, 2, "\(canvas.circles)")
    }

    /// Word's print: "令和12年" in a 12pt line stands sideways, its run 4 em tall; the line takes that height.
    func testHorizontalInVerticalTurnsTheRunAndTakesATallLine() {
        let flat = controller("縦中横 令和12年")
        let (flatLayout, theme, _) = laidOut(flat.document)
        let c = controller("縦中横 令和12年")
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 4), focus: RichPosition(paragraph: 0, offset: 9))
        c.setEastAsianLayout { $0.vertical = true }
        let (layout, _, _) = laidOut(c.document)
        let px = theme.pixelsPerPoint
        XCTAssertLessThan(flatLayout.totalHeight / px, 30)
        XCTAssertGreaterThan(layout.totalHeight / px, 40, "the run is turned and the line is as tall as it is long")
    }

    /// Word writes the spacing on every character but the last, which is a run of its own; the group is as wide as asked.
    func testFitTextSpacesEveryCharacterButTheLast() {
        let c = controller("氏名 住所")
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 2))
        c.setFitText(width: 60)
        let runs = c.document.paragraphs[0].runs
        XCTAssertEqual(runs.first?.style.letterSpacing ?? 0, 36, accuracy: 0.1)
        XCTAssertNil(runs.first(where: { $0.length == 1 && $0.style.keptXML?.containsSubstring("w:fitText") == true && $0.style.letterSpacing == nil })?.style.letterSpacing)
        XCTAssertGreaterThanOrEqual(runs.count, 3, "氏, 名 (fitted, no spacing), and the rest")
        let (layout, theme, doc) = laidOut(c.document)
        let x0 = layout.caretRect(RichPosition(paragraph: 0, offset: 0), doc).left
        let x1 = layout.caretRect(RichPosition(paragraph: 0, offset: 1), doc).left
        let x2 = layout.caretRect(RichPosition(paragraph: 0, offset: 2), doc).left
        let px = theme.pixelsPerPoint
        XCTAssertEqual((x1 - x0) / px, 48, accuracy: 1, "氏 and its 36pt of spacing")
        XCTAssertEqual((x2 - x0) / px, 60, accuracy: 1, "the group is 60pt wide, nothing after 名")
    }
}

private final class MarkSpyCanvas: Canvas {
    var circles: [(center: Offset, radius: Double, stroked: Bool, absoluteY: Double)] = []
    var clipTop = -1e9
    var shiftY = 0.0
    var paths = 0
    var paragraphs = 0
    var stack: [(Double, Double)] = []
    func save() { stack.append((shiftY, clipTop)) }
    func saveLayer(_ bounds: Rect?, _ paint: Paint) {}
    func restore() { if let top = stack.popLast() { shiftY = top.0; clipTop = top.1 } }
    func restoreToCount(_ count: Int) {}
    func getSaveCount() -> Int { 1 }
    func translate(_ dx: Double, _ dy: Double) { shiftY += dy }
    func scale(_ sx: Double, _ sy: Double?) {}
    func rotate(_ radians: Double) {}
    func skew(_ sx: Double, _ sy: Double) {}
    func transform(_ matrix4: [Double]) {}
    func getTransform() -> [Double] { [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] }
    func clipRect(_ rect: Rect, clipOp: ClipOp, doAntiAlias: Bool) { clipTop = max(clipTop, rect.top) }
    func clipRRect(_ rrect: RRect, doAntiAlias: Bool) {}
    func clipRSuperellipse(_ rsuperellipse: RSuperellipse, doAntiAlias: Bool) {}
    func clipPath(_ path: Path, doAntiAlias: Bool) {}
    func getLocalClipBounds() -> Rect { Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6) }
    func getDestinationClipBounds() -> Rect { Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6) }
    func drawColor(_ color: Color, _ blendMode: BlendMode) {}
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) {}
    func drawPaint(_ paint: Paint) {}
    func drawRect(_ rect: Rect, _ paint: Paint) {}
    func drawRRect(_ rrect: RRect, _ paint: Paint) {}
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
    func drawOval(_ rect: Rect, _ paint: Paint) {}
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) { circles.append((c, radius, paint.style == .stroke, c.dy + shiftY)) }
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
    func drawPath(_ path: Path, _ paint: Paint) { if paint.style == .stroke { paths += 1 } }
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) {}
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawPicture(_ picture: any FlutterSwiftBridge.Picture) {}
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) { paragraphs += 1 }
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) {}
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) {}
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) {}
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) {}
}
