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
}
