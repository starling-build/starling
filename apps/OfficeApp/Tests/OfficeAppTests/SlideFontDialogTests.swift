import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// S-TX-3: the Font dialog in Slides, and what it sets reaching the file.
final class SlideFontDialogTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func shell() -> (WidgetTester, DeckController) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        let deck = ui.state(SlidesShellState.self)!.session.deck!
        deck.slides[deck.current].shapes.removeAll()
        return (ui, deck)
    }

    private func xml(_ deck: DeckController) throws -> String {
        String(decoding: try XCTUnwrap(Zip.read(try Pptx.write(deck)).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
    }

    func testTheFontDialogOpensInSlidesWithPowerPointsChord() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        b.text?.load(RichDocument(paragraphs: [RichParagraph(text: "hello")]))
        deck.selectShapes([b])
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)?.session)
        XCTAssertNotNil(session.onFontDialog)
        XCTAssertEqual(session.fontDialogKeys, "⌘T", "⌘D is Duplicate in Slides")
        session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "ft-family"))
        XCTAssertFalse(ui.has(id: "ft-eastasia"), "only what a deck saves")
        XCTAssertFalse(ui.has(id: "ft-hidden"))
        XCTAssertTrue(ui.has(id: "ft-double"))
    }

    func testDoubleStrikeAndUnderlineKindSaveAndReadBack() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        let c = try XCTUnwrap(b.text)
        c.load(RichDocument(paragraphs: [RichParagraph(text: "twice struck"), RichParagraph(text: "wavy")]))
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 12))
        var f = RichDocumentController.CharFormat(c.currentCharStyle)
        let before = f
        f.doubleStrike = true; f.underline = true; f.underlineKind = "wave"; f.spacing = 3
        DeckController.setFontFormat(f, from: before, in: c)
        let x = try xml(deck)
        XCTAssertTrue(x.containsSubstring("strike=\"dblStrike\""), x)
        XCTAssertTrue(x.containsSubstring("u=\"wavy\""), x)
        XCTAssertTrue(x.containsSubstring("spc=\"300\""), x)
        let (state, _, _) = try Pptx.read(try Pptx.write(deck))
        let run = try XCTUnwrap(state.slides[0].shapes.compactMap { $0.text?.paragraphs.first?.runs.first }.first)
        XCTAssertTrue(run.style.doubleStrike)
        XCTAssertEqual(run.style.underlineKind, "wave")
        c.undo()
        XCTAssertFalse(c.currentCharStyle.doubleStrike, "one undo step")
    }

    func testSpacingKeptWhenTheDialogDidNotChangeIt() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        let c = try XCTUnwrap(b.text)
        c.load(RichDocument(paragraphs: [RichParagraph(text: "kept")]))
        c.selectAll()
        DeckController.setCharacterSpacing(1.5, in: c)
        var f = RichDocumentController.CharFormat(c.currentCharStyle)
        let before = f
        f.bold = true
        DeckController.setFontFormat(f, from: before, in: c)
        XCTAssertEqual(c.currentCharStyle.letterSpacing ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertTrue(c.currentCharStyle.bold)
        _ = deck
    }
}

/// With a shape selected and no caret in it, the dialog formats all of its text; and the sample for PowerPoint's print
/// (FONT_SAMPLE=file writes it).
final class SlideFontDialogShapeTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    func testASelectedShapeTakesTheDialogOnAllItsText() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)?.session)
        let deck = try XCTUnwrap(session.deck)
        deck.slides[deck.current].shapes.removeAll()
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        b.text?.load(RichDocument(paragraphs: [RichParagraph(text: "one"), RichParagraph(text: "two")]))
        deck.selectShapes([b]); ui.pump()
        let c = session.controller
        var f = RichDocumentController.CharFormat(c.currentCharStyle)
        let before = f
        f.smallCaps = true; f.doubleStrike = true
        DeckController.setFontFormat(f, from: before, in: c)
        for p in try XCTUnwrap(b.text).document.paragraphs {
            XCTAssertTrue(p.runs.allSatisfy { $0.style.smallCaps && $0.style.doubleStrike }, "every paragraph of the shape")
        }
    }

    func testSampleDeck() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        defer { ui.dispose() }
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        deck.slides[deck.current].shapes.removeAll()
        let cases: [(String, (inout RichDocumentController.CharFormat) -> Void)] = [
            ("Double strike", { $0.doubleStrike = true }), ("Strike", { $0.strikethrough = true }),
            ("Double underline", { $0.underline = true; $0.underlineKind = "double" }), ("Wavy underline", { $0.underline = true; $0.underlineKind = "wave" }),
            ("Dotted underline", { $0.underline = true; $0.underlineKind = "dotted" }), ("Thick underline", { $0.underline = true; $0.underlineKind = "thick" }),
            ("Small caps", { $0.smallCaps = true }), ("All caps", { $0.caps = true }),
            ("Spacing 6 pt", { $0.spacing = 6 }), ("Superscript", { $0.script = .superscript }), ("Subscript", { $0.script = .subscript }),
            ("Bold italic 24", { $0.bold = true; $0.italic = true; $0.size = 24 }),
        ]
        for (i, (name, apply)) in cases.enumerated() {
            let b = deck.addTextBox(at: Rect.fromLTWH(30 + Double(i % 3) * 300, 30 + Double(i / 3) * 110, 280, 90))
            let c = try XCTUnwrap(b.text)
            c.load(RichDocument(paragraphs: [RichParagraph(text: name + " Text")]))
            b.frame = Rect.fromLTWH(30 + Double(i % 3) * 300, 30 + Double(i / 3) * 110, 280, 90)
            b.outline = Color(0xFF7F7F7F); b.outlineWidth = 0.75
            c.selectAll()
            var f = RichDocumentController.CharFormat(c.currentCharStyle)
            let before = f
            apply(&f)
            DeckController.setFontFormat(f, from: before, in: c)
        }
        let data = try Pptx.write(deck)
        if let path = ProcessInfo.processInfo.environment["FONT_SAMPLE"] { try data.write(to: URL(fileURLWithPath: path)) }
        let xml = String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
        XCTAssertTrue(xml.containsSubstring("u=\"dotted\"") && xml.containsSubstring("u=\"heavy\"") && xml.containsSubstring("u=\"dbl\""), xml)
    }
}
