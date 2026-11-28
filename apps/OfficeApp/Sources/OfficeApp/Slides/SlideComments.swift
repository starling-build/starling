import Foundation

// S-CO-1: comments on a slide, as PowerPoint's Comments pane shows them.
// A slide nobody commented on here keeps its comment parts byte for byte (PptxWriter carries them);
// once a comment is added, answered, resolved or deleted, the slide's threads are written fresh,
// as PowerPoint writes them now: one modern part (p188:cmLst) per slide and the deck's authors.xml.

/// One comment or reply.
struct SlideComment: Equatable {
    /// "{GUID}", as PowerPoint names comments and replies.
    var id: String
    /// The author's "{GUID}" in authors.xml.
    var authorId: String
    var author: String
    var initials: String
    /// Local time, "2025-11-17T13:30:15.959".
    var created: String
    /// Paragraphs joined by "\n".
    var text: String
}

/// A comment with its replies, anchored to the slide or to one shape on it.
struct SlideCommentThread: Equatable {
    var top: SlideComment
    var replies: [SlideComment] = []
    var resolved = false
    /// The shape it is on (ShapeState.id); nil for the slide.
    var shapeId: Int? = nil
    /// The file's own anchor element (a modern thread as read), kept when its shape is still there;
    /// its slide and shape ids are rewritten on save.
    var anchorXML: String? = nil
    /// Where the marker sits, in EMU from the slide's top left.
    var x: Int64 = 0
    var y: Int64 = 0
}

enum SlideComments {
    static let relType = "http://schemas.microsoft.com/office/2018/10/relationships/comments"
    static let contentType = "application/vnd.ms-powerpoint.comments+xml"
    static let authorsRelType = "http://schemas.microsoft.com/office/2018/10/relationships/authors"
    static let authorsContentType = "application/vnd.ms-powerpoint.authors+xml"
    static let p188 = "http://schemas.microsoft.com/office/powerpoint/2018/8/main"
    static let pc = "http://schemas.microsoft.com/office/powerpoint/2013/main/command"
    static let ac = "http://schemas.microsoft.com/office/drawing/2013/main/command"

    // MARK: Reading

    private static func local(_ n: String) -> Substring {
        n.firstIndex(of: ":").map { n[n.index(after: $0)...] } ?? Substring(n)
    }
    private static func child(_ n: XNode, _ name: String) -> XNode? { n.children.first { local($0.name) == name } }
    private static func children(_ n: XNode, _ name: String) -> [XNode] { n.children.filter { local($0.name) == name } }

