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
        "w:rtl", "w:cs", "w:em", "w:lang", "w:eastAsianLayout", "w:specVanish", "w:oMath"]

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
    public func setFitText(width points: Double?) {
        let fresh = max(1_000_000_000, _maxID("w:fitText", "w:id")) + 1
        applyCharStyle { s in
            guard let points, points > 0 else { s.keptXML = RunPropertyXML.setting(s.keptXML, "w:fitText", to: nil); return }
            let id = RunPropertyXML.attribute(s.keptXML, "w:fitText", "w:id") ?? String(fresh)
            s.keptXML = RunPropertyXML.setting(s.keptXML, "w:fitText", to: "<w:fitText w:val=\"\(Int((points * 20).rounded()))\" w:id=\"\(id)\"/>")
        }
    }

    /// Character Scale: the selection's letters stretched or squeezed to `percent` of their width (`w:w`); 100 is none.
    public func setCharacterScale(_ percent: Double) {
        applyCharStyle { $0.horizontalScale = percent == 100 ? nil : percent / 100 }
    }
}
