// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-ST-2: Design > Themes, Colors, Fonts, Effects and Paragraph Spacing.
final class WordDesignTests: XCTestCase {
    /// A document made here: a heading (2F5496, Word's accent 1 darker 25 percent) and a body paragraph.
    private func made() -> RichDocument {
        var h = RichParagraph(text: "Heading"); h.style.heading = 1
        return RichDocument(paragraphs: [h, RichParagraph(text: "Body text")])
    }

    private func headingStyle(_ d: RichDocument) -> RichNamedStyle? {
        d.styles.styles.first { $0.id == "Heading1" }
    }

    private func part(_ d: RichDocument, _ name: String) throws -> String {
        let data = try DocxFormat.write(d, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(try Zip.read(data).first { $0.name == name }).data, as: UTF8.self)
    }

    func testColorsRelinkAHeadingOfADocumentMadeHere() throws {
        XCTAssertEqual((headingStyle(made())?.char.color?.value).map { $0 & 0xFFFFFF }, 0x2F5496)
        let harbor = WordColorSet.presets.first { $0.name == "Harbor" }!
        let d = try WordDesign.applying(.init(colors: harbor), to: made(), page: .letter)
        let want = try XCTUnwrap(WordDesign.wordHex("accent1", tint: nil, shade: "BF", palette:
            DocxFormat._themePalette([ZipEntry(name: "word/theme/theme1.xml", data: Data(WordDesign.themeXML(d).utf8))])))
        XCTAssertEqual((headingStyle(d)?.char.color?.value).map { UInt32($0 & 0xFFFFFF) }, want)
        XCTAssertEqual(WordDesign.colors(of: d).name, "Harbor")
        XCTAssertEqual(WordDesign.colors(of: d).accents.first, 0x2E75A8)
        // Colours alone leave the faces as they were.
        XCTAssertEqual(WordDesign.fonts(of: d).major, "Calibri")
        let styles = try part(d, "word/styles.xml")
        XCTAssertTrue(styles.containsSubstring("w:themeColor=\"accent1\" w:themeShade=\"BF\""), styles)
        XCTAssertTrue(styles.containsSubstring("w:asciiTheme=\"minorHAnsi\""))
        // The theme part is in the package, linked from the document.
        let rels = try part(d, "word/_rels/document.xml.rels")
        XCTAssertTrue(rels.containsSubstring("relationships/theme\" Target=\"theme/theme1.xml\""), rels)
    }

    func testFontsChangeHeadingsAndBody() throws {
        let georgia = WordFontSet(name: "Test", major: "Georgia", minor: "Verdana")
        let d = try WordDesign.applying(.init(fonts: georgia), to: made(), page: .letter)
        XCTAssertEqual(WordDesign.fonts(of: d), georgia)
        let pdf = try part(d, "word/styles.xml")
        XCTAssertTrue(pdf.containsSubstring("w:asciiTheme=\"majorHAnsi\""))
        // A second change keeps the first.
        let d2 = try WordDesign.applying(.init(colors: WordColorSet.presets[3]), to: d, page: .letter)
        XCTAssertEqual(WordDesign.fonts(of: d2).major, "Georgia")
        XCTAssertEqual(WordDesign.colors(of: d2).name, WordColorSet.presets[3].name)
    }

    func testThemeSetsEverythingAndItsName() throws {
        let t = WordThemePreset.presets[1]
        let d = try WordDesign.applying(.theme(t), to: made(), page: .letter)
        XCTAssertEqual(WordDesign.themeName(of: d), t.name)
        XCTAssertEqual(WordDesign.colors(of: d).accents, t.colors.accents)
        XCTAssertEqual(WordDesign.fonts(of: d).minor, t.fonts.minor)
        XCTAssertTrue(WordDesign.themeXML(d).containsSubstring("<a:fmtScheme name=\"\(t.effects.name)\""))
    }

    func testARunInATheThemeColourFollowsTheColours() throws {
        let c = RichDocumentController(document: made())
        c.selection = RichSelection(anchor: RichPosition(paragraph: 1, offset: 0), focus: RichPosition(paragraph: 1, offset: 4))
        let picked = try XCTUnwrap(WordTheme.attrs(slot: 5, lumMod: 100, lumOff: 0, fill: false))   // Accent 2
        XCTAssertEqual(picked, " w:themeColor=\"accent2\"")
        var doc = c.document
        // A document whose run says accent 2 in Office's orange, as Word writes it.
        doc = try DocxFormat.read(Data(try Zip.write(try Zip.read(try DocxFormat.write(doc, pageSetup: .letter)).map { e in
            guard e.name == "word/document.xml" else { return e }
            let x = String(decoding: e.data, as: UTF8.self).replacingAll("<w:t>Body text</w:t>", with: "<w:rPr><w:color w:val=\"ED7D31\" w:themeColor=\"accent2\"/></w:rPr><w:t>Body text</w:t>")
            return ZipEntry(name: e.name, data: Data(x.utf8))
        }))).document
        XCTAssertEqual((doc.paragraphs[1].runs.first?.style.color?.value).map { $0 & 0xFFFFFF }, 0xED7D31)
        let ember = WordColorSet.presets.first { $0.name == "Ember" }!
        let d = try WordDesign.applying(.init(colors: ember), to: doc, page: .letter)
        XCTAssertEqual((d.paragraphs[1].runs.first?.style.color?.value).map { UInt32($0 & 0xFFFFFF) }, ember.accents[1])
        let dx = try part(d, "word/document.xml"); XCTAssertTrue(dx.containsSubstring("<w:color w:themeColor=\"accent2\" w:val=\"E67E22\"/>") || dx.containsSubstring("<w:color w:val=\"E67E22\" w:themeColor=\"accent2\"/>"), dx)
    }

