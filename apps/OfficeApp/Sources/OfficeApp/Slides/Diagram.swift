// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// SmartArt laid out by this app. A diagram in a .pptx is data (the text and
// its hierarchy), a layout definition (an algorithm for arranging it), a
// colour scheme and a style — and, when PowerPoint saved it, a cached
// drawing of the result. A deck saved by LibreOffice carries no drawing, so
// the diagram has to be laid out here: this is an interpreter for the
// layout definition language (`dgm:layoutDef`), reduced to what the
// built-in layouts use — forEach over the data by axis, choose/if on
// counts, depths and variables, constraints on sizes and positions, and
// the composite, linear, snake, cycle, hierarchy and connector algorithms.
// The result is a tree of ordinary `p:sp` elements, which the slide reader
// then reads like a drawing part's.

import Foundation
import Flutter
import OfficeText
import FlutterSwiftBridge

/// One point of a diagram's data model (`dgm:pt`): a node with text, the
/// document root, or a transition (the space or connector between a parent
/// and a child, or between siblings).
final class DgmPoint {
    let id: String
    /// "node", "asst", "doc", "parTrans", "sibTrans" (presentation points
    /// are kept aside, in `DgmModel.pres`).
    let type: String
    let text: XNode?
    let spPr: XNode?
    let prSet: XNode?
    var children: [DgmPoint] = []
    weak var parent: DgmPoint?
    /// A node's transitions: the one before it (from its parent) and the one
    /// after it (to its next sibling).
    var parTrans: DgmPoint?
    var sibTrans: DgmPoint?
    /// A transition's ends: the connection's source and destination nodes.
    var cxnSrc: String?
    var cxnDst: String?
    var depth = 0
    var index = 0

    init(id: String, type: String, text: XNode?, spPr: XNode?, prSet: XNode?) {
        self.id = id
        self.type = type
        self.text = text
        self.spPr = spPr
        self.prSet = prSet
    }

    var isNode: Bool { type == "node" || type == "asst" }
    var descendants: [DgmPoint] { children.flatMap { [$0] + $0.descendants } }
    var ancestors: [DgmPoint] { parent.map { [$0] + $0.ancestors } ?? [] }
    /// The parent's children with their transitions, in order: parTrans,
    /// node, sibTrans, parTrans, node, sibTrans…
    var siblingSequence: [DgmPoint] {
        (parent?.children ?? [self]).flatMap { [$0.parTrans, $0, $0.sibTrans].compactMap { $0 } }
    }
}

/// A diagram's data model: the tree of points, and PowerPoint's
/// presentation points (which say which style label a shape got).
struct DgmModel {
    var root: DgmPoint
    var points: [String: DgmPoint] = [:]
    /// Presentation properties by "\(data point id)|\(layout node name)".
    var pres: [String: XNode] = [:]
    /// A presentation point's own shape properties, by the same key: what
    /// the user set on that one shape (lo-smartart-missing-bullet's frame,
    /// filled with tx2 over the colour scheme's tint of accent1).
    var presSpPr: [String: XNode] = [:]

    init?(_ data: XNode) {
        var points: [String: DgmPoint] = [:]
        var order: [DgmPoint] = []
        var root: DgmPoint? = nil
        for pt in data.first("dgm:ptLst")?.all("dgm:pt") ?? [] {
            guard let id = pt["modelId"] else { continue }
            let type = pt["type"] ?? "node"
            if type == "pres" {
                if let pr = pt.first("dgm:prSet"), let assoc = pr["presAssocID"], let name = pr["presName"] {
                    pres[assoc + "|" + name] = pr
                    if let sp = pt.first("dgm:spPr"), !sp.children.isEmpty { presSpPr[assoc + "|" + name] = sp }
                }
                continue
            }
            let p = DgmPoint(id: id, type: type, text: pt.first("dgm:t"), spPr: pt.first("dgm:spPr"), prSet: pt.first("dgm:prSet"))
            points[id] = p
            order.append(p)
            if type == "doc" && root == nil { root = p }
        }
        guard let root else { return nil }
        // Parent-child connections (no type, or "parOf"), in source order,
        // each naming the transitions on either side of the child.
        var cxns: [(src: DgmPoint, dst: DgmPoint, ord: Int, par: DgmPoint?, sib: DgmPoint?)] = []
        for cxn in data.first("dgm:cxnLst")?.all("dgm:cxn") ?? [] {
            let type = cxn["type"] ?? "parOf"
            guard type == "parOf", let s = cxn["srcId"].flatMap({ points[$0] }), let d = cxn["destId"].flatMap({ points[$0] }) else { continue }
            let par = cxn["parTransId"].flatMap { points[$0] }, sib = cxn["sibTransId"].flatMap { points[$0] }
            par?.cxnSrc = s.id; par?.cxnDst = d.id
            sib?.cxnSrc = s.id; sib?.cxnDst = d.id
            cxns.append((s, d, cxn["srcOrd"].flatMap(Int.init) ?? cxns.count, par, sib))
        }
        for c in cxns.sorted(by: { $0.ord < $1.ord }) where c.dst.parent == nil && c.dst !== c.src {
            c.dst.parent = c.src
            c.dst.parTrans = c.par
            c.dst.sibTrans = c.sib
            c.dst.index = c.src.children.count
            c.src.children.append(c.dst)
        }
        func depths(_ p: DgmPoint, _ d: Int) {
            p.depth = d
            for c in p.children { depths(c, d + 1) }
        }
        depths(root, 0)
        self.root = root
        self.points = points
    }
}

/// One node of the presentation tree: a layout node instantiated for a
/// data point, with what the definition chose for it and where it landed.
final class DgmPresNode {
    let name: String
    let point: DgmPoint
    weak var parent: DgmPresNode?
    var children: [DgmPresNode] = []
    var styleLbl: String?
    var algType = ""
    var params: [String: String] = [:]
    var shapeType: String?
    var shapeRot = 0.0
    var hideGeom = false
    var zOrderOff = 0
    var adjustments: [(Int, Double)] = []
    var presOf: [DgmPoint] = []
    var constraints: [XNode] = []
    var rules: [XNode] = []
    var vars: [String: String] = [:]
    var iterIndex = 0
    var iterCount = 1
    var order = 0
    // Layout
    var vals: [String: Double] = [:]
    var caps: [String: Double] = [:]
    var floors: [String: Double] = [:]
    /// Sizes the node's own constraints set (not its parent's preference
    /// for it), which shrink the slot it was given.
    var selfSet: Set<String> = []
    /// Its `w`/`h` given in font sizes: a box that came out smaller than
    /// that was squeezed, and the layout's text should shrink instead.
    var fontSized: Set<String> = []
    /// The shapes one `op="equ"` font-size constraint ties together end at
    /// one size; this names the constraint (nil: none ties it).
    var sizeGroup: String? = nil
    /// The node a size was taken from (a space 0.14 as wide as its
    /// neighbour follows the neighbour when that shrinks).
    var sizeRef: [String: String] = [:]
    /// … and the factor of that reference (`fact`), by dimension.
    var sizeFact: [String: Double] = [:]
    /// Word's own fit of this box's text (points), after the tree was scaled to the frame, and its margins as
    /// shares of that size (`fitWordText`).
    var wordSize: Double? = nil
    var wordMargin: [String: Double] = [:]
    /// Its height capped by its own width (`h` ≤ a share of `w`): a box
    /// whose text the layout shrinks to fit (accent-process's heading).
    var heightCappedByWidth = false
    /// A size that follows the node's other size (h = 0.6 w): kept in step
    /// when the layout scales the node.
    var derived: [String: (ref: String, fact: Double)] = [:]
    var rect = Rect.zero
    var rotation = 0.0
    var heldSlot = false
    /// The author's move of this shape (`custLinFact*`), applied after the tree is fitted to its frame.
    var move = Offset.zero
    var laidOut = false
    /// A shape the algorithm draws itself (a pyramid's level), as a
    /// polygon in absolute points.
    var polygon: [Offset]? = nil

    init(name: String, point: DgmPoint, parent: DgmPresNode?) {
        self.name = name
        self.point = point
        self.parent = parent
    }

    var isSpace: Bool { algType == "sp" }
    var isConnector: Bool { algType == "conn" }
    var descendants: [DgmPresNode] { children.flatMap { [$0] + $0.descendants } }

    func variable(_ name: String) -> String? {
        var n: DgmPresNode? = self
        while let node = n {
            if let v = node.vars[name] { return v }
            n = node.parent
        }
        return nil
    }

    /// A size or position, as constrained; a size unconstrained is the
    /// parent's.
    func value(_ type: String) -> Double? {
        var v: Double?
        let px = parent?.rect.left ?? 0, py = parent?.rect.top ?? 0
        switch type {
        // Once laid out, a node is as big as the slot it got (its
        // constraint was the preference that slot was fitted from), and
        // sits where it was put.
        case "w": v = laidOut ? rect.width : (vals["w"] ?? parent?.value("w"))
        case "h": v = laidOut ? rect.height : (vals["h"] ?? parent?.value("h"))
        // (A node placed by its centre or its far edge has its near edge
        // there too: vProcess5's middle box, set by `ctrX`, and its arrow,
        // by `r`, read as at 0, and the text boxes measured from them
        // collapsed to nothing — smartart-cnt's "a", "b", "c" at 5 pt.)
        case "l":
            if laidOut { v = rect.left - px }
            else if let left = vals["l"] { v = left }
            else if let center = vals["ctrX"] { v = center - (value("w") ?? 0) / 2 }
            else if let right = vals["r"] { v = right - (value("w") ?? 0) }
            else { v = 0 }
        case "t":
            if laidOut { v = rect.top - py }
            else if let top = vals["t"] { v = top }
            else if let center = vals["ctrY"] { v = center - (value("h") ?? 0) / 2 }
            else if let bottom = vals["b"] { v = bottom - (value("h") ?? 0) }
            else { v = 0 }
        case "r": v = laidOut ? rect.right - px : (vals["r"] ?? (value("l")! + (value("w") ?? 0)))
        case "b": v = laidOut ? rect.bottom - py : (vals["b"] ?? (value("t")! + (value("h") ?? 0)))
        case "ctrX": v = laidOut ? rect.center.dx - px : (vals["ctrX"] ?? (value("l")! + (value("w") ?? 0) / 2))
        case "ctrY": v = laidOut ? rect.center.dy - py : (vals["ctrY"] ?? (value("t")! + (value("h") ?? 0) / 2))
        default: v = vals[type]
        }
        guard var x = v else { return nil }
        if let c = caps[type] { x = min(x, c) }
        if let f = floors[type] { x = max(x, f) }
        return x
    }
}

/// The interpreter: builds the presentation tree, lays it out, emits shapes.
struct DiagramLayout {
    /// The attribute an emitted shape carries naming the data points (nodes or assistants) whose text it shows,
    /// separated by spaces, in order.
    static let pointAttr = "starling:pt"
    let model: DgmModel
    let layout: XNode
    let colors: XNode?
    let style: XNode?
    private var forEachByName: [String: XNode] = [:]
    private var nextOrder = 0
    /// No font size is set above this (points): how a layout's
    /// `primFontSz` rule shrinks the text, and every size tied to it.
    private var fontCap = Double.infinity
    /// Word relays a diagram out from its definition (no cached drawing) without
    /// the author's width scale on text, and keeps a step as tall as its line.
    private var wordLayout = false
    /// The height PowerPoint grows the text boxes of an `h` INF rule to for their text (set by `render` once a size is chosen).
    private var slideGrow: Double? = nil
    /// The face Word sets a run naming none in: the document theme's minor Latin face (Aptos where it has no theme).
    private var wordFace = "Calibri"
    /// A line was too long for its slot and no rule let its steps shrink: PowerPoint's text rule runs on to its floor first.
    private final class Flag { var on = false }
    private let squeezedUnruled = Flag()

    init?(data: XNode, layout: XNode, colors: XNode?, style: XNode?) {
        guard let model = DgmModel(data) else { return nil }
        self.model = model
        self.layout = layout
        self.colors = colors
        self.style = style
        func index(_ n: XNode) {
            for c in n.children {
                if c.name == "dgm:forEach", let name = c["name"] { forEachByName[name] = c }
                index(c)
            }
        }
        index(layout)
    }

    /// The diagram as a `p:spTree` of `p:sp` elements in EMU, the frame's
    /// origin at 0,0.
    /// `face`: Word's theme minor Latin face, which text naming no face is measured in.
    static func render(data: XNode, layout: XNode, colors: XNode?, style: XNode?, frame: Rect, word: Bool = false, face: String? = nil) -> XNode? {
        guard let first = DiagramLayout(data: data, layout: layout, colors: colors, style: style),
              let rootDef = layout.first("dgm:layoutNode") else { return nil }
        let box = Rect.fromLTWH(0, 0, frame.width, frame.height)
        func laidOut(fontCap: Double, grow: Double? = nil) -> (DiagramLayout, DgmPresNode) {
            var engine = first
            engine.fontCap = fontCap
            engine.slideGrow = grow
            engine.wordLayout = word
            if let face { engine.wordFace = face }
            let root = engine.build(rootDef, point: engine.model.root, iter: (0, 1), parent: nil)
            root.rect = box
            engine.layoutNode(root)
            return (engine, root)
        }
        func fits(_ root: DgmPresNode, cap: Double = .infinity) -> Bool {
            if word, !first.wordTextFits(root, cap: cap) { return false }
            // Nothing outside the frame, and no box sized in font sizes
            // squeezed smaller than that by the room it was given.
            func squeezed(_ n: DgmPresNode) -> Bool {
                // A text box held under its font-sized height by a cap, too
                // short for its text at the font size: its lines (one a
                // paragraph) at 1.2 of the size, and its top and bottom
                // margins — accent-process's heading, capped at 0.4 of its
                // width, holds "a" at 33 pt in PowerPoint's print, and
                // every box sized in font sizes follows.
                if n.algType == "tx", n.heightCappedByWidth, n.rect.height > 0, let cap = n.caps["h"], let asked = n.vals["h"], asked > cap + 0.5 {
                    let lines = n.presOf.compactMap { $0.text }.flatMap { $0.all("a:p") }
                        .filter { p in p.all("a:r").contains { !($0.first("a:t")?.text ?? "").isEmpty } }.count
                    if lines > 0 {
                        let prim = n.value("primFontSz") ?? 65
                        // (A size the text states is the text's: fill-color-
                        // list's 18 pt headings, whatever the rule's.)
                        let stated = n.presOf.compactMap { $0.text }.flatMap { $0.all("a:p") }.flatMap { $0.all("a:r") }
                            .compactMap { $0.first("a:rPr")?["sz"].flatMap(Double.init) }.max().map { $0 / 100 }
                        let size = stated ?? prim
                        let need = Double(lines) * 1.15 * size + (n.value("tMarg") ?? 0.56 * prim) + (n.value("bMarg") ?? 0.56 * prim)
                        if need > n.rect.height + 0.5 { return true }
                    }
                }
                if n.shapeType != nil, !n.hideGeom {
                    // (The size asked for: once laid out, `value` is the slot.)
                    func asked(_ d: String) -> Double? { n.vals[d].map { min($0, n.caps[d] ?? .infinity) } }
                    if n.fontSized.contains("h"), let h = asked("h"), n.rect.height < h - 0.5 { return true }
                    if n.fontSized.contains("w"), let w = asked("w"), n.rect.width < w - 0.5 { return true }
                }
                return n.children.contains(where: squeezed)
            }
            if squeezed(root) { return false }
            guard let u = first.union(of: root.children) else { return true }
            return u.width <= box.width + 0.5 && u.height <= box.height + 0.5
        }
        var (engine, root) = laidOut(fontCap: .infinity)
        // A layout that lets its text shrink (`rule type="primFontSz"`,
        // down to the rule's value) and does not fit at its own sizes is
        // laid out again at the largest whole font size that does: what
        // PowerPoint does, keeping the widths its algorithms give, where
        // scaling the whole tree down narrowed every box with the text
        // (hList1 at 31 pt, hProcess3 at 50 — both PowerPoint's). If no
        // size fits, the sizes do not decide the fit (an org chart drawn
        // at ten times its frame), and the tree is scaled as before.
        // (Slides: PowerPoint's own text check as well, `slideTextFit`: a word wider than its box, or lines taller than
        // the box may grow to, fail a size too, and a box grown for its text takes the row with it.)
        // (A hierarchy is defined at many times its frame and brought down by `fit`; only a line of steps runs its text to the floor first.)
        var isTree = false
        func scan(_ n: XNode) { if n.name == "dgm:alg", let t = n["type"], t.hasPrefix("hier") { isTree = true }; n.children.forEach(scan) }
        scan(layout)
        func settled(_ a: (DiagramLayout, DgmPresNode), cap: Double) -> (DiagramLayout, DgmPresNode)? {
            var a = a
            if !word {
                if a.0.squeezedUnruled.on, !isTree, cap.isFinite, cap > (Self.fontFloor(layout) ?? 5).rounded(.up) { return nil }
                guard let g = a.0.slideTextFit(a.1, cap: cap) else { return nil }
                if g > 0 { a = laidOut(fontCap: cap, grow: g) }
            }
            let ok = fits(a.1, cap: cap)
            return ok ? a : nil
        }
        var squeezeAlong = false
        if settled((engine, root), cap: .infinity) == nil, let floor = Self.fontFloor(layout) {
            var best: (DiagramLayout, DgmPresNode)? = nil
            var size = 64
            while size >= Int(floor.rounded(.up)) {
                if word {
                    let attempt = laidOut(fontCap: Double(size))
                    if fits(attempt.1, cap: Double(size)) { best = attempt; break }
                } else if let a = settled(laidOut(fontCap: Double(size)), cap: Double(size)) { best = a; break }
                size -= 1
            }
            if let best { (engine, root) = best }
            else if !word {
                // No size fits (the row is too wide whatever the size): PowerPoint runs the text rule to its floor, then
                // scales a row that overflows along its direction only (the boxes narrower, not shorter).
                let low = laidOut(fontCap: floor.rounded(.up))
                if low.0.squeezedUnruled.on, let u = low.0.union(of: low.1.children), u.height <= box.height + 0.5 {
                    (engine, root) = low
                    squeezeAlong = true
                }
            }
        }
        engine.fit(root, into: box, alongOnly: squeezeAlong)
        func moveByAuthor(_ n: DgmPresNode) {
            for c in n.children {
                // (A shape stays inside the diagram's frame: lo-smartart-composite-infer-right's box, asked to go
                // half its height up, stands where it was in PowerPoint's print.)
                let r = c.rect
                func clamp(_ d: Double, _ lo: Double, _ hi: Double) -> Double { lo > hi ? 0 : min(max(d, lo), hi) }
                let d = Offset(clamp(c.move.dx, box.left - r.left, box.right - r.right), clamp(c.move.dy, box.top - r.top, box.bottom - r.bottom))
                if abs(d.dx) > 0.01 || abs(d.dy) > 0.01 { engine.shift(c, d) }
                moveByAuthor(c)
            }
        }
        moveByAuthor(root)
        if word { engine.placeProcessCircles(root) }
        if word { engine.fitWordText(root); engine.growForText(root) }
        #if !os(WASI)
        if ProcessInfo.processInfo.environment["STARLING_DIAGRAM_DEBUG"] != nil {
            func dump(_ n: DgmPresNode, _ d: Int) {
                let text = n.presOf.compactMap { $0.text?.descendant("a:t")?.text }.joined(separator: "/")
                let r = n.rect
                var line = String(repeating: "  ", count: d)
                line += "\(n.name) [\(n.algType)] \(n.shapeType ?? "-") "
                line += "[\(whole(r.left)),\(whole(r.top)) \(whole(r.width))x\(whole(r.height))] "
                let vals: [String] = n.vals.map { "\($0.key)=\(whole($0.value))" }
                line += vals.sorted().joined(separator: " ")
                let caps: [String] = n.caps.map { "\($0.key)<=\(whole($0.value))" }
                if !caps.isEmpty { line += " caps:" + caps.joined(separator: ",") }
                if !text.isEmpty { line += " \"" + text + "\"" }
                line += "\n"
                FileHandle.standardError.write(Data(line.utf8))
                for c in n.children { dump(c, d + 1) }
            }
            dump(root, 0)
        }
        #endif
        let emitted = engine.emit(root)
        #if !os(WASI)
        if ProcessInfo.processInfo.environment["STARLING_DIAGRAM_XML"] != nil { FileHandle.standardError.write(Data((PptxXML.serialize(emitted) + "\n").utf8)) }
        #endif
        return emitted
    }