    /// The text of a DrawingML body: its paragraphs' runs, one line each.
    private static func bodyText(_ body: XNode) -> String {
        children(body, "p").map { p in
            func runs(_ n: XNode) -> String {
                n.children.map { c in local(c.name) == "t" ? c.text : local(c.name) == "br" ? "\n" : runs(c) }.joined()
            }
            return runs(p)
        }.joined(separator: "\n")
    }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "\t" })
        let letters = words.prefix(3).compactMap { $0.first.map(String.init) }.joined()
        return letters.isEmpty ? "A" : letters.uppercased()
    }

    /// A stable "{GUID}" for something the file names only by number (a legacy author or comment).
    static func legacyGuid(_ kind: Int, _ a: Int, _ b: Int) -> String {
        func hex(_ v: Int, _ width: Int) -> String {
            let s = String(v, radix: 16, uppercase: true)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        return "{\(hex(kind, 8))-0000-4000-8000-\(hex(a, 4))\(hex(b, 8))}"
    }

    /// The authors a deck names: modern ones by id, legacy ones by their number.
    static func authors(_ p: PptxPackage) -> (modern: [String: (name: String, initials: String)], legacy: [Int: (name: String, initials: String)]) {
        var modern = [String: (name: String, initials: String)](), legacy = [Int: (name: String, initials: String)]()
        let pres = p.rels("").first { $0.kind == "officeDocument" }?.target ?? "ppt/presentation.xml"
        for r in p.rels(pres) where !r.external {
            guard let root = p.xml(r.target) else { continue }
            if r.kind == "authors" {
                for a in children(root, "author") {
                    if let id = a["id"] { modern[id] = (a["name"] ?? "", a["initials"] ?? "") }
                }
            } else if r.kind == "commentAuthors" {
                for a in children(root, "cmAuthor") {
                    if let id = Int(a["id"] ?? "") { legacy[id] = (a["name"] ?? "", a["initials"] ?? "") }
                }
            }
        }
        return (modern, legacy)
    }

    /// The threads on a slide part, modern and legacy, in the file's order. `fileIds` maps a shape's file id
    /// (cNvPr id) to the slide's ShapeState id, so an anchored thread follows its shape.
    static func read(_ p: PptxPackage, slidePart: String, fileIds: [Int: Int]) -> [SlideCommentThread] {
        let who = authors(p)
        var out: [SlideCommentThread] = []
        for r in p.rels(slidePart) where r.kind == "comments" && !r.external {
            guard let root = p.xml(r.target) else { continue }
            if r.type.containsSubstring("/2018/10/") {
                for cm in children(root, "cm") {
                    func comment(_ n: XNode) -> SlideComment {
                        let aid = n["authorId"] ?? ""
                        let a = who.modern[aid]
                        return SlideComment(id: n["id"] ?? legacyGuid(3, 0, out.count), authorId: aid, author: a?.name ?? "",
                                            initials: a?.initials ?? "", created: n["created"] ?? "",
                                            text: child(n, "txBody").map(bodyText) ?? "")
                    }
                    var t = SlideCommentThread(top: comment(cm))
                    t.resolved = cm["status"] == "resolved"
                    t.replies = child(cm, "replyLst").map { children($0, "reply").map(comment) } ?? []
                    if let pos = child(cm, "pos") { t.x = Int64(pos["x"] ?? "") ?? 0; t.y = Int64(pos["y"] ?? "") ?? 0 }
                    if let anchor = cm.children.first(where: { $0.name.hasSuffix("MkLst") }) {
                        t.anchorXML = PptxXML.serialize(anchor, declaringFrom: root)
                        if let sp = anchor.children.first(where: { local($0.name) == "spMk" }), let id = Int(sp["id"] ?? "") {
                            t.shapeId = fileIds[id]
                            if t.shapeId == nil { t.anchorXML = nil }
                        }
                    }
                    out.append(t)
                }
            } else {
                // Legacy: p:cm by author number and index; a reply names its parent in p15:threadingInfo.
                var byKey = [String: Int]()
                for cm in children(root, "cm") {
                    let aid = Int(cm["authorId"] ?? "") ?? 0, idx = Int(cm["idx"] ?? "") ?? 0
                    let a = who.legacy[aid]
                    let text = child(cm, "text")?.text ?? ""
                    let c = SlideComment(id: legacyGuid(2, aid, idx), authorId: legacyGuid(1, 0, aid), author: a?.name ?? "",
                                         initials: a?.initials ?? "", created: legacyToUTC(cm["dt"] ?? ""), text: text)
                    let parent = cm.descendants("p15:parentCm").first ?? cm.descendant("p15:parentCm")
                    if let parent, let k = byKey["\(parent["authorId"] ?? "")/\(parent["idx"] ?? "")"] {
                        out[k].replies.append(c)
                        continue
                    }
                    var t = SlideCommentThread(top: c)
                    if let pos = child(cm, "pos") {
                        // Legacy positions are in 1/576 inch.
                        t.x = Int64((Double(pos["x"] ?? "") ?? 0) * 1587.5)
                        t.y = Int64((Double(pos["y"] ?? "") ?? 0) * 1587.5)
                    }
                    byKey["\(aid)/\(idx)"] = out.count
                    out.append(t)
                }
            }
        }
        return out
    }

    // MARK: Writing

    static func newGuid() -> String { "{" + UUID().uuidString.uppercased() + "}" }

    /// UTC with milliseconds and no zone suffix, as PowerPoint stamps a modern comment's `created`.
    static func now() -> String { stamp(Date(), ms: nil) }

    static func stamp(_ date: Date, ms: String?) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        func p(_ n: Int?, _ w: Int = 2) -> String { let s = String(n ?? 0); return String(repeating: "0", count: max(0, w - s.count)) + s }
        return "\(p(c.year, 4))-\(p(c.month))-\(p(c.day))T\(p(c.hour)):\(p(c.minute)):\(p(c.second)).\(ms ?? p((c.nanosecond ?? 0) / 1_000_000, 3))"
    }

    /// A legacy `p:cm dt` is local time with no zone; a modern `created` is UTC. PowerPoint converts with the
    /// machine's offset NOW, not the offset in force on that date (lab comments2, a UTC-8 box in November:
    /// dt 2007-10-23T09:17:10, a daylight-time date at UTC-7, became created 17:17:10, eight hours on).
    /// A stamp that does not parse, or already carries a zone, is kept as it is.
    static func legacyToUTC(_ dt: String, zone: TimeZone = .current, now: Date = Date()) -> String {
        let s = Array(dt)
        guard s.count >= 19, s[4] == "-", s[7] == "-", s[10] == "T", s[13] == ":", s[16] == ":",
              let y = Int(String(s[0..<4])), let mo = Int(String(s[5..<7])), let d = Int(String(s[8..<10])),
              let h = Int(String(s[11..<13])), let mi = Int(String(s[14..<16])), let se = Int(String(s[17..<19])) else { return dt }
        var frac: String? = nil
        if s.count > 19 {
            guard s[19] == ".", s[20...].allSatisfy({ $0.isNumber }) else { return dt }
            frac = String(s[20...])
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let wall = cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: se)) else { return dt }
        return stamp(wall.addingTimeInterval(-Double(zone.secondsFromGMT(for: now))), ms: frac)
    }

    /// The slide's p14:creationId, which PowerPoint names it by in a comment anchor.
    static func creationId(_ extLst: String?) -> UInt32? {
        guard let ext = extLst, let r = ext.rangeOfSubstring("creationId ") ?? ext.rangeOfSubstring("creationId val") else { return nil }
        let rest = ext[r.lowerBound...]
        guard let v = rest.rangeOfSubstring("val=\"") else { return nil }
        let digits = rest[v.upperBound...].prefix { $0.isNumber }
        return UInt32(digits)
    }

    private static func body(_ text: String) -> String {
        let paras = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.isEmpty ? "<a:p><a:endParaRPr lang=\"en-US\"/></a:p>"
                : "<a:p><a:r><a:rPr lang=\"en-US\"/><a:t>\(PptxXML.escape(String(line), attribute: false))</a:t></a:r></a:p>"
        }
        return "<p188:txBody><a:bodyPr/><a:lstStyle/>\(paras.joined())</p188:txBody>"
    }

    /// The slide's threads as one modern part. Returns the part name and the slide's extLst
    /// (old comment pointers gone, a creation id if it lacked one, and the pointer to this part).
    static func write(_ threads: [SlideCommentThread], slideId: Int, extLst: String?, shapeIds: [Int: Int],
                      into b: inout PackageBuilder) -> (part: String, extLst: String) {
        var ext = Pptx.relinkComments(extLst, [:]) ?? ""
        var cId = creationId(ext)
        if cId == nil {
            // A stable id for a slide that had none, from its first comment.
            var h: UInt32 = 2166136261
            for byte in (threads.first?.top.id ?? "\(slideId)").utf8 { h = (h ^ UInt32(byte)) &* 16777619 }
            cId = h
            let own = "<p:ext uri=\"{BB962C8B-B14F-4D97-AF65-F5344CB8AC3E}\"><p14:creationId xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" val=\"\(h)\"/></p:ext>"
            ext = ext.isEmpty ? "<p:extLst>\(own)</p:extLst>" : ext.replacingAll("</p:extLst>", with: own + "</p:extLst>")
        }
        let c = cId ?? 0
        let sldMk = "<pc:sldMk xmlns:pc=\"\(pc)\" cId=\"\(c)\" sldId=\"\(slideId)\"/>"
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p188:cmLst xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p188=\"\(p188)\">"
        for t in threads {
            let shape = t.shapeId.flatMap { shapeIds[$0] }
            var anchor: String
            if let kept = t.anchorXML, shape != nil || t.shapeId == nil, let s = kept.rangeOfSubstring("<pc:sldMk"),
               let e = kept[s.upperBound...].rangeOfSubstring("/>") {
                anchor = String(kept[..<s.lowerBound]) + sldMk + String(kept[e.upperBound...])
                if let shape { anchor = _setSpMkId(anchor, shape) }
            } else if let shape {
                anchor = "<ac:deMkLst xmlns:ac=\"\(ac)\"><pc:docMk xmlns:pc=\"\(pc)\"/>\(sldMk)<ac:spMk id=\"\(shape)\"/></ac:deMkLst>"
            } else {
                anchor = "<pc:sldMkLst xmlns:pc=\"\(pc)\"><pc:docMk/><pc:sldMk cId=\"\(c)\" sldId=\"\(slideId)\"/></pc:sldMkLst>"
            }
            func attrs(_ m: SlideComment) -> String {
                "id=\"\(PptxXML.escape(m.id, attribute: true))\" authorId=\"\(PptxXML.escape(m.authorId, attribute: true))\""
            }
            xml += "<p188:cm \(attrs(t.top))\(t.resolved ? " status=\"resolved\"" : "") created=\"\(PptxXML.escape(t.top.created, attribute: true))\">"
            xml += anchor + "<p188:pos x=\"\(t.x)\" y=\"\(t.y)\"/>"
            if !t.replies.isEmpty {
                xml += "<p188:replyLst>"
                for r in t.replies {
                    xml += "<p188:reply \(attrs(r)) created=\"\(PptxXML.escape(r.created, attribute: true))\">\(body(r.text))</p188:reply>"
                }
                xml += "</p188:replyLst>"
            }
            xml += body(t.top.text) + "</p188:cm>"
        }
        xml += "</p188:cmLst>"
        let part = "ppt/comments/modernComment_\(String(slideId, radix: 16, uppercase: true))_\(String(c, radix: 16, uppercase: true)).xml"
        b.add(part, xml, type: contentType)
        let pointer = "<p:ext uri=\"{6950BFC3-D8DA-4A85-94F7-54DA5524770B}\"><p188:commentRel xmlns:p188=\"\(p188)\" r:id=\"rIdCmt1\"/></p:ext>"
        ext = ext.replacingAll("</p:extLst>", with: pointer + "</p:extLst>")
        return (part, ext)
    }

    private static func _setSpMkId(_ anchor: String, _ id: Int) -> String {
        guard let s = anchor.rangeOfSubstring("spMk id=\""), let e = anchor[s.upperBound...].firstIndex(of: "\"") else { return anchor }
        return String(anchor[..<s.upperBound]) + "\(id)" + String(anchor[e...])
    }

    /// The deck's authors.xml with every author the written threads name: the file's own part (already
    /// copied into `b`) gains the missing ones; a deck without one gets ppt/authors.xml and its relationship.
    static func writeAuthors(_ slides: [SlideState], presPart: String, presRels: inout [Rel], into b: inout PackageBuilder) {
        var needed: [(id: String, name: String, initials: String)] = []
        var seen = Set<String>()
        for s in slides {
            for t in s.comments ?? [] {
                for m in [t.top] + t.replies where !m.authorId.isEmpty && seen.insert(m.authorId).inserted {
                    needed.append((m.authorId, m.author, m.initials))
                }
            }
        }
        guard !needed.isEmpty else { return }
        let existing = presRels.first { $0.type == authorsRelType }
        let partName = existing.map { Pptx.resolve($0.target, from: presPart) } ?? "ppt/authors.xml"
        var xml = b.parts[partName].map { String(decoding: $0, as: UTF8.self) }
            ?? "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p188:authorLst xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p188=\"\(p188)\"></p188:authorLst>"
        if xml.hasSuffix("/>") || xml.containsSubstring("<p188:authorLst/>") {
            xml = xml.replacingAll("<p188:authorLst/>", with: "<p188:authorLst></p188:authorLst>")
        }
        var add = ""
        for a in needed where !xml.containsSubstring("id=\"\(a.id)\"") {
            let name = PptxXML.escape(a.name, attribute: true)
            add += "<p188:author id=\"\(a.id)\" name=\"\(name)\" initials=\"\(PptxXML.escape(a.initials, attribute: true))\" userId=\"\(name)\" providerId=\"None\"/>"
        }
        guard !add.isEmpty, let end = xml.rangeOfSubstring("</p188:authorLst>") else { return }
        xml.insert(contentsOf: add, at: end.lowerBound)
        b.add(partName, xml, type: authorsContentType)
        if existing == nil {
            presRels.append(Rel(id: "rIdAuthors", type: authorsRelType, target: Pptx.relative(partName, from: presPart)))
        }
    }
}

