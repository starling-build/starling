// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge
import XCTest
@testable import OfficeApp
@testable import OfficeText

/// W-ST-2: character styles made, applied, changed and deleted from the
/// Styles pane, and saved as Word writes them.
final class CharacterStyleTests: XCTestCase {
    /// "hello world" / "second", with "hello" bold and red and selected.
    private func controller() -> RichDocumentController {
        let c = RichDocumentController(document: RichDocument(paragraphs: []))
        c.insertText("hello world"); c.insertParagraphBreak(); c.insertText("second")
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        c.moveTo(RichPosition(paragraph: 0, offset: 5), extend: true)
        c.toggleBold(); c.setTextColor(Color(0xFFC00000))
        return c
    }

    private func select(_ c: RichDocumentController, _ p: Int, _ a: Int, _ b: Int) {
        c.moveTo(RichPosition(paragraph: p, offset: a), extend: false)
        c.moveTo(RichPosition(paragraph: p, offset: b), extend: true)
    }

    private func run(_ c: RichDocumentController, _ p: Int, _ text: String) -> CharStyle? {
        style(c.document, p, text)
    }

    /// The style of the run where `text` starts in paragraph `p`.
    private func style(_ d: RichDocument, _ p: Int, _ text: String) -> CharStyle? {
        let para = d.paragraphs[p]
        guard let r = para.text.rangeOfSubstring(text) else { return nil }
        var at = para.text.distance(from: para.text.startIndex, to: r.lowerBound)
        for run in para.runs {
            if at < run.length { return run.style }
            at -= run.length
        }
        return nil
    }

    func testCreateAppliesAndUndoesInOneStep() {
        let c = controller()
        XCTAssertEqual(c.createCharacterStyleFromSelection(name: "Loud"), "Loud")
        XCTAssertEqual(c.document.characterStyles.first?.look.bold, true)
        XCTAssertEqual(c.document.characterStyles.first?.look.color, Color(0xFFC00000))
        XCTAssertEqual(c.currentCharacterStyleId, "Loud")
        c.undo()
        XCTAssertTrue(c.document.characterStyles.isEmpty)
        XCTAssertNil(run(c, 0, "hello")?.styleId)
        XCTAssertEqual(run(c, 0, "hello")?.bold, true)
    }

    func testNamesAreUniqueAcrossStyleKinds() {
        let c = controller()
        XCTAssertNil(c.createCharacterStyleFromSelection(name: "heading 1"))
        XCTAssertNil(c.createCharacterStyleFromSelection(name: "   "))
        XCTAssertEqual(c.createCharacterStyleFromSelection(name: "Loud"), "Loud")
        XCTAssertNil(c.createCharacterStyleFromSelection(name: "loud"))
        XCTAssertNil(c.createStyleFromSelection(name: "LOUD"))
    }

    func testApplyThenRemoveKeepsOwnFormatting() {
        let c = controller()
        c.createCharacterStyleFromSelection(name: "Loud")
        select(c, 1, 0, 6)
        c.toggleItalic()
        c.applyCharacterStyle("Loud")
        let s = run(c, 1, "second")
        XCTAssertEqual(s?.styleId, "Loud")
        XCTAssertEqual(s?.bold, true)
        XCTAssertEqual(s?.italic, true)
        c.applyCharacterStyle(nil)
        let t = run(c, 1, "second")
        XCTAssertNil(t?.styleId)
        XCTAssertEqual(t?.bold, false)
        XCTAssertNil(t?.color)
        XCTAssertEqual(t?.italic, true)
    }

    func testModifyMovesEveryRunAndUndoes() {
        let c = controller()
        c.createCharacterStyleFromSelection(name: "Loud")
        select(c, 1, 0, 6); c.applyCharacterStyle("Loud")
        select(c, 0, 0, 2); c.toggleBold()          // "he" bold off by hand
        var st = c.document.characterStyles[0]
        st.look.color = Color(0xFF0070C0); st.look.italic = true
        c.setCharacterStyle(st)
        for (p, text) in [(0, "hello"), (1, "second")] {
            XCTAssertEqual(run(c, p, text)?.color, Color(0xFF0070C0), text)
            XCTAssertEqual(run(c, p, text)?.italic, true, text)
        }
        XCTAssertEqual(run(c, 0, "he")?.bold, false, "a property set by hand stays")
        XCTAssertEqual(run(c, 0, "llo")?.bold, true)
        c.undo()
        XCTAssertEqual(c.document.characterStyles[0].look.color, Color(0xFFC00000))
        XCTAssertEqual(run(c, 1, "second")?.color, Color(0xFFC00000))
        XCTAssertEqual(run(c, 1, "second")?.italic, false)
    }

