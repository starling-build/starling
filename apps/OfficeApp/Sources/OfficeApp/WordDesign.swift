// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-ST-2: Word's Design > Document Formatting: Themes, Colors, Fonts, Effects and Paragraph Spacing.
//
// A theme lives in the package's theme part. Word reads theme fonts from it when it opens a file, but a theme
// colour is written twice, as the hex Word drew and as the theme slot (`w:color w:val="2F5496" w:themeColor="accent1"
// w:themeShade="BF"`), and the hex is what a reader draws. So a change here does what Word does on a save: it
// writes the document, puts the new theme part in, works every theme-linked hex out again from the new palette,
// and reads the result back, one undo step (as the watermark does).
//
// The galleries hold Office's own theme and sets of our own, named for what they look like (as Slides' DeckTheme).

import Foundation
import OfficeText

/// One of Design > Colors' sets: the twelve theme colours, 0xRRGGBB.
public struct WordColorSet: Equatable, Sendable {
    public var name: String
    public var dk1: UInt32, lt1: UInt32, dk2: UInt32, lt2: UInt32
    public var accents: [UInt32]
    public var hlink: UInt32, folHlink: UInt32

    /// The colours as the theme part orders them: dk1, lt1, dk2, lt2, accent1...6, hlink, folHlink.
    var ordered: [(String, UInt32)] {
        [("dk1", dk1), ("lt1", lt1), ("dk2", dk2), ("lt2", lt2)]
            + accents.enumerated().map { ("accent\($0.offset + 1)", $0.element) } + [("hlink", hlink), ("folHlink", folHlink)]
    }

    /// The swatches a gallery shows: Text 2, Background 2 and the six accents (dk1 and lt1 are nearly always black and white).
    public var swatches: [UInt32] { [dk2, lt2] + accents }

    var xml: String {
        var s = "<a:clrScheme name=\"\(DocxFormat._esc(name))\">"
        for (slot, c) in ordered {
            // Word keeps Text 1 and Background 1 as the system's window colours.
            if slot == "dk1", c == 0 { s += "<a:dk1><a:sysClr val=\"windowText\" lastClr=\"000000\"/></a:dk1>"; continue }
            if slot == "lt1", c == 0xFFFFFF { s += "<a:lt1><a:sysClr val=\"window\" lastClr=\"FFFFFF\"/></a:lt1>"; continue }
            s += "<a:\(slot)><a:srgbClr val=\"\(WordDesign.hex6(c))\"/></a:\(slot)>"
        }
        return s + "</a:clrScheme>"
    }

    public static let office = WordColorSet(name: "Office", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x44546A, lt2: 0xE7E6E6,
                                            accents: [0x4472C4, 0xED7D31, 0xA5A5A5, 0xFFC000, 0x5B9BD5, 0x70AD47], hlink: 0x0563C1, folHlink: 0x954F72)
    public static let presets: [WordColorSet] = [
        office,
        WordColorSet(name: "Grayscale", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x000000, lt2: 0xF8F8F8,
                     accents: [0xDDDDDD, 0xB2B2B2, 0x969696, 0x808080, 0x5F5F5F, 0x4D4D4D], hlink: 0x5F5F5F, folHlink: 0x919191),
        WordColorSet(name: "Harbor", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x1F3A4D, lt2: 0xE6EEF2,
                     accents: [0x2E75A8, 0x2AA198, 0x6C8EAD, 0xE0A84F, 0x3B5B7A, 0x8DB3C7], hlink: 0x1F6FB2, folHlink: 0x6A4C93),
        WordColorSet(name: "Meadow", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x2F3E2A, lt2: 0xEEF3E8,
                     accents: [0x5E8C31, 0xA3B83B, 0x3F7F5F, 0xD9A441, 0x7A9A6E, 0x4E6B3A], hlink: 0x3A7D44, folHlink: 0x7D6B3A),
        WordColorSet(name: "Ember", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x4A2A22, lt2: 0xF6ECE6,
                     accents: [0xC0392B, 0xE67E22, 0xD4A017, 0x8E443D, 0xB5651D, 0x6E2C00], hlink: 0xB03A2E, folHlink: 0x7E5109),
        WordColorSet(name: "Orchid", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x3B2A4A, lt2: 0xF1EBF5,
                     accents: [0x8E5BA8, 0xC0679E, 0x5B6FB0, 0xD39B4A, 0x6D4C7D, 0xA990C2], hlink: 0x6A3D9A, folHlink: 0x9C5F7A),
        WordColorSet(name: "Slate", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x2E3440, lt2: 0xECEFF4,
                     accents: [0x4C566A, 0x5E81AC, 0x88C0D0, 0xBF616A, 0xA3BE8C, 0xD08770], hlink: 0x5E81AC, folHlink: 0xB48EAD),
        WordColorSet(name: "Paper", dk1: 0x000000, lt1: 0xFFFFFF, dk2: 0x4B3F35, lt2: 0xF4EFE6,
                     accents: [0x9C6B3C, 0x6B8E5A, 0xB8860B, 0x7A6A9A, 0xA0522D, 0x5F7F8F], hlink: 0x6B4F2A, folHlink: 0x8A6E8F),
    ]
}