    // MARK: - PowerPoint's text fit (Slides)

    /// A word's width as PowerPoint's print has it: each glyph's advance on an eighth of a point, the face's kerning
    /// pairs at 12 pt and up.
    private func slideWordWidth(_ w: String, size: Double, bold: Bool, face: String) -> Double {
        let style = Flutter.TextStyle(fontSize: size, fontWeight: bold ? .bold : nil, fontFamily: SlideFonts.resolve(face))
        func measure(_ t: String) -> Double {
            let tp = TextPainter(text: TextSpan(text: t, style: style), textDirection: .ltr)
            tp.layout(minWidth: 0, maxWidth: Double.infinity)
            defer { tp.dispose() }
            return tp.width
        }
        let pairs = size >= 12 ? SlideLatinKerns.lookup(SlideFonts.windowsName(face)).map { bold ? ($0.bold ?? $0.regular) : $0.regular } : nil
        let chars = Array(w)
        let xx = measure("xx")
        var total = 0.0
        for (i, c) in chars.enumerated() {
            total += ((measure("x\(c)x") - xx) * 8).rounded() / 8
            if let pairs, i + 1 < chars.count, let a = c.unicodeScalars.first?.value, let b = chars[i + 1].unicodeScalars.first?.value,
               let k = pairs[a > 0xFF || b > 0xFF ? a << 16 | b : a << 8 | b] { total += k * size }
        }
        return total
    }

    /// PowerPoint's check of a text box whose height may grow (`h` INF) at a font cap: every word whole in the box's
    /// width, the lines (Calibri's 1.2207 at the 90% line spacing of SmartArt text) and the margins grown to no more
    /// than the box's bound. nil when it fails; else the height the boxes grow to (0 when none needs to). Lab
    /// sa-linear-lab: 32, 20, 29, 18, 23, 14, 13 and 8 pt, one size for every box, as PowerPoint prints.
    func slideTextFit(_ root: DgmPresNode, cap: Double) -> Double? {
        var grow = 0.0
        for n in root.descendants where n.algType == "tx" && n.shapeType != nil && !n.hideGeom && n.rect.width > 0
            && n.rules.contains(where: { $0["type"] == "h" && $0["val"] == "INF" }) && !n.heightCappedByWidth {
            let t = wordParagraphs(n)
            guard !t.words.isEmpty, let h0 = n.vals["h"] else { continue }
            let size = min(n.value("primFontSz") ?? 65, cap)
            guard size > 0, size.isFinite else { continue }
            let width = n.rect.width - (n.value("lMarg") ?? 0) - (n.value("rMarg") ?? 0)
            let space = slideWordWidth(" ", size: size, bold: t.bold, face: t.face)
            var lines = 0
            for para in t.words {
                var used = 0.0
                lines += 1
                for (i, w) in para.enumerated() {
                    let ww = slideWordWidth(w, size: size, bold: t.bold, face: t.face)
                    if ww > width { return nil }
                    if i == 0 { used = ww } else if used + space + ww <= width { used += space + ww } else { lines += 1; used = ww }
                }
            }
            let need = Double(lines) * 0.9 * 1.2207 * size + (n.value("tMarg") ?? 0) + (n.value("bMarg") ?? 0)
            if need <= h0 + 1e-6 { continue }
            if need > (n.caps["h"] ?? .infinity) + 1e-6 { return nil }
            grow = max(grow, need)
        }
        return grow
    }

    // MARK: - Word's text fit

    /// The text of a node as paragraphs of words, with whether any run is bold and the face named.
    private func wordParagraphs(_ n: DgmPresNode) -> (words: [[String]], bold: Bool, face: String) {
        var out: [[String]] = []
        var bold = false
        var face = wordFace
        for p in n.presOf.compactMap({ $0.text }).flatMap({ $0.all("a:p") }) {
            let runs = p.all("a:r")
            let text = runs.map { $0.first("a:t")?.text ?? "" }.joined()
            if runs.contains(where: { $0.first("a:rPr")?["b"] == "1" }) { bold = true }
            if let f = runs.compactMap({ $0.first("a:rPr")?.first("a:latin")?["typeface"] }).first, !f.hasPrefix("+") { face = f }
            let words = text.split(separator: " ").map(String.init)
            if !words.isEmpty { out.append(words) }
        }
        return (out, bold, face)
    }

    /// Lines the text sets in `width` at `size`, and whether a word is wider than the line.
    private func wordLines(_ words: [[String]], bold: Bool, face: String, size: Double, width: Double) -> (lines: Int, whole: Bool) {
        let style = Flutter.TextStyle(fontSize: size, fontWeight: bold ? .bold : nil, fontFamily: SlideFonts.resolve(face))
        func measure(_ t: String) -> Double {
            let tp = TextPainter(text: TextSpan(text: t, style: style), textDirection: .ltr)
            tp.layout(minWidth: 0, maxWidth: Double.infinity)
            defer { tp.dispose() }
            return tp.width
        }
        // Aptos, Word's own widths where it sets on Windows (the stand-in drawing it is 1% wider: lab wobsa2), and
        // none of the 0.4% a hinted face (Calibri) can gain, Aptos having no hinting that moves its advances.
        let aptos = OfficeFonts.wordOnWindows && face.lowercased() == "aptos"
        func advance(_ t: String) -> Double {
            guard aptos else { return measure(t) * 1.004 }
            let table = bold ? OfficeFonts.aptosBoldAdvances : OfficeFonts.aptosAdvances
            let other = bold ? OfficeFonts.aptosBoldOtherAdvances : OfficeFonts.aptosOtherAdvances
            var em = 0.0
            for u in t.unicodeScalars {
                let v = Int(u.value)
                if v >= 0x20, v - 0x20 < table.count { em += table[v - 0x20] } else if let w = other[u.value] { em += w } else { return measure(t) }
            }
            return em * size
        }
        let space = aptos ? advance(" ") : measure("a a") - measure("aa")
        var lines = 0, whole = true
        for para in words {
            var used = 0.0
            lines += 1
            for (i, w) in para.enumerated() {
                let ww = advance(w)
                if ww > width + 0.01 { whole = false }
                if i == 0 { used = ww } else if used + space + ww <= width + 0.01 { used += space + ww } else { lines += 1; used = ww }
            }
        }
        return (lines, whole)
    }

    /// How far a layout lets a box's height grow for its text at `size` (`rule type="h" fact="1.5"`), 1 where
    /// it does not: rules apply in the order the layout lists them, so a text shrinking first down to the rule
    /// before it (`primFontSz val="18"`) grows its box only below that size (lab sa1a: 37 pt in a box of 0.6 of
    /// its width, not grown; sa2a: 17 pt in one grown from 68.1 to 90.4).
    private func heightGrowth(_ n: DgmPresNode, size: Double) -> Double {
        var threshold = Double.infinity
        for r in n.rules {
            if r["type"] == "primFontSz", let v = r["val"].flatMap(Double.init), v.isFinite { threshold = min(threshold, v) }
            if r["type"] == "h", let f = r["fact"].flatMap(Double.init), f.isFinite, f > 1 { return size < threshold ? f : 1 }
        }
        return 1
    }

    /// The room a box's text has, its preset's text rectangle: an ellipse's is the rectangle inscribed in it, a
    /// rounded rectangle's stands in from each corner by 0.29289 of its radius (lab wobsa2: Word's cached text box
    /// of a 121.5 x 109.35 roundRect is 110.82 x 98.67).
    private func textRoom(_ n: DgmPresNode) -> (width: Double, height: Double) {
        switch n.shapeType {
        case "ellipse": return (n.rect.width * 0.7071, n.rect.height * 0.7071)
        case "roundRect":
            let adj = n.adjustments.first { $0.0 == 1 }?.1 ?? 0.16667
            let inset = 2 * 0.29289 * min(0.5, max(0, adj)) * min(n.rect.width, n.rect.height)
            return (n.rect.width - inset, n.rect.height - inset)
        default: return (n.rect.width, n.rect.height)
        }
    }

    /// The height Word gives a node's line: the face's line (Calibri's and Aptos's 1.2207 of the size) at the 90%
    /// spacing Word writes into every node it lays out (lab wobsa2: 36 pt two lines in 80.7 of height, 32 pt two in 71.2).
    private static let wordLine = 1.2207 * 0.9

    /// Word's own rule check of a diagram's text at a font cap: every word whole in its box, and the lines
    /// (`wordLine` of the size) inside the box's height, grown as the layout lets it (lab sa1a-sa2b:
    /// 37, 18, 17 and 8 pt, whole points, from the widest word and the height).
    func wordTextFits(_ root: DgmPresNode, cap: Double) -> Bool {
        for n in root.descendants where n.algType == "tx" && n.shapeType != nil && !n.hideGeom && n.rect.width > 0 {
            let t = wordParagraphs(n)
            guard !t.words.isEmpty else { continue }
            let size = min(n.value("primFontSz") ?? 65, cap)
            guard size > 0, size.isFinite else { continue }
            let side = (n.value("lMarg") ?? 0.56 * size) + (n.value("rMarg") ?? 0.56 * size)
            let vert = (n.value("tMarg") ?? 0.56 * size) + (n.value("bMarg") ?? 0.56 * size)
            let room = textRoom(n)
            let m = wordLines(t.words, bold: t.bold, face: t.face, size: size, width: max(1, room.width - side))
            if !m.whole { return false }
            // (Where it may grow, the check is of the text as it will stand — its last paragraph's space after
            // too, 0.35 of the size: lab sa2b's 9 pt, four lines in a box 34 to 51 high, does not fit; 8 does.)
            let growth = heightGrowth(n, size: size)
            if Double(m.lines) * Self.wordLine * size + (growth > 1 ? 0.35 * size : 0) + vert > room.height * growth + 0.01 { return false }
        }
        return true
    }

    /// Word sets a diagram's text to fit the boxes it ends up with, after the tree was brought down to the frame
    /// (an org chart laid out at ten times its frame, lab sa4: 14 pt in boxes of 121.5 x 77.1, 65 pt asked): the
    /// largest whole size at which every word stands whole and the lines fit, the same for every box, margins
    /// the share of it they were asked as.
    func fitWordText(_ root: DgmPresNode) {
        let boxes = root.descendants.filter { $0.algType == "tx" && $0.shapeType != nil && !$0.hideGeom && $0.rect.width > 0 && !wordParagraphs($0).words.isEmpty }
        guard !boxes.isEmpty else { return }
        var nominal = Double.infinity
        var ratios: [ObjectIdentifier: [String: Double]] = [:]
        for n in boxes {
            let prim = min(n.value("primFontSz") ?? 65, fontCap)
            guard prim > 0, prim.isFinite else { return }
            nominal = min(nominal, prim)
            var r: [String: Double] = [:]
            for m in ["lMarg", "rMarg", "tMarg", "bMarg"] { r[m] = (n.value(m) ?? 0.56 * prim) / prim }
            ratios[ObjectIdentifier(n)] = r
        }
        func fits(_ size: Double) -> Bool {
            for n in boxes {
                let r = ratios[ObjectIdentifier(n)]!
                let t = wordParagraphs(n)
                let room = textRoom(n)
                let m = wordLines(t.words, bold: t.bold, face: t.face, size: size, width: max(1, room.width - (r["lMarg"]! + r["rMarg"]!) * size))
                if !m.whole { return false }
                let growth = heightGrowth(n, size: size)
                if Double(m.lines) * Self.wordLine * size + (growth > 1 ? 0.35 * size : 0) + (r["tMarg"]! + r["bMarg"]!) * size > room.height * growth + 0.01 { return false }
            }
            return true
        }
        if fits(nominal) { return }
        var size = 5.0
        var s = Int(nominal.rounded(.down))
        while s >= 5 { if fits(Double(s)) { size = Double(s); break }; s -= 1 }
        for n in boxes {
            n.wordSize = size
            n.wordMargin = ratios[ObjectIdentifier(n)]!
        }
    }

    /// Word grows a box that the layout lets grow to the height its text takes (lab sa2a: 90.4 where the
    /// boxes' 0.6 of their width is 68.1; the same for every box tied by `op="equ"`).
    func growForText(_ root: DgmPresNode) {
        var grown: [(DgmPresNode, Double)] = []
        for n in root.descendants where n.algType == "tx" && n.shapeType != nil && !n.hideGeom && n.rect.width > 0 && heightGrowth(n, size: n.wordSize ?? min(n.value("primFontSz") ?? 65, fontCap)) > 1 {
            let t = wordParagraphs(n)
            guard !t.words.isEmpty else { continue }
            let size = n.wordSize ?? min(n.value("primFontSz") ?? 65, fontCap)
            guard size > 0, size.isFinite else { continue }
            let side = n.wordSize != nil ? ((n.wordMargin["lMarg"] ?? 0) + (n.wordMargin["rMarg"] ?? 0)) * size : (n.value("lMarg") ?? 0.56 * size) + (n.value("rMarg") ?? 0.56 * size)
            let vert = n.wordSize != nil ? ((n.wordMargin["tMarg"] ?? 0) + (n.wordMargin["bMarg"] ?? 0)) * size : (n.value("tMarg") ?? 0.56 * size) + (n.value("bMarg") ?? 0.56 * size)
            let m = wordLines(t.words, bold: t.bold, face: t.face, size: size, width: max(1, n.rect.width - side))
            let growth = heightGrowth(n, size: size)
            let need = Double(m.lines) * 1.2207 * 0.9 * size + 0.35 * size + vert
            grown.append((n, min(need, n.rect.height * growth)))
        }
        guard let target = grown.map(\.1).max() else { return }
        for (n, _) in grown where target > n.rect.height + 0.01 {
            n.rect = Rect.fromLTWH(n.rect.left, n.rect.center.dy - target / 2, n.rect.width, target)
        }
    }