// MARK: - Editing

extension DeckController {
    /// The threads on slide `i`: as edited here, or as the file has them.
    func commentThreads(_ i: Int) -> [SlideCommentThread] {
        guard slides.indices.contains(i) else { return [] }
        let slide = slides[i]
        if let c = slide.comments { return c }
        guard let package, let part = slide.carryPart else { return [] }
        var fileIds = [Int: Int]()
        for s in slide.shapes { if let f = s.fileId { fileIds[f] = s.id } }
        return SlideComments.read(package, slidePart: part, fileIds: fileIds)
    }

    /// How many threads the deck holds, every slide counted.
    var commentCount: Int { slides.indices.reduce(0) { $0 + commentThreads($1).count } }

    private func _me() -> (id: String, name: String, initials: String) {
        let name = PdfExport.authorName().isEmpty ? "Author" : PdfExport.authorName()
        // The same person keeps the same id: one the deck already gives them, else one made once per run.
        for i in slides.indices {
            for t in commentThreads(i) {
                for m in [t.top] + t.replies where m.author == name && !m.authorId.hasPrefix("{00000001-") { return (m.authorId, name, m.initials) }
            }
        }
        if let package {
            if let hit = SlideComments.authors(package).modern.first(where: { $0.value.name == name }) {
                return (hit.key, name, hit.value.initials)
            }
        }
        if DeckController._myAuthorId == nil { DeckController._myAuthorId = SlideComments.newGuid() }
        return (DeckController._myAuthorId!, name, SlideComments.initials(name))
    }
    nonisolated(unsafe) static var _myAuthorId: String? = nil

