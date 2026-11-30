// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Equations in Writer: a .docx's Office Math (`m:oMath`, and a display
// equation's `m:oMathPara`) is kept as an object, written back as the file
// had it, and drawn here through `RichLayout.objectPainter`, laid out as a
// small tree of boxes — runs, scripts, n-ary operators with their limits,
// fractions, delimiters, radicals, functions, accents, bars, limits,
// arrays and matrices; anything else is its children in a row. Without
// this an equation was gone from the page and from a save: zh-20ff844e's
// two scoring formulas, and the 50pt they stand in.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

enum WriterMath {
    /// Windows Office's math rules: Word for Windows pages, or an equation set for a slide (PowerPoint's print uses the same engine and Cambria Math).
    nonisolated(unsafe) static var slideScope = false
    /// The text colour of the slide shape an equation sits in (Word's equations are black).
    nonisolated(unsafe) static var slideInk: Color? = nil
    static var windows: Bool { RichTextTheme.wordWindowsPages || slideScope }
    /// A laid-out piece of an equation, in points: its width, how far it
    /// reaches above and below its baseline, and how to draw it with its
    /// baseline's left end at a point.
    struct Box {
        var width: Double
        var ascent: Double
        var descent: Double
        /// How far its ink reaches (nil: as far as its line extents), to size a stretched delimiter.
        var inkUp: Double? = nil
        var inkDown: Double? = nil
        /// What plain math runs at the base level of the row stand on (Cambria's 0.95 em over, 0.222 em under the baseline): Word's line holds them whole; every other part counts by its ink.
        var baseA: Double = 0
        var baseD: Double = 0
        /// The MATH italic correction (pt) of its last glyph: a superscript beside it starts that much later (slides).
        var ic: Double = 0
        /// The space an operator piece carries before its sign (a line broken before it sets the sign at the margin: slides).
        var lead: Double = 0
        var draw: (any Canvas, Offset) -> Void
        var iu: Double { inkUp ?? ascent }
        var idn: Double { inkDown ?? descent }
        static let empty = Box(width: 0, ascent: 0, descent: 0) { _, _ in }
    }

    private struct Entry {
        let box: Box
        /// What it was laid out from, to lay it out again narrower.
        var node: XNode? = nil
        var size: Double = 11
        /// Its forms broken to a width (`fit`).
        var fits: [Box] = []
        /// Set for a slide's equation: laid out again under the same rules and ink.
        var slide = false
        var ink: Color? = nil
    }

    /// An inline equation cut after each relation of its top level (Word breaks one there, and nowhere
    /// else: jpn-z22855378-6fca0f's "重心座標 X=" ends a line, its fraction begins the next). The pieces
    /// are drawn side by side as the whole was; every piece after the first carries `cont`, so a sign
    /// that opens it keeps its gaps as after a relation.
    static func splitAtRelations(_ node: XNode) -> [XNode] {
        let relations: Set<Character> = ["=", "<", ">", "≤", "≥", "≈", "≠"]
        var pieces: [[XNode]] = [[]]
        for (i, c) in node.children.enumerated() {
            guard c.name == "m:r", c.all("m:t").count == 1, let t = c.first("m:t") else { pieces[pieces.count - 1].append(c); continue }
            var cur = ""
            var parts: [String] = []
            for ch in t.text { cur.append(ch); if relations.contains(ch) { parts.append(cur); cur = "" } }
            if !cur.isEmpty { parts.append(cur) }
            func part(_ text: String) -> XNode {
                let r = XNode(name: c.name, attrs: c.attrs)
                for k in c.children {
                    if k === t { let n = XNode(name: k.name, attrs: k.attrs); n.text = text; r.children.append(n) } else { r.children.append(k) }
                }
                return r
            }
            for (k, text) in parts.enumerated() {
                pieces[pieces.count - 1].append(parts.count == 1 ? c : part(text))
                let endsRelation = text.last.map { relations.contains($0) } ?? false
                let more = k < parts.count - 1 || node.children[(i + 1)...].contains { !$0.name.hasSuffix("Pr") }
                if endsRelation, more { pieces.append([]) }
            }
        }
        guard pieces.count > 1 else { return [node] }
        return pieces.enumerated().map { k, kids in
            let n = XNode(name: node.name, attrs: node.attrs)
            if k > 0 { n.attrs["cont"] = "1" }
            n.children = kids
            return n
        }
    }

    private nonisolated(unsafe) static var entries: [String: Entry] = [:]
    private static let lock = RegistryLock()
    /// Set while a document is read: its section holds lines to a grid.
    nonisolated(unsafe) static var heldGridLines = false

    /// Lays out the equation `piece` (its markup `xml`) for the object attachment `att` at `size` points and gives `att`
    /// the extent, baseline and kind the line lays it out by: as a document is read, and as an equation is inserted.
    static func measure(_ att: inout ImageAttachment, _ piece: XNode, xml: String, size: Double) {
        var whole: (Double, Double)? = nil
        var inkWhole: (Double, Double)? = nil
        if let m = WriterMath.register(piece, for: att.id, size: size, natural: { whole = $0 }, ink: { inkWhole = $0 }) {
            if piece.name == "m:oMath", let w = whole { att.naturalExtent = MathExtent(w.0, w.1); att.mathSize = size 
                if let k = inkWhole, xml.containsSubstring("<m:f>"), !["<m:rad", "<m:nary", "<m:m>", "<m:eqArr>", "<m:limLow>", "<m:limUpp>"].contains(where: { xml.containsSubstring($0) }) { att.naturalInk = MathInk(k.0, k.1) }
                att.stackedEquation = ["<m:f>", "<m:f ", "<m:rad>", "<m:rad ", "<m:nary>", "<m:nary ", "<m:m>", "<m:eqArr>", "<m:limLow>", "<m:limUpp>"].contains { xml.containsSubstring($0) }
            }
            att.width = m.width
            att.height = m.height
            att.baseline = m.baseline
        }
    }

    /// Lays out the equation `node` (`m:oMath` or `m:oMathPara`) for the
    /// object attachment `id`, its text `size` points where its runs say
    /// none; its size and baseline (from its top), in points.
    static func register(_ node: XNode, for id: String, size: Double, natural: ((Double, Double)) -> Void = { _ in }, ink: ((Double, Double)) -> Void = { _ in }) -> (width: Double, height: Double, baseline: Double)? {
        let display = node.name == "m:oMathPara"
        var box = Layout(display: display, inlineText: !display).row(node, size: size, level: 0)
        guard box.width > 0 else { return nil }
        // (An equation in a line takes no more of it than its text would:
        // its scripts reach into the line's leading, as Word sets them —
        // zh-c2c92639's "式中：C_dm ——…" lines are one 16.65pt pitch of its
        // grid in Word's print, where the subscript's depth took ours two.
        // It is drawn whole all the same.)
        natural((box.ascent, box.descent))
        ink((box.iu, box.idn))
        // (A display fraction's line in Word's print is counted from the INK of its numerator and
        // denominator, not from the font's ascent and descent: a plain one at 10pt is 2.3 em tall,
        // where the font's extras made ours 2.6 em. lab frac2.)
        if display, WriterMath.windows, !node.descendants("m:f").isEmpty,
           ["nary"].allSatisfy({ node.descendants("m:" + $0).isEmpty }) {
            RuleTrace.hit("display-fraction-line-counts-ink")
            let scripted = ["sSup", "sSub", "sSubSup"].contains(where: { !node.descendants("m:" + $0).isEmpty })
            let pad = scripted ? 0 : size * 0.08
            box.ascent = box.iu + pad
            box.descent = max(box.idn, size * 0.17) + pad
        }
        // (A display equation ending on a manual break, `<w:br/>` in its last
        // run, is one empty line longer: Word sets that line under it, 7f0539's
        // equations stand a line apart from the text after them; 158454's
        // taller ones the same single line, not their own height again.)
        if display, node.all("m:oMath").last?.children.last(where: { $0.name == "m:r" })?.first("w:br") != nil {
            box.descent += size * 1.172   // a plain line of the equation font, as Word sets the empty one
        }
        if !display || WriterMath.slideScope {
            let s = Layout(display: false).runSize(node, size)
            if WriterMath.windows {
                // (An equation in a line is as tall as its ink and Cambria Math's leading over it, or as its plain runs at the base level
                // (Cambria's 0.95 em / 0.222 em), whichever is more: lab mathline, Word for Windows, compat 12 and 15 alike.)
                box.ascent = max(box.baseA, box.iu + s * 300 / 2048)
                box.descent = max(box.baseD, box.idn)
                natural((box.ascent, box.descent))
            } else {
                box.ascent = min(box.ascent, s * 0.85)
                box.descent = min(box.descent, s * 0.22)
            }
        }
        // (A slide display sum with its limits over and under is taller in PowerPoint's print than its ink and leading: lab eq-lab p7, 22 pt, the lines
        // of 3 sums stand 3.2, 7.6 and 4.7 pt farther apart than ours, 0.15 em more above it and 0.19 em below.)
        if display, WriterMath.slideScope, WriterMath.windows,
           node.descendants("m:nary").contains(where: { n in !["\u{222B}", "\u{222C}", "\u{222D}", "\u{222E}"].contains(n.first("m:naryPr")?.first("m:chr")?["m:val"] ?? "\u{222B}") && n.first("m:naryPr")?.first("m:limLoc")?["m:val"] != "subSup" }) {
            let s = Layout(display: false).runSize(node, size)
            box.ascent += s * 0.15
            box.descent += s * 0.19
        }
        lock.lock()
        entries[id] = Entry(box: box, node: display ? node : nil, size: size, slide: slideScope, ink: slideInk)
        lock.unlock()
        WriterCharts.installHooks()
        return (box.width, box.ascent + box.descent, box.ascent)
    }

