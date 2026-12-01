// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// Word for Windows grows a line to hold its run's text effect, and sets a reflection's picture further down by its distance
/// (its print of ~/starling-word-check/mac-ipad/text-effects, Calibri 24 pt, 1.08 spacing: a plain line steps 39.6 pt; the line of a
/// half-height reflection touching the text 6.87 more, 4 pt further 14.28; a glow of 11 pt 4.1 more above and below).
final class TextEffectLineTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    static let half = "<w14:reflection w14:blurRad=\"6350\" w14:stA=\"50000\" w14:stPos=\"0\" w14:endA=\"300\" w14:endPos=\"55000\" w14:dist=\"\(0)\" w14:dir=\"5400000\" w14:fadeDir=\"5400000\" w14:sx=\"100000\" w14:sy=\"-100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"bl\"/>"
    static func half(dist: Int) -> String { half.replacingAll("w14:dist=\"0\"", with: "w14:dist=\"\(dist)\"") }
    static let glow11 = "<w14:glow w14:rad=\"139700\"><w14:srgbClr w14:val=\"4472C4\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:glow>"

    /// The document of paragraphs `effects` (one run each, "Calibri" 24 pt), laid out as Word for Windows does.
    private func build(_ effects: [String]) throws -> (doc: RichDocument, layout: RichLayout, theme: RichTextTheme) {
        let onWin = DocxFormat.wordOnWindows, was = RichTextTheme.wordWindowsPages
        DocxFormat.wordOnWindows = true; RichTextTheme.wordWindowsPages = true
        defer { DocxFormat.wordOnWindows = onWin; RichTextTheme.wordWindowsPages = was }
        var entries = try Zip.read(try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "x")]), pageSetup: .letter))
        let di = entries.firstIndex { $0.name == "word/document.xml" }!
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        if !xml.containsSubstring("xmlns:w14=") { let at = xml.rangeOfSubstring("<w:document ")!; xml.replaceSubrange(at, with: "<w:document xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\" ") }
        let a = xml.rangeOfSubstring("<w:body>")!, b = xml.rangeOfSubstring("<w:sectPr")!
        let body = effects.map { "<w:p><w:pPr><w:spacing w:after=\"160\" w:line=\"259\" w:lineRule=\"auto\"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\"/><w:sz w:val=\"48\"/>\($0)</w:rPr><w:t>Effect</w:t></w:r></w:p>" }.joined()
        xml.replaceSubrange(a.upperBound ..< b.lowerBound, with: body)
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        var doc = try DocxFormat.read(try Zip.write(entries)).document
        doc.readFromFile = true
        let theme = RichTextTheme(fontFamily: OfficeFonts.serif)
        theme.wordRules = true
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        let layout = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        layout.pageSetup = .letter
        layout.width = PageSetup.letter.columnWidth * theme.pixelsPerPoint
        layout.ensureLaidOut(doc)
        return (doc, layout, theme)
    }

    private func tops(_ effects: [String]) throws -> [Double] {
        let (doc, layout, theme) = try build(effects)
        return doc.paragraphs.indices.map { layout.caretRect(RichPosition(paragraph: $0, offset: 0), doc).top / theme.pixelsPerPoint }
    }

    /// The pictures the document's page draws (a shadow's or glow's halo, a reflection), as rectangles in points from the page's corner.
    private func pictures(_ effects: [String]) throws -> [Rect] {
        let (doc, layout, theme) = try build(effects)
        let onWin = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = onWin }
        let canvas = PictureSpyCanvas()
        layout.paint(canvas, visible: layout.pageRect(0), document: doc, selection: nil, caret: nil)
        let k = theme.pixelsPerPoint
        return canvas.pictures.map { Rect.fromLTWH($0.left / k, $0.top / k, $0.width / k, $0.height / k) }
    }

    /// How much taller than plain the paragraphs from `from` up to `to` stand together (the caret's top steps by a line's own box, whose
    /// split above and below the baseline the caret does not show, so the sum over the neighbours is what is compared with Word's pitches).
    private func growth(_ effects: [String], from: Int, to: Int) throws -> Double {
        let t = try tops(effects)
        let plain = try tops(effects.map { _ in "" })
        return (t[to] - t[from]) - (plain[to] - plain[from])
    }

    func testAReflectionGrowsItsLineByItsFadePastTheDescent() throws {
        // Word: the step from the half-height reflection's line to the next one is 6.87 more than a plain line's.
        XCTAssertEqual(try growth(["", Self.half(dist: 0), ""], from: 0, to: 2), 6.87, accuracy: 0.6)
        // A plain line grows nothing.
        XCTAssertEqual(try growth(["", "", ""], from: 0, to: 2), 0, accuracy: 0.01)
    }

    func testAReflectionsDistanceGrowsTheLineToo() throws {
        let touching = try growth(["", Self.half(dist: 0), ""], from: 0, to: 2), offset = try growth(["", Self.half(dist: 50800), ""], from: 0, to: 2)
        XCTAssertEqual(offset - touching, 7.2, accuracy: 0.8)
    }

    func testAGlowGrowsItsLineAboveAndBelow() throws {
        // Word: 4.1 into the first glow line, 8.3 between two, 4.1 out of the last: 16.5 over two lines.
        XCTAssertEqual(try growth(["", Self.glow11, Self.glow11, ""], from: 0, to: 3), 16.5, accuracy: 1.2)
    }

    static let shadow = "<w14:shadow w14:blurRad=\"50800\" w14:dist=\"38100\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"40000\"/></w14:srgbClr></w14:shadow>"

    /// A shadow is a soft picture on screen in Windows mode (as it is in the PDF), not the engine's sharp second copy of the text.
    func testAShadowIsASoftPictureOnScreen() throws {
        let (_, _, theme) = try build([Self.shadow])
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = false }
        var style = CharStyle()
        style.shadow = CharShadow(color: Color(0x66000000), dx: 2, dy: 2, blur: 4)
        XCTAssertEqual(theme.textStyle(for: style, in: RichParagraphStyle(), scale: 1).shadows?.count ?? 0, 0, "no sharp copy under the letters")
        XCTAssertEqual(try pictures([Self.shadow]).count, 1)
    }

    func testAGlowIsASoftPictureOnScreen() throws {
        XCTAssertEqual(try pictures([Self.glow11]).count, 1)
    }

    /// A run with a glow and a shadow draws both, a picture each (Word's "Outline and shadow and glow" line).
    func testAGlowAndAShadowDrawTogether() throws {
        XCTAssertEqual(try pictures([Self.glow11 + Self.shadow]).count, 2)
        let (doc, _, _) = try build([Self.glow11 + Self.shadow])
        let style = doc.paragraphs[0].runs[0].style
        XCTAssertNotNil(style.shadow); XCTAssertNotNil(style.textGlow)
        XCTAssertEqual(style.shadow?.glow, false)
        XCTAssertEqual(style.textGlow?.glow, true)
        // And both are kept through a save.
        let saved = String(decoding: try XCTUnwrap(Zip.read(try DocxFormat.write(doc, pageSetup: .letter)).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(saved.containsSubstring("<w14:glow ") && saved.containsSubstring("<w14:shadow "), saved)
    }

    /// Word sets a reflection's picture below the baseline by 1.15 of its distance (24 pt): an 8 pt reflection stands 9.3 pt further down than a touching one.
    func testAReflectionStandsFurtherDownByItsDistance() throws {
        let touching = try XCTUnwrap(try pictures([Self.half(dist: 0)]).first), far = try XCTUnwrap(try pictures([Self.half(dist: 101600)]).first)
        XCTAssertEqual(far.top - touching.top, 9.3, accuracy: 0.8)
    }
}

private final class PictureSpyCanvas: Canvas {
    var pictures: [Rect] = []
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
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) {}
    func drawPaint(_ paint: Paint) {}
    func drawRect(_ rect: Rect, _ paint: Paint) {}
    func drawRRect(_ rrect: RRect, _ paint: Paint) {}
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
    func drawOval(_ rect: Rect, _ paint: Paint) {}
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) {}
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
    func drawPath(_ path: Path, _ paint: Paint) {}
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) {}
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) { pictures.append(dst) }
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
