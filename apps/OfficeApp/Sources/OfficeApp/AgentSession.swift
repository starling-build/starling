#if !os(WASI)
import Foundation
import Flutter
import FlutterSwiftBridge
import OfficeText

/// An agent writes a Writer document through the app's own model and commands (W-AGENT-1, design in
/// docs/plans/writer-agent-api.md). One JSON object per line in, one per line out, in order:
///
///     {"id":1,"op":"text","text":"Starling Office","style":"Title"}
///     {"id":1,"ok":true,"para":"3F2A91C0"}
///
/// Every op is a thin call to what the ribbon or a dialog already calls on `RichDocumentController`. Errors are
/// `{"id":n,"ok":false,"error":"..."}` and never end the session. `OfficeApp --agent [file]` loops stdin through
/// `handle(_:)`; the unit tests call it directly. (Native only: the stdin loop and Foundation's JSON.)
final class AgentSession {
    let controller: RichDocumentController
    /// The page setup the document is laid out, saved and printed with (the window's `session.pageSetup`).
    var pageSetup: PageSetup
    /// The file the session opened or last saved, if any.
    private(set) var path: String?
    let theme: RichTextTheme

    init(document: RichDocument? = nil, pageSetup: PageSetup = .letter, theme: RichTextTheme = headlessWordTheme()) {
        var doc = document ?? WordDesign.blank(defaultLine: nil)
        doc.assignParagraphIDs()
        controller = RichDocumentController(document: doc)
        self.pageSetup = pageSetup
        self.theme = theme
    }

    /// A session over a document the window already shows: its own controller, so every op is an ordinary edit the
    /// user sees at once and can undo (the running app's agent endpoint, `AgentSocketServer`).
    init(controller: RichDocumentController, pageSetup: PageSetup, theme: RichTextTheme = headlessWordTheme()) {
        self.controller = controller
        self.pageSetup = pageSetup
        self.theme = theme
    }

    // MARK: Protocol

    struct Failure: Error { let message: String; init(_ message: String) { self.message = message } }

    typealias Args = [String: Any]
    typealias Reply = [String: Any]

    /// One op: its name, the arguments it takes (for `--agent --help` and the MCP schema), what it does, and its body.
    struct Op {
        let name: String
        let args: String
        let summary: String
        /// An op that changes the document runs inside one controller edit: one undo step, and none of it kept when
        /// it fails part way.
        var edits = false
        let run: (AgentSession, Args) throws -> Reply
    }

    /// Every op the session knows, in the order `--agent --help` lists them.
    static let ops: [Op] = [
        Op(name: "open", args: "path", summary: "open a .docx (or any file Writer reads); the history starts empty") { s, a in
            try s.open(try a.string("path"))
        },
        Op(name: "info", args: "", summary: "page count, word count, paragraph count, page setup, paragraph styles") { s, _ in
            s.info()
        },
        Op(name: "save", args: "path?, pdf?", summary: "save as .docx (path, default the opened file) and/or PDF (pdf)") { s, a in
            try s.save(path: a.optionalString("path"), pdf: a.optionalString("pdf"))
        },
        Op(name: "select", args: "at | from, to?", summary: "move the cursor (at, or from alone) or select a range (from and to); replies with the selected text") { s, _ in
            ["text": s.controller.selectedText]
        },
    ] + editOps + readOps + objectOps + drawingOps + tableOps + pageOps

    static let opsByName: [String: Op] = Dictionary(uniqueKeysWithValues: ops.map { ($0.name, $0) })

    /// The op table as text: what `OfficeApp --agent --help` prints.
    static var help: String {
        var lines = ["OfficeApp --agent [file.docx]: one JSON object per stdin line, {\"id\":n,\"op\":name,...}; one reply per line.",
                     "Ops:"]
        for op in ops { lines.append("  \(op.name)(\(op.args)): \(op.summary)") }
        return lines.joined(separator: "\n")
    }

