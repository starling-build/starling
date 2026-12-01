// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// RichLayout, part "SpanCache": a paragraph's styled spans, kept from one `_span` call to the next.
//
// A table cell's paragraph is styled at least twice: once at 100,000 px for the column's narrowest width
// (`_minContent`), then at the cell's own width for its lines; any paragraph may be styled again with the same arguments. Most paragraphs never look at the width, or only
// ask whether it is past some value, and so come out the same both times. The span code sees the width as a
// `_SpanWidth`, which writes down every question asked of it; a kept result is used again only for a width that
// answers every one of them the same way, and only while the paragraph, its arguments and the layout state the
// span code reads for it are unchanged. Anything else the width is used for (arithmetic kept as a number, a
// painter laid out at it) pins the result to that one width.

import Flutter
import FlutterSwiftBridge
import Foundation

/// One question asked of the width: is `((width + offset) * m1) * m2` `op` `value` (op 4: do `n` ems of `value` fit,
/// `Int(width / value) >= n`), and what it answered.
struct _SpanWidthCheck: Hashable {
    let offset: Double
    var m1 = 1.0
    var m2 = 1.0
    let op: UInt8   // 0 <, 1 <=, 2 >, 3 >=, 4 fits
    let value: Double
    var n = 0
    let answer: Bool

    static func ask(_ a: Double, _ op: UInt8, _ b: Double, _ n: Int = 0) -> Bool {
        switch op {
        case 0: return a < b
        case 1: return a <= b
        case 2: return a > b
        case 3: return a >= b
        default: return Int(a / b) >= n
        }
    }
}

/// What a styling has asked of its width so far.
final class _SpanWidthLog {
    var checks = Set<_SpanWidthCheck>()
    var pinned = false
    /// Parts of the styling worked out from the width (`_SpanWidth.derived`): each says whether it comes out the same at
    /// another width. Each takes the document it is asked in rather than keeping the one it was worked out in: a kept
    /// document shares the controller's paragraph list, and the next edit would copy all of it (W-PERF-19). The two are
    /// the same wherever an entry is used (`_spanCacheAdopt`).
    var derived: [(Double, RichDocument) -> Bool] = []
}

/// The width a paragraph is styled at, as the span code sees it (see the file's note). Comparing it with a number
/// is written down; `pinned` gives the number itself and ties the result to it.
struct _SpanWidth {
    let width: Double
    let offset: Double
    let m1: Double
    let m2: Double
    let log: _SpanWidthLog?

    init(_ width: Double, _ log: _SpanWidthLog? = nil) { self.width = width; self.offset = 0; self.m1 = 1; self.m2 = 1; self.log = log }
    init(width: Double, offset: Double, m1: Double = 1, m2: Double = 1, log: _SpanWidthLog?) {
        self.width = width; self.offset = offset; self.m1 = m1; self.m2 = m2; self.log = log
    }

    @inline(__always) var value: Double { _SpanWidth.value(width, offset, m1, m2) }
    @inline(__always) static func value(_ w: Double, _ offset: Double, _ m1: Double, _ m2: Double) -> Double {
        let v = offset == 0 ? w : w + offset
        return m1 == 1 && m2 == 1 ? v : v * m1 * m2
    }

    /// `points * a * b`, as `RichLayout._px` multiplies (points to pixels).
    func scaled(_ a: Double, _ b: Double) -> _SpanWidth {
        if m1 != 1 || m2 != 1 { return _SpanWidth(pinned * a * b) }
        return _SpanWidth(width: width, offset: offset, m1: a, m2: b, log: log)
    }

    /// The width as a plain number: the result now holds for this width only.
    var pinned: Double {
        log?.pinned = true
        return value
    }

    @inline(__always) func ask(_ op: UInt8, _ b: Double) -> Bool {
        let answer = _SpanWidthCheck.ask(value, op, b)
        if let log, !log.pinned { log.checks.insert(_SpanWidthCheck(offset: offset, m1: m1, m2: m2, op: op, value: b, answer: answer)) }
        return answer
    }

    /// Whether `n` ems of `em` fit the width whole (`Int(width / em) >= n`).
    func holds(_ n: Int, per em: Double) -> Bool {
        let answer = _SpanWidthCheck.ask(value, 4, em, n)
        if let log, !log.pinned { log.checks.insert(_SpanWidthCheck(offset: offset, m1: m1, m2: m2, op: 4, value: em, n: n, answer: answer)) }
        return answer
    }

    /// `f` at this width. A part of the styling with no side effects that asks many things of the width (or uses it
    /// as a number) is kept by its answer instead: another width reuses the result when `f` answers the same there.
    func derived<T: Equatable>(_ document: RichDocument, _ f: @escaping (_SpanWidth, RichDocument) -> T) -> T {
        guard let log, !log.pinned, offset == 0, m1 == 1, m2 == 1 else { return f(self, document) }
        let r = f(_SpanWidth(width), document)
        log.derived.append { w, document in f(_SpanWidth(w), document) == r }
        return r
    }