/// One of Design > Fonts' pairs: the headings face and the body face.
public struct WordFontSet: Equatable, Sendable {
    public var name: String
    public var major: String
    public var minor: String

    public static let office = WordFontSet(name: "Office", major: "Calibri Light", minor: "Calibri")
    public static let presets: [WordFontSet] = [
        office,
        WordFontSet(name: "Aptos", major: "Aptos Display", minor: "Aptos"),
        WordFontSet(name: "Calibri", major: "Calibri", minor: "Calibri"),
        WordFontSet(name: "Arial", major: "Arial", minor: "Arial"),
        WordFontSet(name: "Times New Roman", major: "Times New Roman", minor: "Times New Roman"),
        WordFontSet(name: "Cambria-Calibri", major: "Cambria", minor: "Calibri"),
        WordFontSet(name: "Georgia", major: "Georgia", minor: "Georgia"),
        WordFontSet(name: "Trebuchet MS", major: "Trebuchet MS", minor: "Trebuchet MS"),
        WordFontSet(name: "Verdana-Tahoma", major: "Verdana", minor: "Tahoma"),
        WordFontSet(name: "Segoe UI", major: "Segoe UI", minor: "Segoe UI"),
    ]
}

/// One of Design > Effects' sets: the theme's lines and effects, which shapes drawn with the theme's styles use.
public struct WordEffectSet: Equatable, Sendable {
    public var name: String
    /// Line widths of the three line styles, EMU.
    public var lines: [Int]
    /// Which of the three effect styles (subtle, moderate, intense) cast a shadow.
    public var shadows: [Bool]

    var xml: String {
        let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        let lns = lines.map { "<a:ln w=\"\($0)\" cap=\"flat\" cmpd=\"sng\" algn=\"ctr\">\(fill)<a:prstDash val=\"solid\"/><a:miter lim=\"800000\"/></a:ln>" }.joined()
        let fx = shadows.map {
            $0 ? "<a:effectStyle><a:effectLst><a:outerShdw blurRad=\"57150\" dist=\"19050\" dir=\"5400000\" algn=\"ctr\" rotWithShape=\"0\"><a:srgbClr val=\"000000\"><a:alpha val=\"63000\"/></a:srgbClr></a:outerShdw></a:effectLst></a:effectStyle>"
               : "<a:effectStyle><a:effectLst/></a:effectStyle>"
        }.joined()
        return "<a:fmtScheme name=\"\(DocxFormat._esc(name))\"><a:fillStyleLst>\(fill)\(fill)\(fill)</a:fillStyleLst><a:lnStyleLst>\(lns)</a:lnStyleLst>"
            + "<a:effectStyleLst>\(fx)</a:effectStyleLst><a:bgFillStyleLst>\(fill)\(fill)\(fill)</a:bgFillStyleLst></a:fmtScheme>"
    }

    public static let office = WordEffectSet(name: "Office", lines: [6350, 12700, 19050], shadows: [false, false, true])
    public static let presets: [WordEffectSet] = [
        office,
        WordEffectSet(name: "Flat", lines: [6350, 12700, 19050], shadows: [false, false, false]),
        WordEffectSet(name: "Fine Lines", lines: [3175, 6350, 9525], shadows: [false, false, false]),
        WordEffectSet(name: "Bold Lines", lines: [12700, 19050, 28575], shadows: [false, false, true]),
        WordEffectSet(name: "Shadowed", lines: [6350, 12700, 19050], shadows: [false, true, true]),
    ]
}

/// One of Design > Themes' themes: colours, fonts and effects under one name.
public struct WordThemePreset: Equatable, Sendable {
    public var name: String
    public var colors: WordColorSet
    public var fonts: WordFontSet
    public var effects: WordEffectSet

