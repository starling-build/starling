#if !os(WASI)
import Foundation
import Flutter
import FlutterSwiftBridge
import OfficeText

/// The writing ops (W-AGENT-1 task 5): text, styles, character and paragraph format, lists, page breaks, undo, redo
/// and batch. Each is the controller call the ribbon makes (docs/plans/writer-agent-api.md section 1); nothing here
/// edits the model directly.
extension AgentSession {
    static let editOps: [Op] = [
        Op(name: "text", args: "text, style?, charStyle?, newParagraph?, replace?",
           summary: "type text at the cursor (\\n starts a paragraph); newParagraph starts one first unless the cursor's is empty; style/charStyle style what was typed (a paragraph style also ends a list the new paragraph carried over); a selected range is kept and the text goes after it unless replace is true",
           edits: true) { s, a in try s.text(a) },
        Op(name: "style", args: "style? | charStyle?", summary: "paragraph style (id or name, e.g. Heading1 or \"Heading 1\") or character style on the selection",
           edits: true) { s, a in try s.style(a) },
        Op(name: "format", args: "bold?, italic?, underline?, strike?, size?, font?, color?",
           summary: "character format on the selection (color \"RRGGBB\" or \"auto\")", edits: true) { s, a in try s.format(a) },
        Op(name: "paragraph", args: "align?, spaceBefore?, spaceAfter?, indentLeft?, indentRight?, firstLine?, lineSpacing?, keepNext?, keepLines?, pageBreakBefore?",
           summary: "paragraph format on the selected paragraphs (points; lineSpacing a multiple)", edits: true) { s, a in try s.paragraph(a) },
        Op(name: "list", args: "kind (bullet|numbered|none), level?", summary: "make the selected paragraphs a list, or not; level 0-8",
           edits: true) { s, a in try s.list(a) },
        Op(name: "pageBreak", args: "", summary: "start a new page at the cursor", edits: true) { s, _ in
            s.controller.insertPageBreak()
            return [:]
        },
        Op(name: "undo", args: "", summary: "undo the last op (a batch is one)") { s, _ in
            guard s.controller.canUndo else { throw Failure("nothing to undo") }
            s.controller.undo()
            return [:]
        },
        Op(name: "redo", args: "", summary: "redo what undo took back") { s, _ in
            guard s.controller.canRedo else { throw Failure("nothing to redo") }
            s.controller.redo()
            return [:]
        },
        Op(name: "batch", args: "ops: [request...]", summary: "run requests in order as one undo step; the first failure undoes them all",
           edits: true) { s, a in try s.batch(a) },
    ]

    /// Run `body` inside one controller edit: one undo step. When it throws after changing the document, the step
    /// is undone, so a failed op (or batch) leaves the document as it found it.
    func runAsOneEdit(_ body: () throws -> Reply) throws -> Reply {
        let revision = controller.revision
        var result: Result<Reply, Error>?
        controller.edit { result = Result { try body() } }
        guard let result else { throw Failure("the document is read-only or protected") }
        if case .failure = result, controller.revision != revision { controller.undo() }
        return try result.get()
    }

    // MARK: styles by id or name

    func paragraphStyleId(_ name: String) throws -> String {
        let sheet = controller.document.styles
        if sheet.styles.contains(where: { $0.id == name }) { return name }
        if let s = sheet.styles.first(where: { $0.name.lowercased() == name.lowercased() }) { return s.id }
        throw Failure("no paragraph style \"\(name)\" (info lists them)")
    }

    func characterStyleId(_ name: String) throws -> String {
        let styles = controller.document.characterStyles
        if styles.contains(where: { $0.id == name }) { return name }
        if let s = styles.first(where: { $0.name.lowercased() == name.lowercased() }) { return s.id }
        throw Failure("no character style \"\(name)\"")
    }

