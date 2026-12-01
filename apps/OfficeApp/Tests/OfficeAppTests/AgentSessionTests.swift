import XCTest
import Foundation
import OfficeText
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
}