    public static let office = WordThemePreset(name: "Office Theme", colors: .office, fonts: .office, effects: .office)
    public static let presets: [WordThemePreset] = {
        func c(_ n: String) -> WordColorSet { WordColorSet.presets.first { $0.name == n }! }
        func f(_ n: String) -> WordFontSet { WordFontSet.presets.first { $0.name == n }! }
        func e(_ n: String) -> WordEffectSet { WordEffectSet.presets.first { $0.name == n }! }
        return [
            office,
            WordThemePreset(name: "Harbor", colors: c("Harbor"), fonts: f("Georgia"), effects: e("Fine Lines")),
            WordThemePreset(name: "Meadow", colors: c("Meadow"), fonts: f("Trebuchet MS"), effects: e("Flat")),
            WordThemePreset(name: "Ember", colors: c("Ember"), fonts: f("Cambria-Calibri"), effects: e("Bold Lines")),
            WordThemePreset(name: "Orchid", colors: c("Orchid"), fonts: f("Segoe UI"), effects: e("Shadowed")),
            WordThemePreset(name: "Slate", colors: c("Slate"), fonts: f("Verdana-Tahoma"), effects: e("Flat")),
            WordThemePreset(name: "Paper", colors: c("Paper"), fonts: f("Times New Roman"), effects: e("Fine Lines")),
        ]
    }()
}

/// Design > Paragraph Spacing: the document's default space after a paragraph and its line spacing.
public struct WordParagraphSpacing: Equatable, Sendable {
    public var name: String
    /// Twips.
    public var before: Int, after: Int
    /// 240ths of a line (`w:lineRule="auto"`).
    public var line: Int

    var attrs: String { "w:before=\"\(before)\" w:after=\"\(after)\" w:line=\"\(line)\" w:lineRule=\"auto\"" }

    public static let normal = WordParagraphSpacing(name: "Default", before: 0, after: 160, line: 259)
    public static let presets: [WordParagraphSpacing] = [
        WordParagraphSpacing(name: "No Paragraph Space", before: 0, after: 0, line: 240),
        WordParagraphSpacing(name: "Compact", before: 0, after: 80, line: 240),
        WordParagraphSpacing(name: "Tight", before: 0, after: 120, line: 264),
        WordParagraphSpacing(name: "Open", before: 0, after: 200, line: 276),
        WordParagraphSpacing(name: "Relaxed", before: 0, after: 120, line: 360),
        WordParagraphSpacing(name: "Double", before: 0, after: 160, line: 480),
    ]
}

public enum WordDesign {
    static func hex6(_ c: UInt32) -> String {
        let h = String(c & 0xFFFFFF, radix: 16, uppercase: true)
        return String(repeating: "0", count: 6 - h.count) + h
    }

    static let themePath = "word/theme/theme1.xml"

    /// The document's theme part, if it has one (a theme override is not one).
    static func themeKey(_ doc: RichDocument) -> String? {
        doc.keptParts.keys.sorted().first {
            $0.hasPrefix("word/theme/") && $0.hasSuffix(".xml") && !$0.containsSubstring("/_rels/")
                && !String(decoding: doc.keptParts[$0]!.prefix(600), as: UTF8.self).containsSubstring(":themeOverride")
        }
    }

    /// The theme a document is drawn with: its own part, else Office's (what a new document has).
    static func themeXML(_ doc: RichDocument) -> String {
        themeKey(doc).map { String(decoding: doc.keptParts[$0]!, as: UTF8.self) } ?? DocxFormat._defaultThemePart()
    }

    /// The `<a:name …>…</a:name>` element (or `<a:name …/>`) of `xml`, as a range.
    static func element(_ name: String, in xml: String) -> Range<String.Index>? {
        guard let open = xml.rangeOfSubstring("<\(name)"), let gt = xml[open.upperBound...].firstIndex(of: ">") else { return nil }
        let after = xml[open.upperBound...].first
        guard after == " " || after == ">" || after == "/" else { return nil }
        if xml[xml.index(before: gt)] == "/" { return open.lowerBound ..< xml.index(after: gt) }
        guard let close = xml[gt...].rangeOfSubstring("</\(name)>") else { return nil }
        return open.lowerBound ..< close.upperBound
    }

    static func attr(_ tag: Substring, _ key: String) -> String? {
        guard let r = tag.rangeOfSubstring(" \(key)=\""), let q = tag[r.upperBound...].firstIndex(of: "\"") else { return nil }
        return String(tag[r.upperBound ..< q])
    }

    static func setAttr(_ tag: String, _ key: String, _ value: String) -> String {
        var t = tag
        if let r = t.rangeOfSubstring(" \(key)=\""), let q = t[r.upperBound...].firstIndex(of: "\"") {
            t.replaceSubrange(r.upperBound ..< q, with: value)
            return t
        }
        let end = t.hasSuffix("/>") ? t.index(t.endIndex, offsetBy: -2) : t.index(before: t.endIndex)
        t.insert(contentsOf: " \(key)=\"\(value)\"", at: end)
        return t
    }

