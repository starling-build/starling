// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// RichLayout, part "Layout": moved out of RichLayout.swift by test/tools/split-richlayout.py (a pure move, so that
// the parts compile side by side).

import Flutter
import FlutterSwiftBridge
import Foundation

private struct _AutofitCell { var column: Int; var span: Int; var min: Double; var whole: Double; var max: Double; var picture: Bool }

extension RichLayout {

    /// Check the paragraphs paint queued, newest first, within `budget`
    /// milliseconds; true when anything was checked (a repaint is due).
    @discardableResult
    public func runSpellChecks(_ document: RichDocument, budget: Double = 8) -> Bool {
        guard let checker = spellChecker else { pendingSpellChecks = []; return false }
        if checker.version != _spellVersion { _spellCache = [:]; _spellVersion = checker.version }
        if _spellCache.count > 4096 { _spellCache = [:] }
        let start = Date()
        var checked = false
        var queue = pendingSpellChecks
        pendingSpellChecks = []
        while !queue.isEmpty {
            let i = queue.removeFirst()
            guard i < document.paragraphs.count else { continue }
            let key = _spellKey(document.paragraphs[i])
            if _spellCache[key] != nil { continue }
            _spellCache[key] = _misspellings(document.paragraphs[i], checker)
            checked = true
            if Date().timeIntervalSince(start) * 1000 > budget { break }
        }
        pendingSpellChecks = queue
        return checked
    }

    /// Whether any run of `p` states a language or Do not check (W-CH-5): such a paragraph is checked run by run.
    private func _spellByRun(_ p: RichParagraph) -> Bool { p.runs.contains { $0.style.language != nil || $0.style.noProof } }

    /// What a paragraph's spelling is cached under: its text, and where its runs' languages and Do not check fall.
    func _spellKey(_ p: RichParagraph) -> String {
        guard _spellByRun(p) else { return p.text }
        var key = p.text + "\u{0}"
        var at = 0
        for r in p.runs { key += "\(at)\(r.style.noProof ? "-" : ":" + (r.style.language ?? ""));"; at += r.length }
        return key
    }