    static func + (a: _SpanWidth, b: Double) -> _SpanWidth {
        // (A second offset could round apart from the first: kept exact by pinning.)
        if a.offset != 0 || a.m1 != 1 || a.m2 != 1 { return _SpanWidth(a.pinned + b) }
        return _SpanWidth(width: a.width, offset: b, log: a.log)
    }
    static func - (a: _SpanWidth, b: Double) -> _SpanWidth { a + (-b) }

    static func < (a: _SpanWidth, b: Double) -> Bool { a.ask(0, b) }
    static func <= (a: _SpanWidth, b: Double) -> Bool { a.ask(1, b) }
    static func > (a: _SpanWidth, b: Double) -> Bool { a.ask(2, b) }
    static func >= (a: _SpanWidth, b: Double) -> Bool { a.ask(3, b) }
    static func < (a: Double, b: _SpanWidth) -> Bool { b.ask(2, a) }
    static func <= (a: Double, b: _SpanWidth) -> Bool { b.ask(3, a) }
    static func > (a: Double, b: _SpanWidth) -> Bool { b.ask(0, a) }
    static func >= (a: Double, b: _SpanWidth) -> Bool { b.ask(1, a) }
}

/// The layout state `_spanBase` reads for paragraph `i`, beside its arguments.
struct _SpanCacheState: Equatable {
    let hyphenPoints: Set<Int>?
    let hyphenShown: Set<Int>?
    let hanChunks: Set<Int>?
    let trailCut: Int?
    let partedFirstWord: Int?
    let wwSpaceStarts: Set<Int>?
    let yuEndKern: [Int: Double]?
    let boxFirstLineShift: Double?
    let boxText: Bool
    let turnedBox: Bool
    let uprightIdeographs: Bool
    let sidewaysDigits: Bool
    let section: Int?
}

struct _SpanCacheEntry {
    let p: RichParagraph
    let lead: Double
    let adjust: [Int: Double]
    let held: Set<Int>
    let spread: [Int: Double]
    let fitProbe: Bool
    let state: _SpanCacheState
    let width: Double
    let log: _SpanWidthLog
    let result: (TextSpan, [(image: ImageAttachment?, dimensions: PlaceholderDimensions)], [Int])
    let autoSpaces: [(Int, Double)]
    /// `_yuEndKern[i]` as the styling left it (it writes it).
    let yuEndKernAfter: [Int: Double]?

    func holds(at w: Double, in document: RichDocument) -> Bool {
        if log.pinned { return w == width }
        for c in log.checks where _SpanWidthCheck.ask(_SpanWidth.value(w, c.offset, c.m1, c.m2), c.op, c.value, c.n) != c.answer { return false }
        for d in log.derived where !d(w, document) { return false }
        return true
    }
}

extension RichLayout {
    func _px(_ points: _SpanWidth) -> _SpanWidth { points.scaled(theme.pixelsPerPoint, scale) }

    /// Whether paragraph `i`'s spans may be kept: laid out across, with no picture or box in it,
    /// whose styling writes no layout state but `_yuEndKern`.
    func _spanCacheable(_ p: RichParagraph, _ i: Int) -> Bool {
        _topLift == nil && !verticalColumn && !uprightIdeographs && p.image == nil && p.inlineImages.isEmpty
            && !RuleTrace.isOn && !_verticalBody(i) && (i >= _cells.count || _cells[i]?.vertical != true)
    }

    /// The layout is styling in `document`, not the one its kept stylings were styled in. Typing makes a new document at
    /// every key and reports it as `.changed(i)`, which keeps every other paragraph's painter; the stylings follow: those
    /// of the edited paragraphs and their neighbours (a Sinhala check reads the paragraph either side) are dropped, the
    /// rest kept, and each kept one is still used only for its own unchanged paragraph. Everything is dropped when the
    /// change log could not place the change, when anything but the paragraphs differs, or when an edited paragraph holds
    /// an Indic letter before or after (a Devanagari check reads the whole document).
    /// The edits are trusted: every paragraph change reaches the layout through `apply`, as the painters already rely on
    /// (a kept styling's own paragraph is compared again on use, but its neighbours and the document are not).
    func _spanCacheAdopt(_ document: RichDocument) {
        let indic = { (q: RichParagraph) in q.text.unicodeScalars.contains(where: { $0.value >= 0x900 && $0.value <= 0xDFF }) }
        let n = document.paragraphs.count
        var shell = document
        shell.paragraphs = []
        let flags = _spanCacheIndic?.count == n ? _spanCacheIndic : nil
        defer {
            if flags != nil { for i in _spanCacheEdits where i >= 0 && i < n { _spanCacheIndic![i] = indic(document.paragraphs[i]) } }
            else { _spanCacheIndic = document.paragraphs.map(indic) }
            _spanCacheShell = shell; _spanCacheCount = n; _spanCacheEdits = []; _spanCacheAll = false; _spanCacheSeen = _spanCacheRev
        }
        guard !_spanCache.isEmpty, !_spanCacheAll, let old = _spanCacheShell, let flags, _spanCacheCount == n
        else { _spanCache.removeAll(); _detachedMemo.removeAll(); return }
        for i in _spanCacheEdits where i < 0 || i >= n || flags[i] || indic(document.paragraphs[i]) {
            _spanCache.removeAll(); _detachedMemo.removeAll(); return
        }
        guard old == shell else { _spanCache.removeAll(); _detachedMemo.removeAll(); return }
        for i in _spanCacheEdits { for j in i - 1 ... i + 1 { _spanCache[j] = nil } }
    }

