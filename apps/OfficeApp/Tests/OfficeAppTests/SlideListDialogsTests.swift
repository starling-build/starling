import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// S-TX-3: the bullet and numbering dialogs in Slides, and the glyph picked from the library reaching the file.
final class SlideListDialogsTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func deckWithBox(_ text: [String]) throws -> (WidgetTester, DeckController, SlideShape) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        deck.slides[deck.current].shapes.removeAll()
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        b.text?.load(RichDocument(paragraphs: text.map { RichParagraph(text: $0) }))
        return (ui, deck, b)
    }

    private func slideXML(_ deck: DeckController) throws -> String {
        String(decoding: try XCTUnwrap(Zip.read(try Pptx.write(deck)).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
    }

    func testABulletPickedFromTheLibrarySavesItsGlyph() throws {
        let (ui, deck, b) = try deckWithBox(["one", "two"])
        defer { ui.dispose() }
        let c = try XCTUnwrap(b.text)
        c.selectAll()
        c.setListFormat(ListLevelFormat.bulletLibrary[2])   // ▪
        var xml = try slideXML(deck)
        XCTAssertTrue(xml.containsSubstring("<a:buFont typeface=\"Wingdings\""), xml)
        XCTAssertTrue(xml.containsSubstring("<a:buChar char=\"§\"/>"), "PowerPoint's own square is Wingdings §")
        c.setListFormat(ListLevelFormat.bulletLibrary[3])   // –
        xml = try slideXML(deck)
        XCTAssertTrue(xml.containsSubstring("<a:buChar char=\"–\"/>"), xml)
        // And back through the reader: the same glyph.
        c.setListFormat(ListLevelFormat.bulletLibrary[2])
        let (state, _, _) = try Pptx.read(try Pptx.write(deck))
        let para = try XCTUnwrap(state.slides[0].shapes.compactMap { $0.text?.paragraphs.first { $0.style.list == .bullet } }.first)
        XCTAssertEqual(para.style.bulletText, "▪")
    }

    func testBulletSizeAndColourDialogSetsBothInOneUndoStep() throws {
        let (ui, deck, b) = try deckWithBox(["one", "two"])
        defer { ui.dispose() }
        let c = try XCTUnwrap(b.text)
        c.selectAll()
        c.toggleList(.bullet)
        c.setBulletLook(scale: 0.8, color: Color(0xFFFF8800))
        let xml = try slideXML(deck)
        XCTAssertTrue(xml.containsSubstring("<a:buClr><a:srgbClr val=\"FF8800\"/></a:buClr>"), xml)
        XCTAssertTrue(xml.containsSubstring("<a:buSzPct val=\"80000\"/>"), xml)
        XCTAssertEqual(c.currentBulletLook.scale ?? 0, 0.8, accuracy: 1e-9)
        c.undo()
        XCTAssertNil(c.currentBulletLook.scale, "one undo takes both back")
        XCTAssertNil(c.currentBulletLook.color)
    }

    func testTheDialogsOpenFromTheBulletsAndNumberingMenus() throws {
        let (ui, deck, b) = try deckWithBox(["one", "two"])
        defer { ui.dispose() }
        deck.selectShapes([b])
        let shell = try XCTUnwrap(ui.state(SlidesShellState.self))
        ui.tap(text: "Home"); ui.pump()
        XCTAssertNotNil(shell.session.onListFormatDialog, "Slides wires Define New Bullet")
        XCTAssertNotNil(shell.session.onNumberingValueDialog)
        XCTAssertNotNil(shell.session.onBulletLookDialog)
    }
}

/// A sample deck for PowerPoint's print (TEXTLIST_SAMPLE=file writes it): every bullet of the library, every numbering of it,
/// a start value, and a bullet's size and colour.
final class SlideListSampleTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    func testSampleDeckThroughTheListControls() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        defer { ui.dispose() }
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        deck.slides[deck.current].shapes.removeAll()
        func box(_ frame: Rect, _ lines: [String]) throws -> RichDocumentController {
            let b = deck.addTextBox(at: frame)
            let c = try XCTUnwrap(b.text)
            c.load(RichDocument(paragraphs: lines.map { RichParagraph(text: $0) }))
            b.frame = frame
            b.outline = Color(0xFF7F7F7F); b.outlineWidth = 0.75
            c.selectAll()
            return c
        }
        // Slide 1: the bullet library, one box each; then size and colour.
        for (i, f) in ListLevelFormat.bulletLibrary.enumerated() {
            let c = try box(Rect.fromLTWH(30 + Double(i % 4) * 225, 30 + Double(i / 4) * 130, 210, 110), ["Bullet \(f.text)", "second item"])
            c.setListFormat(f)
        }
        let big = try box(Rect.fromLTWH(30 + 3 * 225, 160, 210, 110), ["150% orange", "second item"])
        big.toggleList(.bullet)
        big.setBulletLook(scale: 1.5, color: Color(0xFFFF8800))
        // Slide 2: the numbering library, then a list that starts at 5.
        deck.addSlide(); deck.selectShapes([]); ui.pump()
        deck.slides[deck.current].shapes.removeAll()
        for (i, f) in ListLevelFormat.numberingLibrary.enumerated() {
            let c = try box(Rect.fromLTWH(30 + Double(i % 4) * 225, 30 + Double(i / 4) * 130, 210, 110), ["Number \(f.text)", "second item", "third item"])
            c.setListFormat(f)
        }
        let five = try box(Rect.fromLTWH(30 + 3 * 225, 160, 210, 110), ["Starts at 5", "second item", "third item"])
        five.toggleList(.numbered)
        five.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 0))   // the item the value is set on
        five.setNumberingValue(5)
        let data = try Pptx.write(deck)
        if let path = ProcessInfo.processInfo.environment["TEXTLIST_SAMPLE"] { try data.write(to: URL(fileURLWithPath: path)) }
        let xml = String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "ppt/slides/slide2.xml" }).data, as: UTF8.self)
        XCTAssertTrue(xml.containsSubstring("startAt=\"5\""), "the start value is saved")
    }
}

