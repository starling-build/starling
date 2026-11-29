// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A slicer as it is drawn: its caption, a funnel to clear its picks, and one
// button per item, laid out in rows of `columnCount`. A picked button is
// filled in the style's colour; an item no row behind the other filters has
// any longer is greyed and sorted after the rest, so what can still be picked
// reads first.

import Foundation
import Flutter
import OfficeText
import FlutterSwiftBridge

struct SlicerButton: Equatable {
    var label: String
    var selected: Bool
    var hasData: Bool
    /// What a pick holds: the shown text ("" for blanks) or the pivot item's label.
    var key = ""
}

struct SlicerView: Equatable {
    var caption: String
    var showCaption = true
    var columns = 1
    /// A button's height in points.
    var rowHeight = 19.2
    var style = "SlicerStyleLight1"
    var buttons: [SlicerButton] = []
    /// Draw the clear-filter button (on screen; not on paper).
    var controls = true
    /// Multi-Select is on: a press toggles an item.
    var multiSelect = false
    /// Some item is not picked: the clear button is live.
    var filtered: Bool { buttons.contains { !$0.selected } }

    /// Where things go in `r`, at `pt` pixels per point.
    struct Layout {
        var caption: Rect?
        var clear: Rect?
        var multi: Rect?
        var buttons: [Rect]
    }

    static let pad = 4.5, gap = 3.0, captionHeight = 22.0

    func layout(in r: Rect, pt: Double) -> Layout {
        let pad = Self.pad * pt, gap = Self.gap * pt
        var top = r.top + pad
        var caption: Rect? = nil, clear: Rect? = nil, multi: Rect? = nil
        if showCaption {
            let h = Self.captionHeight * pt
            let side = 15 * pt
            clear = Rect.fromLTWH(r.right - pad - side, top + (h - side) / 2, side, side)
            multi = Rect.fromLTWH(clear!.left - gap - side, clear!.top, side, side)
            caption = Rect.fromLTRB(r.left + pad, top, multi!.left - gap, top + h)
            top += h + gap
        }
        let n = max(1, columns)
        let w = max(1, (r.width - 2 * pad - Double(n - 1) * gap) / Double(n))
        let h = max(1, rowHeight * pt)
        let rects = buttons.indices.map { i in
            Rect.fromLTWH(r.left + pad + Double(i % n) * (w + gap), top + Double(i / n) * (h + gap), w, h)
        }
        return Layout(caption: caption, clear: clear, multi: multi, buttons: rects)
    }

    /// The style's colour: Light/Dark 1 are greys, 2 to 6 the theme's accents 1 to 5; Other 1 and 2 are accent 6 and grey.
    func baseColour(theme: [UInt32]) -> UInt32 {
        func accent(_ k: Int) -> UInt32 { theme.count > k + 3 ? theme[k + 3] : 0x4472C4 }
        let digits = style.drop { !$0.isNumber }.prefix { $0.isNumber }
        let n = Int(digits) ?? 1
        if style.hasPrefix("SlicerStyleOther") { return n == 1 ? accent(6) : 0x7F7F7F }
        return n <= 1 ? 0x7F7F7F : accent(min(n - 1, 5))
    }

    func paint(_ canvas: any Canvas, in r: Rect, pt: Double, theme: [UInt32], font: String) {
        let dark = style.hasPrefix("SlicerStyleDark")
        let base = baseColour(theme: theme)
        func c(_ v: UInt32) -> Color { Color(Int64(0xFF00_0000 | v)) }
        let fill = Paint(); fill.style = .fill
        let line = Paint(); line.style = .stroke; line.strokeWidth = max(1, 0.75 * pt)
        canvas.save()
        canvas.clipRect(r)
        fill.color = c(0xFFFFFF); canvas.drawRect(r, fill)
        line.color = c(0xD9D9D9); canvas.drawRect(r.deflate(line.strokeWidth / 2), line)
        let l = layout(in: r, pt: pt)
        func text(_ s: String, in box: Rect, size: Double, colour: UInt32, bold: Bool = false, centre: Bool) {
            var st = GridTextStyle(family: OfficeFonts.drawn(font), size: size * pt, color: Int64(c(colour).value))
            st.bold = bold
            let tp = TextPainter(text: TextSpan(text: s, style: st.flutter), textAlign: .left, textDirection: .ltr)
            tp.layout(minWidth: 0, maxWidth: .infinity)
            canvas.save(); canvas.clipRect(box)
            let x = centre ? box.left + max(0, (box.width - tp.width) / 2) : box.left
            tp.paint(canvas, Offset(x, box.top + (box.height - tp.height) / 2))
            canvas.restore()
        }
        if let cap = l.caption { text(caption, in: cap, size: 11, colour: 0x404040, centre: false) }
        if controls, let cl = l.clear { _funnel(canvas, cl, live: filtered, pt: pt) }
        if controls, let m = l.multi { _multi(canvas, m, on: multiSelect, accent: c(base), pt: pt) }
        for (b, br) in zip(buttons, l.buttons) where br.top < r.bottom {
            let face: UInt32, ink: UInt32, edge: UInt32
            switch (b.selected, b.hasData) {
            case (true, true):
                face = dark ? base : Xlsx._tinted(base, 0.6); ink = dark ? 0xFFFFFF : 0x000000; edge = face
            case (true, false):
                face = Xlsx._tinted(base, 0.85); ink = 0x9C9C9C; edge = face
            case (false, true):
                face = 0xFFFFFF; ink = 0x000000; edge = 0xD9D9D9
            case (false, false):
                face = 0xFFFFFF; ink = 0xBFBFBF; edge = 0xE7E7E7
            }
            fill.color = c(face); canvas.drawRect(br, fill)
            line.color = c(edge); canvas.drawRect(br.deflate(line.strokeWidth / 2), line)
            text(b.label, in: Rect.fromLTRB(br.left + 6 * pt, br.top, br.right - 3 * pt, br.bottom), size: 10, colour: ink, centre: false)
        }
        canvas.restore()
    }