    /// The smallest font size a layout's rules let its text shrink to, or
    /// nil when it has no such rule.
    private static func fontFloor(_ layout: XNode) -> Double? {
        var floor: Double? = nil
        func walk(_ n: XNode) {
            if n.name == "dgm:rule", let t = n["type"], t == "primFontSz" || t == "secFontSz" {
                let v = n["val"].flatMap(Double.init) ?? 5
                floor = min(floor ?? v, v.isFinite ? max(1, v) : 5)
            }
            n.children.forEach(walk)
        }
        walk(layout)
        return floor
    }

    // MARK: - Building the presentation tree

    private mutating func build(_ def: XNode, point: DgmPoint, iter: (Int, Int), parent: DgmPresNode?) -> DgmPresNode {
        let node = DgmPresNode(name: def["name"] ?? "", point: point, parent: parent)
        node.styleLbl = def["styleLbl"]
        node.iterIndex = iter.0
        node.iterCount = iter.1
        node.order = nextOrder
        nextOrder += 1
        // The data model's presentation variables for this node win over
        // the definition's (a diagram flipped right-to-left).
        for v in def.first("dgm:varLst")?.children ?? [] { node.vars[String(v.name.dropFirst(4))] = v["val"] ?? "" }
        if let pr = model.pres[point.id + "|" + node.name], let lv = pr.first("dgm:presLayoutVars") {
            for v in lv.children { node.vars[String(v.name.dropFirst(4))] = v["val"] ?? "" }
        }
        process(def.children, into: node, point: point, iter: iter)
        return node
    }

    private mutating func process(_ elements: [XNode], into node: DgmPresNode, point: DgmPoint, iter: (Int, Int)) {
        for el in elements {
            switch el.name {
            case "dgm:alg":
                node.algType = el["type"] ?? ""
                for p in el.all("dgm:param") { if let t = p["type"], let v = p["val"] { node.params[t] = v } }
            case "dgm:shape":
                node.shapeType = el["type"]
                node.shapeRot = el["rot"].flatMap(Double.init) ?? 0
                node.hideGeom = el["hideGeom"] == "1" || el["hideGeom"] == "true"
                node.zOrderOff = el["zOrderOff"].flatMap(Int.init) ?? 0
                node.adjustments = (el.first("dgm:adjLst")?.all("dgm:adj") ?? []).compactMap { a in
                    guard let i = a["idx"].flatMap(Int.init), let v = a["val"].flatMap(Double.init) else { return nil }
                    return (i, v)
                }
            case "dgm:presOf":
                node.presOf = select(from: point, axis: el["axis"], ptType: el["ptType"], st: el["st"], cnt: el["cnt"],
                                     step: el["step"], hideLastTrans: true, iter: iter)
            case "dgm:constrLst":
                node.constraints += el.all("dgm:constr")
            case "dgm:ruleLst":
                node.rules += el.all("dgm:rule")
            case "dgm:choose":
                var taken = false
                for branch in el.children where branch.name == "dgm:if" || branch.name == "dgm:else" {
                    if branch.name == "dgm:if" && !condition(branch, point: point, node: node, iter: iter) { continue }
                    process(branch.children, into: node, point: point, iter: iter)
                    taken = true
                    break
                }
                _ = taken
            case "dgm:forEach":
                let fe = el["ref"].flatMap { forEachByName[$0] } ?? el
                let points = select(from: point, axis: fe["axis"], ptType: fe["ptType"], st: fe["st"], cnt: fe["cnt"],
                                    step: fe["step"], hideLastTrans: fe["hideLastTrans"] != "0", iter: iter)
                for (i, p) in points.enumerated() {
                    process(fe.children, into: node, point: p, iter: (i, points.count))
                }
            case "dgm:layoutNode":
                let child = build(el, point: point, iter: iter, parent: node)
                node.children.append(child)
            default:
                break
            }
        }
    }

    /// The points an axis reaches from `point`, by type, sliced by st/cnt/step.
    private func select(from point: DgmPoint, axis: String?, ptType: String?, st: String?, cnt: String?, step: String?,
                        hideLastTrans: Bool, iter: (Int, Int)) -> [DgmPoint] {
        let axes = (axis ?? "self").split(separator: " ").map(String.init)
        let types = (ptType ?? "all").split(separator: " ").map(String.init)
        let starts = (st ?? "").split(separator: " ").map(String.init)
        let counts = (cnt ?? "").split(separator: " ").map(String.init)
        let steps = (step ?? "").split(separator: " ").map(String.init)
        var set = [point]
        // Each step of the axis has its own slice (`axis="ch desOrSelf"
        // st="1 1" cnt="1 0"`: the first child, then all of its subtree).
        for (i, ax) in axes.enumerated() {
            let type = i < types.count ? types[i] : (types.last ?? "all")
            set = set.flatMap { walk(ax, from: $0, type: type, hideLastTrans: hideLastTrans) }
            set = Self.slice(set, st: i < starts.count ? starts[i] : nil, cnt: i < counts.count ? counts[i] : nil,
                             step: i < steps.count ? steps[i] : nil)
        }
        return set
    }

    private static func slice(_ set: [DgmPoint], st: String?, cnt: String?, step: String?) -> [DgmPoint] {
        var start = Int(st ?? "1") ?? 1
        let count = Int(cnt ?? "0") ?? 0
        let stride = max(1, Int(step ?? "1") ?? 1)
        if start < 0 { start = set.count + start + 1 }
        start = max(1, start)
        var out: [DgmPoint] = []
        var i = start - 1
        while i < set.count {
            out.append(set[i])
            if count > 0 && out.count >= count { break }
            i += stride
        }
        return out
    }

    private func walk(_ axis: String, from q: DgmPoint, type: String, hideLastTrans: Bool) -> [DgmPoint] {
        // Transitions live in the sibling sequence; nodes in the tree.
        let transitions = type == "sibTrans" || type == "parTrans"
        var base: [DgmPoint]
        switch axis {
        case "self": base = [q]
        case "ch":
            base = transitions ? q.children.flatMap { [$0.parTrans, $0.sibTrans].compactMap { $0 } } : q.children
        case "des": base = q.descendants
        case "desOrSelf": base = [q] + q.descendants
        case "par": base = q.parent.map { [$0] } ?? []
        case "ancst": base = q.ancestors
        case "ancstOrSelf": base = [q] + q.ancestors
        case "followSib", "precedSib":
            let seq = q.siblingSequence
            guard let i = seq.firstIndex(where: { $0 === q }) else { return [] }
            base = axis == "followSib" ? Array(seq[(i + 1)...]) : Array(seq[..<i])
        case "root": base = [model.root]
        default: base = []
        }
        if transitions && hideLastTrans && type == "sibTrans" {
            // The last sibling's transition goes nowhere: hidden.
            base = base.filter { t in
                guard let d = t.cxnDst.flatMap({ model.points[$0] }), let par = d.parent else { return true }
                return par.children.last !== d
            }
        }
        return base.filter { matches($0, type) }
    }

    private func matches(_ p: DgmPoint, _ type: String) -> Bool {
        switch type {
        case "all": return true
        case "node": return p.isNode
        case "asst": return p.type == "asst"
        case "nonAsst": return p.type == "node"
        case "nonNorm": return p.type == "asst"
        case "doc": return p.type == "doc"
        default: return p.type == type
        }
    }

    private func condition(_ el: XNode, point: DgmPoint, node: DgmPresNode, iter: (Int, Int)) -> Bool {
        let fn = el["func"] ?? "cnt"
        let op = el["op"] ?? "equ"
        let val = el["val"] ?? ""
        let points = select(from: point, axis: el["axis"], ptType: el["ptType"], st: el["st"], cnt: el["cnt"],
                            step: el["step"], hideLastTrans: true, iter: iter)
        var lhs: String
        switch fn {
        case "cnt": lhs = String(points.count)
        case "pos": lhs = String(iter.0 + 1)
        case "revPos": lhs = String(iter.1 - iter.0)
        case "posEven": lhs = (iter.0 + 1) % 2 == 0 ? "1" : "0"
        case "posOdd": lhs = (iter.0 + 1) % 2 == 1 ? "1" : "0"
        case "depth": lhs = String(point.depth)
        case "maxDepth": lhs = String(points.map { $0.depth - point.depth }.max() ?? 0)
        case "var":
            let arg = el["arg"] ?? ""
            lhs = node.variable(arg) ?? Self.defaultVar(arg)
            // A variable named without a value has its default: an org
            // chart's `<dgm:hierBranch/>` is "std", not nothing (which matched
            // no branch, and drew a standard block with hanging connectors).
            if lhs.isEmpty { lhs = Self.defaultVar(arg) }
            if arg == "hierBranch", lhs == "init" {
                // "init" is PowerPoint's own choice, not one the definition
                // has a branch for: a node whose children are all leaves hangs
                // them to its right, any other — and the top of the chart —
                // sets them side by side (org-chart2 against its picture).
                var declaring: DgmPresNode? = node
                while let d = declaring, d.vars[arg] == nil { declaring = d.parent }
                let p = (declaring ?? node).point
                let kids = p.children.filter { $0.type == "node" }
                let top = p.parent == nil || p.parent?.type == "doc"
                let leaves = kids.allSatisfy { k in !k.children.contains { $0.type == "node" || $0.type == "asst" } }
                lhs = !top && kids.count >= 2 && leaves ? "r" : "std"
            }
        default: lhs = ""
        }
        if let a = Double(lhs), let b = Double(val) {
            switch op {
            case "equ": return a == b
            case "neq": return a != b
            case "gt": return a > b
            case "gte": return a >= b
            case "lt": return a < b
            case "lte": return a <= b
            default: return false
            }
        }
        // Booleans spell themselves "true"/"1".
        let truth: [String: String] = ["true": "1", "false": "0"]
        let l = truth[lhs] ?? lhs, r = truth[val] ?? val
        return op == "neq" ? l != r : l == r
    }

    private static func defaultVar(_ name: String) -> String {
        switch name {
        case "dir": return "norm"
        case "hierBranch": return "std"
        case "animLvl", "animOne": return "none"
        case "bulletEnabled": return "0"
        case "chMax", "chPref": return "-1"
        case "resizeHandles": return "rel"
        case "orgChart": return "0"
        default: return ""
        }
    }

    // MARK: - Constraints

    private static let margins: Set<String> = ["lMarg", "tMarg", "rMarg", "bMarg"]

    /// The constraint types that are lengths on the diagram (margins are not).
    private static let lengths: Set<String> = ["w", "h", "l", "t", "r", "b", "ctrX", "ctrY",
                                               "lOff", "tOff", "rOff", "bOff", "ctrXOff", "ctrYOff",
                                               "wOff", "hOff", "diam", "sp", "sibSp", "secSibSp", "begPad", "endPad"]

    private func targets(_ node: DgmPresNode, for scope: String?, name: String?, ptType: String?) -> [DgmPresNode] {
        var list: [DgmPresNode]
        switch scope ?? "self" {
        case "ch": list = node.children
        case "des": list = node.descendants
        default: list = [node]
        }
        if let name { list = list.filter { $0.name == name } }
        if let ptType {
            let types = ptType.split(separator: " ").map(String.init)
            list = list.filter { n in types.contains { matches(n.point, $0) } }
        }
        return list
    }

    private func applyConstraints(_ node: DgmPresNode, selfOnly: Bool = false, proportionCapsOnly: Bool = false) {
        for c in node.constraints {
            guard let type = c["type"] else { continue }
            let scope = c["for"] ?? "self"
            if selfOnly && scope != "self" { continue }
            if proportionCapsOnly && !(scope == "self" && c["op"] == "lte" && c["refFor"] == nil
                                       && ["w", "h"].contains(type) && ["w", "h"].contains(c["refType"] ?? "")) { continue }
            let fact = c["fact"].flatMap(Double.init) ?? 1
            let op = c["op"] ?? "equ"
            if type.hasSuffix("FontSz"), c["op"] == "equ" {
                // Every shape under it is of the group, whatever its point
                // type: cycleMatrix's quadrants end at 43 together and its
                // side boxes at 12, where one smallest size for all the
                // diagram's 65 pt text made them all 16.
                // (Keyed by the constraint, not the node that holds it: an org
                // chart's every box repeats one definition, and all end at
                // PowerPoint's one 30 pt.)
                var group = "\(ObjectIdentifier(c).hashValue)"
                // Equal to another shape's size: one group with that shape
                // (process3's text under its heading, both PowerPoint's 34).
                if let refType = c["refType"], refType.hasSuffix("FontSz"), c["refFor"] != nil || c["refForName"] != nil {
                    let refs = targets(node, for: c["refFor"], name: c["refForName"], ptType: nil)
                    if let g = refs.lazy.compactMap(\.sizeGroup).first { group = g }
                    for r in refs { r.sizeGroup = group }
                }
                for t in targets(node, for: scope, name: c["forName"], ptType: nil) { t.sizeGroup = group }
            }
            let ts = targets(node, for: scope, name: c["forName"], ptType: c["ptType"])
            if ts.isEmpty { continue }
            if let refType = c["refType"] {
                let refs = targets(node, for: c["refFor"], name: c["refForName"], ptType: c["refPtType"])
                for t in ts {
                    // The referred node: the first match, or the target itself
                    // when the reference names its own kind (h = 0.6 w).
                    let ref = refs.first { $0 === t } ?? refs.first ?? node
                    // A sibling measured from is held to its own proportions
                    // first: hList1's body starts under a heading capped at
                    // 0.4 of its width, not under the height the font asked
                    // for. (Only those: hProcess3's text is capped by a user
                    // variable that PowerPoint lets it outgrow.)
                    if ref !== t, ref !== node, !ref.laidOut { applyConstraints(ref, proportionCapsOnly: true) }
                    guard var base = ref.value(refType) ?? (refType == "primFontSz" ? min(65, fontCap) : nil), base.isFinite else { continue }
                    // A size or place given as a multiple of a font size is
                    // that many millimetres: hProcess3's arrow is twice its
                    // 50 pt text, and 100 mm tall in PowerPoint's export
                    // (lo-smartart-linear-rule). Read as points, every such
                    // box was 2.8 times too small and its text shrunk into it.
                    // (A margin is not: desTx's 0.3 of 65 pt is 19.5 pt in.)
                    if refType.hasSuffix("FontSz"), Self.lengths.contains(type) {
                        base *= 72 / 25.4
                        if op == "equ", type == "w" || type == "h" { t.fontSized.insert(type) }
                    }
                    set(t, type, base * fact, op)
                    if t === node, op == "equ" { t.selfSet.insert(type) }
                    if ref !== t, op == "equ" { t.sizeRef[type] = ref.name; t.sizeFact[type] = fact }
                    if op == "lte", ref === t, type == "h", refType == "w" { t.heightCappedByWidth = true }
                    // (A factor of a thousand is not a proportion: `h` = 1000 `w`
                    // is how a layout says "as tall as it needs", and kept in
                    // step with it, a step as tall as the frame was a third
                    // of a point wide — accent-process's boxes, gone.)
                    if ref === t, ["w", "h"].contains(type), ["w", "h"].contains(refType), type != refType, op == "equ",
                       fact < 100, fact > 0.01 {
                        t.derived[type] = (refType, fact)
                    }
                }
            } else if let v = c["val"].flatMap(Double.init), v.isFinite {
                for t in ts {
                    set(t, type, v * fact, op)
                    if t === node, op == "equ" { t.selfSet.insert(type) }
                }
            } else if c["val"] == "INF" {
                // No bound at all: the contents' size (no room to spare —
                // `layoutLinear`).
            } else if c["val"] == nil, Self.margins.contains(type) {
                // A margin named with no value is the schema's 0 — not the
                // default a margin no constraint names gets (`textBody`).
                for t in ts { set(t, type, 0, op) }
            }
        }
        // A text box whose rule lets its height grow (`h` INF) is as tall as
        // its text needs where the constraint gave less: PowerPoint's print
        // of vertical-bracket-list holds 65 pt in boxes of 110.8, where the
        // constraint's 0.55 x 65 mm is 101.3 (a line at 1.1046 of the size
        // and the margins: the bracket's 19.5 pt margins make the 71.8 pt
        // line a box of 110.8; lab smartfit, the same at every frame height).
        if !wordLayout, node.algType == "tx", node.rules.contains(where: { $0["type"] == "h" && $0["val"] == "INF" }),
           let h = node.vals["h"], let prim = node.value("primFontSz"),
           let tm = node.value("tMarg"), let bm = node.value("bMarg") {
            let lines = node.presOf.compactMap { $0.text }.flatMap { $0.all("a:p") }
                .filter { p in p.all("a:r").contains { !($0.first("a:t")?.text ?? "").isEmpty } }.count
            if lines > 0 {
                let need = Double(lines) * 1.1046 * prim + tm + bm
                if need > h { node.vals["h"] = need }
            }
            if let g = slideGrow, g > (node.vals["h"] ?? 0) { node.vals["h"] = g }
        }
    }

