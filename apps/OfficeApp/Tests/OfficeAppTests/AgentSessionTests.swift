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
}
