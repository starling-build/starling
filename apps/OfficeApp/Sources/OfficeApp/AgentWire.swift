#if !os(WASI)
import Foundation

/// The wire half of an agent session, shared by the Sheets and Slides sessions (W-AGENT-5, docs/plans/writer-agent-api.md
/// section 11): one JSON object per line in, one per line out; an error reply never ends the session. The Writer session
/// (`AgentSession`) keeps its own copy of this, which also places the cursor and tracks paragraph ids.
enum AgentWire {
    typealias Args = [String: Any]
    typealias Reply = [String: Any]

    struct Failure: Error { let message: String; init(_ message: String) { self.message = message } }

    /// One op of a Sheets or Slides session: what `--agent --help` and the MCP tool list show, and its body.
    struct Op<S> {
        let name: String
        let args: String
        let summary: String
        /// Changes the document: one undo step.
        var edits = false
        let run: (S, Args) throws -> Reply
    }

    /// A request line in, a reply line out. `run` takes the request and gives the reply fields; it throws `Failure`.
    static func handle(_ line: String, _ run: (Args) throws -> Reply) -> String {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data), let request = object as? Args else {
            return AgentSession.encode(["ok": false, "error": "not a JSON object"], id: nil)
        }
        let id = request["id"]
        do {
            var out = try run(request)
            out["ok"] = true
            return AgentSession.encode(out, id: id)
        } catch let f as Failure {
            return AgentSession.encode(["ok": false, "error": f.message], id: id)
        } catch let f as AgentSession.Failure {
            return AgentSession.encode(["ok": false, "error": f.message], id: id)
        } catch {
            return AgentSession.encode(["ok": false, "error": "\(error)"], id: id)
        }
    }

    static func help<S>(_ title: String, _ ops: [Op<S>]) -> String {
        var lines = [title, "Ops:"]
        for op in ops { lines.append("  \(op.name)(\(op.args)): \(op.summary)") }
        return lines.joined(separator: "\n")
    }

    static func opsJSON<S>(_ ops: [Op<S>]) -> String {
        let table: [[String: Any]] = ops.map { ["name": $0.name, "args": $0.args, "summary": $0.summary, "edits": $0.edits] }
        guard let data = try? JSONSerialization.data(withJSONObject: table, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A colour as RRGGBB (a leading # allowed), as an RGB number.
    static func rgb(_ v: Any?, _ name: String) throws -> UInt32? {
        guard let v, !(v is NSNull) else { return nil }
        guard let s = v as? String else { throw Failure("\"\(name)\" is a colour, RRGGBB") }
        let h = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard h.count == 6, let n = UInt32(h, radix: 16) else { throw Failure("\"\(name)\" is a colour, RRGGBB") }
        return n
    }

    /// A made-up scratch folder for a render or a staged copy of the document.
    static func scratch(_ what: String) throws -> String {
        let dir = NSTemporaryDirectory() + "agent-\(what)-\(ProcessInfo.processInfo.processIdentifier)-\(UInt32.random(in: 0 ... .max))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A JSON scalar as text: a whole number without ".0".
    static func text(_ v: Any) -> String? {
        if let s = v as? String { return s }
        if "\(type(of: v))".contains("Bool"), let b = v as? Bool { return b ? "TRUE" : "FALSE" }
        if let n = v as? Int { return String(n) }
        if let n = v as? Double { return AgentSession.number(n) }
        if let n = v as? NSNumber { return AgentSession.number(n.doubleValue) }
        if v is NSNull { return "" }
        return nil
    }
}
#endif
