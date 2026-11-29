// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The PivotTable Analyze tab, shown while the active cell is in a PivotTable: the field under the active cell (its settings, its
// grouping), Refresh and Refresh All, Change Data Source, Select the whole table, Insert Slicer and the Field List switch.

import Foundation

/// The field the active cell stands on in a PivotTable, as the Active Field box names it.
enum PivotActiveField: Equatable {
    /// A value field (its index among the pivot's value fields).
    case value(Int)
    /// A field on Rows or in Filters (its source column).
    case axis(Int)
}

extension WorkbookController {
    /// The PivotTable under `a` on the active sheet (its page filters included), of any kind: made here, editable or not.
    func pivotIndex(at a: CellAddress) -> Int? {
        let ws = sheet
        return ws.pivots.indices.first { k in
            let p = ws.pivots[k], spec = p.made ?? p.fileSpec
            let pr = spec.map { $0.filters.isEmpty ? 0 : $0.filters.count + 1 } ?? 0
            return a.row >= p.ref.top - pr && a.row <= p.ref.bottom && a.col >= p.ref.left && a.col <= p.ref.right
        }
    }

    /// The pivot's name, as the PivotTable group shows it.
    func pivotName(_ k: Int) -> String {
        let p = sheet.pivots[k]
        return (p.made ?? p.fileSpec)?.name ?? "PivotTable"
    }

    /// The field the active cell is on in the editable pivot `k`: a page filter, a row label (compact form: the first column), or a
    /// value cell or heading (a value field's column). Nil on a grand total row, a blank heading, or a pivot not editable here.
    func pivotActiveField(_ k: Int) -> PivotActiveField? {
        let ws = sheet
        guard ws.pivots.indices.contains(k), let spec = editableSpec(ws, k), let s = ws.pivots[k].source,
              let src = PivotSource.read(s, book: book) else { return nil }
        let ref = ws.pivots[k].ref, a = active
        if a.row < ref.top {
            let i = a.row - (ref.top - spec.filters.count - 1)
            return spec.filters.indices.contains(i) ? .axis(spec.filters[i].field) : nil
        }
        let lay = PivotCalc.layout(spec, src)
        let r = a.row - ref.top, c = a.col - ref.left
        if c < lay.labelCols {
            // A label column: its own field in outline and tabular form; in compact form the line's deepest field.
            let line = r - lay.firstDataRow
            guard lay.rowItems.indices.contains(line) else { return nil }
            let it = lay.rowItems[line]
            guard it.t != "grand", it.t != "blank" else { return nil }
            let depth = lay.labelCols > 1 ? c : it.r + it.x.count - 1
            return spec.rows.indices.contains(depth) ? .axis(spec.rows[depth]) : nil
        }
        let v = spec.data.count
        guard v > 0, r >= 0 else { return nil }
        let d = c - lay.labelCols
        let i = spec.cols.isEmpty ? d : d % v
        return spec.data.indices.contains(i) ? .value(i) : nil
    }

    /// Refresh the one pivot `k` from its source as it is now. False when it is a kind only Excel refreshes.
    @discardableResult
    func refreshPivot(_ k: Int) -> Bool {
        let ws = sheet
        guard ws.pivots.indices.contains(k), let spec = ws.pivots[k].made ?? ws.pivots[k].fileSpec, let s = ws.pivots[k].source,
              let src = PivotSource.read(s, book: book), PivotCalc.problem(spec, src) == nil else { return false }
        structural { _relayPivot(ws, k, spec, src) }
        return true
    }

    /// The source of pivot `k` as Change Data Source shows it (`Sheet1!$A$1:$D$20`).
    func pivotSourceText(_ k: Int) -> String {
        guard let s = sheet.pivots[k].source, let (name, ref) = PivotsXML.splitSource(s), let r = CellRange(ref) else { return "" }
        func abs(_ a: CellAddress) -> String { "$" + CellAddress.columnName(a.col) + "$" + String(a.row + 1) }
        let tl = CellAddress(row: r.top, col: r.left), br = CellAddress(row: r.bottom, col: r.right)
        return Formula.quoteSheet(name) + "!" + abs(tl) + (tl == br ? "" : ":" + abs(br))
    }