    private func _comment(_ text: String) -> SlideComment {
        let me = _me()
        return SlideComment(id: SlideComments.newGuid(), authorId: me.id, author: me.name, initials: me.initials,
                            created: SlideComments.now(), text: text)
    }

    private func _editComments(_ i: Int, _ edit: (inout [SlideCommentThread]) -> Void) {
        guard slides.indices.contains(i) else { return }
        var threads = commentThreads(i)
        let before = threads
        edit(&threads)
        guard threads != before else { return }
        _checkpoint()
        slides[i].comments = threads
        _changed()
    }

    /// A new comment on the current slide, on the selected shape if there is one. Returns its index.
    @discardableResult
    func newComment(_ text: String) -> Int? {
        let text = text.trimmedSpaces
        guard !text.isEmpty, slides.indices.contains(current) else { return nil }
        var t = SlideCommentThread(top: _comment(text))
        if let shape = selection.first, slides[current].shapes.contains(where: { $0 === shape }) {
            t.shapeId = shape.id
            t.x = Int64((shape.frame.left + shape.frame.width) * 12700)
            t.y = Int64(shape.frame.top * 12700)
        }
        var at: Int? = nil
        _editComments(current) { $0.append(t); at = $0.count - 1 }
        return at
    }

    func replyComment(slide i: Int, thread k: Int, _ text: String) {
        let text = text.trimmedSpaces
        guard !text.isEmpty else { return }
        let c = _comment(text)
        _editComments(i) { if $0.indices.contains(k) { $0[k].replies.append(c) } }
    }

