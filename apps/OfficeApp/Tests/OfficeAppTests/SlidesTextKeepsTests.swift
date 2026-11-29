import XCTest
import OfficeText
@testable import OfficeApp

/// Editing a shape read from a file keeps what the model does not hold: its tab stops, right-to-left paragraphs,
/// spacing, character spacing and East Asian faces stay in the saved XML, whatever the edit (S-TX-3).
final class SlidesTextKeepsTests: XCTestCase {
    static let body = "<p:txBody><a:bodyPr wrap=\"square\" rtlCol=\"0\"><a:spAutoFit/></a:bodyPr><a:lstStyle/>"
        + "<a:p><a:pPr marL=\"0\" algn=\"l\"><a:lnSpc><a:spcPct val=\"150000\"/></a:lnSpc><a:spcBef><a:spcPts val=\"1200\"/></a:spcBef>"
        + "<a:tabLst><a:tab pos=\"914400\" algn=\"l\"/></a:tabLst></a:pPr>"
        + "<a:r><a:rPr lang=\"en-US\" sz=\"2400\" spc=\"300\" dirty=\"0\"><a:latin typeface=\"Arial\"/><a:ea typeface=\"MS Mincho\"/><a:cs typeface=\"Arial\"/></a:rPr><a:t>First\tline here</a:t></a:r></a:p>"
        + "<a:p><a:pPr rtl=\"1\" algn=\"r\"><a:spcAft><a:spcPts val=\"600\"/></a:spcAft></a:pPr>"
        + "<a:r><a:rPr lang=\"ar-SA\" sz=\"2400\" dirty=\"0\"><a:ea typeface=\"Yu Gothic\"/><a:cs typeface=\"Arial\"/></a:rPr><a:t>\u{645}\u{631}\u{62D}\u{628}\u{627} \u{628}\u{643}\u{645}</a:t></a:r></a:p>"
        + "<a:p><a:pPr><a:lnSpc><a:spcPct val=\"90000\"/></a:lnSpc></a:pPr><a:r><a:rPr lang=\"ja-JP\" sz=\"2400\" altLang=\"en-US\" dirty=\"0\"><a:ea typeface=\"Meiryo\"/></a:rPr><a:t>\u{65E5}\u{672C}\u{8A9E}</a:t></a:r></a:p>"
        + "</p:txBody>"

    /// What the file says that must outlive an edit.
    static let kept = ["pos=\"914400\"", "rtl=\"1\"", "MS Mincho", "Yu Gothic", "Meiryo", "spc=\"300\"",
                       "spcPct val=\"150000\"", "<a:spcPts val=\"1200\"/>", "<a:spcPts val=\"600\"/>", "spcPct val=\"90000\"", "lang=\"ar-SA\""]

    static let firstParagraph: Set<String> = ["pos=\"914400\"", "MS Mincho", "spc=\"300\"", "spcPct val=\"150000\"", "<a:spcPts val=\"1200\"/>"]

    /// A deck whose one text box holds `body`, read back as a file.
    static func deck() throws -> DeckController {
        let d = DeckController()
        d.addTextBox(text: "placeholder")
        var pkg = PptxPackage(try Zip.read(try Pptx.write(d)))
        let name = "ppt/slides/slide1.xml"
        var xml = String(decoding: pkg.parts[name]!, as: UTF8.self)
        let a = try XCTUnwrap(xml.rangeOfSubstring("<p:txBody>")), b = try XCTUnwrap(xml.rangeOfSubstring("</p:txBody>"))
        xml.replaceSubrange(a.lowerBound ..< b.upperBound, with: body)
        pkg.parts[name] = Data(xml.utf8)
        let file = try Zip.write(pkg.parts.keys.sorted().map { ZipEntry(name: $0, data: pkg.parts[$0]!) })
        let (state, theme, p) = try Pptx.read(file)
        let again = DeckController()
        again.load(state, theme: theme, package: p)
        return again
    }

    static func box(_ d: DeckController) throws -> SlideShape {
        try XCTUnwrap(d.slides[0].shapes.first { $0.text?.document.plainText().hasPrefix("First") == true })
    }

    static func saved(_ d: DeckController) throws -> String {
        let s = try XCTUnwrap(try Zip.read(try Pptx.write(d)).first { $0.name == "ppt/slides/slide1.xml" })
        return String(decoding: s.data, as: UTF8.self)
    }