    func testDeleteTakesTheLookOffAndUndoes() {
        let c = controller()
        c.createCharacterStyleFromSelection(name: "Loud")
        c.deleteCharacterStyle("Loud")
        XCTAssertTrue(c.document.characterStyles.isEmpty)
        XCTAssertNil(run(c, 0, "hello")?.styleId)
        XCTAssertEqual(run(c, 0, "hello")?.bold, false)
        c.undo()
        XCTAssertEqual(c.document.characterStyles.count, 1)
        XCTAssertEqual(run(c, 0, "hello")?.styleId, "Loud")
        XCTAssertEqual(run(c, 0, "hello")?.bold, true)
    }

    private func part(_ data: Data, _ name: String) throws -> String {
        String(decoding: try Zip.read(data).first { $0.name == name }!.data, as: UTF8.self)
    }

    func testSavedAsWordWritesIt() throws {
        let c = controller()
        c.createCharacterStyleFromSelection(name: "Loud")
        select(c, 1, 0, 6); c.applyCharacterStyle("Loud")
        let out = try DocxFormat.write(c.document, pageSetup: .letter)
        let styles = XNode.parse(Data(try part(out, "word/styles.xml").utf8))!
        let all = styles.children.filter { $0.name == "w:style" }
        let loud = try XCTUnwrap(all.first { $0["w:styleId"] == "Loud" })
        XCTAssertEqual(loud["w:type"], "character")
        XCTAssertEqual(loud["w:customStyle"], "1")
        XCTAssertEqual(loud.children.first { $0.name == "w:basedOn" }?["w:val"], "DefaultParagraphFont")
        XCTAssertNotNil(all.first { $0["w:styleId"] == "DefaultParagraphFont" && $0["w:type"] == "character" })
        let rPr = try XCTUnwrap(loud.children.first { $0.name == "w:rPr" })
        XCTAssertNotNil(rPr.children.first { $0.name == "w:b" })
        XCTAssertEqual(rPr.children.first { $0.name == "w:color" }?["w:val"], "C00000")
        // The runs name the style and leave its look to it.
        let body = try part(out, "word/document.xml")
        XCTAssertEqual(body.components(separatedBy: "<w:rStyle w:val=\"Loud\"/>").count - 1, 2)
        XCTAssertNil(body.rangeOfSubstring("C00000"))
        XCTAssertNil(body.rangeOfSubstring("<w:b/>"))
        // Read back: same look, same style, one entry.
        let back = try DocxFormat.read(out).document
        XCTAssertEqual(back.characterStyles.filter { $0.name == "Loud" }.count, 1)
        let r = style(back, 1, "second")
        XCTAssertEqual(r?.styleId, "Loud")
        XCTAssertEqual(r?.bold, true)
        XCTAssertEqual(r?.color, Color(0xFFC00000))
    }

    func testModifiedFileStyleReplacesOnlyItsRunProperties() throws {
        let c = controller()
        c.createCharacterStyleFromSelection(name: "Loud")
        let doc = try DocxFormat.read(DocxFormat.write(c.document, pageSetup: .letter)).document
        let d = RichDocumentController(document: doc)
        var st = try XCTUnwrap(d.document.characterStyles.first)
        XCTAssertTrue(st.fromFile)
        st.look.bold = false; st.look.fontSize = 20
        d.setCharacterStyle(st)
        let out = try DocxFormat.write(d.document, pageSetup: .letter)
        let styles = XNode.parse(Data(try part(out, "word/styles.xml").utf8))!
        let loud = try XCTUnwrap(styles.children.first { $0.name == "w:style" && $0["w:styleId"] == "Loud" })
        XCTAssertEqual(loud.children.first { $0.name == "w:name" }?["w:val"], "Loud")
        let rPr = try XCTUnwrap(loud.children.first { $0.name == "w:rPr" })
        XCTAssertNil(rPr.children.first { $0.name == "w:b" })
        XCTAssertEqual(rPr.children.first { $0.name == "w:sz" }?["w:val"], "40")
        let back = try DocxFormat.read(out).document
        let r = style(back, 0, "hello")
        XCTAssertEqual(r?.fontSize, 20)
        XCTAssertEqual(r?.bold, false)
    }

    // MARK: the pane and the New Style dialog