    /// A child's natural size along `dim` before it is laid out: its
    /// constraint, or — a container with none — what its children add up
    /// to (a row of shapes is as tall as its tallest); a shape with none
    /// fills what it is offered.
    private func measure(_ c: DgmPresNode, _ dim: String, avail: Double) -> Double {
        applyConstraints(c, selfOnly: true)
        if let v = c.vals[dim], v.isFinite {
            // (A row or column of no shape of its own is at least what its
            // children add up to along it, or the widest across: smartart-children's each parent as wide
            // as the frame by its constraint, holding two children as wide
            // and a space — PowerPoint scales the whole, nested, at once,
            // its outer space 0.168 of a child, the inner half that; held
            // to the frame, the parent's row was squeezed twice over.)
            if let content = settledContent(c, dim) { return min(max(v, content), c.caps[dim] ?? .infinity) }
            return min(v, c.caps[dim] ?? .infinity)
        }
        if c.isSpace || c.isConnector { return 0 }
        // (A container with nothing in it — hierarchy4's row of children
        // under a node that has none — takes no room: counted as the whole
        // height, it left the boxes above a third of theirs.)
        if c.shapeType == nil, c.children.isEmpty, c.algType == "lin" { return 0 }
        if c.shapeType != nil || c.children.isEmpty { return min(avail, c.caps[dim] ?? .infinity) }
        let dir = c.params["linDir"] ?? "fromL"
        let along = c.algType == "lin" && ((dim == "w") == (dir == "fromL" || dir == "fromR"))
        var total = 0.0
        for k in c.children {
            let m = measure(k, dim, avail: avail)
            total = along ? total + m : max(total, m)
        }
        return min(total, c.caps[dim] ?? .infinity)
    }

    /// What a row or column of no shape of its own holds along `dim`
    /// when every child's size there is settled by a constraint (or is a
    /// space with none): the sum along it, the widest across. Nil when
    /// any child only fills what it is offered, or is sized below nothing.
    private func settledContent(_ c: DgmPresNode, _ dim: String) -> Double? {
        guard c.algType == "lin", c.shapeType == nil, !c.children.isEmpty else { return nil }
        let dir = c.params["linDir"] ?? "fromL"
        let along = (dim == "w") == (dir == "fromL" || dir == "fromR")
        var sizes: [Double] = []
        for k in c.children {
            if let v = k.vals[dim], v.isFinite {
                sizes.append(max(v, settledContent(k, dim) ?? 0))
            } else if k.isSpace || k.isConnector {
                sizes.append(0)
            } else if let inner = settledContent(k, dim) {
                sizes.append(inner)
            } else {
                return nil
            }
        }
        // (A negative size is an overlap — linear-rule's arrow drawn back
        // under its row, `w` = −1 × the row's — not room the row holds.)
        guard sizes.allSatisfy({ $0 >= 0 }) else { return nil }
        return along ? sizes.reduce(0, +) : sizes.max()
    }

    private func set(_ t: DgmPresNode, _ type: String, _ v: Double, _ op: String) {
        let v = type.hasSuffix("FontSz") ? min(v, fontCap) : v
        switch op {
        case "lte":
            t.caps[type] = min(t.caps[type] ?? v, v)
            // A size tied to the other (h = w) takes the other with it when
            // it is capped: the circle stays round, as small as its row.
            if let d = t.derived[type], d.fact > 0 {
                t.caps[d.ref] = min(t.caps[d.ref] ?? .infinity, v / d.fact)
                if let w = t.vals[d.ref], w > v / d.fact { t.vals[d.ref] = v / d.fact }
                if let h = t.vals[type], h > v { t.vals[type] = v }
            }
        case "gte": t.floors[type] = max(t.floors[type] ?? v, v)
        default: t.vals[type] = v
        }
    }

    // MARK: - Layout

    /// Lays `node` out within its rect, placing its children.
    /// A child held to at least a sibling's height (`h` `gte`, the bracket
    /// beside its text) takes the height the sibling grew to, about its own
    /// middle: PowerPoint's braces stand as tall as the text they hold.
    private func holdMinimumHeights(_ node: DgmPresNode) {
        for c in node.constraints where c["type"] == "h" && c["op"] == "gte" && c["for"] == "ch" && c["refFor"] == "ch" {
            guard let name = c["forName"], let refName = c["refForName"], c["refType"] == "h" else { continue }
            guard let ref = node.children.first(where: { $0.name == refName && !$0.isSpace }) else { continue }
            for t in node.children where t.name == name && t.rect.height > 0 && t.rect.height < ref.rect.height - 0.01 {
                t.rect = Rect.fromCenter(center: t.rect.center, width: t.rect.width, height: ref.rect.height)
            }
        }
    }

    private func layoutNode(_ node: DgmPresNode) {
        node.laidOut = true
        applyConstraints(node)
        if node.parent != nil {
            // The node's own caps (h at most 0.4 w) can only make the slot
            // its parent gave it smaller.
            var w = min(node.rect.width, node.caps["w"] ?? .infinity), h = min(node.rect.height, node.caps["h"] ?? .infinity)
            // (A size of 1 is a unit for the node's proportions, `w` = 1
            // and `h` = 1.06 `w`, not a point: taken as a width, a snake's
            // item collapsed to a line down its middle and its contents were
            // laid out from there, half an item too low.)
            if node.selfSet.contains("w"), let v = node.vals["w"], v > 1.5 { w = min(w, v) }
            if node.selfSet.contains("h"), let v = node.vals["h"], v > 1.5, (node.vals["w"] ?? 2) > 1.5 { h = min(h, v) }
            if w < node.rect.width - 0.01 || h < node.rect.height - 0.01 {
                // (A turned one about its middle, where it was placed: a
                // cycle's arrows, set on the chord between their nodes and
                // capped after, stood half their height above it.)
                node.rect = node.rotation != 0 ? Rect.fromCenter(center: node.rect.center, width: w, height: h)
                    : Rect.fromLTWH(node.rect.left, node.rect.top, w, h)
            }
        }
        if let ar = node.params["ar"].flatMap(Double.init), ar > 0, node.rect.width > 0, node.rect.height > 0 {
            // A fixed aspect (a radial diagram's square), centred.
            var w = node.rect.width, h = node.rect.height
            if w / h > ar { w = h * ar } else { h = w / ar }
            if abs(w - node.rect.width) > 0.01 || abs(h - node.rect.height) > 0.01 {
                node.rect = Rect.fromCenter(center: node.rect.center, width: w, height: h)
                // Its children's sizes are of the square, not of the slot it
                // was cut from: cycleMatrix's quadrants are 0.433 of the
                // circle each way, and were 208 × 139 where PowerPoint's are
                // 138.6 square.
                applyConstraints(node)
            }
        }
        switch node.algType {
        case "lin":
            layoutLinear(node)
            if !wordLayout { holdMinimumHeights(node) }
        case "snake": layoutSnake(node)
        case "cycle": layoutCycle(node)
        case "hierRoot": layoutHierRoot(node)
        case "hierChild": layoutHierChild(node)
        case "pyra": layoutPyramid(node)
        case "sp", "tx", "conn", "space":
            // A connector's own text sits in its box.
            for c in node.children {
                c.rect = node.rect
                layoutNode(c)
            }
        default: layoutComposite(node)
        }
    }

    private func size(_ c: DgmPresNode, _ dim: String, within avail: Double) -> Double {
        if c.isSpace || c.isConnector { return c.vals[dim] ?? 0 }
        return measure(c, dim, avail: avail)
    }

    private func layoutComposite(_ node: DgmPresNode) {
        for c in node.children {
            var w = measure(c, "w", avail: node.rect.width), h = measure(c, "h", avail: node.rect.height)
            var x = 0.0, y = 0.0
            var w0 = 0.0, h0 = 0.0
            // Two edges given size it between them (l and r: w = r - l).
            if let l = c.vals["l"], let r = c.vals["r"], c.vals["w"] == nil { w = r - l }
            if let t = c.vals["t"], let b = c.vals["b"], c.vals["h"] == nil { h = b - t }
            if let l = c.vals["l"] { x = l } else if let cx = c.vals["ctrX"] { x = cx - w / 2 } else if let r = c.vals["r"] { x = r - w }
            if let t = c.vals["t"] { y = t } else if let cy = c.vals["ctrY"] { y = cy - h / 2 } else if let b = c.vals["b"] { y = b - h }
            // An edge's offset moves that edge — or, where the size is given
            // and the box hangs from one edge, the whole box: cycleMatrix's
            // quadrants keep their 0.433 and stand 1% off the middle, as
            // PowerPoint's 138.6-point squares do.
            let fixedW = c.vals["w"] != nil && !(c.vals["l"] != nil && c.vals["r"] != nil)
            let fixedH = c.vals["h"] != nil && !(c.vals["t"] != nil && c.vals["b"] != nil)
            if let o = c.vals["lOff"] { x += o; if !fixedW { w -= o } }
            if let o = c.vals["rOff"] { if fixedW { x += o } else { w += o } }
            if let o = c.vals["tOff"] { y += o; if !fixedH { h -= o } }
            if let o = c.vals["bOff"] { if fixedH { y += o } else { h += o } }
            // A rule letting a size grow without bound (`val="INF"`) lets it
            // take what is left of the composite, within its own cap.
            func unbounded(_ type: String) -> Bool { c.rules.contains { $0["type"] == type && $0["val"] == "INF" } }
            // (A composite that is itself only "as tall as it needs" — `h`
            // a thousand `w` — has no height to hand out: its children keep
            // the ones their constraints gave them.)
            let nominalH = node.vals["h"].map { $0 > 50 * max(1, node.rect.width) } ?? false
            // (Not a size a constraint gave: that rule is leave to grow for
            // its text, and hList1's empty body is its 1.22 × 65 mm in
            // PowerPoint, not the rest of the column.)
            if unbounded("h"), !nominalH, c.vals["h"] == nil { h = max(h, min(c.caps["h"] ?? .infinity, node.rect.height - y)) }
            if unbounded("w"), c.vals["w"] == nil { w = max(w, min(c.caps["w"] ?? .infinity, node.rect.width - x)) }
            w0 = w; h0 = h
            // The author's own resizing (`custScaleX`/`Y`), about the
            // box's middle and after the constraints: composite-infer-right's
            // picture is 70.8% of its fifth, its text where it was.
            if !(wordLayout && c.algType == "tx"), let pr = model.pres[c.point.id + "|" + c.name] {
                if let sx = pr["custScaleX"].flatMap(Double.init), sx > 0 { x += w * (1 - sx / 100_000) / 2; w *= sx / 100_000 }
                if let sy = pr["custScaleY"].flatMap(Double.init), sy > 0 { y += h * (1 - sy / 100_000) / 2; h *= sy / 100_000 }
            }
            // The author's own move (`custLinFactX`/`Y` and the neighbour ones, in 1/100000 of the box's
            // own unscaled width and height): the funnel1 print, every shape of it, to 0.1 pt.
            var moved = Offset.zero
            if !(wordLayout && c.algType == "tx"), let pr = model.pres[c.point.id + "|" + c.name] {
                func f(_ k: String) -> Double { pr[k].flatMap(Double.init) ?? 0 }
                moved = Offset((f("custLinFactX") + f("custLinFactNeighborX")) / 100_000 * w0, (f("custLinFactY") + f("custLinFactNeighborY")) / 100_000 * h0)
            }
            c.rect = Rect.fromLTWH(node.rect.left + x, node.rect.top + y, w, h)
            layoutNode(c)
            // A child that came out smaller than its slot keeps the
            // anchoring it was placed by (centred on ctrY, or against the
            // right or bottom edge).
            if let box = extent(of: [c]), box.width > 0, box.height > 0 {
                var d = Offset.zero
                if c.vals["l"] == nil, let cx = c.vals["ctrX"] { d = Offset(node.rect.left + cx - box.center.dx, d.dy) }
                else if c.vals["l"] == nil, let r = c.vals["r"] { d = Offset(node.rect.left + r - box.right, d.dy) }
                if c.vals["t"] == nil, let cy = c.vals["ctrY"] { d = Offset(d.dx, node.rect.top + cy - box.center.dy) }
                else if c.vals["t"] == nil, let b = c.vals["b"] { d = Offset(d.dx, node.rect.top + b - box.bottom) }
                if abs(d.dx) > 0.01 || abs(d.dy) > 0.01 { shift(c, d) }
            }
            c.move = moved
        }
        // A composite is as big as what it holds (its slot stays where its
        // parent put it; the size is for alignment).
        if node.parent != nil, let u = extent(of: node.children) {
            // (Held to its slot's height where a constraint asked for all of it:
            // hProcess11's two kinds of step are each as tall as the line, text
            // above or below its circle, and centred by what they hold they
            // stood off the line's middle.)
            if wordLayout, let h = node.vals["h"], node.rect.height > 0, h >= node.rect.height - 0.5, node.vals["w"] != nil {
                node.rect = Rect.fromLTRB(u.left, min(u.top, node.rect.top), u.right, max(u.bottom, node.rect.bottom))
                node.heldSlot = true
            } else { node.rect = u }
        }
    }

    /// The box round the visible children (a hidden text box does not count).
    private func union(of nodes: [DgmPresNode]) -> Rect? {
        var r: Rect? = nil
        for c in nodes where !(c.isSpace && c.shapeType == nil) && !c.hideGeom && !(c.isConnector && c.rect.isEmpty) {
            let box = c.shapeType == nil ? union(of: c.children) : c.rect
            guard let box, box.width > 0 || box.height > 0 else { continue }
            r = r.map { Rect.fromLTRB(min($0.left, box.left), min($0.top, box.top), max($0.right, box.right), max($0.bottom, box.bottom)) } ?? box
        }
        return r
    }

    /// The box the children take up, spaces included (what a container
    /// is, for its own parent to place): a space is real room, even if
    /// nothing is drawn in it. So is a shape drawn as nothing (`hideGeom`):
    /// pList2's invisiNode holds the top of each item, and left out, the
    /// item was centred in its row 8 pt above PowerPoint's.
    private func extent(of nodes: [DgmPresNode]) -> Rect? {
        var r: Rect? = nil
        for c in nodes where !(c.isConnector && c.rect.isEmpty) {
            let box: Rect?
            if c.shapeType == nil && !c.isSpace {
                // A line knows its own run (spaces included) once laid out.
                box = (c.algType == "lin" || c.heldSlot) && c.laidOut ? c.rect : extent(of: c.children)
            } else if c.isSpace && c.shapeType == nil {
                // A space has no box of its own; the line it sits in counts
                // it along its direction (`layoutLinear`).
                box = nil
            } else { box = c.rect }
            guard let box, box.width > 0 || box.height > 0 else { continue }
            let l = min(box.left, box.right), t = min(box.top, box.bottom), rr = max(box.left, box.right), b = max(box.top, box.bottom)
            r = r.map { Rect.fromLTRB(min($0.left, l), min($0.top, t), max($0.right, rr), max($0.bottom, b)) } ?? Rect.fromLTRB(l, t, rr, b)
        }
        return r
    }

    /// The author's width scale (`custScaleX`) of the first node inside `c` that has one, as a factor.
    private func customScale(_ c: DgmPresNode) -> Double? {
        for d in c.children {
            if let sx = model.pres[d.point.id + "|" + d.name]?["custScaleX"].flatMap(Double.init), sx > 0 { return sx / 100_000 }
            if let sx = customScale(d) { return sx }
        }
        return nil
    }

    private func narrow(_ c: DgmPresNode, _ sx: Double) {
        for d in c.children {
            if let k = model.pres[d.point.id + "|" + d.name]?["custScaleX"].flatMap(Double.init), k > 0, d.rect.width > 0 {
                d.rect = Rect.fromLTWH(d.rect.left + d.rect.width * (1 - sx) / 2, d.rect.top, d.rect.width * sx, d.rect.height)
                return
            }
            narrow(d, sx)
        }
    }