    /// The Multi-Select button: a list with ticks, framed while on.
    private func _multi(_ canvas: any Canvas, _ r: Rect, on: Bool, accent: Color, pt: Double) {
        let p = Paint(); p.style = .stroke; p.strokeWidth = max(1, 1 * pt)
        if on {
            let f = Paint(); f.style = .fill; f.color = Color(0xFFDDEBF7); canvas.drawRect(r, f)
            p.color = accent; canvas.drawRect(r, p)
        }
        p.color = Color(0xFF404040)
        let w = r.width, h = r.height
        for k in 0 ..< 3 {
            let y = r.top + (0.25 + 0.25 * Double(k)) * h
            canvas.drawLine(Offset(r.left + 0.15 * w, y - 0.04 * h), Offset(r.left + 0.25 * w, y + 0.06 * h), p)
            canvas.drawLine(Offset(r.left + 0.25 * w, y + 0.06 * h), Offset(r.left + 0.35 * w, y - 0.08 * h), p)
            canvas.drawLine(Offset(r.left + 0.45 * w, y), Offset(r.left + 0.85 * w, y), p)
        }
    }

    /// The clear-filter button: a funnel, crossed out in red while there is a filter to clear.
    private func _funnel(_ canvas: any Canvas, _ r: Rect, live: Bool, pt: Double) {
        let p = Paint(); p.style = .stroke; p.strokeWidth = max(1, 1 * pt)
        p.color = Color(live ? 0xFF404040 : 0xFFBFBFBF)
        let path = Path()
        let w = r.width, h = r.height
        path.moveTo(r.left + 0.1 * w, r.top + 0.15 * h)
        path.lineTo(r.left + 0.7 * w, r.top + 0.15 * h)
        path.lineTo(r.left + 0.45 * w, r.top + 0.5 * h)
        path.lineTo(r.left + 0.45 * w, r.top + 0.85 * h)
        path.lineTo(r.left + 0.35 * w, r.top + 0.75 * h)
        path.lineTo(r.left + 0.35 * w, r.top + 0.5 * h)
        path.close()
        canvas.drawPath(path, p)
        guard live else { return }
        p.color = Color(0xFFC00000)
        canvas.drawLine(Offset(r.left + 0.6 * w, r.top + 0.55 * h), Offset(r.left + 0.95 * w, r.top + 0.9 * h), p)
        canvas.drawLine(Offset(r.left + 0.95 * w, r.top + 0.55 * h), Offset(r.left + 0.6 * w, r.top + 0.9 * h), p)
    }
}

extension Workbook {
    /// The sheet and table a table slicer filters.
    func slicerTable(_ c: SlicerCache) -> (sheet: Int, table: Int, column: Int)? {
        guard case .table(let tid, let colId) = c.source else { return nil }
        for (si, ws) in sheets.enumerated() {
            if let ti = ws.tables.firstIndex(where: { $0.id == tid }), let pos = ws.tables[ti].columnIds.firstIndex(of: colId) {
                return (si, ti, pos)
            }
        }
        return nil
    }

