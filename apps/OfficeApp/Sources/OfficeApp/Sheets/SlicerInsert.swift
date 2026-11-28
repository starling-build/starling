// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Insert > Slicer (X-PV-1): slicers for a table's columns or a pivot's fields, made at the active cell's table or
// pivot, and slicers dropped with their frames.

import Foundation

/// Where Insert > Slicer would take its fields from.
enum SlicerHost: Equatable {
    case table(Int)
    case pivot(Int)
}

extension WorkbookController {
    /// The table or pivot under the active cell.
    func slicerHost() -> SlicerHost? {
        let ws = sheet, a = active
        if let ti = ws.tables.firstIndex(where: { $0.ref.contains(a) }) { return .table(ti) }
        if let k = ws.pivots.firstIndex(where: { p in
            let page = (p.made ?? p.fileSpec).map { $0.filters.isEmpty ? 0 : $0.filters.count + 1 } ?? 0
            return a.row >= p.ref.top - page && a.row <= p.ref.bottom && a.col >= p.ref.left && a.col <= p.ref.right
        }) { return .pivot(k) }
        return nil
    }

    /// The fields Insert > Slicer offers here: the table's column names or the pivot's source fields. Nil when the
    /// active cell is in neither.
    func slicerFields() -> [String]? {
        let ws = sheet
        switch slicerHost() {
        case .table(let ti):
            let t = ws.tables[ti]
            return (0 ..< t.ref.cols).map { pos in _tableColumnName(ws, t, pos) }
        case .pivot(let k):
            guard let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book) else { return [] }
            return src.headers
        case nil:
            return nil
        }
    }

    private func _tableColumnName(_ ws: Worksheet, _ t: SheetTable, _ pos: Int) -> String {
        if t.headerRow { let s = book.shownText(ws, CellAddress(row: t.ref.top, col: t.ref.left + pos)); if !s.isEmpty { return s } }
        return pos < t.columnNames.count && !t.columnNames[pos].isEmpty ? t.columnNames[pos] : "Column\(pos + 1)"
    }

    /// Insert > Slicer: one slicer for each of `fields` (names from `slicerFields`), placed beside the table or pivot,
    /// each a little below and right of the one before; the last is selected. One undo step.
    @discardableResult
    func insertSlicers(_ fields: [String]) -> Bool {
        let ws = sheet
        guard let host = slicerHost(), !fields.isEmpty, let offered = slicerFields() else { return false }
        let picked = fields.filter { offered.contains($0) }
        guard !picked.isEmpty else { return false }
        if case .pivot(let k) = host {
            guard editableSpec(ws, k) != nil else {
                onCommand?(.status(ws.pivots[k].editBlocker ?? "This PivotTable cannot be laid out here yet. Change it in Excel."))
                return false
            }
            guard let s = ws.pivots[k].source, PivotSource.read(s, book: book) != nil else {
                onCommand?(.status("This PivotTable's source cannot be read here"))
                return false
            }
        }
        let range: CellRange
        switch host { case .table(let ti): range = ws.tables[ti].ref; case .pivot(let k): range = ws.pivots[k].ref }
        let corner = ws.point(SheetMarker(col: range.right + 2, colOff: 0, row: range.top, rowOff: 0))
        structural {
            if ws.sheetId == nil { ws.sheetId = 1 + (book.sheets.compactMap(\.sheetId).max() ?? 0) }
            for (n, field) in picked.enumerated() {
                let cacheName = _freshCacheName(field)
                var cache: SlicerCache
                switch host {
                case .table(let ti):
                    let pos = offered.firstIndex(of: field)!
                    if ws.tables[ti].id == nil { ws.tables[ti].id = 1 + (book.sheets.flatMap { $0.tables.compactMap(\.id) }.max() ?? 0) }
                    if ws.tables[ti].columnIds[pos] == nil {
                        ws.tables[ti].columnIds[pos] = 1 + (ws.tables[ti].columnIds.compactMap { $0 }.max() ?? 0)
                    }
                    cache = SlicerCache(name: cacheName, sourceName: field,
                                        source: .table(tableId: ws.tables[ti].id!, columnId: ws.tables[ti].columnIds[pos]!))
                case .pivot(let k):
                    adoptFilePivot(ws, k)
                    let spec = ws.pivots[k].made!
                    let src = PivotSource.read(ws.pivots[k].source!, book: book)!
                    let f = src.headers.firstIndex(of: field)!
                    var all = spec; all.rows = [f]; all.cols = []; all.filters = []; all.groups = [:]; all.hidden = [:]
                    let labels = (PivotCalc.items(all, src)[f] ?? []).map(\.shown)
                    cache = SlicerCache(name: cacheName, sourceName: field,
                                        source: .pivot(cacheId: _slicerCacheId(ws, k), pivots: [SlicerPivot(tabId: ws.sheetId!, name: spec.name)]))
                    cache.items = labels.enumerated().map { SlicerItem(x: $0.offset, label: $0.element) }
                    if let h = spec.hidden[f], !h.isEmpty { cache.selected = Set(labels).subtracting(h) }
                }
                book.slicerCaches.append(cache)
                book.names[cacheName.uppercased()] = "#N/A"
                book.nameSpellings[cacheName.uppercased()] = cacheName
                let name = _freshSlicerName(field)
                ws.slicers.append(SheetSlicer(name: name, cache: cacheName, caption: field))
                let step = Double(n) * 20
                var d = SheetDrawing(name: name, anchor: ws.anchor(x: corner.x + step, y: corner.y + step, width: 144, height: 187.5),
                                     kind: .slicer(name))
                d.editAs = "oneCell"   // as Excel inserts it: moves with its first cell, keeps its size when rows hide
                ws.drawings.append(d)
            }
            ws.drawingsEdited = true
        }
        selectedDrawing = ws.drawings.count - 1
        _notify(selectionOnly: true)
        return true
    }

    /// The x14 `pivotCacheId` slicers name pivot `k`'s cache by: the one it has, or one no other cache uses.
    private func _slicerCacheId(_ ws: Worksheet, _ k: Int) -> Int {
        let name = (ws.pivots[k].made ?? ws.pivots[k].fileSpec)?.name ?? ""
        for c in book.slicerCaches where c.drives(sheetId: ws.sheetId, pivot: name) { if case .pivot(let id, _) = c.source { return id } }
        if let id = ws.pivots[k].slicerCacheId { return id }
        var used = Set(book.sheets.flatMap { $0.pivots.compactMap(\.slicerCacheId) })
        for c in book.slicerCaches { if case .pivot(let id, _) = c.source { used.insert(id) } }
        return 1 + (used.max() ?? 0)
    }

    /// `Slicer_` and the field as a defined name may spell it, numbered past the names in use.
    private func _freshCacheName(_ field: String) -> String {
        var stem = "Slicer_"
        for ch in field { stem += ch.isLetter || ch.isNumber || ch == "_" || ch == "." ? String(ch) : "_" }
        var name = stem, n = 1
        while book.names[name.uppercased()] != nil || book.slicerCaches.contains(where: { $0.name.uppercased() == name.uppercased() }) {
            name = stem + "\(n)"; n += 1
        }
        return name
    }

    /// The field, or "field 1", "field 2"… past the slicers and drawings any sheet already names so.
    private func _freshSlicerName(_ field: String) -> String {
        let taken = Set(book.sheets.flatMap { $0.slicers.map(\.name) + $0.drawings.map(\.name) })
        var name = field, n = 1
        while taken.contains(name) { name = "\(field) \(n)"; n += 1 }
        return name
    }

    /// The slicers whose frames are among `gone` go with them, and so does a cache no slicer shows any more, with its
    /// name. (What a slicer filtered stays filtered, as in Excel: a table's filter, a pivot's hidden items.)
    func dropSlicers(_ ws: Worksheet, framedBy gone: [SheetDrawing]) {
        let names = Set(gone.compactMap { d -> String? in if case .slicer(let n) = d.kind { return n }; return nil })
        guard !names.isEmpty else { return }
        ws.slicers.removeAll { names.contains($0.name) }
        let shown = Set(book.sheets.flatMap { $0.slicers.map(\.cache) })
        for c in book.slicerCaches where !shown.contains(c.name) { book.names[c.name.uppercased()] = nil }
        book.slicerCaches.removeAll { !shown.contains($0.name) }
    }

    /// The slicer whose frame is selected (the Slicer tab shows while there is one).
    var selectedSlicer: String? {
        guard let i = selectedDrawing, sheet.drawings.indices.contains(i), case .slicer(let n) = sheet.drawings[i].kind,
              sheet.slicers.contains(where: { $0.name == n }) else { return nil }
        return n
    }

    /// Slicer tab: the slicer's caption, whether its header shows, its columns of buttons, a button's height in points, or its
    /// style. One undo step; false when nothing changed.
    @discardableResult
    func setSlicer(_ name: String, caption: String? = nil, showCaption: Bool? = nil, columns: Int? = nil,
                   buttonHeight: Double? = nil, style: String? = nil) -> Bool {
        let ws = sheet
        guard let i = ws.slicers.firstIndex(where: { $0.name == name }) else { return false }
        var s = ws.slicers[i]
        if let caption { s.caption = caption }
        if let showCaption { s.showCaption = showCaption }
        if let columns { s.columnCount = min(20000, max(1, columns)) }
        // (A button is at least a line of 1 pt; the file keeps EMU, so the height is held to whole EMU.)
        if let buttonHeight, buttonHeight.isFinite { s.rowHeight = (max(1, min(1000, buttonHeight)) * 12700).rounded() / 12700 }
        if let style, !style.isEmpty { s.style = style }
        guard s != ws.slicers[i] else { return false }
        s.edited = true
        structural {
            ws.slicers[i] = s
            ws.drawingsEdited = true
        }
        return true
    }

    /// Slicer tab, Size: the slicer's frame resized in points, its top left corner kept.
    func setSlicerSize(_ name: String, width: Double, height: Double) {
        let ws = sheet
        guard let i = ws.drawings.firstIndex(where: { $0.kind == .slicer(name) }), width.isFinite, height.isFinite else { return }
        let f = ws.frame(ws.drawings[i].anchor)
        setDrawingFrame(i, x: f.x, y: f.y, width: width, height: height)
    }

    /// The slicer styles the Slicer tab offers.
    static let slicerStyleNames: [String] =
        ["SlicerStyleLight", "SlicerStyleOther", "SlicerStyleDark"].flatMap { k in (1 ... (k == "SlicerStyleOther" ? 2 : 6)).map { k + "\($0)" } }
}