    private func layoutLinear(_ node: DgmPresNode, forceDir: String? = nil) {
        let dir = forceDir ?? node.params["linDir"] ?? "fromL"
        let horizontal = dir == "fromL" || dir == "fromR"
        let P = horizontal ? "w" : "h", S = horizontal ? "h" : "w"
        let availP = horizontal ? node.rect.width : node.rect.height
        let availS = horizontal ? node.rect.height : node.rect.width
        var primary: [Double] = [], secondary: [Double] = [], baseP: [Double] = []
        for c in node.children {
            if c.shapeType == nil && c.children.isEmpty && !c.isSpace && !c.isConnector {
                // A container with nothing in it (a leaf's children row).
                primary.append(0); secondary.append(0); baseP.append(0)
                continue
            }
            var p = size(c, P, within: availP)
            var s = c.isSpace || c.isConnector ? (c.vals[S] ?? availS)
                : min(size(c, S, within: availS), availS)
            // A size following the other (h = 0.6 w) stays in step, and
            // within the slot.
            if let d = c.derived[S], d.ref == P { s = p * d.fact; if s > availS { s = availS; p = s / d.fact } }
            if let d = c.derived[P], d.ref == S { p = s * d.fact }
            // A space or connector sized as a share of the node it follows is that share of the node AS
            // SET, after the height held it down: process1's arrow gap is 0.4 of a node 240 wide in a
            // frame 144 high, not of the frame's 432 (Word's print of lab sa1a: nodes 113.5, gaps 45.4).
            if wordLayout, c.isSpace || c.isConnector, let name = c.sizeRef[P], let fact = c.sizeFact[P],
               let at = node.children.indices.first(where: { $0 < primary.count && node.children[$0].name == name && !node.children[$0].isSpace && !node.children[$0].isConnector }) {
                p = baseP[at] * fact
            }
            baseP.append(p)
            // A step its author made wider (`custScaleX` over 1 on the text inside it) takes that much more of
            // the line, the gaps staying a share of the step as constrained: Word's print of lab sa-lin
            // (hProcess3, three steps, the third 1.42454 wide: steps 120.7, 120.7, 172.0 and gaps 24.1 where
            // fit alike). A narrower one keeps its slot and draws centred in it (below).
            if !c.isSpace, !c.isConnector, horizontal, let sx = customScale(c), sx > 1 { p *= sx }
            primary.append(p); secondary.append(s)
        }
        // Too long for the slot: everything shrinks together, spaces too —
        // unless the rules name what may shrink (`rule type="w" val="0"`
        // on the process steps, never on the arrow behind them).
        let sum = primary.reduce(0, +)
        let shrinkable = Set(node.rules.filter { $0["type"] == P && $0["val"] == "0" }.compactMap { $0["forName"] })
        if sum > availP + 0.01, sum > 0 {
            var flexible = node.children.indices.filter {
                shrinkable.contains(node.children[$0].name) || shrinkable.contains(node.children[$0].sizeRef[P] ?? "")
            }
            if flexible.isEmpty { flexible = Array(node.children.indices); if !node.children.contains(where: { $0.fontSized.contains(P) }) { squeezedUnruled.on = true } }
            let fixed = node.children.indices.filter { !flexible.contains($0) }.map { primary[$0] }.reduce(0, +)
            let flex = flexible.map { primary[$0] }.reduce(0, +)
            let k = flex > 0 ? max(0, (availP - fixed) / flex) : 1
            for i in flexible {
                primary[i] *= k
                let c = node.children[i]
                if c.isSpace || c.isConnector { continue }
                if let d = c.derived[S], d.ref == P { secondary[i] = min(availS, primary[i] * d.fact) }
            }
        }
        // (Room to spare is not handed to the children a rule lets grow
        // without bound, `rule type="h" val="INF"`: the rule lets them grow
        // for their text, and PowerPoint sets list1's one short item at
        // its constraints' 0.82 and 0.7 × 65 mm, centred, where shared out
        // it filled the frame — vertical-box-list, linear-rule-vert.)
        let total = primary.reduce(0, +)
        let align = horizontal ? (node.params["horzAlign"] ?? "ctr") : (node.params["vertAlign"] ?? "mid")
        var cursor: Double
        switch align {
        case "l", "t": cursor = 0
        case "r", "b": cursor = availP - total
        default: cursor = (availP - total) / 2
        }
        let nodeAlign = horizontal ? (node.params["nodeVertAlign"] ?? "mid") : (node.params["nodeHorzAlign"] ?? "ctr")
        let reversed = dir == "fromR" || dir == "fromB"
        let order = reversed ? Array(node.children.indices.reversed()) : Array(node.children.indices)
        let startP = cursor
        var endP = cursor
        for i in order {
            let c = node.children[i]
            let p = primary[i], s = secondary[i]
            var offS: Double
            switch nodeAlign {
            case "l", "t": offS = 0
            case "r", "b": offS = availS - s
            default: offS = (availS - s) / 2
            }
            c.rect = horizontal
                ? Rect.fromLTWH(node.rect.left + cursor, node.rect.top + offS, p, s)
                : Rect.fromLTWH(node.rect.left + offS, node.rect.top + cursor, s, p)
            cursor += p
            endP = max(endP, cursor)
            layoutNode(c)
            // A step the author made narrower draws so, centred in the slot it kept.
            if !c.isSpace, !c.isConnector, horizontal, let sx = customScale(c), sx < 1 { narrow(c, sx) }
            // A connector keeps its begin and end pads (a share of the gap it spans) clear of the nodes it joins:
            // Word's print of lab sa1a, gap 45.4, has the arrow 24.1 wide from 11.4 in (0.25 and 0.22).
            if wordLayout, c.isConnector, horizontal, c.shapeType != nil {
                func pad(_ type: String) -> Double {
                    c.constraints.first { $0["type"] == type && $0["refType"] == "connDist" }.flatMap { $0["fact"].flatMap(Double.init) } ?? 0
                }
                let beg = pad("begPad"), end = pad("endPad")
                if beg + end > 0, beg + end < 1 {
                    let tall = c.derived["h"].flatMap { $0.ref == "w" ? p * $0.fact : nil } ?? c.rect.height
                    c.rect = Rect.fromLTWH(c.rect.left + beg * p, c.rect.center.dy - tall / 2, p * (1 - beg - end), tall)
                }
            }
        }
        // What a child turned out to hold is what gets aligned across the
        // line (a chevron shorter than its slot sits in the middle of it),
        // and the line is as big as its contents.
        for c in node.children where !c.isSpace {
            let box = extent(of: [c]) ?? c.rect
            let size = horizontal ? box.height : box.width
            let current = horizontal ? box.top - node.rect.top : box.left - node.rect.left
            let wanted: Double
            switch nodeAlign {
            case "l", "t": wanted = 0
            case "r", "b": wanted = availS - size
            default: wanted = (availS - size) / 2
            }
            if abs(wanted - current) > 0.01 { shift(c, horizontal ? Offset(0, wanted - current) : Offset(wanted - current, 0)) }
        }
        // A connector that names the nodes it joins (`srcNode`, `dstNode`)
        // stands midway between those two, not in the middle of its slot:
        // accent-process's arrow runs between the headers "a" and "cc", in
        // PowerPoint's print, where it sat level with the whole columns.
        for (i, c) in node.children.enumerated() where c.isConnector {
            guard let src = c.params["srcNode"], let dst = c.params["dstNode"] else { continue }
            let before = node.children[..<i].last { !$0.isConnector && !$0.isSpace }
            let after = node.children[(i + 1)...].first { !$0.isConnector && !$0.isSpace }
            func named(_ n: DgmPresNode?, _ name: String) -> Rect? {
                guard let n else { return nil }
                if n.name == name, n.rect.width > 0 { return n.rect }
                for k in n.children { if let r = named(k, name) { return r } }
                return nil
            }
            guard let a = named(before, src), let b = named(after, dst) else { continue }
            let mid = horizontal ? Offset((a.right + b.left) / 2, (a.center.dy + b.center.dy) / 2)
                                 : Offset((a.center.dx + b.center.dx) / 2, (a.bottom + b.top) / 2)
            shift(c, Offset(mid.dx - c.rect.center.dx, mid.dy - c.rect.center.dy))
        }
        // The line is as long as its run of children, spaces included, and
        // as deep as what they hold.
        if node.parent != nil, let u = extent(of: node.children) {
            node.rect = horizontal
                ? Rect.fromLTRB(min(u.left, node.rect.left + startP), u.top, max(u.right, node.rect.left + endP), u.bottom)
                : Rect.fromLTRB(u.left, min(u.top, node.rect.top + startP), u.right, max(u.bottom, node.rect.top + endP))
        }
    }

    private func layoutSnake(_ node: DgmPresNode) {
        let items = node.children.filter { !$0.isSpace && !$0.isConnector }
        guard let first = items.first else { return }
        let spaces = node.children.filter { $0.isSpace || $0.isConnector }
        let W = node.rect.width, H = node.rect.height
        // The item's own constraints first, for its proportions (`h` = 1.06
        // `w` under a `w` of 1: a shape, not a size) — the width this grid
        // gave it stands.
        let given = first.vals["w"]
        applyConstraints(first, selfOnly: true)
        if let given { first.vals["w"] = given }
        var w = first.value("w") ?? W, h = first.value("h") ?? H
        if let d = first.derived["h"], d.ref == "w" { h = w * d.fact } else if let d = first.derived["w"], d.ref == "h" { w = h * d.fact }
        // An item of a fixed aspect (its composite's `ar`) is that shape
        // in the grid, whatever the frame's: PictureStrips' strips are
        // three times as wide as tall, and PowerPoint stacks three of
        // them in one column, where sized as the frame two fit across.
        if let ar = first.params["ar"].flatMap(Double.init), ar > 0 {
            let side = min(w, h * ar)
            w = side; h = side / ar
        }
        let n = items.count
        // PictureStrips is sized as PowerPoint's built-in one (measured at
        // n = 1...6): strips of aspect 3, one column up to four of them and
        // two from five, row gap 0.1325 of a strip's height and column gap
        // twice that, the strips (with the picture bar's 0.03 overhang)
        // centred in the frame.
        if layout["uniqueId"] == "urn:microsoft.com/office/officeart/2008/layout/PictureStrips",
           first.params["ar"].flatMap(Double.init) == 3, (node.params["flowDir"] ?? "row") == "row" {
            let g = 0.1325, over = 0.03
            // (Where the height limits them PowerPoint's own rule is not known:
            // n = 3 and 4 measured, the rest by the frame less a tenth.)
            var bestH = 0.0, bestC = 1
            for c in 1 ... min(2, n) {
                let r = (n + c - 1) / c
                let byWidth = W / (3 * Double(c) + Double(c - 1) * 2 * g)
                let byHeight: Double
                if c == 1, n == 3 { byHeight = 117.7 / 426.7 * H } else if c == 1, n == 4 { byHeight = 86.6 / 426.7 * H }
                else { byHeight = 0.9 * H / (Double(r) + Double(r - 1) * g + over) }
                let hh = min(byWidth, byHeight)
                if hh > bestH + 1e-9 { bestH = hh; bestC = c }
            }
            let cols = bestC, rows = (n + cols - 1) / cols
            let h = bestH, w = 3 * h
            var gap = g * h
            // (Width-limited in a column, the rest of the height is shared out between them.)
            if cols == 1, n == 2 { gap = max(gap, (0.8725 * H - Double(n) * h - over * h) / Double(n - 1)) }
            let colPitch = w + 2 * g * h
            let spanW = Double(cols) * w + Double(cols - 1) * 2 * g * h
            let spanH = Double(rows) * h + Double(rows - 1) * gap + over * h
            let ox = node.rect.left + (W - spanW) / 2, oy = node.rect.top + (H - spanH) / 2
            for (i, item) in items.enumerated() {
                let row = i / cols, col = i % cols
                let inLine = min(cols, n - row * cols)
                let shift = inLine < cols ? Double(cols - inLine) / 2 * colPitch : 0
                item.rect = Rect.fromLTWH(ox + Double(col) * colPitch + shift, oy + Double(row) * (h + gap), w, h)
                layoutNode(item)
            }
            return
        }
        let hs = spaces.first?.vals["w"] ?? 0
        let vs = node.vals["sp"] ?? hs
        let byRow = (node.params["flowDir"] ?? "row") == "row"
        // The column count whose grid is largest in the frame.
        var best = 1, bestScore = Double.infinity
        for c in 1 ... n {
            let r = (n + c - 1) / c
            let gw = Double(c) * w + Double(c - 1) * hs, gh = Double(r) * h + Double(r - 1) * vs
            // The grid that comes out largest when scaled into the frame
            // (six tall boxes: three across, not four and two — snake-rows).
            let fit = byRow ? min(W / gw, H / gh) : min(W / gh, H / gw)
            let score = -fit
            if score < bestScore - 1e-9 { best = c; bestScore = score }
        }
        let cols = best, rows = (n + cols - 1) / cols
        let gw = Double(cols) * w + Double(cols - 1) * hs, gh = Double(rows) * h + Double(rows - 1) * vs
        let k = byRow ? min(W / gw, H / gh) : min(W / gh, H / gw)
        let reverse = (node.params["contDir"] ?? "sameDir") == "revDir"
        let grDir = node.params["grDir"] ?? "tL"
        let ox = node.rect.left + (W - (byRow ? gw : gh) * k) / 2, oy = node.rect.top + (H - (byRow ? gh : gw) * k) / 2
        // A last line short of the others stands centred under them
        // (`off="ctr"`, the default: smartart1's fifth box, alone under
        // two).
        let centred = (node.params["off"] ?? "ctr") == "ctr"
        for (i, item) in items.enumerated() {
            var row = i / cols, col = i % cols
            if reverse && row % 2 == 1 { col = cols - 1 - col }
            let inLine = min(cols, n - row * cols)
            let shift = centred && inLine < cols ? Double(cols - inLine) / 2 * (byRow ? (w + hs) : (h + vs)) * k : 0
            if !byRow { swap(&row, &col) }
            var x = Double(col) * (w + hs) * k, y = Double(row) * (h + vs) * k
            if byRow { x += shift } else { y += shift }
            if grDir == "tR" || grDir == "bR" { x = (byRow ? gw : gh) * k - x - w * k }
            if grDir == "bL" || grDir == "bR" { y = (byRow ? gh : gw) * k - y - h * k }
            item.rect = Rect.fromLTWH(ox + x, oy + y, w * k, h * k)
            layoutNode(item)
        }
    }