    /// Select `from`..`to`, run `body`, and put the caret back at `to`.
    private func over(_ from: RichPosition, _ to: RichPosition, _ body: () -> Void) {
        controller.moveTo(from, extend: false)
        controller.moveTo(to, extend: true)
        body()
        controller.moveTo(to, extend: false)
    }

    // MARK: ops

    func text(_ a: Args) throws -> Reply {
        let text = try a.string("text")
        let style = try a.optionalString("style").map(paragraphStyleId)
        let charStyle = try a.optionalString("charStyle").map(characterStyleId)
        let replace = try a.optionalBool("replace") ?? false
        let c = controller
        // An agent types where it says, it does not type over: a range left selected by `select` or `format` stays,
        // and the text goes after it, unless the request asks to replace it.
        if !c.selection.isCollapsed, !replace { c.moveTo(c.selection.end, extend: false) }
        let carried = c.document.paragraphs[c.document.clamped(c.selection.focus).paragraph].style.list != nil
        var started = false
        if a["newParagraph"] as? Bool == true {
            let here = c.document.clamped(c.selection.focus)
            if !c.selection.isCollapsed || c.document.paragraphs[here.paragraph].length > 0 { c.insertParagraphBreak(); started = true }
        }
        let start = c.selection.start
        c.insertText(text)
        let end = c.selection.focus
        if let style {
            over(start, end) {
                c.setNamedStyle(style)
                // Enter carries the list on into the new paragraph; an agent that names the paragraph's style says what
                // it is, so a list only the paragraph before had goes (a list style brings its own).
                if started, carried, c.document.styles[style]?.paragraph.list == nil { c.applyParagraphStyle { $0.list = nil } }
            }
        }
        if let charStyle, start != end { over(start, end) { c.applyCharacterStyle(charStyle) } }
        c.assignParagraphIDs()
        let ids = (start.paragraph ... end.paragraph).map { Self.idString(c.document.paragraphs[$0].id) }
        return ["para": ids.last!, "paras": ids]
    }

    func style(_ a: Args) throws -> Reply {
        let style = try a.optionalString("style").map(paragraphStyleId)
        let charStyle = try a.optionalString("charStyle").map(characterStyleId)
        guard style != nil || charStyle != nil else { throw Failure("style needs \"style\" or \"charStyle\"") }
        if let style { controller.setNamedStyle(style) }
        if let charStyle { controller.applyCharacterStyle(charStyle) }
        return [:]
    }

    func format(_ a: Args) throws -> Reply {
        let flags: [(String, WritableKeyPath<CharStyle, Bool>)] = [
            ("bold", \.bold), ("italic", \.italic), ("underline", \.underline), ("strike", \.strikethrough),
        ]
        var set: [(WritableKeyPath<CharStyle, Bool>, Bool)] = []
        for (key, path) in flags {
            guard let v = a[key] else { continue }
            guard let on = v as? Bool else { throw Failure("\"\(key)\" must be true or false") }
            set.append((path, on))
        }
        let size = try a.optionalDouble("size")
        if let size, !(1 ... 1638).contains(size) { throw Failure("size \(size) is outside 1...1638 points") }
        let font = try a.optionalString("font")
        var color: Color?? = nil
        if let hex = try a.optionalString("color") { color = .some(try Self.color(hex)) }
        guard !set.isEmpty || size != nil || font != nil || color != nil else {
            throw Failure("format needs one of bold, italic, underline, strike, size, font, color")
        }
        if !set.isEmpty { controller.applyCharStyle { s in for (path, on) in set { s[keyPath: path] = on } } }
        if let size { controller.setFontSize(size) }
        if let font { controller.setFontFamily(font) }
        if let color { controller.setTextColor(color) }
        return [:]
    }

    /// "RRGGBB" (or "#RRGGBB") as an opaque colour; "auto" as nil, the text's automatic colour.
    static func color(_ text: String) throws -> Color? {
        if text.lowercased() == "auto" { return nil }
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, let rgb = Int64(hex, radix: 16) else { throw Failure("color \"\(text)\" is not RRGGBB or auto") }
        return Color(Int64(0xFF00_0000) | rgb)
    }