    /// The rows of a table's data (no header, no totals row).
    func tableDataRows(_ t: SheetTable) -> ClosedRange<Int>? {
        let top = t.ref.top + (t.headerRow ? 1 : 0), bottom = t.ref.bottom - (t.totalsRow ? 1 : 0)
        return top <= bottom ? top ... bottom : nil
    }

    /// What a cell shows, as a filter compares it.
    func shownText(_ ws: Worksheet, _ a: CellAddress) -> String {
        guard let cell = ws.cells[a], !cell.value.isEmpty else { return "" }
        return NumberFormat.display(cell.value, style(cell.style).numberFormat, width: 255).text
    }

    /// Whether `row` passes every one of the table's column filters but `except`.
    /// `tests` are `tableRuleTests` (made once for a run over many rows).
    func tableRowPasses(_ ws: Worksheet, _ t: SheetTable, row: Int, except: Int? = nil, tests: [Int: (Int) -> Bool]? = nil) -> Bool {
        for (pos, allowed) in t.filters where pos != except {
            if !allowed.contains(shownText(ws, CellAddress(row: row, col: t.ref.left + pos))) { return false }
        }
        for (pos, test) in tests ?? tableRuleTests(ws, t) where pos != except {
            if !test(row) { return false }
        }
        return true
    }

    /// The tests of a table's rule filters (number, text, date, colour), by position.
    func tableRuleTests(_ ws: Worksheet, _ t: SheetTable) -> [Int: (Int) -> Bool] {
        guard !t.rules.isEmpty, let rows = tableDataRows(t) else { return [:] }
        var out: [Int: (Int) -> Bool] = [:]
        for (pos, rule) in t.rules { out[pos] = filterRuleTest(ws, rule, col: t.ref.left + pos, rows: rows) }
        return out
    }

    /// The table's filter as a sheet filter is: its header row and data (not the totals row), lists and rules by
    /// sheet column. Nil for a table with no header row (no arrows).
    func tableAutoFilter(_ ws: Worksheet, _ t: SheetTable) -> AutoFilter? {
        guard t.headerRow else { return nil }
        var r = t.ref
        if t.totalsRow, r.bottom > r.top { r.bottom -= 1 }
        var af = AutoFilter(range: r)
        for (pos, allowed) in t.filters { af.columns[r.left + pos] = allowed }
        for (pos, rule) in t.rules { af.rules[r.left + pos] = rule }
        return af
    }

    /// The slicer named `name` on `ws`, as it is drawn now.
    func slicerView(_ name: String, on ws: Worksheet) -> SlicerView? {
        guard let s = ws.slicers.first(where: { $0.name == name }), let c = slicerCaches.first(where: { $0.name == s.cache }) else { return nil }
        var v = SlicerView(caption: s.caption, showCaption: s.showCaption, columns: s.columnCount, rowHeight: s.rowHeight, style: s.style)
        switch c.source {
        case .pivot:
            v.buttons = c.items.map { SlicerButton(label: $0.label, selected: c.selected?.contains($0.label) ?? true, hasData: !$0.noData, key: $0.label) }
        case .table:
            guard let (si, ti, pos) = slicerTable(c) else { return v }
            let tws = sheets[si], t = tws.tables[ti]
            var seen: [String: (CellValue, Bool)] = [:]
            let tests = tableRuleTests(tws, t)
            for row in tableDataRows(t) ?? 1 ... 0 {
                let a = CellAddress(row: row, col: t.ref.left + pos)
                let text = shownText(tws, a)
                let live = tableRowPasses(tws, t, row: row, except: pos, tests: tests)
                if let had = seen[text] { if live && !had.1 { seen[text] = (had.0, true) } } else { seen[text] = (tws.value(a), live) }
            }
            let picked = t.filters[pos]
            var items = seen.map { (text: $0.key, value: $0.value.0, live: $0.value.1) }
            items.sort { a, b in
                if a.text.isEmpty != b.text.isEmpty { return b.text.isEmpty }
                let k = CalcEngine.compare(a.value, b.value)
                return k == 0 ? a.text < b.text : (c.descending ? k > 0 : k < 0)
            }
            // (Items no other filter leaves any row for go last, greyed.)
            items = items.filter(\.live) + items.filter { !$0.live }
            v.buttons = items.map { SlicerButton(label: $0.text.isEmpty ? "(blank)" : $0.text, selected: picked?.contains($0.text) ?? true, hasData: $0.live, key: $0.text) }
        }
        if c.hideNoData { v.buttons.removeAll { !$0.hasData } }
        return v
    }
}

