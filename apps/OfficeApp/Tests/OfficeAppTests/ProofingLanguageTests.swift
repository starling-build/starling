import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// W-CH-5: Review > Language marks the selection as one language (saved as w:lang) or Do not check spelling (w:noProof);
/// spelling checks each run in its own language and skips Do not check runs.
final class ProofingLanguageTests: XCTestCase {
    private func roundTrip(_ rPr: String, _ edit: ((inout CharStyle) -> Void)? = nil) throws -> (CharStyle, String) {
        var entries = try Zip.read(try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "a")]), pageSetup: .letter))
        let di = try XCTUnwrap(entries.firstIndex { $0.name == "word/document.xml" })
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        let body = try XCTUnwrap(xml.range(of: "<w:body>")).upperBound ..< (try XCTUnwrap(xml.range(of: "<w:sectPr"))).lowerBound
        xml.replaceSubrange(body, with: "<w:p><w:r><w:rPr>\(rPr)</w:rPr><w:t>word</w:t></w:r></w:p>")
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        var doc = try DocxFormat.read(try Zip.write(entries)).document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.text == "word" })
        let read = doc.paragraphs[i].runs[0].style
        if let edit { doc.paragraphs[i].applyStyle(0 ..< 4, edit) }
        let out = String(decoding: try XCTUnwrap(try Zip.read(try DocxFormat.write(doc, pageSetup: .letter)).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        let r = try XCTUnwrap(out.range(of: "<w:r><w:rPr>")).upperBound
        return (read, String(out[r...].split(separator: "</w:rPr>", maxSplits: 1, omittingEmptySubsequences: false)[0]))
    }

    func testLanguageAndNoProofAreRead() throws {
        let (s, rPr) = try roundTrip(#"<w:noProof/><w:lang w:val="fr-FR" w:eastAsia="ja-JP" w:bidi="ar-SA"/>"#)
        XCTAssertEqual(s.language, "fr-FR")
        XCTAssertTrue(s.noProof)
        for a in [#"w:val="fr-FR""#, #"w:eastAsia="ja-JP""#, #"w:bidi="ar-SA""#, "<w:noProof/>"] { XCTAssertTrue(rPr.contains(a), rPr) }
    }

    func testSettingTheLanguageKeepsTheOtherScriptsLanguages() throws {
        let (_, rPr) = try roundTrip(#"<w:b/><w:lang w:val="en-US" w:eastAsia="ja-JP" w:bidi="ar-SA"/>"#) { $0.language = "de-DE"; $0.noProof = true }
        XCTAssertTrue(rPr.contains(#"w:val="de-DE""#), rPr)
        XCTAssertTrue(rPr.contains(#"w:eastAsia="ja-JP""#), rPr)
        XCTAssertTrue(rPr.contains(#"w:bidi="ar-SA""#), rPr)
        XCTAssertEqual(rPr.components(separatedBy: "<w:lang").count, 2, rPr)
        XCTAssertTrue(rPr.contains("<w:noProof/>"), rPr)
        XCTAssertFalse(rPr.contains("en-US"), rPr)
        // Schema order: b, noProof, lang.
        let pos = ["<w:b/>", "<w:noProof/>", "<w:lang"].map { rPr.range(of: $0)!.lowerBound }
        XCTAssertEqual(pos, pos.sorted(), rPr)
    }

    func testClearingDoNotCheckDropsIt() throws {
        let (_, rPr) = try roundTrip(#"<w:noProof/><w:lang w:val="en-US"/>"#) { $0.noProof = false }
        XCTAssertFalse(rPr.contains("noProof"), rPr)
        XCTAssertTrue(rPr.contains(#"<w:lang w:val="en-US"/>"#), rPr)
    }

    func testANewRunWritesItsLanguage() throws {
        var doc = RichDocument(paragraphs: [RichParagraph(text: "word")])
        doc.paragraphs[0].applyStyle(0 ..< 4) { $0.language = "it-IT" }
        let out = String(decoding: try XCTUnwrap(try Zip.read(try DocxFormat.write(doc, pageSetup: .letter)).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(out.contains(#"<w:lang w:val="it-IT"/>"#), out)
        let back = try DocxFormat.read(try DocxFormat.write(doc, pageSetup: .letter)).document
        XCTAssertEqual(back.paragraphs.first { $0.text == "word" }?.runs.first?.style.language, "it-IT")
    }

    func testSetLanguageIsOneUndoStep() {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "hello world")]))
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 6), focus: RichPosition(paragraph: 0, offset: 11))
        c.setLanguage("fr-FR", noProof: true)
        let runs = c.document.paragraphs[0].runs
        XCTAssertEqual(runs.map(\.style.language), [nil, "fr-FR"])
        XCTAssertEqual(runs.map(\.style.noProof), [false, true])
        c.undo()
        XCTAssertTrue(c.document.paragraphs[0].runs.allSatisfy { $0.style.language == nil && !$0.style.noProof })
    }

    /// Flags every word, and records which language each check asked for.
    private final class FakeChecker: RichSpellChecker {
        var asked: [String?] = []
        func misspelledRanges(in text: String) -> [Range<Int>] { misspelledRanges(in: text, language: nil) }
        func misspelledRanges(in text: String, language: String?) -> [Range<Int>] {
            asked.append(language)
            var out: [Range<Int>] = [], start: Int?
            let units: [UInt16] = text.utf16.map { $0 } + [32]
            for i in 0 ..< units.count {
                let u = units[i]
                if u == 32 { if let s = start { out.append(s ..< i) }; start = nil } else if start == nil { start = i }
            }
            return out
        }
        func suggestions(for word: String) -> [String] { [] }
        func ignore(_ word: String) {}
        func learn(_ word: String) {}
        var version: Int { 0 }
    }

    func testSpellingChecksEachRunInItsLanguageAndSkipsDoNotCheck() {
        var p = RichParagraph(text: "one deux drei")
        p.applyStyle(4 ..< 8) { $0.language = "fr-FR" }
        p.applyStyle(9 ..< 13) { $0.noProof = true }
        let doc = RichDocument(paragraphs: [p])
        let layout = RichLayout(theme: RichTextTheme(), paragraphCount: 1)
        let checker = FakeChecker()
        layout.spellChecker = checker
        layout.pendingSpellChecks = [0]
        XCTAssertTrue(layout.runSpellChecks(doc, budget: 1000))
        XCTAssertEqual(Set(checker.asked.map { $0 ?? "-" }), ["-", "fr-FR"])
        XCTAssertNotNil(layout.misspelling(at: RichPosition(paragraph: 0, offset: 1), doc))
        XCTAssertNotNil(layout.misspelling(at: RichPosition(paragraph: 0, offset: 5), doc))
        XCTAssertNil(layout.misspelling(at: RichPosition(paragraph: 0, offset: 11), doc), "a Do not check run is never flagged")
    }

    func testPlainParagraphsAreCheckedOnceAsBefore() {
        let doc = RichDocument(paragraphs: [RichParagraph(text: "one two")])
        let layout = RichLayout(theme: RichTextTheme(), paragraphCount: 1)
        let checker = FakeChecker()
        layout.spellChecker = checker
        layout.pendingSpellChecks = [0]
        layout.runSpellChecks(doc, budget: 1000)
        XCTAssertEqual(checker.asked.count, 1)
        XCTAssertNotNil(layout.misspelling(at: RichPosition(paragraph: 0, offset: 5), doc))
    }

    func testTheRibbonOpensTheDialogAndOKMarksTheSelection() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1280, 800))
        let session = ui.state(OfficeShellState.self)!.session
        let c = session.controller
        c.insertText("bonjour")
        c.selectAll()
        session.onLanguageDialog?(); ui.pump()
        XCTAssertEqual(ui.overflowingFlexes(), 0)
        XCTAssertNotNil(ui.centre(ofText: "Do not check spelling or grammar"))
        let dialog = try XCTUnwrap(ui.state(LanguageDialogState.self))
        dialog.pick("fr-FR"); dialog.setNoProof(true); ui.pump()
        dialog.ok(); ui.pump()
        XCTAssertNil(ui.state(LanguageDialogState.self))
        XCTAssertEqual(c.document.paragraphs[0].runs.first?.style.language, "fr-FR")
        XCTAssertEqual(c.document.paragraphs[0].runs.first?.style.noProof, true)
        // Opened again, it shows what the text says.
        session.onLanguageDialog?(); ui.pump()
        let again = try XCTUnwrap(ui.state(LanguageDialogState.self))
        XCTAssertTrue(again.noProof)
        XCTAssertNotNil(again.picked)
        ui.press(.escape); ui.pump()
        XCTAssertNil(ui.state(LanguageDialogState.self))
    }
}