    func paragraph(_ a: Args) throws -> Reply {
        var f = RichDocumentController.ParagraphFormat()
        var any = false
        if let align = try a.optionalString("align") {
            let all: [String: ParagraphAlignment] = ["left": .left, "center": .center, "right": .right, "justify": .justify]
            guard let v = all[align] else { throw Failure("align is left, center, right or justify") }
            f.alignment = v; any = true
        }
        let numbers: [(String, WritableKeyPath<RichDocumentController.ParagraphFormat, Double?>)] = [
            ("spaceBefore", \.spaceBefore), ("spaceAfter", \.spaceAfter), ("indentLeft", \.indentLeft),
            ("indentRight", \.indentRight), ("firstLine", \.firstLineIndent),
        ]
        for (key, path) in numbers { if let v = try a.optionalDouble(key) { f[keyPath: path] = v; any = true } }
        if let m = try a.optionalDouble("lineSpacing") {
            guard m > 0 else { throw Failure("lineSpacing is a positive multiple (1, 1.15, 2)") }
            f.lineRule = .multiple(m); any = true
        }
        let switches: [(String, WritableKeyPath<RichDocumentController.ParagraphFormat, Bool?>)] = [
            ("keepNext", \.keepNext), ("keepLines", \.keepLines), ("pageBreakBefore", \.pageBreakBefore),
        ]
        for (key, path) in switches {
            guard let v = a[key] else { continue }
            guard let on = v as? Bool else { throw Failure("\"\(key)\" must be true or false") }
            f[keyPath: path] = on; any = true
        }
        guard any else { throw Failure("paragraph needs a format (align, spaceBefore, ...)") }
        controller.setParagraphFormat(f)
        return [:]
    }

    func list(_ a: Args) throws -> Reply {
        let kind = try a.string("kind")
        let level = try a.optionalInt("level")
        if let level, !(0 ... 8).contains(level) { throw Failure("level is 0...8") }
        let c = controller
        let indices = c.document.paragraphIndices(in: c.selection)
        switch kind {
        case "bullet", "numbered":
            let k: ListKind = kind == "bullet" ? .bullet : .numbered
            // toggleList turns the list on for every paragraph unless all already have it (then it would turn it off).
            if !indices.allSatisfy({ c.document.paragraphs[$0].style.list == k }) { c.toggleList(k) }
            if let level { c.setListLevel(level) }
        case "none":
            if level != nil { throw Failure("kind none takes no level") }
            c.applyParagraphStyle { $0.list = nil }
        default:
            throw Failure("kind is bullet, numbered or none")
        }
        return [:]
    }

    func batch(_ a: Args) throws -> Reply {
        guard let requests = a["ops"] as? [Any] else { throw Failure("batch needs \"ops\", a list of requests") }
        var results: [Any] = []
        for (i, item) in requests.enumerated() {
            guard let r = item as? Args else { throw Failure("ops[\(i)] is not an object") }
            let name = (r["op"] as? String) ?? ""
            if ["batch", "open", "undo", "redo"].contains(name) { throw Failure("ops[\(i)]: \(name) cannot run inside a batch") }
            do {
                var reply = try run(r)
                if let id = r["id"] { reply["id"] = id }
                results.append(reply)
            } catch let f as Failure {
                throw Failure("ops[\(i)] (\(name)): \(f.message); nothing in the batch was kept")
            }
        }
        return ["results": results]
    }
}

extension Dictionary where Key == String, Value == Any {
    func optionalDouble(_ key: String) throws -> Double? {
        guard let v = self[key], !(v is NSNull) else { return nil }
        if let d = v as? Double { return d }
        if let n = v as? Int { return Double(n) }
        throw AgentSession.Failure("\"\(key)\" must be a number")
    }
}
#endif
