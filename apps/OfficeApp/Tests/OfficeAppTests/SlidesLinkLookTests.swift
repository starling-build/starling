import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// S-TX-4: the Mac check of Insert > Link in Slides. A new link draws in the theme's hyperlink colour (as links read
/// from a file do), Edit Hyperlink shows the link's text, the dialog keeps one size, and ⌘/Ctrl+click follows a link.
final class SlidesLinkLookTests: XCTestCase {
    private let size = Size(1440, 932)

    /// Three slides; on the first a "Link me" box and a "Jump" box linked to the third slide, written and opened in the app.
    private func openDeck() throws -> (WidgetTester, SlidesShellState) {
        let deck = DeckController()
        _ = deck.addSlide(); _ = deck.addSlide(); _ = deck.addSlide()
        deck.select(0)
        let b = deck.addTextBox(at: Rect.fromLTWH(120, 160, 400, 60))
        b.text!.insertText("Link me")
        let j = deck.addTextBox(at: Rect.fromLTWH(120, 320, 400, 60))
        j.text!.insertText("Jump")
        j.text!.selectAll()
        XCTAssertTrue(j.text!.applyHyperlink(address: "slide:" + deck.slideLinkTargets()[2].key))
        let dir = NSTemporaryDirectory() + "slides-link-look-\(getpid())"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/look.pptx"
        try Pptx.write(deck).write(to: URL(fileURLWithPath: path))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: path, onSwitch: { _, _ in }), title: "Test"), size: size)
        ui.pump()
        return (ui, try XCTUnwrap(ui.state(SlidesShellState.self)))
    }

    private func point(_ ui: WidgetTester, _ text: String, _ dx: Double = 20) throws -> Offset {
        let box = ui.elements().first { ($0.widget as? RichEditable)?.controller.document.paragraphs.first?.text == text }?.findRenderObject() as? RenderBox
        return try XCTUnwrap(box, "no box \(text)").localToGlobal(Offset(dx, 20))
    }

    private func dialogBox(_ ui: WidgetTester) -> Rect? {
        guard let r = ui.elements().first(where: { $0.widget is DialogShell })?.findRenderObject() as? RenderBox else { return nil }
        let o = r.localToGlobal(Offset(0, 0))
        return Rect.fromLTWH(o.dx, o.dy, r.size.width, r.size.height)
    }

    private func fieldTexts(_ ui: WidgetTester) -> [String] {
        ui.elements().compactMap { ($0.widget as? FluentTextBox)?.controller?.text }
    }

    func testANewLinkDrawsInTheThemeLinkColourAndRemovingItGivesTheTextBack() throws {
        let (ui, shell) = try openDeck()
        ui.tap(at: try point(ui, "Link me")); ui.pump()
        let c = shell.session.controller
        c.selectAll()
        XCTAssertTrue(ui.tap(text: "Insert")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Link")); ui.pump()
        XCTAssertTrue(ui.has(text: "Insert Hyperlink"))
        ui.type("https://example.com/")
        ui.press(.enter); ui.pump()
        XCTAssertFalse(ui.has(text: "Insert Hyperlink"))
        let deck = try XCTUnwrap(shell.session.deck)
        XCTAssertEqual(deck.theme.hlink, Color(0xFF0563C1), "the template's hlink")
        let run = try XCTUnwrap(c.document.paragraphs[0].runs.first)
        XCTAssertEqual(run.style.link, "https://example.com/")
        XCTAssertEqual(run.style.color, deck.theme.hlink, "a new link takes the theme's link colour over the text's own")
        let shape = try XCTUnwrap(deck.slides[0].shapes.first { $0.text === c })
        let drawn = try XCTUnwrap(shape.textTheme).textStyle(for: run.style, in: c.document.paragraphs[0].style, scale: 1)
        XCTAssertEqual(drawn.color, deck.theme.hlink)
        XCTAssertEqual(drawn.decorationColor, deck.theme.hlink, "underlined in it too (Slides draws the Calibri rule itself, in this colour)")

        // Saved as PowerPoint saves a link: no colour of its own (PowerPoint draws it in hlink from the link).
        let parts = PptxPackage(try Zip.read(try Pptx.write(deck))).parts
        let xml = String(decoding: try XCTUnwrap(parts["ppt/slides/slide1.xml"]), as: UTF8.self)
        let at = try XCTUnwrap(xml.range(of: ">Link me<"))
        let rPr = String(xml[xml.range(of: "<a:r>", options: .backwards, range: xml.startIndex ..< at.lowerBound)!.lowerBound ..< at.lowerBound])
        XCTAssertTrue(rPr.contains("hlinkClick"), rPr)
        XCTAssertFalse(rPr.contains("0563C1"), rPr)

        // Edit Hyperlink, Remove Link: the text is its own colour again.
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 3))
        XCTAssertTrue(ui.tap(text: "Link")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Remove Link")); ui.pump()
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.link)
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.color)
    }

    func testEditHyperlinkShowsTheLinksTextWithNothingSelected() throws {
        let (ui, shell) = try openDeck()
        ui.tap(at: try point(ui, "Jump")); ui.pump()
        let c = shell.session.controller
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 2))
        XCTAssertTrue(ui.tap(text: "Insert")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Link")); ui.pump()
        XCTAssertTrue(ui.has(text: "Edit Hyperlink"))
        XCTAssertTrue(fieldTexts(ui).contains("Jump"), "\(fieldTexts(ui))")
        XCTAssertEqual(c.selectedText, "Jump", "the whole link is selected")
    }

    func testTheHyperlinkDialogKeepsOneSizeAndPlace() throws {
        let (ui, shell) = try openDeck()
        ui.tap(at: try point(ui, "Link me")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Insert")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Link")); ui.pump()
        let insert = try XCTUnwrap(dialogBox(ui))
        // OK with nothing to link: the dialog says so, and does not move.
        ui.press(.enter); ui.pump()
        XCTAssertTrue(ui.has(text: "Type an address, pick a place or type an e-mail address"))
        XCTAssertEqual(try XCTUnwrap(dialogBox(ui)), insert)
        ui.press(.escape); ui.pump()
        XCTAssertNil(dialogBox(ui))
        ui.tap(at: try point(ui, "Jump")); ui.pump()
        shell.session.controller.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 1))
        XCTAssertTrue(ui.tap(text: "Link")); ui.pump()
        XCTAssertTrue(ui.has(text: "Edit Hyperlink"))
        XCTAssertEqual(try XCTUnwrap(dialogBox(ui)), insert, "Edit Hyperlink is Insert Hyperlink's size, in its place")
    }

    func testPrimaryClickOnALinkFollowsIt() throws {
        // Not typing in the box: the click goes to the slide, and selects nothing.
        let (ui, shell) = try openDeck()
        let deck = try XCTUnwrap(shell.session.deck)
        XCTAssertEqual(deck.current, 0)
        ui.click(at: try point(ui, "Jump", 12), kind: .mouse); ui.pump()
        XCTAssertEqual(deck.current, 0, "a plain click selects the box")
        let (ui2, shell2) = try openDeck()
        let deck2 = try XCTUnwrap(shell2.session.deck)
        ui2.click(at: try point(ui2, "Jump", 12), modifiers: .primary, kind: .mouse); ui2.pump()
        XCTAssertEqual(deck2.current, 2, "⌘/Ctrl+click on the link shows its slide")

        // Typing in the box: ⌘/Ctrl+click follows it too.
        let (ui3, shell3) = try openDeck()
        let deck3 = try XCTUnwrap(shell3.session.deck)
        let at = try point(ui3, "Jump", 12)
        ui3.click(at: at, kind: .mouse); ui3.pump()
        ui3.click(at: at, kind: .mouse); ui3.pump()
        XCTAssertEqual(deck3.current, 0)
        ui3.click(at: try point(ui3, "Jump", 12), modifiers: .primary, kind: .mouse); ui3.pump()
        XCTAssertEqual(deck3.current, 2, "⌘/Ctrl+click while typing shows its slide")
    }

    func testASlidePickSurvivesTypingTheTipAndTheText() throws {
        let (ui, shell) = try openDeck()
        ui.tap(at: try point(ui, "Link me")); ui.pump()
        let c = shell.session.controller
        c.selectAll()
        XCTAssertTrue(ui.tap(text: "Insert")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Link")); ui.pump()
        let deck = try XCTUnwrap(shell.session.deck)
        let second = deck.slideLinkTargets()[1].key
        XCTAssertTrue(ui.tap(id: "link-place-" + second)); ui.pump()
        XCTAssertTrue(ui.tap(id: "link-tip")); ui.type("Go on"); ui.pump()
        XCTAssertTrue(ui.tap(id: "link-text")); ui.type(" now"); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertFalse(ui.has(text: "Insert Hyperlink"), "Enter applies the picked slide")
        let run = try XCTUnwrap(c.document.paragraphs[0].runs.first)
        XCTAssertEqual(run.style.link, "slide:" + second)
        XCTAssertEqual(run.style.linkTip, "Go on")
    }

    func testEndingTheShowLeavesTheEditorOnTheLastSlideShown() throws {
        let (ui, shell) = try openDeck()
        let deck = try XCTUnwrap(shell.session.deck)
        XCTAssertEqual(deck.current, 0)
        shell.session.onSlideShow?(false); ui.pump()
        XCTAssertNotNil(ui.state(SlideShowState.self))
        ui.press(.right); ui.pump()
        ui.press(.right); ui.pump()
        ui.press(.escape); ui.pump()
        XCTAssertNil(ui.state(SlideShowState.self))
        XCTAssertEqual(deck.current, 2, "PowerPoint leaves you on the last slide shown")
    }
}
