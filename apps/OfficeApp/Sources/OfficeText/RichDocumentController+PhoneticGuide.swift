// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// W-CH-4: the Phonetic Guide, small guide text (furigana, pinyin, zhuyin) set over a base of East Asian text. The base
/// is the selected text of one paragraph, at most `PhoneticGuide.longestBase` characters; the guide rides on the base's
/// runs as `CharStyle.ruby` and saves as `w:ruby`.
public struct PhoneticGuide: Equatable, Sendable {
    /// Word's limit on a base.
    public static let longestBase = 30
    /// `w:rubyAlign`'s names, with how a person would say them.
    public static let alignments: [(name: String, label: String)] = [
        ("center", "Centered"), ("left", "Left"), ("right", "Right"),
        ("distributeLetter", "Distributed"), ("distributeSpace", "Spread (1-2-1)"),
    ]

    /// One guide for the whole base (one entry), or one for each character of it.
    public var texts: [String]
    /// `w:rubyAlign`; nil is centred.
    public var align: String?
    /// The guide's size in points; nil is half the base's, in whole points.
    public var size: Double?
    /// How far the guide stands above the base's top, in points; nil is Word's own default for the size.
    public var raise: Double?
    public init(texts: [String], align: String? = nil, size: Double? = nil, raise: Double? = nil) {
        self.texts = texts; self.align = align; self.size = size; self.raise = raise
    }

    /// A guide's text the way the dialog's one box takes it: a space between the guides of a base's characters.
    public var boxText: String { texts.joined(separator: " ") }

    /// The guides of `box` over `base`: when it has as many words as the base has characters (and more than one), a
    /// guide to each character; otherwise one guide for the whole base. Empty (or only blanks) is no guide.
    public static func texts(box: String, base: String) -> [String] {
        let words = box.split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).map(String.init)
        if words.count > 1, words.count == base.count { return words }
        let whole = words.joined(separator: " ")
        return whole.isEmpty ? [] : [whole]
    }

    /// The default size (half the base's, in whole points, at least 1) and raise for a base of `baseSize` points.
    public static func defaultSize(base baseSize: Double) -> Double { max(1, (baseSize / 2).rounded(.down)) }
    public static func defaultRaise(base baseSize: Double) -> Double { max(0, baseSize - 1.5) }
}

extension RichDocumentController {
    /// The paragraph and UTF-16 range a Phonetic Guide would act on: the selection (inside one paragraph), widened to
    /// the guides it touches; at a caret, the guide the caret is in. Nil where there is nothing to guide.
    func phoneticRange() -> (paragraph: Int, lo: Int, hi: Int)? {
        let a = document.clamped(selection.start), b = document.clamped(selection.end)
        guard a.paragraph == b.paragraph, document.paragraphs.indices.contains(a.paragraph) else { return nil }
        let para = document.paragraphs[a.paragraph]
        var lo = a.offset, hi = b.offset
        // The runs' boundaries and guides, to widen over.
        var spans: [(lo: Int, hi: Int, ruby: RubyText?)] = []
        var pos = 0
        for run in para.runs where run.length > 0 { spans.append((pos, pos + run.length, run.style.ruby)); pos += run.length }
        if lo == hi {
            guard let s = spans.first(where: { $0.ruby != nil && $0.lo < lo && lo <= $0.hi }) ?? spans.first(where: { $0.ruby != nil && $0.lo <= lo && lo < $0.hi }) else { return nil }
            lo = s.lo; hi = s.hi
        }
        var changed = true
        while changed {
            changed = false
            for s in spans {
                guard let r = s.ruby, s.hi > lo, s.lo < hi else { continue }
                // Every run of this guide.
                for t in spans where t.ruby == r && (t.lo < lo || t.hi > hi) { lo = min(lo, t.lo); hi = max(hi, t.hi); changed = true }
            }
        }
        guard hi > lo else { return nil }
        return (a.paragraph, lo, hi)
    }

    /// The text the Phonetic Guide would go over, nil when it cannot (nothing selected, several paragraphs, a picture in
    /// it, or more than `PhoneticGuide.longestBase` characters).
    public var phoneticBase: String? {
        guard let r = phoneticRange() else { return nil }
        let p = document.paragraphs[r.paragraph]
        let u = Array(p.text.utf16)
        let text = String(decoding: u[min(r.lo, u.count) ..< min(r.hi, u.count)], as: UTF16.self)
        guard !text.isEmpty, text.count <= PhoneticGuide.longestBase,
              !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0 == "\u{FFFC}" }) else { return nil }
        return text
    }

    /// The guide on the base now, nil where it has none.
    public var currentPhoneticGuide: PhoneticGuide? {
        guard let r = phoneticRange() else { return nil }
        let p = document.paragraphs[r.paragraph]
        var texts: [String] = [], seen: Set<Int> = [], align: String?, size: Double?, raise: Double?
        var pos = 0
        for run in p.runs where run.length > 0 {
            defer { pos += run.length }
            guard pos < r.hi, pos + run.length > r.lo, let ruby = run.style.ruby else { continue }
            if seen.insert(ruby.group).inserted { texts.append(ruby.text) }
            align = align ?? ruby.align
            if ruby.size > 0 { size = size ?? ruby.size }
            if ruby.raise > 0 { raise = raise ?? ruby.raise }
        }
        return texts.isEmpty ? nil : PhoneticGuide(texts: texts, align: align, size: size, raise: raise)
    }

    /// Puts `guide` over the base (nil takes the guide off), as one undo step. `baseSize` is the base's font size, the
    /// default the guide's size and offset follow.
    public func setPhoneticGuide(_ guide: PhoneticGuide?, baseSize: Double) {
        guard let r = phoneticRange(), phoneticBase != nil || guide == nil else { return }
        edit {
            var para = document.paragraphs[r.paragraph]
            let old = para.runs
            let size = baseSize
            if let guide, !guide.texts.isEmpty {
                let u = Array(para.text.utf16)
                let chars = String(decoding: u[r.lo ..< r.hi], as: UTF16.self)
                let ruby: (String, Int) -> RubyText = { text, start in
                    RubyText(text: text, size: guide.size ?? PhoneticGuide.defaultSize(base: size),
                             raise: guide.raise ?? PhoneticGuide.defaultRaise(base: size),
                             align: guide.align == "center" ? nil : guide.align, group: start, xml: "")
                }
                if guide.texts.count == 1 {
                    para.applyStyle(r.lo ..< r.hi) { $0.ruby = ruby(guide.texts[0], r.lo) }
                } else {
                    var at = r.lo
                    for (ch, text) in zip(chars, guide.texts) {
                        let n = String(ch).utf16.count
                        para.applyStyle(at ..< at + n) { $0.ruby = ruby(text, at) }
                        at += n
                    }
                }
            } else {
                para.applyStyle(r.lo ..< r.hi) { $0.ruby = nil }
            }
            if para.runs != old { perform(.setRuns(r.paragraph, old: old, new: para.runs)) }
        }
    }
}
