// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge
import Foundation

/// W-PERF-20: a key that moves an autofit table's column widths sets again only the cells on and near the screen.
/// The cells from a clean row two pages past the last page on screen keep their old lines (`_deferred`) until
/// `settleStep` sets them, in slices, between frames. Every page before the first one they could change
/// (`_deferGuardPage`) is final meanwhile; the settled layout is the one a single pass makes (zh-12f87285 set 280 cells
/// a key, 1 ms each, typing in its 39-page table).
extension RichLayout {
    /// Cells are left to settle.
    public var isDeferred: Bool { !_deferred.isEmpty }
    /// How many cells are left, and whether this document never leaves any (a pass set paragraphs by their pages).
    public var deferState: (cells: Int, never: Bool) { (_deferred.count, _fixupSeen) }

    /// The first page the cells left to settle may change; Int.max when none are left.
    public var deferGuardPage: Int { _deferred.isEmpty ? Int.max : _deferGuardPage }

    /// The page count and height of the last settled layout while cells are left, so a status bar and a scrollbar
    /// never show an interim number; the live ones otherwise.
    public var settledPageCount: Int { _deferred.isEmpty ? pageCount : _settledPageCount }
    /// True while the first full layout is still settling: no real page count exists yet.
    public var pageCountPending: Bool { !_deferred.isEmpty && !_everSettled }
    public var settledTotalHeight: Double { _deferred.isEmpty ? totalHeight : _settledTotalHeight }
    public var settledCanvasHeight: Double { _deferred.isEmpty ? canvasSize.height : _settledCanvasHeight }

    /// The first paragraph the cells left to settle may move (`_deferGuard`); Int.max when none are left.
    public var deferGuardParagraph: Int { _deferred.isEmpty ? Int.max : _deferGuardParagraph }

    /// The physical page paragraph `k` began on at the last pagination, or nil.
    func _pageOfParagraph(_ k: Int) -> Int? {
        guard k >= 0, k + 1 < _pieceStart.count, _pieceStart[k] < _pieceStart[k + 1], _pieceStart[k] < _allPieces.count else { return nil }
        return _allPieces[_pieceStart[k]].page / max(1, _columns)
    }

    /// Whether a header or footer shows a number other than the page's own (the count of pages, a picture on the last
    /// page only): a count that moves while cells settle would show on screen.
    func _headersUseCount(_ document: RichDocument) -> Bool {
        if document.header.containsSubstring(RichDocument.pageCountField) || document.footer.containsSubstring(RichDocument.pageCountField) {
            return true
        }
        if let had = _countFieldsFor, had == document.headerFooters { return _countFields }
        func uses(_ paragraphs: [RichParagraph]) -> Bool {
            for p in paragraphs {
                if p.image?.lastPageOnly == true || p.inlineImages.values.contains(where: { $0.lastPageOnly }) { return true }
                for run in p.runs {
                    if let field = run.style.field {
                        let word = field.trimmingWhitespace().uppercased().split(separator: " ").first.map(String.init) ?? ""
                        if word != "PAGE" { return true }
                    }
                }
                if let box = p.image?.textBox, uses(box.paragraphs) { return true }
                for image in p.inlineImages.values { if let box = image.textBox, uses(box.paragraphs) { return true } }
            }
            return false
        }
        _countFields = document.headerFooters.contains { uses($0.paragraphs) }
        _countFieldsFor = document.headerFooters
        return _countFields
    }

    /// The first paragraph of `table` from which its cells may be left to settle: the first paragraph of a row that
    /// begins clean (the row above is its neighbour, and no cell from above reaches into it), and that began two pages
    /// or more past the screen, with the paragraphs kept with it; Int.max where none may.
    func _deferCut(_ table: String, _ document: RichDocument) -> Int {
        guard let last = deferPastPage, _sliceUntil == nil, !_fixupSeen, pageSetup != nil, _avoidBands.isEmpty, _followBands.isEmpty,
              _pieceStart.count == document.paragraphs.count + 1, !_floatsOver(table, document),
              document.tableStyles[table]?.floatOffsetY == nil, !_headersUseCount(document) else { return Int.max }
        guard let cut = _cleanRow(table, document, from: 0, onOrPast: last + 2) else { return Int.max }
        _deferCutPage = cut.page
        return cut.first
    }

    /// The first paragraph at or after `from` of a row of `table` that begins clean and whose page (with the paragraphs
    /// kept with it) is `page` or later at the last pagination, and that page.
    func _cleanRow(_ table: String, _ document: RichDocument, from: Int, onOrPast page: Int) -> (first: Int, page: Int)? {
        var reach = -1, prev: (i: Int, row: Int)? = nil
        for f in _tableParagraphs[table] ?? [] {
            guard let c = document.paragraphs[f].cell, c.table == table else { continue }
            if f >= from, let p = prev, p.i == f - 1, p.row == c.row - 1, reach < c.row {
                var g = f
                while g > 0, document.paragraphs[g - 1].style.keepNext { g -= 1 }
                if let at = _pageOfParagraph(g), at >= page { return (f, at) }
            }
            reach = max(reach, c.row + max(1, c.rowSpan) - 1)
            prev = (f, c.row)
        }
        return nil
    }

