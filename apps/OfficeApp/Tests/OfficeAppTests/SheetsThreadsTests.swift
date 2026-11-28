// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Review > New Comment, Reply, Resolve, Delete thread and the Comments pane (X-NT-1). The saved form is Excel's,
// taken from the xlsx corpus: xl/threadedComments/*.xml, xl/persons/person.xml and the legacy "[Threaded comment]" note.

import XCTest
@testable import OfficeApp
import Flutter
import FlutterSwiftBridge

final class SheetsThreadsTests: XCTestCase {
    private func a(_ s: String) -> CellAddress { CellAddress(s)! }
    private func parts(_ book: Workbook) throws -> [String: String] {
        var out: [String: String] = [:]
        for e in try Zip.read(try Xlsx.write(book)) { out[e.name] = String(decoding: e.data, as: UTF8.self) }
        return out
    }

    func testANewCommentIsSavedAsExcelSavesIt() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.newComment("  check this  ", at: a("B2"))
        let t = try XCTUnwrap(c.thread(at: a("B2")))
        XCTAssertEqual(t.comments.map(\.text), ["check this"])
        XCTAssertEqual(c.book.persons.count, 1)
        XCTAssertEqual(c.book.persons[0].providerId, "None")
        XCTAssertEqual(t.top?.personId, c.book.persons[0].id)
        let p = try parts(c.book)
        let threaded = try XCTUnwrap(p.first { $0.key.hasPrefix("xl/threadedComments/") }?.value)
        XCTAssertNotNil(XNode.parse(Data(threaded.utf8)))
        XCTAssertTrue(threaded.containsSubstring("<threadedComment ref=\"B2\" dT=\""))
        XCTAssertTrue(threaded.containsSubstring("<text>check this</text>"))
        XCTAssertFalse(threaded.containsSubstring("done="))
        let person = try XCTUnwrap(p["xl/persons/person.xml"])
        XCTAssertNotNil(XNode.parse(Data(person.utf8)))
        XCTAssertTrue(person.containsSubstring("providerId=\"None\""))
        let types = try XCTUnwrap(p["[Content_Types].xml"])
        XCTAssertTrue(types.containsSubstring(ThreadsXML.threadType) && types.containsSubstring(ThreadsXML.personType))
        XCTAssertTrue(try XCTUnwrap(p["xl/_rels/workbook.xml.rels"]).containsSubstring(ThreadsXML.personRelType))
        XCTAssertTrue(try XCTUnwrap(p["xl/worksheets/_rels/sheet1.xml.rels"]).containsSubstring(ThreadsXML.threadRelType))
        // The legacy note: author tc={id}, xr:uid the thread's id, the banner then the comment.
        let comments = try XCTUnwrap(p.first { $0.key.hasPrefix("xl/comments") }?.value)
        XCTAssertNotNil(XNode.parse(Data(comments.utf8)))
        let id = try XCTUnwrap(t.top?.id)
        XCTAssertTrue(comments.containsSubstring("<author>tc=\(id)</author>"))
        XCTAssertTrue(comments.containsSubstring("xr:uid=\"\(id)\""))
        XCTAssertTrue(comments.containsSubstring("[Threaded comment]"))
        XCTAssertTrue(comments.containsSubstring("Comment:\r\n    check this"))