    static func select(_ t: RichDocumentController, _ p: Int, _ r: Range<Int>) {
        t.selection = RichSelection(anchor: RichPosition(paragraph: p, offset: r.lowerBound), focus: RichPosition(paragraph: p, offset: r.upperBound))
    }

    /// Each edit, and what it must keep.
    static let edits: [(String, (RichDocumentController) -> Void)] = [
        ("type", { t in select(t, 0, 5 ..< 5); t.insertText("X") }),
        ("centre", { t in select(t, 0, 0 ..< 0); t.setAlignment(.center) }),
        ("bold a word", { t in select(t, 0, 0 ..< 5); t.toggleBold() }),
        ("enter", { t in select(t, 0, 5 ..< 5); t.insertParagraphBreak() }),
        ("line spacing", { t in select(t, 0, 0 ..< 0); t.setLineSpacing(2) }),
        ("size all", { t in t.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 2, offset: 3)); t.setFontSize(30) }),
        ("type in rtl", { t in select(t, 1, 2 ..< 2); t.insertText("\u{644}") }),
        ("type in ea", { t in select(t, 2, 3 ..< 3); t.insertText("\u{8A9E}") }),
        ("space after", { t in select(t, 0, 0 ..< 0); t.setParagraphSpacing(after: 12) }),
        ("indent", { t in select(t, 2, 0 ..< 0); t.indent(1) }),
        ("bullets", { t in select(t, 2, 0 ..< 0); t.toggleList(.bullet) }),
        ("face", { t in select(t, 0, 0 ..< 5); t.setFontFamily("Georgia") }),
        ("replace all", { t in t.selectAll(); t.insertText("New") }),
        ("enter in rtl", { t in select(t, 1, 2 ..< 2); t.insertParagraphBreak() }),
        ("join", { t in t.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 15), focus: RichPosition(paragraph: 1, offset: 0)); t.insertText("") }),
    ]

    /// Before S-TX-3, centring a paragraph, changing its line spacing or typing in the right-to-left one wrote the whole
    /// text anew and lost 24 of these (direction, East Asian faces, character spacing, line spacing, language).
    func testEditsKeepWhatTheFileSays() throws {
        let base = try Self.saved(try Self.deck())
        for k in Self.kept { XCTAssertTrue(base.containsSubstring(k), "unedited: \(k)") }
        var lost = 0
        for (name, edit) in Self.edits {
            let d = try Self.deck()
            edit(try XCTUnwrap(try Self.box(d).text))
            let xml = try Self.saved(d)
            // (Changing the line spacing replaces the paragraph's own, as it should.)
            // (Replacing all the text takes the other paragraphs' with them.)
            let gone = Self.kept.filter { !xml.containsSubstring($0) && !(name == "line spacing" && $0 == "spcPct val=\"150000\"")
                && !(name == "replace all" && !Self.firstParagraph.contains($0)) }
            XCTAssertEqual(gone, [], name)
            lost += gone.count
        }
        XCTAssertEqual(lost, 0)
    }

    /// Home > Character Spacing and the Paragraph dialog (S-TX-3): each change is patched into the file and reads back,
    /// and what the dialog left alone stays as the file had it.
    func testCharacterSpacingAndParagraphDialogArePatchedIn() throws {
        let d = try Self.deck()
        let t = try XCTUnwrap(try Self.box(d).text)
        // "Loose" over the first word: 3 pt, written over the file's own 3 pt as 3 pt (not 6).
        Self.select(t, 0, 0 ..< 5); DeckController.setCharacterSpacing(3, in: t)
        Self.select(t, 2, 0 ..< 3); DeckController.setCharacterSpacing(-1.5, in: t)
        // The dialog: space before and after, exactly 30 pt lines, a right tab, on the second paragraph only.
        Self.select(t, 1, 0 ..< 0)
        var v = ParagraphDialogValues(t.currentParagraphStyle)
        let base = v
        v.before = 18; v.line = .exactly; v.points = 30; v.tabs.set(at: 144, kind: .right, leader: .none)
        let f = v.changes(since: base)
        XCTAssertNil(f.alignment); XCTAssertNil(f.indentLeft); XCTAssertNil(f.spaceAfter)
        t.setParagraphFormat(f)
        let xml = try Self.saved(d)
        let gone = Self.kept.filter { !xml.containsSubstring($0) }
        XCTAssertEqual(gone, [])
        XCTAssertTrue(xml.containsSubstring("spc=\"-150\""), "tight")
        XCTAssertTrue(xml.containsSubstring("<a:pPr algn=\"r\" rtl=\"1\"><a:lnSpc><a:spcPts val=\"3000\"/></a:lnSpc><a:spcBef><a:spcPts val=\"1800\"/></a:spcBef><a:spcAft><a:spcPts val=\"600\"/></a:spcAft><a:tabLst><a:tab algn=\"r\" pos=\"1828800\"/></a:tabLst></a:pPr>"))
        let (state, theme, p) = try Pptx.read(try Pptx.write(d))
        let again = DeckController()
        again.load(state, theme: theme, package: p)
        let back = try XCTUnwrap(try Self.box(again).text?.document)
        XCTAssertEqual(back.paragraphs[0].runs[0].style.letterSpacing ?? 0, 3, accuracy: 0.001)
        XCTAssertEqual(back.paragraphs[2].runs[0].style.letterSpacing ?? 0, -1.5, accuracy: 0.001)
        XCTAssertEqual(back.paragraphs[1].style.spaceBefore, 18, accuracy: 0.001)
        XCTAssertEqual(back.paragraphs[1].style.lineHeightPoints ?? 0, 30, accuracy: 0.001)
        XCTAssertEqual(back.paragraphs[1].style.tabStops.map(\.position), [144])
    }

    /// A new text box's character spacing is saved; a face the reader tightens (Calibri Light) saves "Normal" as none.
    func testCharacterSpacingOnANewBoxAndAStandInFace() throws {
        let d = DeckController()
        let s = d.addTextBox(text: "Spaced")
        let t = try XCTUnwrap(s.text)
        t.selectAll(); DeckController.setCharacterSpacing(6, in: t)
        XCTAssertTrue(try Self.saved(d).containsSubstring("spc=\"600\""))
        var light = CharStyle(); light.fontFamily = "Calibri Light"; light.fontSize = 40
        SlideContext.faceSpacing(&light)
        XCTAssertEqual(light.letterSpacing ?? 0, SlideContext.faceSpacingShift(light), accuracy: 1e-9)
    }

    /// The edit itself is in the file, and reads back as it was made.
    func testParagraphSettingsArePatchedIn() throws {
        let d = try Self.deck()
        let t = try XCTUnwrap(try Self.box(d).text)
        Self.select(t, 0, 0 ..< 0); t.setAlignment(.center); t.setLineSpacing(2)
        Self.select(t, 1, 0 ..< 0); t.setAlignment(.right)
        Self.select(t, 1, 2 ..< 2); t.insertText("\u{644}")
        Self.select(t, 2, 0 ..< 0); t.toggleList(.bullet)
        let xml = try Self.saved(d)
        XCTAssertTrue(xml.containsSubstring("<a:pPr algn=\"ctr\" marL=\"0\"><a:lnSpc><a:spcPct val=\"200000\"/></a:lnSpc><a:spcBef><a:spcPts val=\"1200\"/></a:spcBef><a:tabLst>"))
        // (Right in a right-to-left paragraph is its start: the file's "l".)
        XCTAssertTrue(xml.containsSubstring("<a:pPr algn=\"l\" rtl=\"1\">"))
        XCTAssertTrue(xml.containsSubstring("<a:lnSpc><a:spcPct val=\"90000\"/></a:lnSpc><a:buFont typeface=\"Arial\"/><a:buChar char=\"•\"/></a:pPr>"))
        let (state, theme, p) = try Pptx.read(try Pptx.write(d))
        let again = DeckController()
        again.load(state, theme: theme, package: p)
        let back = try XCTUnwrap(try Self.box(again).text?.document)
        XCTAssertEqual(back.paragraphs[0].style.alignment, .center)
        XCTAssertEqual(back.paragraphs[0].style.lineSpacing, 2, accuracy: 0.001)
        XCTAssertEqual(back.paragraphs[1].style.alignment, .right)
        XCTAssertTrue(back.paragraphs[1].style.rightToLeft)
        XCTAssertEqual(back.paragraphs[2].style.list, .bullet)
        XCTAssertEqual(back.paragraphs[1].text, "\u{645}\u{631}\u{644}\u{62D}\u{628}\u{627} \u{628}\u{643}\u{645}")
    }
}