    /// The theme's colours, fonts and name, as the galleries show them as current.
    public static func colors(of doc: RichDocument) -> WordColorSet {
        let xml = themeXML(doc)
        let pal = DocxFormat._themePalette([ZipEntry(name: themePath, data: Data(xml.utf8))])
        func c(_ k: String, _ d: UInt32) -> UInt32 { pal[k].map { UInt32($0.0 << 16 | $0.1 << 8 | $0.2) } ?? d }
        let o = WordColorSet.office
        var name = "Office"
        if let r = element("a:clrScheme", in: xml) { name = attr(xml[r].prefix(200), "name") ?? name }
        return WordColorSet(name: name, dk1: c("dk1", o.dk1), lt1: c("lt1", o.lt1), dk2: c("dk2", o.dk2), lt2: c("lt2", o.lt2),
                            accents: (1 ... 6).map { c("accent\($0)", o.accents[$0 - 1]) }, hlink: c("hlink", o.hlink), folHlink: c("folHlink", o.folHlink))
    }

    public static func fonts(of doc: RichDocument) -> WordFontSet {
        let xml = themeXML(doc)
        func latin(_ el: String) -> String? {
            guard let r = element(el, in: xml), let l = xml[r].rangeOfSubstring("<a:latin ") else { return nil }
            return attr(xml[r][l.lowerBound...].prefix(300), "typeface")
        }
        var name = "Office"
        if let r = element("a:fontScheme", in: xml) { name = attr(xml[r].prefix(200), "name") ?? name }
        return WordFontSet(name: name, major: latin("a:majorFont") ?? "Calibri Light", minor: latin("a:minorFont") ?? "Calibri")
    }

    /// The name of the document's effects (its theme's `a:fmtScheme`).
    public static func effectsName(of doc: RichDocument) -> String {
        let xml = themeXML(doc)
        guard let r = element("a:fmtScheme", in: xml) else { return "Office" }
        return attr(xml[r].prefix(200), "name") ?? "Office"
    }

    /// Design > Set as Default: the settings key that keeps the theme and paragraph spacing for new documents.
    public static let defaultKey = "word.design.default"

    /// The document's theme and paragraph spacing as one settings line (fields split by ";", values by ",").
    public static func encodeDefault(of doc: RichDocument, page: PageSetup = .letter) -> String {
        func clean(_ s: String) -> String { s.replacingAll(";", with: " ").replacingAll(",", with: " ") }
        let c = colors(of: doc), f = fonts(of: doc), s = spacing(of: doc, page: page)
        let hex = ([c.dk1, c.lt1, c.dk2, c.lt2] + c.accents + [c.hlink, c.folHlink]).map(hex6).joined(separator: ",")
        return [clean(themeName(of: doc)), clean(c.name), hex, clean(f.name), clean(f.major), clean(f.minor),
                clean(effectsName(of: doc)), "\(s.before),\(s.after),\(s.line)", clean(s.name)].joined(separator: ";")
    }

    /// The change a Set as Default line stands for; nil when there is none or it cannot be read.
    public static func decodeDefault(_ line: String?) -> Change? {
        guard let line, !line.isEmpty else { return nil }
        let p = line.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 9 else { return nil }
        let hex = p[2].split(separator: ",").compactMap { UInt32($0, radix: 16) }
        let sp = p[7].split(separator: ",").compactMap { Int($0) }
        guard hex.count == 12, sp.count == 3 else { return nil }
        let colors = WordColorSet(name: p[1], dk1: hex[0], lt1: hex[1], dk2: hex[2], lt2: hex[3], accents: Array(hex[4..<10]),
                                  hlink: hex[10], folHlink: hex[11])
        let effects = WordEffectSet.presets.first { $0.name == p[6] } ?? .office
        return Change(themeName: p[0], colors: colors, fonts: WordFontSet(name: p[3], major: p[4], minor: p[5]), effects: effects,
                      spacing: WordParagraphSpacing(name: p[8], before: sp[0], after: sp[1], line: sp[2]))
    }

    /// A new blank document: the app's styles, with the Set as Default design (`line`) made if there is one.
    public static func blank(defaultLine line: String?) -> RichDocument {
        var blank = RichDocument()
        blank.styles = OfficeStyles.sheet
        // What its save writes into settings.xml, so the page lays it out before the save as after it (Word 2013 on).
        blank.compatibilityMode = 15
        guard let line, let change = decodeDefault(line) else { return blank }
        // Making the design writes the document out and reads it back (20-70 ms), and the result depends only on
        // the saved line: the last one is kept, so each further new document is a copy of it.
        _blankLock.lock(); defer { _blankLock.unlock() }
        if let c = _blankCache, c.line == line { return c.doc }
        guard let d = try? applying(change, to: blank, page: .letter) else { return blank }
        _blankCache = (line, d)
        return d
    }
    nonisolated(unsafe) private static var _blankCache: (line: String, doc: RichDocument)? = nil
    #if os(WASI)
    private struct _NoLock { func lock() {}; func unlock() {} }   // one thread in the browser, and no NSLock there
    private static let _blankLock = _NoLock()
    #else
    private static let _blankLock = NSLock()
    #endif

