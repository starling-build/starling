// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// SmartArt as something the user edits. A diagram's content is its data part (`dgm:dataModel`): the text
// points and the parent-of connections that make them a hierarchy. Every edit here — a node's text, a node
// added, removed, promoted or demoted — is made to that data and nothing else, so the file keeps the
// layout, colours and style it had, and PowerPoint, which lays a diagram out afresh from its data, shows
// the new content. The edits are framed as an outline (the Text pane's bullet list): each node a line at a
// depth, its parent the nearest line above it one level up.

import Foundation
import Flutter
import FlutterSwiftBridge

/// Where a node of the drawn diagram is: a box, in points from the diagram's frame, and the data point whose
/// text it shows. A click there edits that point.
struct SmartArtHit: Equatable {
    var rect: Rect
    var point: String
}

/// One line of a diagram's outline: a node, how deep it sits (0 = under the document) and its paragraphs.
struct SmartArtLine: Equatable {
    var id: String
    var depth: Int
    var text: [String]
}

/// A SmartArt's editable state. Immutable: an edit makes a new one, so an undo snapshot keeps the old.
final class SmartArtDoc: Equatable {
    /// The slide part the diagram's relationships resolve from, and its data and drawing parts there.
    let slidePart: String
    let dataPart: String
    let drawingPart: String?
    /// The data part as it stands now.
    let data: String
    /// The drawing part with its text brought up to date, or nil when the edits changed the hierarchy and the
    /// cached drawing no longer matches (the data then stops naming it, and the diagram is laid out afresh).
    let drawing: String?
    /// Whether anything was edited since the file was read: an untouched diagram is written back as it was.
    let edited: Bool
    /// The drawn nodes, for clicks.
    let hits: [SmartArtHit]
    /// Parts the user replaced, by name: the colours, style or layout definition picked on the Design tab.
    let parts: [String: String]

    init(slidePart: String, dataPart: String, drawingPart: String?, data: String, drawing: String?, edited: Bool,
         hits: [SmartArtHit], parts: [String: String] = [:]) {
        self.slidePart = slidePart
        self.dataPart = dataPart
        self.drawingPart = drawingPart
        self.data = data
        self.drawing = drawing
        self.edited = edited
        self.hits = hits
        self.parts = parts
    }

    static func == (a: SmartArtDoc, b: SmartArtDoc) -> Bool {
        a === b || (a.data == b.data && a.drawing == b.drawing && a.edited == b.edited && a.hits == b.hits
                    && a.dataPart == b.dataPart && a.slidePart == b.slidePart && a.parts == b.parts)
    }

    func with(data: String, drawing: String?, hits: [SmartArtHit]? = nil) -> SmartArtDoc {
        SmartArtDoc(slidePart: slidePart, dataPart: dataPart, drawingPart: drawingPart, data: data, drawing: drawing,
                    edited: true, hits: hits ?? self.hits, parts: parts)
    }

    /// The same diagram with part `name` replaced by `xml`.
    func with(data: String, drawing: String?, hits: [SmartArtHit]?, part name: String, _ xml: String) -> SmartArtDoc {
        var all = parts
        all[name] = xml
        return SmartArtDoc(slidePart: slidePart, dataPart: dataPart, drawingPart: drawingPart, data: data, drawing: drawing,
                           edited: true, hits: hits ?? self.hits, parts: all)
    }

    /// `package` with this diagram's data and replaced parts in it (the drawing left as the package has it).
    func applied(to package: inout PptxPackage) {
        package.parts[dataPart] = Data(data.utf8)
        for (name, xml) in parts { package.parts[name] = Data(xml.utf8) }
        // (A part made here has no content type in the file: it takes its kind's.)
        for (name, xml) in [(dataPart, data)] + parts.map({ ($0.key, $0.value) }) where package.overrides[name] == nil {
            package.overrides[name] = Self.contentType(xml)
        }
    }

    /// The node drawn at `p` (points from the diagram's frame), the smallest box that holds it.
    func point(at p: Offset) -> String? {
        hits.filter { $0.rect.contains(p) }.min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?.point
    }

    var outline: [SmartArtLine] { SmartArtData(data)?.outline ?? [] }
}

/// A diagram's data model, parsed for editing.
struct SmartArtData {
    let root: XNode

