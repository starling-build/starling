// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge
import Foundation

/// W-PERF-22: a key that changes a block's height moves the blocks below by the change, without placing or paginating
/// them again. Placement stops at the first block past the change that begins clean and moves every top below by
/// `delta`; pagination, set again from the change's page, stops at the first paragraph that begins on the page and at
/// the height it began on before, and takes the old pieces from there moved by `delta` (bug65649's line-wrap key placed
/// and paginated its 7,000 table rows again).
///
/// Exact, not near: every top, cut and height joins the flow on a grid of 2^-28 px (`_q`), so under 2^25 px every sum
/// of them is exact and a tail moved by `delta` is the tail a full pass sums, bit for bit. A value off the grid (a site
/// that adds one unrounded) or past 2^25 keeps the tail placed (or paginated) again.
struct _TailShift {
    /// The first paragraph moved, by `delta`; paragraphs from `placedFrom` were placed again this pass.
    let from: Int
    let delta: Double
    let placedFrom: Int
}

extension RichLayout {
    /// `x` on the flow grid, a 2^-28 px step: every top and cut is a sum of values on it, and every sum under 2^25 px is
    /// then exact, so a tail moved by a change is the tail a full pass sums (W-PERF-22).
    @inline(__always) static func _q(_ x: Double) -> Double { (x * 0x1p28).rounded() / 0x1p28 }

    /// Whether `v` lies on the flow grid, and so far under 2^25 px that every sum with it is exact.
    @inline(__always) static func _onGrid(_ v: Double) -> Bool { abs(v) < 0x1p24 && _q(v) == v }

    /// Whether every block from `k` (to `n`) moves by `delta` exactly as a full placement would place it: no float or
    /// band that the page sets, no paragraph set beside a float, and every top (and bottom) on the flow grid.
    func _tailShifts(from k: Int, by delta: Double, _ n: Int, _ document: RichDocument) -> Bool {
        guard delta != 0, k < n, _avoidBands.isEmpty, _followBands.isEmpty, Self._onGrid(delta),
              Self._onGrid(_flowHeight), Self._onGrid(_flowHeight + delta) else { return false }
        var table: String? = nil
        for j in k ..< n {
            if _besidePending.contains(j) { return false }
            if let c = _cells[j] {
                if c.table != table {
                    table = c.table
                    if let ts = document.tableStyles[c.table],
                       ts.floatsOverText || ts.floatOffsetY != nil || ts.floatRaiseY != nil || ts.pageAnchored { return false }
                }
                guard Self._onGrid(c.rowTop), Self._onGrid(c.rowHeight), Self._onGrid(c.ownRowHeight) else { return false }
            } else {
                table = nil
            }
            guard Self._onGrid(_tops[j]), Self._onGrid(_rowTops[j]), Self._onGrid(_heights[j]) else { return false }
        }
        return true
    }

    /// Move every block from `k` (to `n`) by `delta`, as `_tailShifts` allowed, and say so to pagination.
    func _shiftTail(from k: Int, by delta: Double, _ n: Int, placedFrom: Int) {
        for j in k ..< n {
            _tops[j] += delta
            _rowTops[j] += delta
            if _cells[j] != nil { _cells[j]!.rowTop += delta }
        }
        _flowHeight += delta
        _tailShift = _TailShift(from: k, delta: delta, placedFrom: placedFrom)
        _shiftCounts.placed += 1
    }
}

extension PagePiece {
    /// The piece moved down the flow by `delta` (its page and place on it as they were).
    func moved(by delta: Double) -> PagePiece {
        PagePiece(paragraph: paragraph, flowTop: flowTop + delta, flowBottom: flowBottom + delta, page: page, pageY: pageY,
                  repeated: repeated, part: part, inner: inner)
    }
}

extension RichLayout {
    /// Whether the old pieces from `start` on (a pagination set again from the change's page has come to paragraph `i`
    /// on the page and at the height its old first piece began) may be taken back moved by `shift`: every piece is of a
    /// paragraph moved, or a heading row repeated from above every paragraph placed again; and every flow value moves
    /// exactly. `scan` keeps what one look found for the next (each looks at no piece the last one passed).
    func _piecesShift(_ old: [PagePiece], from start: Int, _ shift: _TailShift, _ scan: inout (down: Int, bad: Int)) -> Bool {
        if scan.down < 0 { scan.down = old.count }
        while scan.down > start {
            scan.down -= 1
            let p = old[scan.down]
            let ok = p.paragraph >= shift.from
                ? Self._onGrid(p.flowTop) && Self._onGrid(p.flowBottom) && Self._onGrid(p.flowBottom + shift.delta)
                : p.repeated && p.paragraph < shift.placedFrom
            if !ok { scan.bad = max(scan.bad, scan.down); scan.down = start; break }
        }
        return scan.bad < start
    }
}

extension RichLayout {
    /// Whether pagination, at paragraph `pgs.i` on the page its old first piece `old` began on, has come out where it
    /// was, so that the old pieces from here on stand (moved by `pgs.shift`, when placement moved the blocks below).
    /// Moved, the place must be the old one exactly, a whole piece, with no pinned float to carry over. (Footnotes carry
    /// over as unmoved: what a page holds of them is set by its notes and their heights, never by flow positions.)
    func _pg_converges(_ pgs: inout _PState, _ old: PagePiece) -> Bool {
        guard let shift = pgs.shift else {
            return abs(old.pageY - pgs.y) < 0.01 && abs(old.flowTop - _tops[pgs.i]) < 0.01
        }
        guard pgs.i >= shift.from, old.part == .all, !old.repeated, old.pageY == pgs.y, old.flowTop + shift.delta == _tops[pgs.i],
              pgs.shelvedPins.isEmpty else { return false }
        return _piecesShift(pgs.oldPieces, from: pgs.oldStart[pgs.i], shift, &pgs.shiftScan)
    }
}

extension RichLayout {
    /// Whether the page's footnotes so far are the ones it held before, up to paragraph `pgs.i`: the note carried in
    /// from the page above, cut where it was, and the notes of the paragraphs set on it above `pgs.i`. The old pages
    /// taken back keep their notes, so a note that now runs over onto the page (or no longer does) keeps them set again
    /// (zh-72da925e: a key on page 17 ran footnote 7 over onto page 18, which the old page 18 did not hold).
    func _pg_notesAgree(_ pgs: inout _PState, _ document: RichDocument) -> Bool {
        guard pgs.notesOn else { return true }
        guard pgs.pendingNotes.isEmpty, pgs.rowPending.isEmpty else { return false }
        switch (_noteCarryIn[pgs.page], pgs.oldCarries[pgs.page]) {
        case (nil, nil): break
        case let (a?, b?): guard a.id == b.id, a.from == b.from else { return false }
        default: return false
        }
        let i = pgs.i
        let below = Set(pgs.oldPages[pgs.page].filter { $0.paragraph >= i }.flatMap { _footnotes(in: $0.paragraph, document) })
        return pgs.pageNotes == (pgs.oldNotes[pgs.page] ?? []).filter { !below.contains($0) }
    }
}
