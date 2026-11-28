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
}
