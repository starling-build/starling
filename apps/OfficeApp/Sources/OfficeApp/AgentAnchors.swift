#if !os(WASI)
import Foundation
import OfficeText

/// Places in the agent session's wire protocol (docs/plans/writer-agent-api.md section 2). A place is never a raw
/// paragraph index, which shifts on every insert: it is a paragraph's id (`RichParagraph.id`, Word's w14:paraId, kept
/// across edits and saved), a bookmark, a heading's text, or the start or end of the document.
///
///     "start" | "end"
///     {"para":"3F2A91C0"}  {"para":"3F2A91C0","offset":5}  {"para":"3F2A91C0","end":true}
///     {"bookmark":"name"}  {"bookmark":"name","end":true}
///     {"heading":"exact heading text"}  {"heading":"...","end":true}
///     {"table":"<key>","row":0,"col":1}  {"table":"<key>","row":0,"col":1,"end":true}   (a cell, 0-based)
///
/// An id, bookmark or heading that is not there is an error, never a silent fallback to the cursor.
extension AgentSession {
    /// A paragraph id as the protocol prints it: 8 hex digits.
    static func idString(_ id: UInt32) -> String {
        let hex = String(id, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 8 - hex.count)) + hex
    }

    /// The paragraph index whose id `text` names ("3F2A91C0", or "p:3F2A91C0").
    func paragraphIndex(id text: String) throws -> Int {
        let hex = text.hasPrefix("p:") ? String(text.dropFirst(2)) : text
        guard let id = UInt32(hex, radix: 16), id != 0 else { throw Failure("\"\(text)\" is not a paragraph id") }
        guard let i = controller.document.paragraphs.firstIndex(where: { $0.id == id }) else {
            throw Failure("no paragraph \(text) (deleted, or from another document)")
        }
        return i
    }

    /// The position an anchor names.
    func resolve(_ anchor: Any) throws -> RichPosition {
        let paras = controller.document.paragraphs
        let last = RichPosition(paragraph: paras.count - 1, offset: paras[paras.count - 1].length)
        if let s = anchor as? String {
            switch s {
            case "start": return .start
            case "end": return last
            default: throw Failure("unknown place \"\(s)\" (\"start\", \"end\" or an object)")
            }
        }
        guard let a = anchor as? Args else { throw Failure("a place is \"start\", \"end\" or an object") }
        let atEnd = a["end"] as? Bool == true
        if let id = a["para"] {
            guard let id = id as? String else { throw Failure("\"para\" must be a string") }
            let i = try paragraphIndex(id: id)
            if atEnd { return RichPosition(paragraph: i, offset: paras[i].length) }
            let offset = try a.optionalInt("offset") ?? 0
            guard (0 ... paras[i].length).contains(offset) else {
                throw Failure("offset \(offset) is outside paragraph \(id) (0...\(paras[i].length))")
            }
            return RichPosition(paragraph: i, offset: offset)
        }
        if let name = a["bookmark"] {
            guard let name = name as? String else { throw Failure("\"bookmark\" must be a string") }
            guard let b = controller.bookmarkEntries().first(where: { $0.name == name }) else { throw Failure("no bookmark \"\(name)\"") }
            return controller.document.clamped(atEnd ? b.end : b.start)
        }
        if let text = a["heading"] {
            guard let text = text as? String else { throw Failure("\"heading\" must be a string") }
            let hits = controller.outlineHeadings().filter { $0.text == text }
            guard let hit = hits.first else { throw Failure("no heading \"\(text)\"") }
            guard hits.count == 1 else { throw Failure("\(hits.count) headings read \"\(text)\": address one by \"para\"") }
            return RichPosition(paragraph: hit.index, offset: atEnd ? paras[hit.index].length : 0)
        }
        if a["table"] != nil {
            let cell = try cellParagraphs(a)
            let last = cell[cell.count - 1]
            return atEnd ? RichPosition(paragraph: last, offset: paras[last].length) : RichPosition(paragraph: cell[0], offset: 0)
        }
        throw Failure("a place needs \"para\", \"bookmark\", \"heading\" or \"table\"")
    }

    /// Move the cursor where a request says, before its op runs: `at` (a caret) or `from` + `to` (a range).
    func placeCursor(_ request: Args) throws {
        if let at = request["at"] {
            guard request["from"] == nil, request["to"] == nil else { throw Failure("give \"at\" or \"from\"/\"to\", not both") }
            controller.moveTo(try resolve(at), extend: false)
        } else if let from = request["from"] {
            guard let to = request["to"] else { throw Failure("\"from\" needs \"to\"") }
            let a = try resolve(from), b = try resolve(to)
            controller.moveTo(a, extend: false)
            controller.moveTo(b, extend: true)
        } else if request["to"] != nil {
            throw Failure("\"to\" needs \"from\"")
        }
    }

    /// Where the cursor is, as the protocol names it: the focus's paragraph id and offset, and the range's other end
    /// when there is one.
    func cursorReply() -> Reply {
        let doc = controller.document
        func place(_ p: RichPosition) -> Reply {
            let p = doc.clamped(p)
            return ["para": Self.idString(doc.paragraphs[p.paragraph].id), "offset": p.offset]
        }
        var out = place(controller.selection.focus)
        if !controller.selection.isCollapsed { out["anchor"] = place(controller.selection.anchor) }
        return out
    }
}

extension Dictionary where Key == String, Value == Any {
    func optionalInt(_ key: String) throws -> Int? {
        guard let v = self[key], !(v is NSNull) else { return nil }
        if let n = v as? Int { return n }
        if let d = v as? Double, d == d.rounded() { return Int(d) }
        throw AgentSession.Failure("\"\(key)\" must be a whole number")
    }
}
#endif