    /// The paragraph whose page bounds what the cells left may change: the first of them, back to the first paragraph
    /// of a row that begins clean, and back over the paragraphs kept with it.
    func _deferGuard(_ document: RichDocument) -> Int {
        guard let r = _deferred.min(), let c = document.paragraphs[r].cell else { return 0 }
        let table = c.table
        let members = (_tableParagraphs[table] ?? []).filter { document.paragraphs[$0].cell?.table == table }
        var reach = -1, prev: (i: Int, row: Int)? = nil, g = members.first ?? r
        for f in members {
            if f > r { break }
            let cf = document.paragraphs[f].cell!
            if let p = prev, p.i == f - 1, p.row == cf.row - 1, reach < cf.row { g = f }
            reach = max(reach, cf.row + max(1, cf.rowSpan) - 1)
            prev = (f, cf.row)
        }
        while g > 0, document.paragraphs[g - 1].style.keepNext { g -= 1 }
        return g
    }

    /// After a whole pass: the cells left must stand two pages past the screen, or they are set now.
    func _checkDeferred(_ document: RichDocument) {
        if !_deferred.isEmpty {
            // (With no page on screen given, the cells stay left: the editor that left them settles them.)
            let g = _deferGuard(document)
            let q = _fixupSeen ? nil : _pageOfParagraph(g)
            let need = (deferPastPage ?? -2) + 2
            if let q, q >= need {
                _deferGuardPage = q
                _deferGuardParagraph = g
            } else if let q, let table = document.paragraphs[g].cell?.table,
                      let cut = _cleanRow(table, document, from: g + 1, onOrPast: need + max(1, _deferCutPage - q)) {
                // The rows above moved the cells left up onto the screen: set those before a clean row as far again
                // past it, and look again (each look sets some, so it ends).
                _deferCutPage = cut.page
                _settleCells(_deferred.filter { $0 < cut.first }.sorted(), document)
                _topsValid = false
                ensureLaidOut(document)
                return
            } else {
                settle(document)
                return
            }
        }
        if _deferred.isEmpty {
            _settledPageCount = pageCount
            _everSettled = true
            _settledTotalHeight = totalHeight
            _settledCanvasHeight = canvasSize.height
        }
    }

    /// Set every cell left: the layout a single pass makes.
    public func settle(_ document: RichDocument) {
        while !settleStep(document, until: UInt64.max) {}
    }

    /// Set the cells left until `deadline` (an uptime in ns; one at least), in order; true once none are left and the
    /// document is placed and paginated again. The layout must hold every change made to `document` (`apply`, then
    /// `ensureLaidOut`).
    public func settleStep(_ document: RichDocument, until deadline: UInt64) -> Bool {
        guard !_deferred.isEmpty else { return true }
        guard _painters.count == document.paragraphs.count else { _deferred = []; return true }
        let saved = deferPastPage
        deferPastPage = nil
        defer { deferPastPage = saved }
        var done = 0, first = Int.max, last = 0
        for i in _deferred.sorted() {
            if done > 0, DispatchTime.now().uptimeNanoseconds >= deadline { break }
            _deferred.remove(i)
            done += 1
            first = min(first, i); last = max(last, i)
            _setCell(i, document)
        }
        if first <= last {
            _settleFirst = min(_settleFirst ?? first, first)
            _settleLast = max(_settleLast, last)
        }
        guard _deferred.isEmpty else { return false }
        if let f = _settleFirst {
            _firstDirty = min(_firstDirty ?? f, f)
            _lastDirty = max(_lastDirty, _settleLast)
        }
        _settleFirst = nil
        _settleLast = 0
        _topsValid = false
        ensureLaidOut(document)
        return true
    }

    /// Set cell paragraph `i`, left to settle, at its table's widths.
    func _setCell(_ i: Int, _ document: RichDocument) {
        guard let c = document.paragraphs[i].cell, let w = _columnWidths[c.table] else { return }
        _refitCell(i, c.table, w, _tableLeft(c.table, document), document, deferFrom: Int.max)
        if _painters[i] == nil { _layoutParagraph(i, document.paragraphs[i], document) }
    }

    /// Set `cells` (in order) now, and mark them to be placed again with any set earlier by `settleStep`.
    func _settleCells(_ cells: [Int], _ document: RichDocument) {
        guard let first = cells.first, let last = cells.last else { return }
        for i in cells {
            _deferred.remove(i)
            _setCell(i, document)
        }
        let f = min(_settleFirst ?? first, first), l = max(_settleLast, last)
        _settleFirst = nil
        _settleLast = 0
        _firstDirty = min(_firstDirty ?? f, f)
        _lastDirty = max(_lastDirty, l)
    }
}
