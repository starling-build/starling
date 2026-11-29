// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Threaded comments (Excel 365's Review > New Comment): a thread on a cell,
// its replies, and whether it is resolved. Excel saves one in three places,
// and so do we:
//   xl/threadedComments/threadedCommentN.xml  each comment: ref, dT, personId, id,
//                                              parentId on a reply, done="1" on a resolved top comment
//   xl/persons/person.xml                      who wrote them (the workbook's list)
//   commentsN.xml + its VML                   the legacy note older Excel shows: author "tc={id}",
//                                              text "[Threaded comment] … Comment: … Reply: …"
// The legacy note is the SheetNote the rest of the app already moves with
// its cell (rows and columns inserted, cut, deleted); the thread rides on it.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

/// One comment of a thread: the top one, or a reply (`parentId` set).
struct ThreadComment: Equatable, Sendable {
    var id: String
    var personId: String
    /// Excel's local time stamp, `2020-04-06T13:40:03.06`.
    var dT: String
    var text: String
    var parentId: String? = nil
    /// `done="1"`: set on the top comment of a resolved thread.
    var done = false
    /// The element as the file had it (mentions, extLst and all), written back while unchanged.
    var raw: String? = nil
}

/// A thread: the top comment first, then its replies in order.
struct SheetThread: Equatable, Sendable {
    var comments: [ThreadComment]
    /// Changed here: the save rewrites the sheet's threaded part.
    var changed = false

    var top: ThreadComment? { comments.first }
    var resolved: Bool { comments.first?.done ?? false }

    /// The legacy note's author: `tc=` and the top comment's id.
    var legacyAuthor: String { "tc=" + (top?.id ?? "") }

    static let banner = "[Threaded comment]\r\n\r\nYour version of Excel allows you to read this threaded comment; however, any edits to it will get removed if the file is opened in a newer version of Excel. Learn more: https://go.microsoft.com/fwlink/?linkid=870924\r\n\r\n"

    /// The legacy note's text, as Excel writes it: the banner, "Comment:", then a "Reply:" per reply, each text indented four spaces.
    var legacyText: String {
        var s = Self.banner
        for (i, c) in comments.enumerated() {
            s += (i == 0 ? "Comment:" : "\r\nReply:") + "\r\n    " + c.text
        }
        return s
    }
}

/// One entry of the workbook's person list.
struct SheetPerson: Equatable, Sendable {
    var displayName: String
    var id: String
    var userId: String
    var providerId: String
}

enum ThreadsXML {
    static let ns = "http://schemas.microsoft.com/office/spreadsheetml/2018/threadedcomments"
    static let mainNs = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let threadRelType = "http://schemas.microsoft.com/office/2017/10/relationships/threadedComment"
    static let personRelType = "http://schemas.microsoft.com/office/2017/10/relationships/person"
    static let threadType = "application/vnd.ms-excel.threadedcomments+xml"
    static let personType = "application/vnd.ms-excel.person+xml"

    /// A fresh id, Excel's way: a GUID in braces, capitals.
    static func newId() -> String { "{" + UUID().uuidString.uppercased() + "}" }

    /// Now, as Excel stamps a comment (local time, hundredths of a second).
    static func now() -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: Date())
        func two(_ n: Int?) -> String { let n = n ?? 0; return n < 10 ? "0\(n)" : "\(n)" }
        return "\(c.year ?? 2000)-\(two(c.month))-\(two(c.day))T\(two(c.hour)):\(two(c.minute)):\(two(c.second)).\(two((c.nanosecond ?? 0) / 10_000_000))"
    }

    /// The threads of one sheet's threaded parts, by the cell they are on.
    static func read(_ paths: [String], parts: [String: Data]) -> [CellAddress: SheetThread] {
        var out: [CellAddress: SheetThread] = [:]
        var topOf: [String: CellAddress] = [:]
        for path in paths {
            guard let data = parts[path] else { continue }
            let xml = String(decoding: data, as: UTF8.self)
            var replies: [(CellAddress, ThreadComment)] = []
            NotesXML._eachElement(xml, "threadedComment") { element, ref in
                guard let node = XNode.parse(Data(element.utf8)) else { return }
                let c = ThreadComment(id: node["id"] ?? "", personId: node["personId"] ?? "", dT: node["dT"] ?? "",
                                      text: node.child("text")?.text ?? "", parentId: node["parentId"],
                                      done: node["done"] == "1" || node["done"] == "true", raw: element)
                if c.parentId == nil {
                    guard out[ref] == nil else { return }      // one thread a cell
                    out[ref] = SheetThread(comments: [c])
                    topOf[c.id] = ref
                } else {
                    replies.append((ref, c))
                }
            }
            for (ref, c) in replies {
                let at = c.parentId.flatMap { topOf[$0] } ?? ref
                out[at]?.comments.append(c)
            }
        }
        return out
    }

    static func readPersons(_ data: Data?) -> [SheetPerson] {
        guard let data, let root = XNode.parse(data) else { return [] }
        return root.kids("person").map {
            SheetPerson(displayName: $0["displayName"] ?? "", id: $0["id"] ?? "", userId: $0["userId"] ?? "", providerId: $0["providerId"] ?? "None")
        }
    }

    static func personsXML(_ persons: [SheetPerson]) -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<personList xmlns=\"\(ns)\" xmlns:x=\"\(mainNs)\">"
        for p in persons {
            s += "<person displayName=\"\(Xlsx._esc(p.displayName))\" id=\"\(Xlsx._esc(p.id))\" userId=\"\(Xlsx._esc(p.userId))\" providerId=\"\(Xlsx._esc(p.providerId))\"/>"
        }
        return s + "</personList>"
    }

    /// One comment's element at `at`: the file's own while unchanged (its ref kept current), else written afresh.
    static func element(_ c: ThreadComment, at: CellAddress) -> String {
        if let raw = c.raw { return NotesXML._setRef(raw, at) }
        var s = "<threadedComment ref=\"\(at.a1)\" dT=\"\(Xlsx._esc(c.dT))\" personId=\"\(Xlsx._esc(c.personId))\" id=\"\(Xlsx._esc(c.id))\""
        if let p = c.parentId { s += " parentId=\"\(Xlsx._esc(p))\"" }
        if c.done { s += " done=\"1\"" }
        return s + (c.text.isEmpty ? "><text/></threadedComment>" : "><text>\(Xlsx._esc(c.text))</text></threadedComment>")
    }

    /// The whole threaded part for these notes' threads, in the order the notes are kept.
    static func partXML(_ notes: [SheetNote]) -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n<ThreadedComments xmlns=\"\(ns)\" xmlns:x=\"\(mainNs)\">"
        for n in notes {
            guard let at = n.at, let t = n.thread else { continue }
            for c in t.comments { s += element(c, at: at) }
        }
        return s + "</ThreadedComments>"
    }
}

