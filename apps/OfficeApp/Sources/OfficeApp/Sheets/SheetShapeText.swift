// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1 part 2: typing in a shape or text box on a sheet. The shape's text is handed to the shared rich
// text editor as the Slides reader reads it (PptxTextPatch.slots: a break, a symbol face), and the edit is
// saved inside the file's own text body (PptxTextPatch), so what the edit did not touch (theme colours,
// spacing, links, an equation) stays as the file had it. Where the patch cannot follow an edit (text typed
// into an empty paragraph, a new shape's case), the paragraphs are written again from the edited text, each
// on its own paragraph's properties and the look its runs or paragraph end had.
//
// Shared code (also built for the web).

import Flutter
import FlutterSwiftBridge
import Foundation
import OfficeText

extension WorkbookController {
    /// The `<xdr:txBody>…</xdr:txBody>` element in a drawing's anchor XML (any prefix).
    static func _txBodyRange(_ raw: String) -> Range<String.Index>? {
        guard let open = raw.findRange(of: ":txBody>") ?? raw.findRange(of: ":txBody ") else { return nil }
        guard let lt = raw[..<open.lowerBound].lastIndex(of: "<") else { return nil }
        let prefix = raw[raw.index(after: lt) ..< open.lowerBound]
        guard let close = raw.findRange(of: "</\(prefix):txBody>", in: open.upperBound ..< raw.endIndex) else { return nil }
        return lt ..< close.upperBound
    }

    /// A text body element parsed, or nil.
    static func _txBody(_ raw: String) -> XNode? {
        guard let r = _txBodyRange(raw) else { return nil }
        return XNode.parse(Data(raw[r].utf8))
    }

    /// The look a run's properties (`a:rPr`, `a:endParaRPr`) give its characters.
    static func _charStyle(_ rPr: XNode?) -> CharStyle {
        var s = CharStyle.plain
        guard let rPr else { return s }
        s.bold = rPr["b"] == "1" || rPr["b"] == "true"
        s.italic = rPr["i"] == "1" || rPr["i"] == "true"
        s.underline = (rPr["u"] ?? "none") != "none"
        s.strikethrough = (rPr["strike"] ?? "noStrike") != "noStrike"
        if let sz = rPr["sz"].flatMap(Double.init) { s.fontSize = sz / 100 }
        if let face = rPr.first("a:latin")?["typeface"], !face.hasPrefix("+") { s.fontFamily = face }
        if let v = rPr.first("a:solidFill")?.first("a:srgbClr")?["val"], v.count == 6, let n = Int64(v, radix: 16) {
            s.color = Color(0xFF00_0000 | n)
        }
        return s
    }

    /// A shape's text as the editor holds it: one paragraph per `a:p`, one run per run or break slot.
    static func shapeTextDocument(_ body: XNode) -> RichDocument? {
        let paras = body.children.filter { $0.name == "a:p" }
        guard !paras.isEmpty else { return nil }
        return RichDocument(paragraphs: paras.map { p in
            let slots = PptxTextPatch.slots(p)
            let text = String(decoding: slots.flatMap(\.text), as: UTF16.self)
            let end = _charStyle(p.first("a:endParaRPr"))
            var runs: [Run] = slots.filter { !$0.text.isEmpty }.map { s in
                Run(length: s.text.count, style: s.kind == .run ? _charStyle(s.node.first("a:rPr")) : end)
            }
            if runs.isEmpty { runs = [Run(length: 0, style: end)] }
            // A shape's paragraph has no space around it and single lines unless it says otherwise (not a page's 8 pt
            // after and 1.08 lines).
            var style = RichParagraphStyle(spaceAfter: 0, lineSpacing: 1.0)
            let pPr = p.first("a:pPr")
            if let v = pPr?.first("a:spcBef")?.first("a:spcPts")?["val"].flatMap(Double.init) { style.spaceBefore = v / 100 }
            if let v = pPr?.first("a:spcAft")?.first("a:spcPts")?["val"].flatMap(Double.init) { style.spaceAfter = v / 100 }
            if let v = pPr?.first("a:lnSpc")?.first("a:spcPct")?["val"].flatMap(Double.init) { style.lineSpacing = v / 100_000 }
            switch pPr?["algn"] {
            case "ctr": style.alignment = .center
            case "r": style.alignment = .right
            case "just", "dist": style.alignment = .justify
            default: style.alignment = .left
            }
            return RichParagraph(text: text, runs: runs, style: style)
        })
    }

    /// The editor's text of drawing `index`, when it is a shape whose text can be typed in.
    func shapeText(_ index: Int) -> RichDocument? {
        let ws = sheet
        guard ws.drawings.indices.contains(index), case .shape(let shape) = ws.drawings[index].kind,
              !shape.isGroup, !SheetShape.lineGeometries.contains(shape.geometry),
              !shape.paragraphs.contains(where: { $0.math != nil }),
              let raw = ws.drawings[index].raw, let body = Self._txBody(raw) else { return nil }
        return Self.shapeTextDocument(body)
    }

