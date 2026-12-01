import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// The Draw tab in Writer: a pen, a highlighter and an eraser on the page, the strokes saved as Word's ink.
final class WriterInkTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func controller() -> RichDocumentController {
        WriterCharts.installHooks()
        return RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Hello ink"), RichParagraph(text: "A second line of text")]))
    }

    private func editor(_ c: RichDocumentController) -> WidgetTester {
        var theme = RichTextTheme()
        theme.wordRules = true   // as the app's Writer sets it: floating objects are laid out and drawn
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SizedBox(width: 1200, height: 800, child: RichEditable(
            controller: c, theme: theme, pageSetup: .letter)), title: "T"), size: Size(1280, 900))
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        return ui
    }

    private func ink(_ c: RichDocumentController) -> [ImageAttachment] { c.inkObjects().map(\.image) }

    private func stroke(_ ui: WidgetTester, _ a: Offset, _ b: Offset, kind: PointerDeviceKind = .stylus) {
        ui.drag(from: a, to: b, steps: 6, kind: kind)
        ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)); ui.pump()
    }

    func testAStrokeIsAnObjectOnThePageAndOneUndoTakesItOff() throws {
        let c = controller()
        let before = c.document
        let selection = c.selection
        XCTAssertTrue(c.addInk(page: [100, 100, 150, 120, 200, 100], color: Color(0xFF0063B1), width: 2, highlighter: false,
                               at: RichPosition(paragraph: 1, offset: 3)))
        let drawn = try XCTUnwrap(ink(c).first)
        XCTAssertEqual(ink(c).count, 1)
        XCTAssertEqual(drawn.ink?.count, 1)
        XCTAssertEqual(drawn.float?.horizontalFrom, "page", "it stands from the page's corner")
        XCTAssertEqual(drawn.float?.x ?? 0, 98, accuracy: 0.01, "at the stroke's left edge less its nib and a point")
        XCTAssertEqual(drawn.width, 104, accuracy: 0.01)
        XCTAssertEqual(c.selection, selection, "drawing moves no caret")
        XCTAssertEqual(c.document.paragraphs[1].text.replacingOccurrences(of: RichParagraph.inlineImageCharacter, with: ""), "A second line of text")
        c.undo()
        XCTAssertEqual(c.document, before, "one undo")
        XCTAssertFalse(c.hasInk)
    }

    func testThePenDrawsWhereItIsDraggedAndNothingElseDoes() throws {
        let c = controller()
        let ui = editor(c)
        defer { ui.dispose() }
        stroke(ui, Offset(500, 200), Offset(700, 260))
        XCTAssertEqual(ink(c).count, 0, "with no tool the same drag selects, it does not draw")
        c.inkTool = .pen
        stroke(ui, Offset(500, 200), Offset(700, 260))
        XCTAssertEqual(ink(c).count, 1)
        let box = try XCTUnwrap(ink(c).first)
        XCTAssertEqual(box.ink?.first?.color, Color(0xFF000000))
        XCTAssertEqual(box.ink?.first?.width ?? 0, 1.5, accuracy: 0.01)
        c.undo()
        XCTAssertEqual(ink(c).count, 0)
    }

    func testAFingerDrawsWhenTouchDrawsAndOnlyThePenWhenItDoesNot() throws {
        let c = controller()
        let ui = editor(c)
        defer { ui.dispose() }
        c.inkTool = .pen
        stroke(ui, Offset(500, 200), Offset(700, 200), kind: .touch)
        XCTAssertEqual(ink(c).count, 1, "by default a finger draws")
        c.inkWithTouch = false
        stroke(ui, Offset(500, 300), Offset(700, 300), kind: .touch)
        XCTAssertEqual(ink(c).count, 1, "with Draw with Touch off a finger draws nothing")
        stroke(ui, Offset(500, 300), Offset(700, 300), kind: .stylus)
        XCTAssertEqual(ink(c).count, 2, "the pen still does")
    }

    func testTheHighlighterAndColourAndWeightChosenAreTheOnesDrawn() throws {
        let c = controller()
        let ui = editor(c)
        defer { ui.dispose() }
        c.inkTool = .highlighter
        c.inkColor = Color(0xFFFFE600)
        stroke(ui, Offset(500, 200), Offset(700, 200))
        let s = try XCTUnwrap(ink(c).first?.ink?.first)
        XCTAssertTrue(s.highlighter)
        XCTAssertEqual(s.color.a, 0.5, accuracy: 0.01, "half seen through")
        XCTAssertEqual(s.width, 12, accuracy: 0.01)
        c.inkTool = .pen
        c.inkColor = Color(0xFFE81123)
        c.penWeight = 6
        stroke(ui, Offset(500, 300), Offset(700, 300))
        let p = try XCTUnwrap(ink(c).last?.ink?.first)
        XCTAssertEqual(p.color, Color(0xFFE81123))
        XCTAssertEqual(p.width, 6, accuracy: 0.01)
        XCTAssertEqual(c.highlighterWeight, 12, "the highlighter keeps its own width")
    }

    func testTheEraserTakesTheStrokeItTouchesAndNoOtherAndOneUndoBringsBackWhatADragTook() throws {
        let c = controller()
        let ui = editor(c)
        defer { ui.dispose() }
        c.inkTool = .pen
        stroke(ui, Offset(500, 200), Offset(700, 200))
        stroke(ui, Offset(500, 400), Offset(700, 400))
        XCTAssertEqual(ink(c).count, 2)
        c.inkTool = .eraser
        stroke(ui, Offset(600, 190), Offset(600, 210))
        XCTAssertEqual(ink(c).count, 1, "the stroke it crossed is gone")
        c.undo()
        XCTAssertEqual(ink(c).count, 2, "one undo brings it back")
        ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)); ui.pump()
        // One drag through both: one undo for the whole drag.
        stroke(ui, Offset(600, 190), Offset(600, 410))
        XCTAssertEqual(ink(c).count, 0)
        c.undo()
        XCTAssertEqual(ink(c).count, 2, "one undo for the whole erasing drag")
    }

    func testClearInkTakesAllOfItAndOnlyIt() throws {
        let c = controller()
        XCTAssertFalse(c.clearInk())
        c.addInk(page: [100, 100, 200, 100], color: Color(0xFF000000), width: 2, highlighter: false, at: RichPosition(paragraph: 0, offset: 0))
        c.addInk(page: [100, 300, 200, 300], color: Color(0xFF000000), width: 2, highlighter: false, at: RichPosition(paragraph: 1, offset: 0))
        XCTAssertTrue(c.hasInk)
        XCTAssertTrue(c.clearInk())
        XCTAssertFalse(c.hasInk)
        XCTAssertEqual(c.document.paragraphs.map(\.text), ["Hello ink", "A second line of text"], "the text stays")
        c.undo()
        XCTAssertEqual(ink(c).count, 2)
    }

    // MARK: The file

    private func saved(_ c: RichDocumentController) throws -> (data: Data, entries: [ZipEntry]) {
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        return (data, try Zip.read(data))
    }

    func testAStrokeIsSavedAsInkMLTheWayWordStoresIt() throws {
        let c = controller()
        c.addInk(page: [100, 100, 150, 140, 220, 110], color: Color(0xFF0063B1), width: 3, highlighter: false, at: RichPosition(paragraph: 0, offset: 0))
        let (_, entries) = try saved(c)
        let part = try XCTUnwrap(entries.first { $0.name.hasPrefix("word/ink/") }, "the stroke is an InkML part")
        let inkml = String(decoding: part.data, as: UTF8.self)
        XCTAssertTrue(inkml.contains("<inkml:trace"))
        XCTAssertTrue(inkml.contains("#0063B1"), "its colour is the brush's")
        let types = String(decoding: try XCTUnwrap(entries.first { $0.name == "[Content_Types].xml" }).data, as: UTF8.self)
        XCTAssertTrue(types.contains("/\(part.name)\" ContentType=\"application/inkml+xml\""))
        let doc = String(decoding: try XCTUnwrap(entries.first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(doc.contains("mc:AlternateContent"), "wrapped as Word wraps it")
        XCTAssertTrue(doc.contains("wordprocessingInk"))
        XCTAssertTrue(doc.contains("contentPart"))
        XCTAssertTrue(doc.contains("mc:Fallback"), "with the stroke again for a reader that knows no ink")
        let rels = String(decoding: try XCTUnwrap(entries.first { $0.name == "word/_rels/document.xml.rels" }).data, as: UTF8.self)
        XCTAssertTrue(rels.contains("relationships/customXml\" Target=\"ink/"), "the document names the part")
    }

    func testTheVMLFallbackWritesPointSizesToTwoPlaces() throws {
        let c = controller()
        c.addInk(page: [100, 100, 150, 140, 220, 110], color: Color(0xFF0063B1), width: 2.5, highlighter: false, at: RichPosition(paragraph: 0, offset: 0))
        let doc = String(decoding: try XCTUnwrap(try saved(c).entries.first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(doc.contains("strokeweight=\"2.50pt\""), "the nib")
        XCTAssertTrue(doc.contains("margin-left:97.75pt;margin-top:97.75pt;width:124.50pt;height:44.50pt"), "the box, two places")
    }

    func testASavedStrokeIsReadBackWhereItWasAndSavesAgain() throws {
        let c = controller()
        c.addInk(page: [100, 100, 150, 140, 220, 110], color: Color(0xFF0063B1), width: 3, highlighter: false, at: RichPosition(paragraph: 0, offset: 0))
        let (data, _) = try saved(c)
        let back = RichDocumentController(document: try DocxFormat.read(data).document)
        let drawn = try XCTUnwrap(ink(back).first, "the ink is read back as ink")
        let s = try XCTUnwrap(drawn.ink?.first)
        let was = try XCTUnwrap(ink(c).first?.ink?.first)
        XCTAssertEqual(s.points.count, was.points.count)
        for (a, b) in zip(s.points, was.points) { XCTAssertEqual(a, b, accuracy: 0.1) }
        XCTAssertEqual(s.color, Color(0xFF0063B1))
        XCTAssertEqual(s.width, 3, accuracy: 0.05)
        XCTAssertEqual(drawn.float?.x ?? 0, ink(c).first?.float?.x ?? -1, accuracy: 0.01, "it stands where it stood")
        // And once more: the same part, not a second one.
        let again = try DocxFormat.write(back.document, pageSetup: .letter)
        XCTAssertEqual(try Zip.read(again).filter { $0.name.hasPrefix("word/ink/") }.count, 1)
        XCTAssertEqual(ink(RichDocumentController(document: try DocxFormat.read(again).document)).count, 1)
    }

    func testAHighlighterKeepsItsLookThroughASave() throws {
        let c = controller()
        c.addInk(page: [100, 100, 300, 100], color: Color(0x80FFE600), width: 12, highlighter: true, at: RichPosition(paragraph: 0, offset: 0))
        let back = RichDocumentController(document: try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document)
        let s = try XCTUnwrap(ink(back).first?.ink?.first)
        XCTAssertTrue(s.highlighter)
        XCTAssertEqual(s.color.a, 0.5, accuracy: 0.01)
        XCTAssertEqual(s.width, 12, accuracy: 0.05)
    }

    func testInkReadFromAFileCanBeErasedAndTheSaveDropsItsPart() throws {
        let c = controller()
        c.addInk(page: [100, 100, 300, 100], color: Color(0xFF000000), width: 2, highlighter: false, at: RichPosition(paragraph: 0, offset: 0))
        let back = RichDocumentController(document: try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document)
        XCTAssertTrue(back.clearInk())
        let entries = try Zip.read(try DocxFormat.write(back.document, pageSetup: .letter))
        XCTAssertFalse(entries.contains { $0.name.hasPrefix("word/ink/") }, "an erased stroke leaves no part behind")
    }

    func testThePensButtonOnTheDrawTabPutsThePenInHand() throws {
        WriterCharts.installHooks()
        let session = OfficeSession(kind: .document)
        let t = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: Center(child:
            SizedBox(width: 1400, height: 200, child: Ribbon(session: session, tab: .draw, collapsed: false, onTab: { _ in }, onCollapse: {})))))
        defer { t.dispose() }
        XCTAssertNil(session.controller.inkTool)
        XCTAssertTrue(t.tap(text: "Pen"))
        XCTAssertEqual(session.controller.inkTool, .pen)
        XCTAssertTrue(t.tap(text: "Eraser"))
        XCTAssertEqual(session.controller.inkTool, .eraser)
        XCTAssertTrue(t.tap(text: "Draw with Touch"))
        XCTAssertFalse(session.controller.inkWithTouch)
    }

    /// Word writes a trace as differences (`247 247,'7126'0`: a point, then a step), a highlighter as a rectangular tip with
    /// transparency, and its box and fallback as it likes; the reader must come to the same strokes.
    func testAStrokeWordSavedInCompressedInkMLIsReadAsItsPenOrHighlighter() throws {
        let c = controller()
        c.addInk(page: [72, 86, 274, 86], color: Color(0x80FFE600), width: 12, highlighter: true, at: RichPosition(paragraph: 0, offset: 0))
        let entries = try Zip.read(try saved(c).data)
        let word = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<inkml:ink xmlns:inkml=\"http://www.w3.org/2003/InkML\"><inkml:definitions>"
            + "<inkml:context xml:id=\"ctx0\"><inkml:inkSource xml:id=\"inkSrc0\"><inkml:traceFormat><inkml:channel name=\"X\" type=\"integer\" max=\"32767\" units=\"cm\"/>"
            + "<inkml:channel name=\"Y\" type=\"integer\" max=\"32767\" units=\"cm\"/></inkml:traceFormat><inkml:channelProperties>"
            + "<inkml:channelProperty channel=\"X\" name=\"resolution\" value=\"1000\" units=\"1/cm\"/><inkml:channelProperty channel=\"Y\" name=\"resolution\" value=\"1000\" units=\"1/cm\"/>"
            + "</inkml:channelProperties></inkml:inkSource></inkml:context><inkml:brush xml:id=\"br0\"><inkml:brushProperty name=\"width\" value=\"0.4233\" units=\"cm\"/>"
            + "<inkml:brushProperty name=\"height\" value=\"0.4233\" units=\"cm\"/><inkml:brushProperty name=\"color\" value=\"#FFE600\"/><inkml:brushProperty name=\"transparency\" value=\"127\"/>"
            + "<inkml:brushProperty name=\"tip\" value=\"rectangle\"/><inkml:brushProperty name=\"rasterOp\" value=\"maskPen\"/><inkml:brushProperty name=\"ignorePressure\" value=\"1\"/></inkml:brush>"
            + "</inkml:definitions><inkml:trace contextRef=\"#ctx0\" brushRef=\"#br0\">247 247,'7126'0</inkml:trace></inkml:ink>"
        let rewritten = entries.map { e -> ZipEntry in
            guard e.name.hasPrefix("word/ink/") else { return e }
            return ZipEntry(name: e.name, data: Data(word.utf8))
        }
        let back = RichDocumentController(document: try DocxFormat.read(try Zip.write(rewritten)).document)
        let s = try XCTUnwrap(ink(back).first?.ink?.first)
        XCTAssertTrue(s.highlighter)
        XCTAssertEqual(s.color.toARGB32(), 0x80FFE600)
        XCTAssertEqual(s.width, 12, accuracy: 0.05)
        XCTAssertEqual(s.points.count, 4, "a point, then the step from it")
        XCTAssertEqual(s.points[2] - s.points[0], 7.126 * 72 / 2.54, accuracy: 0.05, "the step is 7.126 cm")
        XCTAssertEqual(s.points[3], s.points[1], accuracy: 0.01, "and level")
    }

    func testTheWriterRibbonHasADrawTab() {
        XCTAssertTrue(RibbonTab.strip(for: .document).contains(.draw))
    }
}