    public static func themeName(of doc: RichDocument) -> String {
        let xml = themeXML(doc)
        guard let r = element("a:theme", in: xml) else { return "Office Theme" }
        return attr(xml[r].prefix(400), "name") ?? "Office Theme"
    }

    /// `xml` with its colour scheme, font pair and/or effects replaced (nil: kept), and its name set.
    static func theme(_ xml: String, name: String?, colors: WordColorSet?, fonts: WordFontSet?, effects: WordEffectSet?) -> String {
        var s = xml
        if let colors, let r = element("a:clrScheme", in: s) { s.replaceSubrange(r, with: colors.xml) }
        if let effects, let r = element("a:fmtScheme", in: s) { s.replaceSubrange(r, with: effects.xml) }
        if let fonts, let r = element("a:fontScheme", in: s) {
            var scheme = String(s[r])
            if let h = scheme.rangeOfSubstring("<a:fontScheme"), let gt = scheme[h.upperBound...].firstIndex(of: ">") {
                let head = setAttr(String(scheme[h.lowerBound ... gt]), "name", DocxFormat._esc(fonts.name))
                scheme.replaceSubrange(h.lowerBound ... gt, with: head)
            }
            for (el, face) in [("a:majorFont", fonts.major), ("a:minorFont", fonts.minor)] {
                guard let fr = element(el, in: scheme), let l = scheme[fr].rangeOfSubstring("<a:latin "),
                      let gt = scheme[l.upperBound...].firstIndex(of: ">") else { continue }
                scheme.replaceSubrange(l.lowerBound ... gt, with: setAttr(String(scheme[l.lowerBound ... gt]), "typeface", DocxFormat._esc(face)))
            }
            s.replaceSubrange(r, with: scheme)
        }
        if let name, let r = s.rangeOfSubstring("<a:theme "), let gt = s[r.upperBound...].firstIndex(of: ">") {
            s.replaceSubrange(r.lowerBound ... gt, with: setAttr(String(s[r.lowerBound ... gt]), "name", DocxFormat._esc(name)))
        }
        return s
    }

    // MARK: Theme-linked colours

    /// The palette key a `w:themeColor` / `w:themeFill` value names.
    static func slotKey(_ v: String) -> String {
        ["dark1": "dk1", "light1": "lt1", "dark2": "dk2", "light2": "lt2", "text1": "tx1", "background1": "bg1",
         "text2": "tx2", "background2": "bg2", "hyperlink": "hlink", "followedHyperlink": "folHlink"][v] ?? v
    }