    func _spanCacheState(_ i: Int) -> _SpanCacheState {
        _SpanCacheState(hyphenPoints: _hyphenPoints[i], hyphenShown: _hyphenShown[i], hanChunks: _hanChunks[i], trailCut: _trailCut[i],
                        partedFirstWord: _partedFirstWord[i], wwSpaceStarts: _wwSpaceStarts[i], yuEndKern: _yuEndKern[i],
                        boxFirstLineShift: i < _boxFirstLineShift.count ? _boxFirstLineShift[i] : nil, boxText: _boxText,
                        turnedBox: _turnedBox, uprightIdeographs: uprightIdeographs, sidewaysDigits: sidewaysDigits,
                        section: i < _sectionOf.count ? _sectionOf[i] : nil)
    }
}

extension RichLayout {
    /// `OFFICE_SPAN_CACHE_CHECK=1`: every kept result is styled again and compared, and a difference is written to stderr
    /// (the proof that the cache changes nothing; a debug aid, native only).
    func _spanCacheCheck(_ e: _SpanCacheEntry, _ p: RichParagraph, _ i: Int, _ document: RichDocument, _ textWidth: Double) {
        #if os(Linux) || os(macOS)
        guard Self._spanCacheChecking else { return }
        var spaces: [(Int, Double)] = []
        let kern = _yuEndKern[i]
        _yuEndKern[i] = e.state.yuEndKern
        let r = _spanFresh(for: p, at: i, document, textWidth: _SpanWidth(textWidth), lead: e.lead, adjust: e.adjust, held: e.held,
                           spread: e.spread, fitProbe: e.fitProbe, autoSpaces: { spaces.append(($0, $1)) })
        var what = ""
        if !Self._sameSpan(r.0, e.result.0) { what += " spans" }
        if r.2 != e.result.2 { what += " inserts" }
        if _yuEndKern[i] != kern { what += " kern" }
        if r.1.count != e.result.1.count { what += " boxes" }
        for (a, b) in zip(r.1, e.result.1) where a.dimensions != b.dimensions || a.image != nil || b.image != nil { what += " box"; break }
        if spaces.count != e.autoSpaces.count { what += " spaces" }
        for (a, b) in zip(spaces, e.autoSpaces) where a.0 != b.0 || a.1 != b.1 { what += " space"; break }
        _yuEndKern[i] = kern
        if !what.isEmpty {
            let line = "span-cache DIFF \(RuleTrace.document) para \(i) width \(e.width) -> \(textWidth):\(what)\n"
            _ = line.withCString { write(2, $0, strlen($0)) }
        }
        #endif
    }

    static let _spanCacheChecking: Bool = {
        #if os(Linux) || os(macOS)
        return ProcessInfo.processInfo.environment["OFFICE_SPAN_CACHE_CHECK"] != nil
        #else
        return false
        #endif
    }()

    static func _sameSpan(_ a: InlineSpan, _ b: InlineSpan) -> Bool {
        guard type(of: a) == type(of: b), a.style == b.style else { return false }
        if let x = a as? TextSpan, let y = b as? TextSpan {
            guard x.text == y.text, x.locale == y.locale, x.semanticsLabel == y.semanticsLabel, x.spellOut == y.spellOut,
                  (x.children?.count ?? 0) == (y.children?.count ?? 0) else { return false }
            for (c, d) in zip(x.children ?? [], y.children ?? []) where !_sameSpan(c, d) { return false }
            return true
        }
        if let x = a as? PlaceholderSpan, let y = b as? PlaceholderSpan {
            return x.alignment == y.alignment && x.baseline == y.baseline
        }
        return false
    }
}

/// The paragraphs of a document a test of the paragraph alone holds for, kept up to date from the change log
/// (`RichLayout.apply`): a key rereads only the paragraphs it changed. Any other change (inserted, removed or every
/// paragraph), or a document of another length than the last one read, reads them all again.
struct _ParagraphIndex {
    private var hits: Set<Int>?
    private var count = -1
    private var edits: Set<Int> = []

    mutating func note(_ change: RichChange) {
        if case .changed(let i) = change { edits.insert(i) } else if case .lists = change {} else { hits = nil }
    }

    mutating func reset() { hits = nil }

    /// The paragraphs that pass `test`, in order.
    mutating func update(_ document: RichDocument, _ test: (RichParagraph) -> Bool) -> [Int] {
        let n = document.paragraphs.count
        if var h = hits, count == n {
            for i in edits where i >= 0 && i < n {
                if test(document.paragraphs[i]) { h.insert(i) } else { h.remove(i) }
            }
            hits = h
        } else {
            var h = Set<Int>()
            for i in 0 ..< n where test(document.paragraphs[i]) { h.insert(i) }
            hits = h
            count = n
        }
        edits = []
        return hits!.sorted()
    }
}
