// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge
import Foundation

/// The run properties a run keeps as raw XML (`CharStyle.keptXML`: `w:eastAsianLayout`, `w:fitText`, `w:snapToGrid`,
/// `w:bdr`, …), read and set by element name. The XML stays what Word wrote or writes; only the named element changes.
public enum RunPropertyXML {
    /// CT_RPr's element order, so an element set here lands where Word puts it.
    static let order: [String] = ["w:rStyle", "w:rFonts", "w:b", "w:bCs", "w:i", "w:iCs", "w:caps", "w:smallCaps", "w:strike", "w:dstrike",
        "w:outline", "w:shadow", "w:emboss", "w:imprint", "w:noProof", "w:snapToGrid", "w:vanish", "w:webHidden", "w:color", "w:spacing",
        "w:w", "w:kern", "w:position", "w:sz", "w:szCs", "w:highlight", "w:u", "w:effect", "w:bdr", "w:shd", "w:fitText", "w:vertAlign",
        "w:rtl", "w:cs", "w:em", "w:lang", "w:eastAsianLayout", "w:specVanish", "w:oMath",
        "w14:glow", "w14:shadow", "w14:reflection", "w14:textOutline", "w14:textFill"]

    /// The top-level elements of `xml`, each with its name and its text.
    public static func elements(_ xml: String) -> [(name: String, text: String)] {
        let b = Array(xml.utf8)
        var out: [(String, String)] = []
        var i = 0, depth = 0, start = 0, name = ""
        func text(_ lo: Int, _ hi: Int) -> String { String(decoding: b[lo ..< hi], as: UTF8.self) }
        while i < b.count {
            guard b[i] == UInt8(ascii: "<") else { i += 1; continue }
            var j = i + 1
            while j < b.count, b[j] != UInt8(ascii: ">") { j += 1 }
            let closing = i + 1 < b.count && b[i + 1] == UInt8(ascii: "/"), selfClosing = j > 0 && b[j - 1] == UInt8(ascii: "/")
            if closing { depth -= 1; if depth == 0 { out.append((name, text(start, min(j + 1, b.count)))) } }
            else {
                if depth == 0 {
                    start = i
                    var k = i + 1
                    while k < j, b[k] != UInt8(ascii: " "), b[k] != UInt8(ascii: "/"), b[k] != UInt8(ascii: "\t"), b[k] != UInt8(ascii: "\n") { k += 1 }
                    name = text(i + 1, k)
                }
                if selfClosing { if depth == 0 { out.append((name, text(start, min(j + 1, b.count)))) } } else { depth += 1 }
            }
            i = j + 1
        }
        return out
    }

    /// `xml` with the element `name` set to `element` (its whole text; nil removes it), in schema order. Nil when none is left.
    public static func setting(_ xml: String?, _ name: String, to element: String?) -> String? {
        var els = elements(xml ?? "")
        els.removeAll { $0.name == name }
        if let element {
            let rank = order.firstIndex(of: name) ?? 1000
            let at = els.firstIndex { (order.firstIndex(of: $0.name) ?? 1000) > rank } ?? els.count
            els.insert((name, element), at: at)
        }
        let out = els.map(\.text).joined()
        return out.isEmpty ? nil : out
    }

    /// The value of attribute `attribute` (`w:val`) on the element `name`, or nil.
    public static func attribute(_ xml: String?, _ name: String, _ attribute: String) -> String? {
        guard let xml, let el = elements(xml).first(where: { $0.name == name }),
              let at = el.text.rangeOfSubstring(" \(attribute)=\"") else { return nil }
        let rest = el.text[at.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }
}

/// W-CH-4: a run's `w:eastAsianLayout`: two lines in one (`combine`, with its brackets), and horizontal in vertical
/// (`vert`, with `vertCompress` to fit the line). `id` groups the runs of one layout.
public struct EastAsianLayout: Equatable, Sendable {
    public var id = 0
    public var combine = false
    /// `w:combineBrackets` ("round", "square", "angle", "curly"); kept as the file has it.
    public var combineBrackets: String?
    public var vertical = false
    public var compress = false
    public init() {}
    public init(from kept: String?) {
        func flag(_ name: String) -> Bool { ["1", "true", "on"].contains(RunPropertyXML.attribute(kept, "w:eastAsianLayout", name) ?? "") }
        id = Int(RunPropertyXML.attribute(kept, "w:eastAsianLayout", "w:id") ?? "") ?? 0
        combine = flag("w:combine"); vertical = flag("w:vert"); compress = flag("w:vertCompress")
        combineBrackets = RunPropertyXML.attribute(kept, "w:eastAsianLayout", "w:combineBrackets")
    }
    /// The element as Word writes it; nil when the run has none of the layouts.
    public var element: String? {
        guard combine || vertical || compress else { return nil }
        var s = "<w:eastAsianLayout w:id=\"\(id)\""
        if combine { s += " w:combine=\"1\"" }
        if combine, let b = combineBrackets, b != "none" { s += " w:combineBrackets=\"\(b)\"" }
        if vertical { s += " w:vert=\"1\"" }
        if compress { s += " w:vertCompress=\"1\"" }
        return s + "/>"
    }
}

extension RichDocumentController {
    /// The Asian layout at the caret or the selection's start.
    public var eastAsianLayout: EastAsianLayout { EastAsianLayout(from: currentCharStyle.keptXML) }

