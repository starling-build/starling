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
        fails(send(s, ["id": 2, "op": "select", "from": "start"]), "needs \"to\"")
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
}