    private func layoutCycle(_ node: DgmPresNode) {
        let items = node.children.filter { !$0.isSpace && !$0.isConnector }
        let conns = node.children.filter { $0.isConnector }
        guard !items.isEmpty else { return }
        let W = node.rect.width, H = node.rect.height
        let stAng = Double(node.params["stAng"] ?? "0") ?? 0
        let spanAng = Double(node.params["spanAng"] ?? "360") ?? 360
        let centreFirst = node.params["ctrShpMap"] == "fNode"
        let ring = centreFirst ? Array(items.dropFirst()) : items
        let m = ring.count
        func sizes(_ c: DgmPresNode) -> (Double, Double) {
            // The node's own constraints first: its `h` = `w` is what makes
            // cycle2's nodes circles. (Left to its own layout, the rule could
            // only shrink the slot given here, and a slot in the frame's
            // proportions is too flat to shrink into a circle.)
            applyConstraints(c, selfOnly: true)
            var w = c.value("w") ?? W, h = c.value("h") ?? H
            if let d = c.derived["h"], d.ref == "w" { h = w * d.fact } else if let d = c.derived["w"], d.ref == "h" { w = h * d.fact }
            return (w, h)
        }
        var (w, h) = sizes(ring.first ?? items[0])
        let preferredW = w
        let full = abs(abs(spanAng) - 360) < 0.01
        let step = m > 1 ? (full ? spanAng / Double(m) : spanAng / Double(m - 1)) : 0
        var radius = 0.0
        // A spacing between siblings decides the ring by itself: the chord
        // between neighbours is a node and that space, and the whole is
        // scaled into the frame below. (cycle7 also gives `diam` = the
        // frame's width, with nodes that wide and a space 0.65 of one —
        // proportions, not lengths: held to that ring with the space at its
        // unscaled length, its boxes came out a third of PowerPoint's.)
        if let d = node.vals["diam"], node.vals["sibSp"] == nil || m < 2 {
            radius = d / 2
            if m > 1 {
                let chord = 2 * radius * sin(abs(step) / 2 * .pi / 180)
                let room = chord - (node.vals["sibSp"] ?? 0)
                if room > 0, w > room { h *= room / w; w = room }
            }
        } else if centreFirst {
            // The ring touches the centre shape, less the overlap asked for.
            let (cw, _) = sizes(items[0])
            radius = (cw + w) / 2 + (node.vals["sp"] ?? node.vals["sibSp"] ?? 0)
        } else if m > 1, layout["uniqueId"]?.split(separator: "#").first.map(String.init) == "urn:microsoft.com/office/officeart/2005/8/layout/arrow5", full, (3 ... 5).contains(m) || m >= 9 {
            // PowerPoint draws a layout it knows by its uniqueId from its own
            // definition, not from the file's (windows' lab on
            // lo-smartart-rotation, with the id renamed so the file's was
            // read): the chord between neighbours is (c + sibSp) arrows,
            // c = 1.414 for four, 1.291 for five,
            // and for three always 1.221 whatever the sibSp: 158.9 pt
            // arrows on a ring 0.705 of one, where the file's -0.35 gave
            // 0.375 and arrows 205 pt wide.
            let s = max(w, h)
            // (A "#1" or "#2" after the id is a copy of the same layout, drawn the same: autoTxRot's pages 2 and 3.)
            // (Nine and more: lo-smartart-autoTxRot's sixteen arrows are 48.04 pt on a ring whose neighbours
            // are 1.1038 of one apart in PowerPoint's print, c = 1.2038 with the file's -0.1.)
            let chord = m == 3 ? s * 1.1708 : s * (m == 4 ? 2.0.squareRoot() : m >= 9 ? 1.2038 : 1.2908) + (node.vals["sibSp"] ?? 0)
            radius = chord / (2 * sin(abs(step) / 2 * .pi / 180))
        } else if m > 1 {
            let chord = max(w, h) + (node.vals["sibSp"] ?? 0)
            radius = chord / (2 * sin(abs(step) / 2 * .pi / 180))
        }
        func pos(_ deg: Double) -> Offset { Offset(radius * sin(deg * .pi / 180), -radius * cos(deg * .pi / 180)) }
        // The natural extent, then scaled to fit and centred.
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        var placed: [(DgmPresNode, Offset, Double, Double, Double)] = []
        for (i, c) in ring.enumerated() {
            let a = stAng + Double(i) * step
            var (cw, ch) = sizes(c)
            if cw > w { ch *= w / cw; cw = w }
            placed.append((c, pos(a), cw, ch, (node.params["rotPath"] == "alongPath") ? a : 0))
        }
        if centreFirst {
            let (cw, ch) = sizes(items[0])
            placed.append((items[0], Offset.zero, cw, ch, 0))
        }
        // cycle7's arrows are 0.8 of the smallest gap between neighbouring nodes (`connDist` equal for all, `begPad` and
        // `endPad` a tenth of it each), measured along the line between their centres from edge to edge, and as thick as
        // half of the layout's 0.35-of-a-node `w` (lo-smartart-multidirectional's three nodes: PowerPoint's arrows are 86.34
        // long at nodes 165.7 wide, 29.0 thick, the diagonal ones as long as the horizontal one).
        let cycle7 = layout["uniqueId"] == "urn:microsoft.com/office/officeart/2008/layout/cycle7"
            || layout["uniqueId"] == "urn:microsoft.com/office/officeart/2005/8/layout/cycle7"
        var connDist: Double? = nil
        if cycle7, ring.count > 1, full {
            var smallest = Double.infinity
            for i in 0 ..< ring.count {
                let p0 = placed[i], p1 = placed[(i + 1) % ring.count]
                let dx = p1.1.dx - p0.1.dx, dy = p1.1.dy - p0.1.dy
                let d = (dx * dx + dy * dy).squareRoot()
                guard d > 0 else { continue }
                let ux = abs(dx / d), uy = abs(dy / d)
                func exit(_ cw: Double, _ ch: Double) -> Double { min(ux > 1e-9 ? cw / 2 / ux : .infinity, uy > 1e-9 ? ch / 2 / uy : .infinity) }
                smallest = min(smallest, d - exit(p0.2, p0.3) - exit(p1.2, p1.3))
            }
            if smallest.isFinite, smallest > 0 { connDist = smallest }
        }
        for (i, c) in conns.enumerated() where ring.count > 1 {
            let a = stAng + (Double(i) + 0.5) * step
            // Sized against the nodes as they ended up, not as preferred.
            var cw = (c.value("w") ?? preferredW * 0.25) * (preferredW > 0 ? w / preferredW : 1)
            var ch = (c.value("h") ?? cw) * (preferredW > 0 ? w / preferredW : 1)
            if let d = c.derived["h"], d.ref == "w" { ch = cw * d.fact }
            else if cycle7 { ch = cw * 0.5 }
            if let cd = connDist { cw = cd * 0.8 }
            // Between its two neighbours, on the straight line from one to
            // the other — nearer the centre than the ring by the chord's sag.
            let at = pos(a), sag = cos(abs(step) / 2 * .pi / 180)
            placed.append((c, Offset(at.dx * sag, at.dy * sag), cw, ch, spanAng < 0 ? a + 180 : a))
        }
        for p in placed {
            minX = min(minX, p.1.dx - p.2 / 2); maxX = max(maxX, p.1.dx + p.2 / 2)
            minY = min(minY, p.1.dy - p.3 / 2); maxY = max(maxY, p.1.dy + p.3 / 2)
        }
        guard maxX > minX, maxY > minY else { return }
        let k = min(1, min(W / (maxX - minX), H / (maxY - minY)))
        let cx = node.rect.left + W / 2 - (minX + maxX) / 2 * k, cy = node.rect.top + H / 2 - (minY + maxY) / 2 * k
        for (c, at, cw, ch, rot) in placed {
            c.rect = Rect.fromLTWH(cx + at.dx * k - cw * k / 2, cy + at.dy * k - ch * k / 2, cw * k, ch * k)
            c.rotation = rot
            layoutNode(c)
        }
    }

    /// A pyramid: one band per child, a triangle from the top down, each
    /// band's `level` shape a trapezoid of it; a child with text of its own
    /// (the `acctTx`) gets the strip to the right.
    private func layoutPyramid(_ node: DgmPresNode) {
        let items = node.children.filter { !$0.isSpace && !$0.isConnector }
        guard !items.isEmpty else { return }
        let n = Double(items.count)
        let ratio = node.vals["pyraAcctRatio"] ?? 0
        let hasAccounts = items.contains { $0.children.contains { $0.name == node.params["pyraAcctTxNode"] ?? "acctTx" } }
        let pyramidWidth = node.rect.width * (hasAccounts ? 1 - ratio : 1)
        let apex = Offset(node.rect.left + pyramidWidth / 2, node.rect.top)
        let bandH = node.rect.height / n
        let fromBottom = (node.params["linDir"] ?? "fromB") == "fromB"
        _ = fromBottom
        for (i, item) in items.enumerated() {
            let top = node.rect.top + Double(i) * bandH, bottom = top + bandH
            let wTop = pyramidWidth * Double(i) / n, wBottom = pyramidWidth * Double(i + 1) / n
            let band = Rect.fromLTRB(apex.dx - wBottom / 2, top, apex.dx + wBottom / 2, bottom)
            item.rect = band
            item.laidOut = true
            for c in item.children {
                c.rect = band
                switch c.name {
                case node.params["pyraLvlNode"] ?? "level":
                    c.polygon = wTop > 0.01
                        ? [Offset(apex.dx - wTop / 2, top), Offset(apex.dx + wTop / 2, top), Offset(apex.dx + wBottom / 2, bottom), Offset(apex.dx - wBottom / 2, bottom)]
                        : [apex, Offset(apex.dx + wBottom / 2, bottom), Offset(apex.dx - wBottom / 2, bottom)]
                case node.params["pyraAcctTxNode"] ?? "acctTx":
                    c.rect = Rect.fromLTRB(node.rect.left + pyramidWidth, top, node.rect.right, bottom)
                case node.params["pyraAcctBkgdNode"] ?? "acctBkgd":
                    c.rect = Rect.fromLTRB(node.rect.left + pyramidWidth, top, node.rect.right, bottom)
                    c.hideGeom = true
                default: break
                }
                layoutNode(c)
            }
        }
    }

    /// A hierarchy's root: its shape (a composite) above its children's
    /// block, both laid out at their natural size; the top of the tree is
    /// scaled to the frame afterwards (`fit`).
    private func layoutHierRoot(_ node: DgmPresNode) {
        let gap = node.vals["sp"] ?? node.parent?.vals["sp"] ?? 0
        var y = node.rect.top
        var blocks: [DgmPresNode] = []
        // The shape, then its children's block, then its assistants' — but
        // the assistants stand between the two, beside the line that goes
        // down to the children (an org chart's `hierChild3` with something
        // in it), so they are laid out, and stacked, second.
        var order = Array(node.children)
        let hasAssistants = order.count >= 3 && order[2].algType == "hierChild"
            && order[2].children.contains { !$0.isConnector }
        if hasAssistants { order.swapAt(1, 2) }
        for c in order {
            let w = c.value("w") ?? node.rect.width, h = c.value("h") ?? node.rect.height
            c.rect = Rect.fromLTWH(node.rect.left, y, w, h)
            layoutNode(c)
            let box = extent(of: [c]) ?? c.rect
            c.rect = box.width > 0 ? box : c.rect
            if c.rect.height > 0 || c === order.first { y = c.rect.bottom + gap }
            blocks.append(c)
        }
        if hasAssistants { blocks.swapAt(1, 2) }
        // Centre each block on the widest; a hanging block (children
        // stacked, `linDir=fromT`) hangs to the right of the shape's middle.
        let width = blocks.map(\.rect.width).max() ?? 0
        for b in blocks {
            let dx = node.rect.left + (width - b.rect.width) / 2 - b.rect.left
            if abs(dx) > 0.01 { shift(b, Offset(dx, 0)) }
        }
        // Over its children (`hierAlign="tCtrCh"`, the default): the shape
        // centred between its first and last child's own boxes, not over
        // the width of everything below — smartart-recursion's A stands
        // between B1 and B2, though B1 has two under it and B2 one.
        if (node.params["hierAlign"] ?? "tCtrCh") == "tCtrCh", blocks.count >= 2, let shape = blocks.first,
           blocks[1].algType == "hierChild", ["fromL", "fromR"].contains(blocks[1].params["linDir"] ?? "fromL") {
            let kids = blocks[1].children.filter { !$0.isConnector }.compactMap { shapeRects($0).first }
            if let first = kids.first, let last = kids.last {
                let lo = min(first.center.dx, last.center.dx), hi = max(first.center.dx, last.center.dx)
                let dx = (lo + hi) / 2 - shape.rect.center.dx
                if abs(dx) > 0.01 { shift(shape, Offset(dx, 0)) }
            }
        }
        if blocks.count >= 2, let shape = blocks.first, blocks[1].algType == "hierChild", blocks[1].params["linDir"] == "fromT",
           blocks[1].children.filter({ !$0.isConnector }).count >= 2 {
            // (One child alone sits straight below, as PowerPoint puts it.)
            let hang = blocks[1]
            let childWidth = hang.children.first { !$0.isConnector }?.rect.width ?? hang.rect.width
            let dx = shape.rect.center.dx - 0.25 * childWidth - hang.rect.left
            if abs(dx) > 0.01 { shift(hang, Offset(dx, 0)) }
        }
        if hasAssistants, let shape = blocks.first {
            // An assistant's right edge a little left of the shape's middle.
            let asst = blocks[2]
            let dx = shape.rect.center.dx - 0.11 * shape.rect.width - asst.rect.right
            if abs(dx) > 0.01 { shift(asst, Offset(dx, 0)) }
        }
        if let u = union(of: node.children) { node.rect = u }
    }

    /// A hierarchy's children side by side (or stacked, `linDir=fromT`), at
    /// their natural size, with the connectors between them placed later.
    private func layoutHierChild(_ node: DgmPresNode) {
        let dir = node.params["linDir"] ?? "fromL"
        let horizontal = dir == "fromL" || dir == "fromR"
        let gap = node.vals["sibSp"] ?? node.vals["sp"] ?? node.parent?.vals["sp"] ?? 0
        var cursor = horizontal ? node.rect.left : node.rect.top
        var blocks: [DgmPresNode] = []
        for c in node.children {
            if c.isConnector { continue }
            let w = c.value("w") ?? node.rect.width, h = c.value("h") ?? node.rect.height
            c.rect = horizontal ? Rect.fromLTWH(cursor, node.rect.top, w, h) : Rect.fromLTWH(node.rect.left, cursor, w, h)
            layoutNode(c)
            let box = extent(of: [c]) ?? c.rect
            if box.width > 0 { c.rect = box }
            if horizontal, !blocks.isEmpty {
                // Side by side by their outlines, not their bounding boxes:
                // a sibling comes in as far as a gap from the shapes
                // already placed at the heights it has shapes at. An org
                // chart's second manager, with no one under it, stands
                // beside the first, over the first one's staff
                // (lo-smartart-org-chart, as PowerPoint draws it).
                let placed = blocks.flatMap(shapeRects), mine = shapeRects(c)
                var need = -Double.infinity
                for m in mine {
                    for q in placed where m.top < q.bottom - 0.01 && q.top < m.bottom - 0.01 {
                        need = max(need, q.right + gap - m.left)
                    }
                }
                if need.isFinite, need < 0 {
                    shift(c, Offset(need, 0))
                    c.rect = extent(of: [c]) ?? c.rect
                }
            }
            cursor = (horizontal ? c.rect.right : c.rect.bottom) + gap
            blocks.append(c)
        }
        if let u = union(of: blocks) { node.rect = u }
        if dir == "fromR", let u = union(of: blocks) {
            // Mirrored order: the first child on the right.
            for b in blocks { shift(b, Offset(2 * (u.center.dx - b.rect.center.dx), 0)) }
        }
    }

    /// The boxes of the shapes drawn under `node` (itself included).
    private func shapeRects(_ node: DgmPresNode) -> [Rect] {
        var out: [Rect] = []
        if node.shapeType != nil, !node.hideGeom, !node.isConnector, node.rect.width > 0, node.rect.height > 0 {
            out.append(node.rect)
        }
        for c in node.children { out += shapeRects(c) }
        return out
    }

    /// Word's print of hProcess11 (lab hp0..hp2, seven steps, texts resized by `custScaleX`): the circles do not
    /// stand at an even pitch (63.6 59.9 52.4 59.7 63.6 64.2 in a 421.2 line, whatever the texts say) and no rule
    /// in the definition gives that, so they are set at the shares Word printed, each step carrying its text
    /// with it. Only the seven-step diagram is known. Done after the fit, which would read a step
    /// leaving the line as a diagram too wide and shrink it.
    private func placeProcessCircles(_ root: DgmPresNode) {
        guard layout["uniqueId"] == "urn:microsoft.com/office/officeart/2005/8/layout/hProcess11" else { return }
        // (Only where the author resized the texts (`custScaleX`, as in the lab's files): without it the fit's
        // own even pitch is Word's, as its prints of 3, 5, 9 and 11 steps with no stored sizes show — lab hp3,
        // circles at 144.5/287.0/429.5, 117.5…457.0, 99.0…475.5, 95.0…479.5, all within the print's 0.5 pt.)
        guard model.pres.contains(where: { $0.key.hasSuffix("|textA") || $0.key.hasSuffix("|textB") ? $0.value["custScaleX"] != nil : false }) else { return }
        func circle(_ n: DgmPresNode) -> DgmPresNode? {
            if n.name.hasPrefix("circle") { return n }
            for k in n.children { if let r = circle(k) { return r } }
            return nil
        }
        func visit(_ node: DgmPresNode) {
            if node.name == "points" {
                let steps = node.children.filter { !$0.isSpace && !$0.isConnector }
                let shares = [26.81, 90.44, 150.35, 202.72, 262.38, 325.99, 390.22].map { $0 / 421.2 }
                if steps.count == shares.count, node.params["linDir"] != "fromR" {
                    for (c, share) in zip(steps, shares) {
                        guard let ring = circle(c) else { continue }
                        shift(c, Offset(node.rect.left + share * node.rect.width - ring.rect.center.dx, 0))
                    }
                }
                return
            }
            for k in node.children { visit(k) }
        }
        visit(root)
    }

    fileprivate func shift(_ node: DgmPresNode, _ d: Offset) {
        node.rect = node.rect.shift(d)
        for c in node.children { shift(c, d) }
    }

    /// Scales a tree laid out at its natural size into the frame, centred
    /// (hierarchies; anything that grew past the frame).
    private func fit(_ root: DgmPresNode, into frame: Rect, alongOnly: Bool = false) {
        guard let u = union(of: root.children), u.width > 0, u.height > 0 else { return }
        if alongOnly, u.width > frame.width, u.height <= frame.height {
            let kx = frame.width / u.width
            let dy = frame.top + (frame.height - u.height) / 2 - u.top
            func squeeze(_ n: DgmPresNode) {
                n.rect = Rect.fromLTWH(frame.left + (n.rect.left - u.left) * kx, n.rect.top + dy, n.rect.width * kx, n.rect.height)
                for c in n.children { squeeze(c) }
            }
            for c in root.children { squeeze(c) }
            return
        }
        let k = min(frame.width / u.width, frame.height / u.height)
        if abs(k - 1) < 1e-6 && frame.contains(u.center) && u.left >= frame.left - 0.01 && u.top >= frame.top - 0.01 { return }
        let scale = min(1, k)
        let dx = frame.left + (frame.width - u.width * scale) / 2, dy = frame.top + (frame.height - u.height * scale) / 2
        func apply(_ n: DgmPresNode) {
            n.rect = Rect.fromLTWH(dx + (n.rect.left - u.left) * scale, dy + (n.rect.top - u.top) * scale,
                                   n.rect.width * scale, n.rect.height * scale)
            // The font sizes and the margins (fractions of them) are not
            // scaled with the tree: an org chart is defined at ten times the
            // frame (`w` = 10 x the width) and brought down by this very
            // scale, and its 65 pt cap is meant for the boxes as they end
            // up — scaled along, every label was 2.3 pt. The reader fits
            // the text to its shape from the cap down.
            for c in n.children { apply(c) }
        }
        for c in root.children { apply(c) }
    }

