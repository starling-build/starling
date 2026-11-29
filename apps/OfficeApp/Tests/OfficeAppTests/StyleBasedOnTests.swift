// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-ST-1: Modify Style's Based on. A new base gives the style what it shared with the old one and leaves
/// what it states itself; a change to a base reaches the styles built on it; loops are refused; the base
/// saves and reads back.
final class StyleBasedOnTests: XCTestCase {
    /// A document with a style "Mine" (based on Normal) that states its own face, Arial.
    private func mine() throws -> RichDocumentController {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "one"), RichParagraph(text: "two")]))
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 0))
        XCTAssertEqual(c.createStyleFromSelection(name: "Mine"), "Mine")
        var e = try XCTUnwrap(c.document.styles["Mine"])
        XCTAssertNil(e.basedOn, "created on a Normal paragraph: based on Normal")
        e.char.fontFamily = "Arial"
        c.setStyleEntry(e)
        return c
    }

    func testNewBaseKeepsTheStylesOwnLook() throws {
        let c = try mine()
        let h1 = try XCTUnwrap(c.document.styles[RichNamedStyle.headingId(1)])
        let normal = try XCTUnwrap(c.document.styles[RichNamedStyle.normalId])
        XCTAssertNotEqual(h1.char.fontSize, normal.char.fontSize)
        c.setStyleBase("Mine", to: h1.id, coalescing: false)
        let m = try XCTUnwrap(c.document.styles["Mine"])
        XCTAssertEqual(m.basedOn, h1.id)
        XCTAssertEqual(m.char.fontSize, h1.char.fontSize, "the size it shared with Normal now comes from Heading 1")
        XCTAssertEqual(m.char.fontFamily, "Arial", "its own face stays")
        c.undo()
        XCTAssertNil(c.document.styles["Mine"]?.basedOn)
        XCTAssertEqual(c.document.styles["Mine"]?.char.fontSize, normal.char.fontSize)
    }

    func testChangingTheBaseReachesTheStylesBasedOnIt() throws {
        let c = try mine()
        var normal = try XCTUnwrap(c.document.styles[RichNamedStyle.normalId])
        normal.char.fontSize = 20
        normal.char.fontFamily = "Georgia"
        normal.paragraph.alignment = .center
        c.setStyleEntry(normal)
        let m = try XCTUnwrap(c.document.styles["Mine"])
        XCTAssertEqual(m.char.fontSize, 20, "Modify Normal's size reaches a style based on it")
        XCTAssertEqual(m.paragraph.alignment, .center)
        XCTAssertEqual(m.char.fontFamily, "Arial", "but not the face it states itself")
        // And on down the chain, as one undo step.
        var doc = RichDocument(paragraphs: [RichParagraph(text: "x")])
        var base = try XCTUnwrap(doc.styles[RichNamedStyle.normalId])
        base.id = "Mine"; base.name = "Mine"; base.char.fontFamily = "Arial"
        var child = base
        child.id = "Mine2"; child.name = "Mine 2"; child.basedOn = "Mine"
        doc.styles.styles += [base, child]
        let c2 = RichDocumentController(document: doc)
        var n2 = try XCTUnwrap(c2.document.styles[RichNamedStyle.normalId])
        n2.char.fontSize = 22
        c2.setStyleEntry(n2)
        XCTAssertEqual(c2.document.styles["Mine2"]?.char.fontSize, 22)
        c2.undo()
        XCTAssertNotEqual(c2.document.styles["Mine2"]?.char.fontSize, 22)
        XCTAssertNotEqual(c2.document.styles["Mine"]?.char.fontSize, 22)
    }

    func testALoopIsRefused() throws {
        let c = try mine()
        c.setStyleBase("Mine", to: "Title")
        XCTAssertFalse(c.basedOnChoices(for: "Title").contains { $0.id == "Mine" }, "Mine is based on Title")
        XCTAssertEqual(c.basedOnChoices(for: "Title").first?.id, RichNamedStyle.normalId)
        let before = c.document.styles["Title"]
        c.setStyleBase("Title", to: "Mine")
        XCTAssertEqual(c.document.styles["Title"], before)
        c.setStyleBase(RichNamedStyle.normalId, to: "Title")
        XCTAssertNil(c.document.styles[RichNamedStyle.normalId]?.basedOn, "Normal is based on nothing")
    }

    func testTheBaseSavesAndReadsBack() throws {
        let c = try mine()
        c.setStyleBase("Mine", to: "Title")
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        let xml = String(decoding: try XCTUnwrap(try Zip.read(data).first { $0.name == "word/styles.xml" }).data, as: UTF8.self)
        let at = try XCTUnwrap(xml.rangeOfSubstring("w:styleId=\"Mine\""))
        XCTAssertTrue(String(xml[at.upperBound...].prefix(200)).containsSubstring("<w:basedOn w:val=\"Title\"/>"))
        let back = try DocxFormat.read(data).document
        XCTAssertEqual(back.styles["Mine"]?.basedOn, "Title")
        XCTAssertEqual(back.styles["Mine"]?.char.fontFamily, "Arial")
        // Saved again from the file it now is, after moving it back to Normal: the file's style is patched.
        let c2 = RichDocumentController(document: back)
        c2.setStyleBase("Mine", to: RichNamedStyle.normalId)
        let data2 = try DocxFormat.write(c2.document, pageSetup: .letter)
        let xml2 = String(decoding: try XCTUnwrap(try Zip.read(data2).first { $0.name == "word/styles.xml" }).data, as: UTF8.self)
        let at2 = try XCTUnwrap(xml2.rangeOfSubstring("w:styleId=\"Mine\""))
        let mineXML = String(xml2[at2.upperBound...].prefix(300))
        XCTAssertTrue(mineXML.containsSubstring("<w:basedOn w:val=\"Normal\"/>"), mineXML)
        XCTAssertFalse(mineXML.containsSubstring("w:val=\"Title\""))
        XCTAssertNil(try DocxFormat.read(data2).document.styles["Mine"]?.basedOn)
    }

    func testStripShowsBasedOn() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "T"),
                              size: Size(1440, 932))
        defer { ui.dispose() }
        let state = try XCTUnwrap(ui.state(OfficeShellState.self))
        state.session.onModifyStyle?(RichNamedStyle.headingId(2)); ui.pump()
        XCTAssertTrue(ui.texts().contains("Based on"))
        XCTAssertEqual(ui.overflowingFlexes(), 0)
        state.session.onModifyStyle?(RichNamedStyle.normalId); ui.pump()
        XCTAssertFalse(ui.texts().contains("Based on"), "Normal has no base")
    }

    // Real inheritance: a style keeps what it states even where it matches its base by chance.
    func testAStyleKeepsWhatItStatesWhenItMatchesItsBase() throws {
        let c = try mine()
        c.setStyleBase("Mine", to: RichNamedStyle.headingId(1), coalescing: false)
        var m = try XCTUnwrap(c.document.styles["Mine"])
        m.char.fontSize = 11
        c.setStyleEntry(m)
        var h1 = try XCTUnwrap(c.document.styles[RichNamedStyle.headingId(1)])
        h1.char.fontSize = 11
        c.setStyleEntry(h1)
        h1.char.fontSize = 20
        h1.char.fontFamily = "Georgia"
        c.setStyleEntry(h1)
        XCTAssertEqual(c.document.styles["Mine"]?.char.fontSize, 11, "its own size stays, though it once matched Heading 1's")
        XCTAssertEqual(c.document.styles["Mine"]?.char.fontFamily, "Arial")
        XCTAssertEqual(c.document.styles["Mine"]?.char.bold, h1.char.bold, "what it does not state follows Heading 1")
    }

    /// Saving writes only what the style states, off switches too, and reading it back keeps that.
    func testSavingWritesOnlyTheStylesOwnProperties() throws {
        let c = try mine()
        c.setStyleBase("Mine", to: RichNamedStyle.headingId(1), coalescing: false)
        var m = try XCTUnwrap(c.document.styles["Mine"])
        XCTAssertTrue(m.char.bold, "Heading 1 is bold")
        m.char.bold = false
        XCTAssertEqual(m.char.fontSize, c.document.styles[RichNamedStyle.headingId(1)]?.char.fontSize)
        m.own?.insert(.size)  // it states Heading 1's size itself
        c.setStyleEntry(m)
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        let xml = String(decoding: try XCTUnwrap(try Zip.read(data).first { $0.name == "word/styles.xml" }).data, as: UTF8.self)
        let at = try XCTUnwrap(xml.rangeOfSubstring("w:styleId=\"Mine\""))
        let end = try XCTUnwrap(xml[at.upperBound...].rangeOfSubstring("</w:style>"))
        let mineXML = String(xml[at.upperBound ..< end.lowerBound])
        XCTAssertTrue(mineXML.containsSubstring("<w:b w:val=\"0\"/>"), mineXML)
        XCTAssertTrue(mineXML.containsSubstring("<w:sz "), "the size it states, though Heading 1's")
        XCTAssertTrue(mineXML.containsSubstring("Arial"))
        XCTAssertFalse(mineXML.containsSubstring("<w:color"), "nothing it does not state: \(mineXML)")
        XCTAssertFalse(mineXML.containsSubstring("<w:keepNext"), mineXML)
        let back = try DocxFormat.read(data).document
        let b = try XCTUnwrap(back.styles["Mine"])
        XCTAssertFalse(b.char.bold)
        XCTAssertEqual(b.own?.contains(.size), true)
        XCTAssertEqual(b.own?.contains(.color), false)
        // And so a change to Heading 1's size, read from the file, leaves it.
        let c2 = RichDocumentController(document: back)
        var h1 = try XCTUnwrap(c2.document.styles[RichNamedStyle.headingId(1)])
        let size = h1.char.fontSize
        h1.char.fontSize = 30
        h1.char.color = Color(0xFF00_00FF)
        c2.setStyleEntry(h1)
        XCTAssertEqual(c2.document.styles["Mine"]?.char.fontSize, size)
        XCTAssertEqual(c2.document.styles["Mine"]?.char.color, Color(0xFF00_00FF))
    }

    /// Every built-in style written own-only reads back to the same look. Normal is written as before this
    /// change (from the document defaults); a size comes back with its complex-script size filled in, and a
    /// 1.08 line as Word's 259/240.
    func testBuiltInStylesReadBackTheSame() throws {
        let doc = RichDocument(paragraphs: [RichParagraph(text: "x")])
        let back = try DocxFormat.read(try DocxFormat.write(doc, pageSetup: .letter)).document
        for s in doc.styles.styles where s.id != RichNamedStyle.normalId {
            guard let r = back.styles[s.id] else { continue }
            XCTAssertEqual(s.char.fontSize, r.char.fontSize, "\(s.id) size")
            XCTAssertEqual(s.paragraph.lineSpacing ?? 0, r.paragraph.lineSpacing ?? 0, accuracy: 0.001, "\(s.id) line")
            for k in StyleProp.allCases where k != .keepNext && k != .size && k != .line {
                XCTAssertTrue(k.same(s, r), "\(s.id) \(k)")
            }
        }
    }

    /// A changed file style keeps what the file said beyond the edit: only the edited property is rewritten.
    func testSavingAChangedFileStyleRewritesOnlyTheEdit() throws {
        let c = try mine()
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        // The file's Mine also says contextual spacing and a theme font, which our model does not carry.
        let entries = try Zip.read(data).map { e -> ZipEntry in
            guard e.name == "word/styles.xml" else { return e }
            var x = String(decoding: e.data, as: UTF8.self)
            let at = x.rangeOfSubstring("w:styleId=\"Mine\"")!
            let r = x[at.upperBound...].rangeOfSubstring("<w:rFonts ")!
            x.replaceSubrange(r, with: "<w:rFonts w:eastAsiaTheme=\"minorEastAsia\" ")
            let at2 = x.rangeOfSubstring("w:styleId=\"Mine\"")!
            let p = x[at2.upperBound...].rangeOfSubstring("<w:rPr>")!
            x.replaceSubrange(p, with: "<w:pPr><w:contextualSpacing/></w:pPr><w:rPr>")
            return ZipEntry(name: e.name, data: Data(x.utf8))
        }
        let back = try DocxFormat.read(try Zip.write(entries)).document
        let c2 = RichDocumentController(document: back)
        var m = try XCTUnwrap(c2.document.styles["Mine"])
        m.char.italic = true
        m.paragraph.spaceAfter = 18
        c2.setStyleEntry(m)
        let out = try DocxFormat.write(c2.document, pageSetup: .letter)
        let xml = String(decoding: try XCTUnwrap(try Zip.read(out).first { $0.name == "word/styles.xml" }).data, as: UTF8.self)
        let at = try XCTUnwrap(xml.rangeOfSubstring("w:styleId=\"Mine\""))
        let end = try XCTUnwrap(xml[at.upperBound...].rangeOfSubstring("</w:style>"))
        let mineXML = String(xml[at.upperBound ..< end.lowerBound])
        XCTAssertTrue(mineXML.containsSubstring("<w:contextualSpacing/>"), mineXML)
        XCTAssertTrue(mineXML.containsSubstring("minorEastAsia"), "the font it did not change: \(mineXML)")
        XCTAssertTrue(mineXML.containsSubstring("<w:i/>"), mineXML)
        XCTAssertTrue(mineXML.containsSubstring("w:after=\"360\""), mineXML)
        let again = try XCTUnwrap(try DocxFormat.read(out).document.styles["Mine"])
        XCTAssertTrue(again.char.italic)
        XCTAssertEqual(again.paragraph.spaceAfter, 18)
        XCTAssertEqual(again.char.fontFamily, "Arial")
    }
}