    init?(_ xml: String) {
        guard let r = XNode.parse(Data(xml.utf8)), r.name == "dgm:dataModel" else { return nil }
        root = r
    }

    var xml: String { "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + PptxXML.serialize(root) }

    private var ptLst: XNode? { root.first("dgm:ptLst") }
    private var cxnLst: XNode? { root.first("dgm:cxnLst") }
    private var points: [XNode] { ptLst?.all("dgm:pt") ?? [] }
    private var parOf: [XNode] { (cxnLst?.all("dgm:cxn") ?? []).filter { ($0["type"] ?? "parOf") == "parOf" } }
    private var docId: String? { points.first { $0["type"] == "doc" }?["modelId"] }
    private static func isNode(_ pt: XNode) -> Bool { let t = pt["type"] ?? "node"; return t == "node" || t == "asst" }

    /// The nodes in reading order, each with its depth and text.
    var outline: [SmartArtLine] {
        guard let doc = docId else { return [] }
        let nodes = Dictionary(points.filter(Self.isNode).compactMap { p in p["modelId"].map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        var kids: [String: [(Int, String)]] = [:]
        for c in parOf {
            guard let s = c["srcId"], let d = c["destId"], nodes[d] != nil else { continue }
            kids[s, default: []].append((Int(c["srcOrd"] ?? "0") ?? 0, d))
        }
        var out: [SmartArtLine] = []
        var seen: Set<String> = []
        func walk(_ id: String, _ depth: Int) {
            for (_, k) in (kids[id] ?? []).sorted(by: { $0.0 < $1.0 }) where !seen.contains(k) {
                seen.insert(k)
                out.append(SmartArtLine(id: k, depth: depth, text: Self.paragraphs(nodes[k]!)))
                walk(k, depth + 1)
            }
        }
        walk(doc, 0)
        return out
    }

    static func paragraphs(_ pt: XNode) -> [String] {
        guard let t = pt.first("dgm:t") else { return [""] }
        let ps = t.all("a:p").map { p in
            p.children.compactMap { r -> String? in
                switch r.name {
                case "a:r", "a:fld": return r.first("a:t")?.text
                case "a:br": return "\u{0B}"
                default: return nil
                }
            }.joined()
        }
        return ps.isEmpty ? [""] : ps
    }

    /// The node's text replaced, a paragraph a line. Each paragraph keeps the run and paragraph properties of the
    /// one it replaces (or of the last one, for a paragraph added), so the size and font the author set stay.
    /// Sets an attribute of the document point's property set (`csTypeId`, `qsTypeId`, `loTypeId` and their
    /// categories: which colours, style and layout the diagram names).
    func setDocProperty(_ name: String, _ value: String) {
        guard let pt = points.first(where: { $0["type"] == "doc" }) else { return }
        if pt.first("dgm:prSet") == nil { pt.children.insert(XNode(name: "dgm:prSet", attrs: [:]), at: 0) }
        pt.first("dgm:prSet")?.attrs[name] = value
    }

    /// The document point's property `name`.
    func docProperty(_ name: String) -> String? { points.first { $0["type"] == "doc" }?.first("dgm:prSet")?[name] }

    func setText(_ id: String, _ lines: [String]) {
        guard let pt = points.first(where: { $0["modelId"] == id }) else { return }
        let t: XNode
        if let have = pt.first("dgm:t") { t = have } else {
            t = XNode(name: "dgm:t", attrs: [:])
            t.children = [XNode(name: "a:bodyPr", attrs: [:]), XNode(name: "a:lstStyle", attrs: [:])]
            pt.children.append(t)
        }
        Self.fill(t, lines)
        // A point the user has typed into is no longer a placeholder.
        pt.first("dgm:prSet")?.attrs["phldr"] = nil
    }

    /// `t`'s paragraphs (a point's `dgm:t`, a drawn shape's `txBody`) replaced, one a line. Each keeps the run and
    /// paragraph properties of the one it replaces (or of the last one, for a paragraph added), so the size and
    /// font the author set stay.
    static func fill(_ t: XNode, _ lines: [String]) {
        let old = t.all("a:p")
        var paras: [XNode] = []
        for (i, line) in (lines.isEmpty ? [""] : lines).enumerated() {
            let model = old.isEmpty ? nil : old[min(i, old.count - 1)]
            let p = XNode(name: "a:p", attrs: [:])
            if let pPr = model?.first("a:pPr") { p.children.append(copy(pPr)) }
            let rPr = model?.first("a:r")?.first("a:rPr") ?? model?.first("a:endParaRPr")
            if !line.isEmpty {
                let r = XNode(name: "a:r", attrs: [:])
                let rp = rPr.map { n -> XNode in let c = copy(n); c.name = "a:rPr"; return c }
                    ?? XNode(name: "a:rPr", attrs: ["lang": "en-US"])
                let tx = XNode(name: "a:t", attrs: [:])
                tx.text = line
                r.children = [rp, tx]
                p.children.append(r)
            }
            let end = rPr.map { n -> XNode in let c = copy(n); c.name = "a:endParaRPr"; c.children = []; return c }
                ?? XNode(name: "a:endParaRPr", attrs: ["lang": "en-US"])
            p.children.append(end)
            paras.append(p)
        }
        t.children = t.children.filter { $0.name != "a:p" } + paras
    }

    /// The drawing part's text brought up to date: each drawn shape showing a point in `changed` shows its points'
    /// text as it now stands (a shape may show several, one after another).
    func patchDrawing(_ drawing: String, _ changed: Set<String>) -> String? {
        guard let d = XNode.parse(Data(drawing.utf8)) else { return nil }
        var shows: [String: [(Int, String)]] = [:]
        for c in cxnLst?.all("dgm:cxn") ?? [] where c["type"] == "presOf" {
            if let s = c["srcId"], let t = c["destId"] { shows[t, default: []].append((Int(c["destOrd"] ?? "0") ?? 0, s)) }
        }
        var byId: [String: XNode] = [:]
        for p in points { if let id = p["modelId"] { byId[id] = p } }
        for sp in d.descendants("dsp:sp") {
            guard let id = sp["modelId"], let srcs = shows[id]?.sorted(by: { $0.0 < $1.0 }).map(\.1),
                  srcs.contains(where: changed.contains), let tx = sp.first("dsp:txBody") else { continue }
            Self.fill(tx, srcs.flatMap { byId[$0].map(Self.paragraphs) ?? [] })
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + PptxXML.serialize(d)
    }

    static func copy(_ n: XNode) -> XNode {
        let c = XNode(name: n.name, attrs: n.attrs)
        c.text = n.text
        c.children = n.children.map(copy)
        return c
    }

    // MARK: Structure

    /// The hierarchy rebuilt from `lines` (ids of nodes that exist, or new ones `addNode` made): each line's
    /// parent is the nearest line above one level up, and the document for a top line. Nodes no longer in the
    /// outline are removed with their transitions and the presentation points that showed them.
    func apply(_ lines: [SmartArtLine]) {
        guard let doc = docId, let ptLst, let cxnLst else { return }
        // Depths that make an outline: none deeper than one past the line above.
        var fixed: [SmartArtLine] = []
        for l in lines {
            var l = l
            l.depth = max(0, min(l.depth, (fixed.last?.depth ?? -1) + 1))
            fixed.append(l)
        }
        let keep = Set(fixed.map(\.id))
        let gone = Set(points.filter { Self.isNode($0) && !keep.contains($0["modelId"] ?? "") }.compactMap { $0["modelId"] })
        var cxnByDest: [String: XNode] = [:]
        for c in parOf { if let d = c["destId"] { cxnByDest[d] = c } }
        // Removed: the node, its connection and transitions, and the presentation points that stood for it.
        var deadPts = gone
        for id in gone {
            if let c = cxnByDest[id] {
                for k in ["parTransId", "sibTransId"] { if let t = c[k] { deadPts.insert(t) } }
            }
        }
        for p in points where p["type"] == "pres" {
            if let a = p.first("dgm:prSet")?["presAssocID"], deadPts.contains(a), let id = p["modelId"] { deadPts.insert(id) }
        }
        ptLst.children.removeAll { $0.name == "dgm:pt" && deadPts.contains($0["modelId"] ?? "") }
        // (A kept node's own parent-of connection stays even when its parent went: it is re-pointed below.)
        cxnLst.children.removeAll { c in
            guard c.name == "dgm:cxn" else { return false }
            if deadPts.contains(c["destId"] ?? "") { return true }
            if let d = c["destId"], keep.contains(d), cxnByDest[d] === c { return false }
            return deadPts.contains(c["srcId"] ?? "")
        }
        // The parent-of connections, renumbered.
        var stack: [String] = []
        var order: [String: Int] = [:]
        for l in fixed {
            stack = Array(stack.prefix(l.depth))
            let parent = stack.last ?? doc
            let ord = order[parent, default: 0]
            order[parent] = ord + 1
            if let c = cxnByDest[l.id] {
                c.attrs["srcId"] = parent
                c.attrs["srcOrd"] = String(ord)
            } else {
                let cid = newId(salt: l.id + "c")
                let par = newId(salt: l.id + "p"), sib = newId(salt: l.id + "s")
                for (tid, type) in [(par, "parTrans"), (sib, "sibTrans")] {
                    let t = XNode(name: "dgm:pt", attrs: ["modelId": tid, "type": type, "cxnId": cid])
                    t.children = [XNode(name: "dgm:prSet", attrs: [:]), XNode(name: "dgm:spPr", attrs: [:]), Self.emptyText()]
                    ptLst.children.append(t)
                }
                let c = XNode(name: "dgm:cxn", attrs: ["modelId": cid, "srcId": parent, "destId": l.id, "srcOrd": String(ord),
                                                       "destOrd": "0", "parTransId": par, "sibTransId": sib])
                cxnLst.children.append(c)
            }
            stack.append(l.id)
        }
        dropDrawing()
    }

    /// The cached drawing no longer matches the data: PowerPoint lays the diagram out afresh without it.
    func dropDrawing() {
        if let ext = root.first("dgm:extLst") {
            ext.children.removeAll { $0.descendant("dsp:dataModelExt") != nil }
            if ext.children.isEmpty { root.children.removeAll { $0 === ext } }
        }
    }

    /// The shapes the old layout made for the nodes (presentation points and the connections tying them to the
    /// nodes) dropped, for a new layout: it makes its own, and its shapes name their nodes directly.
    func dropPresentation() {
        ptLst?.children.removeAll { $0.name == "dgm:pt" && $0["type"] == "pres" }
        cxnLst?.children.removeAll { $0.name == "dgm:cxn" && ($0["type"] == "presOf" || $0["type"] == "presParOf") }
        dropDrawing()
    }

    /// A new node point (no connection yet: `apply` gives it its place). Its text is `text`; its properties are
    /// a plain node's.
    func addNode(_ text: [String] = [""]) -> String {
        let id = newId(salt: "node")
        let pt = XNode(name: "dgm:pt", attrs: ["modelId": id])
        pt.children = [XNode(name: "dgm:prSet", attrs: [:]), XNode(name: "dgm:spPr", attrs: [:]), Self.emptyText()]
        ptLst?.children.append(pt)
        setText(id, text)
        return id
    }

    private static func emptyText() -> XNode {
        let t = XNode(name: "dgm:t", attrs: [:])
        let p = XNode(name: "a:p", attrs: [:])
        p.children = [XNode(name: "a:endParaRPr", attrs: ["lang": "en-US"])]
        t.children = [XNode(name: "a:bodyPr", attrs: [:]), XNode(name: "a:lstStyle", attrs: [:]), p]
        return t
    }

    /// A model id no point or connection has: a GUID, as PowerPoint writes them, numbered from the model's size
    /// so the same edits make the same file.
    private func newId(salt: String) -> String {
        var used = Set(points.compactMap { $0["modelId"] })
        used.formUnion((cxnLst?.all("dgm:cxn") ?? []).compactMap { $0["modelId"] })
        var n = used.count
        while true {
            var h: UInt64 = 1469598103934665603
            for b in (salt + String(n)).utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
            let hex = String(h, radix: 16, uppercase: true)
            let s = String(repeating: "0", count: max(0, 16 - hex.count)) + hex
            let a = Array(s)
            let id = "{" + String(a[0..<8]) + "-" + String(a[8..<12]) + "-4" + String(a[13..<16]) + "-A" + String(a[1..<4])
                + "-" + String(String(n, radix: 16, uppercase: true).suffix(12)).leftPadded(12) + "}"
            if !used.contains(id) { return id }
            n += 1
        }
    }
}

private extension String {
    func leftPadded(_ n: Int) -> String { String(repeating: "0", count: max(0, n - count)) + self }
}

/// The outline edits the Text pane and the SmartArt Design tab make, as pure functions of the outline.
enum SmartArtOutline {
    /// The extent of `i`'s branch: the line and every line under it.
    static func branch(_ lines: [SmartArtLine], _ i: Int) -> Range<Int> {
        var e = i + 1
        while e < lines.count, lines[e].depth > lines[i].depth { e += 1 }
        return i ..< e
    }

    /// A new line `id` after `i`'s branch, at its level (Add Shape After; Enter at the end of a line).
    static func after(_ lines: [SmartArtLine], _ i: Int, id: String) -> [SmartArtLine] {
        var l = lines
        l.insert(SmartArtLine(id: id, depth: lines[i].depth, text: [""]), at: branch(lines, i).upperBound)
        return l
    }

    /// A new line `id` straight after line `i`, at its level, as Enter makes it in the Text pane: the outline is text, so
    /// lines under `i` now sit under the new line.
    static func newLine(_ lines: [SmartArtLine], _ i: Int, id: String) -> [SmartArtLine] {
        var l = lines
        l.insert(SmartArtLine(id: id, depth: lines[i].depth, text: [""]), at: i + 1)
        return l
    }

    /// Line `i` deleted as text (Backspace on an empty line): the lines under it keep their levels, so they join the line
    /// above (`SmartArtData.apply` closes any gap in the levels).
    static func deleteLine(_ lines: [SmartArtLine], _ i: Int) -> [SmartArtLine] {
        var l = lines
        l.remove(at: i)
        return l
    }

    /// A new line `id` just before `i`, at its level (Add Shape Before).
    static func before(_ lines: [SmartArtLine], _ i: Int, id: String) -> [SmartArtLine] {
        var l = lines
        l.insert(SmartArtLine(id: id, depth: lines[i].depth, text: [""]), at: i)
        return l
    }

    /// A new first child `id` of `i` (Add Shape Below).
    static func below(_ lines: [SmartArtLine], _ i: Int, id: String) -> [SmartArtLine] {
        var l = lines
        l.insert(SmartArtLine(id: id, depth: lines[i].depth + 1, text: [""]), at: i + 1)
        return l
    }

    /// A new line `id` in `i`'s place, with `i`'s branch moved under it (Add Shape Above).
    static func above(_ lines: [SmartArtLine], _ i: Int, id: String) -> [SmartArtLine] {
        var l = lines
        for k in branch(lines, i) { l[k].depth += 1 }
        l.insert(SmartArtLine(id: id, depth: lines[i].depth, text: [""]), at: i)
        return l
    }

    /// `i`'s branch one level deeper (Demote; Tab), when the line above leaves room for it.
    static func demote(_ lines: [SmartArtLine], _ i: Int) -> [SmartArtLine]? {
        guard i > 0, lines[i - 1].depth >= lines[i].depth else { return nil }
        var l = lines
        for k in branch(lines, i) { l[k].depth += 1 }
        return l
    }

    /// `i`'s branch one level up (Promote; Shift+Tab).
    static func promote(_ lines: [SmartArtLine], _ i: Int) -> [SmartArtLine]? {
        guard lines[i].depth > 0 else { return nil }
        var l = lines
        for k in branch(lines, i) { l[k].depth -= 1 }
        return l
    }

    /// `i` removed; the lines under it move up a level in its place.
    static func remove(_ lines: [SmartArtLine], _ i: Int) -> [SmartArtLine] {
        var l = lines
        for k in branch(lines, i).dropFirst() { l[k].depth -= 1 }
        l.remove(at: i)
        return l
    }

    /// `i`'s branch swapped with the sibling branch before (`up`) or after it (Move Up, Move Down).
    static func move(_ lines: [SmartArtLine], _ i: Int, up: Bool) -> [SmartArtLine]? {
        let me = branch(lines, i)
        if up {
            guard let j = (0 ..< i).last(where: { lines[$0].depth <= lines[i].depth }), lines[j].depth == lines[i].depth else { return nil }
            var out: [SmartArtLine] = Array(lines[..<j])
            out += lines[me]
            out += lines[j ..< i]
            out += lines[me.upperBound...]
            return out
        }
        guard me.upperBound < lines.count, lines[me.upperBound].depth == lines[i].depth else { return nil }
        let next = branch(lines, me.upperBound)
        var out: [SmartArtLine] = Array(lines[..<i])
        out += lines[next]
        out += lines[me]
        out += lines[next.upperBound...]
        return out
    }
}

extension SmartArtDoc {
    /// The editable state of a diagram the reader drew from `tree` (its shapes in points from the frame).
    static func read(_ package: PptxPackage, slidePart: String, dataPart: String, drawingPart: String?, tree: XNode) -> SmartArtDoc? {
        guard let bytes = package.parts[dataPart] else { return nil }
        let data = String(decoding: bytes, as: UTF8.self)
        guard let model = SmartArtData(data) else { return nil }
        let drawing = drawingPart.flatMap { package.parts[$0] }.map { String(decoding: $0, as: UTF8.self) }
        return SmartArtDoc(slidePart: slidePart, dataPart: dataPart, drawingPart: drawingPart, data: data, drawing: drawing,
                           edited: false, hits: hits(tree, model))
    }

    /// Where each node's text is drawn. A shape the engine laid out names its point; one of PowerPoint's drawing
    /// names a presentation point, which a `presOf` connection ties to the node it shows.
    static func hits(_ tree: XNode, _ model: SmartArtData) -> [SmartArtHit] {
        let nodes = Set(model.root.first("dgm:ptLst")?.all("dgm:pt").filter { t in
            let k = t["type"] ?? "node"; return k == "node" || k == "asst"
        }.compactMap { $0["modelId"] } ?? [])
        // (One shape may show several points, a paragraph or more each: a list of details under a heading.)
        var shownBy: [String: [(Int, String)]] = [:]
        for c in model.root.first("dgm:cxnLst")?.all("dgm:cxn") ?? [] where c["type"] == "presOf" {
            if let s = c["srcId"], let d = c["destId"], nodes.contains(s) {
                shownBy[d, default: []].append((Int(c["destOrd"] ?? "0") ?? 0, s))
            }
        }
        var paras: [String: Int] = [:]
        for t in model.root.first("dgm:ptLst")?.all("dgm:pt") ?? [] {
            if let id = t["modelId"] { paras[id] = max(1, t.first("dgm:t")?.all("a:p").count ?? 1) }
        }
        var out: [SmartArtHit] = []
        func emu(_ n: XNode?, _ k: String) -> Double { (n?[k]).flatMap(Double.init).map { $0 / Pptx.emu } ?? 0 }
        func walk(_ parent: XNode, _ map: @escaping (Rect) -> Rect) {
            for el in parent.children {
                if el.name == "p:sp" {
                    let points = el[DiagramLayout.pointAttr].map { $0.split(separator: " ").map(String.init) }
                        ?? el["modelId"].flatMap { shownBy[$0] }.map { $0.sorted { $0.0 < $1.0 }.map(\.1) } ?? []
                    guard !points.isEmpty, let x = el.first("p:spPr")?.first("a:xfrm") else { continue }
                    let off = x.first("a:off"), ext = x.first("a:ext")
                    let r = map(Rect.fromLTWH(emu(off, "x"), emu(off, "y"), emu(ext, "cx"), emu(ext, "cy")))
                    guard r.width > 0, r.height > 0 else { continue }
                    // Several: the box shared down its height by their paragraphs, as the text stacks them.
                    let total = Double(points.map { paras[$0] ?? 1 }.reduce(0, +))
                    var top = r.top
                    for p in points {
                        let h = points.count == 1 ? r.height : r.height * Double(paras[p] ?? 1) / total
                        out.append(SmartArtHit(rect: Rect.fromLTWH(r.left, top, r.width, h), point: p))
                        top += h
                    }
                } else if el.name == "p:grpSp", let x = el.first("p:grpSpPr")?.first("a:xfrm") {
                    let off = x.first("a:off"), ext = x.first("a:ext"), co = x.first("a:chOff"), ce = x.first("a:chExt")
                    let sx = emu(ce, "cx") > 0 ? emu(ext, "cx") / emu(ce, "cx") : 1
                    let sy = emu(ce, "cy") > 0 ? emu(ext, "cy") / emu(ce, "cy") : 1
                    let ox = emu(off, "x"), oy = emu(off, "y"), cx = emu(co, "x"), cy = emu(co, "y")
                    walk(el) { r in
                        map(Rect.fromLTWH(ox + (r.left - cx) * sx, oy + (r.top - cy) * sy, r.width * sx, r.height * sy))
                    }
                }
            }
        }
        walk(tree) { $0 }
        return out
    }
}

extension PptxReader {
    /// A SmartArt drawn again from `package` (a copy with the diagram's data edited): the shapes that show it and
    /// its editable state. The slide's colours, fonts and defaults are read as `read()` reads them.
    /// A diagram inserted here into a deck with no file behind it has no presentation, layout or master to read:
    /// `slideSize` and `theme` (a theme part) stand in for them.
    static func smartArt(_ package: PptxPackage, slidePart: String, frameXML: String, frame: Rect, slideSize: Size? = nil,
                         theme fallbackTheme: String? = nil, id: () -> Int) -> ([ShapeState], SmartArtDoc?) {
        guard let el = XNode.parse(Data(frameXML.utf8)), let slide = package.xml(slidePart) else { return ([], nil) }
        let presPart = package.xml("_rels/.rels")?.all("Relationship")
            .first(where: { ($0["Type"] ?? "").hasSuffix("/officeDocument") })?["Target"]
        let presentation = presPart.flatMap { package.xml($0.hasPrefix("/") ? String($0.dropFirst()) : $0) }
        var size = slideSize ?? Size(960, 540)
        if let sz = presentation?.first("p:sldSz"), let cx = sz["cx"].flatMap(Double.init), let cy = sz["cy"].flatMap(Double.init) {
            size = Size(cx / Pptx.emu, cy / Pptx.emu)
        }
        let defaults = presentation?.first("p:defaultTextStyle")
        let layoutPart = package.rel(slidePart, kind: "slideLayout")?.target
        let layout = layoutPart.flatMap(package.xml)
        let masterPart = layoutPart.flatMap { package.rel($0, kind: "slideMaster")?.target }
        let master = masterPart.flatMap(package.xml)
        let themePart = masterPart.flatMap { package.rel($0, kind: "theme")?.target }
        var theme = PptxTheme(themePart.flatMap(package.xml) ?? fallbackTheme.flatMap { XNode.parse(Data($0.utf8)) })
        theme.part = themePart
        var colors = ColorContext(theme: theme)
        if let map = master?.first("p:clrMap") { for (k, v) in map.attrs { colors.map[k] = v } }
        for owner in [layout, slide] {
            if let o = owner?.first("p:clrMapOvr")?.first("a:overrideClrMapping") { for (k, v) in o.attrs { colors.map[k] = v } }
        }
        let ctx = SlideContext(package: package, part: slidePart, slide: slide, layout: layout, master: master,
                               colors: colors, theme: theme, defaults: defaults, slideSize: size, images: PptxImages(),
                               unsaidKern: defaults != nil ? 0 : 12,
                               looseKinsoku: presentation?["strictFirstAndLastChars"] == "0")
        var doc: SmartArtDoc? = nil
        let shapes = ctx._diagram(el, frame: frame, id: id) { tree, data, drawing in
            doc = SmartArtDoc.read(package, slidePart: slidePart, dataPart: data, drawingPart: drawing, tree: tree)
        }
        return (shapes, doc)
    }
}

extension SmartArtDoc {
    /// Whether the diagram carries its own slide and parts (one inserted here) rather than resolving them in the
    /// file the deck was read from: it draws and saves with no file behind the deck.
    var standalone: Bool { parts[slidePart] != nil }

    /// A new SmartArt of `layout` with three empty nodes, for Insert > SmartArt: its frame element and its state.
    /// The state carries every part the diagram needs (data, layout, colours, style, and a slide whose
    /// relationships name them), numbered past the names in `taken`. `slideLayout` is the layout part of the
    /// slide it goes on, when the deck was read from a file: the theme it leads to colours the diagram.
    static func new(_ layout: SmartArtCatalog.Layout, colors: SmartArtCatalog.Colors = SmartArtCatalog.colors[0],
                    style: SmartArtCatalog.Style = SmartArtCatalog.styles[0], name: String, frame: Rect,
                    taken: Set<String>, slideLayout: String?) -> (xml: String, doc: SmartArtDoc) {
        var k = 1
        while taken.contains("ppt/diagrams/data\(k).xml") || taken.contains("ppt/diagrams/layout\(k).xml") { k += 1 }
        let slide = "ppt/slides/starlingSmartArt\(k).xml"
        let data = "ppt/diagrams/data\(k).xml", lo = "ppt/diagrams/layout\(k).xml"
        let qs = "ppt/diagrams/quickStyle\(k).xml", cs = "ppt/diagrams/colors\(k).xml"
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let ns = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" "
            + "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" "
        let rt = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
        var rels = [("rId1", "diagramData", data), ("rId2", "diagramLayout", lo), ("rId3", "diagramQuickStyle", qs),
                    ("rId4", "diagramColors", cs)]
        if let slideLayout { rels.append(("rId5", "slideLayout", slideLayout)) }
        let relsXML = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + rels.map { "<Relationship Id=\"\($0.0)\" Type=\"\(rt)\($0.1)\" Target=\"\(Pptx.relative($0.2, from: slide))\"/>" }.joined()
            + "</Relationships>"
        let parts = [
            slide: head + "<p:sld xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" \(ns)>"
                + "<p:cSld><p:spTree/></p:cSld></p:sld>",
            Pptx.relsPath(slide): relsXML,
            lo: SmartArtCatalog.layoutXML(layout), qs: SmartArtCatalog.styleXML(style), cs: SmartArtCatalog.colorsXML(colors),
        ]
        func emu(_ v: Double) -> Int { Int((v * Pptx.emu).rounded()) }
        let xml = "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"1\" name=\"\(PptxXML.escape(name, attribute: true))\"/>"
            + "<p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>"
            + "<p:xfrm><a:off x=\"\(emu(frame.left))\" y=\"\(emu(frame.top))\"/><a:ext cx=\"\(emu(frame.width))\" cy=\"\(emu(frame.height))\"/></p:xfrm>"
            + "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\">"
            + "<dgm:relIds xmlns:dgm=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\" r:dm=\"rId1\" r:lo=\"rId2\" r:qs=\"rId3\" r:cs=\"rId4\"/>"
            + "</a:graphicData></a:graphic></p:graphicFrame>"
        return (xml, SmartArtDoc(slidePart: slide, dataPart: data, drawingPart: nil, data: newData(layout, colors: colors, style: style), drawing: nil,
                                 edited: true, hits: [], parts: parts))
    }

    /// A new diagram's data part: the document point naming the definitions, then three empty top-level nodes.
    /// Format-neutral: Slides and Word (`WordSmartArt`) both start a diagram from it.
    static func newData(_ layout: SmartArtCatalog.Layout, colors: SmartArtCatalog.Colors, style: SmartArtCatalog.Style) -> String {
        let empty = "<dgm:t><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang=\"en-US\"/></a:p></dgm:t>"
        let start = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
            + "<dgm:dataModel xmlns:dgm=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" "
            + "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" >"
            + "<dgm:ptLst><dgm:pt modelId=\"{00000000-0000-4000-A000-000000000001}\" type=\"doc\">"
            + "<dgm:prSet loTypeId=\"\(layout.uniqueId)\" loCatId=\"\(layout.category)\" qsTypeId=\"\(style.uniqueId)\" "
            + "qsCatId=\"simple\" csTypeId=\"\(colors.uniqueId)\" csCatId=\"\(colors.category)\"/><dgm:spPr/>\(empty)</dgm:pt></dgm:ptLst>"
            + "<dgm:cxnLst/><dgm:bg/><dgm:whole/></dgm:dataModel>"
        guard let model = SmartArtData(start) else { return start }
        let ids = (0..<3).map { _ in model.addNode() }
        model.apply(ids.map { SmartArtLine(id: $0, depth: 0, text: [""]) })
        return model.xml
    }

    /// The content type of a diagram part, by its root element.
    static func contentType(_ xml: String) -> String? {
        let base = "application/vnd.openxmlformats-officedocument.drawingml."
        for (tag, kind) in [("dgm:dataModel", "diagramData"), ("dgm:layoutDef", "diagramLayout"),
                            ("dgm:styleDef", "diagramStyle"), ("dgm:colorsDef", "diagramColors")] where xml.containsSubstring("<" + tag) {
            return base + kind + "+xml"
        }
        return nil
    }
}