// MARK: - Editing

extension WorkbookController {
    func thread(at a: CellAddress) -> SheetThread? { sheet.notes.first { $0.at == a }?.thread }

    /// Every thread on the sheet, in reading order (row by row), with its cell.
    var threads: [(at: CellAddress, thread: SheetThread)] {
        sheet.notes.compactMap { n in n.at.flatMap { a in n.thread.map { (a, $0) } } }.sorted { $0.at < $1.at }
    }

    /// The person list's entry for the user (by display name), added when new.
    func _me() -> String {
        let name = PdfExport.authorName()
        let shown = name.isEmpty ? "Author" : name
        if let p = book.persons.first(where: { $0.displayName == shown }) { return p.id }
        let p = SheetPerson(displayName: shown, id: ThreadsXML.newId(), userId: shown, providerId: "None")
        book.persons.append(p)
        book.personsChanged = true
        return p.id
    }

    /// A thread as its hover card shows it: the top comment's author as the heading, then its words, each reply after
    /// it under its own author's name.
    func threadCard(_ t: SheetThread) -> (heading: String?, text: String) {
        guard let top = t.top else { return (nil, "") }
        let name = personName(top.personId)
        var text = top.text
        for c in t.comments.dropFirst() {
            let who = personName(c.personId)
            text += "\n\n" + (who.isEmpty ? "" : who + ":\n") + c.text
        }
        return (name.isEmpty ? nil : name + ":", text)
    }

    func personName(_ id: String) -> String { book.persons.first { $0.id == id }?.displayName ?? "" }

    /// Review > New Comment: a thread on the cell, or (on a thread) a reply to it. A cell with a note takes no comment, as in Excel.
    func newComment(_ text: String, at a: CellAddress) {
        let text = text.trimmingWhitespace()
        guard !text.isEmpty else { return }
        let ws = sheet
        if let i = ws.notes.firstIndex(where: { $0.at == a }) {
            guard ws.notes[i].thread != nil else { onCommand?(.status("This cell has a note; a cell takes a note or a comment, not both")); return }
            replyToComment(text, at: a)
            return
        }
        let me = _me()
        let t = SheetThread(comments: [ThreadComment(id: ThreadsXML.newId(), personId: me, dT: ThreadsXML.now(), text: text)], changed: true)
        structural {
            ws.notes.append(SheetNote(origin: nil, at: a, author: t.legacyAuthor, text: t.legacyText, edited: true, threaded: true, thread: t))
        }
    }

    func replyToComment(_ text: String, at a: CellAddress) {
        let text = text.trimmingWhitespace()
        let ws = sheet
        guard !text.isEmpty, let i = ws.notes.firstIndex(where: { $0.at == a }), let top = ws.notes[i].thread?.top else { return }
        let me = _me()
        structural {
            ws.notes[i].thread?.comments.append(ThreadComment(id: ThreadsXML.newId(), personId: me, dT: ThreadsXML.now(), text: text, parentId: top.id))
            _threadChanged(ws, i)
        }
    }