    func testParagraphSpacingSetsTheDefault() throws {
        XCTAssertEqual(WordDesign.spacing(of: made()).name, "Default")
        let compact = WordParagraphSpacing.presets.first { $0.name == "Compact" }!
        let d = try WordDesign.applying(.init(spacing: compact), to: made(), page: .letter)
        XCTAssertEqual(d.paragraphs[1].style.spaceAfter, 4, accuracy: 0.01)
        XCTAssertEqual(d.paragraphs[1].style.lineSpacing, 1.0, accuracy: 0.01)
        XCTAssertEqual(WordDesign.spacing(of: d).name, "Compact")
        // The body paragraph no longer carries the old default as its own spacing (the heading keeps its own).
        let doc = try part(d, "word/document.xml")
        XCTAssertFalse((doc.components(separatedBy: "<w:p>").last { $0.containsSubstring("Body text") } ?? "").containsSubstring("<w:spacing"), doc)
    }

    func testSetAsDefaultGivesNewDocumentsTheDesign() throws {
        XCTAssertNil(WordDesign.decodeDefault(nil))
        XCTAssertEqual(WordDesign.blank(defaultLine: nil).styles, OfficeStyles.sheet)
        let t = WordThemePreset.presets[2]
        var d = try WordDesign.applying(.theme(t), to: made(), page: .letter)
        d = try WordDesign.applying(.init(spacing: WordParagraphSpacing.presets[1]), to: d, page: .letter)
        let line = WordDesign.encodeDefault(of: d)
        let fresh = WordDesign.blank(defaultLine: line)
        XCTAssertEqual(WordDesign.themeName(of: fresh), t.name)
        XCTAssertEqual(WordDesign.colors(of: fresh), t.colors)
        XCTAssertEqual(WordDesign.fonts(of: fresh), t.fonts)
        XCTAssertEqual(WordDesign.effectsName(of: fresh), t.effects.name)
        XCTAssertEqual(WordDesign.spacing(of: fresh).name, WordParagraphSpacing.presets[1].name)
    }

    /// Open-time budget: a new document with a saved default design is built once
    /// and reused. Uncached it took 20-70 ms per document (release build).
    func testNewDocumentWithSavedDesignIsCachedAndWithinBudget() throws {
        let d = try WordDesign.applying(.theme(WordThemePreset.presets[2]), to: made(), page: .letter)
        let line = WordDesign.encodeDefault(of: d)
        let first = WordDesign.blank(defaultLine: line)
        let start = Date()
        for _ in 0..<20 { XCTAssertEqual(WordDesign.blank(defaultLine: line).styles, first.styles) }
        let each = Date().timeIntervalSince(start) / 20
        XCTAssertLessThan(each, 0.005, "a repeat new document must cost under 5 ms, took \(each * 1000) ms")
    }

    func testDesignTabThemesMenuChangesTheTheme() {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1600, 900))
        let state = ui.state(OfficeShellState.self)!
        state.session.controller.insertText("Hello")
        XCTAssertTrue(ui.tap(text: "Design")); ui.pump()
        for label in ["Themes", "Colors", "Fonts", "Paragraph Spacing", "Effects", "Set as Default"] {
            XCTAssertTrue(ui.has(text: label), label)
        }
        let t = WordThemePreset.presets[3]
        XCTAssertTrue(ui.tap(text: "Themes")); ui.pump()
        XCTAssertTrue(ui.tap(text: t.name)); ui.pump()
        XCTAssertEqual(WordDesign.themeName(of: state.session.controller.document), t.name)
        state.session.controller.undo()
        XCTAssertEqual(WordDesign.themeName(of: state.session.controller.document), "Office Theme")
    }

    func testOneUndoStepRestores() throws {
        let c = RichDocumentController(document: made())
        let before = c.document
        c.replaceDocument(with: try WordDesign.applying(.theme(WordThemePreset.presets[2]), to: c.document, page: .letter))
        XCTAssertNotEqual(c.document, before)
        c.undo()
        XCTAssertEqual(c.document, before)
    }

    func testRecolorWorksTintsAndFills() {
        let pal = DocxFormat._themePalette([ZipEntry(name: "word/theme/theme1.xml", data: Data(DocxFormat._defaultThemePart().utf8))])
        let x = WordDesign.recolor("<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"000000\" w:themeFill=\"accent1\" w:themeFillTint=\"33\"/><w:color w:val=\"000000\" w:themeColor=\"text2\"/>", palette: pal)
        XCTAssertTrue(x.containsSubstring("w:fill=\"D9E2F3\""), x)
        XCTAssertTrue(x.containsSubstring("<w:color w:val=\"44546A\""), x)
    }

    /// A design change is not a save: a new document made from a saved default (Set as Default) has no
    /// properties part until it is saved, so the Properties dialog's Esc and the first save's created time
    /// are as for any blank document.
    func testDefaultDesignAddsNoPropertiesPart() throws {
        var plain = RichDocument()
        plain.styles = OfficeStyles.sheet
        let line = WordDesign.encodeDefault(of: plain)
        let blank = WordDesign.blank(defaultLine: line)
        XCTAssertFalse(blank.keptParts.keys.contains { $0.hasPrefix("docProps/") })
        XCTAssertFalse(blank.keptRootRels.contains { $0.target.hasPrefix("docProps/") })
        // A document that has properties keeps them through a design change.
        var titled = plain
        titled.setProperty("title", "Plan")
        let changed = try WordDesign.applying(XCTUnwrap(WordDesign.decodeDefault(line)), to: titled, page: .letter)
        XCTAssertEqual(changed.property("title"), "Plan")
    }
}
