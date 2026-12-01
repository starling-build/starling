// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-CH-4: East Asian typography as a Writer workflow: emphasis marks in the Font dialog, the Phonetic Guide, the Asian
/// Layout menu and Enclose Characters, each saved as the XML Word writes for it.
final class EastAsianTypographyTests: XCTestCase {
    private func xml(_ doc: RichDocument) throws -> String {
        let data = try DocxFormat.write(doc, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    func testFontDialogEmphasisMarkSavesAsWEm() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        let c = session.controller
        c.insertText("重要な言葉"); c.selectAll()
        session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "ft-em-dot"))
        XCTAssertTrue(ui.tap(id: "ft-em-dot")); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.emphasis, "dot")
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:em w:val=\"dot\"/>"), x)
        XCTAssertEqual(try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0].runs[0].style.emphasis, "dot")
        // The mark below the text, then none.
        c.selectAll(); session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "ft-em-underDot")); ui.pump(); ui.press(.enter); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.emphasis, "underDot")
        c.selectAll(); session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "ft-em-none")); ui.pump(); ui.press(.enter); ui.pump()
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.emphasis)
        XCTAssertFalse(try xml(c.document).containsSubstring("<w:em "))
        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.emphasis, "underDot", "one undo step")
    }

    // MARK: Phonetic Guide

    private func controller(_ text: String) -> RichDocumentController {
        RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: text)]))
    }
    private func select(_ c: RichDocumentController, _ lo: Int, _ hi: Int) {
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: lo), focus: RichPosition(paragraph: 0, offset: hi))
    }

    func testPhoneticGuideOverTheSelectionSavesAsWRuby() throws {
        let c = controller("今日は東京へ")
        select(c, 3, 5)
        XCTAssertEqual(c.phoneticBase, "東京")
        c.setPhoneticGuide(PhoneticGuide(texts: ["とうきょう"]), baseSize: 10.5)
        let runs = c.document.paragraphs[0].runs
        XCTAssertEqual(runs.map(\.length), [3, 2, 1])
        XCTAssertEqual(runs[1].style.ruby?.text, "とうきょう")
        XCTAssertEqual(runs[1].style.ruby?.size, 5, "half the base's size, in whole points")
        XCTAssertNil(runs[0].style.ruby)
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:ruby><w:rubyPr><w:rubyAlign w:val=\"center\"/><w:hps w:val=\"10\"/>"), x)
        XCTAssertTrue(x.containsSubstring("<w:hpsBaseText w:val=\"21\"/><w:lid w:val=\"ja-JP\"/></w:rubyPr><w:rt>"), x)
        XCTAssertTrue(x.containsSubstring("<w:t>とうきょう</w:t></w:r></w:rt><w:rubyBase>"), x)
        XCTAssertTrue(x.containsSubstring("<w:t>東京</w:t></w:r></w:rubyBase></w:ruby>"), x)
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0]
        XCTAssertEqual(back.text, "今日は東京へ")
        XCTAssertEqual(back.runs.first { $0.style.ruby != nil }?.style.ruby?.text, "とうきょう")
        // The caret in the base finds its guide; Remove takes it off in one undo step.
        select(c, 4, 4)
        XCTAssertEqual(c.currentPhoneticGuide?.texts, ["とうきょう"])
        c.setPhoneticGuide(nil, baseSize: 10.5)
        XCTAssertFalse(try xml(c.document).containsSubstring("<w:ruby>"))
        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].runs.compactMap(\.style.ruby).first?.text, "とうきょう")
    }

    func testPhoneticGuideOverEachCharacterAndItsAlignment() throws {
        let c = controller("東京")
        c.selectAll(); c.setFontSize(12)
        select(c, 0, 2)
        c.setPhoneticGuide(PhoneticGuide(texts: PhoneticGuide.texts(box: "とう きょう", base: "東京"), align: "distributeSpace", size: 6, raise: 9),
                           baseSize: 12)
        let x = try xml(c.document)
        XCTAssertEqual(x.components(separatedBy: "<w:ruby>").count - 1, 2, "a guide for each character is a ruby for each")
        XCTAssertTrue(x.containsSubstring("<w:rubyAlign w:val=\"distributeSpace\"/><w:hps w:val=\"12\"/><w:hpsRaise w:val=\"18\"/><w:hpsBaseText w:val=\"24\"/>"), x)
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0]
        XCTAssertEqual(back.runs.compactMap(\.style.ruby).map(\.text), ["とう", "きょう"])
        XCTAssertEqual(PhoneticGuide.texts(box: "とうきょう", base: "東京"), ["とうきょう"], "no space: one guide for the whole base")
        // A selection with nothing to guide, or too long a base, has no base.
        select(c, 0, 0)
        XCTAssertNotNil(c.phoneticBase, "the caret inside a guided base finds it")
        let long = controller(String(repeating: "字", count: 31))
        select(long, 0, 31)
        XCTAssertNil(long.phoneticBase, "Word's limit is 30 characters")
    }

    func testPhoneticGuideDialog() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        let c = session.controller
        c.insertText("東京"); c.selectAll()
        session.onPhoneticGuideDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "pg-text"))
        XCTAssertTrue(ui.tap(id: "pg-text")); ui.type("とうきょう"); ui.pump()
        XCTAssertTrue(ui.tap(id: "pg-align-left")); ui.pump()
        ui.press(.enter); ui.pump()
        let ruby = try XCTUnwrap(c.document.paragraphs[0].runs[0].style.ruby)
        XCTAssertEqual(ruby.text, "とうきょう")
        XCTAssertEqual(ruby.align, "left")
        XCTAssertTrue(try xml(c.document).containsSubstring("<w:rubyAlign w:val=\"left\"/>"))
        // Reopened over the guided text it shows the guide and offers to remove it.
        c.selectAll(); session.onPhoneticGuideDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "dialog-middle"))
        XCTAssertTrue(ui.tap(id: "dialog-middle")); ui.pump()
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.ruby)
        XCTAssertEqual(ui.overflowingFlexes(), 0)
        // Nothing selected: no dialog.
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 0))
        session.onPhoneticGuideDialog?(); ui.pump()
        XCTAssertFalse(ui.has(id: "pg-text"))
    }

    // MARK: Asian Layout

    private func run(_ c: RichDocumentController, _ i: Int = 0) -> CharStyle { c.document.paragraphs[0].runs[i].style }

    func testTwoLinesInOneSavesAsWCombine() throws {
        let c = controller("表題機關名稱機關代號")
        select(c, 2, 10)
        c.setEastAsianLayout { $0.combine = true }
        XCTAssertTrue(c.eastAsianLayout.combine || { select(c, 3, 3); return c.eastAsianLayout.combine }())
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:eastAsianLayout w:id=\"1\" w:combine=\"1\"/>"), x)
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0]
        XCTAssertTrue(EastAsianLayout(from: back.runs[1].style.keptXML).combine)
        XCTAssertFalse(EastAsianLayout(from: back.runs[0].style.keptXML).combine)
        // Off again: the element goes, and one undo brings it back.
        select(c, 2, 10)
        c.setEastAsianLayout { $0.combine = false }
        XCTAssertFalse(try xml(c.document).containsSubstring("w:eastAsianLayout"))
        c.undo()
        XCTAssertTrue(try xml(c.document).containsSubstring("w:combine=\"1\""))
    }

    func testHorizontalInVerticalAndFitInLine() throws {
        let c = controller("縦に12")
        select(c, 2, 4)
        c.setEastAsianLayout { $0.vertical = true }
        XCTAssertTrue(try xml(c.document).containsSubstring("<w:eastAsianLayout w:id=\"1\" w:vert=\"1\"/>"))
        select(c, 2, 4)
        c.setEastAsianLayout { $0.compress = true }
        XCTAssertTrue(try xml(c.document).containsSubstring("<w:eastAsianLayout w:id=\"1\" w:vert=\"1\" w:vertCompress=\"1\"/>"))
        // A layout the file had keeps its brackets and id.
        let d = controller("ab")
        d.selectAll()
        d.applyCharStyle { $0.keptXML = "<w:eastAsianLayout w:id=\"7\" w:combine=\"1\" w:combineBrackets=\"round\"/>" }
        d.setEastAsianLayout { $0.vertical = true }
        XCTAssertTrue(try xml(d.document).containsSubstring("<w:eastAsianLayout w:id=\"7\" w:combine=\"1\" w:combineBrackets=\"round\" w:vert=\"1\"/>"))
    }

    func testCharacterScaleSavesAsWW() throws {
        let c = controller("拡大")
        c.selectAll()
        c.setCharacterScale(150)
        XCTAssertTrue(try xml(c.document).containsSubstring("<w:w w:val=\"150\"/>"))
        c.setCharacterScale(100)
        XCTAssertFalse(try xml(c.document).containsSubstring("<w:w "))
    }

    func testFitTextDialogSavesAWFitTextInSchemaOrder() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        let c = session.controller
        c.insertText("氏名欄"); c.selectAll()
        c.applyCharStyle { $0.emphasis = "dot"; $0.bold = true }
        session.onFitTextDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "fit-width"))
        XCTAssertTrue(ui.tap(id: "fit-width"))
        for _ in 0 ..< 10 { ui.press(.backspace) }; ui.type("60"); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertEqual(c.fitTextWidth, 60)
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:fitText w:val=\"1200\" w:id=\"1000000001\"/>"), x)
        let order = ["<w:b/>", "<w:fitText ", "<w:em "].compactMap { x.rangeOfSubstring($0)?.lowerBound }
        XCTAssertEqual(order.count, 3, x)
        XCTAssertEqual(order, order.sorted(), "fitText sits between b and em, as the schema orders them: \(x)")
        // Reopened it offers Remove Fit.
        session.onFitTextDialog?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "dialog-middle")); ui.pump()
        XCTAssertNil(c.fitTextWidth)
        XCTAssertFalse(try xml(c.document).containsSubstring("w:fitText"))
    }

    func testRunPropertyXMLSetsOneElementInOrder() {
        let kept = "<w:bdr w:val=\"single\"/><w:lang w:val=\"ja-JP\"/>"
        let set = RunPropertyXML.setting(kept, "w:fitText", to: "<w:fitText w:val=\"20\" w:id=\"1\"/>")
        XCTAssertEqual(set, "<w:bdr w:val=\"single\"/><w:fitText w:val=\"20\" w:id=\"1\"/><w:lang w:val=\"ja-JP\"/>")
        XCTAssertEqual(RunPropertyXML.attribute(set, "w:fitText", "w:val"), "20")
        XCTAssertEqual(RunPropertyXML.setting(set, "w:fitText", to: nil), kept)
        XCTAssertNil(RunPropertyXML.setting("<w:fitText w:val=\"20\" w:id=\"1\"/>", "w:fitText", to: nil))
    }

    // MARK: Enclose Characters

    func testEncloseCharactersSavesAsWordsEQField() throws {
        let c = controller("第一章")
        select(c, 1, 2)
        XCTAssertEqual(c.enclosableText, "一")
        c.encloseCharacters(.circle, baseSize: 12)
        let p = c.document.paragraphs[0]
        XCTAssertEqual(p.text, "第○章")
        let ring = try XCTUnwrap(p.runs.first { $0.style.overlay != nil }).style
        XCTAssertEqual(ring.overlay, "一")
        XCTAssertEqual(ring.overlaySize, 8, "two thirds of the text's size")
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:instrText xml:space=\"preserve\"> EQ \\o\\ac(</w:instrText>"), x)
        XCTAssertTrue(x.containsSubstring("<w:instrText>○</w:instrText>"), x)
        XCTAssertTrue(x.containsSubstring("<w:instrText>,</w:instrText>"), x)
        XCTAssertTrue(x.containsSubstring("<w:sz w:val=\"16\"/><w:szCs w:val=\"16\"/></w:rPr><w:instrText>一)</w:instrText>"), x)
        XCTAssertFalse(x.containsSubstring("fldCharType=\"separate\""), "Word writes no result for it")
        // It reads back as the same enclosure.
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0]
        XCTAssertEqual(back.text, "第○章")
        let again = try XCTUnwrap(back.runs.first { $0.style.overlay != nil }).style
        XCTAssertEqual(again.overlay, "一")
        XCTAssertEqual(again.overlaySize, 8)
        // The ring selected gives its shape back, and changes to another.
        select(c, 1, 2)
        XCTAssertEqual(c.enclosure?.shape, .circle)
        c.encloseCharacters(.square, baseSize: 12)
        XCTAssertEqual(c.document.paragraphs[0].text, "第□章")
        c.encloseCharacters(nil, baseSize: 12)
        XCTAssertEqual(c.document.paragraphs[0].text, "第一章")
        XCTAssertFalse(try xml(c.document).containsSubstring("EQ "))
        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].text, "第□章", "one undo step")
        // Three characters are too many; so is nothing.
        select(c, 0, 3)
        XCTAssertNil(c.enclosableText)
    }

    func testEveryEnclosureShapeReadsBack() throws {
        for shape in EnclosureShape.allCases {
            let c = controller("a甲b")
            select(c, 1, 2)
            c.encloseCharacters(shape, baseSize: 12)
            let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0]
            XCTAssertEqual(back.text, "a\(shape.glyph)b", "\(shape)")
            XCTAssertEqual(back.runs.first { $0.style.overlay != nil }?.style.overlay, "甲", "\(shape)")
        }
        // A digit over a ring is still the circled number, as before.
        XCTAssertEqual(DocxFormat._ringedNumber("EQ \\o\\ac(○,3)"), "③")
        XCTAssertNil(DocxFormat._ringOverlay("EQ \\o\\ac(○,3)"))
        XCTAssertEqual(DocxFormat._ringOverlay("EQ \\o\\ac(□,3)"), "3")
    }

    func testEncloseCharactersDialog() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        let c = session.controller
        c.insertText("甲乙丙")
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 1))
        session.onEncloseDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "enc-diamond"))
        XCTAssertTrue(ui.tap(id: "enc-diamond")); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "◇乙丙")
        XCTAssertEqual(ui.overflowingFlexes(), 0)
    }

    // MARK: Sample document

    /// A document using every East Asian feature, made through the same controller calls the dialogs make. Written to the
    /// path in EASTASIAN_SAMPLE when that is set (for the Word-for-Windows print); otherwise only checked.
    func testSampleDocumentUsesEveryFeature() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        var lines: [String] = []
        func line(_ text: String) { c.insertText(text); lines.append(text); c.insertParagraphBreak() }
        func select(_ paragraph: Int, _ lo: Int, _ hi: Int) {
            c.selection = RichSelection(anchor: RichPosition(paragraph: paragraph, offset: lo), focus: RichPosition(paragraph: paragraph, offset: hi))
        }
        line("East Asian typography sample")                          // 0
        line("強調点 重要な言葉 重要な言葉 重要な言葉 重要な言葉")     // 1: dot, comma, circle, underDot
        line("振り仮名 東京 日本語 漢字")                              // 2: ruby: whole, per character, left, right
        line("二行合一 機關名稱機關代號 後に続く文")                    // 3: two lines in one
        line("縦中横 令和12年 令和34年")                               // 4: horizontal in vertical, and fit in line
        line("文字幅 拡大150 縮小66 通常")                             // 5: character scale
        line("文字の均等割付 氏名 住所")                               // 6: fit text
        line("囲い文字 一 二 三 四 甲乙")                              // 7: enclose characters
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 7, offset: lines[7].utf16.count))
        c.setFontFamily("MS Mincho", eastAsianFace: true)
        c.setFontSize(12)
        func emphasis(_ at: Int, _ kind: String) {
            select(1, at, at + 5)
            var f = RichDocumentController.CharFormat(c.currentCharStyle); f.emphasis = kind; c.setCharFormat(f)
        }
        emphasis(4, "dot"); emphasis(10, "comma"); emphasis(16, "circle"); emphasis(22, "underDot")
        // Phonetic guides: over 東京 as one; 日本語 one each; 漢字 left; the last also right.
        select(2, 5, 7); c.setPhoneticGuide(PhoneticGuide(texts: ["とうきょう"], align: "distributeSpace"), baseSize: 12)
        select(2, 8, 11); c.setPhoneticGuide(PhoneticGuide(texts: PhoneticGuide.texts(box: "に ほん ご", base: "日本語"), size: 6), baseSize: 12)
        select(2, 12, 14); c.setPhoneticGuide(PhoneticGuide(texts: ["かんじ"], align: "left"), baseSize: 12)
        select(3, 5, 13); c.setEastAsianLayout { $0.combine = true }
        select(4, 4, 9); c.setEastAsianLayout { $0.vertical = true }
        select(4, 10, 15); c.setEastAsianLayout { $0.vertical = true; $0.compress = true }
        select(5, 4, 9); c.setCharacterScale(150)
        select(5, 10, 14); c.setCharacterScale(66)
        select(6, 8, 10); c.setFitText(width: 60)
        // Enclose from the last, so the earlier offsets hold.
        select(7, 13, 15); c.encloseCharacters(.circle, baseSize: 12)
        select(7, 11, 12); c.encloseCharacters(.diamond, baseSize: 12)
        select(7, 9, 10); c.encloseCharacters(.triangle, baseSize: 12)
        select(7, 7, 8); c.encloseCharacters(.square, baseSize: 12)
        select(7, 5, 6); c.encloseCharacters(.circle, baseSize: 12)
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        let x = String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        for expected in ["w:em w:val=\"dot\"", "w:em w:val=\"comma\"", "w:em w:val=\"circle\"", "w:em w:val=\"underDot\"", "<w:ruby>",
                         "w:rubyAlign w:val=\"distributeSpace\"", "w:rubyAlign w:val=\"left\"", "w:combine=\"1\"", "w:vert=\"1\"",
                         "w:vertCompress=\"1\"", "<w:w w:val=\"150\"/>", "<w:w w:val=\"66\"/>", "<w:fitText w:val=\"1200\"",
                         "EQ \\o\\ac(", "<w:instrText>◇</w:instrText>", "<w:instrText>△</w:instrText>", "<w:instrText>□</w:instrText>"] {
            XCTAssertTrue(x.containsSubstring(expected), "missing \(expected)")
        }
        XCTAssertEqual(x.components(separatedBy: "<w:ruby>").count - 1, 5, "東京, に ほん ご, かんじ")
        if let path = ProcessInfo.processInfo.environment["EASTASIAN_SAMPLE"], !path.isEmpty {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }
}