    /// The width, in points, the text at the caret or selection's start is fitted to (`w:fitText`), nil if it is not.
    public var fitTextWidth: Double? {
        RunPropertyXML.attribute(currentCharStyle.keptXML, "w:fitText", "w:val").flatMap(Double.init).map { $0 / 20 }
    }

    private func _maxID(_ element: String, _ attribute: String) -> Int {
        var top = 0
        for p in document.paragraphs { for r in p.runs { top = max(top, Int(RunPropertyXML.attribute(r.style.keptXML, element, attribute) ?? "") ?? 0) } }
        return top
    }

    /// Changes the Asian layout of the selection (or of what is typed next), as one undo step. A layout new to a run
    /// takes an id of its own, so two neighbours stay two.
    public func setEastAsianLayout(_ change: @escaping (inout EastAsianLayout) -> Void) {
        let fresh = _maxID("w:eastAsianLayout", "w:id") + 1
        applyCharStyle { s in
            var l = EastAsianLayout(from: s.keptXML)
            change(&l)
            if l.id == 0 { l.id = fresh }
            s.keptXML = RunPropertyXML.setting(s.keptXML, "w:eastAsianLayout", to: l.element)
        }
    }

    /// Fit Text: the selection set to exactly `points` wide, its letters spaced to it (`w:fitText`); nil takes it off.
    /// Word saves a fitted group as it lays it out: the spacing (`w:spacing`) on every character but the last, which is
    /// its own run, and `w:fitText` on all of them. Written so, a reader that spaces by `w:spacing` alone draws the group
    /// the width it was asked, and one that fits by `w:fitText` starts from the same run structure Word's own files have.
    public func setFitText(width points: Double?) {
        let fresh = max(1_000_000_000, _maxID("w:fitText", "w:id")) + 1
        guard !selection.isCollapsed else {
            applyCharStyle { s in
                guard let points, points > 0 else { s.keptXML = RunPropertyXML.setting(s.keptXML, "w:fitText", to: nil); return }
                let id = RunPropertyXML.attribute(s.keptXML, "w:fitText", "w:id") ?? String(fresh)
                s.keptXML = RunPropertyXML.setting(s.keptXML, "w:fitText", to: "<w:fitText w:val=\"\(Int((points * 20).rounded()))\" w:id=\"\(id)\"/>")
            }
            return
        }
        let normalSize = document.styles[RichNamedStyle.normalId]?.char.fontSize ?? 10.5
        edit {
            let a = document.clamped(selection.start), b = document.clamped(selection.end)
            let block = selection.block != nil
            for i in document.paragraphIndices(in: selection) {
                let lo = !block && i == a.paragraph ? a.offset : 0
                let hi = min(!block && i == b.paragraph ? b.offset : document.paragraphs[i].length, document.paragraphs[i].length)
                guard hi > lo else { continue }
                var para = document.paragraphs[i]
                let old = para.runs
                guard let points, points > 0 else {
                    para.applyStyle(lo ..< hi) {
                        if RunPropertyXML.attribute($0.keptXML, "w:fitText", "w:val") != nil { $0.letterSpacing = nil }
                        $0.keptXML = RunPropertyXML.setting($0.keptXML, "w:fitText", to: nil)
                    }
                    if para.runs != old { perform(.setRuns(i, old: old, new: para.runs)) }
                    continue
                }
                // The group's natural width: an East Asian character an em, any other half of one; then the spacing that
                // brings it to `points`, over the gaps between its characters (none after the last).
                let units = Array(para.text.utf16)
                let text = String(decoding: units[lo ..< hi], as: UTF16.self)
                var at = 0, natural = 0.0
                var sizes: [(lo: Int, hi: Int, size: Double)] = []
                for run in para.runs where run.length > 0 { sizes.append((at, at + run.length, run.style.fontSize ?? normalSize)); at += run.length }
                var pos = lo
                var lastStart = lo
                for ch in text {
                    let n = String(ch).utf16.count
                    let size = sizes.first(where: { $0.lo <= pos && pos < $0.hi })?.size ?? normalSize
                    natural += RichLayout.isEastAsian(ch, hinted: false) ? size : size / 2
                    lastStart = pos
                    pos += n
                }
                let gaps = text.count - 1
                let spacing = gaps > 0 ? ((points - natural) / Double(gaps) * 20).rounded() / 20 : nil
                para.applyStyle(lo ..< hi) { s in
                    let id = RunPropertyXML.attribute(s.keptXML, "w:fitText", "w:id") ?? String(fresh)
                    s.keptXML = RunPropertyXML.setting(s.keptXML, "w:fitText", to: "<w:fitText w:val=\"\(Int((points * 20).rounded()))\" w:id=\"\(id)\"/>")
                }
                if lastStart > lo { para.applyStyle(lo ..< lastStart) { $0.letterSpacing = spacing } }
                para.applyStyle(lastStart ..< hi) { $0.letterSpacing = nil }
                if para.runs != old { perform(.setRuns(i, old: old, new: para.runs)) }
            }
        }
    }