/// Set Numbering Value on a list that was only switched on (no format chosen): the start is saved as `startAt`.
final class SlideNumberingStartTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    func testAStartValueSavesOnAListWithNoFormatChosen() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        defer { ui.dispose() }
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        deck.slides[deck.current].shapes.removeAll()
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        let c = try XCTUnwrap(b.text)
        c.load(RichDocument(paragraphs: ["a", "b", "c"].map { RichParagraph(text: $0) }))
        c.selectAll()
        c.toggleList(.numbered)
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 0))
        c.setNumberingValue(5)
        let xml = String(decoding: try XCTUnwrap(Zip.read(try Pptx.write(deck)).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<a:buAutoNum type=\"arabicPeriod\" startAt=\"5\"/>").count - 1, 3, xml)
    }
}

/// PowerPoint's print of Wingdings 0x76 is four diamonds (❖), not a triangle; 0xD8 is the half-outlined arrowhead (➢).
final class SlideWingdingsBulletTests: XCTestCase {
    func testWingdings76IsFourDiamondsAndD8TheArrowhead() {
        var s = LevelStyle()
        s.bulletFont = "Wingdings"
        s.bulletChar = "v"
        XCTAssertEqual(s.bulletGlyph, "❖")
        XCTAssertEqual(s.bulletInk?.first, 7, "four diamonds, not the right-pointing triangle (kind 6)")
        s.bulletChar = "Ø"
        XCTAssertEqual(s.bulletGlyph, "➢")
        XCTAssertEqual(s.bulletInk?.first, 3)
        s.bulletChar = "ü"
        XCTAssertEqual(s.bulletGlyph, "✓")
        s.bulletChar = "§"
        XCTAssertEqual(s.bulletGlyph, "▪")
    }
}