    /// The display equation registered for `attachment` laid out again,
    /// broken over lines to `width` points, where it is wider: its size
    /// and first baseline, in points. nil where it fits, or cannot part.
    /// Word parts a display equation too wide for its line before an
    /// operator — inside the brackets of one round it all as well — and
    /// sets each line after the first an inch in (`m:wrapIndent`'s
    /// default): zh-db07d44e's cell "實績值=(…/…×1/3+…/…×1/3+…/…×1/3)×100%"
    /// is four lines in its print, the last "×100%".
    static func fit(_ attachment: ImageAttachment, width: Double) -> (width: Double, height: Double, baseline: Double)? {
        lock.lock()
        let entry = entries[attachment.id]
        lock.unlock()
        guard let entry, let node = entry.node, entry.box.width > width + 0.5 else { return nil }
        let (wasScope, wasInk) = (slideScope, slideInk)
        slideScope = entry.slide; slideInk = entry.ink
        defer { slideScope = wasScope; slideInk = wasInk }
        let layout = Layout(display: true)
        let pieces = layout.pieces(node, size: entry.size)
        guard pieces.count > 1 else { return nil }
        var indent = slideScope ? 0 : min(72, width / 2)
        var lines: [[Box]] = [[]]
        var x = 0.0
        for (k, piece) in pieces.enumerated() {
            let limit = lines.count == 1 ? width : width - indent
            if k > 0, piece.breaksBefore, !lines[lines.count - 1].isEmpty {
                // (Where what runs on to the next break would not fit.)
                var run = piece.box.width
                var j = k + 1
                while j < pieces.count, !pieces[j].breaksBefore { run += pieces[j].box.width; j += 1 }
                if x + run > limit + 0.01 { lines.append([]); x = 0 }
            }
            var box = piece.box
            if slideScope, box.lead > 0, lines[lines.count - 1].isEmpty, lines.count > 1 {
                // (PowerPoint's print of lo-tdf131553 "A / = πr²": the line broken before the sign starts with the sign itself at the margin.)
                let inner = box, cut = box.lead
                box = Box(width: inner.width - cut, ascent: inner.ascent, descent: inner.descent, inkUp: inner.inkUp, inkDown: inner.inkDown, baseA: inner.baseA, baseD: inner.baseD) { canvas, at in
                    inner.draw(canvas, Offset(at.dx - cut, at.dy))
                }
            }
            lines[lines.count - 1].append(box)
            x += box.width
        }
        guard lines.count > 1 else { return nil }
        var boxes = lines.map { layout.hbox($0) }
        // (A line after the first that fills the line is not set an inch in: Word's print of sa1 5393bae9's
        // cell "PA =MAPRA*f_F" stands both lines at the cell's left edge; ours stood the second 32 pt in.)
        if let widest = boxes.dropFirst().map({ $0.width }).max() { indent = max(0, min(indent, width - widest)) }
        // (0.3 of its size between lines: zh-db07d44e's fractions' rules
        // are 46.8pt apart at 12pt in Word's print, a line of two 15.8pt
        // YaHei rows and the rule's room under 0.3 em more.)
        // (No fraction in it, no rule's room: sa1 5393bae9's "PA / =MAPRA*f_F" lines stand 10.56 pt apart in Word's
        // print, the two lines' own heights, where 0.3 em more made ours 13.8.)
        let gap = node.descendants("m:f").isEmpty ? 0 : entry.size * 0.3
        var tops: [Double] = []
        var y = 0.0
        // (A slide equation's broken lines are counted from their ink: PowerPoint's print of lo-tdf131553 stands the second line 64.5 pt under the first at 60 pt,
        // the first's depth (0.222 em) and the second's ink height, 51.2: no leading over it.)
        if slideScope && windows {
            boxes = boxes.map { b in
                var c = b; c.ascent = b.iu; c.descent = max(b.idn, entry.size * 0.222); return c
            }
        }
        for b in boxes { tops.append(y); y += b.ascent + b.descent + gap }
        let height = y - gap
        // (A slide equation broken to its box stands its lines at the box's left edge, not centred on the widest: PowerPoint's print of lo-tdf131553.)
        let wide = slideScope ? width : (boxes.enumerated().map { ($0.offset == 0 ? 0 : indent) + $0.element.width }.max() ?? 0)
        let first = boxes[0].ascent
        let broken = Box(width: wide, ascent: first, descent: height - first) { canvas, at in
            for (k, b) in boxes.enumerated() {
                b.draw(canvas, Offset(at.dx + (k == 0 ? 0 : indent), at.dy - first + tops[k] + b.ascent))
            }
        }
        lock.lock()
        entries[attachment.id]?.fits.append(broken)
        lock.unlock()
        return (wide, height, first)
    }

    /// The equation `node` laid out on its own, its runs `size` points
    /// where they say none: for a sheet's text box, which draws it where
    /// its paragraph stands. nil for one with nothing in it.
    static func box(_ node: XNode, size: Double) -> Box? {
        let box = Layout(display: node.name == "m:oMathPara", inlineText: node.name != "m:oMathPara").row(node, size: size, level: 0)
        return box.width > 0 ? box : nil
    }