    func resolveComment(slide i: Int, thread k: Int, _ resolved: Bool) {
        _editComments(i) { if $0.indices.contains(k) { $0[k].resolved = resolved } }
    }

    func deleteComment(slide i: Int, thread k: Int) {
        _editComments(i) { if $0.indices.contains(k) { $0.remove(at: k) } }
    }

    func deleteReply(slide i: Int, thread k: Int, reply r: Int) {
        _editComments(i) { if $0.indices.contains(k), $0[k].replies.indices.contains(r) { $0[k].replies.remove(at: r) } }
    }

    func editComment(slide i: Int, thread k: Int, reply r: Int?, _ text: String) {
        let text = text.trimmedSpaces
        guard !text.isEmpty else { return }
        _editComments(i) {
            guard $0.indices.contains(k) else { return }
            if let r { if $0[k].replies.indices.contains(r) { $0[k].replies[r].text = text } } else { $0[k].top.text = text }
        }
    }

    /// Review > Delete > Delete All Comments on This Slide.
    func deleteSlideComments() { _editComments(current) { $0.removeAll() } }

    /// Review > Delete > Delete All Comments in This Presentation.
    func deleteAllComments() {
        let hit = slides.indices.filter { !commentThreads($0).isEmpty }
        guard !hit.isEmpty else { return }
        _checkpoint()
        for i in hit { slides[i].comments = [] }
        _changed()
    }

    /// Review > Previous / Next: the nearest slide (wrapping) that has comments. Returns it, or nil.
    @discardableResult
    func goToComment(forward: Bool) -> Int? {
        let n = slides.count
        guard n > 0 else { return nil }
        for step in 1...n {
            let i = ((current + (forward ? step : -step)) % n + n) % n
            if !commentThreads(i).isEmpty {
                current = i
                return i
            }
        }
        return nil
    }
}

extension String {
    /// Leading and trailing spaces, tabs and line breaks gone (web-safe: no Foundation trimming).
    var trimmedSpaces: String {
        let ws: (Character) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard let s = firstIndex(where: { !ws($0) }), let e = lastIndex(where: { !ws($0) }) else { return "" }
        return String(self[s...e])
    }
}