extension Workbook {
    /// The rows of `ws` its tables' own filters hide.
    func tableFilteredRows(_ ws: Worksheet) -> Set<Int> {
        var out = Set<Int>()
        for t in ws.tables where t.isFiltered {
            let tests = tableRuleTests(ws, t)
            for row in tableDataRows(t) ?? 1 ... 0 where !tableRowPasses(ws, t, row: row, tests: tests) { out.insert(row) }
        }
        return out
    }
}

extension WorkbookController {
    /// A slicer button pressed. `additive` (Ctrl, or the slicer's Multi-Select on) puts the item in or takes it out;
    /// otherwise it alone is picked. The last picked item stays picked: a slicer always lets something through.
    func pressSlicer(_ name: String, key: String, additive: Bool) {
        guard let v = book.slicerView(name, on: sheet) else { return }
        let all = Set(v.buttons.map(\.key))
        let now = Set(v.buttons.filter(\.selected).map(\.key))
        var next: Set<String>
        if additive || slicerMultiSelect.contains(name) {
            next = now
            if next.contains(key) { next.remove(key) } else { next.insert(key) }
            if next.isEmpty { return }
        } else {
            next = [key]
        }
        setSlicerPicks(name, picks: all.isSubset(of: next) ? nil : next)
    }

    /// Clear Filter: every item picked again.
    func clearSlicer(_ name: String) { setSlicerPicks(name, picks: nil) }

    /// Put the slicer's picks (nil: all) on what it filters, as one undoable step. False when nothing changed or it could not be done.
    @discardableResult
    func setSlicerPicks(_ name: String, picks: Set<String>?) -> Bool {
        guard let ci = book.slicerCaches.firstIndex(where: { c in sheet.slicers.contains { $0.name == name && $0.cache == c.name } }) else { return false }
        let c = book.slicerCaches[ci]
        switch c.source {
        case .table:
            guard let (si, ti, pos) = book.slicerTable(c) else { return false }
            let tws = book.sheets[si]
            guard tws.tables[ti].filtersModelled, tws.tables[ti].filters[pos] != picks else { return false }
            structural {
                tws.tables[ti].filters[pos] = picks
                tws.tables[ti].filtersEdited = true
                // (Rows in the table are the table filter's alone: a sheet's filter never overlaps a table.)
                if let rows = book.tableDataRows(tws.tables[ti]) { tws.filteredRows.subtract(rows) }
                tws.filteredRows.formUnion(book.tableFilteredRows(tws))
            }
            return true
        case .pivot:
            return setPivotSlicerPicks(ci, picks: picks)
        }
    }
}

extension WorkbookController {
    /// Why the pivot slicer `c` cannot filter here (a pivot it drives cannot be laid out again), or nil.
    func pivotSlicerBlocker(_ c: SlicerCache) -> String? {
        guard case .pivot(_, let ps) = c.source else { return nil }
        var found = 0
        for ws in book.sheets {
            for k in ws.pivots.indices {
                guard let spec = ws.pivots[k].made ?? ws.pivots[k].fileSpec, c.drives(sheetId: ws.sheetId, pivot: spec.name) else { continue }
                found += 1
                if let b = ws.pivots[k].made == nil ? ws.pivots[k].editBlocker : nil { return b }
                guard let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book), src.headers.contains(c.sourceName) else {
                    return "This slicer's PivotTable cannot be laid out here yet. Change it in Excel."
                }
            }
        }
        // (A file pivot whose layout is a kind not made here has no spec: it is not found.)
        return found >= ps.count ? nil : "This slicer's PivotTable cannot be laid out here yet. Change it in Excel."
    }

    /// A pivot slicer's picks: every pivot it drives shows only them, laid out again; one undoable step.
    func setPivotSlicerPicks(_ ci: Int, picks: Set<String>?) -> Bool {
        let c = book.slicerCaches[ci]
        guard c.selected != picks else { return false }
        if let b = pivotSlicerBlocker(c) { onCommand?(.status(b)); return false }
        var plans: [(Worksheet, Int, PivotSpec, PivotSource)] = []
        for ws in book.sheets {
            for k in ws.pivots.indices {
                guard var spec = editableSpec(ws, k), c.drives(sheetId: ws.sheetId, pivot: spec.name),
                      let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book), let f = src.headers.firstIndex(of: c.sourceName) else { continue }
                spec.hidden[f] = Set(c.items.map(\.label)).subtracting(picks ?? Set(c.items.map(\.label)))
                plans.append((ws, k, spec, src))
            }
        }
        guard !plans.isEmpty else { return false }
        structural {
            book.slicerCaches[ci].selected = picks
            book.slicerCaches[ci].edited = true
            for (ws, k, spec, src) in plans { adoptFilePivot(ws, k); _relayPivot(ws, k, spec, src) }
        }
        return true
    }
}