    /// Whether an equation is registered for `attachment`.
    static func has(_ attachment: ImageAttachment) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[attachment.id] != nil
    }

    /// Draws the equation registered for `attachment` into `rect`.
    static func paint(_ attachment: ImageAttachment, _ canvas: any Canvas, _ rect: Rect, _ pxPerPt: Double) -> Bool {
        lock.lock()
        let entry = entries[attachment.id]
        lock.unlock()
        guard let entry else { return false }
        // (The form laid out to this rectangle's width, where one was.)
        let wide = rect.width / max(pxPerPt, 0.0001)
        let box = entry.fits.last(where: { abs($0.width - wide) < 1.5 }) ?? entry.box
        canvas.save()
        canvas.translate(rect.left, rect.top)
        canvas.scale(pxPerPt, pxPerPt)
        box.draw(canvas, Offset(0, box.ascent))
        canvas.restore()
        return true
    }

    /// The faces an equation is set in: Cambria's stand-in, the serif
    /// Cambria Math is drawn like, then the platform's math faces for what
    /// it lacks.
    static var family: String { OfficeFonts.drawn("Cambria") }
    static let fallback = ["STIX Two Math", "DejaVu Math TeX Gyre", "Noto Sans Math"]

    /// Keeps the painters a drawing needs alive as long as the drawing.
    final class Painter {
        /// The text is laid out at this many times its size and drawn scaled back: the engine rounds a line's
        /// baseline to a whole unit when it paints (and its height when it measures), so at the equation's own
        /// size an 11pt Caladea "=" stood 0.45pt over the baseline it was given and an 8pt numerator 0.4pt under
        /// it (lab fraclab against Word's print; the body's text is laid out at the export's 15x and never showed it).
        static let scale = 16.0
        let tp: TextPainter
        let ascent: Double
        let descent: Double
        let baseline: Double
        var width: Double { tp.width / Self.scale }
        init(_ text: String, size: Double, italic: Bool, color: Color, family: String? = nil, height: Double? = nil) {
            let k = Self.scale
            tp = TextPainter(text: TextSpan(text: text, style: TextStyle(color: color, fontSize: size * k, fontStyle: italic ? .italic : .normal,
                                                                          height: height,
                                                                          fontFamily: family ?? WriterMath.family,
                                                                          fontFamilyFallback: WriterMath.fallback + RichTextTheme.glyphFallback)),
                             textDirection: .ltr)
            tp.fractionalLineHeights = true
            tp.layout(minWidth: 0, maxWidth: .infinity)
            let m = tp.computeLineMetrics().first
            baseline = m.map { $0.baseline / k } ?? size * 0.8
            // (The box is the face's own height, not the height a fallback face's glyph makes
            // of the line: Word's math boxes stand on the math font's metrics. A Greek σ in
            // Caladea's run took DejaVu's taller ascent and descent, and lo-4aa628bd's row
            // was 2pt taller than Word's, its σ 1.7pt low.)
            var fa = m.map { $0.ascent / k } ?? size * 0.8, fd = m.map { $0.descent / k } ?? size * 0.2
            // A mathematical-bold letter or digit (m:sty b/bi) is the same letter set bold: Word's print of
            // lab bold-math-lab puts its fraction, scripts and baseline exactly where the regular letters'
            // are. Its box takes the height of the plain ASCII text, not of the fallback face holding the glyph.
            func plain(_ sc: Unicode.Scalar) -> Unicode.Scalar? {
                let v = sc.value
                switch v {
                case 0x1D400 ... 0x1D433: let o = v - 0x1D400; return Unicode.Scalar(o < 26 ? 0x41 + o : 0x61 + o - 26)
                case 0x1D468 ... 0x1D49B: let o = v - 0x1D468; return Unicode.Scalar(o < 26 ? 0x41 + o : 0x61 + o - 26)
                case 0x1D7CE ... 0x1D7FF: return Unicode.Scalar(0x30 + (v - 0x1D7CE) % 10)
                default: return nil
                }
            }
            let hasBoldAlnum = text.unicodeScalars.contains { plain($0) != nil }
            let onlyBoldAlnum = !text.unicodeScalars.contains { $0.value > 0x24F && plain($0) == nil }
            if hasBoldAlnum || text.unicodeScalars.contains(where: { $0.value > 0x24F }) {
                var u = String.UnicodeScalarView()
                for sc in text.unicodeScalars { u.append(plain(sc) ?? (sc.value > 0x24F ? "x" : sc)) }
                let ref = TextPainter(text: TextSpan(text: String(u), style: TextStyle(color: color, fontSize: size, fontStyle: italic ? .italic : .normal,
                                                                                 height: height, fontFamily: family ?? WriterMath.family,
                                                                                 fontFamilyFallback: WriterMath.fallback + RichTextTheme.glyphFallback)),
                                      textDirection: .ltr)
                ref.layout(minWidth: 0, maxWidth: .infinity)
                if let r = ref.computeLineMetrics().first {
                    if onlyBoldAlnum && hasBoldAlnum { fa = r.ascent; fd = r.descent } else { fa = min(fa, r.ascent); fd = min(fd, r.descent) }
                }
            }
            ascent = fa
            descent = fd
        }
        /// Draws the text with its line's top-left at `at`.
        func paint(_ canvas: Canvas, _ at: Offset) {
            canvas.save()
            canvas.translate(at.dx, at.dy)
            canvas.scale(1 / Self.scale, 1 / Self.scale)
            tp.paint(canvas, .zero)
            canvas.restore()
        }
    }

    private final class LeadRuns { var ids = Set<ObjectIdentifier>() }
    private struct Layout {
        let leadRuns = LeadRuns()
        let display: Bool
        /// Set in a line of text (not a display equation): where Word's print sets fractions and scripts its own way.
        var inlineText = false
        /// The document holds its lines to a grid (docGrid type lines): its equations keep the font-line depth (158454's grid-held lines sit as Word's print has them with it).
        let heldGrid = WriterMath.heldGridLines
        let ink = WriterMath.slideScope ? (WriterMath.slideInk ?? Color(0xFF000000)) : Color(0xFF000000)

        /// The size at a script level: 0.73 of the one above, to half.
        func scriptSize(_ size: Double, _ level: Int) -> Double {
            // (Word's print of a 12pt equation: a fraction's parts 8.5pt, a script in them 7.0 — half points.)
            // (A slide's equation: PowerPoint's print sets a first-level script at 0.73 of its size and a second at 0.6, unrounded: 18 pt gives 13.2 and 10.8, 20 gives 14.6, 24 gives 17.5 in the prints of 9fdd4dd8, b935eceab, ef0041dd.)
            if WriterMath.slideScope, level >= 1 { return level == 1 ? size * 0.73 : size * 0.6 }
            if WriterMath.windows, level >= 1 {
                // Word's prints: 10pt -> 7.0, 11 -> 8.0, 12 -> 8.5 (first level rounds UP to the half point); second level 0.6, nearest.
                if level == 1 { return (size * 0.7 * 2 - 1e-9).rounded(.up) / 2 }
                return (size * 0.6 * 2).rounded() / 2
            }
            return max(size * 0.5, size * pow(0.73, Double(min(level, 2))))
        }

        /// A string set as one piece, its baseline at the box's.
        /// (Not clamped to Cambria Math's 0.95 em / 0.22 em: that made xb fra-g255-612f49, xd 0810551f and zh-db07d44e
        /// lower and gained nothing; was tried for jpn-z22855378-6fca0f p8's equation is 20.5 over / 10.7 under
        /// at 12pt in Word's print, 25.3 / 14.0 in ours.)
        func cam(_ v: Double, _ size: Double, _ em: Double) -> Double {
            v
        }

        /// How far below its baseline a run's ink reaches, in em: none for the digits and the letters
        /// that stand on the baseline (not g j p q y, nor brackets and other signs that hang).
        /// (Word's math zone prints a typed apostrophe as the prime U+2032 and * as the asterisk operator U+2217,
        /// except in a normal-text run: 6fca0f p6 ρ(x,x′)=ψ(x)ψ∗(x′) in Word's print.)
        static func mathChars(_ s: String, literal: Bool) -> String {
            guard WriterMath.windows, !literal, s.contains(where: { $0 == "'" || $0 == "*" }) else { return s }
            return String(s.map { $0 == "'" ? "\u{2032}" : $0 == "*" ? "\u{2217}" : $0 })
        }
        static func inkDepth(of s: String) -> Double {
            for u in s.unicodeScalars {
                switch u.value {
                case 0x20, 0xA0, 0x30 ... 0x39, 0x41 ... 0x5A, 0x2B, 0x2D, 0x3D, 0x2212: continue
                case 0x61 ... 0x7A: if "gjpqy".unicodeScalars.contains(u) { return 0.2 }
                case 0x1D44E ... 0x1D467: let k = u.value - 0x1D44E; if [6, 9, 15, 16, 24].contains(k) { return 0.2 }
                case 0x1D434 ... 0x1D44D, 0x210E: continue
                default: return 0.2
                }
            }
            return 0
        }
        /// How far a string's ink reaches over and under its baseline: Cambria Math's glyph boxes (script-style variants at a script level), where Word's print measured them; a flat 0.7 em and the depth guess for what the table lacks.
        func glyphInk(_ s: String, _ size: Double, _ script: Bool) -> (Double, Double) {
            guard WriterMath.windows else { return (size * 0.7, size * Layout.inkDepth(of: s)) }
            var up = 0.0, down = 0.0
            for u in s.unicodeScalars {
                guard let g = OfficeFonts.cambriaMathInk[u.value] else { return (size * 0.7, size * Layout.inkDepth(of: s)) }
                up = max(up, Double(script ? g.3 : g.1)); down = max(down, Double(-(script ? g.2 : g.0)))
            }
            return (size * up, size * down)
        }
        func text(_ s: String, size: Double, italic: Bool, family: RichResolvedFace? = nil, script: Bool = false) -> Box {
            guard !s.isEmpty else { return .empty }
            // Word's formula letters are the mathematical italic ones (U+1D44E on): OMML letters
            // default to math italic, and its print has those code points, not slanted plain letters.
            var s = s, italic = italic
            if italic, WriterMath.windows, s.unicodeScalars.allSatisfy({ $0.isASCII }) {
                s = String(String.UnicodeScalarView(s.unicodeScalars.map { u -> Unicode.Scalar in
                    switch u.value {
                    case 0x41 ... 0x5A: return Unicode.Scalar(0x1D434 + u.value - 0x41)!
                    case 0x68: return Unicode.Scalar(0x210E)!
                    case 0x61 ... 0x7A: return Unicode.Scalar(0x1D44E + u.value - 0x61)!
                    default: return u
                    }
                }))
                italic = false
            }
            // (A slide's math text: each glyph at Cambria Math's own advance, the script-style variant's at a script level —
            // PowerPoint's print of 9fdd4dd8 p21 sets a 13.2 pt subscript 12% wider than the base glyphs — and the last glyph's italic correction kept for a superscript.)
            if WriterMath.slideScope, !s.isEmpty {
                let tab = OfficeFonts.cambriaMathScript
                if s.unicodeScalars.allSatisfy({ tab[$0.value] != nil }) {
                    let ps = s.unicodeScalars.map { Painter(String($0), size: size, italic: italic, color: ink, family: family?.family, height: family?.naturalHeight) }
                    let us = Array(s.unicodeScalars)
                    var xs: [Double] = [], x = 0.0
                    for u in s.unicodeScalars { xs.append(x); let g = tab[u.value]!; x += Double(script ? g.1 : g.0) * size }
                    let lg = tab[s.unicodeScalars.last!.value]!
                    var box = Box(width: x, ascent: cam(ps.map(\.ascent).max() ?? 0, size, 0.95), descent: cam(ps.map(\.descent).max() ?? 0, size, 0.22), inkUp: glyphInk(s, size, script).0, inkDown: glyphInk(s, size, script).1, baseA: size * 0.95, baseD: size * 0.222) { canvas, at in
                        for (i, q) in ps.enumerated() {
                            // (A sign or symbol stands centred in Cambria Math's advance, as the fallback face's is narrower.)
                            let u = us[i]
                            let adv = Double(script ? tab[u.value]!.1 : tab[u.value]!.0) * size
                            let off = u.properties.isAlphabetic || u.properties.numericType != nil || u.value == 0x2C ? 0 : (adv - q.width) / 2
                            q.paint(canvas, Offset(at.dx + xs[i] + off, at.dy - q.baseline))
                        }
                    }
                    box.ic = Double(script ? lg.3 : lg.2) * size
                    return box
                }
            }
            // Each math-alphanumeric letter stands at Cambria Math's advance, not the fallback face's own
            // (the bold ones too: Word's bold-italic ψ(x) is 10.9pt, DejaVu's 14).
            if WriterMath.windows, !italic, s.unicodeScalars.allSatisfy({ !$0.isASCII && $0.value >= 0x1D400 }) {
                let adv = OfficeFonts.cambriaMathAdvances
                let glyphs = s.unicodeScalars.map { String($0) }
                if s.unicodeScalars.allSatisfy({ adv[$0.value] != nil }) {
                    let ps = glyphs.map { Painter($0, size: size, italic: false, color: ink, family: family?.family, height: family?.naturalHeight) }
                    var xs: [Double] = [], x = 0.0
                    for u in s.unicodeScalars { xs.append(x); x += adv[u.value]! * size }
                    let total = x
                    return Box(width: total, ascent: cam(ps.map(\.ascent).max() ?? 0, size, 0.95), descent: cam(ps.map(\.descent).max() ?? 0, size, 0.22), inkUp: glyphInk(s, size, script).0, inkDown: glyphInk(s, size, script).1, baseA: size * 0.95, baseD: size * 0.222) { canvas, at in
                        for (i, q) in ps.enumerated() { q.paint(canvas, Offset(at.dx + xs[i], at.dy - q.baseline)) }
                    }
                }
            }
            let p = Painter(s, size: size, italic: italic, color: ink, family: family?.family, height: family?.naturalHeight)
            return Box(width: p.width, ascent: cam(p.ascent, size, 0.95), descent: cam(p.descent, size, 0.22), inkUp: glyphInk(s, size, script).0, inkDown: glyphInk(s, size, script).1, baseA: size * 0.95, baseD: size * 0.222) { canvas, at in
                p.paint(canvas, Offset(at.dx, at.dy - p.baseline))
            }
        }

        /// Boxes side by side on one baseline.
        func hbox(_ boxes: [Box]) -> Box {
            let parts = boxes.filter { $0.width > 0 || $0.ascent > 0 }
            guard !parts.isEmpty else { return .empty }
            var xs: [Double] = []
            var x = 0.0
            for b in parts { xs.append(x); x += b.width }
            var hb = Box(width: x, ascent: parts.map(\.ascent).max() ?? 0, descent: parts.map(\.descent).max() ?? 0, inkUp: parts.map(\.iu).max() ?? 0, inkDown: parts.map(\.idn).max() ?? 0, baseA: parts.map(\.baseA).max() ?? 0, baseD: parts.map(\.baseD).max() ?? 0) { canvas, at in
                for (b, dx) in zip(parts, xs) { b.draw(canvas, Offset(at.dx + dx, at.dy)) }
            }
            hb.ic = parts.last?.ic ?? 0
            return hb
        }

        /// A gap of `w` points.
        func space(_ w: Double) -> Box { Box(width: w, ascent: 0, descent: 0) { _, _ in } }

        /// A box moved up (negative: down) by `dy` points.
        func raised(_ b: Box, _ dy: Double) -> Box {
            Box(width: b.width, ascent: max(0, b.ascent + dy), descent: max(0, b.descent - dy), inkUp: max(0, b.iu + dy), inkDown: max(0, b.idn - dy)) { canvas, at in
                b.draw(canvas, Offset(at.dx, at.dy - dy))
            }
        }

        /// The face a run sets its East Asian characters in: its own
        /// `w:eastAsia` face (zh-db07d44e's equations say 標楷體, YaHei to
        /// Word on the Mac, its lines that face's height), else the math
        /// faces' fallback.
        func eastAsianFamily(_ r: XNode) -> RichResolvedFace? {
            r.first("w:rPr")?.first("w:rFonts")?["w:eastAsia"].flatMap { OfficeFonts.face($0, eastAsian: true) }
        }
        func wide(_ s: String) -> Bool { s.unicodeScalars.contains { $0.value >= 0x2E80 } }
        /// A bold run's letters and digits as Word prints them: the mathematical bold
        /// code points (m:sty "b" upright, "bi" italic; Word's print of jpn-z22855378-6fca0f
        /// page 5 shows 𝑾(𝒙), 𝐞𝐱𝐩, 𝟏, 𝝈). Only on Windows pages, where the table has them.
        func boldText(_ s: String, _ r: XNode) -> String {
            guard WriterMath.windows, let sty = r.first("m:rPr")?.first("m:sty")?["m:val"], sty == "b" || sty == "bi" else { return s }
            let it = sty == "bi"
            return String(String.UnicodeScalarView(s.unicodeScalars.map { u -> Unicode.Scalar in
                let v = u.value
                let m: UInt32
                switch v {
                case 0x41 ... 0x5A: m = (it ? 0x1D468 : 0x1D400) + v - 0x41
                case 0x61 ... 0x7A: m = (it ? 0x1D482 : 0x1D41A) + v - 0x61
                case 0x30 ... 0x39: m = 0x1D7CE + v - 0x30
                case 0x391 ... 0x3A9 where v != 0x3A2: m = (it ? 0x1D71C : 0x1D6A8) + v - 0x391
                case 0x3B1 ... 0x3C9: m = (it ? 0x1D736 : 0x1D6C2) + v - 0x3B1
                default: return u
                }
                return Unicode.Scalar(m) ?? u
            }))
        }

        /// A run's text: letters italic unless the run is plain
        /// (`m:sty p`, `m:nor`), operators spaced as Word sets them.
        // (A run that begins its row: a sign at its start has nothing on its left to stand off from —
        // Word's print of jpn-z22855378-6fca0f's exp[−(Δx+d0)²/4σ²] sets the minus against its bracket.)
        func run(_ r: XNode, size: Double, level: Int) -> Box {
            var own = scriptSize(size, level)
            if let sz = r.first("w:rPr")?.first("w:sz")?["w:val"].flatMap(Double.init), sz > 0 { own = scriptSize(sz / 2, level) }
            let plain = r.first("m:rPr")?.first("m:sty")?["m:val"] == "p" || r.first("m:rPr")?.first("m:nor") != nil
            let s = Layout.mathChars(r.all("m:t").map(\.text).joined(), literal: r.first("m:rPr")?.first("m:nor") != nil)
            var parts: [Box] = []
            var piece = ""
            var pieceItalic = false
            let ea = eastAsianFamily(r)
            func flush() {
                if !piece.isEmpty { parts.append(text(boldText(piece, r), size: own, italic: pieceItalic && boldText(piece, r) == piece, family: wide(piece) ? ea : nil, script: level >= 1)) }
                piece = ""
            }
            var firstChar = true
            let sChars = Array(s)
            for (ci, ch) in sChars.enumerated() {
                let leads = firstChar && leadRuns.ids.contains(ObjectIdentifier(r)) && inlineText && WriterMath.windows && "+−-±∓".contains(ch)
                // (A slide equation that opens with a relation, PowerPoint's print of 9fdd4dd8 "= 107,7 mca": nothing stands on its left, so the sign starts at the equation's own edge and only its right gap is kept.)
                let leadsRelation = firstChar && leadRuns.ids.contains(ObjectIdentifier(r)) && inlineText && WriterMath.slideScope && level == 0 && "=<>≤≥≈≠→←⇒∈∉⊂⊃".contains(ch)
                firstChar = false
                if "=+−-±×÷<>≤≥≈≠∓→←⇒∈∉⊂⊃∪∩".contains(ch) || (ch == "∗" && WriterMath.slideScope) {
                    flush()
                    // (A relation or a binary operator stands a fifth of
                    // an em off what is beside it, in scripts less.)
                    var gap = level == 0 ? own * 0.22 : own * 0.1
                    var glyph = text(String(ch == "-" ? "−" : ch), size: own, italic: false)
                    if WriterMath.windows && (inlineText || WriterMath.slideScope) {
                        // Cambria Math (Word's print of jpn-z22855378-6fca0f): =, + and − advance
                        // 0.75 em (the fallback face's 0.56), a relation stands 5/18 em and a binary
                        // operator 4/18 em off its neighbours, and in a script none at all.
                        let relation = "=<>≤≥≈≠→←⇒∈∉⊂⊃".contains(ch)
                        gap = level == 0 ? own * (relation ? 5.0 / 18 : 4.0 / 18) : 0
                        if "=+−-".contains(ch) {
                            let w = own * 0.75, inner = glyph
                            glyph = Box(width: w, ascent: inner.ascent, descent: inner.descent, inkUp: inner.iu, inkDown: inner.idn, baseA: inner.baseA, baseD: inner.baseD) { canvas, at in
                                inner.draw(canvas, Offset(at.dx + (w - inner.width) / 2, at.dy))
                            }
                        }
                    }
                    if !leads && !leadsRelation { parts.append(space(gap)) }
                    parts.append(glyph)
                    // (A sign leading its row, Word's exp[−(Δx+d0)²/4σ²]: ink to ink 2.0 pt of 12 to the bracket; our bracket carries 1.0 pt of side space, so 1/12 em, after it.)
                    parts.append(space(leads ? own / 12 : gap))
                    continue
                }
                // (A comma between two digits is a decimal mark and takes no space: PowerPoint's print of 9fdd4dd8 sets "107,7" solid.)
                let decimalMark = ch == "," && ci > 0 && ci + 1 < sChars.count && sChars[ci - 1].isASCII && sChars[ci - 1].isNumber && sChars[ci + 1].isASCII && sChars[ci + 1].isNumber
                if ch == ",", level == 0, inlineText, WriterMath.windows, !(decimalMark && WriterMath.slideScope) {
                    // (Word sets a thin space, 1/6 em, after a comma.)
                    flush()
                    parts.append(text(",", size: own, italic: false))
                    parts.append(space(own / 6))
                    continue
                }
                let italic = !plain && ch.isLetter && ch.unicodeScalars.allSatisfy { $0.value < 0x2E80 }
                if italic != pieceItalic { flush(); pieceItalic = italic }
                piece.append(ch)
            }
            flush()
            return hbox(parts)
        }

        /// A display equation's pieces a line may part between, each with
        /// whether a line may start with it (an operator): its top-level
        /// pieces, a run parted at its operators, and a bracket round
        /// what follows opened up — its fences pieces of their own.
        func pieces(_ node: XNode, size: Double) -> [(box: Box, breaksBefore: Bool)] {
            let math = node.name == "m:oMathPara" ? node.all("m:oMath") : [node]
            var out: [(box: Box, breaksBefore: Bool)] = []
            func add(_ n: XNode) {
                switch n.name {
                case "m:r":
                    out += runPieces(n, size: size)
                case "m:d" where n.all("m:e").count == 1:
                    let pr = n.first("m:dPr")
                    let beg = pr?.first("m:begChr")?["m:val"] ?? "("
                    let end = pr?.first("m:endChr")?["m:val"] ?? ")"
                    let s = runSize(n.first("m:e"), size, 0)
                    if !beg.isEmpty { out.append((text(beg, size: s, italic: false), false)) }
                    for c in n.first("m:e")?.children ?? [] { add(c) }
                    if !end.isEmpty { out.append((text(end, size: s, italic: false), false)) }
                default:
                    let b = element(n, size: size, level: 0)
                    if b.width > 0 || b.ascent > 0 { out.append((b, false)) }
                }
            }
            for m in math { for c in m.children { add(c) } }
            return out
        }

        /// A run's pieces: its text between operators, each operator with
        /// its spacing a piece a line may start with.
        func runPieces(_ r: XNode, size: Double) -> [(box: Box, breaksBefore: Bool)] {
            var own = scriptSize(size, 0)
            if let sz = r.first("w:rPr")?.first("w:sz")?["w:val"].flatMap(Double.init), sz > 0 { own = scriptSize(sz / 2, 0) }
            let plain = r.first("m:rPr")?.first("m:sty")?["m:val"] == "p" || r.first("m:rPr")?.first("m:nor") != nil
            let s = Layout.mathChars(r.all("m:t").map(\.text).joined(), literal: r.first("m:rPr")?.first("m:nor") != nil)
            var out: [(box: Box, breaksBefore: Bool)] = []
            var parts: [Box] = []
            var piece = ""
            var pieceItalic = false
            var opens = false
            var lead = 0.0
            let ea = eastAsianFamily(r)
            func flush() { if !piece.isEmpty { parts.append(text(boldText(piece, r), size: own, italic: pieceItalic && boldText(piece, r) == piece, family: wide(piece) ? ea : nil)) }; piece = "" }
            func close() { flush(); if !parts.isEmpty { var b = hbox(parts); if opens { b.lead = lead }; out.append((b, opens)) }; parts = []; opens = false }
            for ch in s {
                if "=+−-±×÷<>≤≥≈≠∓→←⇒∈∉⊂⊃∪∩".contains(ch) || (ch == "∗" && WriterMath.slideScope) {
                    close()
                    opens = true
                    let gap = own * 0.22
                    lead = gap
                    parts.append(space(gap))
                    parts.append(text(String(ch == "-" ? "−" : ch), size: own, italic: false))
                    parts.append(space(gap))
                    continue
                }
                let italic = !plain && ch.isLetter && ch.unicodeScalars.allSatisfy { $0.value < 0x2E80 }
                if italic != pieceItalic { flush(); pieceItalic = italic }
                piece.append(ch)
            }
            close()
            return out
        }

        /// What `node` holds, in a row: its children, as each one sets.
        func row(_ node: XNode?, size: Double, level: Int) -> Box {
            guard let node else { return .empty }
            if node.attrs["cont"] == nil, let head = node.children.first(where: { !$0.name.hasSuffix("Pr") }), head.name == "m:r" { leadRuns.ids.insert(ObjectIdentifier(head)) }
            return hbox(node.children.map { element($0, size: size, level: level) })
        }

        /// The size a run under `node` gives, else `size`, at `level`.
        func runSize(_ node: XNode?, _ size: Double, _ level: Int = 0) -> Double {
            guard let sz = node?.descendant("w:sz")?["w:val"].flatMap(Double.init), sz > 0 else { return scriptSize(size, level) }
            return scriptSize(sz / 2, level)
        }

        func element(_ n: XNode, size: Double, level: Int) -> Box {
            switch n.name {
            case "m:r":
                return run(n, size: size, level: level)
            case "w:del", "m:ctrlPr", "w:rPr", "m:rPr", "w:bookmarkStart", "w:bookmarkEnd", "w:proofErr", "m:argPr":
                return .empty
            case _ where n.name.hasSuffix("Pr"):
                return .empty
            case "m:sSub", "m:sSup", "m:sSubSup", "m:sPre":
                let base = row(n.first("m:e"), size: size, level: level)
                let sub = n.first("m:sub").map { row($0, size: size, level: level + 1) }
                let sup = n.first("m:sup").map { row($0, size: size, level: level + 1) }
                let s = runSize(n.first("m:e"), size, level)
                let scripts = stackScripts(sub: sub, sup: sup, size: s, base: base)
                return n.name == "m:sPre" ? hbox([scripts, base]) : hbox([base, scripts])
            case "m:nary":
                return nary(n, size: size, level: level)
            case "m:f":
                // (Its parts in the inline style: zh-c2c92639's ∑ over A has
                // its limits beside it in Word's print, the sign unenlarged.)
                // (Slides: a fraction in a display fraction's numerator or denominator stays a display fraction at full size: PowerPoint's print of 9fdd4dd8 p21 sets the nested 31,48/1000 at 18 pt.)
                let inner = Layout(display: WriterMath.slideScope && display, inlineText: inlineText)
                // (A skewed fraction, <m:type val="skw">, is no stack: Word's print of a969ba6c's exponent 1/3
                // sets numerator, fraction slash and denominator at the exponent's own size, the numerator 0.35 em
                // over the slash's baseline and the denominator 0.35 em under it: 6.0 pt apart at 8.5 pt.)
                if WriterMath.windows, n.first("m:fPr")?.first("m:type")?["m:val"] == "skw" {
                    let k = runSize(n.first("m:num"), size, level)
                    let sn = inner.row(n.first("m:num"), size: size, level: level)
                    let sd = inner.row(n.first("m:den"), size: size, level: level)
                    return hbox([raised(sn, k * 0.35), text("\u{2044}", size: k, italic: false), raised(sd, -k * 0.35)])
                }
                // (And in a line of text — no display equation — at script size: 20d9968b's
                // n over k stands 7.6pt in a 10.6pt line in Word's print, 0.72 of it.)
                let part = display ? level : level + 1
                let num = inner.row(n.first("m:num"), size: size, level: part)
                let den = inner.row(n.first("m:den"), size: size, level: part)
                // (Word sets a display fraction's rule and stacking at the equation's size, whatever one run
                // inside it is: jpn-z22855378-6fca0f p8's x-bar at 14pt in a 12pt fraction.)
                let s = WriterMath.windows && !inlineText ? scriptSize(size, level) : runSize(n.first("m:num"), size, level)
                if n.first("m:fPr")?.first("m:type")?["m:val"] == "lin" {
                    return hbox([num, text("/", size: s, italic: false), den])
                }
                return fraction(num, den, size: s)
            case "m:box" where WriterMath.windows:
                // (A box whose argument size is -1 sets its content one script level down: c54c0add's
                // 1/3 after D_i= stands at 7 pt beside the subscript in Word's print, not at 10 pt.)
                let e = n.first("m:e")
                let drop = e?.first("m:argPr")?.first("m:argSz")?["m:val"].flatMap(Int.init) ?? 0
                return row(e, size: size, level: max(0, level - drop))
            case "m:d":
                return delimited(n, size: size, level: level)
            case "m:rad":
                return radical(n, size: size, level: level)
            case "m:func":
                let s = runSize(n.first("m:fName"), size, level)
                return hbox([row(n.first("m:fName"), size: size, level: level), space(s * 0.17), row(n.first("m:e"), size: size, level: level)])
            case "m:acc":
                let base = row(n.first("m:e"), size: size, level: level)
                let chr = n.first("m:accPr")?.first("m:chr")?["m:val"] ?? "\u{0302}"
                let mark = text(Self.spacingAccent(chr), size: runSize(n.first("m:e"), size, level), italic: false)
                // (An accent over a letter is a mark of the letter's own line box, not a box stacked on it:
                // Word sets the bar on the letter's baseline, as one glyph with a combining mark, so the
                // equation is no taller for it. Over something taller than the line's own ascent, stacked.)
                if base.ascent <= mark.ascent + 0.01 {
                    let w = max(base.width, mark.width)
                    // The mark clears the letter's ink: its own glyph sits at a fixed height above the baseline
                    // (a macron high, a tilde low), so it is lifted by what the letter's top (x-height, or cap/ascender height) lacks.
                    let letters = (n.first("m:e")?.all("m:t").map(\.text).joined() ?? "")
                    let tall = letters.first.map { $0.isUppercase || $0.isNumber || "bdfhklt\u{3C8}\u{3C6}\u{2113}\u{3B4}\u{3B8}\u{3BB}\u{3B2}\u{3B6}\u{3BE}".contains($0) } ?? false
                    let markBottom: Double = (chr == "\u{0303}" || chr == "~") ? 0.28 : (chr == "\u{0302}" || chr == "^") ? 0.45 : 0.50
                    let gap: Double = markBottom < 0.5 ? 0.15 : 0.03
                    let lift = max(0, (tall ? 0.70 : 0.46) + gap - markBottom) * size
                    // (In Word its ink is the mark's, where it stands, or the letter's: not the mark's line box, which took the arrows of
                    // xb fra-g255-612f49 p21 1.6pt over the line Word draws. PowerPoint's line keeps the mark's whole box: ru-4402254ccc
                    // slide 2's "a⃗ и b⃗" at 22 pt and the paragraph under it stand 0.7 pt from its print with the box, 3.9 pt high with the ink.)
                    let box = WriterMath.slideScope
                    return Box(width: w, ascent: mark.ascent + lift, descent: base.descent,
                               inkUp: box ? mark.ascent + lift : max(base.iu, mark.iu + lift), inkDown: box ? base.descent : base.idn) { canvas, at in
                        base.draw(canvas, Offset(at.dx + (w - base.width) / 2, at.dy))
                        mark.draw(canvas, Offset(at.dx + (w - mark.width) / 2, at.dy - lift))
                    }
                }
                return over(base, mark, gap: 0)
            case "m:bar":
                let base = row(n.first("m:e"), size: size, level: level)
                let top = n.first("m:barPr")?.first("m:pos")?["m:val"] == "top"
                return bar(base, top: top, size: runSize(n.first("m:e"), size, level))
            case "m:limLow", "m:limUpp":
                let base = row(n.first("m:e"), size: size, level: level)
                let lim = row(n.first("m:lim"), size: size, level: level + 1)
                let gap = runSize(n.first("m:e"), size, level) * 0.05
                return n.name == "m:limLow" ? under(base, lim, gap: gap) : over(base, lim, gap: gap)
            case "m:groupChr":
                let base = row(n.first("m:e"), size: size, level: level)
                let chr = n.first("m:groupChrPr")?.first("m:chr")?["m:val"] ?? "\u{23DF}"
                let mark = text(chr, size: runSize(n.first("m:e"), size, level), italic: false)
                return n.first("m:groupChrPr")?.first("m:pos")?["m:val"] == "top" ? over(base, mark, gap: 0) : under(base, mark, gap: 0)
            case "m:eqArr":
                let s = runSize(n, size, level)
                return column(n.all("m:e").map { row($0, size: size, level: level) }, gap: s * 0.25, size: s)
            case "m:m":
                return matrix(n, size: size, level: level)
            default:
                // (A wrapper — `w:ins`, `m:e`, `m:box`, `m:oMath` — or
                // what this does not lay out: its children in a row.)
                return row(n, size: size, level: level)
            }
        }

        /// Sub- and superscripts beside a base, stacked.
        func stackScripts(sub: Box?, sup: Box?, size: Double, base: Box, fixed: (Double, Double)? = nil) -> Box {
            // (A superscript's baseline 0.38 em up, a subscript's 0.18 down,
            // a tenth more each where both stand; past a taller base than a
            // letter's, that much further. zh-c2c92639's "C" over "dm" in
            // Word's print reaches 3.9pt under the line at 10.5pt; set from
            // the scripts' own heights, ours went 6.9 down and its line
            // took a second grid pitch.)
            let both = sub != nil && sup != nil ? size * 0.1 : 0
            // (Slides, Cambria Math: PowerPoint's print of 92ee258e p6 (18 pt) lifts a lone superscript 0.30 em, and with a subscript beside it
            // 0.367 em while the subscript stays where it is alone: 6.6 pt up and 3.7 down, ours were 8.2 and 5.6.)
            let slideTight = WriterMath.slideScope && WriterMath.windows && fixed == nil
            // (A lone superscript in a DISPLAY equation stands 0.367 em too: PowerPoint's print of lo-tdf131553's "A = πr²" at 60 pt is 22.0 up, and eq-lab p7 at 22 pt 8.0.)
            let upEm = slideTight ? (sub != nil || display ? 0.367 : 0.30) : 0.38
            let up = fixed?.0 ?? max(size * upEm, base.ascent - size * 0.95 + size * upEm) + (slideTight ? 0 : both)
            let baseDepth = base.descent
            let down = fixed?.1 ?? max(size * 0.18, baseDepth - size * 0.22 + size * 0.18) + (slideTight ? 0 : both)
            var parts: [Box] = []
            // (Drawn subscript first, as Word's print sets them: its glyphs come out base,
            // subscript with its own scripts, then the superscript — lo-4aa628bd's
            // "σEx2" is one line of Word's print with the outer 2 apart.)
            // (A script reaches no higher over its own baseline than 0.85 of its size, as an
            // inline equation's line does: lo-4aa628bd's 8pt "2" over a σ is 6.8 above its
            // baseline in Word's print, 7.6 in the face's own ascent; a superscript with no subscript is not capped (lo-6e71a4d5's "A=πr2" stands where it did); the row stood 2pt
            // taller than Word's.)
            let cap = size * 0.73 * 0.85
            func capped(_ b: Box) -> Box { Box(width: b.width, ascent: min(b.ascent, cap), descent: b.descent, inkUp: min(b.iu, cap), inkDown: b.idn, draw: b.draw) }
            if let sub { parts.append(raised(capped(sub), -down)) }
            if let sup {
                let s0 = sub != nil ? capped(sup) : sup
                // (Slides: a superscript starts after the base glyph's italic correction.)
                parts.append(raised(WriterMath.slideScope && base.ic > 0 ? hbox([space(base.ic), s0]) : s0, up))
            }
            guard !parts.isEmpty else { return .empty }
            let w = parts.map(\.width).max() ?? 0
            return Box(width: w + size * 0.05, ascent: parts.map(\.ascent).max() ?? 0, descent: WriterMath.windows && !inlineText && !heldGrid ? parts.map(\.idn).max() ?? 0 : parts.map(\.descent).max() ?? 0, inkUp: parts.map(\.iu).max() ?? 0, inkDown: parts.map(\.idn).max() ?? 0) { canvas, at in
                for p in parts { p.draw(canvas, at) }
            }
        }

        /// `top` centred over `base`, `gap` points between.
        func over(_ base: Box, _ top: Box, gap: Double) -> Box {
            let w = max(base.width, top.width)
            return Box(width: w, ascent: base.ascent + gap + top.ascent + top.descent, descent: base.descent, inkUp: base.ascent + gap + top.iu + top.idn, inkDown: base.idn) { canvas, at in
                base.draw(canvas, Offset(at.dx + (w - base.width) / 2, at.dy))
                top.draw(canvas, Offset(at.dx + (w - top.width) / 2, at.dy - base.ascent - gap - top.descent))
            }
        }

        /// `low` centred under `base`.
        func under(_ base: Box, _ low: Box, gap: Double) -> Box {
            let w = max(base.width, low.width)
            return Box(width: w, ascent: base.ascent, descent: base.descent + gap + low.ascent + low.descent, inkUp: base.iu, inkDown: base.descent + gap + low.iu + low.idn) { canvas, at in
                base.draw(canvas, Offset(at.dx + (w - base.width) / 2, at.dy))
                low.draw(canvas, Offset(at.dx + (w - low.width) / 2, at.dy + base.descent + gap + low.ascent))
            }
        }

        /// Rows stacked, each centred, the stack's middle on the math axis.
        func column(_ rows: [Box], gap: Double, size: Double, byInk: Bool = true) -> Box {
            guard rows.count > 1 else { return rows.first ?? .empty }
            let w = rows.map(\.width).max() ?? 0
            if WriterMath.slideScope && WriterMath.windows && byInk {
                // (Slides: PowerPoint's print of an array of fraction rows (lab mathrows, 18 and 28 pt, the same in em) stands the first
                // row where a lone display fraction stands, and each row 2.447 em under the one above: the rows' ink and Cambria Math's StackDisplayStyleGapMin, 0.3223 em, between.)
                var base = [0.0]
                for k in 1 ..< rows.count { base.append(base[k - 1] + rows[k - 1].idn + size * 0.3223 + rows[k].iu) }
                let ascent = rows[0].ascent
                let descent = (base.last ?? 0) + rows[rows.count - 1].descent
                return Box(width: w, ascent: ascent, descent: descent, inkUp: rows[0].iu, inkDown: (base.last ?? 0) + rows[rows.count - 1].idn) { canvas, at in
                    for (k, r) in rows.enumerated() { r.draw(canvas, Offset(at.dx + (w - r.width) / 2, at.dy + base[k])) }
                }
            }
            // (A slide matrix of letters: every row a whole line of the face, Cambria's 0.95 em over and 0.222 em under, and the axis at 0.3 em.)
            let line = !byInk
            let asc = rows.map { line ? max($0.ascent, size * 0.95) : $0.ascent }
            let dsc = rows.map { line ? max($0.descent, size * 0.222) : $0.descent }
            let total = (0 ..< rows.count).reduce(0) { $0 + asc[$1] + dsc[$1] } + gap * Double(rows.count - 1)
            let ascent = total / 2 + size * (line ? 0.3 : 0.27)
            let below = max(0, total - ascent)
            return Box(width: w, ascent: ascent, descent: below,
                       inkUp: line ? ascent - asc[0] + rows[0].iu : nil,
                       inkDown: line ? below - dsc[rows.count - 1] + rows[rows.count - 1].idn : nil) { canvas, at in
                var y = at.dy - ascent
                for (k, r) in rows.enumerated() {
                    y += asc[k]
                    r.draw(canvas, Offset(at.dx + (w - r.width) / 2, y))
                    y += dsc[k] + gap
                }
            }
        }

        /// An n-ary operator (∑, ∫, ∏…) with its limits and what it acts on.
        func nary(_ n: XNode, size: Double, level: Int) -> Box {
            let pr = n.first("m:naryPr")
            let chr = pr?.first("m:chr")?["m:val"] ?? "\u{222B}"
            let integral = ["\u{222B}", "\u{222C}", "\u{222D}", "\u{222E}"].contains(chr)
            // (Inline, the limits stand beside the sign whatever it says.)
            let limits = display ? pr?.first("m:limLoc")?["m:val"] ?? (integral ? "subSup" : "undOvr") : "subSup"
            let s = runSize(n.first("m:e") ?? n, size, level)
            // (A display equation's ∑ is Cambria Math's large variant, the face's own
            // glyph at the text size: ink 1.240 em over the baseline to 0.669 under it,
            // 1.326 em advance (read from the Cambria Math subset in Word's own PDFs, as
            // the constants below: its MATH table). The stand-in's ∑ is 0.667 em tall, so
            // it is drawn 2.864 times larger, its ink on the variant's.)
            let big = display && level == 0 && chr == "\u{2211}"
            let opSize = display && level == 0 && !big ? s * 1.6 : s
            var op: Box
            if big {
                let glyph = text(chr, size: s * 2.864, italic: false)
                op = Box(width: s * 1.326, ascent: s * 1.240, descent: s * 0.669, inkUp: s * 1.240, inkDown: s * 0.669) { canvas, at in
                    glyph.draw(canvas, Offset(at.dx - s * 0.374, at.dy + s * 0.669))
                }
            } else {
                op = raised(text(chr, size: opSize, italic: false), -(opSize - s) * 0.35)
            }
            let hidden = { (name: String) in pr?.first(name).map { ["1", "on", "true"].contains($0["m:val"] ?? "1") } ?? false }
            let sub = hidden("m:subHide") ? nil : n.first("m:sub").map { row($0, size: size, level: level + 1) }
            let sup = hidden("m:supHide") ? nil : n.first("m:sup").map { row($0, size: size, level: level + 1) }
            var withLimits = op
            if limits == "undOvr" {
                // (Cambria Math: the upper limit's baseline at least 500/2048 em over the
                // sign, the lower's at least 1240/2048 under it, each at least 133/2048 em
                // clear of the sign; the limit's ink being about 0.75 of its size tall.)
                if let sup, sup.width > 0 {
                    withLimits = over(withLimits, sup, gap: big ? max(s * 0.244 - sup.descent, s * 0.065) : s * 0.08)
                }
                if let sub, sub.width > 0 {
                    withLimits = under(withLimits, sub, gap: big ? max(s * 0.605, s * 0.065 + min(sub.ascent, s * 0.55)) - sub.ascent : s * 0.08)
                }
            } else {
                // (Cambria Math, beside: the superscript's baseline 460/2048 em under the
                // sign's top, the subscript's 320/2048 em under its foot; zh-c2c92639's
                // sums at 10.6pt: 10.7 up, 8.7 down.)
                // (The inline sign: its limits' baselines 0.44 em over and 0.195 em under the equation
                // baseline, fitted to lab frac4 (compat 12, 10.5pt sum: limits about 0.40 em over and
                // 0.24 em under the text baseline, which ours' equation baseline sits 0.3pt under).
                // The earlier pair was swapped.)
                let fixed: (Double, Double)? = big ? (op.ascent - s * 0.282, op.descent + s * 0.222)
                    : chr == "\u{2211}" ? (s * 0.44, s * 0.195)
                    // (A display integral's limits, beside the sign: jpn-z22855378-6fca0f's ∬ at 14pt in
                    // Word's print has the upper limit's baseline 16.0pt over the line and the lower's
                    // 13.3pt under it, at 10pt; the stand-in's default put them 12.1 and 7.1.)
                    : display && level == 0 && integral && WriterMath.windows ? (s * 1.143, s * 0.95) : nil
                withLimits = hbox([op, stackScripts(sub: sub, sup: sup, size: s, base: op, fixed: fixed)])
            }
            return hbox([withLimits, space(s * 0.12), row(n.first("m:e"), size: size, level: level)])
        }

        /// A stacked fraction on the math axis.
        func fraction(_ num: Box, _ den: Box, size: Double) -> Box {
            // (Close about its rule: zh-c2c92639's "∑…/A", 10.5pt, stands
            // 28pt from its numerator's top to its denominator's foot in
            // Word's print.)
            let axis = size * 0.27, rule = inlineText && WriterMath.windows ? size * 133 / 2048 : max(0.4, size * 0.05), gap = size * 0.06, pad = WriterMath.slideScope ? 0 : size * 0.08
            let w = max(num.width, den.width) + 2 * pad
            // (A fraction in a line of text — no display equation: Word's print of jpn-z22855378-6fca0f's
            // exp[-(Δx+d0)²/4σ²] at 12pt has the rule 3.45pt over the baseline, the numerator's
            // baseline 7.1 over it and the denominator's 6.0 under it, so the equation is 21.5pt tall
            // and the 18pt-grid line takes two pitches.)
            let text = inlineText && WriterMath.windows
            // (Cambria Math's MATH table: the numerator's baseline 1200/2048 em over the baseline and the denominator's
            // 1030/2048 under it, the rule 133/2048 em thick with its middle 585/2048 em up. Lab fraclab, Word's print at
            // 11pt: a nested fraction's ink in the denominator stands 0.75pt (133/2048 em) under the rule, 1.03pt deeper
            // than the plain shift; at 8pt a numerator holding a sum stands 0.23 higher, its ink 1.05pt (the font's
            // display-style 260/2048 em) over the rule; and the rule is 0.72pt thick at 11pt.)
            let tGap = size * 133 / 2048, tAxis = size * 585 / 2048
            let numUp = text ? max(size * 1200 / 2048, tAxis + tGap / 2 + size * 260 / 2048 + num.idn) : 0
            let denDown = text ? max(size * 1030 / 2048, den.iu + tGap + tGap / 2 - tAxis) : 0
            // (A display fraction in Word's print, jpn-z22855378-6fca0f p8 at 12pt: the rule 3.8pt over the
            // baseline, the numerator's baseline 9.1 over it and the denominator's 8.1 under it, whatever
            // they hold; a taller numerator or denominator is pushed clear of the rule.)
            let wd = WriterMath.windows && !inlineText
            let dRule = size * 0.317
            // (Slides: a nested fraction in the denominator is cleared whole: 9fdd4dd8 p21's den baseline is 22.9 pt under the line at 18 pt.)
            let dNum = max(size * 0.758, dRule + rule / 2 + gap + (WriterMath.slideScope ? num.idn : min(num.descent, size * 0.3)))
            let dDen = max(size * 0.675, rule / 2 + gap + (WriterMath.slideScope ? den.iu : min(den.ascent, size * 0.75)) - dRule)
            let ascent = wd ? dNum + num.ascent : text ? numUp + num.ascent : axis + rule / 2 + gap + num.descent + num.ascent
            let descent = wd ? dDen + den.descent : text ? denDown + den.descent : max(0, gap + rule / 2 - axis + den.ascent + den.descent)
            let ruleUp = wd ? dRule : text ? size * 0.2875 : axis
            return Box(width: w, ascent: ascent, descent: descent, inkUp: wd ? dNum + num.iu : text ? numUp + num.iu : nil, inkDown: wd ? dDen + den.idn : text ? denDown + den.idn : nil) { canvas, at in
                let line = at.dy - ruleUp
                num.draw(canvas, Offset(at.dx + (w - num.width) / 2, wd ? at.dy - dNum : text ? at.dy - numUp : line - rule / 2 - gap - num.descent))
                den.draw(canvas, Offset(at.dx + (w - den.width) / 2, wd ? at.dy + dDen : text ? at.dy + denDown : line + rule / 2 + gap + den.ascent))
                let p = Paint()
                p.style = .stroke
                p.strokeWidth = rule
                p.color = Color(0xFF000000)
                canvas.drawLine(Offset(at.dx + pad / 2, line), Offset(at.dx + w - pad / 2, line), p)
            }
        }

        /// What `m:d` holds between its delimiters, grown to its height.
        func delimited(_ n: XNode, size: Double, level: Int) -> Box {
            let pr = n.first("m:dPr")
            let beg = pr?.first("m:begChr")?["m:val"] ?? "("
            let end = pr?.first("m:endChr")?["m:val"] ?? ")"
            let sep = pr?.first("m:sepChr")?["m:val"] ?? "|"
            let s = runSize(n.first("m:e"), size, level)
            var inner: [Box] = []
            for (k, e) in n.all("m:e").enumerated() {
                if k > 0 { inner.append(text(sep, size: s, italic: false)) }
                inner.append(row(e, size: size, level: level))
            }
            let body = hbox(inner)
            // (In a line of text Word's print leaves the brackets round a fraction at the text's size: jpn-z22855378-6fca0f's exp[…].)
            var tall = inlineText && WriterMath.windows ? s : max(s, (body.ascent + body.descent) * 0.95)
            // (Cambria Math's DelimitedSubFormulaMinHeight is 3000/2048 em: a display equation's body whose ink is shorter
            // than that keeps its brackets at the text size. xb jpn-z22855378-158454: arg(h_obs(f)h*_GR(f)) is one line in
            // Word's print, ours had stretched brackets and the superscript broke the line in two. A taller body takes
            // the next size variant of the parenthesis that is at least 0.9 of the body's ink on both sides of the axis;
            // the variant heights are the font's MATH table advanceMeasurements /2048 (lab cambria-math), jpn-z22855378-6fca0f
            // p8: 1.976 em round fractions at 14pt, 2.55 and 2.956 em at 12pt.)
            var fenceAdvance: Double? = nil
            if WriterMath.windows, !inlineText {
                let axis = s * 0.286
                let ink = 2 * max(body.iu - axis, body.idn + axis)
                if ink < 3000.0 / 2048 * s { tall = s } else {
                    let steps = [1898.0, 2475, 3379, 4047, 5223, 6053, 7613, 8881].map { $0 / 2048 }
                    let h = (steps.first { $0 * s >= 0.9 * ink } ?? steps.last!) * s
                    tall = h / 0.853
                    // (The variant's own advance, from the font's hmtx: 850, 1012 and 1175 /2048 em for the first, fourth and fifth;
                    // the others read 0 in the file we have, so they take the nearest known one.)
                    let adv = [850.0, 850, 1012, 1012, 1175, 1175, 1175, 1175]
                    let k = steps.firstIndex { $0 * s >= 0.9 * ink } ?? steps.count - 1
                    fenceAdvance = adv[k] / 2048 * s
                }
            }
            func fence(_ c: String) -> Box {
                guard !c.isEmpty else { return .empty }
                let f = text(c, size: tall, italic: false)
                // (Centred on the body, not set on its baseline.)
                let middle = WriterMath.windows && !inlineText ? s * 0.286 : (body.ascent - body.descent) / 2
                let r = raised(f, middle - (f.ascent - f.descent) / 2)
                // (A stretched bracket reserves its ink, not its whole font line: the line under a display
                // equation was 11-15 pt too tall in jpn-z22855378-6fca0f p8.)
                // (A bracket in a line sinks a little under the baseline where it is centred on the body, but Word's line counts its glyph's own
                // ink: the 10 pt lines of xd 8714e66e step 11.76 with (Re+alt) in them, 9.5 over and 2.2 under, not 3.07 under.)
                if WriterMath.windows, inlineText {
                    return Box(width: r.width, ascent: r.ascent, descent: r.descent, inkUp: r.iu, inkDown: min(r.idn, f.idn), draw: r.draw)
                }
                guard WriterMath.windows, !inlineText else { return r }
                return Box(width: fenceAdvance ?? r.width, ascent: min(r.ascent, body.ascent + s * 0.1), descent: min(r.descent, body.descent + s * 0.1), inkUp: body.iu, inkDown: body.idn, draw: r.draw)
            }
            return hbox([fence(beg), body, fence(end)])
        }

        /// A radical: the sign grown to its body, a rule over it, its
        /// degree small at the left.
        // (Windows Word, a root in a line of text: the sign's ink ends at the rule, so the line is no taller than the rule
        // over its body; a display equation's root keeps the sign's height, xs 5e2af397: lo-98ae9de23e's roots stand in 15.6pt lines of a 13.8pt text, the sign's font line gave 19.)
        func radical(_ n: XNode, size: Double, level: Int) -> Box {
            let body = row(n.first("m:e"), size: size, level: level)
            let s = runSize(n.first("m:e"), size, level)
            let hide = n.first("m:radPr")?.first("m:degHide").map { ["1", "on", "true"].contains($0["m:val"] ?? "1") } ?? false
            let degree = hide ? nil : n.first("m:deg").map { row($0, size: size, level: level + 2) }
            let height = body.ascent + body.descent + s * 0.15
            let sign = text("\u{221A}", size: max(s, height * 0.95), italic: false)
            let rule = max(0.4, s * 0.05)
            // (In a line of text the gap over the body is Cambria Math's text-style 0.05 em, not the display 0.12.)
            let top = body.ascent + s * (WriterMath.windows && inlineText ? 0.05 : 0.12)
            let lead = (degree?.width ?? 0) * 0.6
            return Box(width: lead + sign.width + body.width + s * 0.05, ascent: max(top + rule, WriterMath.windows && inlineText ? 0 : sign.ascent, (degree?.ascent ?? 0) + top * 0.5),
                       descent: max(body.descent, sign.descent),
                       // (Its ink reaches a quarter em over the body's: the bar's gap and thickness, and Cambria Math's RadicalExtraAscender over it. lab mathline C16.)
                       inkUp: WriterMath.windows && inlineText ? max(body.iu + s * 0.25, (degree?.iu ?? 0)) : nil, inkDown: WriterMath.windows && inlineText ? max(body.idn, sign.idn) : nil) { canvas, at in
                degree?.draw(canvas, Offset(at.dx, at.dy - top * 0.5))
                sign.draw(canvas, Offset(at.dx + lead, at.dy + body.descent - sign.descent))
                body.draw(canvas, Offset(at.dx + lead + sign.width, at.dy))
                let p = Paint()
                p.style = .stroke
                p.strokeWidth = rule
                p.color = Color(0xFF000000)
                canvas.drawLine(Offset(at.dx + lead + sign.width * 0.9, at.dy - top), Offset(at.dx + lead + sign.width + body.width + s * 0.05, at.dy - top), p)
            }
        }

        /// A rule over (or under) a body.
        func bar(_ body: Box, top: Bool, size: Double) -> Box {
            let rule = max(0.4, size * 0.05), gap = size * 0.08
            return Box(width: body.width, ascent: body.ascent + (top ? gap + rule : 0), descent: body.descent + (top ? 0 : gap + rule)) { canvas, at in
                body.draw(canvas, at)
                let y = top ? at.dy - body.ascent - gap : at.dy + body.descent + gap
                let p = Paint()
                p.style = .stroke
                p.strokeWidth = rule
                p.color = Color(0xFF000000)
                canvas.drawLine(Offset(at.dx, y), Offset(at.dx + body.width, y), p)
            }
        }

        /// A matrix: its rows stacked, its columns aligned at their centres.
        func matrix(_ n: XNode, size: Double, level: Int) -> Box {
            let rows = n.all("m:mr").map { $0.all("m:e").map { row($0, size: size, level: level) } }
            let cols = rows.map(\.count).max() ?? 0
            guard cols > 0 else { return .empty }
            let s = runSize(n, size, level)
            // (PowerPoint's print of a matrix of letters, lab eq-lab p7 at 22 pt: its rows are one line of the face apart (25.8 pt = 1.172 em, no gap
            // between the boxes), its columns an em apart, and the whole stands on the axis. A matrix of fractions keeps the ink stacking.)
            let slideLetters = WriterMath.slideScope && WriterMath.windows && n.descendants("m:f").isEmpty
            let gapX = slideLetters ? s : s * 0.6
            var widths = [Double](repeating: 0, count: cols)
            for r in rows { for (c, b) in r.enumerated() { widths[c] = max(widths[c], b.width) } }
            let lines = rows.map { r in
                hbox(r.enumerated().flatMap { c, b -> [Box] in
                    let pad = (widths[c] - b.width) / 2
                    return [space(pad + (c > 0 ? gapX : 0)), b, space(pad)]
                })
            }
            return column(lines, gap: slideLetters ? 0 : s * 0.2, size: s, byInk: !slideLetters)
        }

        /// The accent a combining mark stands for, set on its own.
        static func spacingAccent(_ chr: String) -> String {
            switch chr {
            case "\u{0302}": return "^"
            case "\u{0303}": return "~"
            case "\u{0304}", "\u{0305}": return "\u{00AF}"
            case "\u{0307}": return "\u{02D9}"
            case "\u{0308}": return "\u{00A8}"
            case "\u{20D7}": return "\u{2192}"
            default: return chr
            }
        }
    }
}