    /// The paragraph's misspelled words: each run's text checked in its own language, none in a run marked Do not check.
    func _misspellings(_ p: RichParagraph, _ checker: RichSpellChecker) -> [Range<Int>] {
        guard _spellByRun(p) else { return checker.misspelledRanges(in: p.text) }
        var languages: [String?] = []
        var spans: [(language: String?, range: Range<Int>)] = []
        var skip: [Range<Int>] = []
        var at = 0
        for r in p.runs {
            let range = at ..< at + r.length
            at += r.length
            if r.style.noProof { skip.append(range); continue }
            if !languages.contains(r.style.language) { languages.append(r.style.language) }
            spans.append((r.style.language, range))
        }
        var out: [Range<Int>] = []
        for language in languages {
            let mine = spans.filter { $0.language == language }.map(\.range)
            for m in checker.misspelledRanges(in: p.text, language: language)
            where mine.contains(where: { $0.contains(m.lowerBound) }) && !skip.contains(where: { $0.overlaps(m) }) { out.append(m) }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The misspelled range at `pos`, if that paragraph has been checked (a field code shown by Alt+F9 is never one).
    public func misspelling(at pos: RichPosition, _ document: RichDocument) -> Range<Int>? {
        guard pos.paragraph < document.paragraphs.count,
              let ranges = _spellCache[_spellKey(document.paragraphs[pos.paragraph])] else { return nil }
        return document.paragraphs[pos.paragraph].outsideFieldCodes(ranges).first { $0.lowerBound <= pos.offset && pos.offset <= $0.upperBound }
    }

    func _paintSpelling(_ i: Int, _ g: ParagraphGeometry, _ canvas: any Canvas, _ document: RichDocument) {
        guard let checker = spellChecker else { return }
        if checker.version != _spellVersion { _spellCache = [:]; _spellVersion = checker.version }
        let para = document.paragraphs[i]
        guard !para.isImage, !para.text.isEmpty else { return }
        guard let ranges = _spellCache[_spellKey(para)] else {
            if !pendingSpellChecks.contains(i) { pendingSpellChecks.append(i) }
            return
        }
        let shown = para.outsideFieldCodes(ranges)
        guard !shown.isEmpty else { return }
        let map = _map(i)
        let paint = Paint()
        paint.style = .stroke
        paint.strokeWidth = 1
        paint.color = theme.spellingColor
        for r in shown {
            if let c = _paintCaret, c.paragraph == i, r.lowerBound <= c.offset, c.offset <= r.upperBound { continue }
            for box in g.painter.getBoxesForSelection(TextSelection(baseOffset: map.painter(r.lowerBound), extentOffset: map.painter(r.upperBound)),
                                                      boxHeightStyle: .max) {
                let y = (g.inkTop + box.bottom - 1.5).rounded() + 0.5
                let x0 = g.textLeft + box.left, x1 = g.textLeft + box.right
                let path = Path()
                path.moveTo(x0, y)
                var x = x0
                var up = true
                while x < x1 {
                    x = min(x + 2, x1)
                    path.lineTo(x, up ? y - 1.5 : y)
                    up.toggle()
                }
                canvas.drawPath(path, paint)
            }
        }
    }

    public var count: Int { _painters.count }

    func _resize(_ n: Int) {
        _painters = Array(repeating: nil, count: n)
        _imageSize = Array(repeating: nil, count: n)
        _imageShift = Array(repeating: 0, count: n)
        _imageDrop = Array(repeating: 0, count: n)
        _inline = Array(repeating: [], count: n)
        _inlineBoxes = Array(repeating: [], count: n)
        _floats = Array(repeating: nil, count: n)
        _floatImages = Array(repeating: nil, count: n)
        _cells = Array(repeating: nil, count: n)
        _rowTops = Array(repeating: 0, count: n)
        _floatReach = Array(repeating: 0, count: n)
        _tableWrapUse = [:]; _tableWrapWant = [:]; _tableWrapH0 = [:]
        _textLeft = Array(repeating: 0, count: n)
        _textWidth = Array(repeating: 0, count: n)
        _turnedFull = [:]
        _yuEndKern = [:]
        _rubyWiden = [:]
        _rubyApply = []
        _spaceBefore = Array(repeating: 0, count: n)
        _inkShift = Array(repeating: 0, count: n)
        _numberLiftShift = Array(repeating: 0, count: n)
        _lineLift = Array(repeating: [], count: n)
        _overhang = Array(repeating: 0, count: n)
        _firstLineLift = Array(repeating: 0, count: n)
        _lineOverhang = Array(repeating: [], count: n)
        _floatPush = Array(repeating: 0, count: n)
        _floatTight = Array(repeating: false, count: n)
        _leadWidth = Array(repeating: 0, count: n)
        _besideLead = Array(repeating: 0, count: n)
        _besideRightSide = Array(repeating: false, count: n)
        _boxFirstLineShift = Array(repeating: 0, count: n)
        _leaders = Array(repeating: [], count: n)
        _inserts = Array(repeating: [], count: n)
        _heights = Array(repeating: 0, count: n)
        _tops = Array(repeating: 0, count: n)
        _listLabels = Array(repeating: nil, count: n)
        _listSig = Array(repeating: ListSig(kind: nil, level: 0, id: nil), count: n)
        _wasCell = Array(repeating: false, count: n)
        _pageBreak = Array(repeating: false, count: n)
        _tablesDirty = true
        _dirty = nil
        _firstDirty = 0
        _lastDirty = Int.max
        _topsValid = false
        _listValid = false
    }

    /// A face arrived (the browser fetches script fonts on demand): everything
    /// is measured and drawn again, the text boxes, headers, footers and notes
    /// as well, whose own layouts are kept by size and would stay as they were
    /// (CJK text in a box drawn as boxes).
    public func invalidateForFonts() {
        for hf in _textBoxCache.values { hf.layout.invalidateAll() }
        for hf in _headerFooterCache.values { hf.layout.invalidateAll() }
        for hf in _noteCache.values { hf.layout.invalidateAll() }
        _textBoxCache = [:]
        _headerFooterCache = [:]
        _noteCache = [:]
        invalidateAll()
    }

    /// Every paragraph is placed and paginated again, but the painters already
    /// built (the costly part) are kept: for a second pass over the same
    /// document with a few paragraphs changed (PAGEREF numbers).
    public func invalidatePlacement() {
        _sliceLeft = nil
        _tablesDirty = true
        _dirty = nil
        _firstDirty = 0
        _lastDirty = Int.max
        _topsValid = false
        _listValid = false
        _pagesValid = false
    }

    /// The cells left to settle are set again at the next pass, with the ones set since the last placement: before
    /// a change that moves paragraph numbers, and wherever the old lines may no longer be kept.
    func _dropDeferred() {
        for i in _deferred where i < _painters.count {
            _painters[i]?.dispose()
            _painters[i] = nil
            _dirty?.append(i)
            _firstDirty = min(_firstDirty ?? i, i)
            _lastDirty = max(_lastDirty, i)
        }
        if let f = _settleFirst {
            _firstDirty = min(_firstDirty ?? f, f)
            _lastDirty = max(_lastDirty, _settleLast)
            _topsValid = false
        }
        _deferred = []
        _settleFirst = nil
        _settleLast = 0
    }

    public func invalidateAll() {
        _sliceLeft = nil
        _tableScanShifts = nil
        _deferred = []
        _settleFirst = nil
        _settleLast = 0
        _spanCacheRev &+= 1; _spanCacheAll = true; _spanCacheIndic = nil
        _mirrorParagraphs.reset(); _pageBoxParagraphs.reset()
        _cellMins.removeAll(); _cellFitMins.removeAll(); _spanCache.removeAll(); _detachedMemo.removeAll()
        for i in _painters.indices {
            _painters[i]?.dispose()
            _painters[i] = nil
        }
        _topsValid = false
        _listValid = false
        _pagesValid = false
        _dirty = nil
        _firstDirty = 0
        _lastDirty = Int.max
    }

    /// Apply the controller's change log, keeping every untouched painter.
    public func apply(_ changes: [RichChange], paragraphCount: Int) {
        _sliceLeft = nil
        // (A pass that sets paragraphs again by their pages, inside a pass: this document never leaves cells to settle.)
        if _ensureDepth > 0, !changes.isEmpty { _fixupSeen = true }
        if !_deferred.isEmpty || _settleFirst != nil, changes.contains(where: { if case .changed = $0 { return false } else { return true } }) {
            _dropDeferred()
        }
        if !changes.isEmpty { _spanCacheRev &+= 1 }
        for change in changes {
            if case .changed(let i) = change { _tableScanEdits?.insert(i) } else { _tableScanEdits = nil }
            switch change {
            case .inserted(let at, let n): _tableScanShifts?.append((at, n))
            case .removed(let at, let n): _tableScanShifts?.append((at, -n))
            case .changed(let i): if i >= 0, i < _wasCell.count, _wasCell[i] { _tableScanShifts = nil }
            default: _tableScanShifts = nil
            }
            _mirrorParagraphs.note(change)
            _pageBoxParagraphs.note(change)
            switch change {
            case .changed(let i): _spanCacheEdits.insert(i)
            case .inserted(let at, let n):
                _spanCacheAll = true
                _spanCacheEdits = Set(_spanCacheEdits.map { $0 >= at ? $0 + n : $0 }).union(at ..< at + max(n, 0))
                if let f = _spanCacheIndic, at >= 0, at <= f.count { _spanCacheIndic!.insert(contentsOf: Array(repeating: false, count: max(n, 0)), at: at) } else { _spanCacheIndic = nil }
            case .removed(let at, let n):
                _spanCacheAll = true
                _spanCacheEdits = Set(_spanCacheEdits.compactMap { $0 < at ? $0 : $0 >= at + n ? $0 - n : nil })
                if let f = _spanCacheIndic, at >= 0, at + n <= f.count { _spanCacheIndic!.removeSubrange(at ..< at + n) } else { _spanCacheIndic = nil }
            case .all: _spanCacheAll = true; _spanCacheIndic = nil
            case .lists: _spanCacheAll = true
            }
            switch change {
            case .all:
                invalidateAll()
                _resize(paragraphCount)
            case .lists:
                _listValid = false
            case .changed(let i):
                if !_deferred.isEmpty { _deferred.remove(i) }
                if i < _painters.count {
                    _painters[i]?.dispose()
                    _painters[i] = nil
                    _dirty?.append(i)
                    _firstDirty = min(_firstDirty ?? i, i)
                    _lastDirty = max(_lastDirty, i)
                    // A cell's text can change a row's height; its table's
                    // widths do not depend on it, but re-check cheaply.
                    if _wasCell[i] { _tablesDirty = true }
                    _cellMins[i] = nil; _cellFitMins[i] = nil
                }
            case .inserted(let at, let n):
                // (Paragraphs appended at the end move none: what is kept for a paragraph above stays right, which a long
                // document opened a prefix at a time depends on, or every table above is measured again at every append and
                // every paragraph set mirrored on a page is set again.)
                if at < _painters.count { _mirrored.removeAll() }
                if at < _painters.count { _cellMins.removeAll(); _cellFitMins.removeAll() }
                _spanCache.removeAll(); _detachedMemo.removeAll()
                let at = min(at, _painters.count)
                // (Keyed by paragraph: the keys past the change move with their paragraphs.)
                if !_turnedFull.isEmpty { _turnedFull = Dictionary(uniqueKeysWithValues: _turnedFull.map { ($0.key >= at ? $0.key + n : $0.key, $0.value) }) }
                _painters.insert(contentsOf: Array(repeating: nil, count: n), at: at)
                _imageSize.insert(contentsOf: Array(repeating: nil, count: n), at: at)
                _imageShift.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _imageDrop.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _inline.insert(contentsOf: Array(repeating: [], count: n), at: at)
                _inlineBoxes.insert(contentsOf: Array(repeating: [], count: n), at: at)
                _floats.insert(contentsOf: Array(repeating: nil, count: n), at: at)
                _floatImages.insert(contentsOf: Array(repeating: nil, count: n), at: at)
                _cells.insert(contentsOf: Array(repeating: nil, count: n), at: at)
                _rowTops.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _floatReach.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _textLeft.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _textWidth.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _spaceBefore.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _inkShift.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _numberLiftShift.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _lineLift.insert(contentsOf: Array(repeating: [], count: n), at: at)
                _overhang.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _firstLineLift.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _lineOverhang.insert(contentsOf: Array(repeating: [], count: n), at: at)
                _floatPush.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _floatTight.insert(contentsOf: Array(repeating: false, count: n), at: at)
                _leadWidth.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _besideLead.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _besideRightSide.insert(contentsOf: Array(repeating: false, count: n), at: at)
                _boxFirstLineShift.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _leaders.insert(contentsOf: Array(repeating: [], count: n), at: at)
                _inserts.insert(contentsOf: Array(repeating: [], count: n), at: at)
                _heights.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _tops.insert(contentsOf: Array(repeating: 0, count: n), at: at)
                _listLabels.insert(contentsOf: Array(repeating: nil, count: n), at: at)
                _listSig.insert(contentsOf: Array(repeating: ListSig(kind: nil, level: 0, id: nil), count: n), at: at)
                _wasCell.insert(contentsOf: Array(repeating: false, count: n), at: at)
                _pageBreak.insert(contentsOf: Array(repeating: false, count: n), at: at)
                _tablesDirty = true
                _listValid = false
                _dirty = nil
                _firstDirty = min(_firstDirty ?? at, at)
                _lastDirty = Int.max
                _dropAbove(at, below: at + n)
                _shiftSectionOf(at, inserted: n)
            case .removed(let at, let n):
                _mirrored.removeAll()
                _cellMins.removeAll(); _cellFitMins.removeAll(); _spanCache.removeAll(); _detachedMemo.removeAll()
                let at = min(at, _painters.count)
                let end = min(at + n, _painters.count)
                if !_turnedFull.isEmpty { _turnedFull = Dictionary(uniqueKeysWithValues: _turnedFull.compactMap { $0.key < at ? ($0.key, $0.value) : $0.key >= end ? ($0.key - (end - at), $0.value) : nil }) }
                for i in at ..< end { _painters[i]?.dispose() }
                _painters.removeSubrange(at ..< end)
                _imageSize.removeSubrange(at ..< end)
                _imageShift.removeSubrange(at ..< end)
                _imageDrop.removeSubrange(at ..< end)
                _inline.removeSubrange(at ..< end)
                _inlineBoxes.removeSubrange(at ..< end)
                _floats.removeSubrange(at ..< end)
                _floatImages.removeSubrange(at ..< end)
                _cells.removeSubrange(at ..< end)
                _rowTops.removeSubrange(at ..< end)
                _floatReach.removeSubrange(at ..< end)
                _textLeft.removeSubrange(at ..< end)
                _textWidth.removeSubrange(at ..< end)
                _spaceBefore.removeSubrange(at ..< end)
                _inkShift.removeSubrange(at ..< end)
                _numberLiftShift.removeSubrange(at ..< end)
                _lineLift.removeSubrange(at ..< end)
                _overhang.removeSubrange(at ..< end)
                _firstLineLift.removeSubrange(at ..< end)
                _lineOverhang.removeSubrange(at ..< end)
                _floatPush.removeSubrange(at ..< end)
                _floatTight.removeSubrange(at ..< end)
                _leadWidth.removeSubrange(at ..< end)
                _besideLead.removeSubrange(at ..< end)
                _besideRightSide.removeSubrange(at ..< end)
                _boxFirstLineShift.removeSubrange(at ..< end)
                _leaders.removeSubrange(at ..< end)
                _inserts.removeSubrange(at ..< end)
                _heights.removeSubrange(at ..< end)
                _tops.removeSubrange(at ..< end)
                _listLabels.removeSubrange(at ..< end)
                _listSig.removeSubrange(at ..< end)
                _wasCell.removeSubrange(at ..< end)
                _pageBreak.removeSubrange(at ..< end)
                _tablesDirty = true
                _dirty = nil
                _firstDirty = min(_firstDirty ?? at, at)
                _lastDirty = Int.max
                _listValid = false
                _dropAbove(at, below: at)
                _shiftSectionOf(at, removed: n)
            }
            _topsValid = false
            _pagesValid = false
        }
        if _painters.count != paragraphCount {
            // Defensive: the log and the document disagree — start over
            // rather than index past the end.
            invalidateAll()
            _resize(paragraphCount)
        }
    }

    // MARK: Laying out

    /// What a percent line spacing above 100% adds to a Slides cell's first line, in the row's height, less than the full
    /// (m-1) x 1.2 x size: see the notes at the row loop. Anchoring (centre, bottom) takes the block less it too (lab5:
    /// the baseline at the foot is where 100% put it, at the centre half the first line's extra lower, at the top all of it).
    func _slidesCellFirstLineTrim(_ k: Int, _ document: RichDocument) -> Double {
        var trim = 0.0
        if theme.wordRules { return 0 }
        let q = document.paragraphs[k]
        let m = q.style.lineSpacing
        // (Arabic script loses nothing of the first line's extra to the face (k = 0): cc66a30f p18's 18 pt B Nazanin rows at 150%
        // are 29.7 pt in PowerPoint's print = 1.2 x size + 0.9 x size x 0.5, and 7854f160 p13's 14 pt rows at 115% 19.3.)
        let arabic = q.text.unicodeScalars.contains { (0x0600 ... 0x06FF).contains($0.value) || (0x0750 ... 0x077F).contains($0.value)
            || (0x08A0 ... 0x08FF).contains($0.value) || (0xFB50 ... 0xFDFF).contains($0.value) || (0xFE70 ... 0xFEFF).contains($0.value) }
        if m > 1.0, q.style.lineHeightPoints == nil, !q.text.isEmpty, !q.style.cellFullFirstLine {
            let big = q.runs.max { ($0.style.fontSize ?? 0) < ($1.style.fontSize ?? 0) }
            let sz = big?.style.fontSize ?? theme.fontSize
            // (Lab tbl-lnspc2: the first line adds 0.9 x size x (m-1), less k x size. Lab tbl-rows3, 30 faces: k is
            // 0.3 less 1.2 times the share of the face's Windows line below the baseline (Arial 0.072, Calibri 0.036,
            // MS Gothic 0.13, Meiryo none), the larger share of the text's face and the end mark's.)
            let k = arabic ? 0 : max(0, 0.3 - 1.2 * (q.style.cellDescentShare ?? 0.1897))
            let add = max(0, 0.9 * sz * (m - 1) - k * sz)
            trim = _px(max(0, (m - 1) * 1.2 * sz - add))
        }
        return trim
    }

    /// Slides: how much of paragraph `i`'s last line's foot, over what a single line keeps below its baseline, does not count
    /// toward the text's height when the lines are EXACT points over single's height (PowerPoint's prints, ja 18 pt lines on
    /// 11 pt text: every table row 2.6 pt shorter than the n x 18 + margins ours made, 2 lines and 3 alike; ja 6e4294a735's 90 pt
    /// lines on 54 pt in a centred box stand 5 pt lower). It is the foot `_baselineShiftBase` models (0.072 of the size and 0.255
    /// of the spacing over single, less 0.012 of the size) less the natural depth. In pixels; 0 elsewhere.
    func _exactFootExtra(_ i: Int, _ document: RichDocument) -> Double {
        guard theme.exactLinesAsPowerPoint, !theme.wordRules, let natural = theme.singleLineHeight else { return 0 }
        let p = document.paragraphs[i]
        guard let points = p.style.lineHeightPoints, !p.style.lineHeightIsMinimum, !p.text.isEmpty, let run = p.runs.last else { return 0 }
        var size = run.style.fontSize ?? document.styles.resolve(p.style)?.char.fontSize
            ?? document.styles[RichNamedStyle.normalId]?.char.fontSize ?? theme.fontSize
        if fontScale != 1 { size = max(1, (size * fontScale).rounded()) }
        let face = run.style.eastAsiaFontFamily ?? run.style.fontFamily
        let single = (face.flatMap { theme.exactSingleLineEm?($0) } ?? natural) * size
        guard points > single else { return 0 }
        let extra = min(0.072 * size + 0.255 * (points - single), points - 0.755 * size) - 0.012 * size
        return _px(max(0, extra))
    }

    /// `_exactFootExtra` for a cell's paragraph `k` when it is the last of its column in the row (else 0).
    func _slidesCellLastLineTrim(_ k: Int, _ document: RichDocument) -> Double {
        guard let c = _cells[k], !c.vertical else { return 0 }
        if k + 1 < _cells.count, let n = _cells[k + 1], n.row == c.row, n.table == c.table, n.column == c.column { return 0 }
        return _exactFootExtra(k, document)
    }

    func _px(_ points: Double) -> Double { points * theme.pixelsPerPoint * scale }

    /// Lay out every invalidated paragraph and recompute the tops.
    static let _perf = ProcessInfo.processInfo.environment["STARLING_RICHTEXT_PERF"] != nil

    public func ensureLaidOut(_ document: RichDocument) {
        _ensureDepth += 1
        BigStack.run { self._ensureLaidOut(document) }
        _ensureDepth -= 1
        if _ensureDepth == 0 { _checkDeferred(document) }
    }

    /// How much of the document has its lines (0 to 1): an opening's progress.
    public var laidOutFraction: Double {
        _painters.isEmpty ? 0 : Double(_painters.reduce(0) { $0 + ($1 == nil ? 0 : 1) }) / Double(_painters.count)
    }

    /// A pass that may stop part-way: it lays out paragraphs until `deadline` (an uptime in nanoseconds; at least one
    /// each call, so calls make progress) and returns false when some are left for the next call, true when the
    /// layout is complete. Opening a long document this way keeps the window answering between calls (bug65649 took
    /// 15 s of paragraph layout in one piece). The finished layout is the one a single pass makes: the paragraphs
    /// are laid out in the same order, and placement and pagination run once, after the last of them.
    public func ensureLaidOut(_ document: RichDocument, until deadline: UInt64) -> Bool {
        _sliceUntil = deadline
        _sliceStopped = false
        defer { _sliceUntil = nil }
        _ensureDepth += 1
        BigStack.run { self._ensureLaidOut(document) }
        _ensureDepth -= 1
        if _ensureDepth == 0, !_sliceStopped { _checkDeferred(document) }
        return !_sliceStopped
    }

    private func _ensureLaidOut(_ document: RichDocument) {
        _shapesLeaveCell = Set(document.tableStyles.filter { $0.value.shapesLeaveCell }.map { $0.key })
        let t0 = Self._perf ? DispatchTime.now().uptimeNanoseconds : 0
        var marks: [(String, UInt64)] = []
        func mark(_ name: String) { if Self._perf { marks.append((name, DispatchTime.now().uptimeNanoseconds)) } }
        defer {
            if Self._perf, marks.count > 1 {
                var prev = t0
                var line = "richlayout:"
                for (name, t) in marks { line += " \(name)=\((t - prev) / 1000)us"; prev = t }
                FileHandle.standardError.write(Data((line + "\n").utf8))
            }
        }
        if _painters.count != document.paragraphs.count {
            invalidateAll()
            _resize(document.paragraphs.count)
        }
        _imageParagraphs = nil
        // (A pass with nothing invalidated, as every scroll frame asks for,
        // reads the same sections: 80 ms a pass in a 14,000-paragraph file.)
        // (A document still being appended to has its sections read from the whole of it: a section's properties are on
        // its last paragraph, so a prefix does not know its own page size, margins or columns until the break comes.)
        let whole = sectionDocument ?? document
        let sectionsKey = _SectionsKey(setup: pageSetup, margins: whole.marginSettingsXML,
                                       columns: whole.columnsXML, count: whole.paragraphs.count)
        // (Nor does a pass whose changed paragraphs neither carry a section break nor did: typing in body text.)
        // (Nor a slice that resumes where the last one stopped: what is left is not a change.)
        let resumed = _sliceLeft != nil && _dirty == _sliceLeft && _sectionsKey == sectionsKey
        var sectionsStale = _dirty == nil || _sectionsKey != sectionsKey
        if resumed { sectionsStale = false }
        else if !sectionsStale, let dirty = _dirty, _sectionBreaksFor == whole.paragraphs.count {
            let n = whole.paragraphs.count
            sectionsStale = dirty.contains { $0 >= n - 1 || _sectionAt.contains($0) || document.paragraphs[$0].style.sectionPage != nil }
        } else { sectionsStale = true }
        _sectionsKey = sectionsKey
        if sectionsStale {
            _sectionAt = []
            _sectionBreaks = []
            let n = whole.paragraphs.count
            for i in 0 ..< n where whole.paragraphs[i].style.sectionPage != nil {
                _sectionAt.insert(i)
                if i < n - 1, whole.paragraphs[i].cell == nil { _sectionBreaks.append(i) }
            }
            _sectionBreaksFor = n
        }
        if sectionsStale, _resolveSections(whole) {
            // A section's page changed, or which paragraphs are in it:
            // everything wraps and paginates again.
            invalidateAll()
            _resize(document.paragraphs.count)
        }
        // The paragraphs to lay out: the ones changed since the last pass,
        // or every one without a painter after a structural change.
        let toLayout: [Int]
        if let dirty = _dirty {
            toLayout = dirty.count > 1 ? Array(Set(dirty)).sorted() : dirty
        } else {
            toLayout = _painters.indices.filter { _painters[$0] == nil }
        }
        _dirty = []
        _sliceLeft = nil
        // A paragraph whose list membership or cell changed since its last
        // layout invalidates the passes that depend on the whole document.
        for i in toLayout where !resumed {
            let st = document.paragraphs[i].style
            let sig = ListSig(kind: st.list, level: st.listLevel, id: st.listId)
            if sig != _listSig[i] { _listValid = false; _listSig[i] = sig }
            let isCell = document.paragraphs[i].cell != nil
            if isCell != _wasCell[i] { _tablesDirty = true; _wasCell[i] = isCell }
            _pageBreak[i] = st.pageBreakBefore
        }
        mark("sigs")
        if !_listValid { _renumberLists(document) }
        var toLayoutNow = toLayout
        if _tablesDirty {
            _updateTables(document)
            _tablesDirty = false
            toLayoutNow = _painters.indices.filter { _painters[$0] == nil }
        }
        mark("lists+tables")
        var changed = false
        for (n, i) in toLayoutNow.enumerated() where _painters[i] == nil {
            if changed, let until = _sliceUntil, DispatchTime.now().uptimeNanoseconds >= until {
                // Out of time: the rest are left dirty for the next pass, which lays them out and places everything.
                let rest = toLayoutNow[n...].filter { _painters[$0] == nil }
                if _dirty != nil, _dirty!.isEmpty { _dirty = rest; _sliceLeft = rest }
                else if _dirty != nil { _dirty!.append(contentsOf: rest) }
                _sliceStopped = true
                return
            }
            _layoutParagraph(i, document.paragraphs[i], document)
            changed = true
        }
        mark("paragraphs")
        // Placement and pagination restart at the first changed paragraph
        // (its row's first member); everything above is as it was.
        // (_topsValid only says the tops need recomputing; the ones above
        // the first change are still right, which is what makes the
        // restart possible.)
        var from = min(_firstDirty ?? 0, max(0, _heights.count - 1))
        // Inside a table, restart at the table's first paragraph: a cell
        // spanning rows above the change decides heights below it.
        let edited = from
        while from > 0, let c = _cells[from], let d = _cells[from - 1], c.table == d.table { from -= 1 }
        let settled = _lastDirty   // paragraphs above this may have moved
        if changed || !_topsValid {
            _placeBlocks(document, from: from, settled: settled, edited: edited)
            _topsValid = true
            _pagesValid = false
        }
        mark("place")
        if pageSetup != nil && !_pagesValid { _paginate(document, from: from, settled: settled) }
        _tailShift = nil
        _firstDirty = nil
        _lastDirty = 0
        mark("paginate")
        // Indents that depend on the page: Word mirrors a paragraph's
        // indents (`w:mirrorIndents`) on pages 2, 4… and sets them as
        // written on 1, 3… where the file's compatibility settings say
        // `doNotFlipMirrorIndents` (lab `mirch1`, in zh-06c46ba9's
        // package: a first line of 28pt ends every line that much short
        // of the right margin on page 2, not on page 1); without it, the
        // other way round (zh-e27cd8bf's first lines of 30.6pt end its
        // lines short on pages 17 and 19, not 18).
        // Laid out again where a paragraph's page says otherwise than
        // last time, until nothing moves (a few passes at most).
        // The paragraphs set beside a table floating by the text: the stretch of
        // it they share is the part of it on their page (zh: LibreOffice's
        // floattable-leftover-para-portion has only the last row of its table
        // on page 2, and two lines beside it). Laid out again where the page
        // says otherwise than the last layout did.
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, !_besidePassing, _besideLead.contains(where: { $0 > 0 }) {
            _besidePassing = true
            defer { _besidePassing = false }
            for _ in 0 ..< 3 {
                var changes: [RichChange] = []
                for k in _besideLead.indices where _besideLead[k] > 0 {
                    guard !_besideUnion.contains(k), k < _pieceStart.count, _pieceStart[k] < _allPieces.count, k > 0, let table = _besideSource(k, document)?.cell.table else { continue }
                    let first = _allPieces[_pieceStart[k]]
                    let mine = _pages[first.page].filter { _cells[$0.paragraph]?.table == table && !$0.repeated }
                    guard let floor = mine.map({ $0.pageY + ($0.flowBottom - $0.flowTop) }).max(),
                          let ceiling = mine.map({ $0.pageY }).min() else { continue }
                    // (The room under it that its bottomFromText keeps is beside it too: lo-f48e444e's
                    // second paragraph has its fourth line 50pt under the table's foot, inside its
                    // 56.7pt distance, beside it in Word's print, and the fifth at the margin.)
                    let keep = _px(document.tableStyles[table]?.floatBottomGap ?? 0)
                    let band = (top: max(0, ceiling - first.pageY), bottom: max(0, floor + keep - first.pageY))
                    // (… and on the pages after it: the paragraph's piece there, level with
                    // the rest of the float.)
                    var more: [(top: Double, bottom: Double)] = []
                    let end = k + 1 < _pieceStart.count ? _pieceStart[k + 1] : _allPieces.count
                    for piece in _allPieces[(_pieceStart[k] + 1) ..< max(_pieceStart[k] + 1, min(end, _allPieces.count))] where piece.page != first.page {
                        let rows = _pages[piece.page].filter { _cells[$0.paragraph]?.table == table && !$0.repeated }
                        guard let f = rows.map({ $0.pageY + ($0.flowBottom - $0.flowTop) }).max(), let c = rows.map(\.pageY).min() else { continue }
                        more.append((top: piece.flowTop - first.flowTop + max(0, c - piece.pageY), bottom: piece.flowTop - first.flowTop + max(0, f - piece.pageY)))
                    }
                    let sameMore = (_besideMoreBands[k] ?? []).count == more.count && zip(_besideMoreBands[k] ?? [], more).allSatisfy { abs($0.top - $1.top) < 0.5 && abs($0.bottom - $1.bottom) < 0.5 }
                    if sameMore, let old = _besideBandUse[k], abs(old.top - band.top) < 0.5, abs(old.bottom - band.bottom) < 0.5 { continue }
                    if sameMore, _besideBandUse[k] == nil, let was = _besideBand(k, document), abs(was.top - band.top) < 0.5, abs(was.bottom - band.bottom) < 0.5 { continue }
                    _besideBandUse[k] = band
                    _besideMoreBands[k] = more
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // A paragraph parted around a picture, its carried lines beside a second one: laid out again with the jump.
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, !_besidePassing, !(_lineDropWant.isEmpty && _lineDrop.isEmpty) {
            _besidePassing = true
            defer { _besidePassing = false }
            for _ in 0 ..< 3 {
                var changes: [RichChange] = []
                for k in Set(_lineDropWant.keys).union(_lineDrop.keys) {
                    // (The band a paragraph's piece gets is from the piece's own start in the flow: the lines carried past the
                    // picture stand at that offset from the paragraph's top, `X`, and the paragraph's line bottoms are counted
                    // from its text, so the carried lines are tested `X` less the bottom of the line before them lower.)
                    var a = _lineDropWant[k]
                    let mine = _allPieces.filter { $0.paragraph == k }
                    if let w = a, k < _tops.count, mine.count > 1 {
                        a = (w.from, mine[1].flowTop - _tops[k])
                    } else { a = nil; _ = a }
                    let b = _lineDrop[k]
                    if let a, let b, a.from == b.from, abs(a.dy - b.dy) < 0.5 { continue }
                    if a == nil, b == nil { continue }
                    _lineDrop[k] = a
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // The text round what the page fixes: a style's frame, centred and aligned on the
        // margins (lo special_styles), or a box that wraps the text, aligned on the page or
        // its margins (lo tdf36117's centred ones). Their place does not depend on the flow.
        // The page is where the paragraph holding them stands; every line there level with
        // one is held in to the side with the room, and laid out again until the lines settle.
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, _columns == 1 || _perSection, !_stripPassing,
           !_pageBoxParagraphs.update(document, { ($0.cell == nil && Self._stripFrame($0.style)) || Self._pageBox($0, outlines: true, column: true) != nil }).isEmpty
            || (theme.wordRules && RichTextTheme.wordWindowsPages && pageSetup != nil && _columns == 1 && !_stripPassing
                && document.headerFooters.contains(where: { $0.paragraphs.contains { Self._hfBox($0) != nil } }))
            || (theme.wordRules && RichTextTheme.wordWindowsPages && pageSetup != nil && _columns == 1 && !_stripPassing
                && document.tableStyles.values.contains(where: { Self._floatTopGap($0) > 0 })) {
            _stripPassing = true
            defer { _stripPassing = false }
            for _ in 0 ..< 4 {
                var want: [Int: (indent: Double, band: (top: Double, bottom: Double), right: Bool)] = [:]
                // (What stands in the way: its page, its place from the text area's top and
                // from the page's left, its room kept clear at each side, the sides text may
                // take, and the paragraph that is itself the frame, set apart.)
                var wantPage: [Int: [(String, Double, Double)]] = [:]
                var clearBlocks: [(page: Int, top: Double, bottom: Double)] = []
                var blocks: [(page: Int, frame: Int?, top: Double, h: Double, x0: Double, w: Double, spaceL: Double, spaceR: Double, side: String?, image: ImageAttachment?)] = []
                for (f, fp) in document.paragraphs.enumerated() where fp.cell == nil && f < _pieceStart.count && _pieceStart[f] < _allPieces.count {
                    let first = _allPieces[_pieceStart[f]]
                    let setup = pageSetup(forPage: first.page)
                    if Self._stripFrame(fp.style), let frame = fp.style.frame, let fw = frame.width, let fh = frame.height,
                       frame.horizontalAnchor == "page", frame.horizontalAlign == "center" {
                        let insets = _bodyInsets(page: first.page, document)
                        let contentH = max(1, _px(setup.height) - insets.top - insets.bottom)
                        let h = _px(fh), w = _px(fw)
                        let top = frame.verticalAlign == "top" ? 0 : frame.verticalAlign == "center" ? (contentH - h) / 2 : contentH - h
                        let xml = fp.style.frameXML ?? ""
                        let space = xml.firstRange(of: "w:hSpace=\"").flatMap { r in Double(xml[r.upperBound...].prefix { $0 != "\"" }) }.map { _px($0 / 20) } ?? 0
                        blocks.append((first.page, f, top, h, (_px(setup.width) - w) / 2, w, space, space, nil, nil))
                    }
                    if _columnsOf(paragraph: f) == 1 { for box in Self._pageBoxes(fp, outlines: theme.wordRules && RichTextTheme.wordWindowsPages, column: theme.wordRules && RichTextTheme.wordWindowsPages) {
                        let float = box.float, image = box.image
                        let pageH = _px(setup.height), marginTop = _px(setup.marginTop), marginBottom = _px(setup.marginBottom)
                        let h = _px(image.height), w = _px(image.width)
                        let whole = h + _px(float.effectBottom)
                        let base = float.verticalFrom == "page" ? 0 : marginTop
                        let span = float.verticalFrom == "page" ? pageH : pageH - marginTop - marginBottom
                        let a = float.verticalAlign ?? "top"
                        let physical = first.page / _columns
                        let insetTop = physical < _pageInsetTop.count ? _pageInsetTop[physical] : marginTop
                        // (From its paragraph: the offset is from where the paragraph starts down the column.)
                        let onPage = float.verticalFrom == "paragraph" ? insetTop + first.pageY + _px(float.y)
                            : base + (a == "center" ? (span - whole) / 2 : a == "bottom" ? span - whole : 0) + (float.verticalAlign == nil ? _px(float.y) : 0)
                        // (From a side margin: its own strip of the page. Inside and outside are the left and right ones on pages that do not mirror.)
                        let side = float.horizontalFrom
                        if (side == "insideMargin" || side == "outsideMargin") && _mirrorsMargins { continue }
                        let onRight = side == "rightMargin" || side == "outsideMargin"
                        let left = side == "page" ? 0 : side == "leftMargin" || side == "insideMargin" ? 0 : onRight ? _px(setup.width - setup.marginRight) : _px(setup.marginLeft + setup.gutter)
                        let across = side == "page" ? _px(setup.width) : side == "leftMargin" || side == "insideMargin" ? _px(setup.marginLeft + setup.gutter) : onRight ? _px(setup.marginRight) : _px(setup.contentWidth)
                        let x0: Double
                        switch float.horizontalAlign {
                        case "center": x0 = left + (across - w) / 2
                        case "right": x0 = left + across - w - (theme.wordRules && float.wraps ? _px(float.effectRight) : 0)
                        case "left": x0 = left
                        default: x0 = left + _px(float.x)
                        }
                        blocks.append((first.page, nil, onPage - insetTop, whole, x0, w, _px(float.distanceLeft ?? 9), _px(float.distanceRight ?? 9), float.wrapSide, image))
                    } }
                    // (A top-and-bottom box set from the page or its margin, in the middle of the text: no line goes into its rows. Word's
                    // print of lab shape-format leaves y 257 to 341 empty beside it.)
                    if theme.wordRules, RichTextTheme.wordWindowsPages, _columnsOf(paragraph: f) == 1 {
                        for image in fp.inlineImages.inOrder + (fp.image.map { [$0] } ?? []) {
                            guard let float = image.float, float.takesRoom || float.bandsPage, !float.wraps, float.verticalAlign == nil,
                                  float.verticalFrom == "page" || float.verticalFrom == "margin" || float.verticalFrom == "paragraph", image.height > 0, float.y >= 0 else { continue }
                            let marginTop = _px(setup.marginTop)
                            let physical = first.page / _columns
                            let insetTop = physical < _pageInsetTop.count ? _pageInsetTop[physical] : marginTop
                            let onPage = float.verticalFrom == "paragraph" ? insetTop + first.pageY + _px(float.y) : (float.verticalFrom == "page" ? 0 : marginTop) + _px(float.y)
                            clearBlocks.append((first.page, onPage - insetTop - _px(float.distanceTop), onPage - insetTop + _px(image.height + float.effectBottom + float.distanceBottom)))
                        }
                    }
                }
                // (And a header's or footer's own boxes that the text goes round: Word wraps the
                // body round a sidebar picture anchored in the header — lo tdf38575's, 84pt wide
                // and the page's height, holds every line of the body in 18pt.)
                if document.headerFooters.contains(where: { $0.paragraphs.contains { Self._hfBox($0) != nil } }) {
                    for page in _pages.indices {
                        let setup = pageSetup(forPage: page)
                        let pageH = _px(setup.height), marginTop = _px(setup.marginTop), marginBottom = _px(setup.marginBottom)
                        let insetTop = page < _pageInsetTop.count ? _pageInsetTop[page] : marginTop
                        for kind in [KeptHeaderFooter.Kind.header, .footer] {
                            guard let hf = _headerFooter(kind, page: page, document, pageCount: 1) else { continue }
                            let region = kind == .header
                                ? hf.pageAnchoredTop.map { min(_px($0), _px(setup.headerDistance)) } ?? _px(setup.headerDistance)
                                : pageH - _px(setup.footerDistance) - hf.height
                            for (j, hp) in hf.document.paragraphs.enumerated() {
                                guard let box = Self._hfBox(hp) else { continue }
                                let float = box.float, image = box.image
                                let w = _px(image.width), whole = hf.layout._fittedBoxHeight(image, hf.document) + _px(float.effectBottom)
                                var onPage: Double
                                switch float.verticalFrom {
                                case "page", "margin", "topMargin":
                                    let base = float.verticalFrom == "page" ? 0 : marginTop
                                    let span = float.verticalFrom == "page" ? pageH : pageH - marginTop - marginBottom
                                    switch float.verticalAlign {
                                    case "center": onPage = base + (span - whole) / 2
                                    case "bottom": onPage = base + span - whole
                                    case "top": onPage = base
                                    default: onPage = base + _px(float.y)
                                    }
                                default:
                                    guard float.verticalAlign == nil else { continue }
                                    onPage = region + (j < hf.layout._tops.count ? hf.layout._tops[j] : 0) + _px(float.y)
                                }
                                let left = float.horizontalFrom == "page" ? 0 : _px(setup.marginLeft + setup.gutter)
                                let across = float.horizontalFrom == "page" ? _px(setup.width) : _px(setup.contentWidth)
                                let x0: Double
                                switch float.horizontalAlign {
                                case "center": x0 = left + (across - w) / 2
                                case "right": x0 = left + across - w - (theme.wordRules && float.wraps ? _px(float.effectRight) : 0)
                                case "left": x0 = left
                                default: x0 = left + _px(float.x)
                                }
                                // (A footer's box that starts at or under the text's foot wraps none of the body: a line that
                                // ends there, its 1.5-times leading under the text, is set across the page. xd d760f1e5's
                                // two wrapTight pictures at 761.3, the foot 758.9: Word's print keeps "10." on page 8,
                                // its text ending at 755; ours wrapped the line round them and took it to page 9.)
                                if theme.wordRules, RichTextTheme.wordWindowsPages, kind == .footer, onPage >= pageH - _bodyInsets(page: page, document).bottom - 0.01 {
                                    RuleTrace.hit("word-footer-box-under-the-text-foot-does-not-wrap-the-body")
                                    continue
                                }
                                // (A tight wrap's outline, not its box, holds the body's lines: pt a998fc416a's 126.75pt header picture whose polygon
                                // spans 30 to 66 percent of its height, the box's foot at 104.3, a title line at 97.7 stays whole in Word's print;
                                // ours set it beside the box in two lines and took the page 15pt low.)
                                var bandTop = onPage - insetTop, bandHeight = whole
                                if theme.wordRules, RichTextTheme.wordWindowsPages, float.wrapsTight, float.wrapPolygon.count >= 3, kind == .header,
                                   let lo = float.wrapPolygon.map({ $0.y }).min(), let hi = float.wrapPolygon.map({ $0.y }).max(), hi > lo {
                                    RuleTrace.hit("word-header-tight-wrap-holds-the-body-at-the-outline's-rows")
                                    let h = hf.layout._fittedBoxHeight(image, hf.document)
                                    bandTop += h * lo; bandHeight = h * (hi - lo)
                                }
                                blocks.append((page, nil, bandTop, bandHeight, x0, w, _px(float.distanceLeft ?? 9), _px(float.distanceRight ?? 9), float.wrapSide, nil))
                            }
                        }
                    }
                }
                for block in blocks {
                    let colLeft = _px(pageSetup(forPage: block.page).marginLeft + pageSetup(forPage: block.page).gutter)
                    for piece in _pages[block.page] where piece.paragraph != block.frame && !piece.repeated {
                        let k = piece.paragraph
                        let q = document.paragraphs[k]
                        guard q.cell == nil, q.style.frame == nil, !q.text.isEmpty, !q.style.rightToLeft, k < _heights.count, want[k] == nil, _columnsOf(paragraph: k) == 1 else { continue }
                        let rise = piece.flowBottom - piece.flowTop
                        guard piece.pageY < block.top + block.h - 0.01, piece.pageY + rise > block.top + 0.01 else { continue }
                        let column = _flowWidth(k)
                        let size = _px(q.runs.first?.style.fontSize ?? theme.fontSize)
                        let own = _px(q.style.indentLeft), rightGap = _px(q.style.indentRight)
                        var leftRoom = (block.x0 - block.spaceL - colLeft) - own
                        var rightRoom = (colLeft + column - rightGap) - (block.x0 + block.w + block.spaceR)
                        if block.side == "left" { rightRoom = 0 } else if block.side == "right" { leftRoom = 0 }
                        guard max(leftRoom, rightRoom) >= size * 2 else { continue }
                        // (A tight box with an outline is only taken up as pieces on both sides: the one-sided strip keeps its old rule.)
                        if let f = block.image?.float, f.wrapsTight, block.side != nil || min(leftRoom, rightRoom) < size * 3 { continue }
                        // (The piece's flow offsets are the flow's; the band is from the paragraph's top.)
                        let fromTop = piece.flowTop - (k < _tops.count ? _tops[k] : 0)
                        let band = (top: block.top - piece.pageY + fromTop, bottom: block.top + block.h - piece.pageY + fromTop)
                        // (A box with room for three ems on both sides, wrapping both: the lines alternate between a left and a right
                        // piece, following a tight outline, as they do for a box placed from the paragraph. Word's print of lab shape-format.)
                        if theme.wordRules, RichTextTheme.wordWindowsPages, let image = block.image, block.side == nil, let f = image.float, f.wraps, !f.takesRoom,
                           min(leftRoom, rightRoom) >= size * 3 {
                            wantPage[k, default: []].append(("\(image.id)", (block.top - piece.pageY + fromTop) / _px(1), 0))
                            RuleTrace.hit("word-page-box-with-room-both-sides-wraps-as-pieces")
                            continue
                        }
                        if rightRoom >= leftRoom {
                            want[k] = ((block.x0 + block.w + block.spaceR) - colLeft - own, band, false)
                        } else {
                            want[k] = (column - rightGap - (block.x0 - block.spaceL - colLeft), band, true)
                        }
                    }
                }
                // (A table floating by the text whose room above it, `w:topFromText`, reaches up into
                // the text before it on its page: the lines level with that room or the table wrap
                // beside it, as the text after it does, and the table keeps the place it had before
                // they did. lo-f48e444e, a 319pt table at tblpY 1 twip with 567 twips kept above it
                // and 1134 below: Word's print sets all four lines of the 21-word paragraph before it
                // beside it at 390.3, where ours had one line across the page; the table stays at
                // 121.8, where that one line leaves it; and the paragraph after it goes on under the
                // four lines, 170.2, beside it still.)
                var pins: [String: (page: Int, y: Double)] = [:]
                var firstOf: [String: Int] = [:]
                for (k, c) in _cells.enumerated() { if let c, firstOf[c.table] == nil { firstOf[c.table] = k } }
                for (t, f) in firstOf.sorted(by: { $0.value < $1.value }) {
                    guard let ts = document.tableStyles[t], case let gap = Self._floatTopGap(ts), gap > 0, ts.floatsOverText,
                          !ts.pageAnchored, ts.floatRaiseY == nil, f < _pieceStart.count, _pieceStart[f] < _allPieces.count else { continue }
                    let page = _allPieces[_pieceStart[f]].page
                    let rows = _pages[page].filter { _cells[$0.paragraph]?.table == t && !$0.repeated }
                    guard let ceiling = rows.map(\.pageY).min(),
                          let floor = rows.map({ $0.pageY + ($0.flowBottom - $0.flowTop) }).max() else { continue }
                    let top = ceiling - _px(gap), bottom = floor + _px(ts.floatBottomGap ?? 0)
                    var reached = false
                    for piece in _pages[page] where piece.paragraph < f && !piece.repeated {
                        let k = piece.paragraph
                        let q = document.paragraphs[k]
                        guard q.cell == nil, q.style.frame == nil, k < _heights.count, want[k] == nil else { continue }
                        let rise = piece.flowBottom - piece.flowTop
                        guard piece.pageY < bottom - 0.01, piece.pageY + rise > top + 0.01,
                              let side = _besideIndent(k, q, document, table: t) else { continue }
                        let fromTop = piece.flowTop - (k < _tops.count ? _tops[k] : 0)
                        want[k] = (side.indent, (top: top - piece.pageY + fromTop, bottom: bottom - piece.pageY + fromTop), side.right)
                        reached = true
                    }
                    if reached {
                        RuleTrace.hit("word-text-before-a-float-wraps-beside-it-where-its-top-distance-reaches")
                        pins[t] = _floatPin[t] ?? (page, ceiling - _px(ts.floatOffsetY ?? 0))
                    }
                }
                var changes: [RichChange] = []
                for t in Set(pins.keys).union(_floatPin.keys) {
                    if let a = pins[t], let b = _floatPin[t], a.page == b.page, abs(a.y - b.y) < 0.01 { continue }
                    if let f = firstOf[t] { changes.append(.changed(f)) }
                }
                _floatPin = pins
                // (Another page box level with the same lines: the paragraph keeps the strip's one-sided hold, as before.)
                if !wantPage.isEmpty {
                    for block in blocks where block.frame == nil || block.image == nil {
                        for piece in _pages[block.page] where !piece.repeated && wantPage[piece.paragraph] != nil {
                            guard piece.pageY < block.top + block.h - 0.01, piece.pageY + (piece.flowBottom - piece.flowTop) > block.top + 0.01 else { continue }
                            if let image = block.image, (wantPage[piece.paragraph] ?? []).count == 1, wantPage[piece.paragraph]![0].0 == "\(image.id)" { continue }
                            // (A box wholly at the left of the shape with less than a word's room between them: the lines level with both
                            // start at the shape's outline, as the strip between would hold no word. Word's print of lab shape-format, a
                            // square at the margin and an ellipse 9pt from it: the lines beside the ellipse start at 260.6, not 169.)
                            if let entry = wantPage[piece.paragraph], entry.count == 1,
                               let own = blocks.first(where: { $0.image.map { "\($0.id)" } == entry[0].0 }), own.page == block.page,
                               block.x0 + block.w <= own.x0 + 0.01,
                               (own.x0 - own.spaceL) - (block.x0 + block.w + block.spaceR) < _px(document.paragraphs[piece.paragraph].runs.first?.style.fontSize ?? theme.fontSize) * 2 {
                                let k = piece.paragraph
                                let upTo = block.top + block.h - piece.pageY + (piece.flowTop - (k < _tops.count ? _tops[k] : 0))
                                wantPage[k] = [(entry[0].0, entry[0].1, max(entry[0].2, upTo))]
                                want[piece.paragraph] = nil
                                RuleTrace.hit("word-page-shape-beside-a-box-with-no-word-room-between-starts-at-its-outline")
                                continue
                            }
                            wantPage[piece.paragraph] = nil
                        }
                    }
                }
                var wantClear: [Int: (top: Double, bottom: Double)] = [:]
                for block in clearBlocks {
                    for piece in _pages[block.page] where !piece.repeated {
                        let k = piece.paragraph
                        let q = document.paragraphs[k]
                        guard q.cell == nil, q.style.frame == nil, !q.text.isEmpty, !q.style.rightToLeft, k < _tops.count, _columnsOf(paragraph: k) == 1,
                              wantClear[k] == nil, block.top - piece.pageY > 1, block.top < piece.pageY + (piece.flowBottom - piece.flowTop) - 0.01 else { continue }
                        let fromTop = piece.flowTop - _tops[k]
                        wantClear[k] = (block.top - piece.pageY + fromTop, block.bottom - piece.pageY + fromTop)
                        RuleTrace.hit("word-page-top-and-bottom-box-keeps-the-lines-of-the-text-around-it-clear")
                    }
                }
                var clearChanged = Set<Int>()
                for k in Set(wantClear.keys).union(_stripClear.keys) {
                    if let a = wantClear[k], let b = _stripClear[k], abs(a.top - b.top) < 0.05, abs(a.bottom - b.bottom) < 0.05 { continue }
                    if wantClear[k] == nil, _stripClear[k] == nil { continue }
                    _stripClear[k] = wantClear[k]
                    clearChanged.insert(k)
                }
                var pageChanged = Set<Int>()
                for k in Set(wantPage.keys).union(_stripPage.keys) {
                    let a = wantPage[k] ?? [], b = _stripPage[k] ?? []
                    if a.count == b.count, zip(a, b).allSatisfy({ $0.0 == $1.0 && abs($0.1 - $1.1) < 0.05 && abs($0.2 - $1.2) < 0.05 }) { continue }
                    _stripPage[k] = a.isEmpty ? nil : a
                    pageChanged.insert(k)
                }
                for k in Set(want.keys).union(_stripUse.keys) {
                    let a = want[k], b = _stripUse[k]
                    if let a, let b, abs(a.indent - b.indent) < 0.5, a.right == b.right, abs(a.band.top - b.band.top) < 0.5, abs(a.band.bottom - b.band.bottom) < 0.5 { continue }
                    if a == nil, b == nil { continue }
                    _stripUse[k] = a
                    changes.append(.changed(k))
                }
                for k in pageChanged.union(clearChanged) { changes.append(.changed(k)) }
                if changes.isEmpty { break }
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // (A picture reaches the paragraphs under it from further than six paragraphs above, when it is
        // tall; one of them that falls on the next page, a widow's or an orphan's move, stands clear of
        // it: lab6883 compat 15, widow control on, the whole paragraph goes to page 2 and starts at the margin.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, !_farPassing, !_besideFar.isEmpty {
            _farPassing = true
            defer { _farPassing = false }
            for _ in 0 ..< 3 {
                var changes: [RichChange] = []
                for (i, k) in _besideFar where !_besideDrop.contains(i) && i < _pieceStart.count && k < _pieceStart.count {
                    func firstPage(_ n: Int) -> Int? {
                        let end = n + 1 < _pieceStart.count ? _pieceStart[n + 1] : _allPieces.count
                        guard _pieceStart[n] < min(end, _allPieces.count) else { return nil }
                        return _allPieces[_pieceStart[n] ..< min(end, _allPieces.count)].first(where: { !$0.repeated })?.page
                    }
                    if let a = firstPage(k), let b = firstPage(i), a != b {
                        _besideDrop.insert(i)
                        changes.append(.changed(i))
                    }
                }
                if changes.isEmpty { break }
                RuleTrace.hit("word-picture-far-above-does-not-narrow-a-paragraph-on-another-page")
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // (The paragraph before a floating table that opens a continuous section: its lines level with the table end short of it,
        // laid out again where the table stands. See `_tableWrapUse`.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, !_tableWrapPassing, !_tableWrapWant.isEmpty {
            _tableWrapPassing = true
            defer { _tableWrapPassing = false }
            for _ in 0 ..< 3 {
                var changes: [RichChange] = []
                for (k, w) in _tableWrapWant {
                    if let u = _tableWrapUse[k], abs(u.indent - w.indent) < 0.5, abs(u.top - w.top) < 0.5, abs(u.bottom - w.bottom) < 0.5 { continue }
                    _tableWrapUse[k] = w
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                RuleTrace.hit("word-paragraph-before-a-section-opening-floating-table-wraps-round-it")
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // (A paragraph that parts at a page's foot is held in by the box beside it on its first page
        // only: the lines that go on are set across the page, in Word's print — lo
        // tdf154703_framePrWrapSpacing's page 2 opens "happening of course. On each round-trip, you
        // can clearly", where ours set "happening of" short of a frame that stands on page 1.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, _columns == 1, !_capPassing, !_stripPassing, !_colWrapPassing {
            _capPassing = true
            defer { _capPassing = false }
            for _ in 0 ..< 3 {
                var changes: [RichChange] = []
                for k in document.paragraphs.indices {
                    // (Only a paragraph holding a box the text wraps can want a cap, and one with none
                    // and no cap has nothing to clear: passed over before its pieces are gathered. Each
                    // key went through all 7,000 of bug65649's paragraphs, 30 ms, for none.)
                    let wraps = k < _inline.count && _inline[k].contains(where: { $0.float.map { $0.wraps && !$0.takesRoom } ?? false })
                    if !wraps, _bandCap[k] == nil { continue }
                    let q = document.paragraphs[k]
                    guard q.cell == nil, !q.text.isEmpty, k < _pieceStart.count, _pieceStart[k] < _allPieces.count, k < _tops.count else { continue }
                    let end = k + 1 < _pieceStart.count ? _pieceStart[k + 1] : _allPieces.count
                    let mine = _allPieces[_pieceStart[k] ..< min(end, _allPieces.count)].filter { !$0.repeated }
                    var want: Double? = nil
                    if let first = mine.first, let last = mine.last, first.page != last.page, _bandCap[k] != nil || _besideLead[k] == 0,
                       wraps,
                       let own = _besideOwn(k, q, document), own.leftRoom == nil {
                        let cap = first.flowBottom - _tops[k]
                        if own.band.bottom > cap + 0.5, own.band.top < cap { want = cap }
                    }
                    if let a = want, let b = _bandCap[k], abs(a - b) < 0.5 { continue }
                    if want == nil, _bandCap[k] == nil { continue }
                    _bandCap[k] = want
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                RuleTrace.hit("word-box-holds-in-only-its-pages-lines")
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // (A box the text keeps above and below, in a paragraph that runs on into
        // another column: its lines clear it where it stands in the column its
        // anchor's line is in — lo-ff3b52d1's rectangle, 81pt under the head of
        // that column's part, with the line that would meet it set under it.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, _columns > 1, !_clearPassing, !_colWrapPassing, !_stripPassing {
            _clearPassing = true
            defer { _clearPassing = false }
            for _ in 0 ..< 3 {
                var changes: [RichChange] = []
                for (k, q) in document.paragraphs.enumerated() where q.cell == nil && !q.text.isEmpty && !q.style.rightToLeft && k < _pieceStart.count && _pieceStart[k] < _allPieces.count && k < _tops.count {
                    var want: (top: Double, bottom: Double)? = nil
                    let end = k + 1 < _pieceStart.count ? _pieceStart[k + 1] : _allPieces.count
                    let mine = _allPieces[_pieceStart[k] ..< min(end, _allPieces.count)].filter { !$0.repeated }
                    if mine.count > 1, k < _inline.count, k < _inlineBoxes.count, let g = Optional(geometry(k)), let all = g.painter.inlinePlaceholderBoxes {
                        for (n, image) in _inline[k].enumerated() {
                            guard let float = image.float, float.takesRoom || float.bandsPage, !float.wraps, float.verticalAlign == nil,
                                  float.verticalFrom == "paragraph", float.y > 0, n < _inlineBoxes[k].count, _inlineBoxes[k][n] < all.count else { continue }
                            let at = g.inkTop + all[_inlineBoxes[k][n]].top
                            guard let piece = mine.last(where: { $0.flowTop <= at + 0.01 }) else { break }
                            let base = piece.flowTop - _tops[k]
                            want = (base + _px(float.y - float.distanceTop), base + _px(float.y + image.height + float.effectBottom + float.distanceBottom))
                            break
                        }
                    }
                    if let a = want, let b = _clearBand[k], abs(a.top - b.top) < 0.5, abs(a.bottom - b.bottom) < 0.5 { continue }
                    if want == nil, _clearBand[k] == nil { continue }
                    _clearBand[k] = want
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                RuleTrace.hit("word-box-kept-clear-in-the-column-its-anchor-is-in")
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, _columns > 1, !_colWrapPassing, !_stripPassing {
            _colWrapPassing = true
            defer { _colWrapPassing = false }
            for _ in 0 ..< 4 {
                var changes: [RichChange] = []
                for (k, q) in document.paragraphs.enumerated() where q.cell == nil && !q.text.isEmpty && k < _pieceStart.count && _pieceStart[k] < _allPieces.count && k < _tops.count {
                    var want: [ColWrapBox] = []
                    if let box = Self._otherColumnsBox(q) {
                        let float = box.float, image = box.image
                        let end = k + 1 < _pieceStart.count ? _pieceStart[k + 1] : _allPieces.count
                        let mine = _allPieces[_pieceStart[k] ..< min(end, _allPieces.count)].filter { !$0.repeated }
                        if let first = mine.first {
                            let physical = first.page / _columns
                            let colW = _flowWidth(k)
                            let anchorLeft = _pxColumnLeft(first.page, column: first.page % _columns, paragraph: k)
                            if image.textBox?.fitsText == true { _ = _textBox(image, document) }
                            // (A fit-to-text box that outgrew its stored width stands as wide as its text: zh-2e7ef069's
        // "- 11 -" in a 36pt box is set from the margin at 479 in Word's print, 42pt in.)
        let fitted = image.textBox.flatMap { _fitWidths["\(image.id)|\($0.hashValue)"] }
        let w = theme.wordRules && RichTextTheme.wordWindowsPages && image.textBox?.fitsOnce == true
            ? (fitted ?? _px(image.width)) : min(_px(image.width), fitted ?? .infinity), h = _bodyBoxHeight(image, document)
                            let floatL = anchorLeft + _px(float.x) - _px(float.distanceLeft ?? 9)
                            let floatR = anchorLeft + _px(float.x) + w + _px(float.distanceRight ?? 9)
                            // (Whether it reaches out of its own column at all: the ones that stay in it
                            // are the paragraph's own `_besideOwn`.)
                            if floatR > anchorLeft + colW + 0.5 || floatL < anchorLeft - 0.5 {
                                let top0 = first.pageY - (first.flowTop - _tops[k]) + _px(float.y) - _px(float.distanceTop)
                                let bottom0 = first.pageY - (first.flowTop - _tops[k]) + _px(float.y) + h + _px(float.effectBottom) + _px(float.distanceBottom)
                                let size = _px(q.runs.first?.style.fontSize ?? theme.fontSize)
                                let own = _px(q.style.indentLeft), rightGap = _px(q.style.indentRight)
                                for piece in mine where piece.page / _columns == physical {
                                    let left = _pxColumnLeft(piece.page, column: piece.page % _columns, paragraph: k)
                                    guard floatR > left + 0.5, floatL < left + colW - 0.5 else { continue }
                                    let fromTop = piece.flowTop - _tops[k]
                                    let top = top0 - piece.pageY + fromTop, bottom = bottom0 - piece.pageY + fromTop
                                    guard bottom > 0.01 else { continue }
                                    let leftRoom = floatL - (left + own)
                                    let rightRoom = (left + colW - rightGap) - floatR
                                    guard max(leftRoom, rightRoom) >= size * 2 else { continue }
                                    if rightRoom >= leftRoom {
                                        want.append(ColWrapBox(top: top, bottom: bottom, left: floatR - left - own, right: 0))
                                    } else {
                                        var wb = ColWrapBox(top: top, bottom: bottom, left: 0, right: colW - rightGap - (floatL - left))
                                        // (A tight wrap's lines each end at the outline's edge over their own rows.)
                                        if RichTextTheme.wordWindowsPages, float.wrapsTight, float.wrapPolygon.count >= 3 {
                                            wb.outline = float.wrapPolygon; wb.outX = anchorLeft + _px(float.x) - left; wb.outW = w; wb.outGap = _px(float.distanceLeft ?? 9)
                                            wb.outH = h; wb.outTop = top + _px(float.distanceTop); wb.outBase = colW - rightGap
                                        }
                                        want.append(wb)
                                    }
                                }
                            }
                        }
                    }
                    if _setup(ofParagraph: k).columnSpec != nil {
                        let end = k + 1 < _pieceStart.count ? _pieceStart[k + 1] : _allPieces.count
                        want += _specInsetBoxes(k, _allPieces[_pieceStart[k] ..< min(end, _allPieces.count)])
                    }
                    if want.isEmpty, _colWrap[k] == nil { continue }
                    if let old = _colWrap[k], old.count == want.count, zip(old, want).allSatisfy({ abs($0.top - $1.top) < 0.5 && abs($0.bottom - $1.bottom) < 0.5 && abs($0.left - $1.left) < 0.5 && abs($0.right - $1.right) < 0.5 }) { continue }
                    _colWrap[k] = want.isEmpty ? nil : want
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                RuleTrace.hit("word-wraps-the-other-columns-round-a-shape")
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        // (A page's text starts under its header's boxes that reach into the body and leave no
        // room beside them: `_headerBoxFloor`. The first paragraph's line goes down, as under a
        // float of its own, and the objects it holds keep their place.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, pageSetup != nil, _columns == 1, !_headPassing,
           document.headerFooters.contains(where: { $0.paragraphs.contains { Self._hfWrapBoxes($0).contains { $0.float.wraps || $0.float.bandsPage } } }) {
            _headPassing = true
            defer { _headPassing = false }
            for _ in 0 ..< 3 {
                var want: [Int: Double] = [:]
                for page in _pages.indices {
                    let physical = page / max(1, _columns)
                    guard physical < _pageInsetTop.count, let hf = _headerFooter(.header, page: page, document, pageCount: 1),
                          let floor = _headerBoxFloor(hf, pageSetup(forPage: page)),
                          let first = _pages[page].first(where: { !$0.repeated }), first.paragraph < document.paragraphs.count,
                          first.paragraph < _cells.count, _cells[first.paragraph] == nil,
                          first.paragraph < _pieceStart.count, _pieceStart[first.paragraph] < _allPieces.count,
                          _allPieces[_pieceStart[first.paragraph]] == first else { continue }
                    let under = floor - _pageInsetTop[physical] - first.pageY
                    if under > 0.5 { want[first.paragraph] = under }
                }
                var changes: [RichChange] = []
                for k in Set(want.keys).union(_headPushUse.keys) {
                    if let a = want[k], let b = _headPushUse[k], abs(a - b) < 0.5 { continue }
                    _headPushUse[k] = want[k]
                    changes.append(.changed(k))
                }
                if changes.isEmpty { break }
                apply(changes, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
        if theme.wordRules, pageSetup != nil, !_mirrorPassing {
            _mirrorPassing = true
            defer { _mirrorPassing = false }
            for _ in 0 ..< 4 {
                var flips: [RichChange] = []
                // (The paragraphs with the setting, kept from key to key: reading it in every paragraph at every key was
                // 8% of a keystroke in a 177-page document.)
                for k in _mirrorParagraphs.update(document, { $0.style.eastAsian["w:mirrorIndents"] == "1" && $0.cell == nil }) {
                    guard k < _pieceStart.count, _pieceStart[k] < _allPieces.count else { continue }
                    let mirrors = (_allPieces[_pieceStart[k]].page / _columns) % 2 == (document.flipsMirrorIndents ? 0 : 1)
                    if mirrors != _mirrored.contains(k) {
                        if mirrors { _mirrored.insert(k) } else { _mirrored.remove(k) }
                        flips.append(.changed(k))
                    }
                }
                if flips.isEmpty { break }
                apply(flips, paragraphCount: document.paragraphs.count)
                ensureLaidOut(document)
            }
        }
    }

    /// Where a table's first column starts: the text column's left edge,
    /// or further in for a table narrower than the column that the document
    /// centres or right-aligns (Word's table alignment).
    /// A table's cell insets (px): its own margins where it has them, the
    /// layout's padding where not.
    /// One side of a cell's own borders as the file wrote them
    /// (`CellRef.bordersXML`): its line style and width in points, nil
    /// where the cell names no such side or says none.
    /// `pattern` in `text`, by a search over the UTF-8 bytes: the generic `firstRange(of:)` over a String was 40% of a
    /// 177-page document's keystroke, every row of every table asking for its borders on every layout.
    static func _bytesFind(_ text: Substring, _ pattern: String) -> Range<String.Index>? {
        let pat = Array(pattern.utf8), m = pat.count
        let found: Int?? = text.utf8.withContiguousStorageIfAvailable { buf -> Int? in
            let n = buf.count
            guard m > 0, n >= m else { return nil }
            var i = 0
            while i <= n - m {
                if buf[i] == pat[0] {
                    var k = 1
                    while k < m, buf[i + k] == pat[k] { k += 1 }
                    if k == m { return i }
                }
                i += 1
            }
            return nil
        }
        // (`firstRange(of:)`, the standard library's: `range(of:)` is the
        // legacy Foundation layer, which the web build does not link.)
        guard let found else { return text.firstRange(of: pattern) }
        guard let at = found else { return nil }
        let u = text.utf8, lo = u.index(u.startIndex, offsetBy: at)
        return lo ..< u.index(lo, offsetBy: m)
    }

    /// The attributes of a cell's `<w:side …>` element.
    static func _sideElement(_ xml: String?, _ side: String) -> Substring? {
        guard let xml, let a = _bytesFind(xml[...], "<w:\(side) "), let b = _bytesFind(xml[a.upperBound...], ">") else { return nil }
        return xml[a.upperBound ..< b.lowerBound]
    }

    static func _cellSide(_ xml: String?, _ side: String) -> (style: String, width: Double)? {
        guard let element = _sideElement(xml, side) else { return nil }
        func value(_ name: String) -> Substring? {
            guard let s = _bytesFind(element, name + "=\""), let e = _bytesFind(element[s.upperBound...], "\"") else { return nil }
            return element[s.upperBound ..< e.lowerBound]
        }
        guard let style = value("w:val"), style != "nil", style != "none" else { return nil }
        return (String(style), max(0.25, (value("w:sz").flatMap { Double($0) } ?? 4) / 8))
    }

    /// True where the cell's side says `w:sz="0"` outright; nil where it names no such side.
    static func _cellSideZero(_ xml: String?, _ side: String) -> Bool? {
        guard let element = _sideElement(xml, side) else { return nil }
        return _bytesFind(element, "w:sz=\"0\"") != nil  // (a byte search: firstRange(of:) was 5% of laying out bug65649)
    }

    /// The colour a side's `w:color` says (auto, or none said: nil).
    static func _cellSideColor(_ xml: String?, _ side: String) -> Color? {
        guard let element = _sideElement(xml, side) else { return nil }
        guard let s = element.firstRange(of: "w:color=\""), let e = element[s.upperBound...].firstRange(of: "\"") else { return nil }
        return wordColor(String(element[s.upperBound ..< e.lowerBound]))
    }

    /// A colour as a .docx writes it: six hex digits, with or without a
    /// leading "#", or (when `names`) one of Word's colour names. Word's print
    /// takes all of these: es-e3d5fed41c says color="white" on its table
    /// style's borders and its header text, "#013785" on its titles and its
    /// header fill, and Word draws them white and blue; read as bare hex they
    /// fell to auto and drew black. "auto", absent or unreadable is nil.
    public static func wordColor(_ raw: String?, names: Bool = true) -> Color? {
        guard let raw else { return nil }
        let s = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        if s.count == 6, let v = Int(s, radix: 16) {
            return Color(argb: 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
        }
        guard names else { return nil }
        let named: [String: Int] = [
            "black": 0x000000, "white": 0xFFFFFF, "yellow": 0xFFFF00, "green": 0x00FF00, "cyan": 0x00FFFF,
            "magenta": 0xFF00FF, "blue": 0x0000FF, "red": 0xFF0000, "darkblue": 0x000080, "darkcyan": 0x008080,
            "darkgreen": 0x008000, "darkmagenta": 0x800080, "darkred": 0x800000, "darkyellow": 0x808000,
            "darkgray": 0x808080, "lightgray": 0xC0C0C0,
        ]
        guard let v = named[s.lowercased()] else { return nil }
        return Color(argb: 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
    }

    func _cellInsets(_ table: String, _ document: RichDocument) -> (top: Double, left: Double, bottom: Double, right: Double) {
        let s = document.tableStyles[table]
        // A table that states no cell margins — one made in the editor —
        // has Word's where Word's rules are followed: none above or
        // below, 5.4pt at the sides. That is what its file will mean
        // when it is saved saying nothing, to Word and to this app on
        // reopening: with the editor's own padding its rows came back a
        // fifth shorter (seen on screen 2026-10-13).
        let side = theme.wordRules ? _px(5.4) : cellPadding, end = theme.wordRules ? 0 : cellPadding
        return (s?.cellMarginTop.map(_px) ?? end, s?.cellMarginLeft.map(_px) ?? side,
                s?.cellMarginBottom.map(_px) ?? end, s?.cellMarginRight.map(_px) ?? side)
    }
    func _acrossColumns(_ table: String, _ document: RichDocument) -> Bool {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, _columns > 1, let style = document.tableStyles[table],
              style.floatsOverText, style.floatX == nil, style.floatXAnchor == "margin",
              style.alignment == .right || style.alignment == .center,
              let first = _tableFirstParagraph[table] else { return false }
        return _perSection ? _columnsOf(paragraph: first) > 1 : true
    }

    func _tableLeft(_ table: String, _ document: RichDocument) -> Double {
        let sum = (_columnWidths[table] ?? []).reduce(0, +)
        // (A table aligned in the MARGINS of a section of columns is set across all
        // of them, not in the column it hangs from: lo-20f5d558's, right-aligned,
        // stands at the margin's right in Word's print. Painted from the first
        // column's edge: see `_acrossColumns`.)
        let width = _acrossColumns(table, document) ? _px(_setup(ofParagraph: _tableFirstParagraph[table] ?? 0).contentWidth) : (_tableFlowWidth[table] ?? self.width)
        // Set out by its cell margin, as Word sets it before its 2013
        // layout: a left-aligned table's edge stands its left cell margin
        // left of its indent, so that the first column's text lines up
        // with the paragraphs'; a right-aligned one its right margin past
        // the right margin; a centred one is centred as it is. From
        // compatibility mode 15 on the indent is the edge's place and
        // nothing is set out (labs `tc` and `tc15`, 2026-10-14: zh-4c3793e8's
        // centred table had been 5.4pt left of Word's).
        let old = theme.wordRules && (document.compatibilityMode ?? 0) < 15 && !(RichTextTheme.wordWindowsPages && _nestedBlock)
        let style = document.tableStyles[table]
        // (One of cell spacing by its first cell's whole text inset —
        // its own margin, the spacing twice and half its line — the
        // indent being where that text starts: zh-9c5d0c3f's road signs,
        // a table at -685 twips of 15-twip spacing over cells of 60-twip
        // margins, stand 4.5pt left of ours in Word's print, set out by
        // the table's margin alone; bug57031's SAS tables put their text
        // at the margin.)
        // (Lab tbl14, Word for Windows, mode 14: a table of no cell margin stands half its left
        // line out as well, and its text starts where the page's margin is, at the line's middle
        // plus the larger of the margin and half the line.)
        var ruleHalf = 0.0
        if old, RichTextTheme.wordWindowsPages, document.compatibilityMode == 14, _tableSpacedOutdent[table] == nil, let ts = style, ts.cellSpacing == nil, ts.floatX == nil,
           ts.edges?.left ?? (ts.borders && !ts.bordersFromCells) {
            ruleHalf = (ts.edgeWidths["left"] ?? ts.borderWidth ?? 0.5) / 2
        }
        let left = old ? _px(max(_tableSpacedOutdent[table] ?? style?.textOutdent ?? 5.4, ruleHalf)) : 0
        let right = old ? _px(style?.textOutdentRight ?? 5.4) : 0
        // A floating table placed across (`w:tblpX`): from the page's edge,
        // the margin or the column, set out by its cell margin before 2013's
        // layout as an indent is. zh-92373179's 507pt roster, tblpX 1129
        // twips from the page, has its left rule at 50.6 in Word's print,
        // where ours stood at the column's, 71.2, its right side 20pt
        // further over the margin.
        if theme.wordRules, let x = style?.floatX {
            let first = _tableFirstParagraph[table] ?? 0
            let setup = _setup(ofParagraph: first)
            let from: Double
            switch style?.floatXAnchor {
            // (A header's or footer's own layout knows no section: the page's margin
            // is what `frameMargins` carries. lo-198cd200's header table, tblpX 500
            // against the page, stands at 25pt in Word's print, not 47 left of the
            // margin of 25 as the default setup's 72 put it.)
            case "page": from = floatsFrames ? x - frameMargins.left : x - setup.marginLeft - setup.gutter
            case "margin": from = floatsFrames ? x : x - setup.gutter
            default: from = x
            }
            // (A table that is also centred (`w:jc`) against the page is centred on it, its
            // tblpX not read: zh-f43c9edf's tblpX 1690 jc center 8815-twip table stands at
            // 77.3, the page's middle, in Word's print, where ours stood 84.5.)
            if style?.alignment == .center, style?.floatXAnchor == "page", !floatsFrames {
                return (_px(setup.width) - sum) / 2 - _px(setup.marginLeft + setup.gutter) - left
            }
            return _px(from) - left
        }
        switch style?.alignment ?? .left {
        case .center where theme.wordRules && style?.floatCentredBidi == true && document.compatibilityMode == 14:
            RuleTrace.hit("centred-floating-bidi-table-stands-half-a-cell-margin-right-compat-14")
            return (width - sum) / 2 + _px(style?.textOutdent ?? 5.4) / 2
        case .left where old && RichTextTheme.wordWindowsPages && style?.bidiVisual == true && style?.floatX == nil && (style?.indent ?? 0) != 0:
            // (A right-to-left table's indent is measured from the right margin, its right edge a cell margin past it:
            // xd 80c852b0 p2's letter grid, tblInd 720 bidiVisual, stands 24.5pt left of where ours put it; xd b9164bf3's tblInd 360 tables, no compat setting, 18pt.)
            RuleTrace.hit("bidi-visual-table-indent-from-the-right-margin-before-compat-15")
            return width - sum + right - _px(style?.indent ?? 0)
        case .left where theme.wordRules && RichTextTheme.wordWindowsPages && (document.compatibilityMode ?? 0) >= 15 && style?.bidiVisual == true && style?.floatX == nil:
            // (A right-to-left table of its own columns' width, no indent, stands at the right margin: xd c7b72657 p3's 589pt table
            // in a 647pt text width, edge 747.7 in Word's print, where ours stood at the left margin.)
            RuleTrace.hit("bidi-visual-table-stands-at-the-right-margin-compat-15")
            // (Its indent is not read, and one wider than the text stands at the left margin: xd 38d880e8's 440pt table, tblInd 80,
            // 425pt of text, its text 4.0 and 5.3pt left of where ours put it, exactly where the table of no indent puts it.)
            // (One that fits reads its indent from the right margin like the older modes: xd 7d58f74e's 415pt table, tblInd 720, stands 36pt left of the margin edge.)
            // (One of no indent and wider than the text keeps its right edge at the right margin and overhangs the left: dx2 968500c3's 478.8pt table in 468pt, lines 60.5 to 539.4 in Word's print.)
            if (style?.indent ?? 0) == 0 { return width - sum + right }
            return max(0, width - sum + right - _px(style?.indent ?? 0))
        case .center where theme.wordRules && RichTextTheme.wordWindowsPages && (document.compatibilityMode ?? 0) >= 15 && style?.bidiVisual == true && style?.floatX == nil && sum > width + 0.01:
            // (A centred right-to-left table wider than the text stands at the left margin too, not overhanging both sides:
            // xd 38d880e8's 441pt one-cell title table in 425pt of text, its centred lines 7.7pt right of ours in Word's print.)
            RuleTrace.hit("bidi-visual-centred-table-wider-than-the-text-stands-at-the-left-margin")
            return 0
        case .center: return theme.wordRules ? (width - sum) / 2 : max(0, ((width - sum) / 2).rounded(.down))
        case .right: return theme.wordRules ? width - sum + right : max(0, (width - sum).rounded(.down))
        default:
            // (A table nested in a cell of a table that is itself in a text box's text stands its left cell margin left of the cell's text, its edge at the cell's: dx2 2263e221's box rows, edge 131.9 in Word's print for text at 137.3, ours 137.0. The same document's nested tables outside boxes, and lo-5c5eb1f7's, stand at the text.)
            let boxNested = theme.wordRules && RichTextTheme.wordWindowsPages && _nestedInRealBox && (document.compatibilityMode ?? 0) >= 15 && (style?.indent ?? 0) == 0
            if boxNested { RuleTrace.hit("nested-table-in-a-text-box-stands-its-cell-margin-left") }
            return theme.wordRules ? _px(style?.indent ?? 0) - left - (boxNested ? _px(style?.textOutdent ?? 5.4) : 0) + _edgeShift(table, document) + (_besideWideFloatShift(table, document) ?? 0) : _px(style?.indent ?? 0).rounded()
        }
    }

    /// How far a table's columns stand right of its indent: from Word
    /// 2013's layout on, half its left edge line. The line
    /// lies inside the table there, its outer edge at the indent, and the
    /// columns are measured from its middle. Lab ci (zh-8628cfbe's table:
    /// tblW 5000 pct, tblInd -114, fixed, 28-twip margins, a 1.5pt rim
    /// and 0.5pt inside lines) prints the left line's middle 0.72 right of
    /// the indent, 0.24 for a 0.5pt rim, with no indent too and with dxa
    /// widths; ours stood the line's middle on the indent.
    func _edgeShift(_ table: String, _ document: RichDocument) -> Double {
        guard theme.wordRules, let ts = document.tableStyles[table], ts.cellSpacing == nil, ts.floatX == nil,
              (document.compatibilityMode ?? 12) >= 15 || (RichTextTheme.wordWindowsPages && (ts.inWrapperCell || _nestedBlock)) else { return 0 }
        let ruled = ts.edges?.left ?? (ts.borders && !ts.bordersFromCells)
        // (A first column whose cells state a wider line of their own
        // stands by that: zh-e329b438's "Table Grid" (0.5pt) with 1.5pt
        // left lines on its cells puts the line's middle 0.75 in, and lab ci's
        // cells of 3pt lines 1.5.)
        let width = ts.edgeWidths["left"] ?? ts.borderWidth ?? 0.5
        let room = ruled ? Self._ruleRoom(ts.edgeStyles["left"] ?? ts.borderStyle, width) : 0
        let own = _tableOwnLeft[table].map { Self._ruleRoom($0.style, $0.width) } ?? 0
        return _px(max(room, own)) / 2
    }

    /// Column widths per table (px); a table whose widths changed has every
    /// cell re-laid out.
    func _updateTables(_ document: RichDocument) {
        var columns: [String: Int] = [:]
        defer { _tableScanEdits = []; _tableScanShifts = []; _tableScanColumns = columns }
        let oldCells = _tableScanCells, shifts = _tableScanShifts
        if let cells = _tableScanCells, let edits = _tableScanEdits, !edits.isEmpty, cells.count == document.paragraphs.count,
           edits.allSatisfy({ $0 >= 0 && $0 < cells.count && cells[$0] == document.paragraphs[$0].cell }) {
            columns = _tableScanColumns
        } else {
            _tableRows = [:]
            _tableMerged = [:]
            _tableFirstParagraph = [:]
            _tableParagraphs = [:]
            _tableOwnLeft = [:]
            _tableOwnRight = [:]
            var rightSides: [String: [(end: Int, side: (style: String, width: Double))]] = [:]
            _tableScanCells = Array(repeating: nil, count: document.paragraphs.count)
            for k in document.paragraphs.indices {
                if let c = document.paragraphs[k].cell {
                    _tableScanCells![k] = c
                    _tableParagraphs[c.table, default: []].append(k)
                    if let own = Self._cellSide(c.bordersXML, "right") ?? Self._cellSide(c.rowBordersXML, "right") {
                        rightSides[c.table, default: []].append((c.column + c.span, own))
                    }
                    if _tableFirstParagraph[c.table] == nil { _tableFirstParagraph[c.table] = k }
                    // (Its first row's: sa1 f84c295b's grid has one row, the sixth, with a left double rule of its own, and Word's
                    // print keeps the table's edge and every row's text where they stood, 1.1 pt left of ours.)
                    if c.column == 0, c.row == 0, let own = Self._cellSide(c.bordersXML, "left") ?? Self._cellSide(c.rowBordersXML, "left"),
                       own.width > _tableOwnLeft[c.table]?.width ?? 0 { _tableOwnLeft[c.table] = own }
                    columns[c.table] = max(columns[c.table] ?? 1, c.column + c.span)
                    _tableRows[c.table] = max(_tableRows[c.table] ?? 0, c.row + c.rowSpan - 1)
                    if c.rowSpan > 1 { _tableMerged[c.table, default: []].append(k) }
                }
            }
            for (table, sides) in rightSides {
                for r in sides where r.end >= columns[table] ?? 1 && r.side.width > _tableOwnRight[table]?.width ?? 0 { _tableOwnRight[table] = r.side }
            }
            // (Paragraphs put in or taken out that are no cell, with every cell as it was: the tables stand as they were set,
            // indices and all re-found above; W-BUG-2, bug65649 spent 2 s of every Enter in this loop's widths.)
            if let shifts, !shifts.isEmpty, let old = oldCells, Self._shifted(old, shifts) == _tableScanCells { columns = _tableScanColumns; return }
        }
        var widths: [String: [Double]] = [:]
        _tableFlowWidth = [:]
        _tableSpacedOutdent = [:]
        // (Each table at its first paragraph, in the document's order.)
        for i in _tableFirstParagraph.values.sorted() {
            let p = document.paragraphs[i]
            guard let c = p.cell, widths[c.table] == nil else { continue }
            var cols = columns[c.table] ?? 1
            // (A cell that spans past the grid's last column stops at it: Word's print of dx2 zh
            // 4cac8c37's 2-column cost table, whose second cell says gridSpan 3, keeps the grid's
            // 115 + 410, where ours counted 4 columns, lost the grid and set the first at 131.)
            if theme.wordRules, _columnPreview[c.table] == nil, let grid = document.tableColumns[c.table], !grid.isEmpty, grid.count < cols { cols = grid.count }
            // (Trailing grid columns no row reaches are still the grid: a one-row table of a cell over 2 of 3 columns, 100% wide,
            // stands where its three-column grid puts it, half the rim in from the share, 0.5 pt right of an equal split; lab fltrow T2, T3.)
            if theme.wordRules, RichTextTheme.wordWindowsPages, _columnPreview[c.table] == nil, let grid = document.tableColumns[c.table], grid.count > cols,
               document.tableStyles[c.table]?.widthPercent != nil { cols = grid.count; RuleTrace.hit("word-grid-columns-past-the-last-cell-kept") }
            // (The table's section's column.)
            let width = _flowWidth(i)
            _tableFlowWidth[c.table] = width
            if let ts = document.tableStyles[c.table], let sp = ts.cellSpacing, sp > 0, !ts.notSetOut, !(RichTextTheme.wordWindowsPages && ts.inWrapperCell) {
                _tableSpacedOutdent[c.table] = (c.padding?.left ?? ts.cellMarginLeft ?? ts.textOutdent ?? 5.4) + 2 * sp
                    + (ts.borders ? (ts.borderWidth ?? 0.5) / 2 : 0)
            }
            // (An autofit table's cells state widths other than its grid: Word starts from the cells', and only a column
            // whose content will not go in its stated width takes more. dx2 cf39f18f, e18b2068.)
            var statedPts = document.tableColumns[c.table]
            if theme.wordRules, RichTextTheme.wordWindowsPages, _columnPreview[c.table] == nil, let alt = document.tableCellColumns[c.table], alt.count == cols {
                // (Word's own saved grid is its exact answer, on a 1/600 inch grid: when the cells' rule agrees with it to the rounding
                // (scaled to the grid's total, as the room does), keep the grid; when a column is further off, the grid is stale.)
                let r = _raiseToNarrowest(c.table, alt, document)
                if let g = statedPts, g.count == cols {
                    let gs = g.reduce(0, +), rs = r.reduce(0, +), k = rs > gs && rs > 0 ? gs / rs : 1
                    if zip(g, r).contains(where: { abs($0 - $1 * k) > 0.5 }) {
                        // (A column raised to its content goes up to the next twip: its piece then still fits. sa1 79f33282's "SOLICITA",
                        // 41.01 pt in a cell of 1013 twips, came to 51.84 pt, whole twips down 51.80, and wrapped; Word keeps it whole.)
                        statedPts = r.indices.map { i in
                            r[i] > alt[i] + 0.01 ? ((r[i] * 20 - 0.001).rounded(.up)) / 20 : ((r[i] * 600 / 72).rounded()) * 72 / 600
                        }
                        RuleTrace.hit("word-autofit-cell-widths-raised-to-narrowest")
                    }
                } else { statedPts = r }
            }
            if let pts = _columnPreview[c.table] ?? statedPts, pts.count == cols {
                // Wider than the column: scaled to fit, as Word autofits a
                // table whose grid outgrows the page; a preferred width
                // (a share of the column, or points) scales the grid to it.
                let sum = pts.reduce(0, +)
                var scale = sum > 0 && _px(sum) > width ? width / _px(sum) : 1
                var statedBelowGrid = false   // the stated width is under the grid's (the grid outgrows what the table says)
                if sum > 0, _columnPreview[c.table] == nil, let ts = document.tableStyles[c.table] {
                    // (A width the table states is its width, past the
                    // margin too where Word's rules are followed: a form
                    // 482pt wide in a 439pt column, set out to the left by
                    // its indent, keeps its columns.)
                    if let pct = ts.widthPercent {
                        // (Its outer rules inside the share there too, half each side's width in: zh-81aa310b's
                        // table, 101.52% of a 487.3pt column with half-point rules, has its grid 1807 + 8077
                        // twips — the share less 10 — and its second column's 81.72% is the 8077, where Word's
                        // lines wrap; ours, 0.4pt wider, took a "及" there that Word leaves.)
                        // (The edge cells' own wider lines count, as at the left edge: zh-147bdae0's 100% tables,
                        // 0.5pt rules with 1.5pt ones on the last column's cells' right, have the grid
                        // 13938 of a 13958-twip share — 20 in, half of 0.5 + 1.5 — ruled so in Word's print,
                        // where ours, 0.3pt wider, left "應" and "月" lines a quarter-point short.)
                        let outerInset: Double = {
                            guard theme.wordRules, ts.borders else { return 0 }
                            let side: Double = ts.borderWidth ?? 0.5
                            let left: Double = max(ts.edgeWidths["left"] ?? side, _tableOwnLeft[c.table]?.width ?? 0)
                            let right: Double = max(ts.edgeWidths["right"] ?? side, _tableOwnRight[c.table]?.width ?? 0)
                            return _px((left + right) / 2)
                        }()
                        // (Below compat 15 the share is of the column plus both cell margins, as in a gridless table: 6883a0fd's 100%
                        // table, 28-twip margins, no compat mode, is 484.78 pt in Word's print in a 481.9 pt column.)
                        let marginRoom: Double = theme.wordRules && RichTextTheme.wordWindowsPages && (document.compatibilityMode ?? 0) < 15 && pct >= 100 && document.tableStyles[c.table]?.floatsOverText != true
                            ? _cellInsets(c.table, document).left + _cellInsets(c.table, document).right : 0
                        scale = (theme.wordRules ? width * pct / 100 + marginRoom - (marginRoom > 0 ? 0 : outerInset) : min(width, width * pct / 100)) / _px(sum)
                        // (A table whose grid — Word's own last fit of it —
                        // is wider than its share keeps the grid: zh-06c46ba9's
                        // table 4 says 100% of 415.6pt and Word sets its
                        // 426.4pt grid, columns where the grid has them. A
                        // fixed one too: zh-540dc149's form says 98% of
                        // 640.6pt and Word rules its 638.6pt grid, where ours,
                        // 627.7 wide, wrapped its cells a word early.)
                        // (Not a fixed one under Word 2013's layout (mode 15)
                        // whose grid is wider than the column: Word sets it to
                        // its share. zh-8628cfbe's fixed tables, 100% to 102.5%
                        // of a 453.5pt column over grids 2.8pt wider still,
                        // have their rules where the shares put them in Word's
                        // print — ours 1.6pt right at the third column, whose
                        // lines took a character Word's wrap; with tblW at 100%
                        // the columns scale by 5000/5126 exactly, and neither
                        // the cells' widths nor their margins move them (lab
                        // `pt`, Word for Mac). Before mode 15 the grid stands:
                        // zh-fec5fa30, zh-77bd4900, zh-937b8442, zh-ec8f908f and
                        // zh-c25d08c5 (modes 12 and 14) are drawn at their grids.)
                        // (Its outer rules inside the share, half each side's
                        // width in from its edges: the table's 1.5pt sides make
                        // it 452.1 of a 453.5pt share in Word's print, its
                        // 2.25pt ones 462.7 of 464.95.)
                        let sharesShare = theme.wordRules && ts.fixedLayout && (document.compatibilityMode ?? 12) >= 15 && _px(sum) > width + _px(0.5)
                        if sharesShare {
                            let side: Double = ts.borderWidth ?? 0.5
                            let left: Double = ts.edgeWidths["left"] ?? side
                            let right: Double = ts.edgeWidths["right"] ?? side
                            let inset: Double = ts.borders ? _px((left + right) / 2) : 0
                            let share: Double = width * pct / 100
                            scale = max(0.01, share - inset) / _px(sum)
                        }
                        if theme.wordRules, !_nestedInFixedTable, !_nestedNarrowed, scale < 1, !sharesShare { scale = 1 }
                        // (Before mode 15, Word for Windows sets a fixed table of 100% whose grid is its
                        // share, to the share and the left cell margin more — lab b60 (lo-b60b7299): a
                        // 225pt share and 5.4 margin, the grid's 224.95, ruled 230.5 wide; the second
                        // column's "paragraph" then fits one line, as it does in Word's print.)
                        if theme.wordRules, RichTextTheme.wordWindowsPages, (document.compatibilityMode ?? 12) < 15,
                           !_nestedBlock, document.tableStyles[c.table]?.floatsOverText != true, pct == 100, _px(sum) <= width, width - _px(sum) <= _px(1) {
                            RuleTrace.hit("word-fixed-100-percent-table-is-the-share-and-a-cell-margin")
                            // (… and half the last column's right rule more: 3, 6 and 12pt rules put the
                            // table's right edge 1.5, 3 and 6pt out, the columns in share.)
                            var rule = 0.0
                            for q in document.paragraphs {
                                guard let qc = q.cell, qc.table == c.table, qc.column + qc.span >= cols,
                                      let side = Self._cellSide(qc.bordersXML, "right") ?? Self._cellSide(qc.rowBordersXML, "right") else { continue }
                                rule = max(rule, side.width)
                            }
                            // (A centred one takes the right margin too: sa1 a8678e3c, 3.5pt margins, Word's
                            // rules run 655pt over a 648 share, margin-3.5 to margin+width+3.4.)
                            let rightM = ts.alignment == .center || !ts.fixedLayout ? (ts.cellMarginRight ?? ts.cellMarginLeft ?? 5.4) : 0
                            scale = (width + _px((ts.cellMarginLeft ?? 5.4) + rightM + rule / 2)) / _px(sum)
                        }
                    }
                    else if let w = ts.width {
                        scale = (theme.wordRules ? _px(w) : min(width, _px(w))) / _px(sum)
                        // (So too one that states points: bug59058's
                        // centred article table says 552.75pt over a grid
                        // of 553.5, and Word centres the grid — ours stood
                        // 0.4pt right, and "logistic" no longer fitted.)
                        if theme.wordRules, !ts.fixedLayout, scale < 1 { statedBelowGrid = _px(w) < _px(sum) - 0.5; scale = 1
                            // (By more than the cells' side margins: a grid a hair over its stated width is Word's own
                            // rounding and keeps its grid, zh-d0a207's 13-column form, tblW 11028 over a grid of 11060
                            // twips, stands at its grid past the margin in Word's print; cb623f0a's grid is five times its tblW.)
                            if statedBelowGrid, _px(sum) - _px(w) <= _px((ts.cellMarginLeft ?? 5.4) + (ts.cellMarginRight ?? 5.4)) { statedBelowGrid = false; RuleTrace.hit("stated-width-grid-within-cell-margins-keeps-its-grid") }
                        }
                    }
                    // (A fixed layout keeps its grid, past the margin too:
                    // zh-454e2e29's 482pt in a column of 468, whose second
                    // column then holds "個案事實" on one line, as Word's
                    // print has it.)
                    // (Not a nested one, in a cell that is not fixed itself, whose grid outgrows the cell: Word sets it to
                    // the room it has — lo-660753a9's inner table, a 117.6pt grid in a 76.5pt cell, wraps "inner table
                    // row 1" in two lines.)
                    else if theme.wordRules, ts.fixedLayout, !(RichTextTheme.wordWindowsPages && _nestedBlock && !_nestedInFixedTable) { scale = 1 }
                    // (So does an autofit one of no stated width whose grid
                    // is wider by no more than its cells' side margins —
                    // Word's own fit of a table filling the column, set out
                    // by a margin on each side: zh-69bbcc3c's plan tables
                    // are 708.7pt in a column of 697.9 in Word's print, and
                    // ours, scaled to the column, wrapped "序号" at 15pt in
                    // a cell of 29.4.)
                    // (… and by what it is set out into the left margin as
                    // well: zh-9ba2ead7's 446.6pt score tables, set out
                    // 20.7pt in a column of 415, stand at their grids in
                    // Word for Windows' print — from the margin less the
                    // outdent and a cell margin to the margin and the
                    // other — where ours, scaled to the column, wrapped
                    // "物业服务企业".)
                    // (Compat 15 sets the table's edge at the indent, with no cell margin out into the margin: a grid wider than the column
                    // by more than the outdent is shrunk, one that fits with the outdent stands — xb ara-z21988051's 364.3pt header table,
                    // outdented 4.8pt in a column of 360.)
                    else if theme.wordRules,
                            _px(sum) <= width + _px(((document.compatibilityMode ?? 0) >= 15 ? 0 : (ts.cellMarginLeft ?? 5.4) + (ts.cellMarginRight ?? 5.4)) + max(0, -ts.indent)) + 1 { scale = 1 }
                }
                // (Whole pixels, down — from a hair over: 63.5pt is 1270px
                // at the print's scale, which the scale's 4/3 times 15
                // makes 1269.9999…, and bug57031's autofit column, exactly
                // as wide as "Transform", lost a pixel and wrapped it.)
                // (A twip-celled 100% table keeps its stated widths here: _autofit scales them to the room, after the narrowest content; lab pctfit.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, document.tableStyles[c.table]?.twipScale == true { scale = 1 }
                widths[c.table] = pts.map { theme.fontSizeGrid > 0 ? _px($0) * scale : (_px($0) * scale + 0.001).rounded(.down) }
                // (An autofit table of no stated width whose grid outgrows the room is
                // shrunk by each column's share of what it has over its narrowest —
                // its text's longest unbreakable piece and its margins — not by one
                // factor. Lab ovfit, Word for Windows: grids of 60/180/300pt and
                // 30/300/300 over 468 lose 5.9/23.9/42.2 and 2.5/79.6/79.9pt, the
                // shares of (width - narrowest) at 20.8pt apiece to 0.1pt; equal
                // columns still scale evenly. lo fdo63164-1's 2nd column is 3pt
                // wider so.)
                // (A stated width the grid and the cells' widths outgrow does not hold the table to it: sa2 cb623f0a, tblW
                // 390pt over five columns of 390pt each, is the room wide in Word's print, the columns equal.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, !_nestedInFixedTable, _columnPreview[c.table] == nil,
                   let ts = document.tableStyles[c.table], !ts.fixedLayout, ts.widthPercent == nil, (ts.cellSpacing ?? 0) > 0 || (ts.width == nil || statedBelowGrid),
                   // (An outdent keeps the old way, untested.)
                   ts.indent > -0.5 {
                    let ins = _cellInsets(c.table, document)
                    var need = Array(repeating: 0.0, count: pts.count)
                    // (A table whose rows use more columns than its grid states, Word's lab e3fit: the spanning cell that holds a
                    // picture or a long word sets the column it starts in when the columns it covers beyond that hold nothing of
                    // their own, and a column past the grid is a fixed 6.9 pt one that comes out of the room, drawn at the last
                    // column's right: es-e3d5fed41c's table, 42.6 / 502.65 / 50.55 in Word's print.)
                    // (This table's own paragraphs, not the document's: every paragraph for every table was 4% of a key in
                    // bug65649, W-PERF-19.)
                    let own = _tableParagraphs[c.table] ?? []
                    let ragged = theme.wordRules && own.contains { k in document.paragraphs[k].cell.map { $0.table == c.table && $0.column + $0.span > pts.count } == true }
                    var holds = Set<Int>()
                    if ragged {
                        for k in own { let q = document.paragraphs[k]; if let cc = q.cell, cc.table == c.table, cc.span == 1, !q.text.isEmpty || q.image != nil { holds.insert(cc.column) } }
                    }
                    for k in own {
                        let q = document.paragraphs[k]
                        guard let cc = q.cell, cc.table == c.table, cc.column < pts.count || ragged else { continue }
                        // (Turned text runs along the row: its words ask nothing across the column.
                        // xa gv-9fba5bc3b0 p10's "Likelihood" headers, up their 32pt columns in Word's print.)
                        guard cc.textDirection == .horizontal else { continue }
                        // (A cell past the grid asks of the last column, where Word draws it: R1's "R" holds that column's 8.0pt.)
                        let column = min(cc.column, pts.count - 1)
                        if cc.span != 1 {
                            guard ragged, !((cc.column + 1) ..< (cc.column + cc.span)).contains(where: { holds.contains($0) }) else { continue }
                        }
                        let sides = cc.padding.map { _px($0.left) + _px($0.right) } ?? ins.left + ins.right
                        var least = _minContent(k, q, document)
                        // (Measured, lab e3fit: an empty cell asks 0.8 pt; a drawn line asks its stroke past its length, as anywhere.)
                        if ragged, q.image == nil, q.text.isEmpty { least = _px(0.8) }
                        need[column] = max(need[column], sides + least)
                    }
                    var grid = pts.map { _px($0) }
                    if ragged, let last = grid.indices.last {
                        RuleTrace.hit("word-autofit-column-past-the-grid-is-a-fixed-6.9pt")
                        grid[last] += _px(6.9); need[last] += _px(6.9)
                    }
                    // (A column whose narrowest beats its stated width asks its narrowest: lab e3fit C10, Word for Windows, a grid of
                    // 50 / 300 / 50pt that fits a 595pt room around a 500pt drawn line is 46.6 / 502.5 / 46.7 in Word's print, the side
                    // columns sharing what the line leaves, not squeezed to their text.)
                    if theme.wordRules, zip(grid, need).contains(where: { $1 > $0 }) {
                        RuleTrace.hit("autofit-column-asks-the-larger-of-its-width-and-narrowest")
                        grid = zip(grid, need).map { max($0, $1) }
                    }
                    // (Room: the column, less the table's indent; before 2013's layout the
                    // table also reaches a cell margin past each side of the column — lab
                    // cbcol, Word for Windows, no compat setting: its right edge stands at
                    // the margin + 5.4 whatever the indent, the indent moving the left edge
                    // alone, so the room is the column + 10.8 - indent. Lab ovfit's A3 (2013's
                    // layout) lost the indent from a room of the column's width.)
                    // (A table whose text stands in from its edge by a margin the edge does not outdent by (no default table style: text 0.5pt in, edge on the margin)
            // is that much narrower than its two margins: dx2 8afcc2c4's 100% tables, right edge 0.5pt, not 1pt, past the text width.)
            let unoutdented = ts.textOutdent == 0 ? (ts.cellMarginLeft ?? 0) : 0
            let reach = (document.compatibilityMode ?? 12) >= 15 ? 0 : _px(max(0, (ts.cellMarginLeft ?? 5.4) + (ts.cellMarginRight ?? 5.4) - unoutdented))
                    var room = width + reach - _px(max(0, ts.indent))
                    // (A spaced table's boxes share what its gaps leave: a stated width is the outer one, 2s round each column (lab tbauto t7:
                    // tblW 450pt, spacing 2.5, boxes 84.2 / 350.7 over a grid of 150 / 300); one of no width, the room less 2s a column.)
                    if let sp = ts.cellSpacing, sp > 0 {
                        let gap = 2 * _px(sp)
                        if let w = ts.width, w > 0, document.compatibilityMode != nil { room = _px(w) - gap * Double(pts.count + 1) }
                        else { room -= gap * Double(pts.count) }
                    }
                    let over = grid.reduce(0, +) - room
                    let spare = zip(grid, need).map { max(0, $0 - $1) }
                    let spareSum = spare.reduce(0, +)
                    if over > 0.5, spareSum > over {
                        RuleTrace.hit("autofit-shrink-follows-width-over-narrowest")
                        widths[c.table] = zip(grid, spare).map { ($0 - over * $1 / spareSum + 0.001).rounded(.down) }
                    }
                }
                if theme.wordRules, !_nestedInFixedTable, _columnPreview[c.table] == nil, let ts = document.tableStyles[c.table],
                   !ts.fixedLayout, ts.columnPercents.isEmpty || (ts.cellSpacing ?? 0) == 0, let base = widths[c.table] {
                    widths[c.table] = _nestedTableRoom(c.table, _autofit(c.table, base, document), document)
                    // (A table of a stated share whose cells state a share of
                    // it in every column, and not the grid's: the columns are
                    // those shares of its width — LibreOffice's
                    // floattable-nested-rowspan, a 4997-pct form on a grid of
                    // 1444 + 5159 twips whose cells say 727 and 4273 of 5000:
                    // its first column is 48.0pt in Word's print, not 72.2.)
                    if theme.wordRules, RichTextTheme.wordWindowsPages, _nestedBlock, ts.widthPercent != nil, ts.columnPercents.count == base.count, base.count > 1 {
                        // (Its left rule's middle half the rule in from the cell's text, as `_edgeShift` sets it, and its right
                        // where it was: the columns share the room right of that middle. lo-5c5eb1f7's 99.94% form in a floating
                        // table's cell, 0.5pt rules, no compat mode: lines at 103.82 and 433.66 in Word's print, its first
                        // column's 48.0; ours stood at 103.52 and 433.67, and its second cell kept an "Above" Word wraps.)
                        var from = widths[c.table] ?? base
                        let shift = _edgeShift(c.table, document)
                        if shift > 0, (document.compatibilityMode ?? 0) < 15, let last = from.indices.last, from[last] > shift {
                            RuleTrace.hit("nested-share-table-columns-from-its-left-rules-middle")
                            from[last] -= shift
                        }
                        widths[c.table] = _pctColumns(c.table, from, ts, document)
                    }
                    if let out = _pctOverHundred(c.table, count: base.count, ts: ts, width: width, document: document) { widths[c.table] = out }
                } else if theme.wordRules, _columnPreview[c.table] == nil, let ts = document.tableStyles[c.table],
                          !ts.fixedLayout, (ts.cellSpacing ?? 0) > 0, !ts.columnPercents.isEmpty, let base = widths[c.table] {
                    widths[c.table] = _pctColumns(c.table, base, ts, document)
                }
            } else {
                // (A table with no grid and cells of no width, a share of the column wide, is that share,
                // not the whole column: LibreOffice's sdt-around-float-table, 40% and aligned right,
                // stands at the right margin's share in Word's print and ran the column's width.)
                var room = width
                if theme.wordRules, let pct = document.tableStyles[c.table]?.widthPercent, pct > 0, pct < 100 { room = width * pct / 100 }
                widths[c.table] = Array(repeating: (room / Double(cols)).rounded(.down), count: cols)
                // (Cells of no width in a gridless 100% table are fitted to their content: lab pctfit T1, T4, T7, T10, T13, T15, T17.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, _columnPreview[c.table] == nil, !_nestedInFixedTable, let ts = document.tableStyles[c.table],
                   (ts.contentFit || !ts.twipStated.isEmpty), ts.widthPercent == 100, !ts.fixedLayout, (ts.cellSpacing ?? 0) == 0, let base = widths[c.table] {
                    widths[c.table] = _autofit(c.table, base, document)
                }
                // (Cells that all state a share, in a gridless 100% table: the shares of the room, margins in; lab pctfit T21, 239.4 + 239.5.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, _columnPreview[c.table] == nil, !_nestedInFixedTable, let ts = document.tableStyles[c.table],
                   !ts.contentFit, ts.widthPercent == 100, !ts.fixedLayout, (ts.cellSpacing ?? 0) == 0, cols > 1, ts.columnPercents.count == cols, ts.columnPercents.values.reduce(0, +) <= 100.5, let base = widths[c.table] {
                    let room = _contentFitRoom(c.table, base, document, _cellInsets(c.table, document).left + _cellInsets(c.table, document).right)
                    widths[c.table] = _pctColumns(c.table, Array(repeating: room / Double(cols), count: cols), ts, document)
                }
                // (Its cells' shares speak for it all the same: sa2 be63fe36's form tables have no grid.)
                if let ts = document.tableStyles[c.table], !ts.fixedLayout, (ts.cellSpacing ?? 0) == 0, _columnPreview[c.table] == nil, !_nestedInFixedTable,
                   let out = _pctOverHundred(c.table, count: cols, ts: ts, width: width, document: document) { widths[c.table] = out }
            }
        }
        // (A spaced table's columns are its boxes' widths so far; each slot is its box and the gap round it: 2s, and s more at the
        // table's first and last column, the padding of a cell taking the rest. Lab tbauto.)
        if theme.wordRules, RichTextTheme.wordWindowsPages {
            for (table, w) in widths {
                guard let ts = document.tableStyles[table], let sp = ts.cellSpacing, sp > 0, ts.columnPercents.isEmpty, _columnPreview[table] == nil, w.count > 0 else { continue }
                RuleTrace.hit("spaced-table-slot-is-box-and-gap")
                let gap = 2 * _px(sp)
                widths[table] = w.enumerated().map { $0.element + gap + ($0.offset == 0 ? _px(sp) : 0) + ($0.offset == w.count - 1 ? _px(sp) : 0) }
            }
        }
        // (A cell is laid out by its own column's edge and width alone (`_blk0`): when an autofit table's widths move
        // at a key, a cell whose edge and width come out as it was laid out with keeps its lines. Typing in one column
        // used to set every cell of the table again: 970 cells a key in zh-12f87285.)
        let changed = widths.keys.filter { _columnWidths[$0] != widths[$0] }.sorted()
        _columnWidths = widths
        for table in changed {
            let w = widths[table] ?? [], left = _tableLeft(table, document)
            // (W-PERF-20: from a clean row two pages past the screen, a cell keeps its old lines until `settleStep`.)
            let cut = _deferCut(table, document)
            for i in _tableParagraphs[table] ?? [] { _refitCell(i, table, w, left, document, deferFrom: cut) }
        }
    }

    /// One cell of a table whose column widths moved: kept where its lines cannot have changed, left to settle from
    /// `deferFrom` on, or set again (its painter dropped).
    func _refitCell(_ i: Int, _ table: String, _ w: [Double], _ left: Double, _ document: RichDocument, deferFrom: Int) {
        if !_deferred.isEmpty { _deferred.remove(i) }
        if let c = document.paragraphs[i].cell, i < _cells.count, let had = _cells[i], _painters[i] != nil, had.table == table,
           had.column == c.column, had.span == c.span, c.column < w.count,
           had.colWidth == w[c.column ..< min(w.count, c.column + c.span)].reduce(0, +) {
            let colLeft = left + w.prefix(c.column).reduce(0, +)
            if had.colLeft == colLeft { return }
            // (Moved but as wide: its lines are the same, set across by the move. Not a cell with a picture or a
            // box in it, which may stand against the page, nor one set down its height.)
            let p = document.paragraphs[i]
            func textLeft(_ x: Double, _ k: (pad: Double, own: Double, list: Double?)) -> Double {
                let l = x + k.pad + k.own
                return k.list.map { l + $0 } ?? l
            }
            if p.image == nil, p.inlineImages.isEmpty, had.direction == .horizontal, i < _textLeft.count,
               let k = had.textLeftParts, textLeft(had.colLeft, k) == _textLeft[i] {
                _textLeft[i] = textLeft(colLeft, k)
                _cells[i]!.colLeft = colLeft
                return
            }
        }
        // (Left to settle: decided before `_keepAtWidth`, which sets the painter to the new width.)
        if i >= deferFrom, i < _painters.count, _painters[i] != nil, document.paragraphs[i].cell?.table == table {
            _deferred.insert(i)
            return
        }
        if let c = document.paragraphs[i].cell, i < _cells.count, let had = _cells[i], _painters[i] != nil, had.table == table,
           had.column == c.column, had.span == c.span, c.column < w.count,
           _keepAtWidth(i, document, had, colLeft: left + w.prefix(c.column).reduce(0, +),
                        colWidth: w[c.column ..< min(w.count, c.column + c.span)].reduce(0, +)) {
            return
        }
        _painters[i]?.dispose()
        _painters[i] = nil
        _firstDirty = min(_firstDirty ?? i, i)
        _lastDirty = max(_lastDirty, i)
    }

    /// A cell whose column's width changed keeps its lines where they cannot depend on the width: an empty paragraph,
    /// or one line that fits the new width whole, set from the left, centred or to the right (it moves across with the box);
    /// or several lines set from the left, centred or to the right that break at the same characters at the new width (W-PERF-23). Its text edge, width and painter's box follow the
    /// column. (Typing in one column of an autofit table moves every column's width at each key: zh-12f87285 set 776
    /// cells again a key, 300 of them empty.)
    func _keepAtWidth(_ i: Int, _ document: RichDocument, _ had: _CellGeo, colLeft: Double, colWidth: Double) -> Bool {
        let p = document.paragraphs[i]
        guard p.image == nil, p.inlineImages.isEmpty, had.direction == .horizontal, i < _textWidth.count, let painter = _painters[i],
              p.style.alignment == .left || p.style.alignment == .center || p.style.alignment == .right, !p.style.rightToLeft, p.style.list == nil,
              _hyphenPoints[i] == nil, _hyphenShown[i] == nil,
              let k = had.textLeftParts, k.list == nil, had.colLeft + k.pad + k.own == _textLeft[i],
              !p.text.utf16.contains(where: { $0 == 0x09 || $0 == 0xAD || $0 == 0xFFFC }) else { return false }
        let lines = painter.computeLineMetrics()
        guard let right = had.textRight, let wasSlack = had.boxSlack, let tie = had.tie, let span = had.keepSpan?.entry,
              painter.text === span.result.0,
              max(1, had.colWidth - k.pad - had.pad.right - k.own - right) == _textWidth[i], painter.width == _textWidth[i] + wasSlack
        else { return false }
        if lines.count > 1 {
            // (Several lines: kept only where nothing past the engine's breaking weighs a line against the width — no
            // first line set in, nothing beside it or paired, no ruby widening, no underlined spaces held, no Korean
            // or Thai pass. The East Asian line-end fit is asked again below, at the new width.)
            guard theme.wordRules, painter.lineIndents.allSatisfy({ $0.left == 0 && $0.right == 0 }),
                  RichLayout._pairedLines[ObjectIdentifier(painter)] == nil, i < _besideLead.count, _besideLead[i] == 0, !_besideRightSide[i],
                  _besideRightAt[i] == nil, _boxFirstLineShift[i] == 0, firstLineIndent(p, at: i, document) == 0,
                  _rubyWiden[i]?.isEmpty ?? true,
                  !(document.underlinesTrailingSpaces && p.text.utf16.contains(0x20) && p.runs.contains { $0.style.underline }),
                  !p.text.utf16.contains(where: { $0 >= 0xAC00 && $0 <= 0xD7A3 || $0 >= 0x0E00 && $0 <= 0x0E7F })
            else { return false }
        }
        let textWidth = max(1, colWidth - k.pad - had.pad.right - k.own - right)
        let starts = lines.count > 1 ? _lineStarts(painter, _map(i), count: p.text.utf16.count) : []
        guard textWidth > 1, lines.count > 1 || painter.maxIntrinsicWidth <= textWidth, span.holds(at: textWidth, in: document) else { return false }
        // (The slack as `_q3` decides it at the new room, in twips as it takes it.)
        let tw = { (px: Double) -> Int in Int((px / self._px(1) * 20).rounded()) }
        let slack = theme.wordRules ? _px(tie.slack(w: tw(textWidth + k.own + right))) : 0
        // (The same line in the new box, or it is laid out again: the caller disposes of the painter.)
        if p.style.alignment == .left {
            painter.layout(minWidth: textWidth + slack, maxWidth: textWidth + slack)
        } else {
            // (Laid out again by the engine, not moved: see `layoutAfresh`.)
            painter.layoutAfresh(minWidth: textWidth + slack, maxWidth: textWidth + slack)
        }
        let now = painter.computeLineMetrics()
        // (Centred or set right, the line moves across with the box's new width, as the painter sets it: half the
        // change or all of it. Its own width and height stay: zh-505b9619's figures, 671 of the 1,335 cells a key.)
        let moved = (textWidth + slack) - (_textWidth[i] + wasSlack)
        let shift = p.style.alignment == .center ? moved / 2 : p.style.alignment == .right ? moved : 0
        guard now.count == lines.count, lines.count <= 1 || _lineStarts(painter, _map(i), count: p.text.utf16.count) == starts, zip(now, lines).allSatisfy({ abs($0.left - ($1.left + shift)) < 0.01 && $0.width == $1.width && $0.baseline == $1.baseline && $0.height == $1.height }) else { return false }
        // (The same lines at the new width, and the line-end fit still finds nothing to hang or squeeze there.)
        if lines.count > 1, !_fitEastAsianLines(p, at: i, document, textWidth: textWidth, first: painter, leadWidth: 0).isEmpty { return false }
        _textLeft[i] = colLeft + k.pad + k.own
        _textWidth[i] = textWidth
        _cells[i]!.colLeft = colLeft
        _cells[i]!.colWidth = colWidth
        _cells[i]!.boxSlack = slack
        return true
    }

    /// Word's vertical writing: a line of the cell's text, laid out
    /// across and turned a quarter by the caller, drawn a character at a
    /// time, each ideograph turned back upright in the box it has on the
    /// line — so they stack down the cell a character's advance apart,
    /// as Word's print has zh-2b955411's "评估目的". Only a paragraph of
    /// East Asian characters (and spaces) is drawn so; false leaves any
    /// other to be painted turned, as its Latin letters are in Word.
    /// Set `distribute` (`w:jc` distribute), the first character starts
    /// the line and the last ends it, the rest evenly between: Word's
    /// "经济行为类型" down a 77.3pt cell, 13.64pt apart at 9pt.
    /// The marks Word sets in their vertical forms down a vertical line
    /// (Unicode's CJK compatibility forms, U+FE10 to U+FE44). Word's
    /// prints of tbRlV cells hold "︑", "︐", "︵" and "︶" where the files
    /// have "、", "，", "（" and "）" (zh-b0401810's "职业资格证书︑职业技能…",
    /// zh-cec9d337, zh-e49d7943, zh-65e6c317, zh-74b34f3b); the rest
    /// follow the same table.
    static let _verticalForms: [Unicode.Scalar: Unicode.Scalar] = [
        "，": "\u{FE10}", "、": "\u{FE11}", "。": "\u{FE12}", "：": "\u{FE13}", "；": "\u{FE14}",
        "！": "\u{FE15}", "？": "\u{FE16}", "〖": "\u{FE17}", "〗": "\u{FE18}", "…": "\u{FE19}",
        "‥": "\u{FE30}", "—": "\u{FE31}", "–": "\u{FE32}", "＿": "\u{FE33}",
        "（": "\u{FE35}", "）": "\u{FE36}", "｛": "\u{FE37}", "｝": "\u{FE38}", "〔": "\u{FE39}", "〕": "\u{FE3A}",
        "【": "\u{FE3B}", "】": "\u{FE3C}", "《": "\u{FE3D}", "》": "\u{FE3E}", "〈": "\u{FE3F}", "〉": "\u{FE40}",
        "「": "\u{FE41}", "」": "\u{FE42}", "『": "\u{FE43}", "』": "\u{FE44}",
    ]

    /// How far down its box Word sets a mark's vertical form, in ems: its
    /// ink, which the form keeps to one side of its square, comes out
    /// about the middle of the character's place. Word's prints in
    /// Microsoft YaHei: "︑" 5.9pt under its place at 10.56pt
    /// (zh-b0401810), "︐" 6.2 under and "︵" / "︶" 2.3 over and under
    /// at 12 (zh-cec9d337, zh-e49d7943). Ours stood in the square, and
    /// "︑" and "︐" missed their lines. Other forms are not measured.
    static let _verticalFormDrop: [Unicode.Scalar: Double] = [
        "\u{FE10}": 0.52, "\u{FE11}": 0.56, "\u{FE35}": -0.19, "\u{FE36}": 0.19,
    ]

    /// The style an upright ideograph's own one-glyph painter takes from its run: its shading is left to the line (Word shades the
    /// glyph's cell, the advance by the line's width; the glyph's own painter shades a box as tall as its line along the flow, which
    /// lay over the glyph before it: ja-b852b9029c's white-shaded 20pt heading, every glyph but the last cut in half).
    /// Whether an upright glyph's painter keeps the run's shading on its own box (it does not under Word's rules).
    public static func uprightGlyphKeepsShading(wordRules: Bool) -> Bool { !wordRules }

    static func uprightGlyphStyle(_ style: TextStyle?, wordRules: Bool, vertMark: Bool = false) -> TextStyle? {
        let shaded = wordRules && (style?.backgroundColor != nil || style?.background != nil)
        return style?.copyWith(backgroundColor: shaded ? Color(0x00000000) : nil, letterSpacing: 0, baselineShift: 0,
                               fontFeatures: vertMark ? (style?.fontFeatures ?? []) + [FontFeature("vert")] : nil)
    }

    /// (`mixed`: what is not an ideograph is drawn too, turned with the
    /// line as Word's `eaVert` sets Latin text — zh-6d402586's "(" and its
    /// spaces lie on their sides between upright ideographs in Word's
    /// print. A vertical cell's too: zh-74b34f3b's tbRlV "東引鄉活動中心
    /// 2樓" keeps its ideographs upright and lays the "2" on its side,
    /// where its "2" had turned ours whole.)
    func _paintUpright(_ painter: TextPainter, at origin: Offset, _ canvas: Canvas, distribute: Bool = false, justify: Bool = false, mixed: Bool = false, centred: Bool = false, rubyShifts: [(from: Int, to: Int, shift: Double)] = [], baselineShift: Double = 0) -> Bool {
        guard let root = painter.text else { return false }
        let text = Array(root.toPlainText(includeSemanticsLabels: false, includePlaceholders: true).utf16)
        // (※ ☆ ★ stand upright in a Japanese face's column — dx2 934bd3e5's Meiryo — and lie on their side in
        // a Chinese one: zh-6e7ff836's 新細明體 "※".)
        var japaneseMarks = false
        func wide(_ u: UInt16) -> Bool { (u >= 0x2E80 && !(u >= 0xD800 && u <= 0xDFFF) && u != 0xFFFC) || japaneseMarks && (u == 0x203B || u == 0x2605 || u == 0x2606) }
        func blank(_ u: UInt16) -> Bool { u == 0x20 || u == 0x200B || u == 0x2060 || u == 0xFEFF || u == 0x3000 }
        guard text.contains(where: wide), mixed || text.allSatisfy({ wide($0) || blank($0) }) else { return false }
        // The style each offset is set in, the spans' own over those
        // they are in.
        var styles: [TextStyle?] = []
        func walk(_ span: InlineSpan, _ inherited: TextStyle?) {
            guard let t = span as? TextSpan else {
                styles.append(inherited)
                return
            }
            let own = inherited.map { $0.merge(t.style) } ?? t.style
            if let s = t.text { styles.append(contentsOf: repeatElement(own, count: s.utf16.count)) }
            for child in t.children ?? [] { walk(child, own) }
        }
        walk(root, nil)
        guard styles.count == text.count else { return false }
        japaneseMarks = styles.contains { s in
            let f = (s?.debugLabel ?? s?.fontFamily ?? "").lowercased()
            return ["meiryo", "メイリオ", "ms mincho", "ms gothic", "ＭＳ", "yu mincho", "yu gothic", "游"].contains { f.containsSubstring($0) }
        }
        let shown = text.indices.filter { wide(text[$0]) }
        // (PowerPoint's one or two digits beside an ideograph stand upright, side by side, in a place laid in `_span`: painted last.)
        let digitRuns = theme.wordRules ? [] : Self.uprightDigitRuns(text)
        let inDigitRun = Set(digitRuns.flatMap { Array($0) })
        if mixed {
            // The rest on its side, where the line set it, on its baseline.
            let lines = painter.computeLineMetrics()
            for k in text.indices where !wide(text[k]) && !blank(text[k]) && !inDigitRun.contains(k) && !(text[k] >= 0xD800 && text[k] <= 0xDBFF && k + 1 < text.count && wide(text[k + 1])) {
                guard let box = painter.getBoxesForSelection(TextSelection(baseOffset: k, extentOffset: k + 1)).first else { continue }
                let unit = text[k]
                let end = (unit >= 0xD800 && unit <= 0xDBFF && k + 1 < text.count) ? k + 2 : k + 1
                let piece = String(decoding: text[k ..< end], as: UTF16.self)
                let glyph = TextPainter(text: TextSpan(text: piece, style: styles.indices.contains(k) ? styles[k]?.copyWith(letterSpacing: 0) : nil), textDirection: .ltr)
                glyph.layout()
                let mid = (box.top + box.bottom) / 2
                let baseline = lines.first(where: { mid >= $0.baseline - $0.ascent - 0.5 && mid <= $0.baseline + $0.descent + 0.5 })?.baseline ?? box.bottom
                glyph.paint(canvas, Offset(origin.dx + box.left, origin.dy + baseline - glyph.computeDistanceToActualBaseline(.alphabetic)))
                glyph.dispose()
            }
        }
        // (Each ideograph centred across the line on the tallest one
        // beside it, not on its own run's box: zh-74b34f3b's tbRlV
        // "東引鄉活動中心2樓", 16pt with a 20pt "樓", is one column down
        // the middle in Word's print, every character 79.4pt across;
        // ours set the 16pt ones 1.6pt to the side of the "樓".)
        let ownBoxes = shown.map { painter.getBoxesForSelection(TextSelection(baseOffset: $0, extentOffset: $0 + 1)).first }
        func tallestBox(_ box: TextBox) -> TextBox {
            var tallest = box
            // (Overlapping by more than half, and taller by more than
            // rounding: exact-height lines overlap their neighbours by a
            // sliver, and equal boxes differing in the last bit made
            // every character take the next column's place — zh-264d7516.)
            let half = (box.bottom - box.top) / 2
            for case let other? in ownBoxes where min(other.bottom, box.bottom) - max(other.top, box.top) > half
                && other.bottom - other.top > tallest.bottom - tallest.top + 0.01 { tallest = other }
            return tallest
        }
        func across(_ box: TextBox) -> Double { let t = tallestBox(box); return (t.top + t.bottom) / 2 }
        // (Each column on by half its first character's letter spacing, as
        // the engine set lines until skia-no-line-spacing-shift took that
        // out — what the places below were measured against: zh-b0401810's
        // spaced "职业资格证书…", and zh-f2835e26's "综 合 实 力" (36 and 33
        // twips), which stood 2pt high in Word's print without it.)
        // (Not where the engine set the line centred or to the right with
        // room to spare: there its alignment replaced that shift — Skia's
        // TextLine::format assigns it — and zh-b0401810's centred
        // "职业资格证书…" (51 twips) never had it.)
        let lineMetrics = painter.computeLineMetrics()
        func lead(_ k: Int) -> Double {
            let start = painter.getLineBoundary(TextPosition(offset: k)).start
            if painter.textAlign == .center || painter.textAlign == .right || painter.textAlign == .end,
               let line = lineMetrics.first(where: { m in
                   let b = painter.getLineBoundary(TextPosition(offset: k))
                   return painter.getLineBoundary(painter.getPositionForOffset(Offset(m.left + 0.01, m.baseline))).start == b.start
               }), line.width < painter.width - 0.01 { return 0 }
            return (styles.indices.contains(start) ? styles[start]?.letterSpacing ?? 0 : 0) / 2
        }
        // (A ruby's base stands level with the text raised beside it: only that text carries the line's baseline
        // shift, and a run without one in such a line takes it across the column, not along it: dx2 ee0b468e.)
        func sharedShift(_ k: Int) -> Double {
            guard styles.indices.contains(k), (styles[k]?.baselineShift ?? 0) == 0 else { return 0 }
            let line = painter.getLineBoundary(TextPosition(offset: k))
            for j in line.start ..< min(line.end, styles.count) where j != k {
                // (A superscript's own shift is its alone, in a smaller size: dx2 934bd3e5's "※１" raised 3.7pt beside Meiryo
                // does not take the ideographs of its column with it; Word's print keeps them on the grid.)
                if let b = styles[j]?.baselineShift, b != 0, wide(text[j]),
                   !((styles[j]?.fontSize ?? 0) < (styles[k]?.fontSize ?? 0) - 0.5) { return b }
            }
            return 0
        }
        // (A Japanese face's column stands on the middle of Word's own line for it, set in the grid slot: that
        // middle is the face's baseline less half its line, the way `lineMiddle` has it for a picture. dx2 934bd3e5's
        // Meiryo columns stood 1.1pt to the side of Word's, MS Mincho's in 4427518d and ee0b468e 0.8pt: the stand-in's
        // own box has its own ascent and descent.)
        // (A column with a ruby in it is laid at its full width and its glyphs are set across it by the ruby's overflow share
        // at paint, not by an engine baseline shift, which grows the line by the shift: lab rgrid, Word's ruby column is 2 pitches whatever the spacing.)
        func rubyColumnShift(_ k: Int) -> Double {
            guard !rubyShifts.isEmpty, styles.indices.contains(k) else { return 0 }
            let line = painter.getLineBoundary(TextPosition(offset: k))
            return rubyShifts.first(where: { $0.from < line.end && $0.to > line.start })?.shift ?? 0
        }
        // (Word for Windows stands every face's upright character on that middle, Chinese ones too: lab turnpad3's tbRlV SimSun 11
        // column stood 0.9 to 1.0 pt to the side of Word's in all six places from the box's middle, and within 0.2 pt from this
        // (dx2 zh-b0401810 +217 lines, zh-32f4ad9f +13). The Kai faces keep their own 0.085 em past the box's middle, measured on
        // zh-74b34f3b and zh-6e7ff836's DFKai-SB, which this set 0.45 to 0.65 pt the other side of Word's. A character beside a
        // taller one takes the taller one's middle: zh-74b34f3b's 16pt beside a 20pt "樓".)
        func acrossFace(_ box: TextBox, _ em: Double, _ k: Int) -> Double? {
            guard let st = styles[k] else { return nil }
            let fam = st.debugLabel ?? st.fontFamily ?? ""
            let low = fam.lowercased()
            let japanese = ["meiryo", "メイリオ", "ms mincho", "ms gothic", "ＭＳ", "明朝", "yu mincho", "yu gothic", "游"].contains(where: { low.containsSubstring($0) })
            let kai = fam.containsSubstring("楷") || low.containsSubstring("dfkai") || low.containsSubstring("kaiti")
            guard japanese || theme.wordRules && RichTextTheme.wordWindowsPages && !kai,
                  let face = theme.faceResolver?(fam, true) else { return nil }
            let bold = st.fontWeight.map { $0.value >= 600 } ?? false
            guard let t = (bold ? face.boldBaseline : nil) ?? face.baseline,
                  let natural = (bold ? face.boldHeight : nil) ?? face.naturalHeight else { return nil }
            let mid = (box.top + box.bottom) / 2
            guard let line = lineMetrics.first(where: { mid >= $0.baseline - $0.ascent - 0.5 && mid <= $0.baseline + $0.descent + 0.5 }) else { return nil }
            let tallest = tallestBox(box)
            let size = japanese || box.bottom - box.top < 0.01 ? em : em * (tallest.bottom - tallest.top) / (box.bottom - box.top)
            // (The run's own baseline shift moves its box across the line, which `across` has; this took the line's own place without it.)
            return line.baseline - (t - natural / 2) * size + (st.baselineShift ?? 0)
        }
        func acrossC(_ box: TextBox, _ em: Double, _ k: Int) -> Double { acrossFace(box, em, k) ?? across(box) }
        for (n, k) in shown.enumerated() {
            guard var box = ownBoxes[n],
                  let ch = Unicode.Scalar(text[k]) else { continue }
            if distribute, shown.count > 1 {
                let advance = box.right - box.left
                let left = Double(n) * (painter.width - advance) / Double(shown.count - 1)
                box = TextBox(fromLTRBD: left, box.top, left + advance, box.bottom, box.direction)
            }
            // (A justified paragraph's full columns spread over the
            // width, the last one not: zh-264d7516's tbRlV "被征地农户人员信息"
            // in a 33pt cell, two to a column 16.2pt apart in Word's print.)
            if justify, !distribute {
                let first = painter.getLineBoundary(TextPosition(offset: k)).start
                let mates = shown.filter { painter.getLineBoundary(TextPosition(offset: $0)).start == first }
                if mates.count > 1, let at = mates.firstIndex(of: k), shown.last.map({ painter.getLineBoundary(TextPosition(offset: $0)).start != first }) ?? false {
                    let head = ownBoxes[shown.firstIndex(of: mates[0]) ?? n]
                    let advance = head.map { $0.right - $0.left } ?? box.right - box.left
                    let left = Double(at) * (painter.width - advance) / Double(mates.count - 1)
                    box = TextBox(fromLTRBD: left, box.top, left + advance, box.bottom, box.direction)
                }
            }
            // (DFKai-SB has no vertical forms: Word's prints of its tbRlV
            // columns hold the plain "、" at the plain step, none of
            // U+FE10 to FE19 — zh-74b34f3b's "會議、研習、喜宴", where the
            // drop below stood ours 9pt low.)
            let family = styles[k]?.debugLabel ?? styles[k]?.fontFamily ?? ""
            let plain = family.containsSubstring("楷") || family.lowercased().containsSubstring("dfkai") || family.lowercased().containsSubstring("kaiti")
            // (Meiryo and the other Japanese faces carry their own vertical marks in place: Word's print of
            // dx2 934bd3e5 sets "、" right after its character, where the YaHei drop stood it 5.7pt low. Its text
            // layer holds the plain "、" "「" "。", the face's vert feature drawing the vertical shape, where
            // the Chinese faces' prints hold U+FE10..FE44 themselves: so a Japanese face draws the plain
            // mark with vert, and the PDF's text is the plain mark too.)
            // (The fullwidth "ＭＳ" is lowercased too, as the family is: ja-4d99f560bb p14 "ＭＳ Ｐゴシック" never matched, and its eaVert comma, brackets drew as the Chinese forms, 5.6pt wide where Word has the plain marks in full slots.)
            // (MS P Gothic and MS P Mincho are the proportional siblings of MS Gothic and MS Mincho: the same face's vert forms.)
            let japanese = ["meiryo", "メイリオ", "ms mincho", "ms gothic", "ms pgothic", "ms pmincho", "ＭＳ".lowercased(), "yu mincho", "yu gothic", "游"].contains { family.lowercased().containsSubstring($0) }
            let form = plain || japanese ? ch : (Self._verticalForms[ch] ?? ch)
            let vertMark = japanese && !plain && Self._verticalForms[ch] != nil
            // (Its own advance, without the run's letter spacing: that
            // follows it — below.)
            // (A baseline shift moves the line's box across the column, which `across` has; the glyph stood
            // upright takes none of it along the column, so its own is dropped: dx2 ee0b468e's ruby paragraph.)
            let glyph = TextPainter(text: TextSpan(text: String(Character(form)), style: Self.uprightGlyphStyle(styles[k], wordRules: theme.wordRules, vertMark: vertMark)), textDirection: .ltr)
            glyph.layout()
            // (Its em square centred in its box — the square stands 0.88
            // em over the baseline and 0.12 under it — not its line, which
            // an exact line height makes far taller than the character,
            // with the character low in it: zh-2b955411's 28pt lines set
            // "评估目的" 5pt below Word's.)
            let em = styles[k]?.fontSize ?? 14
            // (A 標楷體 column stands 0.085 em further toward the line's
            // start than the square centred in its box: lab vlab1, a 12 pt
            // column 1.0 to 1.1 pt left of ours at every exact, auto and
            // aligned line, 10 to 20 pt scaling with the size; zh-20c1d74a's
            // 0.95 pt.)
            let middle = glyph.computeDistanceToActualBaseline(.alphabetic) - 0.38 * em
            canvas.save()
            // (A mark's vertical form further down its box or up it, as
            // Word sets it: `_verticalFormDrop`.)
            // (At the start of its place, the letter spacing after it, as
            // Word sets a spaced run: zh-b0401810's "职业资格证书…" (51
            // twips, 15.6pt apart) stands 2.55pt higher in Word's print —
            // half its spacing — than ours, centred in each place, did.)
            // (A centred DFKai-SB column — the 1.3 line the face is set in — stands 0.11 em higher in Word's
            // print than the places it is set in, zh-74b34f3b's 16pt
            // "東引鄉活動中心2樓" 1.8pt: windows' measurement.)
            let higher = centred && abs((styles[k]?.height ?? 0) - 1.3) < 0.001 ? 0.11 * em : 0
            // (A Japanese face's proportional place, narrower than its square, takes the glyph from the place's start, not centred
            // on it: ja-4d99f560bb p14's eaVert "報酬，状態（セン…" in MS P Gothic, where the comma and the bracket stood 3 to 4pt up
            // over the character before them, Word's print has them at the place's start.)
            let along = box.left + (japanese && !plain ? glyph.width : min(box.right - box.left, glyph.width)) / 2 + lead(k) - higher
            // (Slides, where the face table holds no baseline for the face: PowerPoint sets an upright ideograph half the face's hhea
            // lineGap further toward the column's left than the square centred in its box, and (win ascent - hhea ascent) further down it.
            // Yu Gothic is the face with both: hhea lineGap 1024/2048 and win ascent 2017 (Regular) / 2024 (Bold) over hhea 1802, so 0.25 em
            // across and 0.105 / 0.108 em along. Meiryo, MS Gothic/PGothic/Mincho, HGMaruGothicMPRO and Malgun have win = hhea and no gap, so
            // zero, as printed (vertical tables cjk-vertical-20261122; 9047d9e7 p6, 5df7b42e, 998cb8cc, b993c440, 5bdba90e).)
            // (Slides: the column's own line, `theme.uprightColumn`: the glyph is centred in win ascent + descent + 0.2 em from the column's
            // right edge and stands (win ascent - 0.876 em) lower than the engine's unshifted place, as printed in lab vface 2026-11-22.)
            let column: (ascent: Double, line: Double)? = theme.wordRules || !uprightIdeographs ? nil : styles[k].flatMap { st in
                // (The label of a merged style reads "(Arial).merge(...)": its own face is the name inside the first parentheses.)
                var f = (st.debugLabel ?? st.fontFamily ?? "")
                while f.hasPrefix("(") { f = String(f.dropFirst()) }
                if let close = f.firstIndex(of: ")") { f = String(f[..<close]) }
                return theme.uprightColumn?(f, (st.fontWeight?.value ?? 400) >= 600)
            }
            var columnAcross = acrossC(box, em, k)
            if let column {
                // (The column stands (win ascent + descent + 0.2 em) wide from the frame's edge, which the paragraph's own baseline move (`baselineShift`, the face's descent share) must not shift: SimSun and MS Gothic stood 1.4 pt, DFKai 0.5 pt, Yu -0.8 pt off it in lab vface; with the line spacing's own share, with the line spacing's own share, (percent - 1) em, as
                // leading that PowerPoint leaves on the far side (negative under 100%, zh-9047d9e7 p6 at 80%): lab vface (single spacing), and the 140%
                // columns of zh-2eea3e9832c7 p5 and zh-6cb9bf676218 p10, where leading kept on the near side set them 13 pt too far.)
                let mid = (box.top + box.bottom) / 2
                if let line = lineMetrics.first(where: { mid >= $0.baseline - $0.ascent - 0.5 && mid <= $0.baseline + $0.descent + 0.5 }) {
                    let leading = (line.ascent + line.descent) / 1.2 - em
                    columnAcross = line.baseline - line.ascent + leading + (column.line + 0.2) / 2 * em + (styles[k]?.baselineShift ?? 0) - baselineShift
                }
            }
            let yuAlong = column.map { $0.ascent - 0.876 } ?? 0
            canvas.translate(origin.dx + along + (japanese ? 0 : (Self._verticalFormDrop[form] ?? 0)) * em + yuAlong * em, origin.dy + columnAcross + rubyColumnShift(k) + (plain && column == nil && acrossFace(box, em, k) == nil ? 0.085 * em : 0) + sharedShift(k))
            canvas.rotate(-Double.pi / 2)
            glyph.paint(canvas, Offset(-glyph.width / 2, -middle))
            canvas.restore()
            glyph.dispose()
        }
        for g in digitRuns {
            let k = g.lowerBound
            var nb = g.lowerBound - 1, na = g.upperBound
            while nb >= 0, text[nb] == 0x200B || (text[nb] >= 0x30 && text[nb] <= 0x39) { nb -= 1 }
            while na < text.count, text[na] == 0x200B || (text[na] >= 0x30 && text[na] <= 0x39) { na += 1 }
            let near = nb >= 0 && wide(text[nb]) ? nb : na
            guard styles.indices.contains(k), near < text.count, wide(text[near]), let side = styles[near], let em = side.fontSize,
                  let box = painter.getBoxesForSelection(TextSelection(baseOffset: k, extentOffset: k + 1)).first else { continue }
            let glyph = TextPainter(text: TextSpan(text: String(decoding: text[g], as: UTF16.self), style: styles[k]?.copyWith(letterSpacing: 0)), textDirection: .ltr)
            glyph.layout()
            let family = side.debugLabel ?? side.fontFamily ?? ""
            let plain = family.containsSubstring("楷") || family.lowercased().containsSubstring("dfkai") || family.lowercased().containsSubstring("kaiti")
            // (The place's start, a square's half along it, on the baseline an ideograph's square has in its own place.)
            canvas.save()
            canvas.translate(origin.dx + box.left + em / 2 + lead(k), origin.dy + acrossC(box, em, near) + rubyColumnShift(k) + (plain && acrossFace(box, em, near) == nil ? 0.085 * em : 0) + sharedShift(k))
            canvas.rotate(-Double.pi / 2)
            // (Slides: the digit stands with its baseline a win ascent of ITS OWN face below the place's start, whatever the ideograph beside it:
            // print of lab vdig3, 7 faces to 0.1 pt, Segoe UI 30.1 pt, Arial 25.3, YaHei 29.7, MS Gothic 24.0 at 28 pt.)
            var baseline = 0.38 * em
            if !theme.wordRules, uprightIdeographs, let st = styles[k] {
                var f = (st.debugLabel ?? st.fontFamily ?? "")
                // (A merged style's label reads "(Arial).merge(...)": its own face is the name inside the first parentheses.)
                while f.hasPrefix("(") { f = String(f.dropFirst()) }
                if let close = f.firstIndex(of: ")") { f = String(f[..<close]) }
                if let asc = theme.uprightDigitAscent?(f, (st.fontWeight?.value ?? 400) >= 600) { baseline = asc * (st.fontSize ?? em) - 0.5 * em }
            }
            glyph.paint(canvas, Offset(-glyph.width / 2, baseline - glyph.computeDistanceToActualBaseline(.alphabetic)))
            canvas.restore()
            glyph.dispose()
        }
        return true
    }

    /// A sideways eaVert column's line: the text drawn as laid out, turned with the canvas, except its runs of digits, which are drawn
    /// upright, centred in the place `_span` made for them (the canvas is turned a quarter here: x runs down the column).
    func _paintSidewaysDigits(_ painter: TextPainter, at origin: Offset, _ canvas: Canvas) -> Bool {
        guard !theme.wordRules, let root = painter.text else { return false }
        let text = Array(root.toPlainText(includeSemanticsLabels: false, includePlaceholders: true).utf16)
        var styles: [TextStyle?] = []
        func walk(_ span: InlineSpan, _ inherited: TextStyle?) {
            guard let t = span as? TextSpan else { styles.append(inherited); return }
            let own = inherited.map { $0.merge(t.style) } ?? t.style
            if let s = t.text { styles.append(contentsOf: repeatElement(own, count: s.utf16.count)) }
            for child in t.children ?? [] { walk(child, own) }
        }
        walk(root, nil)
        guard styles.count == text.count else { return false }
        let runs = Self.uprightDigitRuns(text, alone: true)
        guard !runs.isEmpty, let rest = _clearedPainter(painter, runs, key: 7) else { return false }
        rest.paint(canvas, origin)
        for g in runs {
            guard let first = painter.getBoxesForSelection(TextSelection(baseOffset: g.lowerBound, extentOffset: g.lowerBound + 1)).first,
                  let last = painter.getBoxesForSelection(TextSelection(baseOffset: g.upperBound - 1, extentOffset: g.upperBound)).first else { continue }
            let glyph = TextPainter(text: TextSpan(text: String(decoding: text[g], as: UTF16.self), style: styles[g.lowerBound]?.copyWith(letterSpacing: 0)), textDirection: .ltr)
            glyph.layout()
            // (Across the column it stands where the ideograph beside it does: the digit's own stand-in face has a line box of its own.)
            var nb = g.lowerBound - 1, na = g.upperBound
            while nb >= 0, text[nb] == 0x200B || (text[nb] >= 0x30 && text[nb] <= 0x39) { nb -= 1 }
            while na < text.count, text[na] == 0x200B || (text[na] >= 0x30 && text[na] <= 0x39) { na += 1 }
            let near = nb >= 0 && text[nb] >= 0x2E80 ? nb : na
            let across = near < text.count ? painter.getBoxesForSelection(TextSelection(baseOffset: near, extentOffset: near + 1)).first : nil
            canvas.save()
            canvas.translate(origin.dx + (first.left + last.right) / 2, origin.dy + ((across ?? first).top + (across ?? first).bottom) / 2)
            canvas.rotate(-Double.pi / 2)
            glyph.paint(canvas, Offset(-glyph.width / 2, -glyph.height / 2))
            canvas.restore()
            glyph.dispose()
        }
        return true
    }

    /// A cell's paragraph stacked (PowerPoint's `wordArtVert`): every character upright, one to a square place
    /// 1.414 em on a side, down the cell and then on to the next column to its right when the cell's height
    /// is spent. PowerPoint's print of lo-tcPr-vert-roundtrip: 18pt "Stacked text" in a 173pt row is six
    /// to a column, 25.45pt apart both ways, each letter centred in its place and a space holding one.
    func _paintStacked(_ i: Int, _ painter: TextPainter, _ c: _CellGeo, _ document: RichDocument, _ canvas: Canvas) -> Bool {
        guard let root = painter.text else { return false }
        let text = Array(root.toPlainText(includeSemanticsLabels: false, includePlaceholders: true).utf16)
        var styles: [TextStyle?] = []
        func walk(_ span: InlineSpan, _ inherited: TextStyle?) {
            guard let t = span as? TextSpan else { styles.append(inherited); return }
            let own = inherited.map { $0.merge(t.style) } ?? t.style
            if let s = t.text { styles.append(contentsOf: repeatElement(own, count: s.utf16.count)) }
            for child in t.children ?? [] { walk(child, own) }
        }
        walk(root, nil)
        guard styles.count == text.count, !text.isEmpty else { return false }
        let height = c.rowSpan > 1 ? c.turnedPart ?? c.rowHeight : c.ownRowHeight
        func rows(_ size: Double) -> Int { max(1, Int((height - c.pad.top - c.pad.bottom) / (1.414 * size) + 1e-6)) }
        // (The columns the cell's earlier paragraphs took: the next one starts beyond them.)
        var taken = 0
        for j in 0 ..< i {
            guard let o = _cells[j], o.table == c.table, o.row == c.row, o.column == c.column,
                  document.paragraphs[j].cell?.stackedUpright == true else { continue }
            let n = document.paragraphs[j].text.utf16.count
            let size = max(1, document.paragraphs[j].runs.first?.style.fontSize ?? 18)
            taken += max(1, (n + rows(size) - 1) / rows(size))
        }
        let firstSize = styles.first??.fontSize ?? 18
        var row = 0, column = taken
        var k = 0
        while k < text.count {
            let size = styles[k]?.fontSize ?? firstSize
            let pitch = 1.414 * size
            let perColumn = rows(size)
            if row >= perColumn { row = 0; column += 1 }
            let unit = text[k]
            let end = (unit >= 0xD800 && unit <= 0xDBFF && k + 1 < text.count) ? k + 2 : k + 1
            if unit != 0x20 && unit != 0x00A0 {
                let glyph = TextPainter(text: TextSpan(text: String(decoding: text[k ..< end], as: UTF16.self),
                                                       style: styles[k]?.copyWith(letterSpacing: 0)), textDirection: .ltr)
                glyph.layout()
                let left = c.colLeft + c.pad.left + Double(column) * pitch + pitch / 2 - glyph.width / 2
                let baseline = c.rowTop + c.pad.top + Double(row) * pitch + pitch / 2 + 0.54 * size
                glyph.paint(canvas, Offset(left, baseline - glyph.computeDistanceToActualBaseline(.alphabetic)))
                glyph.dispose()
            }
            row += 1
            k = end
        }
        return true
    }

    func _pctOverHundred(_ table: String, count: Int, ts: TableStyle, width: Double, document: RichDocument) -> [Double]? {
        // (A top-level table of 100% whose cells state shares adding to more than
        // 100%: lab pcttbl, Word's print. Each column asks for its share of the
        // whole table; the excess is taken from the LAST columns first, each down
        // to its narrowest content, then the first. 5000+5000 and 5000+2500 leave
        // the last column at its content, the first the rest; 2500+5000 leaves
        // 223/230 after the first is raised to its content.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, !_nestedBlock, ts.widthPercent == 100, ts.columnPercents.count == count,
           count > 1, ts.columnPercents.values.reduce(0, +) > 100.5 {
            // (A table whose text stands in from its edge by a margin the edge does not outdent by (no default table style: text 0.5pt in, edge on the margin)
            // is that much narrower than its two margins: dx2 8afcc2c4's 100% tables, right edge 0.5pt, not 1pt, past the text width.)
            let unoutdented = ts.textOutdent == 0 ? (ts.cellMarginLeft ?? 0) : 0
            let reach = (document.compatibilityMode ?? 12) >= 15 ? 0 : _px(max(0, (ts.cellMarginLeft ?? 5.4) + (ts.cellMarginRight ?? 5.4) - unoutdented))
            let total = width + reach - _px(max(0, ts.indent))
            let narrow = _pctColumns(table, Array(repeating: total / Double(count), count: count), {
                var s = ts; s.columnPercents = s.columnPercents.mapValues { _ in 0 }; return s
            }(), document)
            var out = (0 ..< count).map { total * (ts.columnPercents[$0] ?? 0) / 100 }
            var over = out.reduce(0, +) - total
            // (The columns that cannot give their whole excess go to their content; what is
            // left of it is taken from the ones before them in proportion to their shares:
            // sa2 be63fe36, four 46% columns of 472pt are 182.5/182.5/61/46 in Word's print.)
            for k in (0 ..< count).reversed() where over > 0 {
                let room = max(0, out[k] - narrow[k])
                if room >= over || k == 0 {
                    let before = (0 ... k).map { out[$0] }
                    let share = before.reduce(0, +)
                    if k > 0, share > 0 {
                        var left = over
                        for j in 0 ... k { let t = min(left, over * out[j] / share, max(0, out[j] - narrow[j])); out[j] -= t; left -= t }
                        over = left
                    } else { out[k] -= min(over, room); over -= min(over, room) }
                    break
                }
                out[k] -= room; over -= room
            }
            // (Every column down to its narrowest content and the room still short: all are scaled by one
            // factor to the room, as for twip cells, lab pctfit: sa2 be63fe36's eleven columns, narrowest
            // 44/47/39/34/46/43/44/46/44/44/55 pt in 482.8, are 43.7/47.0/39.0/34.5/45.3/42.5/44.2/45.5/43.3/43.5/54.3.)
            if over > 0.5, out.indices.allSatisfy({ out[$0] <= narrow[$0] + 0.01 }) {
                let sum = out.reduce(0, +)
                if sum > 0 { out = out.map { $0 * total / sum }; over = 0 }
            }
            if over <= 0.5 {
                RuleTrace.hit("pct-cells-over-100-last-columns-first")
                return out.indices.map { out[$0] <= narrow[$0] + 0.01 ? out[$0].rounded(.up) : out[$0].rounded(.down) }
            }
        }
        return nil
    }


    /// Word's re-fit of an autofit table (`w:tblLayout` autofit, the
    /// default), as office.md's "Autofit tables" has it (labs `at1`–`at5`,
    /// `sp1`, `sp2`, `cap*`): the saved grid is kept, as a fixed table's
    /// is, until a cell's narrowest setting — its longest piece that
    /// cannot part, with its margins and side indents — is wider than
    /// the columns it covers. Then that cell is exactly that wide, the
    /// other columns give way toward their own narrowest, and the table
    /// keeps its width while that suffices and grows past it when the
    /// narrowest need it (a span of 62 Courier "W"s: 479.5pt, its other
    /// column at one character and its margins). zh-0aac9d1a's first
    /// form: 34.6/187.6/110.5/156.4pt in Word's print, from a grid of
    /// 67.5/151.1/76.3/134.0, for its stamp line's 444pt piece.
    /// A spaced table of a stated share whose cells state shares of it
    /// (`TableStyle.columnPercents`): each such column its share of the
    /// table — the grid as scaled to the table's share — or what its
    /// cells' text needs, whole where they do not wrap; the rest of the
    /// width to the other columns, as the grid shares it among them.
    /// (Lab nt, Word for Mac — zh-045c5a75's article table, 85% with
    /// cells of 12% noWrap, 2% and auto, over a grid of 1375/146/7571
    /// that puts its first column at 15%: column 1 stands 54pt wide, 12%
    /// of its 450pt, in a one-row copy, and the text of column 3 from
    /// 127.2 where the grid's put it at 135.7; in the document, whose
    /// first column holds "第 9-1 條" unbroken, from 138.24.)
    func _pctColumns(_ table: String, _ base: [Double], _ style: TableStyle, _ document: RichDocument) -> [Double] {
        let total = base.reduce(0, +)
        guard total > 0, style.columnPercents.keys.allSatisfy({ $0 < base.count }) else { return base }
        let ins = _cellInsets(table, document)
        var need = Array(repeating: 0.0, count: base.count)
        for (i, p) in document.paragraphs.enumerated() {
            guard let c = p.cell, c.table == table, c.span == 1, c.column < base.count, style.columnPercents[c.column] != nil else { continue }
            // (Its text, its margins, and the cell spacing it gives up.)
            let sides = (c.padding.map { _px($0.left) + _px($0.right) } ?? ins.left + ins.right) + _px(style.cellSpacing ?? 0)
            let w = sides + (style.noWrapColumns.contains(c.column) ? _maxContent(i, p, document) : _minContent(i, p, document))
            need[c.column] = max(need[c.column], w)
        }
        var out = base
        var taken = 0.0
        for (k, share) in style.columnPercents {
            out[k] = (max(total * share / 100, need[k]) + 0.001).rounded(.up)
            taken += out[k]
        }
        let rest = (0 ..< base.count).filter { style.columnPercents[$0] == nil }
        let restBase = rest.reduce(0) { $0 + base[$1] }
        if rest.isEmpty, (style.cellSpacing ?? 0) == 0 { return out }
        guard !rest.isEmpty, restBase > 0, total - taken > 0 else { return base }
        for k in rest { out[k] = ((total - taken) * base[k] / restBase + 0.001).rounded(.down) }
        if Self.debugAutofit {
            let pt = theme.pixelsPerPoint * scale
            FileHandle.standardError.write(Data("pct columns \(table): \(base.map { ($0 / pt * 10).rounded() / 10 }) -> \(out.map { ($0 / pt * 10).rounded() / 10 })\n".utf8))
        }
        return out
    }

    /// Word for Windows (compat 15): each side of a column's least width is the larger of the cell
    /// margin and half the rule on that side (lab tfit: 0.5/1/2 pt rules and no margin grow the
    /// column 0.5/1/2 pt; with 5.4 pt margins nothing is added).
    @inline(never)
    func _autofitRuleRoom(_ table: String, _ document: RichDocument, _ padL: Double, _ padR: Double) -> Double {
        // (A spaced table's cells do not share their rules: each draws its own, whole, inside its box, so a column's least is
        // its cell margins and both rules more. dx2 8ba99a6d, 0.75pt rules and spacing: a column of one fixed width is 71.0pt in
        // Word's print, 1.5pt over its text and margins.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, let ts = document.tableStyles[table], (ts.cellSpacing ?? 0) > 0, ts.contentFit == true,
           ts.edges?.left ?? ts.borders {
            RuleTrace.hit("spaced-table-column-least-holds-both-whole-rules")
            return _px(ts.edgeWidths["left"] ?? ts.borderWidth ?? 0.5) + _px(ts.edgeWidths["right"] ?? ts.borderWidth ?? 0.5)
        }
        guard theme.wordRules, RichTextTheme.wordWindowsPages, (document.compatibilityMode ?? 0) >= 15,
              let ts = document.tableStyles[table], ts.cellSpacing == nil, ts.contentFit != true, ts.widthPercent == nil,
              ts.edges?.left ?? (ts.borders && !ts.bordersFromCells) else { return 0 }
        let l = ts.edgeWidths["left"] ?? ts.borderWidth ?? 0.5
        let r = ts.edgeWidths["right"] ?? ts.borderWidth ?? 0.5
        return max(0, _px(l / 2) - padL) + max(0, _px(r / 2) - padR)
    }

    /// The room a content-fitted table shares out (lab atcol1, Word for Windows): a share of the
    /// column is that share of the column plus both cell margins (50% of a 468pt column: 239.4 for
    /// 25%); a width in twips is that width; otherwise the column plus margins.
    @inline(never)
    func _contentFitRoom(_ table: String, _ base: [Double], _ document: RichDocument, _ margins: Double) -> Double {
        let room = _contentFitRoomUnspaced(table, base, document, margins)
        // (Cell spacing s is a gap of 2s round every cell's box, and a stated width is the box's: the room the boxes share is
        // the unspaced one less 2s a column, or, for a width the table states, that width less 2s a column and one more. Lab
        // tbauto t1..t8, Word for Windows, 0.12pt.)
        guard theme.wordRules, RichTextTheme.wordWindowsPages, let ts = document.tableStyles[table], let sp = ts.cellSpacing, sp > 0 else { return room }
        RuleTrace.hit("spaced-table-boxes-share-the-room-less-the-gaps")
        let gap = 2 * _px(sp)
        let statedWidth = ts.widthPercent == nil && document.compatibilityMode != nil && (ts.width ?? 0) > 0
        // (At compat 15 the boxes are n+1 gaps and the room is the unspaced one less the cells' own side rule b: lab tbauto3/4,
        // Word for Windows, 13 prints to 0.1pt; outset rules and a table frame change nothing.)
        let at15 = !statedWidth && ts.widthPercent == nil && (document.compatibilityMode ?? 0) >= 15
        var b = 0.0
        if at15, ts.edges?.left ?? ts.borders { b = _px(ts.edgeWidths["left"] ?? ts.borderWidth ?? 0.5) }
        return max(0, room - gap * Double(base.count) - (statedWidth || at15 ? gap : 0) - b)
    }

    @inline(never)
    func _contentFitRoomUnspaced(_ table: String, _ base: [Double], _ document: RichDocument, _ margins: Double) -> Double {
        // (Compat 15 lines the cell TEXT up with the margin, so a share is of the column alone: atcol3c15 100% is 468.1, not 478.9.)
        let flow = (_tableFlowWidth[table] ?? width) + ((document.compatibilityMode ?? 0) >= 15 && RichTextTheme.wordWindowsPages ? 0 : margins)
        guard let ts = document.tableStyles[table] else { return flow }
        // No compat mode (lab atcol4): a percentage share is of the column plus margins too (478.9 for 100% of 468), as at compat 14.
        if theme.wordRules, RichTextTheme.wordWindowsPages {
            if let pct = ts.widthPercent, pct > 0 { return flow * pct / 100 }
            if document.compatibilityMode != nil, let w = ts.width, w > 0 { return _px(w) }
        }
        return ts.widthPercent != nil ? base.reduce(0, +) : flow
    }

    static func _autofitDictionaryScript(_ u: UInt16) -> Bool {
        // (Thai is not one: in Word's autofit a Thai string with no space is ONE unbreakable piece, its minimum width the whole string; lab autofitth, 2026-11-15.)
        (u >= 0x0E80 && u <= 0x0EFF) || (u >= 0x1780 && u <= 0x17FF) || (u >= 0x1000 && u <= 0x109F)
    }

    /// Stated column widths (points) with each column whose narrowest content outgrows it raised to that, the rise
    /// taken from the other columns by their share of what they have over their own narrowest.
    func _raiseToNarrowest(_ table: String, _ stated: [Double], _ document: RichDocument) -> [Double] {
        let ins = _cellInsets(table, document)
        var need = Array(repeating: 0.0, count: stated.count)
        var holds = Set<Int>()   // columns with a no-wrap cell: they keep their stated width
        for k in _tableParagraphs[table] ?? [] {
            let q = document.paragraphs[k]
            guard let cc = q.cell, cc.table == table else { continue }
            guard cc.span == 1, cc.column < stated.count else { return stated }
            let sides = cc.padding.map { _px($0.left) + _px($0.right) } ?? ins.left + ins.right
            // (A column with a no-wrap cell gives up nothing to a column that outgrows its stated width: sa2 f6963ebe, noWrap
            // in columns 2 to 7 and not in the first, has Word's columns at the grid's, the first 21 pt narrower than its
            // cell says and the rest as stated, with "Ocio (ciber, comunidad)" wrapped in 64.5 pt. Only in a table with a stated
            // width: sa1 adfc07ea, auto width, wraps its noWrap header in Word.)
            let least = _minContent(k, q, document)
            if theme.wordRules, document.tableStyles[table]?.width != nil, let kept = cc.keptPropertiesXML, kept.containsSubstring("<w:noWrap"),
               !kept.containsSubstring("<w:noWrap w:val=\"0\"") && !kept.containsSubstring("<w:noWrap w:val=\"false\"") {
                holds.insert(cc.column)
            }
            need[cc.column] = max(need[cc.column], sides + least)
        }
        let grid = stated.map { _px($0) }
        var rise = 0.0
        var spare = Array(repeating: 0.0, count: grid.count)
        for i in grid.indices {
            if need[i] > grid[i] + 0.5 { rise += need[i] - grid[i] } else if !holds.contains(i) { spare[i] = max(0, grid[i] - need[i]) }
        }
        let spareSum = spare.reduce(0, +)
        guard rise > 0, spareSum > 0 else { return stated }
        let take = min(rise, spareSum)
        let px1 = _px(1)
        return grid.indices.map { i in
            if need[i] > grid[i] + 0.5 { return need[i] / px1 }
            return (grid[i] - take * spare[i] / spareSum) / px1
        }
    }

    func _autofit(_ table: String, _ base: [Double], _ document: RichDocument) -> [Double] {
        var cells: [_AutofitCell] = []
        var at: [Int: Int] = [:]   // (row, column) → its cell in `cells`
        var wholeNeed: [Int: Double] = [:]   // a noWrap column's whole text (Mac Word): see below
        // (In a table a share of its room wide: zh-8415d258's and zh-d0a207ac's,
        // of no width or a width in twips, fell 60 and 20 points with it.)
        let pctTable = document.tableStyles[table]?.widthPercent != nil
        let ins = _cellInsets(table, document)
        for i in _tableParagraphs[table] ?? [] {
            let p = document.paragraphs[i]
            guard let c = p.cell, c.table == table else { continue }
            guard c.column + c.span <= base.count else { return base }
            // (Turned text runs along the row, not across the column.)
            if c.textDirection != .horizontal {
                // (Word for Windows, labs vtcell3 and f42177d2: a turned cell's column
                // is at least one line high: a whole number of grid pitches
                // (Yu Gothic 12 pt on an 18 pt grid, 36 pt) and the cell's margins.
                // It is no narrower than that: f42177d2's first column 47.2 pt,
                // its grid 35.1.)
                guard theme.wordRules, RichTextTheme.wordWindowsPages, c.span == 1, !p.text.isEmpty else { continue }
                let vL = c.padding.map { _px($0.left) } ?? ins.left, vR = c.padding.map { _px($0.right) } ?? ins.right
                let v = vL + vR + _verticalCellLine(i, p, document)
                let vkey = c.row * 4096 + c.column
                if let k = at[vkey] { cells[k].min = max(cells[k].min, v); cells[k].whole = max(cells[k].whole, v); cells[k].max = max(cells[k].max, v) }
                else { at[vkey] = cells.count; cells.append(_AutofitCell(column: c.column, span: 1, min: v, whole: v, max: v, picture: false)) }
                continue
            }
            let padL = c.padding.map { _px($0.left) } ?? ins.left, padR = c.padding.map { _px($0.right) } ?? ins.right
            let sides = padL + padR + _autofitRuleRoom(table, document, padL, padR)
            let w = sides + _minContent(i, p, document)
            var wWhole = document.compatibilityMode == nil ? sides + _minContent(i, p, document, contentFit: true) : w
            var widest = sides + _maxContent(i, p, document)
            // (PROVISIONAL, labs atcol5-8 t12-c1only, t29-c1only, t29-no3, t12-c12, t29-c12: an
            // empty cell paragraph in a no-compat percentage table adds a quarter pixel
            // to its whole and widest settings, not to its narrowest.)
            if document.compatibilityMode == nil, pctTable, RichTextTheme.wordWindowsPages, p.text.isEmpty, p.image == nil {
                wWhole += _px(0.25); widest += _px(0.25)
            }
            if theme.wordRules, !RichTextTheme.wordWindowsPages, c.span == 1, widest > w + 0.01, pctTable,
               let kept = c.keptPropertiesXML, kept.containsSubstring("<w:noWrap"),
               !kept.containsSubstring("<w:noWrap w:val=\"0\"") && !kept.containsSubstring("<w:noWrap w:val=\"false\"") {
                wholeNeed[c.column] = max(wholeNeed[c.column] ?? 0, widest)
            }
            let picture = theme.wordRules && p.text.isEmpty && p.image.map { $0.float == nil && !Self._isEquation($0) } == true
            let key = c.row * 4096 + c.column
            if let k = at[key] {
                if w > cells[k].min { cells[k].picture = picture }
                cells[k].min = max(cells[k].min, w)
                cells[k].whole = max(cells[k].whole, wWhole)
                cells[k].max = max(cells[k].max, widest)
            } else {
                at[key] = cells.count
                cells.append(_AutofitCell(column: c.column, span: c.span, min: w, whole: wWhole, max: widest, picture: picture))
            }
        }
        // (A gridless 100% table whose cells state twips only: each column starts at the larger of its stated width and its narrowest
        // content, and all are scaled by one factor to the room; lab pctfit T2, T3, T5, T6, T8, T9, T11, T12, T14, T16, T18 against Word's
        // print, within 0.3 pt. Only the narrowest content counts, never the widest.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, document.tableStyles[table]?.twipScale == true, _nestedCap == nil, !cells.isEmpty,
           !cells.contains(where: { $0.span != 1 || $0.picture }) {
            var floor = Array(repeating: 0.0, count: base.count)
            for c in cells { floor[c.column] = max(floor[c.column], c.min) }
            let ts = document.tableStyles[table]
            let room = _contentFitRoom(table, base, document, ins.left + ins.right)
            if let ts, !ts.twipStated.isEmpty, ts.twipStated.count == base.count {
                var out = Array(repeating: 0.0, count: base.count)
                var taken = 0.0, rest = 0.0
                for k in 0 ..< base.count {
                    if let share = ts.twipShares[k] { out[k] = max(room * share / 100, floor[k]); taken += out[k] }
                    else { out[k] = max(_px(ts.twipStated[k]), floor[k]); rest += out[k] }
                }
                guard rest > 0, room > taken else { return base }
                RuleTrace.hit("pct-and-twip-cells-share-then-scale")
                return out.enumerated().map { ts.twipShares[$0.offset] != nil ? ($0.element + 0.001).rounded(.down) : ($0.element * (room - taken) / rest + 0.001).rounded(.down) }
            }
            let start = zip(base, floor).map { max($0, $1) }
            let sum = start.reduce(0, +)
            if sum > 0, room > 0 {
                RuleTrace.hit("pct-twip-cells-scaled-from-narrowest")
                return start.map { ($0 * room / sum + 0.001).rounded(.down) }
            }
        }
        // A table that states no width, nor any of its cells, is fitted
        // to its content, its grid set aside (office.md's "All-auto
        // tables"; labs `aa`, `ab`, `ac` on Word for Windows). Each column
        // lies between its cells' narrowest and widest settings, a span's
        // over its columns' shared out as theirs are; the table is as
        // wide as the widest if they fit its room, and otherwise the room
        // wide, each column the same share of the way from its narrowest
        // to its widest. zh-e49d7943's calendar: 69.1/57.6/63.0/62.9/62.9/
        // 71.9pt inside in Word's print, over a grid of 67.55/60.25/
        // 63.55×3/70.0, and "星期二" parted. (A cell's widest is taken as
        // 1580pt at most, about the 22 inches Word allows a table — lab
        // `ae`: a cell of 1720, 1985 or 2975pt of words sets its table as
        // one of 1580 does; zh-12f87285's descriptions, 4400pt unparted,
        // leave its 194 rows at the grid WPS saved, Word's own fit.)
        if theme.wordRules, document.tableStyles[table]?.contentFit == true, (document.compatibilityMode != nil || document.tableStyles[table]?.width == nil), _nestedCap == nil, !cells.isEmpty {
            let cap = _px(1580)
            var low = Array(repeating: 0.0, count: base.count), high = low
            for c in cells where c.span == 1 {
                low[c.column] = max(low[c.column], c.whole)
                high[c.column] = max(high[c.column], min(c.max, cap))
            }
            for c in cells.filter({ $0.span > 1 }).sorted(by: { $0.span < $1.span }) {
                let cols = c.column ..< c.column + c.span
                func share(_ widths: inout [Double], _ need: Double) {
                    let has = cols.reduce(0) { $0 + widths[$1] }
                    guard need > has else { return }
                    for k in cols { widths[k] = has > 0 ? widths[k] * need / has : need / Double(c.span) }
                }
                share(&low, c.whole)
                share(&high, min(c.max, cap))
            }
            for (column, points) in document.tableStyles[table]?.contentFitFixed ?? [:] where column < low.count {
                low[column] = max(low[column], _px(points))
                high[column] = low[column]
            }
            // (A column's widest is at least what its first row states, when no other row does: zh-4cac8c37's shop table, Word
            // 72.0 / 325.0 / 66.8 / 61.9 over cells stating 115 / 210 / 100 / 100 in the header only.)
            for (column, points) in document.tableStyles[table]?.contentFitFloor ?? [:] where column < high.count { high[column] = max(high[column], _px(points)) }
            // (Not where a column holds nothing measured: turned cells only.)
            if !low.contains(0) {
                high = zip(low, high).map { max($0, $1) }
                let room = _contentFitRoom(table, base, document, ins.left + ins.right)
                // (No compat mode, lab atcol4: an over-full table has no column minimum; each column is its margins plus a share of the
                // room in proportion to its widest content: 24.5 / 429.8 / 24.6 for 2 / 60 / 2 ideographs.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, document.compatibilityMode == nil, pctTable, high.reduce(0, +) > room {
                    let m = ins.left + ins.right
                    // (Shares follow the narrowest each column can be, its longest whole run: jpn-z21601833-acd729's table of 4 / 32
                    // ideographs and a Latin-and-ideograph column, Word 33.7 / 269.4 / 143.4 inside.)
                    if low.reduce(0, +) > room { high = low; low = high.map { min($0, m) } }
                }
                // (A compat-mode table of automatic width whose columns' longest whole words overflow the room: the same shares, each
                // column its margins plus its longest word in proportion; xb 8f1703b9 table CP17a, Word 347.5 / 52 / 52 for words of
                // 383.3 / 46.8 / 46.8 inside a room of 451.4, long words broken.)
                else if theme.wordRules, RichTextTheme.wordWindowsPages, document.compatibilityMode != nil, !pctTable,
                        document.tableStyles[table]?.width == nil, low.reduce(0, +) > room {
                    let m = ins.left + ins.right
                    high = low; low = high.map { min($0, m) }
                }
                let narrowest = low.reduce(0, +), widest = high.reduce(0, +)
                let k = widest <= room ? 1 : narrowest >= room ? 0 : (room - narrowest) / (widest - narrowest)
                // (Whole pixels: up where each is its widest, so that it
                // still fits.)
                // (A table that states its width and whose content fits is stretched to it, each column in
                // proportion to its widest: lab atcol3 v5, three short cells, 159.6 each in every compat mode.)
                let stated = document.tableStyles[table]?.widthPercent != nil || document.tableStyles[table]?.width != nil
                // (No compat mode: a percentage-width table stretches too, to its room of 478.9: jpn-z21601833-acd729's 3-column 100% tables, Word 230.2 / 151.5 / 97.2.)
                let stretch = widest < room && widest > 0 && stated && RichTextTheme.wordWindowsPages && (document.compatibilityMode != nil || document.tableStyles[table]?.widthPercent != nil)
                let fitted = stretch ? high.map { ($0 * room / widest + 0.001).rounded(.down) }
                    : zip(low, high).map { k >= 1 || $0 == $1 ? ($1 - 0.001).rounded(.up) : ($0 + ($1 - $0) * k + 0.001).rounded(.down) }
                if Self.debugAutofit {
                    let pt = theme.pixelsPerPoint * scale
                    FileHandle.standardError.write(Data("autofit \(table): content fit \(fitted.map { ($0 / pt * 10).rounded() / 10 })\n".utf8))
                }
                // (A grid within a point of it in every column is the
                // saving program's own fit, and ours is Word's to within a
                // little, as below: zh-12f87285's comes out 0.3pt narrower
                // in its description column, which then parted lines Word
                // keeps whole.)
                if fitted.count == base.count, zip(fitted, base).allSatisfy({ abs($0 - $1) <= _px(1) }) { return base }
                return fitted
            }
        }
        func room(_ c: _AutofitCell) -> Double { base[c.column ..< c.column + c.span].reduce(0, +) }
        // (Over by a point at least: ours are Word's widths to within a
        // little, and the grid is down to whole pixels. bug57031's HTML
        // tables are saved at Word's own fit of their text, and ours
        // measure their widest words 0.6 to 0.75pt over it.)
        let tolerance = _px(0.05)
        let over = cells.filter { $0.min > room($0) + tolerance }
        if Self.debugAutofit {
            let pt = theme.pixelsPerPoint * scale
            FileHandle.standardError.write(Data("autofit \(table): grid \(base.map { ($0 / pt * 10).rounded() / 10 })\n".utf8))
            for c in over {
                FileHandle.standardError.write(Data("  over: column \(c.column) span \(c.span) needs \((c.min / pt * 10).rounded() / 10) of \((room(c) / pt * 10).rounded() / 10)\n".utf8))
            }
        }
        guard !over.isEmpty || wholeNeed.contains(where: { $0.key < base.count && $0.value > base[$0.key] + 0.01 }) else { return base }
        // Each column's own narrowest: its one-column cells'. (One with
        // none — every cell over it spans — is not known to give: it
        // keeps its width. drawing.docx's nested tables had a column
        // given away to nothing.)
        var floor = base
        var measured = Set<Int>()
        for c in cells where c.span == 1 {
            floor[c.column] = measured.contains(c.column) ? max(floor[c.column], c.min) : c.min
            measured.insert(c.column)
        }
        var widths = base
        var set = Set<Int>()
        // A cell of one column sets it; a span shares out what is left
        // over its columns' own narrowest as the grid shares its width.
        // (Word's sharing is not this: zh-0aac9d1a's span came out
        // 187.6/110.5/156.4 where this gives 182.3/109.3/162.9. One
        // print measured; the lab to find it is still to do.)
        for c in over.sorted(by: { $0.span < $1.span }) {
            if c.span == 1 {
                widths[c.column] = set.contains(c.column) ? max(widths[c.column], c.min) : c.min
                set.insert(c.column)
                continue
            }
            let cols = Array(c.column ..< c.column + c.span)
            let free = cols.filter { !set.contains($0) }
            let left = c.min - cols.filter { set.contains($0) }.reduce(0) { $0 + widths[$1] }
            guard !free.isEmpty, left > 0 else { continue }
            let floors = free.reduce(0) { $0 + floor[$1] }
            let weight = free.reduce(0) { $0 + base[$1] }
            for k in free {
                let share = weight > 0 ? base[k] / weight : 1 / Double(free.count)
                widths[k] = floor[k] + max(0, left - floors) * share
                set.insert(k)
            }
        }
        // The rest give way, as far as their own narrowest, to keep the
        // table its width.
        let others = base.indices.filter { !set.contains($0) }
        let excess = widths.reduce(0, +) - base.reduce(0, +)
        let slack = others.reduce(0) { $0 + max(0, base[$1] - floor[$1]) }
        if excess > 0, slack > 0 {
            for k in others {
                let give = max(0, base[k] - floor[k])
                widths[k] = base[k] - min(give, excess * give / slack)
            }
        }
        // (Then, in Mac Word, in a table a share of its room wide, a column
        // whose cells do not wrap (`w:noWrap`, on) and could part takes its text's whole width, every other column
        // giving it as it is wide — down past its own narrowest. Lab a6nw
        // (zh-6aa8bd7c's contact table, 100%, every cell a share): its
        // home-telephone column, "328004　" noWrap, stands 56.9 where its
        // share is 50.9, and the mobile column, fitted to "0932-838898"
        // at 78.4, gives 0.4 and wraps the last digit, the table a page
        // longer; without the noWrap, or the "　", or with the mobiles a
        // digit shorter, nothing wraps. The mobile column's own noWrap
        // claims nothing: its text cannot part anyway.)
        for (k, need) in wholeNeed.sorted(by: { $0.key < $1.key }) where k < widths.count && need > widths[k] + 0.01 {
            let rest = widths.indices.filter { $0 != k && wholeNeed[$0] == nil }
            let pool = rest.reduce(0) { $0 + widths[$1] }
            let d = need - widths[k]
            guard pool > d else { continue }
            for j in rest { widths[j] -= d * widths[j] / pool }
            widths[k] = need
            set.insert(k)
        }
        // (A picture, or a table nested in a cell, that would take the
        // table past its column and its side margins shares that room out
        // instead, each column as its narrowest is of all of theirs. Lab
        // dr2/k on Word for Windows: a 450pt picture beside "right cell"
        // in a 467.75pt column sets 445.4 / 22.9, the text parted "righ" /
        // "t" and the picture cut; drawing.docx's p9 logo, 306pt beside a
        // nested table of 177, keeps the 296.15 of its grid, where the
        // share gives 296.3. Text alone still takes a table past: the 62
        // "W"s above.) (Nor narrower than a grid already wider.)
        let room = max((_tableFlowWidth[table] ?? width) + ins.left + ins.right, base.reduce(0, +))
        let total = widths.reduce(0, +)
        if theme.wordRules, total > room + _px(1), over.contains(where: { $0.picture }) {
            widths = widths.map { $0 * room / total }
        }
        // (Word for Windows, sa1 8b5747ec's dates table: a table whose grid
        // is within the text width stays at the grid when its columns'
        // narrowest would take it past the width; the dates part by letter,
        // "09/08/201" / "6", where ours widened the table 35 pt past the
        // margin and moved everything below it. Only a table that states no
        // width: zh-0aac9d1a's, tblW 8578 twips over a grid of the same sum,
        // takes the columns' narrowest in Word's print, 11 pages where the
        // grid made 9.)
        // (… but where the narrowest are Thai strings, the columns share the room in proportion to them: xd eb52ce9b's
        // 134.5 / 155.9 / 177.2 grid, narrowest 152.4 / 116.0 / 339.8, is 117.7 / 90.4 / 259.5 in Word's print.)
        var thaiCols = Set<Int>()
        for k in _tableParagraphs[table] ?? [] {
            let q = document.paragraphs[k]
            if let c = q.cell, q.text.unicodeScalars.contains(where: { $0.value >= 0x0E01 && $0.value <= 0x0E7F }) { thaiCols.insert(c.column) }
        }
        if theme.wordRules, RichTextTheme.wordWindowsPages, !thaiCols.isEmpty, (document.tableStyles[table]?.width ?? 0) <= 0, !over.contains(where: { $0.picture }),
           widths.reduce(0, +) > room + _px(1), base.reduce(0, +) <= room + _px(1), _nestedCap == nil {
            // (Only the Thai columns give; a column of numbers keeps its narrowest: 66cda9e3's table of percentages.)
            let share = _contentFitRoom(table, base, document, ins.left + ins.right)
            let keep = widths.indices.filter { !thaiCols.contains($0) }.reduce(0) { $0 + widths[$1] }
            let give = widths.indices.filter { thaiCols.contains($0) }.reduce(0) { $0 + widths[$1] }
            if give > 0, share > keep {
                let k = (share - keep) / give
                return widths.indices.map { thaiCols.contains($0) ? (widths[$0] * k + 0.001).rounded(.down) : widths[$0] }
            }
        }
        if theme.wordRules, RichTextTheme.wordWindowsPages, !over.contains(where: { $0.picture }),
           widths.reduce(0, +) > room + _px(1), base.reduce(0, +) <= room + _px(1), _nestedCap == nil,
           (document.tableStyles[table]?.width ?? 0) <= 0 {
            return base
        }
        // (Not past the room an autofitting parent that spans its page
        // leaves it: `_nestedCap`.)
        if let cap = _nestedCap, widths.reduce(0, +) > cap + _px(1), base.reduce(0, +) <= cap + _px(1) { return base }
        // (Whole pixels: up for a column a cell's narrowest set, so that
        // its piece still fits it.)
        let fitted = widths.indices.map { set.contains($0) ? (widths[$0] - 0.001).rounded(.up) : (widths[$0] + 0.001).rounded(.down) }
        if Self.debugAutofit {
            let pt = theme.pixelsPerPoint * scale
            FileHandle.standardError.write(Data("  fitted \(fitted.map { ($0 / pt * 10).rounded() / 10 })\n".utf8))
        }
        return fitted
    }

    /// Whether an object is an Office Math equation (`m:oMath`,
    /// `m:oMathPara`), which the reader keeps as an attachment.
    static func _isEquation(_ image: ImageAttachment) -> Bool { image.name == "m:oMath" || image.name == "m:oMathPara" }

    /// The narrowest this document's tables can be set (px), the widest
    /// of them: each row its cells' narrowest settings side by side, with
    /// their margins, as `_autofit` measures them.
    func _narrowestTables(_ document: RichDocument) -> Double {
        var cells: [String: Double] = [:]   // "table|row|column" → narrowest
        var rows: [String: [String]] = [:]  // "table|row" → its cells
        for (i, p) in document.paragraphs.enumerated() {
            guard let c = p.cell, c.textDirection == .horizontal else { continue }
            let ins = _cellInsets(c.table, document)
            let sides = c.padding.map { _px($0.left) + _px($0.right) } ?? ins.left + ins.right
            let row = "\(c.table)|\(c.row)", key = "\(row)|\(c.column)"
            if cells[key] == nil { rows[row, default: []].append(key) }
            cells[key] = max(cells[key] ?? 0, sides + _minContent(i, p, document))
        }
        return rows.values.map { $0.reduce(0) { $0 + (cells[$1] ?? 0) } }.max() ?? 0
    }

    /// The widest of this document's tables of a set width (not a share), as set (px), with the
    /// halves of its outer side rules that stand out past its grid.
    /// (dx2 f524a62c's nested table, 9018 twips and 0.5 pt side rules, takes its column to
    /// 9018 + 216 margins + 10 in Word's saved grid and print, 9244; lo-65650bf1's, 2455, to 2681.)
    func _setTables(_ document: RichDocument) -> Double {
        var tables = Set<String>()
        for p in document.paragraphs { if let c = p.cell { tables.insert(c.table) } }
        return tables.compactMap { t -> Double? in
            guard let ts = document.tableStyles[t], ts.widthPercent == nil else { return document.tableStyles[t] == nil ? (_columnWidths[t] ?? []).reduce(0, +) : nil }
            var w = (_columnWidths[t] ?? []).reduce(0, +)
            if ts.cellSpacing == nil {
                if ts.edges?.left ?? ts.borders { w += _px((ts.edgeWidths["left"] ?? ts.borderWidth ?? 0.5) / 2) }
                if ts.edges?.right ?? ts.borders { w += _px((ts.edgeWidths["right"] ?? ts.borderWidth ?? 0.5) / 2) }
            }
            return w
        }.max() ?? 0
    }

    /// (A table nested in an autofit table's cell asks its column for the
    /// width it is set at, which the other columns give down to their own
    /// narrowest; the table keeps its width. lo-65650bf1's outer table, cells
    /// of 2529 + 2529 twips, holds a nested one of 2455 whose words alone
    /// need 1804: Word's print gives the columns 118.8 / 134.2, room for it
    /// and its margins, where ours kept 126.5 each and the nested table ran
    /// 7.3 pt past its cell. A one-column table has none to give: lo-660753a9's
    /// stays at its 100 pt and the nested one is set narrower inside it.)
    func _nestedTableRoom(_ table: String, _ widths: [Double], _ document: RichDocument) -> [Double] {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, widths.count > 1 else { return widths }
        let ins = _cellInsets(table, document)
        let ts = document.tableStyles[table] ?? TableStyle()
        // (From compat 15 a cell's text and what it holds stand off each side line's middle by the margin or half the
        // line, whichever is more, as the text padding sets them. Lab nestroom2 (Word 16, outer cells [100, 300] round a
        // 300 pt nested table): its column is 300.92 / 301.64 / 303.56 under 0.25 / 1 / 3 pt rules over 0 margins, 301.04
        // under 0.5 over 0.2, 301.76 / 301.88 / 303.56 under 0.5 / 1 / 3 over 0.6 — the nested table, half of each of
        // its side rules, and each side's larger of the two; ours counted the margins alone and took 300.)
        let modern = theme.wordRules && (document.compatibilityMode ?? 12) >= 15 && ts.cellSpacing == nil
        func line(_ d: CellRef, _ side: String) -> Double {
            guard modern else { return 0 }
            let said = RichLayout._cellSide(d.bordersXML, side) ?? RichLayout._cellSide(d.rowBordersXML, side)
            let atEdge = side == "left" ? d.column == 0 : d.column + d.span >= widths.count
            let tables = atEdge ? (side == "left" ? ts.edges?.left : ts.edges?.right) : ts.edges?.insideV
            guard (side == "left" ? d.edges?.left : d.edges?.right) ?? tables ?? (ts.borders && !ts.bordersFromCells) else { return 0 }
            let tableSide = atEdge ? side : "insideV"
            let table = ts.edgeWidths[tableSide] ?? ts.borderWidth ?? 0.5
            return _px(RichLayout._ruleRoom(said?.style ?? ts.edgeStyles[tableSide] ?? ts.borderStyle, said?.width ?? max(d.borderWidth ?? table, table)))
        }
        var need = Array(repeating: 0.0, count: widths.count), narrowest = need
        // (This table's own paragraphs only, from the scan `_updateTables` made just before: walking every paragraph of
        // the document for every table was 5% of a key in bug65649, W-PERF-19.)
        // (What the nested tables need first, and the narrowest the others can go only when one needs more than its
        // column has: measuring every cell's words and reading its rules was 12% of each key in bug65649, W-PERF-21,
        // whose tables nest none.)
        func sides(_ c: CellRef) -> Double {
            max(c.padding.map { _px($0.left) } ?? ins.left, line(c, "left") / 2)
                + max(c.padding.map { _px($0.right) } ?? ins.right, line(c, "right") / 2)
        }
        let mine = (_tableParagraphs[table] ?? []).filter { i in
            guard let c = document.paragraphs[i].cell else { return false }
            return c.table == table && c.span == 1 && c.column < widths.count && c.textDirection == .horizontal
        }
        for i in mine {
            let p = document.paragraphs[i]
            if let c = p.cell, let image = p.image, image.float == nil, let box = image.textBox, box.growsToFit, let inside = _textBox(image, document) {
                need[c.column] = max(need[c.column], sides(c) + inside.layout._setTables(inside.document))
            }
        }
        guard widths.indices.contains(where: { need[$0] > widths[$0] + _px(0.05) }) else { return widths }
        for i in mine {
            let p = document.paragraphs[i]
            if let c = p.cell { narrowest[c.column] = max(narrowest[c.column], sides(c) + _minContent(i, p, document)) }
        }
        var out = widths
        for k in out.indices where need[k] > out[k] + _px(0.05) {
            let givers = out.indices.filter { $0 != k && need[$0] <= out[$0] }
            let spare = givers.reduce(0.0) { $0 + max(0, out[$1] - max(narrowest[$1], need[$1])) }
            let d = min(need[k] - out[k], spare)
            if d > 0 {
                RuleTrace.hit("nested-table-asks-its-set-width-of-its-column")
                for j in givers { out[j] -= d * max(0, out[j] - max(narrowest[j], need[j])) / spare }
            }
            // (What the others cannot give widens the table: dx2 f524a62c's 9810-twip table, cells 709 / 9101, gives its
            // nested table's column 103 of the 143 it asks, its first column down to "Д/д" and margins, 606, and Word's
            // grid and print grow it by the rest to 606 / 9244.)
            if need[k] - out[k] - d > _px(0.05) { RuleTrace.hit("nested-table-grows-its-table-past-what-the-others-give") }
            out[k] = need[k]
        }
        // (A grid within a point of it in every column is the saving program's own fit, as in `_autofit` — where it gives
        // each nested table its room: nestroom2's grid of 300 is under the 300.75 its 0.25 pt rules ask, and Word's print
        // widens the column to 300.92.)
        if out != widths, let grid = document.tableColumns[table]?.map({ _px($0) }), grid.count == out.count,
           zip(grid, out).allSatisfy({ abs($0 - $1) <= _px(1) }), abs(grid.reduce(0, +) - out.reduce(0, +)) <= _px(0.5),
           zip(grid, need).allSatisfy({ $0 + _px(0.05) >= $1 }) { return grid }
        return out
    }

    /// The narrowest a paragraph of a cell can be set (px): its longest
    /// piece that cannot part, and its side indents. The pieces are
    /// parted where the line fitting parts them (`_glued`, and the
    /// breaks `_span` puts in), after a run of spaces, and at a line
    /// break; each is as wide as the paragraph sets it. Word's autofit
    /// measure joins a run of ordinary spaces that follows a no-break
    /// space to what is on both sides of it (labs `sp2`, `caplong`:
    /// "nbsp×30 + 26 spaces + 年" is one piece 528pt wide), though its
    /// line breaking parts there as ever (lab `sp1`).
    /// (Not the engine's minimum intrinsic width: a paragraph of one
    /// run that fits its line is never parted for it, and a line of
    /// ideographs came out as wide as all of them.)
    static func _isIndicUnit(_ u: UInt16) -> Bool { (u >= 0x900 && u <= 0xDFF) || u == 0x200C || u == 0x200D }
    /// A turned cell paragraph's line height: its text's own line, on the grid in whole pitches.
    fileprivate func _verticalCellLine(_ i: Int, _ p: RichParagraph, _ document: RichDocument) -> Double {
        let (span, inline, _) = _span(for: p, at: i, document, textWidth: 100_000, autoSpaces: { _, _ in })
        let probe = TextPainter(text: span, textAlign: .left, textDirection: .ltr)
        if !inline.isEmpty { probe.setPlaceholderDimensions(inline.map { $0.dimensions }) }
        probe.layout(minWidth: 0, maxWidth: 100_000)
        var h = probe.height
        if !_offGrid(i, document), let pitch = _grid(i, document).pitch, pitch > 0 { h = (h / pitch - 0.002).rounded(.up) * pitch }
        probe.dispose()
        return h
    }

    func _minContent(_ i: Int, _ p: RichParagraph, _ document: RichDocument, contentFit: Bool = false) -> Double {
        // (`contentFit` changes only the parting rules below for a cell of a percentage-width table in a no-compat
        // document on Word for Windows; anywhere else it measures what the plain call does, so it takes the cached
        // answer: the autofit asked every cell twice, the second time measured again from scratch.)
        let contentFit = contentFit && theme.wordRules && RichTextTheme.wordWindowsPages && document.compatibilityMode == nil
            && (p.cell.map { document.tableStyles[$0.table]?.widthPercent != nil } ?? false)
        if !contentFit, let m = _cellMins[i] { return m.min }
        if contentFit, let m = _cellFitMins[i] { return m }
        var m = 0.0, first = 0.0   // the pieces after the first; the first
        var widest = 0.0, opening = 0.0   // its lines unparted after the first; the first
        let units = Array(p.text.utf16)
        if !units.isEmpty {
            var gaps: [Int: Double] = [:]
            let (span, inline, inserts) = _span(for: p, at: i, document, textWidth: 100_000, autoSpaces: { gaps[$0] = $1 })
            let probe = TextPainter(text: span, textAlign: .left, textDirection: .ltr)
            if !inline.isEmpty { probe.setPlaceholderDimensions(inline.map { $0.dimensions }) }
            probe.layout(minWidth: 0, maxWidth: 100_000)
            let map = _OffsetMap(lead: 0, inserts: inserts)
            let percentStarts = _percentStarts(document)
            let pctWidthTable = p.cell.map { document.tableStyles[$0.table]?.widthPercent != nil } ?? false
            // (And where `w:wordWrap` off parts a Latin word: zh-f2441f00's
            // 42.2pt column holds "平台(iC" / "ulture)" in Word's print,
            // its grid kept; ours measured "(iCulture)" whole and widened
            // the column to 44.5, narrowing the table's others.)
            let breakBefore = Set(inserts.filter { o in
                guard o > 0, o < units.count, let a = Unicode.Scalar(units[o - 1]), let b = Unicode.Scalar(units[o]) else { return false }
                return Self._breaksBetween(Character(a), Character(b), percentStarts: percentStarts,
                                           timesEastAsian: !Self._eastAsianSigns.contains(units[o - 1]) || _setEastAsian(p, document, at: o - 1),
                                           shapesPart: (document.compatibilityMode ?? 12) >= 15 || RichTextTheme.wordWindowsPages,
                                           latinQuotes: theme.wordRules && !_setEastAsian(p, document, at: o - 1) && !_setEastAsian(p, document, at: o))
            }).union(_looseWordOffsets(p, document, textWidth: _SpanWidth(100_000), named: _named(p, document),
                                       pitch: _offGrid(i, document) ? nil : _grid(i, document).pitch))
            func space(_ u: UInt16) -> Bool { u == 0x20 || u == 0x3000 || u == 0x09 }
            func piece(_ a: Int, _ b: Int) -> Double {
                var e = b
                while e > a, space(units[e - 1]) { e -= 1 }
                guard e > a else { return 0 }
                var w = 0.0
                for box in probe.getBoxesForSelection(TextSelection(baseOffset: map.painter(a), extentOffset: map.painter(e - 1) + 1)) {
                    w += box.right - box.left
                }
                // (Less the automatic space after it, which is no part of
                // it: zh-e329b438's label cells "接聽速度30分" (mode 15, 14pt)
                // set their column at 28.08 in Word's print, "30" bare —
                // 17.2 — between its margins, and the "3" and "0" a line
                // each; ours took "30" and the space after it, 20.8, and
                // widened the column to 31.6.)
                if theme.wordRules, let gap = gaps[e - 1] { w -= gap }
                return w
            }
            var start = 0, line = 0
            for k in 1 ..< units.count {
                let a = units[k - 1], b = units[k]
                if a == 0x0A || a == 0x0B || a == 0x2028 {
                    if line == 0 { opening = piece(line, k) } else { widest = max(widest, piece(line, k)) }
                    line = k
                }
                let parts: Bool
                if a == 0x0A || a == 0x0B || a == 0x2028 { parts = true }
                else if space(b) { parts = false }
                // (A no-break space holds both its neighbours, a space or an
                // ideograph too, though the line may part there:
                // zh-0aac9d1a's last form (Word for Windows) re-fits as its
                // first three do, its stamp line "年␣␣••␣月…（盖章）" one
                // piece; ours parted it at "␣|•" and kept its grid, page
                // 10's first column three characters too wide.)
                else if theme.wordRules, a == 0xA0 || b == 0xA0 { parts = false }
                else if space(a) {
                    var j = k - 1
                    while j >= 0, units[j] == 0x20 { j -= 1 }
                    parts = !(j >= 0 && j < k - 1 && units[j] == 0xA0)
                }
                // (No compat mode on Word for Windows, labs atcol5-8, docs/plans/word-table-autofit.md: a column's narrowest is its longest run between spaces; it parts only just after an em dash, at a hyphen U+002D or en dash U+2013 (lab atcol9: never after U+2010 or a slash) and in Thai, Lao, Khmer and Myanmar text (dictionary breaks).)
                else if theme.wordRules, RichTextTheme.wordWindowsPages, document.compatibilityMode == nil, p.cell != nil, pctWidthTable, contentFit, a == 0x2014 { parts = true }
                else if theme.wordRules, RichTextTheme.wordWindowsPages, document.compatibilityMode == nil, p.cell != nil, pctWidthTable, contentFit,
                        !(a == 0x2D || a == 0x2013), !Self._autofitDictionaryScript(a), !Self._autofitDictionaryScript(b) { parts = false }
                // (An Arabic-script word is ONE piece to autofit, with the digits and the colon, full stop, comma, slash or hyphen
                // set in it: xb urd 73d948's header cell "خیرالامۃ:جلد1شمارہ1", 87pt in Word's print, widens its 86.5pt column to the whole
                // string and sets one line, where ours measured one letter and parted it over two.)
                else if theme.wordRules, RichTextTheme.wordWindowsPages, Self._arabicWordJoins(a, b) { parts = false }
                else if theme.wordRules, RichTextTheme.wordWindowsPages, p.cell != nil, !pctWidthTable && (document.compatibilityMode ?? 12) >= 15 || pctWidthTable && (document.compatibilityMode ?? 12) < 15, a >= 0x0E01, a <= 0x0E7F, b >= 0x0E01, b <= 0x0E7F { parts = false }
                // (… and a Thai letter beside a full stop, a digit or a Latin letter, no space between, is the same one piece: xd bf230b4a's
                // first column holds "พ.ย.62" whole in Word's print, 40.7pt; ours parted it after the Thai letter and set the column 33.6pt.)
                else if theme.wordRules, RichTextTheme.wordWindowsPages, (document.compatibilityMode ?? 12) < 15, p.cell != nil, pctWidthTable,
                        (a >= 0x0E01 && a <= 0x0E7F) != (b >= 0x0E01 && b <= 0x0E7F), !(a == 0x2D || a == 0x2013 || a == 0x2014 || b == 0x2D || b == 0x2013 || b == 0x2014),
                        !Self._autofitDictionaryScript(a >= 0x0E01 && a <= 0x0E7F ? b : a) { parts = false }
                else if breakBefore.contains(k) { parts = true }
                // (A column at compat 15 parts after a hyphen between digits: lab tbauto3 h, Word for Windows, dx2 6d16b495's spaced table's
                // "201-15" in column 3: boxes 23.9 / 387.0 / 352.2 predicted, 23.9 / 386.95 / 352.1 printed; and dx2 89f7d55e's unspaced
                // one keeps its grid's 104.9 pt last column, "02.10-" / "12.10.2024" on two lines, where ours took the date whole, 99.2 pt.)
                else if theme.wordRules, RichTextTheme.wordWindowsPages, a == 0x2D, b >= 0x30, b <= 0x39, k > 1, units[k - 2] >= 0x30, units[k - 2] <= 0x39,
                        p.cell != nil, (document.compatibilityMode ?? 0) >= 15 { parts = true }
                // (After a hyphen before a digit in a time of day, where a
                // word wider than its cell must part: zh-b3e887f7's schedule keeps its
                // grid's 49.4pt time columns in Word's print, "9:00-" /
                // "9:10" in each, where ours took "9:00-9:10" for one piece
                // and widened them to 78.)
                // (… and any such, from 2013's layout or where nothing is
                // compressed, as the line breaking parts it there —
                // `_wideWordHyphens`: zh-e329b438's "29-30".)
                else if theme.wordRules, a == 0x2D, b >= 0x30, b <= 0x39, k > 1, Self._isLatinWordUnit(units[k - 2]),
                        units[k...].prefix(while: { !space($0) && $0 < 0x2E80 }).contains(0x3A) || units[..<k].reversed().prefix(while: { !space($0) && $0 < 0x2E80 }).contains(0x3A)
                        || document.usesEastAsianLayout && ((document.compatibilityMode ?? 12) >= 15 || !(document.characterSpacingControl?.hasPrefix("compressPunctuation") ?? false)) { parts = true }
                // (A full-width mark beside a Latin word is a piece of its
                // own to autofit, whatever the line breaking keeps together:
                // zh-82b166b4's "（WebHR）", 50pt glued, sits in its 51.1pt
                // column in Word's print — the grid kept, the word parted
                // "（W" / "ebHR）" — where ours widened the column to 61.)
                // (But not a closing one after it: lab `af` on Word for
                // Windows, zh-ae2dd08d p24's "【05-01】" under a 36pt hanging
                // indent widens its 70.9pt column to 73.7, "01】" one piece
                // at the indent; without the brackets, or the indent, the
                // grid stands.)
                else if theme.wordRules, (a >= 0x3000 && Self._isLatinWordUnit(b)) || (Self._isLatinWordUnit(a) && b >= 0x3000),
                        Self._openingUnits.contains(a) || Self._openingUnits.contains(b) || Self._closingUnits.contains(a) { parts = true }
                // (An Indic word is one piece to autofit, not a stretch per letter, in a table of a stated width in twips; a table a share of the
                // page wide is held at it and Word parts the word inside its cell — xd 6e011101's Tamil columns stay at the grid: bede0fbc's "নাম:" + 154 dots, 508.7pt in
                // Word's print, which widens its table to 519.6, ours measured "ম:" + the dots, 497.8, and parted the dots.)
                else if theme.wordRules, Self._isIndicUnit(a), Self._isIndicUnit(b), !pctWidthTable { parts = false }
                // (A full stop between Indic letters keeps them as one piece too, as the line breaking rule that a
                // full stop does not part from a letter after it: dx2 2263e221's header "এস.আর.ও." fits its cell
                // in Word's print, which widens the column to the whole word, where ours parted it at "র." / "ও.".)
                else if theme.wordRules, a == 0x2E, k > 1, Self._isIndicUnit(units[k - 2]), Self._isIndicUnit(b), !pctWidthTable { parts = false }
                // (A percent sign after a hyphen that ends a Latin word: Word's Windows print parts the line there, the percent
                // opening the next: dx2 3a5235d0's link "…Annex%202%20-" / "%20Application%20form…" in a Thaana cell. The
                // no-line-start list that holds a % to what precedes it is East Asian; ours took the 91-character link for one
                // piece, 525 pt, and the autofit squeezed the label column of that form to 25 pt, 9 pages to Word's 4.)
                else if theme.wordRules, RichTextTheme.wordWindowsPages, a == 0x2D, b == 0x25, k > 1, Self._isLatinWordUnit(units[k - 2]) { parts = true }
                else { parts = !Self._glued(a, b, strict: Self._strictKinsoku(document)) }
                if parts {
                    if start == 0 { first = piece(start, k) } else { m = max(m, piece(start, k)) }
                    start = k
                }
            }
            if start == 0 { first = piece(start, units.count) } else { m = max(m, piece(start, units.count)) }
            if line == 0 { opening = piece(line, units.count) } else { widest = max(widest, piece(line, units.count)) }
            probe.dispose()
        }
        // (A picture that stands alone in its paragraph is one piece as
        // wide as it, its effect extent and border too, and a table
        // nested there is one as narrow as it can be set. Lab dr/clip1
        // on Word for Windows: a 303.75pt picture in an autofit cell of
        // 150pt widens the cell to 339.8 with its 18pt margins, where ours
        // kept the grid and cut the picture. Labs dr2/h: drawing.docx's
        // p9 logo widens its column too once the nested table beside it
        // has room, or gives way when it does not.)
        // (Not an equation: Word breaks a long one at its operators, and
        // ours, set on one line, asked its column for all of it —
        // zh-db07d44e's display formula on p22 widened its table's column
        // to ~400pt, and the document ran 78 pages to Word's 70.)
        else if theme.wordRules, let image = p.image, image.float == nil, !Self._isEquation(image) {
            if let box = image.textBox {
                if box.growsToFit, let inside = _textBox(image, document) { first = inside.layout._narrowestTables(inside.document) }
            } else {
                let room = _pictureRoom(image)
                first = _px(image.width) + room.left + room.right
            }
            opening = first
        }
        // (A form's check box is a drawn square, no glyph for the probe to
        // measure: it asks its width and the gap before it, 1.042 em. Lab
        // cbcol, Word for Windows: a box in an overfull table's first column
        // keeps it 30.1pt where an empty cell's goes to 29.2.)
        if theme.wordRules, p.runs.contains(where: { $0.style.formBox }), p.text.contains(where: { $0 == "\u{2610}" || $0 == "\u{2612}" }) {
            var at = 0, boxMin = 0.0
            for run in p.runs {
                let piece = p.text.utf16.index(p.text.utf16.startIndex, offsetBy: at) ..< p.text.utf16.index(p.text.utf16.startIndex, offsetBy: min(at + run.length, p.text.utf16.count))
                at += run.length
                if run.style.formBox, p.text[piece].contains(where: { $0 == "\u{2610}" || $0 == "\u{2612}" }) {
                    let size = run.style.fontSize ?? _named(p, document)?.char.fontSize ?? _normalChar(document)?.fontSize ?? theme.fontSize
                    boxMin = max(boxMin, size * 1.042)
                }
            }
            if boxMin > 0 {
                RuleTrace.hit("check-box-asks-its-width-of-a-cell")
                first = max(first, _px(boxMin)); m = max(m, _px(boxMin)); opening = max(opening, _px(boxMin))
            }
        }
        var sides = _sideIndents(p, document)
        // (Indents out into the cell's margins count against it:
        // bug65649's equipment table indents every paragraph -113 twips
        // a side, and its "№ п/п" column of 54pt holds "(согласно" in
        // Word's print, 49.3pt of text over the 43.2 between margins.)
        // (The first piece from where the first line starts: zh-fec5fa30's
        // calendar sets "14" under a hanging indent of 32pt, its line
        // at the cell's edge, and Word keeps the grid's 76pt column —
        // ours, counting the indent for it too, wanted 84.8 and gave
        // "18 連江縣" a column too narrow to hold it.)
        var unparted: Double
        // (An empty paragraph's one line starts where its first line
        // does, hanging indent and all, though `firstLineIndent` gives
        // such a paragraph none: zh-ae2dd08d's training-plan form has
        // empty cells indented 23.6pt hanging all of it in 22pt columns,
        // and Word keeps the grid, where ours asked 24.6 of each and
        // took the room from the next column's "訓練目標".)
        // (A POSITIVE first-line indent on an empty paragraph asks nothing: sa2 585eb7bb's empty first-column cells carry firstLine
        // 1320 twips in a 62pt column, and Word keeps the grid.)
        var lead = units.isEmpty && p.image == nil ? p.style.firstLineIndent : firstLineIndent(p, document)
        if theme.wordRules, units.isEmpty, p.image == nil, lead > 0 { lead = 0 }
        // (Nor does an empty paragraph's left indent ask for room: sa1 fd1997fd's empty cells indented 920 and 1730 twips
        // sit in 20.5 and 21.7pt columns, and Word keeps the grid, where ours widened them and narrowed the others.)
        let emptyLeft = theme.wordRules && units.isEmpty && p.image == nil && _wordList(p, document) == nil
        if emptyLeft { sides.left = 0 }
        if theme.wordRules, _wordList(p, document) == nil {
            // (Before 2013's layout every piece is measured from where a
            // hanging line starts, and a first line set further in asks
            // nothing. Lab `af` on Word for Windows, mode 12 and 14: "表現"
            // under a 48pt indent hanging 24, "3樓/4樓" under 42.55
            // hanging all of it (zh-12c4f07a p19's floor column), and "表"
            // after a 75pt first line all keep a 51.1pt grid, where mode
            // 15 widens each, the later pieces set at the indent; a 100pt
            // indent, and a Latin word past the column from the hanging
            // start, widen it in both.)
            // (An EMPTY paragraph asks nothing of its column before 2013's layout, whatever its indent: sa1 5e813226 p28's
            // 236-twip spacer column, empty cells one of them in a ListParagraph (indent 36pt), is 11.6pt in Word's print, grid kept,
            // where ours asked the 36pt and widened it to 46.8, moving the columns after it.)
            if theme.wordRules, RichTextTheme.wordWindowsPages, units.isEmpty, p.image == nil, document.compatibilityMode != nil {
                RuleTrace.hit("word-empty-paragraph-asks-no-indent-of-its-column-before-2013")
                m = 0
            } else if (document.compatibilityMode ?? 12) < 15 {
                m = max(_px(sides.left + min(lead, 0)) + max(m, first), 0) + _px(sides.right)
            } else {
                m = max(m > 0 ? _px(sides.left) + m : 0, _px(sides.left + lead) + first, 0) + _px(sides.right)
            }
            unparted = max(widest > 0 ? _px(sides.left) + widest : 0, _px(sides.left + lead) + opening, 0) + _px(sides.right)
        } else {
            m = max(m, first) + (_wordList(p, document).map { _px($0.left) } ?? _px(sides.left)) + _px(sides.right)
            unparted = max(widest, opening) + (_wordList(p, document).map { _px($0.left) } ?? _px(sides.left)) + _px(sides.right)
        }
        if !contentFit { _cellMins[i] = (m, max(m, unparted)) } else { _cellFitMins[i] = m }
        return m
    }

    /// The widest a paragraph of a cell is set (px): its longest line
    /// unparted, and its side indents, as `_minContent` measures them.
    func _maxContent(_ i: Int, _ p: RichParagraph, _ document: RichDocument) -> Double {
        _ = _minContent(i, p, document)
        return _cellMins[i]!.max
    }

    public func previewColumns(_ table: String, _ widths: [Double]?, _ document: RichDocument) {
        if widths == nil { _columnPreview[table] = nil } else { _columnPreview[table] = widths }
        _tablesDirty = true
        // (Its cells are laid out afresh, their rows' places unset, so placement must reach every one of them: a click
        // on a column border, which previews no change, otherwise left the rows where a fresh layout puts them, all
        // at the table's top, and the table vanished from the page.)
        for i in document.paragraphs.indices where document.paragraphs[i].cell?.table == table {
            _painters[i]?.dispose()
            _painters[i] = nil
            _firstDirty = min(_firstDirty ?? i, i)
            _lastDirty = max(_lastDirty, i)
        }
        _topsValid = false
    }

    /// The column border under a document-space point, within `reach` px:
    /// the table and the index of the column whose right edge it is.
    public func columnBorder(at point: Offset, reach: Double = 4) -> (table: String, column: Int)? {
        guard !_rowTops.isEmpty else { return nil }
        let i = paragraphIndex(atY: point.dy)
        guard let c = _cells[i], point.dy >= c.rowTop, point.dy <= c.rowTop + c.rowHeight,
              let widths = _columnWidths[c.table] else { return nil }
        var x = c.colLeft - widths.prefix(c.column).reduce(0, +)
        for (k, w) in widths.enumerated() {
            x += w
            if abs(point.dx - x) <= reach { return (c.table, k) }
        }
        return nil
    }

    /// The row whose bottom border lies within `reach` of the point (flow coordinates): its table, row, current height in
    /// points, and the table's left and right edges as offsets from the point's x. Rows a tall cell spans are skipped.
    public func rowBorder(at point: Offset, reach: Double = 4) -> (table: String, row: Int, height: Double, left: Double, right: Double)? {
        guard !_rowTops.isEmpty else { return nil }
        let i = paragraphIndex(atY: point.dy - reach)
        guard i >= 0, i < _cells.count, let c = _cells[i], c.rowSpan == 1,
              abs(point.dy - (c.rowTop + c.rowHeight)) <= reach, let widths = _columnWidths[c.table] else { return nil }
        let left = c.colLeft - widths.prefix(c.column).reduce(0, +)
        let right = left + widths.reduce(0, +)
        guard point.dx >= left - reach, point.dx <= right + reach else { return nil }
        return (c.table, c.row, c.rowHeight / (theme.pixelsPerPoint * scale), left - point.dx, right - point.dx)
    }

    /// The table whose cells lie under a flow point, if any.
    public func table(at point: Offset) -> String? {
        guard !_rowTops.isEmpty else { return nil }
        let i = paragraphIndex(atY: point.dy)
        guard i >= 0, i < _cells.count, let c = _cells[i], point.dy >= c.rowTop, point.dy <= c.rowTop + c.rowHeight,
              let widths = _columnWidths[c.table] else { return nil }
        let left = c.colLeft - widths.prefix(c.column).reduce(0, +)
        guard point.dx >= left, point.dx <= left + widths.reduce(0, +) else { return nil }
        return c.table
    }

    /// A table's top-left corner in flow coordinates: its left edge and its first row's top.
    public func tableOrigin(of table: String) -> Offset? {
        guard let i = _cells.firstIndex(where: { $0?.table == table }), let c = _cells[i],
              let widths = _columnWidths[table] else { return nil }
        return Offset(c.colLeft - widths.prefix(c.column).reduce(0, +), c.rowTop)
    }

    /// A table's height in flow pixels: its first row's top to its last row's bottom.
    public func tableHeight(of table: String) -> Double? {
        let rows = _cells.compactMap { $0 }.filter { $0.table == table }
        guard let top = rows.map(\.rowTop).min(), let bottom = rows.map({ $0.rowTop + $0.rowHeight }).max() else { return nil }
        return bottom - top
    }

    /// Where a table's move handle sits on the canvas: a small square just outside its top-left corner, as Word draws it.
    public func tableHandleRect(of table: String) -> Rect? {
        guard let o = tableOrigin(of: table), let corner = canvasRects(Rect.fromLTWH(o.dx, o.dy, 1, 1)).first else { return nil }
        let pt = theme.pixelsPerPoint * scale
        let size = 8 * pt, gap = 2 * pt
        return Rect.fromLTWH(corner.left - gap - size, corner.top - gap - size, size, size)
    }

    /// A table's column widths as laid out, in points.
    public func columnWidths(of table: String) -> [Double]? {
        _columnWidths[table].map { $0.map { $0 / (theme.pixelsPerPoint * scale) } }
    }

    /// Stack the blocks: ordinary paragraphs one under another, a table row's
    /// cells side by side with each column's paragraphs stacked inside it.
    func _placeBlocks(_ document: RichDocument, from start: Int = 0, settled: Int = Int.max, edited: Int? = nil) {
        let n = _heights.count
        _placedCells = 0
        _tailShift = nil
        // The cells merged down from their row (rowSpan > 1), in order, and where
        // each paragraph's run of one table's cells begins: a row asks which cells
        // above it reach into it, and walking back over every paragraph of a
        // 2,800-row table for each row took seconds a keystroke.
        var merged: [(at: Int, row: Int, last: Int)] = []
        var runStart = [Int](repeating: 0, count: n)
        for m in 0 ..< n {
            guard let e = _cells[m] else { runStart[m] = m; continue }
            runStart[m] = m > 0 && _cells[m - 1]?.table == e.table ? runStart[m - 1] : m
            if e.rowSpan > 1 { merged.append((m, e.row, e.row + e.rowSpan - 1)) }
        }
        /// `body(at, row, lastRow)` for each merged cell of `table`'s run of
        /// cells ending just above `upTo`, nearest first, until it returns false.
        func eachMerged(above upTo: Int, in table: String, _ body: (Int, Int, Int) -> Bool) {
            guard upTo > 0, upTo <= n, _cells[upTo - 1]?.table == table else { return }
            let floor = runStart[upTo - 1]
            var lo = 0, hi = merged.count
            while lo < hi { let mid = (lo + hi) / 2; if merged[mid].at < upTo { lo = mid + 1 } else { hi = mid } }
            var j = lo - 1
            while j >= 0, merged[j].at >= floor {
                if !body(merged[j].at, merged[j].row, merged[j].last) { return }
                j -= 1
            }
        }
        var i = min(start, n)
        // Continue below the block before the restart, which is as it was;
        // the restart index's own top may belong to a paragraph that moved.
        var y = 0.0
        if i > 0 {
            if let c = _cells[i - 1] {
                y = c.rowTop + c.ownRowHeight
                // (A table floating over the text took none: the text
                // goes on from where the table began.)
                if _floatsOver(c.table, document) {
                    var k = i - 1
                    while k > 0, _cells[k - 1]?.table == c.table { k -= 1 }
                    y = _cells[k]!.rowTop - _px(document.tableStyles[c.table]?.floatOffsetY ?? 0)
                }
            } else { y = _tops[i - 1] + _heights[i - 1] }
        }
        // Whether row `row` of `table`, first paragraph `f`, begins clean: the row above is its neighbour (no row of
        // merged cells alone between them) and no cell from above reaches into it. Its rows' heights then depend on
        // nothing above it, and nothing above on it.
        func clean(_ f: Int, _ table: String, _ row: Int) -> Bool {
            guard row > 0, f > 0, let above = _cells[f - 1], above.table == table, above.row == row - 1 else { return false }
            var reaches = false
            eachMerged(above: f, in: table) { _, _, last in
                if last >= row { reaches = true; return false }
                return true
            }
            return !reaches
        }
        // (A key in a row of a table is placed again from the nearest row at or above it that begins clean, at the top
        // the last placement gave it, where that top is the plain running sum of the rows above (`plainTop`), rather
        // than from the table's first row; and placement stops at a row below that begins clean and comes out where it
        // was. bug65649 placed the 4,858 paragraphs of its table again at every key.)
        let rowsOnly = settled != Int.max && _avoidBands.isEmpty && _followBands.isEmpty
        var resume: (at: Int, y: Double)? = nil
        if rowsOnly, let e = edited, e > i, e < n, let c = _cells[e], _cells[i]?.table == c.table,
           !_floatsOver(c.table, document), document.tableStyles[c.table]?.floatOffsetY == nil {
            var f = e
            while f > i, _cells[f - 1]!.row == _cells[f]!.row { f -= 1 }
            while f > i {
                let row = _cells[f]!.row
                var end = f
                while end < n, let d = _cells[end], d.table == c.table, d.row == row { end += 1 }
                if clean(f, c.table, row), let k = (f ..< end).first(where: { _cells[$0]!.plainTop }) {
                    resume = (f, _cells[k]!.rowTop)
                    i = f
                    y = _cells[k]!.rowTop
                    break
                }
                f -= 1
                while f > i, _cells[f - 1]!.row == _cells[f]!.row { f -= 1 }
            }
        }
        var stops = true
        // (W-PERF-22: past the change, a block that begins clean but out by the change's height may move every block
        // below by it, once a pass; `_tailShifts` says where it may.)
        let placedFrom = i
        var shiftAt = -1, stopDelta = 0.0
        func tryShift(_ k: Int, _ top: Double) -> Bool {
            shiftAt = n
            guard _tailShifts(from: k, by: top - _rowTops[k], n, document) else { return false }
            stopDelta = top - _rowTops[k]
            return true
        }
        while i < n {
            // Past the last change, a block whose top is unchanged means
            // every block below is too (heights above it are the same).
            guard let c = _cells[i] else {
                // The space before it lies over the space after the
                // paragraph above (`theme.collapsesParagraphSpacing`).
                // (Beside a float whose rows are measured by now: laid out again
                // with its lines held in — see `lineIndents`.)
                if _besidePending.contains(i) {
                    _besidePending.remove(i)
                    _layoutParagraph(i, document.paragraphs[i], document)
                }
                let top = y - _sharedSpace(i, document)
                if i > settled, _rowTops[i] == top { return }
                if i > settled, shiftAt < i, rowsOnly {
                    if _tailShifts(from: i, by: top - _rowTops[i], n, document) { _shiftTail(from: i, by: top - _rowTops[i], n, placedFrom: placedFrom); return }
                    shiftAt = n
                }
                _tops[i] = top
                _rowTops[i] = top
                y = top + _heights[i]
                i += 1
                continue
            }
            if i > settled, _rowTops[i] == y { return }
            if i > settled, shiftAt < i, rowsOnly {
                if _tailShifts(from: i, by: y - _rowTops[i], n, document) { _shiftTail(from: i, by: y - _rowTops[i], n, placedFrom: placedFrom); return }
                shiftAt = n
            }
            // The table: every row of it, placed in turn; a cell spanning
            // rows takes its height from the rows it covers, and stretches
            // the last of them when its own content is taller.
            let table = c.table
            let ins = _cellInsets(table, document)
            var rows: [(first: Int, end: Int, top: Double, height: Double)] = []
            let partFrom = i, partY = y
            // The room a rule takes (`theme.tableRulesTakeRoom`): the
            // first row's top one, and every row's bottom one.
            let ts = document.tableStyles[table]
            let floatsFrom = _floatsOver(table, document) ? y : nil
            // What of each cell paragraph's space before lies over the
            // space after the one above it in its cell (`_cellSharedSpace`).
            var sharedMemo: [Int: Double] = [:]
            func shared(_ k: Int) -> Double {
                if let v = sharedMemo[k] { return v }
                let v = _cellSharedSpace(k, document)
                sharedMemo[k] = v
                return v
            }
            if theme.wordRules, let down = ts?.floatOffsetY { y += Self._q(_px(down)) }
            // (A table floating over the text of a header or footer, raised by a negative
            // `w:tblpY`, stands that far above the line it hangs from — off the page's head
            // too: LibreOffice's tdf105688 header table, tblpY -1554 twips, has its
            // text 78pt higher in Word's print than the line set it in the flow.)
            else if theme.wordRules, floatsFrames, floatsFrom != nil, let up = ts?.floatRaiseY { y -= _px(up) }
            func rule(_ side: String, _ on: Bool?) -> Double {
                // (Under Word's rules each cell carries its own row's
                // rules in its margins — its own sides, the row above's,
                // a double line's three widths: `_layoutParagraph`.)
                guard theme.tableRulesTakeRoom, !theme.wordRules, on ?? ts?.borders ?? true else { return 0 }
                return _px(ts?.edgeWidths[side] ?? ts?.borderWidth ?? 0.5)
            }
            var rules: [(above: Double, below: Double)] = []
            // (A row of continuation cells alone, where a merged first-row cell's span ends, stands its stated height and the room of the foot line the file draws nowhere: lab sa1f9.)
            func spanFoot(_ row: Int, _ upTo: Int) -> Double {
                guard theme.wordRules, RichTextTheme.wordWindowsPages else { return 0 }
                var foot = 0.0
                eachMerged(above: upTo, in: table) { m, first, last in
                    guard last == row, first < row else { return true }
                    if let ref = document.paragraphs[m].cell, ref.row + ref.rowSpan - 1 == row, ref.row < row, let style = ref.spanFootStyle, style != "nil", style != "none" {
                        foot = _px(Self._ruleRoom(style, ref.spanFootWidth))
                        return false
                    }
                    // (A foot the file states in the span's last part: sa1 8b5747ec's rows 1-2
                    // merged, the last part's bottom sz4, stand 0.43 over their stated
                    // sum between the rules in Word's print.)
                    if let ref = document.paragraphs[m].cell, ref.row + ref.rowSpan - 1 == row, ref.row < row - 0, row - ref.row - 1 < ref.continuationBordersXML.count,
                       let side = Self._cellSide(ref.continuationBordersXML[row - ref.row - 1], "bottom") {
                        foot = _px(Self._ruleRoom(side.style, side.width))
                        return false
                    }
                    return true
                }
                return foot
            }
            // (Placed from a row inside it: the rows above stand as placed, held here by empty rows that ask nothing.)
            let inside = resume?.at == i
            if inside { for _ in 0 ..< c.row { rows.append((i, i, y, 0)); rules.append((0, 0)) } }
            let mayStop = stops && rowsOnly && floatsFrom == nil
            var stopped = false
            var k0 = i
            while k0 < n, let d = _cells[k0], d.table == table {
                if mayStop, k0 > settled, k0 > i, _cells[k0]!.plainTop, _rowTops[k0] == y || shiftAt < k0, clean(k0, table, d.row),
                   _rowTops[k0] == y || tryShift(k0, y) {
                    stopped = true
                    break
                }
                // A row with no paragraph of its own — every cell of it
                // merged down from above — is a row all the same: as
                // tall as the file says, and counted by the cells that
                // span it. (Left out, a cell merged over three rows was
                // measured against the row after them, never stretched
                // its own, and ran into the text below.)
                while rows.count < d.row {
                    let h = Self._q(_px(document.tableStyles[table]?.rowHeights[rows.count] ?? 0) + spanFoot(rows.count, k0))
                    rows.append((k0, k0, y, h))
                    rules.append((0, 0))
                    y += h
                }
                var j = k0
                while j < n, let d2 = _cells[j], d2.table == table, d2.row == d.row { j += 1 }
                // (A row the block's natural height puts in a band of a floating table of its cell steps
                // down to the band's foot, once for each: see `_avoidBands`.)
                if !_avoidBands.isEmpty || !_followBands.isEmpty, d.row > 0 {
                    var natural = 0.0
                    var column: [Int: Double] = [:]
                    for k in k0 ..< j { if let e = _cells[k], e.rowSpan == 1 { column[e.column, default: e.pad.top + e.pad.bottom] += _heights[k] } }
                    natural = column.values.max() ?? 0
                    for band in _avoidBands where band.top > 0.5 && y < band.bottom - 0.01 && y + natural > band.top + 0.01 { _avoidPush += band.bottom - y; y = band.bottom }
                    // (The floats anchored after the block stand from its natural foot, pushed by what it was not.)
                    if !(j < n && _cells[j]?.table == table) {
                        for follower in _followBands {
                            let top = y + natural - _avoidPush + follower.dy, bottom = top + follower.height
                            if y < bottom - 0.01 && y + natural > top + 0.01 { _avoidPush += bottom - y; y = bottom }
                        }
                    }
                }
                // (The empty paragraph that closes a merged cell of exact-height rows asks nothing of what
                // follows the table, though its number is still drawn: Word for Windows' lab amd5 b3,
                // lo-8ab44df5's empty "b)" — its spacing after 0, 6, 12 or 200 puts the next paragraph at the
                // same y, where in an unmerged cell it is a line like any other. Top-aligned cells only: a centred one
                // (zh-884c6e3e p2, zh-b0401810 p15) still holds the line, and the text above it stands as Word's.)
                if theme.wordRules, RichTextTheme.wordWindowsPages {
                    for k in k0 + 1 ..< j {
                        guard let cell = _cells[k], cell.rowSpan > 1, cell.verticalAlign == nil || cell.verticalAlign == "top", _cells[k - 1]!.column == cell.column,
                              k + 1 == j || _cells[k + 1]!.column != cell.column,
                              (cell.row ... min(rows.count + 1000, cell.row + cell.rowSpan - 1)).allSatisfy({ ts?.rowsExactHeight.contains($0) ?? false }) else { continue }
                        let q = document.paragraphs[k]
                        if q.text.isEmpty, q.image == nil, q.inlineImages.isEmpty { _heights[k] = Self._q(0.01) }
                    }
                }
                var stack: [Int: Double] = [:]
                var cellBands: [Int: [(top: Double, bottom: Double)]] = [:]
                var rowHeight = 0.0
                var ruled = 0.0
                var padded = 0.0
                var paddedBelow = 0.0
                var bareHeight = 0.0
                let ruleAbove = rows.isEmpty ? rule("top", ts?.edges?.top) : 0
                let lastRow = !(j < n && _cells[j]?.table == table)
                let ruleBelow = lastRow ? rule("bottom", ts?.edges?.bottom) : rule("insideH", ts?.edges?.insideH)
                for k in k0 ..< j {
                    let cell = _cells[k]!
                    if RichTextTheme.wordWindowsPages, cell.rowSpan > 1 {
                        // (A merged cell of the first row takes room for its top line when the row holds nothing else: 1f900e58's merged header row is 1 pt taller in Word's print; a merged cell starting mid-table does not, 5393bae9, nor does one beside single cells, xd b88f2314 / 55680978.)
                        if cell.row == 0, (k0 ..< j).allSatisfy({ _cells[$0]!.rowSpan > 1 }) { ruled = max(ruled, cell.rules) }
                    }
                    if cell.rowSpan == 1 {
                        ruled = max(ruled, cell.rules); padded = max(padded, cell.pad.top + cell.pad.bottom)
                        // (The margin alone: `pad.bottom` holds the rule under it.)
                        paddedBelow = max(paddedBelow, cell.pad.bottom - cell.ruleBelow)
                    }
                    let offset = stack[cell.column].map { $0 - shared(k) } ?? 0
                    // (An empty line that meets the band of a top-and-bottom picture an earlier paragraph of the cell anchors stands at its
                    // foot, as the lines in the body: `cellBands`.)
                    if theme.wordRules, RichTextTheme.wordWindowsPages, cell.rowSpan == 1, let bands = cellBands[cell.column], !bands.isEmpty,
                       document.paragraphs[k].text.unicodeScalars.allSatisfy({ $0 == "\u{FFFC}" || $0 == " " || $0 == "\n" }) {
                        var top = offset + _spaceBefore[k]
                        let line = _markLineHeight(k, document)
                        var push = 0.0
                        var steps = 0
                        while steps < 20, let b = bands.first(where: { $0.top < top + line - 0.01 && $0.bottom > top + 0.01 }) { push += b.bottom - top; top = b.bottom; steps += 1 }
                        if push > 0.01 {
                            RuleTrace.hit("word-cell-empty-line-meeting-a-picture-band-stands-at-its-foot")
                            push = Self._q(push); _spaceBefore[k] += push; _heights[k] += push
                        }
                    }
                    _tops[k] = y + Self._q(ruleAbove + cell.pad.top + offset)
                    if RichTextTheme.wordWindowsPages, let image = document.paragraphs[k].image, image.float == nil, image.textBox?.growsToFit == true {
                        _blockPush[k] = _textBox(image, document).map { $0.layout._avoidPush }.flatMap { $0 > 0.01 ? $0 : nil }
                    }
                    _rowTops[k] = y
                    stack[cell.column] = offset + _heights[k]
                    if theme.wordRules, RichTextTheme.wordWindowsPages, cell.rowSpan == 1 {
                        for image in document.paragraphs[k].inlineImages.inOrder + [document.paragraphs[k].image].compactMap({ $0 }) {
                            guard let f = image.float, f.takesRoom || f.bandsPage, !f.wraps, f.verticalAlign == nil, f.verticalFrom == "paragraph", f.wrapSide == nil,
                                  image.height > 0, _px(f.y) >= _spaceBefore[k] + _markLineHeight(k, document) - 0.01 else { continue }
                            cellBands[cell.column, default: []].append((top: offset + _px(f.y) - _px(f.distanceTop), bottom: offset + _px(f.y + image.height + f.effectBottom + f.distanceBottom)))
                        }
                    }
                    // A spanning cell's content counts against the rows it
                    // spans, below; a turned cell's against the placed height.
                    // (An empty cell whose end mark the file hides
                    // (`w:hideMark`) asks nothing of its row: Word sizes the
                    // row by its other cells and its stated height — lab
                    // `rm6`, zh-ae655121's floating signature table, 5pt
                    // shorter with the marks hidden than without.)
                    // (A picture is not nothing: LibreOffice's floattable-del-empty,
                    // a picture alone in a hideMark cell, stands 104pt tall in Word's
                    // print, where its row collapsed here and the picture was never drawn.)
                    // (Nor is a list label: xs dc363b28's header cell, an empty bulleted paragraph under hideMark, keeps its
                    // 11.8pt line in Word's print and the body stands under it.)
                    let hidden = theme.wordRules && document.paragraphs[k].text.isEmpty
                        && document.paragraphs[k].image == nil && document.paragraphs[k].inlineImages.isEmpty
                        && (document.paragraphs[k].cell?.keptPropertiesXML?.containsSubstring("w:hideMark") ?? false)
                        && (document.paragraphs[k].style.list == nil || (listLabel(k, document) ?? "").isEmpty)
                    if cell.rowSpan == 1, !cell.vertical, !hidden {
                        // (PowerPoint's print, lab tbl-lnspc: a percent line spacing above 100% adds to the
                        // FIRST line of a cell's paragraph only about (m-1) x size - 0.083 x size, not the full
                        // (m-1) x 1.2 x size: 18pt at 115% is a row 37.15pt, 150% 43.24pt, 24pt 2 lines 115%
                        // 77.84pt; later lines pitch at m x 1.2 x size as here. The text sits where it did.)
                        let trim = _slidesCellFirstLineTrim(k, document)
                        let lastTrim = _slidesCellLastLineTrim(k, document)
                        rowHeight = max(rowHeight, offset + _heights[k] - trim - lastTrim + cell.pad.top + cell.pad.bottom)
                        bareHeight = max(bareHeight, offset + _heights[k] - trim - lastTrim + cell.pad.top + cell.pad.bottom - cell.rules)
                        // (And as tall as a float its text wraps round reaches,
                        // where it stands in the cell (`_floatRect`, no higher
                        // than the row's top): zh-ab9cbe66's flow charts, 632pt
                        // groups held to their rows, have the text after their
                        // tables on the next page in Word's print, where ours
                        // set it over the chart.)
                        if theme.wordRules {
                            for image in document.paragraphs[k].inlineImages.inOrder + [document.paragraphs[k].image].compactMap({ $0 }) {
                                guard let f = image.float, f.wraps, f.verticalAlign == nil else { continue }
                                var h = _px(image.height + image.effectBottom + f.distanceBottom)
                                // (A table nested in the cell and floating is as tall as it
                                // lays out, not the 1pt its object says: LibreOffice's
                                // tdf170477, a 3547-twip row with a floating table down to
                                // 184.0pt, is 184.0 in Word's print and was 178.4 here.)
                                if image.textBox?.growsToFit == true, f.againstText || (RichTextTheme.wordWindowsPages && f.horizontalFrom == "cell"), k < _imageSize.count, let size = _imageSize[k] {
                                    h = size.height + _px(image.effectBottom + f.distanceBottom)
                                }
                                let top: Double
                                switch f.verticalFrom {
                                case "paragraph", "line":
                                    // (A float anchored after a block that stepped down keeps the place it had: `_avoidPush`.)
                                    var kept = 0.0
                                    if RichTextTheme.wordWindowsPages, !f.fromCellTop, f.againstText {
                                        var m = k - 1
                                        while m >= 0, let e = _cells[m], e.table == cell.table, e.row == cell.row, e.column == cell.column { kept += _blockPush[m] ?? 0; m -= 1 }
                                    }
                                    top = max(0, (f.fromCellTop && RichTextTheme.wordWindowsPages ? 0 : offset - kept) + cell.pad.top + _px(f.y))
                                // (From under the row's top line, as its text:
                                // Word's p17 row is the chart's 632.4pt and 0.7,
                                // 121.9 to 755.0 between its lines; from the
                                // row's very top ours was 632.3, and the next
                                // row parted where Word's goes over whole.)
                                // (And 0.72pt more, whatever its rules: lab
                                // `rb` (Mac, Word 16, zh-ab9cbe66's chart row
                                // alone, borders of ¼, ½, 1½pt and none) has
                                // the row's inside 633.12 every time, the
                                // 632.4pt extent and 0.72 — not the effect
                                // extent's 2.1.)
                                case "page", "margin": top = cell.pad.top + _px(0.72)
                                default: continue
                                }
                                rowHeight = max(rowHeight, top + h)
                                // (A picture that is the whole of its paragraph, with the cell's next paragraph set beside it, is the cell's content
                                // height for a centred or bottom cell: sa2 af8615a0's logo cell, 45.75pt in Word's print, where ours took the
                                // text's 36.8 and set it 4.5pt low.)
                                if RichTextTheme.wordWindowsPages, image.textBox == nil, !f.takesRoom, f.horizontalFrom == "column", f.horizontalAlign == nil, !document.isPageHeaderPart,
                                   document.paragraphs[k].text.isEmpty, k + 1 < document.paragraphs.count, document.paragraphs[k + 1].cell == document.paragraphs[k].cell {
                                    _floatReach[k] = max(_floatReach[k], top + h - cell.pad.top)
                                    RuleTrace.hit("word-cell-content-height-holds-the-picture-its-next-paragraph-stands-beside")
                                }
                                // (A table floating in the cell with no room beside it — wider than the cell's text
                                // from its offset — has the anchor's empty line set under it, and the row holds that
                                // line: lo-9fa3dedd's Table3 ends at 531 in a cell that ends at 545 in Word's print.)
                if RichTextTheme.wordWindowsPages, image.textBox?.growsToFit == true, f.horizontalFrom == "cell", f.fromCellText, !f.fromCellTop,
                                   f.horizontalAlign == nil, document.paragraphs[k].text.unicodeScalars.allSatisfy({ $0 == "\u{FFFC}" || $0 == "\n" }),
                                   _px(f.x) > 0, _px(f.x) + _px(image.width) > cell.colWidth + 0.01,
                                   rowHeight < top + h + max(_heights[k], _markLineHeight(k, document)) {
                                    RuleTrace.hit("word-cell-line-under-a-floating-table-with-no-room-beside-it")
                                    rowHeight = top + h + max(_heights[k], _markLineHeight(k, document))
                                }
                                if f.fromCellTop, RichTextTheme.wordWindowsPages, image.textBox?.growsToFit == true { _floatReach[k] = max(_floatReach[k], top + h - cell.pad.top) }
                            }
                        }
                    }
                }
                // (A cell merged down into this row rules it as its own
                // cells do, by the top line its continuation states, though
                // no line is drawn there: zh-ae655121's balance sheet heads
                // three cells merged over two rows, each continuation
                // stating a double line on top, and Word's second row is
                // 37.6pt "at least" and that line's 2.25 — ours took only
                // its own cells' half-point line, and every row after it
                // stood 1.75pt high.)
                if theme.wordRules, d.row > 0 {
                    eachMerged(above: k0, in: table) { m, first, last in
                        guard first < d.row, last >= d.row else { return true }
                        if let ref = document.paragraphs[m].cell, ref.row < d.row, ref.row + ref.rowSpan - 1 >= d.row {
                            // (Where the span ends, its undrawn foot takes room: lab sa1f9.)
                            if RichTextTheme.wordWindowsPages, ref.row + ref.rowSpan - 1 == d.row, let style = ref.spanFootStyle, style != "nil", style != "none" {
                                ruled = max(ruled, _px(Self._ruleRoom(style, ref.spanFootWidth)))
                            }
                            let at = d.row - ref.row - 1
                            if at < ref.continuationBordersXML.count, let side = Self._cellSide(ref.continuationBordersXML[at], "top") {
                                ruled = max(ruled, _px(Self._ruleRoom(side.style, side.width)))
                            } else if !(at < ref.continuationBordersXML.count && (ref.continuationBordersXML[at]?.containsSubstring("<w:top ") ?? false)),
                                      ts?.edges?.insideH ?? ((ts?.borders ?? false) && !(ts?.bordersFromCells ?? false)) {
                                // (One that states no top at all takes the table's line
                                // between rows, as any cell's unstated top
                                // does: zh-db07d44e's indicator table, its
                                // first column merged down the rows and
                                // the others saying nil above and below,
                                // has rows of at least 22.7pt 23.2 apart
                                // in Word's print — the table's insideH
                                // half point — and ours 22.7, two rows a
                                // page more. Not one stating nil: its next
                                // table's continuations say nil above, and
                                // its rows stand 22.7 apart.)
                                ruled = max(ruled, _px(Self._ruleRoom(ts?.edgeStyles["insideH"] ?? ts?.borderStyle, ts?.edgeWidths["insideH"] ?? ts?.borderWidth ?? 0.5)))
                            }
                        }
                        return true
                    }
                }
                // (A row stands as tall as its tallest cell's text and margins
                // and the line the row's other cells draw, even where the
                // tallest cell hides that line itself: zh-6e7ff836's p19 table,
                // insideH sz4, its text cells stating nil above and below while
                // the two cells beside them keep the line, has every such row
                // 48.48 in Word's print for three exact 16pt lines, ours 48.0 —
                // 4.6pt short by the page foot, a row's line left on the page.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, ruled > 0 {
                    RuleTrace.hit("word-row-takes-the-line-its-other-cells-draw")
                    rowHeight = max(rowHeight, bareHeight + ruled)
                }
                // (A row of spanning or turned cells alone is still its
                // margins tall.)
                // (The margins its own cells state, where they state them: lo-152d87fe's
                // footer table, a top margin of 32.4pt for its icon cells and 7.2 for its
                // text row's, set that row 32.4 tall by the table's, and its footer stood
                // 12.5pt too high under Word's print.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, k0 < j {
                    let own = (k0 ..< j).map { _cells[$0]!.pad.top + _cells[$0]!.pad.bottom }.max() ?? 0
                    if abs(own - (ins.top + ins.bottom)) > 0.01 { RuleTrace.hit("word-row-is-its-cells-own-margins-tall") }
                    rowHeight = max(rowHeight, own)
                } else {
                    rowHeight = max(rowHeight, ins.top + ins.bottom)
                }
                // A row the file gave a height: at least that tall.
                // (And its rules: the height is the room between them.)
                // An exact one is that tall with its rules, whatever is in it.
                if let least = document.tableStyles[table]?.rowHeights[d.row] {
                    let exact = theme.wordRules && (document.tableStyles[table]?.rowsExactHeight.contains(d.row) ?? false)
                    // (An "at least" height is the room between the
                    // cells' margins, too, under Word's rules: labs `rm1`–
                    // `rm3`, Word 16 in modes 14 and 15, 2026-10-15 — rows
                    // that say at least 28.65pt are 29.15 with no margin,
                    // 29.9 with a cell's 0.75pt top margin, 34.15 with 5pt
                    // above, 39.15 with 5pt above and below, the table's
                    // margins as the cell's; an exact one stays 28.65.
                    // zh-a4b0f6ea's form of such rows ran 10pt short.)
                    let around = theme.wordRules ? max(ruled, padded) : ruled
                    // (The last row's own bottom line hangs under an exact
                    // height, not inside it: zh-ae655121's budget tables
                    // end on a 36.05pt row over a 0.75pt double line, and
                    // Word's print centres the row's text in all 36.05 and
                    // sets the text after the table the line's 2.2 lower.
                    // Ours had taken the line from the row's room, the text
                    // 1.1 high and the table that much short.)
                    // (A heavy line only: a single 0.5pt one stays inside, as
                    // the Mac's lab `rb` has it — an exact 567-twip last row
                    // ruled sz4 under is 28.32 between its rules' centres in
                    // Word's print, ours 28.84, and zh-5c6ff0d7's closing
                    // note lost its page by 3 twips.)
                    let below = (k0 ..< j).map { _cells[$0]!.ruleBelow }.max() ?? 0
                    // (In Word for Windows a single one the table draws hangs
                    // under it too: zh-884c6e3e's tables of exact rows, ruled
                    // sz4 by `w:tblBorders`, stand their rows' sum and the
                    // line apart in the word-win print, the text after each
                    // 0.47 lower than ours, and its p2 took a line Word's
                    // leaves for p3. Not one the cells state for themselves:
                    // zh-5c6ff0d7's, under no table line, stays inside as
                    // the Mac's does, and its note keeps its page.)
                    // (Word for Mac too: zh-884c6e3e's fresh Mac print sets the
                    // text after each such table about the line lower, and its
                    // p2 leaves "房交付之月…" for p3. The Mac's lab `rb`,
                    // which kept a single line inside, ruled its cells, not
                    // the table.)
                    // (Its cells stating the line as well change nothing
                    // where the table draws one: zh-78d8bd98's p7 table, sz4
                    // by `w:tblBorders` and by every cell's `w:tcBorders`,
                    // ends on an exact 25.3pt row whose text Word's print
                    // centres in all of it, the text after the table 0.5
                    // lower than ours, which had the row's text 0.25 high.)
                    let ownBottom = document.tableStyles[table].map { !$0.bordersFromCells && ($0.edges?.bottom ?? $0.borders) } ?? false
                    let tableLine = below > 0
                        && (ownBottom || !(k0 ..< j).contains { Self._cellSide(document.paragraphs[$0].cell?.bordersXML, "bottom") != nil })
                    let hung = exact && lastRow && (below > _px(1) || tableLine) ? below : 0
                    // (An exact one is that tall and its cells' bottom margin
                    // under it: the Mac's lab `rh` (zh-0243e7fc's package,
                    // modes 14 and 15) — its exact rows, the table's margins
                    // 0, 15 and 100 twips above and below, are 0.01, 0.76
                    // and 5.00pt over their height between rules on average
                    // over 18 rows; 100 above alone 0.01, 100 below alone
                    // 5.00. Its 15-twip margins had each row 0.75 short in
                    // ours, a line a page by page 9.)
                    let before = rowHeight
                    rowHeight = exact ? _px(least) + hung + (theme.wordRules ? paddedBelow : 0) : max(rowHeight, _px(least) + around)
                    // (A floating table's row that says it is taller than a page, with its
                    // content in less, is cut at the page in Word's print: lo-a48482e7's
                    // two 283pt rows are each one 166pt page, no second part follows.)
                    let pageRoom = _px(pageSetup(forPage: 0).height - pageSetup(forPage: 0).marginTop - pageSetup(forPage: 0).marginBottom)
                    if theme.wordRules, RichTextTheme.wordWindowsPages, !exact, document.tableStyles[table]?.keptPosition != nil,
                       rowHeight > pageRoom + 0.01, before <= pageRoom + 0.01 {
                        RuleTrace.hit("word-floating-row-taller-than-a-page-is-cut-at-the-page")
                        rowHeight = pageRoom - max(below, _px(0.5))
                    }
                }
                rowHeight += ruleAbove + ruleBelow
                rowHeight = Self._q(rowHeight)
                rules.append((ruleAbove, ruleBelow))
                for k in k0 ..< j {
                    _cells[k]!.rowTop = y
                    _cells[k]!.rowHeight = rowHeight
                    _cells[k]!.ownRowHeight = rowHeight
                    _cells[k]!.firstInRow = k == k0
                }
                rows.append((k0, j, y, rowHeight))
                y += rowHeight
                k0 = j
            }
            // (… and so are such rows after the last that has one.)
            while theme.wordRules, !stopped, !rows.isEmpty, rows.count <= _tableRows[table] ?? 0 {
                let h = Self._q(_px(document.tableStyles[table]?.rowHeights[rows.count] ?? 0) + spanFoot(rows.count, k0))
                rows.append((k0, k0, y, h))
                rules.append((0, 0))
                y += h
            }
            // A row in which no cell stands alone — each one merged on
            // into the row below, or down from the row above — Word
            // sizes by the cells themselves: one that starts there gives
            // its first line and the space after its first paragraph,
            // one that continues gives the (empty) paragraphs the file
            // wrote in it. Beside a cell of the row's own they give
            // nothing, and a merged cell's text counts where it ends.
            // (Measured off Word's rules, 2026-10-13: two rows merged
            // whole, a 14pt line with 8pt after in each cell, are 22 and
            // 22, not 22 over both; a thin cell beside them and they are
            // its height. A table of such rows ran a page short.)
            // (The rows whose tops the passes below move: a row no pass moves stands at the running sum of the rows above it.)
            var added = rows.map { _ in false }
            // (Grown past the last row this part reached, as a merged cell taller than its rows pushes the rows below it.)
            var pushed = false
            if theme.wordRules {
                var alone = rows.map { _ in false }
                var own = rows.map { _ in 0.0 }
                var measured: [RichParagraph: Double] = [:]
                // (The document's default paragraph height, measured only when a hidden mark asks for it and once a table: it
                // was measured for every merged cell at every layout, 2% of typing in the corpus, W-PERF-16.)
                var plainMemo: Double?
                func plainHeight() -> Double {
                    if let h = plainMemo { return h }
                    let h = _defaultParagraphHeight(document); plainMemo = h; return h
                }
                // (Word for Windows lets a cell that starts in such a row
                // hold it up only where no row it reaches has a cell of its
                // own, which would take its text: zh-b8de3ae2's "比率(%)"
                // starts in an 11.3pt row and runs into the values' row, and
                // Word keeps the row at 11.3 (lab b8row9, Windows 01QbbApP),
                // where its first line made ours 13.55 and each year's rows
                // 1.9pt longer.)
                var standing = rows.map { _ in false }
                if RichTextTheme.wordWindowsPages {
                    for (r, row) in rows.enumerated() {
                        for k in row.first ..< row.end where _cells[k]!.rowSpan == 1 || _cells[k]!.vertical { standing[r] = true; break }
                    }
                }
                for (r, row) in rows.enumerated() {
                    var seen: Set<Int> = []
                    for k in row.first ..< row.end {
                        let cell = _cells[k]!
                        guard seen.insert(cell.column).inserted else { continue }
                        if cell.rowSpan == 1 || cell.vertical { alone[r] = true; continue }
                        let pads = cell.pad.top + cell.pad.bottom - cell.ruleBelow
                        let firstLine = _painters[k].flatMap { Self._lineBottoms($0).first }
                        let rests = (r + 1 ..< min(rows.count, r + cell.rowSpan)).contains { standing[$0] }
                        // (A merged cell whose end mark the file hides (`w:hideMark`)
                        // sizes each row it holds by the document's default
                        // paragraph, an empty line at the default face, line
                        // spacing and space after, whatever the cell's own
                        // paragraph says: labs vm41/vm42, dx2 hu 41d35e0f's
                        // 8pt heading over Calibri 11 defaults, 26.0 a row.)
                        let hideMerged = RichTextTheme.wordWindowsPages && cell.rowSpan > 1
                            && (document.paragraphs[k].cell?.keptPropertiesXML?.containsSubstring("w:hideMark") ?? false)
                        let plain = RichTextTheme.wordWindowsPages && cell.rowSpan > 1
                        if !rests { own[r] = max(own[r], ((hideMerged ? plainHeight() : nil) ?? firstLine.map { $0 + _spacing(k, document).after } ?? _heights[k]) + pads) }
                        let continued = document.paragraphs[k].cell?.continuationParagraphs ?? []
                        for offset in 1 ..< cell.rowSpan where r + offset < rows.count && offset - 1 < continued.count {
                            var h = 0.0
                            for p in continued[offset - 1] {
                                if measured[p] == nil { measured[p] = _detachedHeight(p, document, pair: cell.rowSpan == 2) }
                                h += measured[p]!
                            }
                            let hiddenHere = offset - 1 < (document.paragraphs[k].cell?.continuationHidden.count ?? 0)
                                && document.paragraphs[k].cell!.continuationHidden[offset - 1]
                            if plain, hiddenHere { h = plainHeight() }
                            own[r + offset] = max(own[r + offset], h + pads + cell.ruleBelow)
                        }
                    }
                }
                var shift = 0.0
                for r in rows.indices {
                    rows[r].top += shift
                    if shift != 0 { added[r] = true }
                    guard !alone[r], !(ts?.rowsExactHeight.contains(r) ?? false) else { continue }
                    let want = (own[r] + rules[r].above + rules[r].below).rounded(.up)
                    if want > rows[r].height + 0.01 {
                        shift += want - rows[r].height
                        rows[r].height = want
                    }
                }
            }
            // Stretch for spanning cells, in the order of the rows they
            // end in; later rows shift. (By the rows they start in, a
            // cell over three rows was measured before the cell beside
            // it, over two, had stretched the second — and then stood
            // that much too tall.)
            var spanning: [(first: Int, last: Int, need: Double)] = []
            var stretched = rows.map { _ in 0.0 }
            for (r, row) in rows.enumerated() {
                var stackByColumn: [Int: Double] = [:]
                for k in row.first ..< row.end {
                    let cell = _cells[k]!
                    guard cell.rowSpan > 1, !cell.vertical else { continue }
                    // (A merged cell's last empty paragraph under a hidden end mark is no part of
                    // its height, as it is none of what Word centres: sa2 25bdbf91's
                    // "Obs" cell, five lines in Word's print, 13.5pt short of ours.)
                    var spareEnd = 0.0
                    if theme.wordRules, RichTextTheme.wordWindowsPages, k > row.first, _cells[k - 1]!.column == cell.column,
                       k + 1 == row.end || _cells[k + 1]!.column != cell.column {
                        let q = document.paragraphs[k]
                        if q.text.isEmpty, q.image == nil, q.inlineImages.isEmpty,
                           q.cell?.keptPropertiesXML?.containsSubstring("w:hideMark") ?? false { spareEnd = _heights[k] }
                    }
                    stackByColumn[cell.column, default: 0] += _heights[k] - (stackByColumn[cell.column] == nil ? 0 : shared(k)) - spareEnd
                        - (stackByColumn[cell.column] == nil ? _slidesCellFirstLineTrim(k, document) : 0)
                        - (cell.rowSpan > 1 ? _slidesCellLastLineTrim(k, document) : 0)
                    let need = stackByColumn[cell.column]! + cell.pad.top + cell.pad.bottom
                    spanning.append((r, min(rows.count - 1, r + cell.rowSpan - 1), need))
                }
            }
            for (_, cell) in spanning.enumerated().sorted(by: { ($0.element.last, $0.offset) < ($1.element.last, $1.offset) }) {
                let have = rows[cell.first ... cell.last].map(\.height).reduce(0, +)
                // (Not over rows of exact height alone, which Word does not
                // grow: zh-64044a1d's "離所方式", a 5.5pt line and a 12pt one
                // merged over two 18.5pt rows, is cut off in Word's print,
                // where ours stood the form's last rows 5pt low.)
                // (Nor when the LAST row it covers is exact: Word puts the growth on that row and an exact one
                // does not give. 79a15231's header, a seal and six paragraphs merged down four rows, the last
                // exact at 20.9pt, ends there in Word's print; ours ran 75pt past it.)
                let exact = theme.wordRules && (cell.first ... cell.last).allSatisfy { ts?.rowsExactHeight.contains($0) ?? false }
                    || (theme.wordRules && RichTextTheme.wordWindowsPages && ts?.rowsExactHeight.contains(cell.last) == true)
                if cell.need > have + 0.01, !exact {
                    let extra = Self._q(cell.need - have)
                    rows[cell.last].height += extra
                    stretched[cell.last] += extra
                    for (rr, later) in rows.enumerated() where rr > cell.last { rows[rr].top = later.top + extra; added[rr] = true }
                    pushed = true
                }
            }
            // Turned cells: wrapped at the height the rows now have (as
            // PowerPoint wraps them), their lines stacking across the
            // column; a word longer than that height stretches the last
            // row the cell covers, as a spanning cell's content does.
            for (r, row) in rows.enumerated() {
                var k = row.first
                while k < row.end {
                    let cell = _cells[k]!
                    guard cell.vertical else { k += 1; continue }
                    var members = [k]
                    while members.last! + 1 < row.end, _cells[members.last! + 1]!.column == cell.column { members.append(members.last! + 1) }
                    k = members.last! + 1
                    let last = min(rows.count - 1, r + cell.rowSpan - 1)
                    let spanned = rows[r ... last].map(\.height).reduce(0, +)
                    var need = 0.0
                    for m in members {
                        let style = document.paragraphs[m].style
                        let inset = cell.pad.top + cell.pad.bottom + _px(style.indentLeft) + _px(style.indentRight)
                        guard let painter = _painters[m] else { continue }
                        var length = max(1, spanned - inset)
                        // (Laid out afresh, here and in `_wrapTurned`: moved from an earlier width its centred line
                        // stood a float's rounding off one set at this one, as a new painter's is — zh-b4d36718's
                        // turned cell, 12.599994 after a page's part against 12.601562 fresh.)
                        painter.layoutAfresh(minWidth: length, maxWidth: length)
                        // No shorter than its longest word: the paragraph
                        // engine breaks the word instead, where PowerPoint
                        // makes the row taller. (The engine knows the word
                        // only once it has wrapped: after an unconstrained
                        // layout it reports nothing.)
                        let word = painter.minIntrinsicWidth.rounded(.up)
                        // (Word breaks the word in a turned cell and keeps the row, as
                        // it does across: dx2 79ea8977's Mongolian table rows stay
                        // at 62.9pt in Word's print; ours grew them to 148.)
                        let keepsRow = theme.wordRules && RichTextTheme.wordWindowsPages
                        if word > length + 0.01, !keepsRow {
                            length = word
                            painter.layoutAfresh(minWidth: length, maxWidth: length)
                        }
                        _textWidth[m] = length
                        // (The whole merge's length as it now stands, for a page that parts the merge to wrap it back
                        // to: kept from an earlier placement it is the length before a key made a row it spans taller,
                        // and the cell was wrapped back to that, its lines unlike a fresh layout's — zh-0cd7bbaf's
                        // turned cell over six rows, 109 px set where the rows now give 126.)
                        _turnedFull[m] = length
                        _heights[m] = (_spaceBefore[m] + painter.height + _px(style.spaceAfter)).rounded(.up)
                        need = max(need, painter.longestLine + inset)
                    }
                    if need > spanned + 0.01 {
                        let extra = Self._q(need - spanned)
                        rows[last].height += extra
                        for (rr, later) in rows.enumerated() where rr > last { rows[rr].top = later.top + extra; added[rr] = true }
                        pushed = true
                    }
                }
            }
            // Second pass: final tops and heights, spanned heights for spanning cells.
            for (r, row) in rows.enumerated() {
                // Each cell's content height, for anchoring it in a taller
                // row (a turned cell's content width, across the column).
                var content: [Int: Double] = [:]
                for k in row.first ..< row.end {
                    let column = _cells[k]!.column
                    // (An empty last paragraph in a cell whose end mark is hidden
                    // (`w:hideMark`) is not part of what Word centres: zh-20c1d74a's
                    // "嘉義縣" over two rows, the empty line after it left out, stands
                    // 151.0, centred on its own; ours put it at the top, 142.0.)
                    var spare = 0.0
                    if theme.wordRules, RichTextTheme.wordWindowsPages, k > row.first, _cells[k - 1]!.column == column,
                       k + 1 == row.end || _cells[k + 1]!.column != column {
                        let q = document.paragraphs[k]
                        if q.text.isEmpty, q.image == nil, q.inlineImages.isEmpty,
                           q.cell?.keptPropertiesXML?.containsSubstring("w:hideMark") ?? false { spare = _heights[k] }
                    }
                    var anchorTrim = 0.0
                    // (Only the cell's FIRST line: the lab's cells were one paragraph, and ko-e114b968 p79's nine
                    // paragraphs at 150% centre where the full block puts them, 7.8 pt lower with a trim for each.)
                    if !theme.wordRules, _cells[k]!.rowSpan == 1, !_cells[k]!.vertical, k == row.first || _cells[k - 1]!.column != column {
                        anchorTrim = _slidesCellFirstLineTrim(k, document)
                    }
                    content[column] = (content[column].map { $0 - shared(k) } ?? 0) + _heights[k] - spare - anchorTrim - (_cells[k]!.rowSpan == 1 ? _slidesCellLastLineTrim(k, document) : 0)
                }
                // (… which reaches to the foot of a box floating over the
                // text from one of its paragraphs: Word centres
                // zh-454e2e29's two 18pt lines with the 37.75pt text box
                // anchored 4.35pt into the first — "娩假 42日" — as a
                // block 43.35pt tall, outline's effect extent and all;
                // centring the lines alone set them 3.5pt low.)
                if theme.wordRules {
                    var at: [Int: Double] = [:]
                    for k in row.first ..< row.end {
                        let column = _cells[k]!.column, top = at[column].map { $0 - shared(k) } ?? 0
                        let p = document.paragraphs[k]
                        // (Not in a cell merged down: lab `mc` on Word for Windows, zh-31d580df's
                        // "系統測試" in a centred two-row cell with a 68pt box anchored 38pt into
                        // it, stands at 264.17 on p27 whatever the box's size, height 5 to 68,
                        // top 0 or 38, text across or down: the box never counts there.)
                        // Only text boxes: zh-b24b396a's small line drawings in a
                        // centred two-row cell do count (Word agrees with the old rule).
                        let mergedDown = RichTextTheme.wordWindowsPages && _cells[k]!.rowSpan > 1
                        for image in p.inlineImages.inOrder + (p.image.map { [$0] } ?? []) {
                            guard let f = image.float, !f.takesRoom, !f.wraps, f.verticalFrom == "paragraph", f.verticalAlign == nil else { continue }
                            if mergedDown, image.textBox != nil { continue }
                            // (A float in a vertical cell is placed along the line, not across: its foot is no part of the width Word centres.)
                            if _cells[k]!.vertical { continue }
                            let foot = top + _spaceBefore[k] + _px(f.y + image.height + f.effectBottom)
                            content[column] = max(content[column] ?? 0, foot)
                        }
                        at[column] = top + _heights[k]
                    }
                }
                // The rows after it that hold no paragraph are drawn and
                // paged as part of this one: every cell of this row runs
                // on through them.
                var ghosts = 0.0, ghostCount = 0, given = stretched[r]
                var bounds: [Double] = []   // where each of those rows begins, under the row's top
                while r + ghostCount + 1 < rows.count, rows[r + ghostCount + 1].first == rows[r + ghostCount + 1].end {
                    bounds.append(row.height + ghosts)
                    ghostCount += 1
                    ghosts += rows[r + ghostCount].height
                    given += stretched[r + ghostCount]
                }
                // (And where they end at their own heights, where the text
                // merged down stretches the last: lab `gs` on Word for
                // Windows, zh-9ef811c8's "审批" row and its three (15.6,
                // 53.1, 48.95; 133.25 in all), its policy cell ten lines,
                // stands on page 6 at those heights, eight lines of it, the
                // two that stretch it going over — not parted at the last
                // row's top, as where the rows themselves do not fit.)
                if theme.wordRules, ghostCount > 0, given > 0.01 { bounds.append(row.height + ghosts - given) }
                var stack: [Int: Double] = [:]
                for k in row.first ..< row.end {
                    let cell = _cells[k]!
                    let offset = stack[cell.column].map { $0 - shared(k) } ?? 0
                    let last = min(rows.count - 1, r + cell.rowSpan - 1)
                    let spanned = cell.rowSpan > 1 ? rows[r ... last].map(\.height).reduce(0, +) : row.height
                    // (Text reading down runs from the cell's right margin to
                    // its very left edge, no margin there — lab `vs` on Word
                    // for Windows: set at the bottom, its ink stands 1.6pt
                    // off the left rule whatever the left margin (18pt) or
                    // the bottom (10); centred, half the right margin left
                    // of the middle — zh-b0401810's "职业资格证书…", which
                    // stood 3.3pt right of Word's.) A document in Word 2013's mode (compatibilityMode 15)
                    // keeps the left margin too, whatever the alignment: dx2 b3b6b12d's 36 centred "hoogste…"
                    // lines stand at the middle of their cells in Word's print, ours 2.7pt (half the 108-twip
                    // margin) left of it; lab turnpad3 (mode 15, left margins 108 and 360) moves the bottom
                    // line by the whole left margin (8.5 and 21.1pt off the rule), the centred one by half of
                    // it, the top one not at all. zh-b0401810 and lab turnpad (mode 14, no settings) keep the old rule.
                    let endPad = theme.wordRules && cell.direction == .down && !Self._turnedKeepsLeftMargin(document) ? 0 : cell.pad.left
                    // (A cell set in the middle or at the foot of a row takes the row's deepest margins
                    // for its room, not only its own: lab cellc2, Word for Windows — a 200-twip bottom or top
                    // margin on one cell of two, both centred in an at-least 2400 row, moves neither cell's
                    // text, the row alone being taller; ours moved the other cell 5.2pt.)
                    var roomTop = cell.pad.top, roomBottom = cell.pad.bottom
                    if theme.wordRules, RichTextTheme.wordWindowsPages, cell.rowSpan == 1, cell.verticalAlign == "center" || cell.verticalAlign == "bottom" {
                        var deepest = roomTop + roomBottom
                        for m in row.first ..< row.end where _cells[m]!.rowSpan == 1 && _cells[m]!.pad.top + _cells[m]!.pad.bottom > deepest {
                            deepest = _cells[m]!.pad.top + _cells[m]!.pad.bottom
                            roomTop = _cells[m]!.pad.top; roomBottom = _cells[m]!.pad.bottom
                        }
                    }
                    let room = cell.vertical ? cell.colWidth - endPad - cell.pad.right
                        : spanned - roomTop - roomBottom - rules[r].above - rules[last].below
                    // (The reach of a table floating in the cell is the whole cell's, not its own paragraph's:
                    // lo-158ec986's "outer B1" stands at the cell's top in Word, beside the 39.7pt table that
                    // is anchored to the paragraph above it in the same cell, where ours centred it.)
                    var reach = _floatReach[k]
                    if theme.wordRules, RichTextTheme.wordWindowsPages {
                        for m in row.first ..< row.end where _cells[m]!.column == cell.column { reach = max(reach, _floatReach[m]) }
                        // (A picture that floats without wrapping, set from the page, is held in the cell as if from the cell's
                        // top, and a cell set at the bottom stands its text on the picture's foot: Word's print of dx2 f22ada3a's
                        // page-number cell, a 20.9pt picture 68.05pt down, starts its lines at 21.6pt under the table's top
                        // whether it holds one line or ten, the 88.95pt from the cell's foot.)
                        if cell.verticalAlign == "bottom", !cell.vertical {
                            for m in row.first ..< row.end where _cells[m]!.column == cell.column {
                                for image in document.paragraphs[m].inlineImages.inOrder + [document.paragraphs[m].image].compactMap({ $0 }) {
                                    guard let f = image.float, !f.wraps, f.verticalAlign == nil, f.verticalFrom == "page" else { continue }
                                    RuleTrace.hit("word-bottom-cell-stands-on-the-foot-of-its-page-set-floating-picture")
                                    reach = max(reach, _px(f.y) + _px(image.height + image.effectBottom) - cell.pad.top)
                                }
                            }
                        }
                    }
                    let free = max(0, room - max(content[cell.column] ?? 0, reach))
                    let shift = cell.verticalAlign == "center" ? free / 2 : cell.verticalAlign == "bottom" ? free : 0
                    if cell.vertical {
                        _tops[k] = row.top
                        _cells[k]!.across = cell.acrossStart + offset + shift
                    } else {
                        _tops[k] = row.top + Self._q(rules[r].above + roomTop + offset + shift)
                    }
                    _rowTops[k] = row.top
                    stack[cell.column] = offset + _heights[k]
                    _cells[k]!.rowTop = row.top
                    _cells[k]!.plainTop = !added[r]
                    _placedCells += 1
                    _cells[k]!.ownRowHeight = Self._q(row.height + ghosts)
                    _cells[k]!.ghostRows = ghostCount
                    _cells[k]!.ghostBounds = bounds
                    _cells[k]!.stretched = given
                    if cell.rowSpan > 1 {
                        _cells[k]!.rowHeight = Self._q(spanned)
                    } else {
                        _cells[k]!.rowHeight = row.height
                    }
                }
            }
            if stopped {
                // (Stopped above a row that came out where it was: everything below stands, unless a pass moved a
                // row of this part or pushed the rows below it, when the row it stopped at may not. This part is placed again then, to the table's end.)
                if !added.contains(true), !pushed {
                    if stopDelta != 0 { _shiftTail(from: k0, by: stopDelta, n, placedFrom: placedFrom) }
                    return
                }
                stopDelta = 0
                stops = false
                i = partFrom
                y = partY
                continue
            }
            if let last = rows.last { y = floatsFrom ?? last.top + last.height }
            i = k0
        }
        _flowHeight = y
    }

    /// Re-wraps a turned merged cell's paragraphs `first ... last` to the rows
    /// of it that stand on the page (`turned`), or back to the whole merge's
    /// length where it stands whole, and puts its lines across the column again.
    /// True when a cell that reads down keeps its left margin, as the room its lines are set in
    /// (Word 2013's mode, compatibilityMode 15 on); older modes run them to the cell's left edge.
    static func _turnedKeepsLeftMargin(_ document: RichDocument) -> Bool {
        (document.compatibilityMode ?? 12) >= 15
    }

    func _wrapTurned(_ first: Int, _ last: Int, _ d: _CellGeo, _ turned: Double?, _ document: RichDocument) {
        var changed = false
        for m in first ... last {
            guard let painter = _painters[m] else { continue }
            let style = document.paragraphs[m].style
            let inset = d.pad.top + d.pad.bottom + _px(style.indentLeft) + _px(style.indentRight)
            let full = _turnedFull[m] ?? _textWidth[m]
            _turnedFull[m] = full
            var length = turned.map { max(1, $0 - inset) } ?? full
            if abs(length - _textWidth[m]) < 0.01 { continue }
            painter.layoutAfresh(minWidth: length, maxWidth: length)
            let word = painter.minIntrinsicWidth.rounded(.up)
            // (Back at the whole length, as placement set it: placement does not widen to a word in Word's pages.)
            if turned != nil, word > length + 0.01 { length = word; painter.layoutAfresh(minWidth: length, maxWidth: length) }
            _textWidth[m] = length
            _heights[m] = (_spaceBefore[m] + painter.height + _px(style.spaceAfter)).rounded(.up)
            changed = true
        }
        guard changed else { return }
        let endPad = d.direction == .down && !Self._turnedKeepsLeftMargin(document) ? 0 : d.pad.left
        let room = d.colWidth - endPad - d.pad.right
        var content = 0.0, stack: Double? = nil
        for m in first ... last {
            let offset = stack.map { $0 - _cellSharedSpace(m, document) } ?? 0
            stack = offset + _heights[m]
            content = stack!
        }
        let free = max(0, room - content)
        let shift = d.verticalAlign == "center" ? free / 2 : d.verticalAlign == "bottom" ? free : 0
        stack = nil
        for m in first ... last {
            let offset = stack.map { $0 - _cellSharedSpace(m, document) } ?? 0
            stack = offset + _heights[m]
            _cells[m]?.across = d.acrossStart + offset + shift
        }
        for m in first ... last { _cells[m]?.wrapsPart = turned != nil }
    }

    /// Whether `table` floats over the text after it, taking no room: a
    /// table anchored to the text in a header or footer. Word lays
    /// PageSpecificHeadFoot's page-number table (`w:tblpY` 1 twip) over
    /// its footer's line, the line where it would be with no table and
    /// the table's second row under the footer's bottom.
    func _floatsOver(_ table: String, _ document: RichDocument) -> Bool {
        guard floatsFrames && theme.wordRules, let ts = document.tableStyles[table], ts.floatsOverText else { return false }
        // (One that leaves no room beside it, wider than the text with the
        // clear on its sides, takes its place in the flow: the text that
        // follows goes under it. LibreOffice's tdf149089 header: a 509pt
        // table at tblpY -27 over a 499pt column, and the body starts at
        // 84 in Word's print, 12pt under ours.)
        if let kept = ts.keptPosition, let widths = _columnWidths[table], !kept.containsSubstring("w:tblpXSpec") {
            func twips(_ name: String) -> Double {
                guard let r = kept.rangeOfSubstring("\(name)=\"") else { return 0 }
                return Double(kept[r.upperBound...].prefix { $0 == "-" || $0.isNumber }) ?? 0
            }
            let room = (_tableFlowWidth[table] ?? width) - _px(twips("w:tblpX") / 20) - widths.reduce(0, +)
                - _px(twips("w:rightFromText") / 20)
            // (Not one placed down from its anchor, a tblpY of 1 as lab
            // PageSpecificHeadFoot's page-number table has: that one lies over.)
            if room < 0, twips("w:tblpY") < 0 { return false }
        }
        return true
    }

    // MARK: Pagination

    var _columns: Int { _perSection ? _maxSectionColumns : _oneColumn ? 1 : max(1, _bodyColumns ?? pageSetup?.columns ?? 1) }
    /// The columns of paragraph `i`'s section.
    func _columnsOf(paragraph i: Int) -> Int {
        guard _perSection, i >= 0, i < _sectionOf.count, _sectionOf[i] < _sectionColumnCounts.count else { return _columns }
        return _sectionColumnCounts[_sectionOf[i]]
    }
    /// A column's left edge on page `page` for a piece of paragraph `i`
    /// in column `column`.
    func _pxColumnLeft(_ page: Int, column: Int, paragraph i: Int) -> Double {
        guard _perSection else {
            let p = pageSetup(forPage: page)
            let at = p.rtlColumns ? max(0, p.columns - 1 - column) : column
            // (Unequal columns stand at their own widths and spacings: lab colsep3u, 100/200/114pt columns 18 and 36 apart.)
            if !p.rtlColumns, let spec = p.columnSpec, spec.count == p.columns { return _pxMarginLeft(page) + _px(p.columnOffset(at)) }
            return _pxMarginLeft(page) + Double(at) * _pxColumnStride(page)
        }
        let s = _setup(ofParagraph: i)
        if s.rtlColumns, s.columns > 1 {
            RuleTrace.hit("rtl-section-columns-run-from-the-right")
            return _pxMarginLeft(page) + Double(max(0, s.columns - 1 - column)) * _px(s.columnWidth + s.columnGap)
        }
        // (A continuous section sets its columns from its own side margin:
        // lo-ff3b52d1's second section, 87.9pt after a first of 90.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, !_mirrorsMargins, _twoUpFirst.isEmpty, s.marginLeft != pageSetup(forPage: page).marginLeft {
            RuleTrace.hit("continuous-section-columns-from-its-own-margin")
            return _px(s.marginLeft + s.gutter) + _px(s.columnOffset(column))
        }
        return _pxMarginLeft(page) + _px(s.columnOffset(column))
    }
    func _pxColumnW(_ page: Int) -> Double { _px(pageSetup(forPage: page).columnWidth) }
    func _pxColumnStride(_ page: Int) -> Double {
        let s = pageSetup(forPage: page)
        return _px(s.columnWidth + s.columnGap)
    }
    func _pxPageW(_ page: Int) -> Double { _px(pageSetup(forPage: page).width) }
    func _pxPageH(_ page: Int) -> Double { _px(pageSetup(forPage: page).height) }
    var _pxGap: Double { _px(pageSetup!.gap) }
    /// How far a taller header has pushed the body's top below the nominal top margin (px). Word stands a
    /// table floating against the text or the margin at its offset from the NOMINAL margin, not from the
    /// pushed body top (labs tblhdr h1/h2 and tblhdr2: first baseline 151.82 = 85.05 + tblpY + 7.5 under a
    /// header reaching 178pt past the margin, the text under the header).
    func _headerPushBeyondMargin(_ page: Int) -> Double {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, page >= 0, page < _pageInsetTop.count else { return 0 }
        return max(0, _pageInsetTop[page] - _px(pageSetup(forPage: page).marginTop))
    }
    func _pxMarginTop(_ page: Int) -> Double {
        page >= 0 && page < _pageInsetTop.count ? _pageInsetTop[page] : _px(pageSetup(forPage: page).marginTop)
    }
    func _pxMarginLeft(_ page: Int) -> Double {
        let s = pageSetup(forPage: page)
        // Mirrored margins (Word's `w:mirrorMargins`): the left margin
        // and the gutter are the INSIDE ones, on the left of an odd
        // page and the right of an even one, where the text starts at
        // the right margin's distance instead (zh-457a8d62, a gutter
        // of 11.35pt: its even pages begin at 70.9 and its odd ones at
        // 82.25).
        if _mirrorsMargins, _twoUpFirst.isEmpty, page % 2 == 1 { return _px(s.marginRight) }
        return _px(s.marginLeft + s.gutter)
    }

    /// Page `p`'s setup: its section's.
    public func pageSetup(forPage p: Int) -> PageSetup {
        guard p >= 0, p < _pageSection.count, _pageSection[p] < _sectionSetups.count else { return pageSetup ?? .letter }
        if p % 2 == 0, _pageSection[p] < _twoUpFirst.count { return _twoUpFirst[_pageSection[p]] }
        return _sectionSetups[_pageSection[p]]
    }

    func _setup(ofParagraph i: Int) -> PageSetup {
        guard i >= 0, i < _sectionOf.count, _sectionOf[i] < _sectionSetups.count else { return pageSetup ?? .letter }
        return _sectionSetups[_sectionOf[i]]
    }

    /// Unequal-width columns (`w:equalWidth` 0): text wraps at the widest column's width
    /// and each piece that falls in a narrower column is held in from the right by the
    /// difference, from its own flow stretch (Word wraps every column at its own width).
    @inline(never)
    func _specInsetBoxes(_ k: Int, _ pieces: ArraySlice<PagePiece>) -> [ColWrapBox] {
        let setup = _setup(ofParagraph: k)
        guard let spec = setup.columnSpec, spec.count == setup.columns, _columns > 0 else { return [] }
        let base = setup.columnWidth
        var out: [ColWrapBox] = []
        for piece in pieces where !piece.repeated {
            let c = piece.page % _columns
            guard c < spec.count, spec[c].width < base - 0.01 else { continue }
            // (The box is measured from where the paragraph's text starts, under its space before: dx2 9d7e8c61's
            // "Exibir>Extras>Mostrar linhas de texto", 5.9 pt before, its first line at 0 in the painter and the box
            // from 5.9, so the line took the widest column's width in a 121 pt column; Word sets it in three lines.)
            let before = theme.wordRules && k < _spaceBefore.count && piece.flowTop > (k < _tops.count ? _tops[k] : 0) + 0.01 ? _spaceBefore[k] : 0
            let fromTop = max(0, piece.flowTop - (k < _tops.count ? _tops[k] : 0) - before)
            out.append(ColWrapBox(top: fromTop, bottom: fromTop + (piece.flowBottom - piece.flowTop), left: 0, right: _px(base - spec[c].width), byStart: true))
        }
        return out
    }

    /// The width paragraph `i` wraps at: the layout's, in the measure of
    /// its section's column to the document's (2 pages per sheet may take the gutter off the width: `_twoUpPair`).
    func _flowWidth(_ i: Int) -> Double {
        guard let base = pageSetup, _sectionSetups.count > 1 || !_twoUpFirst.isEmpty, base.columnWidth > 0 else { return width }
        if _fullWidthCover.contains(i) { return width * _setup(ofParagraph: i).contentWidth / base.columnWidth }
        return width * _setup(ofParagraph: i).columnWidth / base.columnWidth
    }

    /// The grid paragraph `i` keeps to: its section's, which for the
    /// last section (and a document of one) is the document's.
    /// Whether paragraph `i`'s lines keep off the line grid: it says
    /// `w:snapToGrid` 0, or it is a cell's in a file that does not set
    /// table text to the grid (`RichDocument.adjustsLineHeightInTable`).
    func _offGrid(_ i: Int, _ document: RichDocument) -> Bool {
        guard i >= 0, i < document.paragraphs.count else { return false }
        let p = document.paragraphs[i]
        if p.style.eastAsian["w:snapToGrid"] == "0" { return true }
        return theme.wordRules && p.cell != nil && !document.adjustsLineHeightInTable
    }

    func _grid(_ i: Int?, _ document: RichDocument) -> (pitch: Double?, chars: Double?) {
        guard let i, _sectionSetups.count > 1, i >= 0, i < _sectionOf.count, _sectionOf[i] < _sectionSetups.count - 1 else {
            return (document.lineGridPitch, document.characterGridSpace)
        }
        let setup = _sectionSetups[_sectionOf[i]]
        return (setup.lineGridPitch, setup.characterGridSpace)
    }

    /// The Normal size a snapToChars cell counts from (nil off such a grid).
    func _gridCellBase(_ i: Int?, _ document: RichDocument) -> Double? {
        guard let i, _sectionSetups.count > 1, i >= 0, i < _sectionOf.count, _sectionOf[i] < _sectionSetups.count - 1 else {
            return document.characterGridCellBase
        }
        return _sectionSetups[_sectionOf[i]].characterGridCellBase
    }

    /// The height of a paragraph that is not in the flow — one a
    /// vertically merged cell's continuation holds — with its spacing.
    /// An empty paragraph at the document's defaults: face, size, line
    /// spacing and space after, with no properties of its own.
    func _defaultParagraphHeight(_ document: RichDocument) -> Double {
        var d = RichParagraph()
        if let n = document.docDefaultParagraph { d.style = n } else if let n = document.styles[RichNamedStyle.normalId] { d.style = n.paragraph }
        d.style.mark = nil
        return _detachedHeight(d, document)
    }

    /// A merged cell's continuation paragraphs are measured at every layout, and typing lays out at every key: each answer
    /// is kept, by paragraph, for as long as the span cache keeps its stylings of the same document (2% of the corpus's
    /// typing, W-PERF-16). Not where a styling reads layout state beyond the paragraph and the document.
    func _detachedHeight(_ p: RichParagraph, _ document: RichDocument, pair: Bool = false) -> Double {
        guard _topLift == nil, !verticalColumn, !uprightIdeographs, !_boxText, !_turnedBox, !RuleTrace.isOn else {
            return _detachedHeightFresh(p, document, pair: pair)
        }
        if _spanCacheSeen != _spanCacheRev || _spanCacheCount != document.paragraphs.count { _spanCacheAdopt(document) }
        let key = _DetachedKey(p: p, pair: pair, pxPerPoint: theme.pixelsPerPoint * scale, sidewaysDigits: sidewaysDigits)
        if let h = _detachedMemo[key] { return h }
        let h = _detachedHeightFresh(p, document, pair: pair)
        _detachedMemo[key] = h
        return h
    }

    func _detachedHeightFresh(_ p: RichParagraph, _ document: RichDocument, pair: Bool) -> Double {
        func body(_ p: RichParagraph) -> Double {
            let (span, _, _) = _span(for: p, at: nil, document, textWidth: _px(1000))
            let painter = TextPainter(text: span, textAlign: .left, textDirection: .ltr, strutStyle: _strut(span))
            painter.fractionalLineHeights = theme.wordRules
            painter.layout()
            defer { painter.dispose() }
            return p.style.lineCollapsed ? 0 : painter.height
        }
        var height = body(p)
        // (Word does not snap an empty paragraph's line to the grid in a
        // merged cell's continuation row once it is taller than one pitch,
        // when the paragraph MARK names another Latin face than the one the
        // paragraph is set in by its style, at 12pt or less. Labs vm3-vm5:
        // 仿宋 or 宋体 in the mark's ascii slot over a YaHei style, alone or
        // with the other slots, leaves it; no mark properties, size alone,
        // kerning alone, YaHei in every slot over a YaHei style, or 仿宋 in
        // East Asian alone, snap it. zh-eec0747a's header marks say YaHei
        // over a theme-Calibri style: 18.02 + 8.52 where the snapped line
        // would be 31.2 + 8.)
        let styleFace = _named(p, document)?.char.fontFamily ?? _normalChar(document)?.fontFamily
        if pair, theme.wordRules, RichTextTheme.wordWindowsPages, p.text.isEmpty,
           let mark = p.style.mark, let ascii = mark.fontFamily, ascii != styleFace,
           (mark.fontSize ?? 12) <= 12,
           let pitch = _grid(nil, document).pitch {
            var loose = p
            loose.style.eastAsian["w:snapToGrid"] = "0"
            let natural = body(loose)
            if natural > _px(pitch) + 0.01 { height = natural }
        }
        return (_px(p.style.spaceBefore) + height + _px(p.style.spaceAfter)).rounded(.up)
    }

    /// Where each of a painter's lines ends below its top. The engine's
    /// line heights are the lines' own — a first line that opens with
    /// the indent's box is reported an ascent taller than it is set —
    /// and under a forced strut do not add up to the painter's height
    /// (585, 560, 560 for three lines of 560): there every line ends
    /// as far below its baseline as the last does.
    /// The grid's half of the room under a paragraph's first line's text,
    /// px: by the face of its first characters (not a box's place, nor
    /// the smallest on the line, `_overhang`). 0 off the grid.
    /// The grid height of the paragraph's first text, or of its mark when it has no text (its anchors' line), in px.
    func _firstLineGridHeight(_ i: Int, _ document: RichDocument) -> Double {
        let p = document.paragraphs[i]
        guard theme.wordRules, p.image == nil, p.cell == nil, p.style.eastAsian["w:snapToGrid"] != "0",
              let pitch = _grid(i, document).pitch else { return 0 }
        var at = p.text.startIndex
        for run in p.runs {
            let end = p.text.utf16.index(at, offsetBy: run.length, limitedBy: p.text.endIndex) ?? p.text.endIndex
            let text = p.text[at ..< end]
            at = end
            guard text.contains(where: { !$0.isWhitespace && $0 != "\u{FFFC}" }) else { continue }
            let ea = text.contains { Self.isEastAsian($0, hinted: false) }
            return _px(theme.gridLineHeight(for: run.style, in: p.style, named: _named(p, document), eastAsian: ea, gridPitch: pitch))
        }
        guard let style = p.style.mark ?? p.runs.first?.style else { return 0 }
        return _px(theme.gridLineHeight(for: style, in: p.style, named: _named(p, document), eastAsian: true, gridPitch: pitch))
    }

    func _firstLineGridHalf(_ i: Int, _ document: RichDocument) -> Double {
        let p = document.paragraphs[i]
        guard theme.wordRules, p.image == nil, p.cell == nil, p.style.eastAsian["w:snapToGrid"] != "0",
              let pitch = _grid(i, document).pitch else { return 0 }
        var at = p.text.startIndex
        for run in p.runs {
            let end = p.text.utf16.index(at, offsetBy: run.length, limitedBy: p.text.endIndex) ?? p.text.endIndex
            let text = p.text[at ..< end]
            at = end
            guard text.contains(where: { !$0.isWhitespace && $0 != "\u{FFFC}" }) else { continue }
            let ea = text.contains { Self.isEastAsian($0, hinted: false) }
            return _px(theme.gridOverhang(for: run.style, in: p.style, named: _named(p, document), eastAsian: ea, gridPitch: pitch))
        }
        return i < _overhang.count ? _overhang[i] : 0
    }
    nonisolated(unsafe) static var _pairedLines: [ObjectIdentifier: _PairedLines] = [:]
    static func _paired(_ painter: TextPainter) -> _PairedLines? {
        guard let entry = _pairedLines[ObjectIdentifier(painter)], entry.painter === painter else { return nil }
        return entry
    }
    static func _registerPairs(_ painter: TextPainter, _ indents: [LineIndent], push: (top: Double, bottom: Double)? = nil) {
        _pairedLines = _pairedLines.filter { $0.value.painter != nil }
        let bottoms = _rawLineBottoms(painter)
        var shifts = [Double](repeating: 0, count: bottoms.count)
        // `acc` is how far the lines from here on are moved: up by a right piece
        // that stands level with the line before it, down past a box the text
        // keeps above and below (`push`, the box's stretch of the paragraph: the
        // first line that would meet it, and the lines after, go under it).
        var acc = 0.0
        var pushed = false
        for k in 0 ..< bottoms.count {
            let before = k == 0 ? 0 : bottoms[k - 1]
            if k > 0, k < indents.count, indents[k].levelWithPrevious || (indents[k].left > 0 && (indents[k].right == 0 || indents[k - 1].right > 0.5)) {
                let previous = before - (k >= 2 ? bottoms[k - 2] : 0), own = bottoms[k] - before
                shifts[k] = acc - previous
                acc -= min(own, previous)
            } else {
                if let band = push, !pushed, k > 0, bottoms[k] + acc > band.top + 0.01, before + acc < band.bottom - 0.01 {
                    acc += band.bottom - (before + acc)
                    pushed = true
                }
                shifts[k] = acc
            }
        }
        if abs(acc) > 0.001 { _pairedLines[ObjectIdentifier(painter)] = _PairedLines(painter: painter, shifts: shifts, saving: -acc) }
    }

    static func _lineBottoms(_ painter: TextPainter) -> [Double] {
        let raw = _rawLineBottoms(painter)
        guard let pair = _paired(painter), pair.shifts.count == raw.count else { return raw.map(_q) }
        return zip(raw, pair.shifts).map { _q($0 + $1) }
    }

    static func _rawLineBottoms(_ painter: TextPainter) -> [Double] {
        // (A paragraph whose lines keep their fractions is the sum of its
        // lines' advances: on the Mac a 1.5-spaced line of YaHei reports
        // an ascent and descent of 644.8 for an advance of 617.4, and
        // zh-34a6519a's page 5 drew page 6's first line.)
        if painter.fractionalLineHeights {
            var sum = 0.0
            return painter.computeLineAdvances().map { sum += $0; return sum }
        }
        let lines = painter.computeLineMetrics()
        var out: [Double] = []
        var sum = 0.0
        for line in lines { sum += line.height; out.append(sum) }
        guard let last = lines.last, abs(sum - painter.height) > 0.5, painter.strutStyle?.forceStrutHeight == true else { return out }
        let below = painter.height - last.baseline
        return lines.map { min(painter.height, $0.baseline + below) }
    }

    /// Reads the sections off the paragraphs; true when they changed.
    func _resolveSections(_ document: RichDocument) -> Bool {
        guard let last = pageSetup, theme.wordRules else {
            let had = _sectionSetups.count > 1
            _sectionSetups = []
            _sectionOf = []
            _mirrorsMargins = false
            _twoUpFirst = []
            return had
        }
        _mirrorsMargins = document.marginSettingsXML.map { $0.containsSubstring("<w:mirrorMargins") && !$0.containsSubstring("<w:mirrorMargins w:val=\"0\"") } ?? false
        var setups: [PageSetup] = []
        var of = Array(repeating: 0, count: document.paragraphs.count)
        var start = 0
        // (Not for the sections of a cover — those before the first that
        // ends on its page: set in the body's columns, the cover is still
        // its page. zh-b5359de4's title is a one-column section between
        // two-column ones on a page of empty paragraphs, its body two
        // columns of A3 landscape; set in one column, the whole file ran
        // 25 pages to Word's 14.)
        let cover = document.paragraphs.firstIndex { $0.cell == nil && $0.style.sectionPage != nil && $0.style.sectionBreaksPage == true } ?? -1
        _oneColumn = last.columns > 1 && document.paragraphs.enumerated().contains { i, p in
            p.cell == nil && i > cover && i < document.paragraphs.count - 1 && p.style.sectionPage.map { max(1, $0.columns) != last.columns } == true
        }
        // (… but its one-column section is set across the page: zh-b5359de4's
        // title "龙泉市城镇老旧小区改造十四五规划" is one line centred on the
        // page in Word's print, where ours wrapped it in a half-page column.)
        // (Sections that disagree on their columns, each with its own: the
        // continuous ones start where the section before them ends, and
        // that one's columns are balanced above them. Word's print of
        // LibreOffice's tdf139336, a page of nine sections of two and three
        // columns and one.)
        _perSection = false
        _sectionColumnCounts = []
        _maxSectionColumns = 1
        if theme.wordRules {
            // (A section whose columns the importer made a table of, the
            // one before its closing paragraph, is one column here: the
            // table's cells are the columns, `TableStyle.sectionColumns`.)
            func tableMakesColumns(_ i: Int) -> Bool {
                i > 0 && document.paragraphs[i - 1].cell.map { document.tableStyles[$0.table]?.sectionColumns == true } == true
            }
            var counts: [Int] = []
            for (i, p) in document.paragraphs.enumerated() where p.cell == nil && i < document.paragraphs.count - 1 {
                if let own = p.style.sectionPage { counts.append(tableMakesColumns(i) ? 1 : max(1, own.columns)) }
            }
            counts.append(document.paragraphs.last.map { $0.cell.map { document.tableStyles[$0.table]?.sectionColumns == true } == true } == true ? 1 : max(1, last.columns))
            // Unequal-width sections run per section too (columns set equal for now):
            // without it a 2-column section is never balanced at a continuous break (28abf02c).
            if Set(counts).count > 1, counts.contains(where: { $0 > 1 }) {
                _perSection = true
                _sectionColumnCounts = counts
                _maxSectionColumns = counts.max() ?? 1
                _oneColumn = false
            }
        }
        _fullWidthCover = []
        if theme.wordRules, !_oneColumn, !_perSection, last.columns > 1, cover > 0 {
            var from = 0
            for (i, p) in document.paragraphs.enumerated() where p.cell == nil && i <= cover {
                guard let own = p.style.sectionPage else { continue }
                if max(1, own.columns) == 1 { for k in from ... i where document.paragraphs[k].cell == nil { _fullWidthCover.insert(k) } }
                from = i + 1
            }
        }
        // (A body of columns closed by a section of one with nothing in it:
        // lenovo-2's fdo43573-2-min is one section of two unequal columns,
        // ending at a paragraph's sectPr, and a continuous section of one
        // holding the last, empty paragraph. Word sets the text in two
        // columns on 15 pages; ours took the last section's count for all
        // of it and set one column on 20. The body's count and gap stand,
        // and the closing paragraph is set in a column of it. Not where
        // that section holds text — unbalanced-columns-compat sets its
        // closing paragraph across the page under two short columns.)
        _bodyColumns = nil
        var bodyGap: Double? = nil
        if theme.wordRules, last.columns == 1, !_oneColumn, !_perSection {
            let owns = document.paragraphs.enumerated().filter { i, p in
                p.cell == nil && i < document.paragraphs.count - 1 && p.style.sectionPage != nil
            }
            if let first = owns.first?.element.style.sectionPage, first.columns > 1,
               owns.allSatisfy({ $0.element.style.sectionPage?.columns == first.columns }),
               let closing = owns.last?.offset, document.paragraphs.count - 1 - closing <= 3,
               document.paragraphs[(closing + 1)...].allSatisfy({ $0.cell == nil && $0.text.allSatisfy(\.isWhitespace) && $0.image == nil }) {
                _bodyColumns = first.columns
                bodyGap = first.columnGap
            }
        }
        for (i, p) in document.paragraphs.enumerated() where p.cell == nil {
            guard var setup = p.style.sectionPage, i < document.paragraphs.count - 1 else { continue }
            if !_perSection {
                setup.columns = _oneColumn ? 1 : _bodyColumns ?? last.columns
                setup.columnSpec = nil
                setup.columnGap = bodyGap ?? last.columnGap
            }
            if _perSection, i > 0, document.paragraphs[i - 1].cell.map({ document.tableStyles[$0.table]?.sectionColumns == true }) == true { setup.columns = 1; setup.columnSpec = nil }
            setup.gap = last.gap
            for k in start ... i { of[k] = setups.count }
            setups.append(setup)
            start = i + 1
        }
        if start < of.count { for k in start ..< of.count { of[k] = setups.count } }
        var final = last
        if _oneColumn { final.columns = 1; final.columnSpec = nil }
        if _perSection, let tail = document.paragraphs.last, tail.cell.map({ document.tableStyles[$0.table]?.sectionColumns == true }) == true { final.columns = 1; final.columnSpec = nil }
        if let body = _bodyColumns { final.columns = body; final.columnSpec = nil; final.columnGap = bodyGap ?? final.columnGap }
        // (One column of its own width, `w:equalWidth` 0 and a single `w:col`:
        // the text wraps at that, not at the page's. lo-eae9bbb1's last
        // section, a 100pt column under a first section of the page's width.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, setups.count > 0, final.columns == 1, !final.bidiSection, let xml = document.columnsXML,
           xml.containsSubstring("w:equalWidth=\"0\""), let r = xml.rangeOfSubstring("<w:col w:w=\""),
           let end = xml[r.upperBound...].firstIndex(of: "\""), let twips = Double(xml[r.upperBound ..< end]),
           twips / 20 > 20, twips / 20 < final.contentWidth - 1, xml.components(separatedBy: "<w:col ").count == 2 {
            RuleTrace.hit("single-unequal-column-sets-the-measure")
            final.columnTrim += final.contentWidth - twips / 20
            final.marginRight += final.contentWidth - twips / 20
        }
        setups.append(final)
        _twoUpFirst = []
        if RichTextTheme.wordWindowsPages, RichDocumentController._multiplePages(document.marginSettingsXML) == .twoOnOne {
            let top = RichDocumentController._settingOn(document.marginSettingsXML, "w:gutterAtTop")
            RuleTrace.hit("two-pages-per-sheet-pairs-the-margins")
            let pairs = setups.map { Self._twoUpPair($0, gutterAtTop: top) }
            setups = pairs.map { $0.second }
            _twoUpFirst = pairs.map { $0.first }
        }
        let changed = setups != _sectionSetups || (setups.count > 1 && of != _sectionOf)
        _sectionSetups = setups
        _sectionOf = of
        return changed
    }
}

extension RichLayout {
    /// 2 pages per sheet (`w:printTwoOnOne`): the page is the stored size, and the two pages of a sheet are paired along
    /// the sheet's orientation, the stored `w:orient` (`sheetLandscape`), not the page's shape. Word's prints of lab pg1c
    /// (margins T72 B36 L90 R54, gutter 18):
    ///   landscape sheet, side by side: page 1 left 72 right 90, page 2 left 90 right 72 — the left margin is the inside,
    ///     the right one and the gutter the outside; top and bottom as set;
    ///   portrait sheet, one above the other: left 90 right 54 on both (no gutter across); page 1 top 54, page 2 top 72,
    ///     page 1's bottom 18pt higher — the top margin is the inside, the bottom and gutter the outside;
    ///   gutter at top: every top 90 (72+18), no swap up and down; page 1 left 72 right 72, page 2 left 90 right 54.
    /// Mirror margins changes nothing beside it. (A portrait sheet with the gutter at top was not printed: as on a
    /// landscape one, the top takes the gutter, and the pages are not swapped.) Odd and even by page index.
    static func _twoUpPair(_ s: PageSetup, gutterAtTop: Bool) -> (first: PageSetup, second: PageSetup) {
        var second = s
        let g = s.gutter
        second.gutter = 0
        if gutterAtTop { second.marginTop += g } else if s.sheetLandscape { second.marginRight += g } else { second.marginBottom += g }
        var first = second
        if s.sheetLandscape {
            first.marginLeft = second.marginRight; first.marginRight = second.marginLeft
            if gutterAtTop { first.marginLeft += g; first.marginRight -= g }
        } else if !gutterAtTop {
            first.marginTop = second.marginBottom; first.marginBottom = second.marginTop
        }
        return (first, second)
    }
}

extension RichLayout {
    /// (The paragraphs either side of a place where paragraphs went in or came out: the one above gives its space
    /// after, and the one below takes its space before and its list's numbers, from the new neighbour, so their
    /// painters and heights are set again.)
    func _dropAbove(_ at: Int, below: Int) {
        for k in [at - 1, below] where k >= 0 && k < _painters.count {
            _painters[k]?.dispose()
            _painters[k] = nil
            _firstDirty = min(_firstDirty ?? k, k)
            _cellMins[k] = nil; _cellFitMins[k] = nil
        }
    }
}

extension RichLayout {
    /// (Paragraphs put in or taken out move the ones below them along the sections' list: the list is moved the same way, so
    /// that the sections read again compare with it as they stand, and only a section that really changed sets everything
    /// again. bug65649's 14,000 paragraphs were all laid out again, 13 s, by every Enter and Backspace at a paragraph's edge.)
    func _shiftSectionOf(_ at: Int, inserted n: Int) {
        guard _sectionOf.count == _painters.count - n, at >= 0, at <= _sectionOf.count else { return }
        // (A paragraph put in takes the section of the one above it, unless that one ends its section.)
        let v = at > 0 && !_sectionAt.contains(at - 1) ? _sectionOf[at - 1] : at < _sectionOf.count ? _sectionOf[at] : (_sectionOf.last ?? 0)
        _sectionOf.insert(contentsOf: Array(repeating: v, count: n), at: at)
    }
    func _shiftSectionOf(_ at: Int, removed n: Int) {
        guard _sectionOf.count == _painters.count + n, at >= 0, at + n <= _sectionOf.count else { return }
        _sectionOf.removeSubrange(at ..< at + n)
    }
}

extension RichLayout {
    /// The cells a scan kept, moved by the paragraphs put in (as no cell) or taken out since; nil where one was out of range.
    static func _shifted(_ cells: [CellRef?], _ shifts: [(at: Int, n: Int)]) -> [CellRef?]? {
        var out = cells
        for (at, n) in shifts {
            if n >= 0 {
                guard at >= 0, at <= out.count else { return nil }
                out.insert(contentsOf: Array(repeating: nil, count: n), at: at)
            } else {
                guard at >= 0, at - n <= out.count else { return nil }
                out.removeSubrange(at ..< at - n)
            }
        }
        return out
    }
}