    // MARK: - Shapes

    private struct Look {
        var fill: XNode?
        var line: XNode?
        var text: XNode?
        var lineWidth = 9525
        var fillRef = 1
        var lineRef = 2
        var effectRef = 0
        var sp3d: XNode?
    }

    /// The colours and style references for a style label, by its index
    /// among the shapes with that label.
    private func look(_ label: String, index: Int, count: Int) -> Look {
        var l = Look()
        func pick(_ list: XNode?) -> XNode? {
            guard let list, !list.children.isEmpty else { return nil }
            let n = list.children.count
            switch list["meth"] ?? "repeat" {
            case "span": return list.children[min(n - 1, count > 1 ? index * n / max(1, count) : 0)]
            case "cycle":
                let period = max(1, 2 * n - 2)
                let i = index % period
                return list.children[i < n ? i : period - i]
            default: return list.children[index % n]
            }
        }
        var lbl = colors?.all("dgm:styleLbl").first { $0["name"] == label }
        if lbl == nil { lbl = colors?.all("dgm:styleLbl").first { $0["name"] == "node1" } }
        l.fill = pick(lbl?.first("dgm:fillClrLst")).map(clone)
        l.line = pick(lbl?.first("dgm:linClrLst")).map(clone)
        l.text = pick(lbl?.first("dgm:txFillClrLst")).map(clone)
        var st = style?.all("dgm:styleLbl").first { $0["name"] == label }
        if st == nil { st = style?.all("dgm:styleLbl").first { $0["name"] == "node1" } }
        if let s = st?.first("dgm:style") {
            l.fillRef = s.first("a:fillRef")?["idx"].flatMap(Int.init) ?? 1
            l.lineRef = s.first("a:lnRef")?["idx"].flatMap(Int.init) ?? 2
            l.effectRef = s.first("a:effectRef")?["idx"].flatMap(Int.init) ?? 0
            if let sp = st?.first("dgm:sp3d"), sp["prstMaterial"] == "metal", sp.first("a:bevelT") != nil { l.sp3d = clone(sp) }
            if l.text == nil, let f = s.first("a:fontRef")?.children.first { l.text = clone(f) }
        }
        l.lineWidth = [0: 0, 1: 9525, 2: 25400, 3: 38100][l.lineRef] ?? 12700
        return l
    }

    private func clone(_ n: XNode) -> XNode {
        let c = XNode(name: n.name, attrs: n.attrs)
        c.text = n.text
        c.children = n.children.map(clone)
        return c
    }

    /// A value as a whole number, or 0 when the layout produced none (a
    /// division by a zero size somewhere must not trap).
    static func whole(_ v: Double) -> Int { v.isFinite ? Int(max(-1e12, min(1e12, v)).rounded()) : 0 }
    private static func emu(_ pt: Double) -> String { String(whole(pt * 12700)) }

    private func emit(_ root: DgmPresNode) -> XNode {
        let tree = XNode(name: "p:spTree", attrs: [:])
        let nv = XNode(name: "p:nvGrpSpPr", attrs: [:])
        nv.children = [XNode(name: "p:cNvPr", attrs: ["id": "1", "name": ""]), XNode(name: "p:cNvGrpSpPr", attrs: [:]), XNode(name: "p:nvPr", attrs: [:])]
        tree.children.append(nv)
        tree.children.append(XNode(name: "p:grpSpPr", attrs: [:]))
        // Every shape, in document order, then by its z-order offset.
        let all = [root] + root.descendants
        var labelled: [(DgmPresNode, String)] = []
        for n in all {
            guard n.shapeType != nil || n.isConnector else { continue }
            labelled.append((n, styleLabel(n)))
        }
        var counts: [String: Int] = [:]
        for (_, lbl) in labelled { counts[lbl, default: 0] += 1 }
        var seen: [String: Int] = [:]
        var shapes: [(Int, Int, Int, Int, XNode)] = []
        var id = 100
        for (i, (n, lbl)) in labelled.enumerated() {
            let idx = model.pres[n.point.id + "|" + n.name]?["presStyleIdx"].flatMap(Int.init) ?? seen[lbl, default: 0]
            let cnt = model.pres[n.point.id + "|" + n.name]?["presStyleCnt"].flatMap(Int.init) ?? counts[lbl, default: 1]
            seen[lbl, default: 0] += 1
            let sps = shape(n, look: look(lbl, index: idx, count: cnt), id: id, root: root)
            guard !sps.isEmpty else { continue }
            id += 1
            // `zOrderOff` moves a shape that many places in the stack (-1:
            // behind the shape before it; -99999: behind everything).
            // A shape moved onto another's place goes past it, the way it
            // was heading: +1 lands above the next shape, not still under it
            // (accent-process's label, which was behind its own box).
            for (k, sp) in sps.enumerated() { shapes.append((i + n.zOrderOff, n.zOrderOff.signum(), i, k, sp)) }
        }
        for s in shapes.sorted(by: { ($0.0, $0.1, $0.2, $0.3) < ($1.0, $1.1, $1.2, $1.3) }) { tree.children.append(s.4) }
        return tree
    }

    private func styleLabel(_ n: DgmPresNode) -> String {
        if let pr = model.pres[n.point.id + "|" + n.name], let l = pr["presStyleLbl"] { return l }
        if let l = n.styleLbl { return l }
        if n.isConnector { return n.params["dim"] == "1D" ? "parChTrans1D\(max(1, n.point.depth))" : "sibTrans2D1" }
        return "node\(max(1, n.point.depth))"
    }

    /// The shape for `n` — and, when it is turned a quarter round, its text
    /// as a second, upright shape over where its text area turned to.
    private func shape(_ n: DgmPresNode, look: Look, id: Int, root: DgmPresNode) -> [XNode] {
        // (Which data point the shape shows, for the editor's clicks: `DiagramLayout.pointAttr`.)
        let shown = n.presOf.filter { $0.type == "node" || $0.type == "asst" }.map(\.id).joined(separator: " ")
        let sp = XNode(name: "p:sp", attrs: shown.isEmpty ? [:] : [Self.pointAttr: shown])
        let nvSpPr = XNode(name: "p:nvSpPr", attrs: [:])
        nvSpPr.children = [XNode(name: "p:cNvPr", attrs: ["id": String(id), "name": n.name]),
                           XNode(name: "p:cNvSpPr", attrs: [:]), XNode(name: "p:nvPr", attrs: [:])]
        sp.children.append(nvSpPr)
        let spPr = XNode(name: "p:spPr", attrs: [:])
        sp.children.append(spPr)
        var r = n.rect
        var rot = n.shapeRot + n.rotation
        var flipH = false, flipV = false
        // The author's own turn and mirror (`custAng`, `custFlipHor`/`Vert`).
        if let pr = model.pres[n.point.id + "|" + n.name] {
            if let a = pr["custAng"].flatMap(Double.init) { rot += a / 60000 }
            flipH = pr["custFlipHor"] == "1"; flipV = pr["custFlipVert"] == "1"
        }
        if abs(abs(n.shapeRot) - 180) < 0.01 {
            // Turned round: mirrored instead, so its text stays upright.
            // (Both ways: one mirror is not a half turn — cycleMatrix's third
            // quadrant had its curve and its text in the wrong corner.)
            flipH = true
            flipV = true
            rot -= n.shapeRot
        } else if abs(abs(n.shapeRot) - 90) < 0.01 {
            // Turned on its side: the box the definition sized is the
            // visible one, so the shape's own box is the other way round.
            r = Rect.fromCenter(center: r.center, width: r.height, height: r.width)
        }
        var geometry: XNode
        if let poly = n.polygon, poly.count >= 3 {
            var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
            for p in poly { minX = min(minX, p.dx); maxX = max(maxX, p.dx); minY = min(minY, p.dy); maxY = max(maxY, p.dy) }
            r = Rect.fromLTRB(minX, minY, max(maxX, minX + 0.01), max(maxY, minY + 0.01))
            geometry = Self.path(poly, in: r, closed: true)
            rot = 0
        } else if n.isConnector && n.params["dim"] == "1D" {
            // A line from the parent's shape to the child's, bent halfway —
            // or, for a child hanging below, down from the parent's middle
            // and across to the child's side.
            guard let (a, b) = connectorEnds(n, root: root) else { return [] }
            var from = Offset(a.center.dx, a.bottom)
            if (n.params["endPts"] ?? "").hasPrefix("mid"), abs(b.center.dx - a.center.dx) > 1 {
                let right = b.center.dx >= a.center.dx
                let side = right ? b.left : b.right
                // The line comes down clear of the children it serves, a
                // little outside their edge, not through them.
                let clear = side + (right ? -1 : 1) * 0.16 * b.width
                if right ? side < from.dx : side > from.dx { from = Offset(clear, a.bottom) }
                let to = Offset(side, b.center.dy)
                r = Rect.fromLTRB(min(from.dx, to.dx), min(from.dy, to.dy), max(from.dx, to.dx) + 0.01, max(from.dy, to.dy) + 0.01)
                geometry = Self.path([from, Offset(from.dx, to.dy), to], in: r)
            } else if n.params["connRout"] == "bend" || n.params["endPts"] == "tCtr" {
                let to = Offset(b.center.dx, b.top)
                r = Rect.fromLTRB(min(from.dx, to.dx), min(from.dy, to.dy), max(from.dx, to.dx) + 0.01, max(from.dy, to.dy) + 0.01)
                // Bent halfway — or, `bendPt="end"`, half a level's space
                // above the child, however far up the parent is (assistants
                // may stand in between).
                var mid = (from.dy + to.dy) / 2
                if n.params["bendPt"] == "end" { mid = max(mid, to.dy - 0.105 * b.width) }
                geometry = Self.path([from, Offset(from.dx, mid), Offset(to.dx, mid), to], in: r)
            } else {
                let to = Offset(b.center.dx, b.top)
                r = Rect.fromLTRB(min(from.dx, to.dx), min(from.dy, to.dy), max(from.dx, to.dx) + 0.01, max(from.dy, to.dy) + 0.01)
                geometry = Self.path([from, to], in: r)
            }
            rot = 0
        } else {
            var prst = n.shapeType ?? "rect"
            if prst == "conn" {
                // Arrowheads at both ends make it the two-headed arrow.
                prst = n.params["begSty"] == "arr" && n.params["endSty"] == "arr" ? "leftRightArrow" : "rightArrow"
            }
            geometry = XNode(name: "a:prstGeom", attrs: ["prst": prst])
            let av = XNode(name: "a:avLst", attrs: [:])
            for (i, v) in n.adjustments {
                av.children.append(XNode(name: "a:gd", attrs: ["name": "adj\(i)", "fmla": "val \(Self.whole(v * 100000))"]))
                // (A preset with one adjustment calls it plain "adj":
                // hierarchy4's boxes, `adj idx="1" val="0.1"`, had the
                // rounded rectangle's default corners, two-thirds again
                // as round as PowerPoint's.)
                if i == 1 { av.children.append(XNode(name: "a:gd", attrs: ["name": "adj", "fmla": "val \(Self.whole(v * 100000))"])) }
            }
            geometry.children = [av]
        }
        guard r.width > 0.01 || r.height > 0.01 else { return [] }
        var xfrmAttrs: [String: String] = [:]
        if rot != 0 { xfrmAttrs["rot"] = String(Self.whole(rot * 60000)) }
        if flipH { xfrmAttrs["flipH"] = "1" }
        if flipV { xfrmAttrs["flipV"] = "1" }
        let xfrm = XNode(name: "a:xfrm", attrs: xfrmAttrs)
        xfrm.children = [XNode(name: "a:off", attrs: ["x": Self.emu(r.left), "y": Self.emu(r.top)]),
                         XNode(name: "a:ext", attrs: ["cx": Self.emu(max(0, r.width)), "cy": Self.emu(max(0, r.height))])]
        spPr.children = [xfrm, geometry]
        // Fill and line: the point's own, else the colour scheme's.
        // (The presentation point's first: it is this shape's alone.)
        let own = model.presSpPr[n.point.id + "|" + n.name] ?? n.presOf.first?.spPr ?? n.point.spPr
        let fillNames = ["a:noFill", "a:solidFill", "a:gradFill", "a:blipFill", "a:pattFill"]
        if n.hideGeom {
            spPr.children.append(XNode(name: "a:noFill", attrs: [:]))
            let ln = XNode(name: "a:ln", attrs: [:])
            ln.children = [XNode(name: "a:noFill", attrs: [:])]
            spPr.children.append(ln)
        } else if n.isConnector && n.params["dim"] == "1D" {
            spPr.children.append(XNode(name: "a:noFill", attrs: [:]))
            let ln = XNode(name: "a:ln", attrs: ["w": String(max(9525, look.lineWidth))])
            if let c = look.line ?? look.fill { let f = XNode(name: "a:solidFill", attrs: [:]); f.children = [c]; ln.children = [f] }
            spPr.children.append(ln)
        } else {
            if let f = own?.children.first(where: { fillNames.contains($0.name) }) {
                spPr.children.append(clone(f))
            } else if let c = look.fill, look.fillRef > 0 {
                let f = XNode(name: "a:solidFill", attrs: [:])
                f.children = [c]
                spPr.children.append(f)
            } else {
                spPr.children.append(XNode(name: "a:noFill", attrs: [:]))
            }
            if let l = own?.first("a:ln") {
                spPr.children.append(clone(l))
            } else {
                let ln = XNode(name: "a:ln", attrs: ["w": String(look.lineWidth)])
                if let c = look.line, look.lineRef > 0 { let f = XNode(name: "a:solidFill", attrs: [:]); f.children = [c]; ln.children = [f] }
                else { ln.children = [XNode(name: "a:noFill", attrs: [:])] }
                spPr.children.append(ln)
            }
            // The point's own effects (fill-color-list's shadow under
            // each heading).
            if let e = own?.first("a:effectLst") { spPr.children.append(clone(e)) }
            // The quick style's metal bevel (3d3): drawn as a thin rim, see SlidePainter.
            if let sp = look.sp3d, !n.hideGeom { var at = sp.attrs; at["starlingDiagram"] = "1"; let q = XNode(name: "a:sp3d", attrs: at); q.children = sp.children; spPr.children.append(q) }
        }
        // The style: references with the scheme's colours, the text's colour.
        let style = XNode(name: "p:style", attrs: [:])
        func ref(_ name: String, _ idx: Int, _ c: XNode?) -> XNode {
            let r = XNode(name: name, attrs: ["idx": String(idx)])
            r.children = [c.map(clone) ?? XNode(name: "a:schemeClr", attrs: ["val": "accent1"])]
            return r
        }
        style.children = [ref("a:lnRef", look.lineRef, look.line), ref("a:fillRef", look.fillRef, look.fill),
                          ref("a:effectRef", n.hideGeom ? 0 : look.effectRef, look.fill)]
        let font = XNode(name: "a:fontRef", attrs: ["idx": "minor"])
        font.children = [look.text.map(clone) ?? XNode(name: "a:schemeClr", attrs: ["val": "lt1"])]
        style.children.append(font)
        sp.children.append(style)
        guard n.algType == "tx", let body = textBody(n) else { return [sp] }
        var turn = rot.truncatingRemainder(dividingBy: 360)
        if turn < 0 { turn += 360 }
        // The text's own turn, by the text algorithm's `autoTxRot`
        // (autoTxRot's three pages, in PowerPoint's print): "upr", the
        // default, turns it whole quarters back to within 45° of level —
        // half-way rounding to the even quarter, so 135° reads at -45° and
        // 225° at 45° — "grav" only turns text the other way up that would
        // stand on its head (past 90°, short of 270°), and "none" leaves it
        // with its shape. (smartart-rotation's arrows at 120° and 240° read
        // at 30° and -30°; cycleMatrix's quadrants and a vertical block
        // list's side tabs, a quarter round, upright.)
        let textTurn: Double
        switch n.params["autoTxRot"] ?? "upr" {
        case "none": textTurn = turn
        case "grav": textTurn = turn > 90.01 && turn < 269.99 ? turn - 180 : turn
        default: textTurn = turn - 90 * (turn / 90).rounded(.toNearestOrEven)
        }
        var apart = (turn - textTurn).truncatingRemainder(dividingBy: 360)
        if apart < 0 { apart += 360 }
        // (A shape turned round, drawn mirrored both ways, keeps its text
        // upright in its text area mirrored too: cycleMatrix's third
        // quadrant set "C1" in the wedge's outer corner, PowerPoint near
        // the circle's centre.)
        let mirrored = flipH && flipV
        guard (abs(apart) > 0.01 && abs(apart - 360) > 0.01) || mirrored, geometry.name == "a:prstGeom" else {
            sp.children.append(body)
            return [sp]
        }
        // Otherwise a second shape holds the text: the text area as the
        // shape turned it, centred where its centre went — the other way
        // round when the text turned a quarter from the shape.
        var tr = Rect.fromLTRB(0, 0, 1, 1)
        if let prst = geometry["prst"], let g = PresetGeometry.geometry(prst, width: r.width * 12700, height: r.height * 12700,
                                                                         adjustments: PresetGeometry.adjustments(geometry)),
           let t = g.textRect { tr = t }
        if mirrored { tr = Rect.fromLTRB(1 - tr.right, 1 - tr.bottom, 1 - tr.left, 1 - tr.top) }
        let a = turn * .pi / 180, c = r.center
        let lt = Offset(r.left + tr.left * r.width, r.top + tr.top * r.height)
        let rb = Offset(r.left + tr.right * r.width, r.top + tr.bottom * r.height)
        let mid = Offset((lt.dx + rb.dx) / 2 - c.dx, (lt.dy + rb.dy) / 2 - c.dy)
        let centre = Offset(c.dx + mid.dx * cos(a) - mid.dy * sin(a), c.dy + mid.dx * sin(a) + mid.dy * cos(a))
        let across = abs(apart - 90) < 0.01 || abs(apart - 270) < 0.01
        let box = across ? Rect.fromCenter(center: centre, width: rb.dy - lt.dy, height: rb.dx - lt.dx)
            : Rect.fromCenter(center: centre, width: rb.dx - lt.dx, height: rb.dy - lt.dy)
        let tx = XNode(name: "p:sp", attrs: sp.attrs)
        let tnv = XNode(name: "p:nvSpPr", attrs: [:])
        tnv.children = [XNode(name: "p:cNvPr", attrs: ["id": String(id + 100000), "name": n.name + " text"]),
                        XNode(name: "p:cNvSpPr", attrs: [:]), XNode(name: "p:nvPr", attrs: [:])]
        let tPr = XNode(name: "p:spPr", attrs: [:])
        let txf = XNode(name: "a:xfrm", attrs: textTurn != 0 ? ["rot": String(Self.whole(textTurn * 60000))] : [:])
        txf.children = [XNode(name: "a:off", attrs: ["x": Self.emu(box.left), "y": Self.emu(box.top)]),
                        XNode(name: "a:ext", attrs: ["cx": Self.emu(box.width), "cy": Self.emu(box.height)])]
        let rectGeom = XNode(name: "a:prstGeom", attrs: ["prst": "rect"])
        rectGeom.children = [XNode(name: "a:avLst", attrs: [:])]
        let noLine = XNode(name: "a:ln", attrs: [:])
        noLine.children = [XNode(name: "a:noFill", attrs: [:])]
        tPr.children = [txf, rectGeom, XNode(name: "a:noFill", attrs: [:]), noLine]
        // (The text's own shape has no fill or line, so no shadow either: the style's effect would
        // cast the text box's rectangle as a grey block under the wedge.)
        let textStyle = clone(style)
        textStyle.children.first { $0.name == "a:effectRef" }?.attrs["idx"] = "0"
        tx.children = [tnv, tPr, textStyle, body]
        return [sp, tx]
    }