    /// The same table as JSON, one object per op (name, args, summary, edits): what `OfficeApp --agent --ops-json` prints
    /// and the MCP wrapper (build/office-mcp.py) builds its tools from, so the two can never list different ops.
    static var opsJSON: String {
        let table: [[String: Any]] = ops.map { ["name": $0.name, "args": $0.args, "summary": $0.summary, "edits": $0.edits] }
        guard let data = try? JSONSerialization.data(withJSONObject: table, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// One request line in, one reply line out. Never throws: a bad line is an error reply.
    func handle(_ line: String) -> String {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data), let request = object as? Args else {
            return Self.encode(["ok": false, "error": "not a JSON object"], id: nil)
        }
        let id = request["id"]
        do {
            let reply = try run(request)
            var out = reply
            out["ok"] = true
            return Self.encode(out, id: id)
        } catch let f as Failure {
            return Self.encode(["ok": false, "error": f.message], id: id)
        } catch {
            return Self.encode(["ok": false, "error": "\(error)"], id: id)
        }
    }

    /// Run one request (the object, `op` and its arguments) and give its reply fields; throws `Failure`.
    func run(_ request: Args) throws -> Reply {
        let name = try request.string("op")
        guard let op = Self.opsByName[name] else { throw Failure("unknown op \"\(name)\"") }
        try placeCursor(request)
        let before = Set(controller.document.paragraphs.map(\.id))
        var reply = op.edits ? try runAsOneEdit { try op.run(self, request) } : try op.run(self, request)
        controller.assignParagraphIDs()
        syncPageSetup()
        // Every reply says where the cursor is now, and which paragraphs the op made (new ids, in document order),
        // so an agent never has to count paragraphs. `open` replaces the document, so nothing there is "made".
        if reply["cursor"] == nil { reply["cursor"] = cursorReply() }
        if name != "open" {
            let made = controller.document.paragraphs.filter { !before.contains($0.id) }.map { Self.idString($0.id) }
            if !made.isEmpty { reply["made"] = made }
        }
        return reply
    }

    /// The reply as one line: `id` first, `ok` next, the rest by key.
    static func encode(_ reply: Reply, id: Any?) -> String {
        func json(_ v: Any) -> String {
            guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]),
                  let s = String(data: d, encoding: .utf8) else { return "null" }
            return s
        }
        var parts: [String] = []
        parts.append("\"id\":" + (id.map(json) ?? "null"))
        if let ok = reply["ok"] { parts.append("\"ok\":" + json(ok)) }
        for key in reply.keys.sorted() where key != "ok" && key != "id" { parts.append(json(key) + ":" + json(reply[key]!)) }
        return "{" + parts.joined(separator: ",") + "}"
    }

    // MARK: Ops: open, info, save

    func open(_ file: String) throws -> Reply {
        let opened: OpenedDocument
        do { opened = try OfficeFormats.read(file) } catch { throw Failure("cannot open \(file): \(error)") }
        var doc = opened.document
        doc.assignParagraphIDs()
        controller.load(doc)
        pageSetup = opened.pageSetup ?? .letter
        path = file
        return ["paragraphs": doc.paragraphs.count]
    }

    /// The document laid out as the window and the PDF lay it out.
    func layout() -> RichLayout {
        let layout = RichLayout(theme: theme, paragraphCount: controller.document.paragraphs.count)
        layout.pageSetup = pageSetup
        layout.width = pageSetup.columnWidth * theme.pixelsPerPoint
        layout.ensureLaidOut(controller.document)
        return layout
    }

    func info() -> Reply {
        let doc = controller.document
        let setup: Reply = ["width": pageSetup.width, "height": pageSetup.height,
                            "marginTop": pageSetup.marginTop, "marginBottom": pageSetup.marginBottom,
                            "marginLeft": pageSetup.marginLeft, "marginRight": pageSetup.marginRight]
        let styles: [Reply] = doc.styles.styles.map { ["id": $0.id, "name": $0.name] }
        return ["pageCount": layout().pageCount, "wordCount": doc.wordCount, "paragraphs": doc.paragraphs.count,
                "pageSetup": setup, "styles": styles]
    }

    func save(path docx: String?, pdf: String?) throws -> Reply {
        guard docx != nil || pdf != nil || path != nil else { throw Failure("save needs a path (the session opened no file)") }
        var reply: Reply = [:]
        if let file = docx ?? (pdf == nil ? path : nil) {
            do { try OfficeFormats.write(controller.document, to: file, pageSetup: pageSetup) } catch {
                throw Failure("cannot save \(file): \(error)")
            }
            path = file
            reply["path"] = file
        }
        if let pdf {
            guard PdfExport.write(controller.document, pageSetup: pageSetup, theme: theme, to: pdf,
                                  title: (pdf as NSString).lastPathComponent) else { throw Failure("cannot write PDF \(pdf)") }
            reply["pdf"] = pdf
        }
        return reply
    }
}

extension Dictionary where Key == String, Value == Any {
    /// A required string argument; a `Failure` names it when it is missing or not a string.
    func string(_ key: String) throws -> String {
        guard let v = self[key] else { throw AgentSession.Failure("missing \"\(key)\"") }
        guard let s = v as? String else { throw AgentSession.Failure("\"\(key)\" must be a string") }
        return s
    }

    func optionalString(_ key: String) throws -> String? {
        guard let v = self[key], !(v is NSNull) else { return nil }
        guard let s = v as? String else { throw AgentSession.Failure("\"\(key)\" must be a string") }
        return s
    }
}
#endif