    /// Change Data Source: lay pivot `k` out over `text` (a range, its sheet optional: the old source's sheet then). Fields follow
    /// their headings, as Excel matches them by name; one whose heading is gone leaves the table (a page filter whose item is gone
    /// shows all). One undoable step; the problem when the new source cannot be used.
    @discardableResult
    func changePivotSource(_ k: Int, to text: String) -> PivotProblem? {
        let ws = sheet
        guard ws.pivots.indices.contains(k), var spec = editableSpec(ws, k), let old = ws.pivots[k].source,
              let oldSrc = PivotSource.read(old, book: book) else { return .noSource }
        var t = text.replacingAll("$", with: "")
        while t.hasPrefix(" ") { t.removeFirst() }
        while t.hasSuffix(" ") { t.removeLast() }
        if t.hasPrefix("=") { t.removeFirst() }
        if t.firstIndex(of: "!") == nil, let (sheetName, _) = PivotsXML.splitSource(old) { t = Formula.quoteSheet(sheetName) + "!" + t }
        guard let src = PivotSource.read(t, book: book) else { return .noSource }
        if src.headers.isEmpty || src.rows.isEmpty || src.headers.contains(where: \.isEmpty) { return .sourceNeedsHeaders }
        let canon = Formula.quoteSheet(src.sheet) + "!" + src.ref.a1
        // A field's new column: the first with its heading (Excel compares headings without case).
        var to: [Int: Int] = [:]
        for (f, h) in oldSrc.headers.enumerated() {
            if let n = src.headers.firstIndex(where: { $0.lowercased() == h.lowercased() }) { to[f] = n }
        }
        // A slicer on this pivot names its field by heading; with that heading gone it would filter nothing.
        for c in book.slicerCaches where c.drives(sheetId: ws.sheetId, pivot: spec.name) {
            if !src.headers.contains(where: { $0.lowercased() == c.sourceName.lowercased() }) { return .slicerFieldGone }
        }
        spec.rows = spec.rows.compactMap { to[$0] }
        spec.cols = spec.cols.compactMap { to[$0] }
        spec.data = spec.data.compactMap { d in to[d.field].map { var d = d; d.field = $0; return d } }
        spec.filters = spec.filters.compactMap { f in to[f.field].map { PivotFilter(field: $0, item: f.item) } }
        spec.groups = Dictionary(uniqueKeysWithValues: spec.groups.compactMap { f, g in to[f].map { ($0, g) } })
        spec.hidden = Dictionary(uniqueKeysWithValues: spec.hidden.compactMap { f, h in to[f].map { ($0, h) } })
        for i in spec.filters.indices {
            if let item = spec.filters[i].item, !src.rows.contains(where: { PivotCalc.key($0[spec.filters[i].field], spec.filters[i].field, spec, src).shown == item }) {
                spec.filters[i].item = nil
            }
        }
        // A grouping the new values cannot take is dropped (Excel ungroups the field).
        for (f, g) in spec.groups where g.items(src.rows.map { $0[f] }).isEmpty { spec.groups[f] = nil }
        if let p = PivotCalc.problem(spec, src) { return p }
        if ws.name.lowercased() == src.sheet.lowercased() {
            let pr = spec.filters.isEmpty ? 0 : spec.filters.count + 1
            var lay = PivotCalc.layout(spec, src)
            let top = ws.pivots[k].ref.top - pr, left = ws.pivots[k].ref.left
            lay.whole = CellRange(top: top, left: left, bottom: top + lay.whole.bottom - lay.whole.top, right: left + lay.whole.right - lay.whole.left)
            if lay.whole.top <= src.ref.bottom, lay.whole.bottom >= src.ref.top, lay.whole.left <= src.ref.right, lay.whole.right >= src.ref.left {
                return .destinationInsideSource
            }
        }
        structural {
            adoptFilePivot(ws, k)
            ws.pivots[k].source = canon
            _relayPivot(ws, k, spec, src)
        }
        return nil
    }

    /// Select the whole of pivot `k`, its page filters included.
    func selectPivot(_ k: Int) {
        let p = sheet.pivots[k], spec = p.made ?? p.fileSpec
        let pr = spec.map { $0.filters.isEmpty ? 0 : $0.filters.count + 1 } ?? 0
        let whole = CellRange(top: p.ref.top - pr, left: p.ref.left, bottom: p.ref.bottom, right: p.ref.right)
        select(range: whole, active: CellAddress(row: whole.top, col: whole.left))
    }
}