    /// The shapes a connector joins: the text shapes presenting the
    /// transition's source and destination points.
    private func connectorEnds(_ n: DgmPresNode, root: DgmPresNode) -> (Rect, Rect)? {
        guard let s = n.point.cxnSrc, let d = n.point.cxnDst else { return nil }
        let all = [root] + root.descendants
        func box(_ id: String) -> Rect? {
            all.first { $0.shapeType != nil && !$0.isConnector && !$0.hideGeom && $0.presOf.contains { $0.id == id } }?.rect
                ?? all.first { $0.shapeType != nil && !$0.isConnector && $0.point.id == id }?.rect
        }
        guard let a = box(s), let b = box(d) else { return nil }
        return (a, b)
    }

    private static func path(_ points: [Offset], in r: Rect, closed: Bool = false) -> XNode {
        let geom = XNode(name: "a:custGeom", attrs: [:])
        let w = max(1, whole(r.width * 12700)), h = max(1, whole(r.height * 12700))
        let pathLst = XNode(name: "a:pathLst", attrs: [:])
        var attrs = ["w": String(w), "h": String(h)]
        if !closed { attrs["fill"] = "none" }
        let path = XNode(name: "a:path", attrs: attrs)
        for (i, p) in points.enumerated() {
            let pt = XNode(name: "a:pt", attrs: ["x": String(whole((p.dx - r.left) * 12700)), "y": String(whole((p.dy - r.top) * 12700))])
            let seg = XNode(name: i == 0 ? "a:moveTo" : "a:lnTo", attrs: [:])
            seg.children = [pt]
            path.children.append(seg)
        }
        if closed { path.children.append(XNode(name: "a:close", attrs: [:])) }
        pathLst.children = [path]
        geom.children = [XNode(name: "a:avLst", attrs: [:]), XNode(name: "a:gdLst", attrs: [:]), XNode(name: "a:ahLst", attrs: [:]),
                         XNode(name: "a:cxnLst", attrs: [:]), XNode(name: "a:rect", attrs: ["l": "0", "t": "0", "r": "r", "b": "b"]), pathLst]
        return geom
    }

    /// The visible shape that shows the same points as `n`, a text box drawn as nothing.
    private func shownIn(_ n: DgmPresNode) -> DgmPresNode? {
        var root = n
        while let p = root.parent { root = p }
        let ids = Set(n.presOf.map(\.id))
        guard !ids.isEmpty else { return nil }
        return root.descendants.first { $0 !== n && $0.shapeType != nil && !$0.hideGeom && !$0.isConnector && Set($0.presOf.map(\.id)) == ids }
    }

    /// The node's text: the points it presents, the node's own paragraphs
    /// first and its descendants' as bulleted levels below, at the font
    /// size the constraints allow (shrunk to fit by the reader).
    private func textBody(_ n: DgmPresNode) -> XNode? {
        let points = n.presOf.filter { $0.text != nil }
        guard !points.isEmpty else { return nil }
        // Levels count from the shallowest point the shape shows, not from
        // the point it stands for: cycleMatrix's quadrants show their
        // node's children, each the quadrant's first level — 43 pt,
        // centred, no bullet in PowerPoint, where they were bulleted at the
        // second size, top left.
        let top = points.map(\.depth).min() ?? n.point.depth
        // (A text box drawn as nothing has its text drawn in the shape under it that shows the same points, with that
        // shape's bullets: every PowerPoint drawing of such a layout puts the text in the visible shape — hProcess6's
        // arrow, venn's circles, the matrix's tiles — and hProcess6 switches bullets on only there.)
        let bullets = n.variable("bulletEnabled") == "1" || (n.hideGeom && shownIn(n)?.variable("bulletEnabled") == "1")
        // Bullets from the second level unless the algorithm says otherwise
        // (`stBulletLvl="1"`: the bracket list's "•A", alone in its shape).
        let startLevel = Int(n.params["stBulletLvl"] ?? "2") ?? 2
        let prim = n.wordSize ?? min(n.value("primFontSz") ?? 65, fontCap)
        // A lower level under a higher one, in one shape, is 78% of its size
        // when nothing says otherwise: PowerPoint's 51 under 65
        // (lo-smartart-bullet-list) and 33 under 42 (lo-smartart-missing-
        // bullet).
        let sec = min(n.value("secFontSz") ?? (prim * 0.78).rounded(), fontCap)
        var paragraphs: [XNode] = []
        var listed = false
        var generatedHang = false
        for p in points {
            let level = max(0, p.depth - top)
            let bulleted = bullets && level + 1 >= startLevel
            if level > 0 || bulleted { listed = true }
            for para in p.text?.all("a:p") ?? [] {
                let runs = para.children.filter { ["a:r", "a:fld", "a:br"].contains($0.name) }
                if runs.allSatisfy({ $0.name == "a:br" || ($0.first("a:t")?.text ?? "").isEmpty }) && points.count > 1 { continue }
                let out = XNode(name: "a:p", attrs: [:])
                let pPr = XNode(name: "a:pPr", attrs: [:])
                if level > 0 { pPr.attrs["lvl"] = String(min(8, level)) }
                if bulleted {
                    // The hanging indent follows the paragraph's size in steps
                    // of 4.5 pt, up to 22.5 (PowerPoint's 9 at 12 pt, 13.5 at
                    // 16, 18 at 27, 22.5 from 31 up).
                    let stated = runs.first { $0.name == "a:r" }?.first("a:rPr")?["sz"].flatMap(Double.init).map { $0 / 100 }
                    let own = stated ?? (level > 0 ? sec : prim)
                    // (A hang the data's own paragraph states is kept: missing-
                    // bullet's 8.75 pt, under which the 12 pt bullet pushes its
                    // text right in PowerPoint's print.)
                    let said = para.first("a:pPr")?["indent"].flatMap(Int.init).map { -$0 }
                    let unit = said.flatMap { $0 > 0 ? $0 : nil } ?? Int(4.5 * Double(min(5, Int((own / 6.75).rounded(.up)))) * 12700)
                    if said.flatMap({ $0 > 0 ? $0 : nil }) == nil { generatedHang = true }
                    pPr.attrs["marL"] = String(unit * (level + 2 - startLevel))
                    pPr.attrs["indent"] = String(-unit)
                    pPr.children = [XNode(name: "a:buChar", attrs: ["char": "•"])]
                } else {
                    pPr.children = [XNode(name: "a:buNone", attrs: [:])]
                }
                // Lines at 90%, and 35% after a first-level paragraph, 15%
                // after a lower one: every paragraph of PowerPoint's own
                // diagram drawings in the corpus (369 of 371).
                func pct(_ name: String, _ v: Int) -> XNode {
                    let n = XNode(name: name, attrs: [:])
                    n.children = [XNode(name: "a:spcPct", attrs: ["val": String(v)])]
                    return n
                }
                // (What the data's own paragraph states stands: missing-bullet's
                // bullet line is at 100% and no space after, a tenth taller than
                // the generated 90%, in PowerPoint's print.)
                func stated(_ name: String, _ fallback: XNode) -> XNode { para.first("a:pPr")?.first(name) ?? fallback }
                pPr.children.insert(contentsOf: [stated("a:lnSpc", pct("a:lnSpc", 90000)), stated("a:spcBef", pct("a:spcBef", 0)),
                                                 stated("a:spcAft", pct("a:spcAft", level > 0 ? 15000 : 35000))], at: 0)
                out.children = [pPr]
                for run in runs {
                    let r = clone(run)
                    if run.name != "a:br" {
                        let rPr = r.first("a:rPr") ?? { let x = XNode(name: "a:rPr", attrs: [:]); r.children.insert(x, at: 0); return x }()
                        if rPr["sz"] == nil { rPr.attrs["sz"] = String(max(100, Self.whole((level > 0 ? sec : prim) * 100))) }
                    }
                    out.children.append(r)
                }
                paragraphs.append(out)
            }
        }
        guard !paragraphs.isEmpty else { return nil }
        let anchor: String
        switch n.params["txAnchorVert"] ?? (listed ? (n.params["txAnchorVertCh"] ?? "t") : "mid") {
        case "t": anchor = "t"
        case "b": anchor = "b"
        default: anchor = "ctr"
        }
        let align = listed ? (n.params["shpTxLTRAlignCh"] ?? "l") : (n.params["parTxLTRAlign"] ?? "ctr")
        for p in paragraphs { p.first("a:pPr")?.attrs["algn"] = align }
        let body = XNode(name: "p:txBody", attrs: [:])
        // (The margins are fractions of the font size; `starling:insScale`
        // tells the reader they shrink with the text.)
        // A margin no constraint names is 0.56 of the font size: PowerPoint's
        // own drawing of pList2 has 256032 EMU (20.2 pt) round 36 pt text.
        let inset = 0.56 * prim
        // Text the author sized (every run with its own `sz`, the point's
        // `custT`): the margins are fractions of THAT size, not of the
        // layout's — snake-rows' 16 pt children sat 22 pt down, where
        // PowerPoint's are 5.
        let fileRuns = points.flatMap { $0.text?.all("a:p") ?? [] }.flatMap { $0.children }
            .filter { $0.name == "a:r" && !($0.first("a:t")?.text ?? "").isEmpty }
        let ownSizes = fileRuns.compactMap { $0.first("a:rPr")?["sz"].flatMap(Double.init) }
        let k = !fileRuns.isEmpty && ownSizes.count == fileRuns.count && prim > 0 ? min(1, (ownSizes.max() ?? 0) / 100 / prim) : 1
        // PictureStrips' text starts a tenth of a strip's height past the
        // small picture's right edge (measured at n = 1...6), not at 0.6 of
        // the bar's width.
        let strips = layout["uniqueId"] == "urn:microsoft.com/office/officeart/2008/layout/PictureStrips"
        func margin(_ name: String) -> String {
            if strips, name == "lMarg", n.vals["lMarg"] != nil, n.rect.width > 0 {
                let strip = n.rect.width / 0.96
                return Self.emu((0.21 - 0.04) * strip + 0.1 * strip / 3)
            }
            if let ws = n.wordSize, let r = n.wordMargin[name] { return Self.emu(r * ws * k) }
            return Self.emu((n.value(name) ?? inset) * k)
        }
        let bodyPr = XNode(name: "a:bodyPr", attrs: ["anchor": anchor, "wrap": "square", "starling:insScale": "1",
                                                     "lIns": margin("lMarg"), "tIns": margin("tMarg"),
                                                     "rIns": margin("rMarg"), "bIns": margin("bMarg")])
        // (Word sets a diagram's text about 1.9pt lower in its box than the text engine's centring does: lab
        // sa1a-sa4's single lines 1.2 to 2.5pt, lo-8ab9b90f's labels 1.6 to 2.8, whichever way anchored.)
        if wordLayout, let t = bodyPr["tIns"].flatMap(Double.init), let b = bodyPr["bIns"].flatMap(Double.init) {
            // (hProcess11's two texts, lab hp3's prints at 3 to 11 steps: the one above its circle, anchored at the
            // bottom, stands 0.9pt lower than that 1.9 gives and the one below, anchored at the top, 2.2pt higher —
            // fixed in Word's box whatever the text's length: baselines 161.66 and 230.21.)
            var shift = 1.9
            if layout["uniqueId"] == "urn:microsoft.com/office/officeart/2005/8/layout/hProcess11" {
                shift = anchor == "b" ? 2.83 : -0.31
            }
            let d = shift >= 0 ? min(b, shift * 12700) : shift * 12700
            bodyPr.attrs["tIns"] = String(Int((t + d).rounded()))
            bodyPr.attrs["bIns"] = String(Int((b - d).rounded()))
        }
        // (Text the author sized — every point it shows `custT`, every run
        // its own `sz` — keeps that size, out of the shared fit: autofit-
        // sync's third column, 16 and 14 pt in PowerPoint, was taken down
        // with the other two's fit to 2.)
        let authored = !fileRuns.isEmpty && ownSizes.count == fileRuns.count
        if authored, points.allSatisfy({ $0.prSet?["custT"] == "1" }) {
            bodyPr.children = []
        } else {
            if generatedHang { bodyPr.attrs["starling:generatedHang"] = "1" }
            // A text box the layout lets grow to its text (`rule type="h" val="INF"`) and holds under a cap
            // (hProcess3's parTx, at 0.2 of its frame's width) grows in PowerPoint: the text keeps its size
            // from the box's top (lo-smartart-linear-rule: 50 pt, where it was shrunk to 41).
            let grows = !wordLayout && n.rules.contains { $0["type"] == "h" && $0["val"] == "INF" } && n.heightCappedByWidth == false
                && n.caps["h"] != nil && n.vals["h"].map { $0 > (n.caps["h"] ?? .infinity) + 0.5 } == true
            if !grows, let g = n.sizeGroup { bodyPr.attrs["starling:sizeGroup"] = g }
            if grows { bodyPr.attrs["anchor"] = "t"; bodyPr.attrs["starling:keepsSize"] = "1"; bodyPr.children = [XNode(name: "a:noAutofit", attrs: [:])] } else { bodyPr.children = [XNode(name: "a:normAutofit", attrs: [:])] }
        }
        // (PictureStrips' left margin is a distance from the picture, not a
        // share of the font: it stays when the text shrinks.)
        if strips, n.vals["lMarg"] != nil { bodyPr.attrs["starling:insScale"] = "0" }
        body.children = [bodyPr, XNode(name: "a:lstStyle", attrs: [:])] + paragraphs
        return body
    }
}
