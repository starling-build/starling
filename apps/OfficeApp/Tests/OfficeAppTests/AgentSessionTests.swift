import XCTest
import Foundation
import OfficeText
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The agent session (W-AGENT-1, docs/plans/writer-agent-api.md): each test sends JSON lines through `handle` and
/// checks the model, not the reply text.
final class AgentSessionTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Send one request, the reply as an object.
    @discardableResult
    func send(_ s: AgentSession, _ request: [String: Any]) -> [String: Any] {
        let line = String(data: try! JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]), encoding: .utf8)!
        let reply = s.handle(line)
        XCTAssertFalse(reply.contains("\n"), "one line per reply")
        return (try? JSONSerialization.jsonObject(with: reply.data(using: .utf8)!)) as? [String: Any] ?? [:]
    }

    func ok(_ reply: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(reply["ok"] as? Bool, true, "\(reply)", file: file, line: line)
    }

    func fails(_ reply: [String: Any], _ fragment: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(reply["ok"] as? Bool, false, file: file, line: line)
        XCTAssertTrue((reply["error"] as? String ?? "").contains(fragment), "\(reply)", file: file, line: line)
    }

    // MARK: protocol

    func testABadLineAnUnknownOpAndAMissingFieldAreErrorsAndTheSessionGoesOn() {
        let s = AgentSession()
        let bad = s.handle("{not json")
        XCTAssertTrue(bad.hasPrefix("{\"id\":null,\"ok\":false"), bad)
        fails(send(s, ["id": 2, "op": "frobnicate"]), "unknown op")
        fails(send(s, ["id": 3]), "missing \"op\"")
        fails(send(s, ["id": 4, "op": "open"]), "missing \"path\"")
        let r = send(s, ["id": 5, "op": "info"])
        ok(r)
        XCTAssertEqual(r["id"] as? Int, 5, "the reply carries the request's id")
    }

    func testTheReplyPutsIdAndOkFirst() {
        let s = AgentSession()
        XCTAssertTrue(s.handle("{\"id\":\"a\",\"op\":\"info\"}").hasPrefix("{\"id\":\"a\",\"ok\":true,"))
    }

    func testHelpListsEveryOp() {
        for op in AgentSession.ops { XCTAssertTrue(AgentSession.help.contains("  \(op.name)(")) }
        XCTAssertEqual(Set(AgentSession.ops.map(\.name)).count, AgentSession.ops.count, "names are unique")
    }

    /// `--agent --ops-json`, which build/office-mcp.py makes its MCP tools from, is the same table in the same order.
    func testOpsJSONIsTheOpTable() throws {
        let table = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(AgentSession.opsJSON.utf8)) as? [[String: Any]])
        XCTAssertEqual(table.compactMap { $0["name"] as? String }, AgentSession.ops.map(\.name))
        XCTAssertEqual(table.compactMap { $0["args"] as? String }, AgentSession.ops.map(\.args))
        XCTAssertEqual(table.compactMap { $0["edits"] as? Bool }, AgentSession.ops.map(\.edits))
        let text = try XCTUnwrap(table.first { $0["name"] as? String == "text" })
        XCTAssertEqual(text["edits"] as? Bool, true)
    }

    // MARK: open, info, save

    func testANewSessionIsABlankWriterDocumentWithIdsAndTheAppsStyles() {
        let s = AgentSession()
        XCTAssertTrue(s.controller.document.paragraphIDsAreUnique)
        let r = send(s, ["id": 1, "op": "info"])
        ok(r)
        XCTAssertEqual(r["pageCount"] as? Int, 1)
        XCTAssertEqual(r["paragraphs"] as? Int, s.controller.document.paragraphs.count)
        let styles = (r["styles"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        for id in ["Normal", "Heading1", "Title", "Caption"] { XCTAssertTrue(styles.contains(id), id) }
        XCTAssertEqual((r["pageSetup"] as? [String: Any])?["width"] as? Double, 612)
    }

    func testSaveThenOpenGivesTheSameTextAndPageSetup() throws {
        var doc = WordDesign.blank(defaultLine: nil)
        doc.paragraphs = [RichParagraph(text: "First"), RichParagraph(text: "Second")]
        var a4 = PageSetup.a4
        a4.marginLeft = 50
        let s = AgentSession(document: doc, pageSetup: a4)
        let docx = dir.appendingPathComponent("out.docx").path
        let pdf = dir.appendingPathComponent("out.pdf").path
        ok(send(s, ["id": 1, "op": "save", "path": docx, "pdf": pdf]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: docx))
        let head = try Data(contentsOf: URL(fileURLWithPath: pdf)).prefix(5)
        XCTAssertEqual(String(decoding: head, as: UTF8.self), "%PDF-")

        let t = AgentSession()
        let r = send(t, ["id": 1, "op": "open", "path": docx])
        ok(r)
        XCTAssertEqual(t.controller.document.paragraphs.map(\.text), ["First", "Second"])
        XCTAssertEqual(t.pageSetup.marginLeft, 50, accuracy: 0.1)
        XCTAssertEqual(t.pageSetup.height, a4.height, accuracy: 0.1)
        XCTAssertTrue(t.controller.document.paragraphIDsAreUnique)
        // save with no path writes back to the opened file
        ok(send(t, ["id": 2, "op": "save"]))
    }

    func testOpeningAMissingFileIsAnErrorAndKeepsTheDocument() {
        let s = AgentSession()
        let before = s.controller.document.paragraphs.count
        fails(send(s, ["id": 1, "op": "open", "path": dir.appendingPathComponent("nope.docx").path]), "cannot open")
        XCTAssertEqual(s.controller.document.paragraphs.count, before)
        fails(send(s, ["id": 2, "op": "save"]), "needs a path")
    }

    // MARK: addressing (task 4)

    private func session(_ texts: [String]) -> AgentSession {
        var doc = WordDesign.blank(defaultLine: nil)
        doc.paragraphs = texts.map { RichParagraph(text: $0) }
        return AgentSession(document: doc)
    }

    private func documentXML(_ s: AgentSession, _ name: String = "word/document.xml") throws -> String {
        let parts = try Zip.read(try DocxFormat.write(s.controller.document, pageSetup: .letter))
        return parts.first { $0.name == name }.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
    }

    func testLinkToAnAddressAndToABookmark() throws {
        let s = session(["Intro", "See the site"])
        ok(send(s, ["id": 1, "op": "bookmark", "from": ["para": id(s, 0), "offset": 0], "to": ["para": id(s, 0), "end": true], "name": "Intro"]))
        ok(send(s, ["id": 2, "op": "link", "from": ["para": id(s, 1), "offset": 8], "to": ["para": id(s, 1), "end": true],
                    "address": "https://example.com/"]))
        ok(send(s, ["id": 3, "op": "link", "at": "end", "address": "#Intro", "text": "back to the intro"]))
        fails(send(s, ["id": 4, "op": "link", "address": "#nope"]), "no bookmark")
        fails(send(s, ["id": 5, "op": "link", "address": ""]), "address")
        let xml = try documentXML(s)
        XCTAssertTrue(xml.containsSubstring("w:anchor=\"Intro\""), "the bookmark link")
        XCTAssertTrue(xml.containsSubstring("back to the intro"))
        XCTAssertTrue(try documentXML(s, "word/_rels/document.xml.rels").containsSubstring("https://example.com/"), "the address link")
    }

    func testHeaderFooterDifferentFirstPage() throws {
        let s = session(["Cover", "Body"])
        ok(send(s, ["id": 1, "op": "headerFooter", "footer": "Page {PAGE} of {NUMPAGES}", "firstPage": true]))
        XCTAssertTrue(try documentXML(s).containsSubstring("<w:titlePg/>"), "Different First Page")
        ok(send(s, ["id": 2, "op": "headerFooter", "firstPage": false]))
        XCTAssertFalse(try documentXML(s).containsSubstring("<w:titlePg/>"))
        fails(send(s, ["id": 3, "op": "headerFooter"]), "firstPage")
    }

    func testTableColumnWidthsInPoints() throws {
        let s = session(["Before"])
        ok(send(s, ["id": 1, "op": "table", "at": "end", "rows": 1, "columns": 2, "cells": [["a", "b"]], "widths": [72, 144]]))
        let xml = try documentXML(s)
        XCTAssertTrue(xml.containsSubstring("<w:gridCol w:w=\"1440\"/><w:gridCol w:w=\"2880\"/>"), "Layout > Width, in twips")
    }

    private func id(_ s: AgentSession, _ i: Int) -> String { AgentSession.idString(s.controller.document.paragraphs[i].id) }

    func testAParagraphIdAndOffsetPlaceTheCursorAndEveryReplySaysWhere() {
        let s = session(["Alpha", "Bravo", "Charlie"])
        let bravo = id(s, 1)
        XCTAssertEqual(bravo.count, 8)
        let r = send(s, ["id": 1, "op": "select", "at": ["para": bravo, "offset": 2]])
        ok(r)
        XCTAssertEqual(s.controller.selection.focus, RichPosition(paragraph: 1, offset: 2))
        XCTAssertEqual((r["cursor"] as? [String: Any])?["para"] as? String, bravo)
        XCTAssertEqual((r["cursor"] as? [String: Any])?["offset"] as? Int, 2)
        // "p:" prefix, "end", and info's cursor
        ok(send(s, ["id": 2, "op": "select", "at": ["para": "p:" + bravo, "end": true]]))
        XCTAssertEqual(s.controller.selection.focus, RichPosition(paragraph: 1, offset: 5))
        ok(send(s, ["id": 3, "op": "select", "at": "end"]))
        XCTAssertEqual(s.controller.selection.focus, RichPosition(paragraph: 2, offset: 7))
        let i = send(s, ["id": 4, "op": "info", "at": "start"])
        XCTAssertEqual((i["cursor"] as? [String: Any])?["para"] as? String, id(s, 0))
    }

    func testARangeSelectsAcrossParagraphs() {
        let s = session(["Alpha", "Bravo", "Charlie"])
        let r = send(s, ["id": 1, "op": "select", "from": ["para": id(s, 0), "offset": 3], "to": ["para": id(s, 2), "offset": 2]])
        ok(r)
        XCTAssertEqual(r["text"] as? String, "ha\nBravo\nCh")
        XCTAssertNotNil((r["cursor"] as? [String: Any])?["anchor"])
        fails(send(s, ["id": 3, "op": "select", "at": "start", "to": "end"]), "not both")
    }

    func testAnIdStillNamesItsParagraphAfterAnInsertAbove() {
        let s = session(["Alpha", "Bravo"])
        let bravo = id(s, 1)
        s.controller.moveTo(.start, extend: false)
        s.controller.insertParagraphBreak()  // a new paragraph above: Bravo is index 2 now
        ok(send(s, ["id": 1, "op": "select", "at": ["para": bravo, "offset": 1]]))
        XCTAssertEqual(s.controller.selection.focus.paragraph, 2)
        XCTAssertEqual(s.controller.document.paragraphs[2].text, "Bravo")
    }

    func testASplitParagraphKeepsItsIdForTheHeadAndTheReplyNamesTheNewOne() {
        let s = session(["AlphaBravo"])
        let head = id(s, 0)
        ok(send(s, ["id": 1, "op": "select", "at": ["para": head, "offset": 5]]))
        let before = Set(s.controller.document.paragraphs.map(\.id))
        s.controller.insertParagraphBreak()
        XCTAssertEqual(id(s, 0), head, "the head keeps its id")
        let tail = s.controller.document.paragraphs[1].id
        XCTAssertFalse(before.contains(tail), "the tail gets a fresh id")
        XCTAssertTrue(s.controller.document.paragraphIDsAreUnique)
    }

    func testADeletedOrUnknownIdIsAnErrorAndNeverFallsBackToTheCursor() {
        let s = session(["Alpha", "Bravo"])
        let bravo = id(s, 1)
        ok(send(s, ["id": 1, "op": "select", "at": ["para": id(s, 0), "offset": 1]]))
        // join Bravo into Alpha: Bravo's id is gone
        s.controller.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false)
        s.controller.deleteBackward()
        XCTAssertEqual(s.controller.document.paragraphs.map(\.text), ["AlphaBravo"])
        let cursor = s.controller.selection
        fails(send(s, ["id": 2, "op": "select", "at": ["para": bravo]]), "no paragraph")
        XCTAssertEqual(s.controller.selection, cursor, "a failed place leaves the cursor alone")
        fails(send(s, ["id": 3, "op": "select", "at": ["para": "zz"]]), "not a paragraph id")
        fails(send(s, ["id": 4, "op": "select", "at": ["para": id(s, 0), "offset": 99]]), "outside paragraph")
        fails(send(s, ["id": 5, "op": "select", "at": "middle"]), "unknown place")
        fails(send(s, ["id": 6, "op": "select", "at": ["word": "x"]]), "needs \"para\"")
    }

    func testABookmarkAndAHeadingAreAddresses() {
        let s = session(["Intro", "Body text", "Methods", "More"])
        s.controller.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        s.controller.setNamedStyle(RichNamedStyle.headingId(1))
        s.controller.moveTo(RichPosition(paragraph: 2, offset: 0), extend: false)
        s.controller.setNamedStyle(RichNamedStyle.headingId(2))
        s.controller.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false)
        s.controller.moveTo(RichPosition(paragraph: 1, offset: 4), extend: true)
        XCTAssertTrue(s.controller.addBookmark("mark"))

        ok(send(s, ["id": 1, "op": "select", "at": ["heading": "Methods"]]))
        XCTAssertEqual(s.controller.selection.focus, RichPosition(paragraph: 2, offset: 0))
        ok(send(s, ["id": 2, "op": "select", "at": ["heading": "Intro", "end": true]]))
        XCTAssertEqual(s.controller.selection.focus, RichPosition(paragraph: 0, offset: 5))
        let r = send(s, ["id": 3, "op": "select", "from": ["bookmark": "mark"], "to": ["bookmark": "mark", "end": true]])
        ok(r)
        XCTAssertEqual(r["text"] as? String, "Body")
        fails(send(s, ["id": 4, "op": "select", "at": ["heading": "Nope"]]), "no heading")
        fails(send(s, ["id": 5, "op": "select", "at": ["bookmark": "nope"]]), "no bookmark")
    }

    func testTwoHeadingsWithTheSameTextMustBeAddressedById() {
        let s = session(["Notes", "x", "Notes"])
        for i in [0, 2] {
            s.controller.moveTo(RichPosition(paragraph: i, offset: 0), extend: false)
            s.controller.setNamedStyle(RichNamedStyle.headingId(1))
        }
        fails(send(s, ["id": 1, "op": "select", "at": ["heading": "Notes"]]), "2 headings")
    }

    // MARK: writing (task 5)

    private func texts(_ s: AgentSession) -> [String] { s.controller.document.paragraphs.map(\.text) }
    private func styleId(_ s: AgentSession, _ i: Int) -> String {
        s.controller.document.styles.id(of: s.controller.document.paragraphs[i].style)
    }

    func testTextWritesParagraphsWithAStyleAndNamesThem() {
        let s = AgentSession()
        let r = send(s, ["id": 1, "op": "text", "text": "Starling Office", "style": "Title"])
        ok(r)
        XCTAssertEqual(texts(s), ["Starling Office"], "the first text fills the blank document's empty paragraph")
        XCTAssertEqual(styleId(s, 0), "Title")
        XCTAssertEqual(r["para"] as? String, id(s, 0))
        let h = send(s, ["id": 2, "op": "text", "text": "Introduction", "style": "Heading 1", "newParagraph": true])
        ok(h)
        let b = send(s, ["id": 3, "op": "text", "text": "One\nTwo", "style": "Normal", "newParagraph": true])
        ok(b)
        XCTAssertEqual(texts(s), ["Starling Office", "Introduction", "One", "Two"])
        XCTAssertEqual(styleId(s, 1), "Heading1", "a style by its name")
        XCTAssertEqual(styleId(s, 2), "Normal")
        XCTAssertEqual(b["paras"] as? [String], [id(s, 2), id(s, 3)])
        XCTAssertEqual(b["made"] as? [String], [id(s, 2), id(s, 3)])
        XCTAssertTrue(s.controller.document.paragraphIDsAreUnique)
        fails(send(s, ["id": 4, "op": "text", "text": "x", "style": "Nope"]), "no paragraph style")
        XCTAssertEqual(texts(s).count, 4, "a bad style writes nothing")
    }

    func testTextAtAPlaceInsertsThere() {
        let s = session(["Hello world"])
        ok(send(s, ["id": 1, "op": "text", "text": "big ", "at": ["para": id(s, 0), "offset": 6]]))
        XCTAssertEqual(texts(s), ["Hello big world"])
    }

    func testStyleFormatAndParagraphChangeTheSelection() {
        let s = session(["Heading here", "Body words"])
        ok(send(s, ["id": 1, "op": "style", "at": ["para": id(s, 0)], "style": "Heading2"]))
        XCTAssertEqual(styleId(s, 0), "Heading2")
        ok(send(s, ["id": 2, "op": "format", "from": ["para": id(s, 1)], "to": ["para": id(s, 1), "offset": 4],
                    "bold": true, "size": 14, "color": "C00000", "font": "Arial"]))
        let p = s.controller.document.paragraphs[1]
        let st = p.style(at: 1)
        XCTAssertTrue(st.bold)
        XCTAssertEqual(st.fontSize, 14)
        XCTAssertEqual(st.fontFamily, "Arial")
        XCTAssertEqual(st.color, Color(0xFFC00000))
        XCTAssertFalse(p.style(at: 6).bold, "only the selection")
        ok(send(s, ["id": 3, "op": "paragraph", "at": ["para": id(s, 1)], "align": "center", "spaceAfter": 12, "lineSpacing": 1.5]))
        let ps = s.controller.document.paragraphs[1].style
        XCTAssertEqual(ps.alignment, .center)
        XCTAssertEqual(ps.spaceAfter, 12)
        XCTAssertEqual(ps.lineSpacing, 1.5)
        fails(send(s, ["id": 4, "op": "format", "bold": "yes"]), "true or false")
        fails(send(s, ["id": 5, "op": "format", "color": "red"]), "RRGGBB")
        fails(send(s, ["id": 6, "op": "paragraph", "align": "middle"]), "align is")
        fails(send(s, ["id": 7, "op": "format"]), "format needs")
    }

    func testListAndPageBreak() {
        let s = session(["a", "b", "c"])
        ok(send(s, ["id": 1, "op": "list", "from": ["para": id(s, 0)], "to": ["para": id(s, 1)], "kind": "bullet"]))
        XCTAssertEqual(s.controller.document.paragraphs.map(\.style.list), [.bullet, .bullet, nil])
        ok(send(s, ["id": 2, "op": "list", "at": ["para": id(s, 1)], "kind": "bullet", "level": 1]))
        XCTAssertEqual(s.controller.document.paragraphs[1].style.list, .bullet, "asking again keeps it on")
        XCTAssertEqual(s.controller.document.paragraphs[1].style.listLevel, 1)
        ok(send(s, ["id": 3, "op": "list", "at": ["para": id(s, 0)], "kind": "none"]))
        XCTAssertNil(s.controller.document.paragraphs[0].style.list)
        let r = send(s, ["id": 4, "op": "pageBreak", "at": ["para": id(s, 2)]])
        ok(r)
        XCTAssertEqual(send(s, ["id": 5, "op": "info"])["pageCount"] as? Int, 2)
        fails(send(s, ["id": 6, "op": "list", "kind": "dots"]), "kind is")
    }

    func testEachOpIsOneUndoStepAndRedoBringsItBack() {
        let s = AgentSession()
        ok(send(s, ["id": 1, "op": "text", "text": "One"]))
        ok(send(s, ["id": 2, "op": "text", "text": " two"]))
        XCTAssertEqual(texts(s), ["One two"])
        ok(send(s, ["id": 3, "op": "undo"]))
        XCTAssertEqual(texts(s), ["One"], "two typing ops are two steps")
        ok(send(s, ["id": 4, "op": "redo"]))
        XCTAssertEqual(texts(s), ["One two"])
        ok(send(s, ["id": 5, "op": "undo"]))
        ok(send(s, ["id": 6, "op": "undo"]))
        XCTAssertEqual(texts(s), [""])
        fails(send(s, ["id": 7, "op": "undo"]), "nothing to undo")
    }

    func testABatchIsOneUndoStepAndAFailureKeepsNothing() {
        let s = AgentSession()
        let r = send(s, ["id": 1, "op": "batch", "ops": [
            ["id": "a", "op": "text", "text": "Report", "style": "Title"],
            ["op": "text", "text": "Summary", "style": "Heading1", "newParagraph": true],
            ["op": "format", "at": "start", "from": "start", "to": ["heading": "Summary", "end": true]],
        ]])
        fails(r, "not both")
        XCTAssertEqual(texts(s), [""], "the failed batch left nothing")
        let ok2 = send(s, ["id": 2, "op": "batch", "ops": [
            ["id": "a", "op": "text", "text": "Report", "style": "Title"],
            ["op": "text", "text": "Summary", "style": "Heading1", "newParagraph": true],
            ["op": "format", "from": "start", "to": ["heading": "Summary", "end": true], "bold": true],
        ]])
        ok(ok2)
        XCTAssertEqual(texts(s), ["Report", "Summary"])
        XCTAssertEqual((ok2["results"] as? [[String: Any]])?.first?["id"] as? String, "a")
        XCTAssertTrue(s.controller.document.paragraphs[1].style(at: 0).bold)
        ok(send(s, ["id": 3, "op": "undo"]))
        XCTAssertEqual(texts(s), [""], "the whole batch is one undo step")
        fails(send(s, ["id": 4, "op": "batch", "ops": [["op": "undo"]]]), "cannot run inside")
    }

    // MARK: reading back (task 6)

    func testOutlineListsHeadingsWithIdsAndPages() {
        let s = AgentSession()
        ok(send(s, ["id": 1, "op": "batch", "ops": [
            ["op": "text", "text": "Intro", "style": "Heading1"],
            ["op": "text", "text": "Body", "newParagraph": true, "style": "Normal"],
            ["op": "pageBreak"],
            ["op": "text", "text": "Details", "style": "Heading2"],
        ]]))
        let r = send(s, ["id": 2, "op": "outline"])
        ok(r)
        let h = r["headings"] as? [[String: Any]] ?? []
        XCTAssertEqual(h.map { $0["text"] as? String }, ["Intro", "Details"])
        XCTAssertEqual(h.map { $0["level"] as? Int }, [1, 2])
        XCTAssertEqual(h.map { $0["page"] as? Int }, [1, 2])
        XCTAssertEqual(h.first?["para"] as? String, id(s, 0))
    }

    func testDumpGivesEachParagraphsIdStyleTextAndList() {
        let s = session(["Title text", String(repeating: "x", count: 100), "item"])
        ok(send(s, ["id": 1, "op": "style", "at": ["para": id(s, 0)], "style": "Title"]))
        ok(send(s, ["id": 2, "op": "list", "at": ["para": id(s, 2)], "kind": "numbered"]))
        let r = send(s, ["id": 3, "op": "dump"])
        ok(r)
        let p = r["paragraphs"] as? [[String: Any]] ?? []
        XCTAssertEqual(p.count, 3)
        XCTAssertEqual(p[0]["para"] as? String, id(s, 0))
        XCTAssertEqual(p[0]["style"] as? String, "Title")
        XCTAssertEqual((p[1]["text"] as? String)?.count, 81, "80 characters and an ellipsis")
        XCTAssertEqual((p[2]["list"] as? [String: Any])?["kind"] as? String, "numbered")
        let full = send(s, ["id": 4, "op": "dump", "full": true])
        XCTAssertEqual(((full["paragraphs"] as? [[String: Any]])?[1]["text"] as? String)?.count, 100)
        let one = send(s, ["id": 5, "op": "dump", "from": ["para": id(s, 2)], "to": ["para": id(s, 2), "end": true]])
        XCTAssertEqual((one["paragraphs"] as? [[String: Any]])?.count, 1, "a range dumps only its paragraphs")
    }

    func testRenderWritesThePagesAsPng() throws {
        let s = session(["Page one"])
        ok(send(s, ["id": 1, "op": "pageBreak", "at": "end"]))
        ok(send(s, ["id": 2, "op": "text", "text": "Page two"]))
        let out = dir.appendingPathComponent("pages").path
        let r = send(s, ["id": 3, "op": "render", "dir": out])
        ok(r)
        XCTAssertEqual(r["pageCount"] as? Int, 2)
        let files = r["files"] as? [String] ?? []
        XCTAssertEqual(files.map { ($0 as NSString).lastPathComponent }, ["page-1.png", "page-2.png"])
        let png = try Data(contentsOf: URL(fileURLWithPath: files[1]))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let two = send(s, ["id": 4, "op": "render", "dir": out, "pages": [2], "scale": 1])
        XCTAssertEqual((two["files"] as? [String])?.count, 1)
        fails(send(s, ["id": 5, "op": "render", "dir": out, "pages": [3]]), "no page 3")
        fails(send(s, ["id": 6, "op": "render"]), "missing \"dir\"")
    }

    /// A rendered page as a PNG file, 1.0 scale: 612 x 792 pixels for a Letter page.
    private func pngFile(_ name: String) throws -> String {
        let s = session(["x"])
        let out = dir.appendingPathComponent(name).path
        let r = send(s, ["id": 1, "op": "render", "dir": out, "scale": 1])
        return try XCTUnwrap((r["files"] as? [String])?.first)
    }

    // MARK: W-AGENT-4 rough edges

    /// Text typed while `select` or `format` left a range selected goes after the range; it replaces it only when asked.
    func testTextAfterASelectionDoesNotTypeOverIt() {
        let s = session(["Alpha beta"])
        ok(send(s, ["id": 1, "op": "format", "from": ["para": id(s, 0), "offset": 0], "to": ["para": id(s, 0), "offset": 5], "bold": true]))
        ok(send(s, ["id": 2, "op": "text", "text": "!"]))
        XCTAssertEqual(s.controller.document.paragraphs[0].text, "Alpha! beta", "the bold word stays")
        ok(send(s, ["id": 3, "op": "text", "from": ["para": id(s, 0), "offset": 7], "to": ["para": id(s, 0), "offset": 11],
                    "text": "gamma", "replace": true]))
        XCTAssertEqual(s.controller.document.paragraphs[0].text, "Alpha! gamma")
    }

    /// `from` alone is a caret, as `at` is.
    func testSelectFromAloneIsACaret() {
        let s = session(["Alpha", "Bravo"])
        let r = send(s, ["id": 1, "op": "select", "from": ["para": id(s, 1), "offset": 2]])
        ok(r)
        XCTAssertTrue(s.controller.selection.isCollapsed)
        XCTAssertEqual(s.controller.selection.focus, RichPosition(paragraph: 1, offset: 2))
    }

    /// Enter after a bullet carries the list on; a `text` op that names a paragraph style says what the paragraph is,
    /// so the list ends there. With no style it continues, as Enter does.
    func testANamedStyleEndsTheListANewParagraphCarriedOver() {
        let s = session(["item"])
        ok(send(s, ["id": 1, "op": "list", "at": ["para": id(s, 0)], "kind": "bullet"]))
        ok(send(s, ["id": 2, "op": "text", "at": "end", "text": "item two", "newParagraph": true]))
        XCTAssertEqual(s.controller.document.paragraphs[1].style.list, .bullet, "no style: the list goes on")
        ok(send(s, ["id": 3, "op": "text", "at": "end", "text": "After the list", "style": "Normal", "newParagraph": true]))
        XCTAssertNil(s.controller.document.paragraphs[2].style.list)
        XCTAssertEqual(s.controller.document.paragraphs[2].text, "After the list")
    }

    /// A picture put into the empty paragraph a bullet left (Enter's tail) is not a bulleted picture.
    func testAPictureInAnEmptyListItemLeavesTheList() throws {
        let path = try pngFile("png")
        let s = session(["item"])
        ok(send(s, ["id": 1, "op": "list", "at": ["para": id(s, 0)], "kind": "bullet"]))
        ok(send(s, ["id": 2, "op": "text", "at": "end", "text": "\n"]))
        XCTAssertEqual(s.controller.document.paragraphs[1].style.list, .bullet, "the empty tail is a list item")
        let r = send(s, ["id": 3, "op": "picture", "at": "end", "path": path])
        ok(r)
        let doc = s.controller.document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.image != nil })
        XCTAssertNil(doc.paragraphs[i].style.list, "the picture's paragraph is out of the list")
        XCTAssertEqual(doc.paragraphs[0].style.list, .bullet, "the item before it keeps its bullet")
        ok(send(s, ["id": 4, "op": "undo"]))
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil }, "insert and un-listing are one step")
    }

    func testPictureInsertsAFileSizedAsInsertPicturesDoes() throws {
        let path = try pngFile("png")
        let s = session(["Before", "After"])
        let r = send(s, ["id": 1, "op": "picture", "at": ["para": id(s, 0), "end": true], "path": path, "alt": "A page"])
        ok(r)
        let doc = s.controller.document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.image != nil })
        XCTAssertEqual(r["para"] as? String, id(s, i))
        let image = try XCTUnwrap(doc.paragraphs[i].image)
        XCTAssertEqual(image.width, s.pageSetup.contentWidth, accuracy: 0.01, "a page at 96 dpi is wider than the text: scaled to it")
        XCTAssertEqual(image.height / image.width, 792.0 / 612.0, accuracy: 0.001)
        let px = try XCTUnwrap(ImageAttachment.headerPixelSize(try Data(contentsOf: URL(fileURLWithPath: path))))
        XCTAssertEqual(image.naturalWidth ?? 0, Double(px.width) * 0.75, accuracy: 0.01, "its own size at 96 dpi")
        XCTAssertEqual(image.altText, "A page")
        XCTAssertEqual(texts(s).first, "Before")
        XCTAssertEqual(texts(s).last, "After")
        let small = send(s, ["id": 2, "op": "picture", "at": "end", "path": path, "width": 100])
        XCTAssertEqual(small["height"] as? Double ?? 0, 100 * 792 / 612, accuracy: 0.01, "width alone keeps the aspect")
        XCTAssertNotNil(small["made"])
        ok(send(s, ["id": 3, "op": "undo"]))
        XCTAssertEqual(s.controller.document.paragraphs.filter { $0.image != nil }.count, 1, "a picture is one undo step")
        let text = dir.appendingPathComponent("not-a-picture.txt")
        try Data("hello".utf8).write(to: text)
        fails(send(s, ["id": 4, "op": "picture", "path": text.path]), "not a PNG or JPEG")
        fails(send(s, ["id": 5, "op": "picture", "path": dir.appendingPathComponent("none.png").path]), "cannot read")
    }

    func testJpegHeaderGivesItsPixelSize() {
        // SOI, an APP0 segment, then SOF0 with height 0x01E0 (480) and width 0x0280 (640).
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,
                         0xFF, 0xC0, 0x00, 0x11, 0x08, 0x01, 0xE0, 0x02, 0x80, 0x03, 0, 0, 0, 0])
        let size = ImageAttachment.headerPixelSize(jpeg)
        XCTAssertEqual(size?.width, 640)
        XCTAssertEqual(size?.height, 480)
        XCTAssertNil(ImageAttachment.headerPixelSize(Data("hello".utf8)))
    }

    func testCaptionGoesBelowThePictureNumbered() throws {
        let path = try pngFile("png2")
        let s = session(["Intro"])
        let pic = send(s, ["id": 1, "op": "picture", "at": "end", "path": path, "width": 100])
        let picId = try XCTUnwrap(pic["para"] as? String)
        let c = send(s, ["id": 2, "op": "caption", "at": ["para": picId], "title": ": A page"])
        ok(c)
        XCTAssertEqual(c["text"] as? String, "Figure 1: A page")
        let doc = s.controller.document
        let p = try s.paragraphIndex(id: picId)
        XCTAssertEqual(doc.paragraphs[p + 1].text, "Figure 1: A page", "below the picture")
        XCTAssertEqual(styleId(s, p + 1), "Caption")
        XCTAssertEqual(c["para"] as? String, id(s, p + 1))
        XCTAssertEqual(c["made"] as? [String], [id(s, p + 1)])
        let t = send(s, ["id": 3, "op": "caption", "at": ["para": picId], "label": "Table", "place": "above", "title": " Data"])
        XCTAssertEqual(t["text"] as? String, "Table 1 Data")
        XCTAssertEqual(s.controller.document.paragraphs[p].text, "Table 1 Data", "above the picture")
        fails(send(s, ["id": 4, "op": "caption", "place": "left"]), "below or above")
    }

    func testTableInsertsFillsCellsByRowAndColumnAndStyles() throws {
        let s = session(["Before", "After"])
        let r = send(s, ["id": 1, "op": "table", "at": ["para": id(s, 0), "end": true], "rows": 3, "columns": 2,
                         "cells": [["Name", "Age"], ["Ann", "31"]], "header": true, "style": "Grid Table 4 - Accent 1"])
        ok(r)
        let key = try XCTUnwrap(r["table"] as? String)
        let doc = s.controller.document
        func text(_ row: Int, _ col: Int) -> String? {
            doc.cellParagraphs(table: key, row: row, column: col).first.map { doc.paragraphs[$0].text }
        }
        XCTAssertEqual(text(0, 0), "Name")
        XCTAssertEqual(text(0, 1), "Age")
        XCTAssertEqual(text(1, 0), "Ann")
        XCTAssertEqual(text(1, 1), "31")
        XCTAssertEqual(text(2, 1), "")
        XCTAssertEqual(doc.tableStyleIds[key], "GridTable4-Accent1")
        XCTAssertEqual(s.controller.tableLook(of: key) & TableLook.firstRow, TableLook.firstRow)
        XCTAssertEqual(doc.tableStyles[key]?.headerRow, true, "the header row repeats on each page")
        XCTAssertEqual(texts(s).first, "Before")
        XCTAssertEqual(texts(s).last, "After")
        let after = try XCTUnwrap(r["after"] as? String)
        XCTAssertEqual((r["cursor"] as? [String: Any])?["para"] as? String, after, "the cursor leaves the table")
        ok(send(s, ["id": 2, "op": "undo"]))
        XCTAssertFalse(s.controller.document.paragraphs.contains { $0.cell != nil }, "a table op is one undo step")
        fails(send(s, ["id": 3, "op": "table", "rows": 2, "columns": 2, "style": "No Such"]), "no table style")
        fails(send(s, ["id": 4, "op": "table", "rows": 1, "columns": 1, "cells": [["a", "b"]]]), "more rows or columns")
    }

    func testCellOpAndCellPlaceAddressByRowAndColumn() throws {
        let s = session(["x"])
        let r = send(s, ["id": 1, "op": "table", "at": "end", "rows": 2, "columns": 3])
        let key = try XCTUnwrap(r["table"] as? String)
        ok(send(s, ["id": 2, "op": "cell", "table": key, "row": 1, "col": 2, "text": "Total"]))
        ok(send(s, ["id": 3, "op": "cell", "table": key, "row": 1, "col": 2, "text": "Sum\nof all"]))
        let doc = s.controller.document
        XCTAssertEqual(doc.cellParagraphs(table: key, row: 1, column: 2).map { doc.paragraphs[$0].text }, ["Sum", "of all"],
                       "replaced, and \\n starts a paragraph in the cell")
        ok(send(s, ["id": 4, "op": "text", "at": ["table": key, "row": 0, "col": 1], "text": "Head"]))
        XCTAssertEqual(s.controller.document.cellParagraphs(table: key, row: 0, column: 1).map { s.controller.document.paragraphs[$0].text }, ["Head"])
        fails(send(s, ["id": 5, "op": "cell", "table": key, "row": 5, "col": 0, "text": "x"]), "no cell at row 5")
        fails(send(s, ["id": 6, "op": "cell", "table": "nope", "row": 0, "col": 0, "text": "x"]), "no table")
        ok(send(s, ["id": 7, "op": "tableStyle", "table": key, "style": "TableGrid", "header": false]))
        XCTAssertEqual(s.controller.document.tableStyleIds[key], "TableGrid")
        XCTAssertEqual(s.controller.tableLook(of: key) & TableLook.firstRow, 0)
    }

    func testCellPositionCoversMergedCells() {
        var doc = RichDocument(paragraphs: [RichParagraph()])
        var a = RichParagraph(text: "wide"); a.cell = CellRef(table: "t", row: 0, column: 0, span: 2)
        var b = RichParagraph(text: "c"); b.cell = CellRef(table: "t", row: 1, column: 0)
        var c = RichParagraph(text: "d"); c.cell = CellRef(table: "t", row: 1, column: 1)
        doc.paragraphs = [a, b, c, RichParagraph()]
        XCTAssertEqual(doc.cellParagraphs(table: "t", row: 0, column: 1), [0], "a cell merged across answers for both columns")
        XCTAssertEqual(doc.cellParagraphs(table: "t", row: 1, column: 1), [2])
        XCTAssertEqual(doc.cellParagraphs(table: "t", row: 2, column: 0), [])
    }

    func testPageSetupChangesSizeOrientationAndMarginsAndUndoes() {
        let s = session(["x"])
        let r = send(s, ["id": 1, "op": "pageSetup", "size": "a4", "orientation": "landscape", "marginLeft": 54, "marginRight": 54])
        ok(r)
        XCTAssertEqual(s.pageSetup.width, PageSetup.a4.height, accuracy: 0.01)
        XCTAssertEqual(s.pageSetup.height, PageSetup.a4.width, accuracy: 0.01)
        XCTAssertEqual(s.pageSetup.marginLeft, 54)
        let info = send(s, ["id": 2, "op": "info"])
        XCTAssertEqual((info["pageSetup"] as? [String: Any])?["marginRight"] as? Double, 54, "info and save use the new page")
        ok(send(s, ["id": 3, "op": "undo"]))
        XCTAssertEqual(s.pageSetup.width, 612, "undo puts the page back")
        fails(send(s, ["id": 4, "op": "pageSetup", "size": "tabloid"]), "size is letter")
        fails(send(s, ["id": 5, "op": "pageSetup", "marginLeft": 300, "marginRight": 300]), "less than half an inch")
    }

    func testHeaderFooterSetsTextWithPageFields() {
        let s = session(["x"])
        ok(send(s, ["id": 1, "op": "headerFooter", "header": "Report", "footer": "Page {PAGE} of {NUMPAGES}"]))
        XCTAssertEqual(s.controller.document.header, "Report")
        // Written as paragraphs, so the page lays them out as Word does: the footer centred, the numbers fields.
        let footer = s.controller.document.headerFooters.first { $0.kind == .footer && $0.type == "default" }?.paragraphs.first
        XCTAssertEqual(footer?.text, "Page 1 of 1")
        XCTAssertEqual(footer?.style.alignment, .center)
        XCTAssertEqual(footer?.runs.compactMap { $0.style.field }, ["PAGE", "NUMPAGES"])
        ok(send(s, ["id": 2, "op": "headerFooter", "header": ""]))
        XCTAssertEqual(s.controller.document.header, "")
        XCTAssertFalse(s.controller.document.footer.isEmpty, "a side not given stays")
        fails(send(s, ["id": 3, "op": "headerFooter"]), "needs")
    }

    func testANewDocumentLaysOutAsItsSaveReadsBack() {
        // The save writes compatibilityMode 15; before it, the blank document had none (read as Word 2007's), so a
        // heading after a page break sat 4 pt lower live than in the saved file and in Word (lab/agent 2026-12-01).
        XCTAssertEqual(AgentSession().controller.document.compatibilityMode, 15)
        XCTAssertEqual(WordDesign.blank(defaultLine: nil).compatibilityMode, 15)
    }

    func testTocListsTheHeadingsAndUpdates() {
        let s = session(["", "One", "body", "Two"])
        ok(send(s, ["id": 1, "op": "style", "at": ["para": id(s, 1)], "style": "Heading1"]))
        ok(send(s, ["id": 2, "op": "style", "at": ["para": id(s, 3)], "style": "Heading 2"]))
        let r = send(s, ["id": 3, "op": "toc", "at": "start"])
        ok(r)
        let doc = s.controller.document
        let start = doc.paragraphs.firstIndex { $0.style.contentsStart != nil }
        XCTAssertEqual(start, 0, "the empty first paragraph becomes the table")
        XCTAssertTrue(doc.paragraphs[0].text.hasPrefix("One"))
        XCTAssertTrue(doc.paragraphs[1].text.hasPrefix("Two"))
        ok(send(s, ["id": 4, "op": "text", "at": "end", "text": "Three", "style": "Heading1", "newParagraph": true]))
        ok(send(s, ["id": 5, "op": "updateToc"]))
        XCTAssertTrue(s.controller.document.paragraphs[2].text.hasPrefix("Three"), "update lists the new heading")
        let bare = session(["no headings"])
        fails(send(bare, ["id": 6, "op": "updateToc"]), "no table of contents")
        // The contents can come first (W-AGENT-4): Word's placeholder until the headings are written.
        ok(send(bare, ["id": 7, "op": "toc", "at": "start"]))
        XCTAssertTrue(bare.controller.document.paragraphs.contains { $0.text == "No table of contents entries found." })
        ok(send(bare, ["id": 8, "op": "text", "at": "end", "text": "Later", "style": "Heading1", "newParagraph": true]))
        ok(send(bare, ["id": 9, "op": "updateToc"]))
        XCTAssertFalse(bare.controller.document.paragraphs.contains { $0.text == "No table of contents entries found." },
                       bare.controller.document.paragraphs.map { "\($0.text)|\($0.style.contentsStart != nil)|\($0.style.contentsEnd)|\($0.style.heading ?? 0)|\($0.style.named ?? "")" }.description)
        XCTAssertTrue(bare.controller.document.paragraphs.contains { $0.style.contentsStart != nil && $0.text.hasPrefix("Later") }, "the heading is listed")
    }

    func testBookmarkMarksTheSelectionAndIsAPlace() {
        let s = session(["Alpha beta", "Gamma"])
        ok(send(s, ["id": 1, "op": "bookmark", "from": ["para": id(s, 0), "offset": 6], "to": ["para": id(s, 0), "end": true], "name": "Beta"]))
        let b = s.controller.bookmarkEntries().first { $0.name == "Beta" }
        XCTAssertEqual(b?.start.offset, 6)
        let r = send(s, ["id": 2, "op": "select", "from": ["bookmark": "Beta"], "to": ["bookmark": "Beta", "end": true]])
        XCTAssertEqual(r["text"] as? String, "beta")
        fails(send(s, ["id": 3, "op": "bookmark", "name": "1bad"]), "not a bookmark name")
        ok(send(s, ["id": 4, "op": "bookmark", "name": "Beta", "delete": true]))
        XCTAssertTrue(s.controller.bookmarkEntries().isEmpty)
        fails(send(s, ["id": 5, "op": "bookmark", "name": "Beta", "delete": true]), "no bookmark")
    }

    /// Every op of the first milestone on one document, as an agent would write a short report.
    private func writeReport(_ s: AgentSession, picture: String) throws {
        let steps: [[String: Any]] = [
            ["op": "pageSetup", "size": "a4", "marginLeft": 64, "marginRight": 64],
            ["op": "headerFooter", "header": "Quarterly report", "footer": "Page {PAGE} of {NUMPAGES}"],
            ["op": "text", "at": "start", "text": "Quarterly report", "style": "Title"],
            ["op": "text", "text": "Summary", "style": "Heading1", "newParagraph": true],
            ["op": "bookmark", "from": ["heading": "Summary"], "to": ["heading": "Summary", "end": true], "name": "Summary"],
            ["op": "text", "at": ["heading": "Summary", "end": true], "text": "Sales rose in every region.", "style": "Normal", "newParagraph": true],
            ["op": "format", "from": ["heading": "Summary", "end": true], "to": "end", "bold": true],
            ["op": "text", "at": "end", "text": "North\nSouth", "newParagraph": true],
            ["op": "list", "from": ["heading": "Summary", "end": true], "to": "end", "kind": "bullet"],
            ["op": "text", "at": "end", "text": "Figures", "style": "Heading1", "newParagraph": true],
            ["op": "list", "kind": "none"],
            ["op": "text", "text": "", "style": "Normal", "newParagraph": true],
            ["op": "picture", "path": picture, "width": 200, "alt": "A rendered page"],
            ["op": "text", "at": "end", "text": "Table", "style": "Heading2", "newParagraph": true],
            ["op": "text", "text": "", "style": "Normal", "newParagraph": true],
            ["op": "table", "rows": 3, "columns": 2, "cells": [["Region", "Sales"], ["North", "120"], ["South", "95"]],
             "header": true, "style": "GridTable4-Accent1"],
            ["op": "pageBreak", "at": "end"],
            ["op": "text", "text": "Appendix", "style": "Heading1"],
            ["op": "paragraph", "align": "center", "spaceAfter": 12],
        ]
        for (i, step) in steps.enumerated() {
            let r = send(s, step.merging(["id": i]) { a, _ in a })
            XCTAssertEqual(r["ok"] as? Bool, true, "step \(i) \(step["op"] ?? ""): \(r["error"] ?? "")")
        }
        // The caption goes under the picture, the contents after the title.
        let pic = try XCTUnwrap(s.controller.document.paragraphs.firstIndex { $0.image != nil })
        ok(send(s, ["id": 100, "op": "caption", "at": ["para": id(s, pic)], "title": ": A rendered page"]))
        ok(send(s, ["id": 101, "op": "toc", "at": ["para": id(s, 0)]]))
        ok(send(s, ["id": 102, "op": "updateToc", "pagesOnly": true]))
    }

    func testADocumentBuiltByTheAgentSavesByteStable() throws {
        let png = try pngFile("rt-png")
        let s = AgentSession()
        try writeReport(s, picture: png)
        let a = dir.appendingPathComponent("a.docx").path, b = dir.appendingPathComponent("b.docx").path
        ok(send(s, ["id": 1, "op": "save", "path": a]))
        // The first open + save may spell the XML differently (attribute order, part ids, values equal to the style's
        // left out); from then on open + save gives the file back byte for byte.
        let t = AgentSession()
        ok(send(t, ["id": 2, "op": "open", "path": a]))
        ok(send(t, ["id": 3, "op": "save", "path": b]))
        let c = dir.appendingPathComponent("c.docx").path
        let u = AgentSession()
        ok(send(u, ["id": 4, "op": "open", "path": b]))
        ok(send(u, ["id": 5, "op": "save", "path": c]))
        // Part for part; the save stamps its own time into the core properties' modified date (two saves a second apart).
        func parts(_ path: String) throws -> [String: Data] {
            var out: [String: Data] = [:]
            for e in try Zip.read(try Data(contentsOf: URL(fileURLWithPath: path))) { out[e.name] = e.data }
            if let core = out["docProps/core.xml"] {
                out["docProps/core.xml"] = Data(DocProperties.setting("modified", to: "", in: String(decoding: core, as: UTF8.self)).utf8)
            }
            return out
        }
        let pb = try parts(b), pc = try parts(c)
        XCTAssertEqual(pb.keys.sorted(), pc.keys.sorted())
        for (name, data) in pb.sorted(by: { $0.key < $1.key }) {
            XCTAssertEqual(data, pc[name], "open + save of an agent-built docx changes nothing: \(name)")
        }
        // And what it reads back is what was written.
        let doc = t.controller.document
        XCTAssertEqual(doc.header, "Quarterly report")
        XCTAssertTrue(doc.paragraphs.contains { $0.image != nil })
        XCTAssertTrue(doc.paragraphs.contains { $0.text == "Figure 1: A rendered page" })
        XCTAssertTrue(doc.paragraphs.contains { $0.style.contentsStart != nil })
        XCTAssertEqual(t.controller.bookmarkEntries().map(\.name).filter { !$0.hasPrefix("_") }, ["Summary"])
        XCTAssertEqual(Set(doc.tableStyleIds.values), ["GridTable4-Accent1"])
        XCTAssertEqual(t.pageSetup.width, PageSetup.a4.width, accuracy: 0.1)
    }
}