    /// The text body of `raw` with its paragraphs changed from `old` into `new`, or nil.
    static func _patchedBody(_ raw: String, old: RichDocument, new: RichDocument) -> String? {
        guard let body = _txBody(raw) else { return nil }
        if PptxTextPatch.patchBody(body, old: old, new: new) { return PptxXML.serialize(body) }
        // Written again: each paragraph on the properties of the one it came from (the last, past the end).
        let paras = body.children.filter { $0.name == "a:p" }
        guard let lastPara = paras.last else { return nil }
        var made: [XNode] = []
        for (k, np) in new.paragraphs.enumerated() {
            let src = k < paras.count ? paras[k] : lastPara
            let p = XNode(name: "a:p", attrs: src.attrs)
            if let pPr = src.first("a:pPr") { p.children.append(pPr.deepCopy()) }
            let end = src.first("a:endParaRPr")
            let template = src.first("a:r")?.first("a:rPr") ?? end
            let base = _charStyle(template)
            let units = Array(np.text.utf16)
            var at = 0
            for run in np.runs where run.length > 0 {
                let piece = String(decoding: units[min(at, units.count) ..< min(at + run.length, units.count)], as: UTF16.self)
                at += run.length
                for (j, line) in piece.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    if j > 0 { p.children.append(XNode(name: "a:br", attrs: [:])) }
                    let t = line.filter { $0 != "\u{200B}" }
                    guard !t.isEmpty else { continue }
                    let r = XNode(name: "a:r", attrs: [:])
                    r.children.append(_runProperties(template, from: base, to: run.style))
                    let tn = XNode(name: "a:t", attrs: [:])
                    tn.text = String(t)
                    r.children.append(tn)
                    p.children.append(r)
                }
            }
            if let end { p.children.append(end.deepCopy()) }
            made.append(p)
        }
        var kids: [XNode] = []
        var placed = false
        for c in body.children {
            if c.name == "a:p" { if !placed { kids += made; placed = true } } else { kids.append(c) }
        }
        body.children = kids
        return PptxXML.serialize(body)
    }

    /// Run properties: the template's (`a:rPr` or `a:endParaRPr`), with what the editor changed from its look.
    static func _runProperties(_ template: XNode?, from base: CharStyle, to s: CharStyle) -> XNode {
        let r = XNode(name: "a:rPr", attrs: template?.attrs ?? ["lang": "en-US"])
        r.children = template?.children.map { $0.deepCopy() } ?? []
        if s.bold != base.bold { r.attrs["b"] = s.bold ? "1" : "0" }
        if s.italic != base.italic { r.attrs["i"] = s.italic ? "1" : "0" }
        if s.underline != base.underline { r.attrs["u"] = s.underline ? "sng" : "none" }
        if s.strikethrough != base.strikethrough { r.attrs["strike"] = s.strikethrough ? "sngStrike" : "noStrike" }
        if s.fontSize != base.fontSize, let sz = s.fontSize { r.attrs["sz"] = String(Int((sz * 100).rounded())) }
        if s.color != base.color, let c = s.color {
            let hex = String(c.value & 0xFF_FFFF, radix: 16, uppercase: true)
            let fill = XNode(name: "a:solidFill", attrs: [:])
            fill.children = [XNode(name: "a:srgbClr", attrs: ["val": String(repeating: "0", count: max(0, 6 - hex.count)) + hex])]
            // (A fill comes after the outline and before the effects and faces: a:ln, fills, effects, a:latin…)
            r.children.removeAll { ["a:solidFill", "a:noFill", "a:gradFill", "a:pattFill", "a:blipFill", "a:grpFill"].contains($0.name) }
            let at = r.children.firstIndex { $0.name != "a:ln" } ?? r.children.count
            r.children.insert(fill, at: at)
        }
        if s.fontFamily != base.fontFamily, let f = s.fontFamily {
            r.children.removeAll { $0.name == "a:latin" }
            let latin = XNode(name: "a:latin", attrs: ["typeface": f])
            let at = r.children.firstIndex { ["a:ea", "a:cs", "a:sym", "a:hlinkClick", "a:hlinkMouseOver", "a:rtl", "a:extLst"].contains($0.name) } ?? r.children.count
            r.children.insert(latin, at: at)
        }
        return r
    }

    /// Typing in a shape done: its text body saved as `new` (one undo step), and drawn from what was saved.
    @discardableResult
    func setShapeText(_ index: Int, old: RichDocument, new: RichDocument) -> Bool {
        let ws = sheet
        guard old != new, ws.drawings.indices.contains(index), let raw = ws.drawings[index].raw,
              let range = Self._txBodyRange(raw), let body = Self._patchedBody(raw, old: old, new: new) else { return false }
        var next = raw
        next.replaceSubrange(range, with: body)
        return _setShapeRaw(index, next)
    }

    /// Drawing `index`'s anchor XML replaced by `next` (one undo step), its shape read again from it.
    func _setShapeRaw(_ index: Int, _ next: String) -> Bool {
        let ws = sheet
        let wrapped = "<r xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">\(next)</r>"
        guard let root = XNode.parse(Data(wrapped.utf8)), let anchor = root.children.first,
              let sp = anchor.children.first(where: { $0.name.hasSuffix(":sp") || $0.name.hasSuffix(":cxnSp") }) else { return false }
        let shape = SheetShape.read(sp, colors: shapeColors)
        structural {
            ws.drawings[index].raw = next
            ws.drawings[index].kind = .shape(shape)
            ws.drawingsEdited = true
        }
        _notify(selectionOnly: true)
        return true
    }
}