    /// Resolve thread / Reopen thread: `done` on the top comment.
    func resolveThread(at a: CellAddress, _ resolved: Bool) {
        let ws = sheet
        guard let i = ws.notes.firstIndex(where: { $0.at == a }), let t = ws.notes[i].thread, t.resolved != resolved, !t.comments.isEmpty else { return }
        structural {
            ws.notes[i].thread?.comments[0].done = resolved
            ws.notes[i].thread?.comments[0].raw = nil
            _threadChanged(ws, i)
        }
    }

    /// Delete thread: the comment and every reply, with its legacy note.
    func deleteThread(at a: CellAddress) {
        guard thread(at: a) != nil else { return }
        deleteNote(at: a)
    }

    /// Delete one reply (the top comment's delete is the whole thread's).
    func deleteReply(_ id: String, at a: CellAddress) {
        let ws = sheet
        guard let i = ws.notes.firstIndex(where: { $0.at == a }), let t = ws.notes[i].thread else { return }
        if t.top?.id == id { deleteThread(at: a); return }
        guard let k = t.comments.firstIndex(where: { $0.id == id }) else { return }
        structural {
            ws.notes[i].thread?.comments.remove(at: k)
            _threadChanged(ws, i)
        }
    }

    /// A thread changed: its legacy note follows, and the save rewrites the threaded part.
    private func _threadChanged(_ ws: Worksheet, _ i: Int) {
        guard var t = ws.notes[i].thread else { return }
        t.changed = true
        ws.notes[i].thread = t
        ws.notes[i].text = t.legacyText
        ws.notes[i].edited = true
    }

    /// The comment after (or before) the active cell, row by row; selects it.
    func goToComment(_ step: Int) {
        let cells = threads.map(\.at)
        guard !cells.isEmpty else { onCommand?(.status("This sheet has no comments")); return }
        let next = step > 0 ? cells.first { $0 > active } ?? cells[0] : cells.last { $0 < active } ?? cells[cells.count - 1]
        select(next)
    }
}

// MARK: - The Comments pane

/// Review > Show Comments: every thread on the sheet, row by row. Each shows its cell, who wrote what, and
/// Reply, Resolve (Reopen once resolved) and Delete thread; a click on the cell's name selects it.
final class CommentsPane: StatelessWidget {
    let controller: WorkbookController
    let onReply: (CellAddress) -> Void
    let onClose: () -> Void
    init(controller: WorkbookController, onReply: @escaping (CellAddress) -> Void, onClose: @escaping () -> Void) {
        self.controller = controller; self.onReply = onReply; self.onClose = onClose
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let wb = controller
        let gap: (Double) -> Widget = { SizedBox(width: nil, height: $0, child: nil) }
        var list: [Widget] = [Row(children: [
            Expanded(child: Text("Comments", style: fluent.typography.bodyStrong)),
            Button(key: ValueKey("cmt-new"), onPressed: { [onReply] in onReply(wb.active) }, child: Text("New")),
            Button(key: ValueKey("cmt-close"), onPressed: onClose, child: Text("✕")),
        ]), gap(8)]
        let threads = wb.threads
        if threads.isEmpty { list.append(Text("No comments on this sheet", style: fluent.typography.caption)) }
        for (at, t) in threads {
            let key = at.a1
            var card: [Widget] = [Row(children: [
                Expanded(child: HyperlinkButton(key: ValueKey("cmt-go-\(key)"), onPressed: { wb.select(at) }, child: Text(key))),
                t.resolved ? Text("Resolved", style: fluent.typography.caption) : SizedBox(width: 0, height: 0, child: nil),
            ])]
            for c in t.comments {
                let who = wb.personName(c.personId)
                card.append(Text(who.isEmpty ? "Unknown" : who, style: fluent.typography.bodyStrong))
                card.append(Text(c.text, style: t.resolved ? fluent.typography.caption : fluent.typography.body))
                card.append(gap(4))
            }
            card.append(Row(children: [
                Button(key: ValueKey("cmt-reply-\(key)"), onPressed: t.resolved ? nil : { [onReply] in onReply(at) }, child: Text("Reply")),
                SizedBox(width: 6, height: nil, child: nil),
                Button(key: ValueKey("cmt-resolve-\(key)"), onPressed: { wb.resolveThread(at: at, !t.resolved) },
                       child: Text(t.resolved ? "Reopen" : "Resolve")),
                SizedBox(width: 6, height: nil, child: nil),
                Button(key: ValueKey("cmt-delete-\(key)"), onPressed: { wb.deleteThread(at: at) }, child: Text("Delete thread")),
            ]))
            list.append(ColoredBox(color: at == wb.active ? fluent.accentColor.defaultBrushFor(fluent.brightness).withOpacity(0.10) : Color(0x00000000),
                                   child: Padding(padding: EdgeInsets(all: 6), child: Column(crossAxisAlignment: .stretch, children: card))))
            list.append(gap(8))
        }
        return SizedBox(width: 300, height: nil, child: ColoredBox(color: fluent.scaffoldBackgroundColor,
            child: Padding(padding: EdgeInsets(all: 10), child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: list)))))
    }
}