    /// Character Scale: the selection's letters stretched or squeezed to `percent` of their width (`w:w`); 100 is none.
    public func setCharacterScale(_ percent: Double) {
        applyCharStyle { $0.horizontalScale = percent == 100 ? nil : percent / 100 }
    }
}

/// W-CH-4: Enclose Characters. One or two characters set inside a ring, square, triangle or diamond, as Word does it: an
/// `EQ \o\ac(○,字)` field (the shape over the characters, aligned centre), the characters at two thirds of the text's size.
public enum EnclosureShape: String, CaseIterable, Sendable {
    case circle, square, triangle, diamond
    public var glyph: String {
        switch self {
        case .circle: return "○"
        case .square: return "□"
        case .triangle: return "△"
        case .diamond: return "◇"
        }
    }
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public init?(glyph: String) { guard let s = Self.allCases.first(where: { $0.glyph == glyph }) else { return nil }; self = s }
}

extension RichDocumentController {
    /// The characters Enclose Characters would act on: the one or two selected in a paragraph (a ring already around
    /// them counts, and gives them back), nil otherwise.
    public var enclosableText: String? {
        let a = document.clamped(selection.start), b = document.clamped(selection.end)
        guard a.paragraph == b.paragraph, b.offset > a.offset, document.paragraphs.indices.contains(a.paragraph) else { return nil }
        let p = document.paragraphs[a.paragraph]
        if let ring = enclosure { return ring.text }
        let u = Array(p.text.utf16)
        let text = String(decoding: u[a.offset ..< min(b.offset, u.count)], as: UTF16.self)
        guard (1 ... 2).contains(text.count), !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\u{FFFC}" }) else { return nil }
        return text
    }

    /// The enclosure the selection is, if it is exactly one: its shape and the characters inside.
    public var enclosure: (shape: EnclosureShape, text: String)? {
        let a = document.clamped(selection.start), b = document.clamped(selection.end)
        guard a.paragraph == b.paragraph, document.paragraphs.indices.contains(a.paragraph) else { return nil }
        let p = document.paragraphs[a.paragraph]
        guard b.offset > a.offset else { return nil }
        let s = p.style(at: a.offset + 1)
        let u = Array(p.text.utf16)
        guard let over = s.overlay, b.offset - a.offset == 1, a.offset < u.count,
              let shape = EnclosureShape(glyph: String(decoding: [u[a.offset]], as: UTF16.self)) else { return nil }
        return (shape, over)
    }

    /// Sets the selected characters inside `shape` (nil takes an enclosure off, giving the characters back), as one undo
    /// step. `baseSize` is the text's size in points: the characters inside go to two thirds of it.
    public func encloseCharacters(_ shape: EnclosureShape?, baseSize: Double) {
        guard !readOnly, let text = enclosableText else { return }
        let a = document.clamped(selection.start)
        let id = (document.paragraphs.flatMap { $0.runs }.map { $0.style.fieldResult }.max() ?? 0) + 1
        edit {
            var style = document.paragraphs[a.paragraph].style(at: a.offset + 1)
            _deleteSelectionOps()
            let pos = document.clamped(selection.start)
            if let shape {
                let size = style.fontSize ?? baseSize
                style.preservedField = "EQ \\o\\ac(\(shape.glyph),\(text))"
                style.field = nil
                style.fieldResult = id
                style.overlay = text
                style.overlaySize = ((size * 2 / 3) * 2).rounded() / 2
                style.link = nil; style.note = nil; style.revision = nil
                perform(.insertText(pos, shape.glyph, [Run(length: shape.glyph.utf16.count, style: style)]))
                selection = RichSelection(anchor: pos, focus: RichPosition(paragraph: pos.paragraph, offset: pos.offset + shape.glyph.utf16.count))
            } else {
                style.preservedField = nil; style.field = nil; style.fieldResult = 0
                style.overlay = nil; style.overlaySize = 0
                perform(.insertText(pos, text, [Run(length: text.utf16.count, style: style)]))
                selection = RichSelection(anchor: pos, focus: RichPosition(paragraph: pos.paragraph, offset: pos.offset + text.utf16.count))
            }
        }
    }
}