        let back = try Xlsx.read(try Xlsx.write(c.book))
        let r = WorkbookController(); r.load(back)
        XCTAssertEqual(r.thread(at: a("B2"))?.comments.map(\.text), ["check this"])
        XCTAssertEqual(r.thread(at: a("B2"))?.top?.id, id)
        XCTAssertEqual(r.personName(try XCTUnwrap(r.thread(at: a("B2"))?.top?.personId)), c.book.persons[0].displayName)
    }

    func testRepliesResolveAndReopen() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.newComment("first", at: a("C3"))
        c.newComment("second", at: a("C3"))                 // a thread's cell: New Comment replies
        c.replyToComment("third", at: a("C3"))
        var t = try XCTUnwrap(c.thread(at: a("C3")))
        XCTAssertEqual(t.comments.map(\.text), ["first", "second", "third"])
        XCTAssertEqual(t.comments.dropFirst().map(\.parentId), [t.top?.id, t.top?.id])
        XCTAssertEqual(c.book.persons.count, 1)              // the same person each time
        XCTAssertTrue(c.sheet.notes[0].text.containsSubstring("Comment:\r\n    first\r\nReply:\r\n    second\r\nReply:\r\n    third"))
        c.resolveThread(at: a("C3"), true)
        XCTAssertTrue(try XCTUnwrap(c.thread(at: a("C3"))).resolved)
        var back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        t = try XCTUnwrap(back.thread(at: a("C3")))
        XCTAssertTrue(t.resolved)
        XCTAssertEqual(t.comments.map(\.text), ["first", "second", "third"])
        let threaded = try XCTUnwrap(try parts(c.book).first { $0.key.hasPrefix("xl/threadedComments/") }?.value)
        XCTAssertEqual(threaded.components(separatedBy: "done=\"1\"").count - 1, 1)   // only on the top comment
        c.resolveThread(at: a("C3"), false)
        back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        XCTAssertFalse(try XCTUnwrap(back.thread(at: a("C3"))).resolved)
        c.undo()
        XCTAssertTrue(try XCTUnwrap(c.thread(at: a("C3"))).resolved)
    }

    func testDeleteThreadAndOneReply() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.newComment("first", at: a("A1"))
        c.newComment("reply", at: a("A1"))
        c.newComment("other", at: a("D4"))
        let reply = try XCTUnwrap(c.thread(at: a("A1"))?.comments.last?.id)
        c.deleteReply(reply, at: a("A1"))
        XCTAssertEqual(c.thread(at: a("A1"))?.comments.map(\.text), ["first"])
        c.deleteThread(at: a("A1"))
        XCTAssertNil(c.thread(at: a("A1")))
        XCTAssertEqual(c.threads.map(\.at), [a("D4")])
        let p = try parts(c.book)
        let threaded = try XCTUnwrap(p.first { $0.key.hasPrefix("xl/threadedComments/") }?.value)
        XCTAssertFalse(threaded.containsSubstring("ref=\"A1\""))
        XCTAssertTrue(threaded.containsSubstring("ref=\"D4\""))
        c.undo()
        XCTAssertEqual(c.threads.map(\.at), [a("A1"), a("D4")])
    }

    /// The last thread deleted from a saved file: its comments, threaded comments and VML parts go, with their relationships,
    /// content types and the sheet's <legacyDrawing>; an empty <commentList> is a file Excel repairs.
    func testDeletingTheLastThreadDropsItsParts() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.newComment("only", at: a("B2"))
        let saved = try Xlsx.write(c.book)
        let back = WorkbookController()
        back.load(try Xlsx.read(saved))
        let before = try parts(back.book)
        XCTAssertNotNil(before.first { $0.key.hasPrefix("xl/threadedComments/") })
        back.deleteThread(at: a("B2"))
        XCTAssertTrue(back.threads.isEmpty)
        let p = try parts(back.book)
        for k in p.keys { XCTAssertFalse(k.hasPrefix("xl/threadedComments/") || k.hasPrefix("xl/comments") || k.hasSuffix(".vml"), k) }
        let sheetRels = p["xl/worksheets/_rels/sheet1.xml.rels"] ?? ""
        for t in ["/comments\"", "/threadedComment\"", "/vmlDrawing\""] { XCTAssertFalse(sheetRels.containsSubstring(t), t) }
        let types = try XCTUnwrap(p["[Content_Types].xml"])
        XCTAssertFalse(types.containsSubstring("comments1.xml") || types.containsSubstring("threadedComment1.xml"))
        XCTAssertFalse(try XCTUnwrap(p["xl/worksheets/sheet1.xml"]).containsSubstring("legacyDrawing"))
        // It still opens, with no comment, and Undo brings the thread back to the save.
        XCTAssertTrue(try Xlsx.read(try Xlsx.write(back.book)).sheets[0].notes.isEmpty)
        back.undo()
        XCTAssertNotNil(try parts(back.book).first { $0.key.hasPrefix("xl/threadedComments/") })
    }

    func testANoteCellTakesNoComment() {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.setNote("a note", at: a("B2"))
        c.newComment("a comment", at: a("B2"))
        XCTAssertNil(c.thread(at: a("B2")))
        XCTAssertEqual(c.sheet.notes.count, 1)
    }

    /// A file's thread: read with its person; a reply rewrites the part and keeps the file's comment.
    func testAFilesThreadTakesAReply() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try SheetsNoteTests.withNotes()))
        let i = try XCTUnwrap(c.book.sheets.firstIndex { $0.notes.contains { $0.thread != nil } })
        c.activeSheet = i
        let at = try XCTUnwrap(c.threads.first?.at)
        XCTAssertEqual(c.thread(at: at)?.comments.map(\.text), ["check this"])
        c.replyToComment("done", at: at)
        let threaded = try XCTUnwrap(try parts(c.book)["xl/threadedComments/threadedComment1.xml"])
        XCTAssertNotNil(XNode.parse(Data(threaded.utf8)))
        XCTAssertTrue(threaded.containsSubstring("id=\"{1}\""))
        XCTAssertTrue(threaded.containsSubstring("parentId=\"{1}\""))
        XCTAssertTrue(threaded.containsSubstring("<text>done</text>"))
    }

    /// In the Sheets window at the Mac driver's size: Review > New Comment, type, Post; Show Comments; Resolve.
    /// SCREEN_MARKS_DIR writes the marks the Mac script (lab/xnt1b/xnt1b.script) clicks.
    func testCommentsInTheShell() throws {
        let size = Size(1440, 932)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"), size: size)
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let shell = try XCTUnwrap(ui.state(SheetsShellState.self))
        let wb = shell.wb
        var lines = ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "Review")); ui.pump()
        lines += ["# Review tab"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "New Comment")); ui.pump()
        lines += ["# New comment open"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        ui.type("check this"); ui.pump()
        XCTAssertTrue(ui.tap(text: "Post")); ui.pump()
        XCTAssertEqual(wb.thread(at: wb.active)?.comments.map(\.text), ["check this"])
        lines += ["# Posted"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "Show Comments")); ui.pump()
        lines += ["# Comments pane"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        let key = wb.active.a1
        let resolve = try XCTUnwrap(ui.centre(id: "cmt-resolve-\(key)"))
        ui.tap(at: resolve); ui.pump()
        XCTAssertTrue(try XCTUnwrap(wb.thread(at: wb.active)).resolved)
        XCTAssertNotNil(ui.centre(ofText: "Reopen"))
        lines += ["# Resolved"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        ui.tap(at: try XCTUnwrap(ui.centre(id: "cmt-delete-\(key)"))); ui.pump()
        XCTAssertTrue(wb.threads.isEmpty)
        XCTAssertNotNil(ui.centre(ofText: "No comments on this sheet"))
        if let dir = ProcessInfo.processInfo.environment["SCREEN_MARKS_DIR"], !dir.isEmpty {
            FileManager.default.createFile(atPath: dir + "/sheets-threads-1440x932.txt", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
        }
    }

    /// The Excel lab's files (lab/xnt1b, round 2: Excel opens them read-only and reports what it shows).
    /// Written only when XNT1B_LAB_DIR is set.
    func testWriteTheLabFiles() throws {
        guard let dir = ProcessInfo.processInfo.environment["XNT1B_LAB_DIR"], !dir.isEmpty else { return }
        func save(_ name: String, _ make: (WorkbookController) -> Void) throws {
            let c = WorkbookController()
            c.load(Workbook(sheets: [Worksheet(name: "Sheet1")]))
            c.setInputs([(a("A1"), "Item"), (a("B1"), "Value"), (a("A2"), "North"), (a("B2"), "120"), (a("A3"), "South"), (a("B3"), "95")])
            make(c)
            try Xlsx.write(c.book).write(to: URL(fileURLWithPath: dir + "/" + name))
        }
        try save("xnt1b-thread.xlsx") { c in             // B2: a comment and two replies
            c.newComment("Is 120 the final figure?", at: a("B2"))
            c.replyToComment("Yes, checked against the ledger.", at: a("B2"))
            c.replyToComment("Thanks.", at: a("B2"))
        }
        try save("xnt1b-resolved.xlsx") { c in           // B3: a resolved thread with one reply
            c.newComment("South looks low.", at: a("B3"))
            c.replyToComment("Late invoices; fixed.", at: a("B3"))
            c.resolveThread(at: a("B3"), true)
        }
        try save("xnt1b-mixed.xlsx") { c in              // A2: a lone comment; A3: a plain note beside it
            c.newComment("Rename to North-East?", at: a("A2"))
            c.setNote("Plain note on A3", at: a("A3"))
        }
    }
}