    private func shell() -> (WidgetTester, OfficeSession) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1280, 800))
        let session = ui.state(OfficeShellState.self)!.session
        let c = session.controller
        c.insertText("hello world")
        select(c, 0, 0, 5)
        c.toggleBold()
        return (ui, session)
    }

    func testPaneListsAppliesAndDeletes() {
        let (ui, session) = shell()
        let c = session.controller
        c.createCharacterStyleFromSelection(name: "Loud")
        session.onToggleStyles?(); ui.pump()
        XCTAssertTrue(ui.has(id: "sp-char-Loud"))
        XCTAssertTrue(ui.has(id: "sp-new"))
        select(c, 0, 6, 11); ui.pump()
        XCTAssertTrue(ui.tap(id: "sp-char-Loud")); ui.pump()
        XCTAssertEqual(c.currentCharacterStyleId, "Loud")
        XCTAssertEqual(run(c, 0, "world")?.bold, true)
        XCTAssertTrue(ui.tap(id: "sp-delete-Loud")); ui.pump()
        XCTAssertFalse(ui.has(id: "sp-char-Loud"))
        XCTAssertEqual(run(c, 0, "hello")?.bold, false)
    }

    func testModifyStripEditsTheStyle() {
        let (ui, session) = shell()
        let c = session.controller
        c.createCharacterStyleFromSelection(name: "Loud")
        c.moveTo(RichPosition(paragraph: 0, offset: 2), extend: false)
        session.onToggleStyles?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "sp-modify-Loud")); ui.pump()
        XCTAssertTrue(ui.has(id: "ms-italic"))
        XCTAssertTrue(ui.tap(id: "ms-italic")); ui.pump()
        XCTAssertEqual(c.document.characterStyles.first { $0.id == "Loud" }?.look.italic, true)
        XCTAssertEqual(run(c, 0, "hello")?.italic, true)
        XCTAssertTrue(ui.tap(id: "ms-bold")); ui.pump()
        XCTAssertEqual(c.document.characterStyles.first { $0.id == "Loud" }?.look.bold, false)
        c.undo()
        XCTAssertEqual(c.document.characterStyles.first { $0.id == "Loud" }?.look.italic, false)
        XCTAssertEqual(c.document.characterStyles.first { $0.id == "Loud" }?.look.bold, true)
    }

    func testNewStyleDialogMakesACharacterStyle() {
        let (ui, session) = shell()
        let c = session.controller
        session.onNewStyleDialog?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "ns-type")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Character")); ui.pump()
        XCTAssertTrue(ui.tap(id: "ns-name"))
        ui.type("Loud"); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertFalse(ui.has(id: "ns-name"))
        XCTAssertNil(c.document.styles["Loud"])
        XCTAssertTrue(c.document.characterStyles.contains { $0.id == "Loud" })
        XCTAssertEqual(c.document.characterStyles.first { $0.id == "Loud" }?.look.bold, true)
        XCTAssertEqual(c.currentCharacterStyleId, "Loud")
    }

    /// The Mac script's points (test/scripts/writer-charstyles.txt), at its
    /// 1440x932 window; CS_MARKS=<file> writes them.
    func testScriptPoints() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1440, 932))
        defer { ui.dispose() }
        ui.pump()
        let session = ui.state(OfficeShellState.self)!.session
        let c = session.controller
        var out = ""
        func record(_ head: String, _ ids: [String], texts: [String] = []) {
            out += "# \(head)\n"
            for id in ids { out += "\(id) " + (ui.centre(id: id).map { "\(Int($0.dx)),\(Int($0.dy))" } ?? "-") + "\n" }
            for t in texts { out += "\"\(t)\" " + (ui.centre(ofText: t).map { "\(Int($0.dx)),\(Int($0.dy))" } ?? "-") + "\n" }
        }
        ui.type("Loud"); ui.press(.enter); ui.type("quiet words"); ui.pump()
        select(c, 0, 0, 4); c.toggleBold(); ui.pump()
        session.onToggleStyles?(); ui.pump()
        record("pane open", ["sp-new"])
        XCTAssertTrue(ui.tap(id: "sp-new")); ui.pump()
        record("New Style dialog", ["ns-name", "ns-type"])
        XCTAssertTrue(ui.tap(id: "ns-type")); ui.pump()
        record("type list open", [], texts: ["Character"])
        XCTAssertTrue(ui.tap(text: "Character")); ui.pump()
        XCTAssertTrue(ui.tap(id: "ns-name")); ui.type("Loud"); ui.press(.enter); ui.pump()
        XCTAssertEqual(c.currentCharacterStyleId, "Loud")
        record("style made", ["sp-char-Loud", "sp-modify-Loud", "sp-delete-Loud"])
        select(c, 1, 0, 11); ui.pump()
        XCTAssertTrue(ui.tap(id: "sp-char-Loud")); ui.pump()
        XCTAssertEqual(c.currentCharacterStyleId, "Loud")
        XCTAssertTrue(ui.tap(id: "sp-modify-Loud")); ui.pump()
        record("modify strip", ["ms-italic", "ms-underline", "ms-bold"], texts: ["Done"])
        XCTAssertTrue(ui.tap(id: "ms-italic")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Done")); ui.pump()
        XCTAssertEqual(c.document.characterStyles.first { $0.id == "Loud" }?.look.italic, true)
        record("after modify", ["sp-char-Loud", "sp-delete-Loud"])
        if let path = ProcessInfo.processInfo.environment["CS_MARKS"] { try out.write(toFile: path, atomically: true, encoding: .utf8) }
    }
}