    /// A theme slot with its tint or shade as Word writes the hex: lightness moved in HLS (held to three places),
    /// each channel cut down, not rounded (accent 1 lighter 80 percent is D9E2F3, darker 25 percent 2F5496).
    static func wordHex(_ slot: String, tint: String?, shade: String?, palette: [String: (Int, Int, Int)]) -> UInt32? {
        let name = ["text1": "tx1", "background1": "bg1", "text2": "tx2", "background2": "bg2"][slot] ?? slot
        guard let c = palette[name] else { return nil }
        if tint == nil && shade == nil { return UInt32(c.0) << 16 | UInt32(c.1) << 8 | UInt32(c.2) }
        func k(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
        let r = Double(c.0) / 255, g = Double(c.1) / 255, b = Double(c.2) / 255
        let mx = max(r, g, b), mn = min(r, g, b)
        var l = (mx + mn) / 2, h = 0.0, s = 0.0
        if mx != mn {
            let d = mx - mn
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            h = (mx == r ? (g - b) / d + (g < b ? 6 : 0) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4) / 6
        }
        h = k(h); l = k(l); s = k(s)
        if let t = tint, let v = Int(t, radix: 16) { l = l * Double(v) / 255 + (1 - Double(v) / 255) }
        else if let t = shade, let v = Int(t, radix: 16) { l *= Double(v) / 255 }
        l = k(l)
        func ch(_ p: Double, _ q: Double, _ t0: Double) -> Double {
            var t = t0; if t < 0 { t += 1 }; if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        var o = (l, l, l)
        if s != 0 {
            let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
            o = (ch(p, q, h + 1.0 / 3), ch(p, q, h), ch(p, q, h - 1.0 / 3))
        }
        func by(_ x: Double) -> UInt32 { UInt32(max(0, min(255, (x * 255 + 1e-9).rounded(.down)))) }
        return by(o.0) << 16 | by(o.1) << 8 | by(o.2)
    }

    /// Every theme-linked colour in a WordprocessingML part worked out again from `palette`: a tag's `w:themeColor`
    /// (with `w:themeTint` / `w:themeShade`) sets its `w:val` (`w:color`) or its `w:color`, and `w:themeFill` (with
    /// `w:themeFillTint` / `w:themeFillShade`) its `w:fill`.
    static func recolor(_ xml: String, palette: [String: (Int, Int, Int)]) -> String {
        guard xml.containsSubstring("w:themeColor=\"") || xml.containsSubstring("w:themeFill=\"") else { return xml }
        var out = ""
        out.reserveCapacity(xml.utf8.count)
        var rest = xml[...]
        while let lt = rest.firstIndex(of: "<") {
            out += rest[rest.startIndex ..< lt]
            guard let gt = rest[lt...].firstIndex(of: ">") else { rest = rest[lt...]; break }
            var tag = String(rest[lt ... gt])
            if tag.hasPrefix("<w:"), tag.containsSubstring(" w:theme") {
                let t = tag[...]
                if let slot = attr(t, "w:themeColor"),
                   let c = wordHex(slotKey(slot), tint: attr(t, "w:themeTint"), shade: attr(t, "w:themeShade"), palette: palette) {
                    tag = setAttr(tag, tag.hasPrefix("<w:color ") ? "w:val" : "w:color", hex6(c))
                }
                let t2 = tag[...]
                if let slot = attr(t2, "w:themeFill"),
                   let c = wordHex(slotKey(slot), tint: attr(t2, "w:themeFillTint"), shade: attr(t2, "w:themeFillShade"), palette: palette) {
                    tag = setAttr(tag, "w:fill", hex6(c))
                }
            }
            out += tag
            rest = rest[rest.index(after: gt)...]
        }
        out += rest
        return out
    }

    /// The theme forms Word's built-in styles and colour grid write (slot, tint, shade), tried in order when a plain hex
    /// colour of a document made here is linked to its theme: the hex each gives under `palette`.
    static func linkForms(_ palette: [String: (Int, Int, Int)]) -> [(hex: String, attrs: String)] {
        var forms: [(String, String)] = []
        let slots = ["accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "text2", "text1"]
        let steps: [(String?, String?)] = [(nil, nil), (nil, "BF"), (nil, "80"), ("99", nil), ("66", nil), ("33", nil),
                                           ("BF", nil), ("A5", nil), ("A6", nil), ("80", nil), ("D9", nil), ("F2", nil)]
        for slot in slots {
            for (tint, shade) in steps {
                guard let c = wordHex(slotKey(slot), tint: tint, shade: shade, palette: palette) else { continue }
                var a = " w:themeColor=\"\(slot)\""
                if let tint { a += " w:themeTint=\"\(tint)\"" }
                if let shade { a += " w:themeShade=\"\(shade)\"" }
                forms.append((hex6(c), a))
            }
        }
        return forms
    }

    /// The styles part of a document made here (no theme part, so nothing in it is linked to a theme) linked as Word's
    /// own are: the default face to the body theme font, the title and headings to the headings font, and each style
    /// colour that is a theme colour (or Word's usual tint or shade of one) to that colour.
    static func linkStyles(_ xml: String, palette: [String: (Int, Int, Int)]) -> String {
        var s = xml
        // The default face.
        if let d = element("w:docDefaults", in: s), let f = s[d].rangeOfSubstring("<w:rFonts"), let gt = s[f.upperBound...].firstIndex(of: ">") {
            var tag = String(s[f.lowerBound ... gt])
            if !tag.containsSubstring("Theme=") {
                tag = setAttr(setAttr(tag, "w:asciiTheme", "minorHAnsi"), "w:hAnsiTheme", "minorHAnsi")
                s.replaceSubrange(f.lowerBound ... gt, with: tag)
            }
        }
        // Title and headings: the headings face.
        s = eachStyle(s) { style in
            guard let id = attr(style[...].prefix(300), "w:styleId"), id == "Title" || (id.hasPrefix("Heading") && Int(id.dropFirst(7)) != nil),
                  !style.containsSubstring("<w:rFonts") else { return style }
            var linked = style
            let fonts = "<w:rFonts w:asciiTheme=\"majorHAnsi\" w:hAnsiTheme=\"majorHAnsi\"/>"
            if let rp = linked.rangeOfSubstring("<w:rPr>") { linked.insert(contentsOf: fonts, at: rp.upperBound) }
            else if let rp = linked.rangeOfSubstring("<w:rPr/>") { linked.replaceSubrange(rp, with: "<w:rPr>\(fonts)</w:rPr>") }
            else if let e = linked.rangeOfSubstring("</w:style>") { linked.insert(contentsOf: "<w:rPr>\(fonts)</w:rPr>", at: e.lowerBound) }
            return linked
        }
        // Style colours.
        let forms = linkForms(palette)
        var out = ""
        var rest = s[...]
        while let r = rest.rangeOfSubstring("<w:color "), let gt = rest[r.upperBound...].firstIndex(of: ">") {
            out += rest[rest.startIndex ..< r.lowerBound]
            var tag = String(rest[r.lowerBound ... gt])
            if !tag.containsSubstring("w:themeColor"), let v = attr(tag[...], "w:val")?.uppercased(), let f = forms.first(where: { $0.hex == v }) {
                let end = tag.hasSuffix("/>") ? tag.index(tag.endIndex, offsetBy: -2) : tag.index(before: tag.endIndex)
                tag.insert(contentsOf: f.attrs, at: end)
            }
            out += tag
            rest = rest[rest.index(after: gt)...]
        }
        return out + rest
    }

    /// `xml` with each `w:style` element passed through `body`.
    static func eachStyle(_ xml: String, _ body: (String) -> String) -> String {
        var out = ""
        var rest = xml[...]
        while let r = rest.rangeOfSubstring("<w:style "), let end = rest[r.upperBound...].rangeOfSubstring("</w:style>") {
            out += rest[rest.startIndex ..< r.lowerBound]
            out += body(String(rest[r.lowerBound ..< end.upperBound]))
            rest = rest[end.upperBound...]
        }
        return out + rest
    }

    // MARK: Paragraph spacing

    /// The default paragraph spacing a styles part gives (`w:pPrDefault`), Word's when it names none.
    static func spacing(inStyles xml: String) -> WordParagraphSpacing {
        var sp = WordParagraphSpacing(name: "", before: 0, after: 0, line: 240)
        guard let d = element("w:pPrDefault", in: xml), let r = xml[d].rangeOfSubstring("<w:spacing "),
              let gt = xml[r.upperBound...].firstIndex(of: ">") else { return sp }
        let tag = xml[r.lowerBound ... gt]
        sp.before = attr(tag, "w:before").flatMap { Int($0) } ?? 0
        sp.after = attr(tag, "w:after").flatMap { Int($0) } ?? 0
        sp.line = attr(tag, "w:line").flatMap { Int($0) } ?? 240
        return sp
    }

    /// The document's default paragraph spacing, matched to a preset's name where it is one.
    public static func spacing(of doc: RichDocument, page: PageSetup = .letter) -> WordParagraphSpacing {
        guard let data = try? DocxFormat.write(doc, pageSetup: page),
              let e = (try? Zip.read(data))?.first(where: { $0.name == "word/styles.xml" }) else { return .normal }
        var sp = spacing(inStyles: String(decoding: e.data, as: UTF8.self))
        let all = [WordParagraphSpacing.normal] + WordParagraphSpacing.presets
        sp.name = all.first { $0.before == sp.before && $0.after == sp.after && $0.line == sp.line }?.name ?? "Custom"
        return sp
    }

    /// The styles part with `new` as its default paragraph spacing; Normal's own spacing, which would hide it, goes.
    static func respace(styles xml: String, to new: WordParagraphSpacing) -> String {
        var s = xml
        let tag = "<w:spacing \(new.attrs)/>"
        if let d = element("w:pPrDefault", in: s) {
            let block = String(s[d])
            var nb = block
            if let r = element("w:spacing", in: nb) { nb.replaceSubrange(r, with: tag) }
            else if let p = nb.rangeOfSubstring("<w:pPr>") { nb.insert(contentsOf: tag, at: p.upperBound) }
            else if let p = nb.rangeOfSubstring("<w:pPr/>") { nb.replaceSubrange(p, with: "<w:pPr>\(tag)</w:pPr>") }
            else { nb = "<w:pPrDefault><w:pPr>\(tag)</w:pPr></w:pPrDefault>" }
            s.replaceSubrange(d, with: nb)
        } else if let d = element("w:docDefaults", in: s), let e = s[d].rangeOfSubstring("</w:docDefaults>") {
            s.insert(contentsOf: "<w:pPrDefault><w:pPr>\(tag)</w:pPr></w:pPrDefault>", at: e.lowerBound)
        } else if let r = s.rangeOfSubstring("<w:styles"), let gt = s[r.upperBound...].firstIndex(of: ">") {
            s.insert(contentsOf: "<w:docDefaults><w:pPrDefault><w:pPr>\(tag)</w:pPr></w:pPrDefault></w:docDefaults>", at: s.index(after: gt))
        }
        // Normal's spacing.
        return eachStyle(s) { style in
            guard style.prefix(300).containsSubstring("w:type=\"paragraph\""), style.prefix(300).containsSubstring("w:default=\"1\""),
                  let pp = element("w:pPr", in: style) else { return style }
            var pPr = String(style[pp])
            guard let sp = element("w:spacing", in: pPr) else { return style }
            pPr.removeSubrange(sp)
            var ns = style
            ns.replaceSubrange(pp, with: pPr)
            return ns
        }
    }

    /// A body part with the spacing a document made here wrote on each Normal paragraph (the old default, written out)
    /// taken off, so the paragraphs follow the new default as Word's do.
    static func unbake(_ xml: String, old: WordParagraphSpacing) -> String {
        var out = ""
        var rest = xml[...]
        while let r = rest.rangeOfSubstring("<w:pPr>"), let e = rest[r.upperBound...].rangeOfSubstring("</w:pPr>") {
            out += rest[rest.startIndex ..< r.upperBound]
            var pPr = String(rest[r.upperBound ..< e.lowerBound])
            let styled = pPr.containsSubstring("<w:pStyle ") && !pPr.containsSubstring("<w:pStyle w:val=\"Normal\"/>")
            if !styled, let sp = element("w:spacing", in: pPr) {
                let tag = pPr[sp]
                let same = (attr(tag, "w:before").flatMap { Int($0) } ?? old.before) == old.before
                    && (attr(tag, "w:after").flatMap { Int($0) } ?? old.after) == old.after
                    && (attr(tag, "w:line").flatMap { Int($0) } ?? old.line) == old.line
                    && (attr(tag, "w:lineRule") ?? "auto") == "auto"
                    && !["w:beforeLines", "w:afterLines", "w:beforeAutospacing", "w:afterAutospacing"].contains { attr(tag, $0) != nil }
                if same { pPr.removeSubrange(sp) }
            }
            out += pPr
            rest = rest[e.lowerBound...]
        }
        return out + rest
    }

    // MARK: Applying

    /// What a Design change does to the package.
    public struct Change: Sendable {
        public var themeName: String? = nil
        public var colors: WordColorSet? = nil
        public var fonts: WordFontSet? = nil
        public var effects: WordEffectSet? = nil
        public var spacing: WordParagraphSpacing? = nil
        public init(themeName: String? = nil, colors: WordColorSet? = nil, fonts: WordFontSet? = nil, effects: WordEffectSet? = nil,
                    spacing: WordParagraphSpacing? = nil) {
            self.themeName = themeName; self.colors = colors; self.fonts = fonts; self.effects = effects; self.spacing = spacing
        }
        public static func theme(_ t: WordThemePreset) -> Change { Change(themeName: t.name, colors: t.colors, fonts: t.fonts, effects: t.effects) }
    }

    /// `doc` with `change` made, as Word saves it. Throws when the document cannot be written or read back.
    public static func applying(_ change: Change, to doc: RichDocument, page: PageSetup) throws -> RichDocument {
        var source = doc
        let hadTheme = themeKey(doc) != nil
        let key = themeKey(doc) ?? themePath
        var themeChanged = false
        if change.colors != nil || change.fonts != nil || change.effects != nil || change.themeName != nil {
            var base = themeXML(doc)
            // A document made here draws its headings in its body face: the theme it is linked to says so.
            if !hadTheme { base = theme(base, name: nil, colors: nil, fonts: WordFontSet(name: "Office", major: "Calibri", minor: "Calibri"), effects: nil) }
            source.keptParts[key] = Data(theme(base, name: change.themeName, colors: change.colors, fonts: change.fonts, effects: change.effects).utf8)
            themeChanged = true
        }
        let data = try DocxFormat.write(source, pageSetup: page)
        var entries = try Zip.read(data)
        let palette = DocxFormat._themePalette(entries)
        let oldPalette = DocxFormat._themePalette([ZipEntry(name: themePath, data: Data(themeXML(doc).utf8))])
        var oldSpacing = WordParagraphSpacing.normal
        for i in entries.indices where entries[i].name.hasPrefix("word/") && entries[i].name.hasSuffix(".xml") && !entries[i].name.hasPrefix("word/theme/") {
            var xml = String(decoding: entries[i].data, as: UTF8.self)
            let original = xml
            if entries[i].name == "word/styles.xml" {
                oldSpacing = spacing(inStyles: xml)
                if themeChanged, !hadTheme { xml = linkStyles(xml, palette: oldPalette) }
                if let sp = change.spacing { xml = respace(styles: xml, to: sp) }
            }
            if themeChanged { xml = recolor(xml, palette: palette) }
            if xml != original { entries[i] = ZipEntry(name: entries[i].name, data: Data(xml.utf8)) }
        }
        if change.spacing != nil, !doc.readFromFile {
            for i in entries.indices where entries[i].name == "word/document.xml" {
                entries[i] = ZipEntry(name: entries[i].name, data: Data(unbake(String(decoding: entries[i].data, as: UTF8.self), old: oldSpacing).utf8))
            }
        }
        // The round trip is a save, and a save gives a document without properties its core and extended
        // parts (created now). A design change is not a save: keep the document's own properties, so a new
        // document made from a saved default has none until it is saved, as in Word.
        var out = try DocxFormat.read(Zip.write(entries)).document
        PropertyParts(doc).put(into: &out)
        return out
    }
}
