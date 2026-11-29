// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Edits that move cells: inserting and deleting rows and columns, filling,
// copying and pasting within the workbook, cutting and moving. Each
// rewrites the formulas that point at what moved, on every sheet, the way
// Excel does — references follow their cells, a range grows when rows are
// inserted inside it, and a reference whose cells were deleted becomes
// #REF!.

import Foundation

extension WorkbookController {
    enum Axis { case rows, cols }

    // MARK: Insert and delete

    /// Insert `count` blank rows (or columns) before `index` on the active sheet.
    func insert(_ axis: Axis, at index: Int, count: Int = 1) {
        if refuses(axis == .rows ? "insertRows" : "insertColumns") { return }
        guard count > 0 else { return }
        structural { _shift(axis, at: index, by: count) }
    }

    /// Delete `count` rows (or columns) starting at `index` on the active sheet.
    func delete(_ axis: Axis, at index: Int, count: Int = 1) {
        if refuses(axis == .rows ? "deleteRows" : "deleteColumns") { return }
        guard count > 0 else { return }
        structural { _shift(axis, at: index, by: -count) }
    }

    /// Insert or delete whole rows/columns covering the selection.
    func insertAtSelection(_ axis: Axis) {
        let r = selection
        axis == .rows ? insert(.rows, at: r.top, count: r.rows) : insert(.cols, at: r.left, count: r.cols)
    }

    func deleteAtSelection(_ axis: Axis) {
        let r = selection
        axis == .rows ? delete(.rows, at: r.top, count: r.rows) : delete(.cols, at: r.left, count: r.cols)
    }

    /// Move everything at or past `index` by `delta` (negative deletes the
    /// `-delta` rows/columns starting at `index`).
    func _shift(_ axis: Axis, at index: Int, by delta: Int) {
        let si = activeSheet
        let ws = sheet
        let deleteEnd = delta < 0 ? index - delta : index    // exclusive
        let limit = axis == .rows ? CellAddress.maxRows : CellAddress.maxCols
        func moved(_ i: Int) -> Int? {
            if delta > 0 { return i >= index ? (i + delta < limit ? i + delta : nil) : i }
            if i < index { return i }
            if i < deleteEnd { return nil }
            return i + delta
        }
        // Cells.
        var cells: [CellAddress: Cell] = [:]
        for (a, c) in ws.cells {
            let i = axis == .rows ? a.row : a.col
            guard let j = moved(i) else { continue }
            cells[axis == .rows ? CellAddress(row: j, col: a.col) : CellAddress(row: a.row, col: j)] = c
        }
        ws.cells = cells
        // Sizes.
        func remap(_ d: [Int: Double]) -> [Int: Double] {
            var out: [Int: Double] = [:]
            for (i, v) in d { if let j = moved(i) { out[j] = v } }
            return out
        }
        if axis == .rows { ws.rowHeights = remap(ws.rowHeights); ws.hiddenRows = Set(ws.hiddenRows.compactMap(moved)) } else { ws.colWidths = remap(ws.colWidths); ws.colWidthChars = remap(ws.colWidthChars); ws.hiddenCols = Set(ws.hiddenCols.compactMap(moved)) }
        // Rows' and columns' own formats and outline levels go with them.
        if axis == .rows {
            var out: [Int: [String: String]] = [:]
            for (i, v) in ws.rowAttrs { if let j = moved(i) { out[j] = v } }
            ws.rowAttrs = out
        } else {
            ws.colAttrRuns = ws.colAttrRuns.compactMap { r in
                _adjustSpan(r.lo, r.hi, index: index, delta: delta).map { ($0.0, min($0.1, CellAddress.maxCols - 1), r.attrs) }
            }
        }
        // Merges: shifted, shrunk, or gone.
        ws.merges = ws.merges.compactMap { m in
            let (lo, hi) = axis == .rows ? (m.top, m.bottom) : (m.left, m.right)
            guard let (a, b) = _adjustSpan(lo, hi, index: index, delta: delta) else { return nil }
            let r = axis == .rows ? CellRange(top: a, left: m.left, bottom: b, right: m.right)
                                  : CellRange(top: m.top, left: a, bottom: m.bottom, right: b)
            return r.isSingle ? nil : r
        }
        // The filter: its range like a merge's, its hidden rows and its
        // column criteria moved with what they belong to.
        if var af = ws.autoFilter {
            let r = af.range
            let span = axis == .rows ? _adjustSpan(r.top, r.bottom, index: index, delta: delta)
                                     : _adjustSpan(r.left, r.right, index: index, delta: delta)
            if let (lo, hi) = span, !(axis == .rows && moved(r.top) == nil) {
                af.range = axis == .rows ? CellRange(top: lo, left: r.left, bottom: hi, right: r.right)
                                         : CellRange(top: r.top, left: lo, bottom: r.bottom, right: hi)
                if axis == .cols {
                    var cols: [Int: Set<String>] = [:]
                    for (c, v) in af.columns { if let j = moved(c) { cols[j] = v } }
                    af.columns = cols
                    var rules: [Int: FilterRule] = [:]
                    for (c, v) in af.rules { if let j = moved(c) { rules[j] = v } }
                    af.rules = rules
                }
                af.raw = nil
                ws.autoFilter = af
            } else {
                ws.autoFilter = nil   // its header row or every column went
            }
            ws.filteredRows = ws.autoFilter == nil || axis == .cols ? (ws.autoFilter == nil ? [] : ws.filteredRows)
                                                                    : Set(ws.filteredRows.compactMap(moved))
        } else if axis == .rows {
            ws.filteredRows = Set(ws.filteredRows.compactMap(moved))   // (rows a table's own filter hides)
        }
        // Pictures and charts move and size with their cells.
        func shift(_ m: SheetMarker) -> SheetMarker {
            var m = m
            let i = axis == .rows ? m.row : m.col
            var j = i
            var cut = false
            if delta > 0 { j = i >= index ? min(limit - 1, i + delta) : i }
            else if i >= index { if i < deleteEnd { j = index; cut = true } else { j = i + delta } }
            if axis == .rows { m.row = j; if cut { m.rowOff = 0 } } else { m.col = j; if cut { m.colOff = 0 } }
            return m
        }
        for i in ws.drawings.indices {
            let old = ws.drawings[i].anchor
            switch old {
            case .twoCell(let from, let to): ws.drawings[i].anchor = .twoCell(from: shift(from), to: shift(to))
            case .oneCell(let from, let w, let h): ws.drawings[i].anchor = .oneCell(from: shift(from), width: w, height: h)
            case .absolute: break
            }
            if ws.drawings[i].anchor != old { ws.drawingsEdited = true }
        }
        // Tables: their range moves like a merge's; a column inserted inside
        // gets a new entry, a deleted one loses its own. A table whose header
        // row is deleted goes the way Excel's does — it is kept, one row down;
        // one whose every row (or column) is deleted goes altogether.
        var gone: [Int] = []
        for t in ws.tables.indices {
            var table = ws.tables[t]
            let r = table.ref
            let lo0 = axis == .rows ? r.top : r.left, hi0 = axis == .rows ? r.bottom : r.right
            guard let (lo, hi) = _adjustSpan(lo0, hi0, index: index, delta: delta) else { gone.append(t); continue }
            if axis == .cols {
                if delta > 0, index > r.left, index <= r.right {
                    table.columnIds.insert(contentsOf: Array(repeating: nil, count: delta), at: index - r.left)
                } else if delta < 0 {
                    let a = max(index, r.left) - r.left, b = min(deleteEnd, r.right + 1) - r.left
                    if a < b { table.columnIds.removeSubrange(a ..< b) }
                }
                // Its own filter is by position: each column's goes with it.
                if !table.filters.isEmpty {
                    var out: [Int: Set<String>] = [:]
                    for (pos, allowed) in table.filters { if let c = moved(r.left + pos) { out[c - lo] = allowed } }
                    if out != table.filters { table.filters = out; table.filtersEdited = true }
                }
                if !table.rules.isEmpty {
                    var out: [Int: FilterRule] = [:]
                    for (pos, rule) in table.rules { if let c = moved(r.left + pos) { out[c - lo] = rule } }
                    if out != table.rules { table.rules = out; table.filtersEdited = true }
                }
                if !table.hiddenButtons.isEmpty {
                    let out = Set(table.hiddenButtons.compactMap { moved(r.left + $0).map { $0 - lo } })
                    if out != table.hiddenButtons { table.hiddenButtons = out; table.filtersEdited = true }
                }
            }
            table.ref = axis == .rows ? CellRange(top: lo, left: r.left, bottom: hi, right: r.right)
                                      : CellRange(top: r.top, left: lo, bottom: r.bottom, right: hi)
            if table != ws.tables[t] { table.edited = true; ws.tables[t] = table }
        }
        for t in gone.reversed() { ws.removedTables.append(ws.tables.remove(at: t)) }
        if ws.tables.contains(where: { $0.isFiltered }) { ws.filteredRows.formUnion(book.tableFilteredRows(ws)) }
        // Notes go with their cells; one whose cell was deleted goes too.
        for n in ws.notes.indices {
            guard let a = ws.notes[n].at else { continue }
            let i = axis == .rows ? a.row : a.col
            ws.notes[n].at = moved(i).map { axis == .rows ? CellAddress(row: $0, col: a.col) : CellAddress(row: a.row, col: $0) }
        }
        // Kept elements that name cells: conditional formats, validations…
        let sheetName = ws.name.lowercased()
        ws.keptElements = ws.keptElements.compactMap { e in
            guard KeptRefs.elements.contains(e.name) else { return e }
            let text = KeptRefs.shift(e.name, e.text, range: { r in
                guard let (lo, hi) = axis == .rows ? self._adjustSpan(r.top, r.bottom, index: index, delta: delta)
                                                   : self._adjustSpan(r.left, r.right, index: index, delta: delta) else { return nil }
                return axis == .rows ? CellRange(top: lo, left: r.left, bottom: hi, right: r.right)
                                     : CellRange(top: r.top, left: lo, bottom: r.bottom, right: hi)
            }, ref: { ref in
                guard ref.sheet == nil || ref.sheet!.lowercased() == sheetName else { return ref }
                return Self._adjust(ref, axis, index: index, delta: delta)
            })
            return text.map { (e.name, $0) }
        }
        // The x14 copies' ranges, and manual page breaks.
        ws.keptElements = ws.keptElements.compactMap { e in
            switch e.name {
            case "extLst":
                return (e.name, KeptRefs.shiftExtRanges(e.text, range: { r in
                    guard let (lo, hi) = axis == .rows ? self._adjustSpan(r.top, r.bottom, index: index, delta: delta)
                                                       : self._adjustSpan(r.left, r.right, index: index, delta: delta) else { return nil }
                    return axis == .rows ? CellRange(top: lo, left: r.left, bottom: hi, right: r.right)
                                         : CellRange(top: r.top, left: lo, bottom: r.bottom, right: hi)
                }))
            case "rowBreaks" where axis == .rows, "colBreaks" where axis == .cols:
                return KeptRefs.shiftBreaks(e.text, moved: { n in
                    // A break before row n (1-based n+1): it moves with that row.
                    if delta > 0 { return n >= index ? n + delta : n }
                    if n < index { return n }
                    if n < deleteEnd { return nil }
                    return n + delta
                }).map { (e.name, $0) }
            default:
                return e
            }
        }
        // Formulas everywhere that point at this sheet.
        let name = ws.name.lowercased()
        _rewriteFormulas { ref, home in
            let onThis = ref.sheet.map { $0.lowercased() == name } ?? (home == si)
            guard onThis else { return ref }
            return Self._adjust(ref, axis, index: index, delta: delta)
        }
        // The selection stays on the same cells where it can.
        let a = active
        let i = axis == .rows ? a.row : a.col
        let j = moved(i) ?? index
        select(axis == .rows ? CellAddress(row: j, col: a.col) : CellAddress(row: a.row, col: j))
    }

    /// A span lo...hi after inserting (delta > 0) before `index` or deleting
    /// `-delta` starting at `index`; nil when deleted entirely.
    func _adjustSpan(_ lo: Int, _ hi: Int, index: Int, delta: Int) -> (Int, Int)? {
        if delta > 0 {
            return (lo >= index ? lo + delta : lo, hi >= index ? hi + delta : hi)
        }
        let end = index - delta   // exclusive
        if lo >= index && hi < end { return nil }
        let a = lo < index ? lo : (lo < end ? index : lo + delta)
        let b = hi < index ? hi : (hi < end ? index - 1 : hi + delta)
        return a <= b ? (a, b) : nil
    }

    /// One reference after a row/column insert or delete on its sheet.
    static func _adjust(_ ref: FormulaRef, _ axis: Axis, index: Int, delta: Int) -> FormulaRef? {
        func get(_ e: RefEnd) -> Int? { axis == .rows ? e.row : e.col }
        func set(_ e: inout RefEnd, _ v: Int) { if axis == .rows { e.row = v } else { e.col = v } }
        var r = ref
        guard let s = get(r.start) else { return r }          // a whole column (rows) is unaffected
        let e0 = r.end.flatMap(get) ?? s
        let lo = min(s, e0), hi = max(s, e0)
        let end = index - delta
        if delta < 0 && r.end == nil {
            // A single cell: gone if deleted, else moved.
            if s >= index && s < end { return nil }
            set(&r.start, s >= end ? s + delta : s)
            return r
        }
        if delta > 0 && r.end == nil {
            set(&r.start, s >= index ? s + delta : s)
            return r
        }
        // A range: inserting inside it grows it; deleting shrinks it.
        let newLo: Int, newHi: Int
        if delta > 0 {
            newLo = lo >= index ? lo + delta : lo
            newHi = hi >= index ? hi + delta : hi
        } else {
            if lo >= index && hi < end { return nil }
            newLo = lo < index ? lo : (lo < end ? index : lo + delta)
            newHi = hi < index ? hi : (hi < end ? index - 1 : hi + delta)
        }
        // Keep which end was written first.
        if s <= e0 { set(&r.start, newLo); if r.end != nil { set(&r.end!, newHi) } }
        else { set(&r.start, newHi); if r.end != nil { set(&r.end!, newLo) } }
        return r
    }

    // MARK: Fill

    /// Ctrl+Enter: what was typed goes into every cell of the selection,
    /// a formula shifted relative to the active cell as Excel does.
    func fillSelection(with text: String) {
        let r = selection
        var items: [(CellAddress, String)] = []
        let expr = text.hasPrefix("=") ? try? Formula.parse(text) : nil
        for row in r.top ... min(r.bottom, r.top + 9999) {
            for col in r.left ... min(r.right, r.left + 999) {
                let a = CellAddress(row: row, col: col)
                if let expr {
                    items.append((a, Formula.text(Formula.shifted(expr, rows: row - active.row, cols: col - active.col))))
                } else {
                    items.append((a, text))
                }
            }
        }
        setInputs(items)
    }

    /// Ctrl+D / Ctrl+R: the first row (column) of the selection copied
    /// into the rest, formulas shifted and formats with them.
    func fillDown() {
        let r = selection
        guard r.rows > 1 else { _fillFrom(CellRange(top: max(0, r.top - 1), left: r.left, bottom: max(0, r.top - 1), right: r.right), into: r); return }
        _fillFrom(CellRange(top: r.top, left: r.left, bottom: r.top, right: r.right), into: r)
    }

    func fillRight() {
        let r = selection
        guard r.cols > 1 else { _fillFrom(CellRange(top: r.top, left: max(0, r.left - 1), bottom: r.bottom, right: max(0, r.left - 1)), into: r); return }
        _fillFrom(CellRange(top: r.top, left: r.left, bottom: r.bottom, right: r.left), into: r)
    }

    /// Home > Fill > Up: the last row of the selection copied into the rest (with one row selected, the row below it).
    func fillUp() {
        let r = selection
        guard r.rows > 1 else { _fillFrom(CellRange(top: min(CellAddress.maxRows - 1, r.bottom + 1), left: r.left, bottom: min(CellAddress.maxRows - 1, r.bottom + 1), right: r.right), into: r); return }
        _fillFrom(CellRange(top: r.bottom, left: r.left, bottom: r.bottom, right: r.right), into: r)
    }

    /// Home > Fill > Left: the last column of the selection copied into the rest (with one column selected, the one right of it).
    func fillLeft() {
        let r = selection
        guard r.cols > 1 else { _fillFrom(CellRange(top: r.top, left: min(CellAddress.maxCols - 1, r.right + 1), bottom: r.bottom, right: min(CellAddress.maxCols - 1, r.right + 1)), into: r); return }
        _fillFrom(CellRange(top: r.top, left: r.right, bottom: r.bottom, right: r.right), into: r)
    }

    private func _fillFrom(_ src: CellRange, into dst: CellRange) {
        var before: [CellAddress: Cell?] = [:]
        let ws = sheet
        for row in dst.top ... dst.bottom {
            for col in dst.left ... dst.right {
                let a = CellAddress(row: row, col: col)
                if src.contains(a) { continue }
                let from = CellAddress(row: src.rows == 1 ? src.top : row, col: src.cols == 1 ? src.left : col)
                before[a] = .some(ws.cells[a])
                ws.cells[a] = _copied(ws.cells[from], from: from, to: a)
            }
        }
        _record(sheet: activeSheet, before: before)
    }

    /// A cell as it reads copied to `to`: formula shifted, all else as is.
    func _copied(_ c: Cell?, from: CellAddress, to: CellAddress) -> Cell? {
        guard var c else { return nil }
        if c.formula == nil, c.rawFormula != nil, from != to {
            // A formula this engine cannot read cannot be re-addressed:
            // the copy carries its value.
            c.rawFormula = nil
            c.input = NumberFormat.display(c.value, "General", width: 255).text
            if case .text(let t) = c.value { c.input = t }
            c.cached = nil
        }
        if let f = c.formula {
            let g = Formula.shifted(f, rows: to.row - from.row, cols: to.col - from.col)
            c.formula = g
            c.input = Formula.text(g)
            c.cached = nil
        }
        return c
    }

    /// The fill handle double-clicked: the selection filled down as far as
    /// the column beside it (left, else right) has data, stopping above
    /// anything already in the way — Excel's way of copying a formula down
    /// a whole table. Returns false when there is nothing to go by.
    @discardableResult
    func autoFillDown() -> Bool {
        let sel = selection
        let ws = sheet
        func filled(_ r: Int, _ c: Int) -> Bool {
            c >= 0 && c < CellAddress.maxCols && !(ws.cells[CellAddress(row: r, col: c)]?.value.isEmpty ?? true)
        }
        let below = sel.bottom + 1
        guard below < CellAddress.maxRows else { return false }
        let guide = filled(below, sel.left - 1) ? sel.left - 1 : filled(below, sel.right + 1) ? sel.right + 1 : nil
        guard let col = guide else { return false }
        var last = sel.bottom
        while last + 1 < CellAddress.maxRows, filled(last + 1, col),
              !(sel.left ... sel.right).contains(where: { filled(last + 1, $0) }) {
            last += 1
        }
        guard last > sel.bottom else { return false }
        fillSeries(to: CellRange(top: sel.top, left: sel.left, bottom: last, right: sel.right))
        return true
    }

    /// The fill handle dragged from the selection to `target`: a series
    /// where the selection holds one (1, 2 → 3, 4; Jan → Feb; Item 1 →
    /// Item 2; dates by day), copies otherwise, formulas shifted.
    /// `how` is the Auto Fill Options choice (X-FI-1): .auto is the drag's own guess.
    func fillSeries(to target: CellRange, how: FillHow = .auto) {
        if refusesEdit(target.cells) { return }
        let src = selection
        guard target != src, target.top == src.top || target.left == src.left || target.bottom == src.bottom || target.right == src.right
        else { return }
        let vertical = target.rows != src.rows
        let ws = sheet
        var before: [CellAddress: Cell?] = [:]
        let lines = vertical ? (src.left ... src.right).map { $0 } : (src.top ... src.bottom).map { $0 }
        for line in lines {
            // The seed cells along the fill direction.
            let seed: [CellAddress] = vertical
                ? (src.top ... src.bottom).map { CellAddress(row: $0, col: line) }
                : (src.left ... src.right).map { CellAddress(row: line, col: $0) }
            let forward = vertical ? target.bottom > src.bottom : target.right > src.right
            let span: [CellAddress] = vertical
                ? (forward ? Array(src.bottom + 1 ... target.bottom) : Array((target.top ..< src.top).reversed())).map { CellAddress(row: $0, col: line) }
                : (forward ? Array(src.right + 1 ... target.right) : Array((target.left ..< src.left).reversed())).map { CellAddress(row: line, col: $0) }
            let seedCells = seed.map { ws.cells[$0] }
            let series: [String]?
            switch how {
            case .auto, .withoutFormatting: series = _series(seedCells, count: span.count, forward: forward)
            case .copy, .formatsOnly, .flash: series = nil
            case .series: series = _series(seedCells, count: span.count, forward: forward, stepOne: true)
            case .days, .weekdays, .months, .years: series = _dateSeries(seedCells, how, count: span.count, forward: forward)
            }
            for (k, a) in span.enumerated() {
                let old = ws.cells[a]
                before[a] = .some(old)
                let cyc = seed[(forward ? k : seed.count - 1 - (k % seed.count)) % seed.count]
                if how == .formatsOnly {
                    // The seed's formats over what the cells hold.
                    var c = old ?? Cell(input: "")
                    c.style = ws.cells[cyc]?.style ?? 0
                    ws.cells[a] = c.style == 0 && old == nil ? nil : c
                    continue
                }
                defer {
                    // Without formatting: the cells keep their own formats.
                    if how == .withoutFormatting {
                        if ws.cells[a] != nil { ws.cells[a]!.style = old?.style ?? 0 }
                        else if let o = old, o.style != 0 { var c = Cell(input: ""); c.style = o.style; ws.cells[a] = c }
                    }
                }
                if let v = series?[k] {
                    var c = ws.cells[seed[forward ? seed.count - 1 : 0]] ?? Cell(input: "")
                    c.formula = nil; c.cached = nil
                    c.input = v
                    if let parsed = InputParser.parse(v) { c.value = parsed.value } else { c.value = .text(v) }
                    ws.cells[a] = c
                } else {
                    // Copies cycle through the seed.
                    ws.cells[a] = _copied(ws.cells[cyc], from: cyc, to: a)
                }
            }
        }
        _record(sheet: activeSheet, before: before)
        select(range: CellRange(src.topLeft, src.bottomRight).union(target), active: active)
        lastFill = LastFill(source: src, target: target, how: how, sheet: activeSheet, dataRevision: dataRevision,
                            dates: lastFillSeedIsDates(src))
    }

    private static let _months = ["January", "February", "March", "April", "May", "June", "July", "August",
                                  "September", "October", "November", "December"]
    private static let _days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The inputs a series continues with, or nil to copy the seed instead.
    /// `stepOne`: Fill Series, where a single number counts up by 1 and a formula's seed still copies.
    func _series(_ seed: [Cell?], count: Int, forward: Bool, stepOne: Bool = false) -> [String]? {
        guard let first = seed.first, let c0 = first, c0.formula == nil else { return nil }
        // Numbers (and dates, which are numbers): the seed's last step, 1 day
        // for a single date, none (a copy) for a single plain number.
        let numbers = seed.compactMap { $0?.value.number }
        if numbers.count == seed.count {
            let isDate = book.style(c0.style).numberFormat.lowercased().containsSubstring("d")
            let step: Double
            if numbers.count >= 2 { step = numbers[numbers.count - 1] - numbers[numbers.count - 2] }
            else if isDate || stepOne { step = 1 }
            else { return nil }
            return (0 ..< count).map { k in
                NumberFormat.full(forward ? numbers.last! + step * Double(k + 1) : numbers.first! - step * Double(k + 1))
            }
        }
        // Month and day names.
        if case .text(let t) = c0.value {
            for list in [Self._months, Self._days] {
                let short = list.map { String($0.prefix(3)) }
                if let i = list.firstIndex(where: { $0.lowercased() == t.lowercased() }) ?? short.firstIndex(where: { $0.lowercased() == t.lowercased() }) {
                    let useShort = t.count == 3
                    return (1 ... max(1, count)).prefix(count).map { k in
                        let j = ((i + (forward ? k : -k)) % list.count + list.count) % list.count
                        let name = useShort ? short[j] : list[j]
                        return t == t.uppercased() ? name.uppercased() : name
                    }
                }
            }
            // Text ending in a number: Item 1 → Item 2.
            let digits = t.reversed().prefix { $0.isNumber }
            if !digits.isEmpty, digits.count < t.count, let n = Int(String(digits.reversed())) {
                let stem = String(t.dropLast(digits.count))
                return (1 ... max(1, count)).prefix(count).map { k in stem + String(n + (forward ? k : -k)) }
            }
        }
        return nil
    }

    // MARK: Copy, paste, move

    /// What ⌘C/⌘X put on the app's own clipboard: the cells with their
    /// formulas and formats, so a paste here is exact. Other apps get the
    /// tab-separated text (the grid writes that to the system clipboard).
    struct Clip {
        let sheet: Int
        let range: CellRange
        let cells: [CellAddress: Cell]   // relative to range.topLeft
        let cut: Bool
        let text: String                 // what was put on the system clipboard
    }

    func clip(cut: Bool, text: String) -> Clip {
        let r = selection
        var cells: [CellAddress: Cell] = [:]
        for (a, c) in sheet.cells where r.contains(a) {
            cells[CellAddress(row: a.row - r.top, col: a.col - r.left)] = c
        }
        return Clip(sheet: activeSheet, range: r, cells: cells, cut: cut, text: text)
    }

    /// Paste a clip at the selection's top-left. A copy shifts formulas by
    /// the distance; a cut moves the cells and points every formula that
    /// referred to them at their new place, as Excel's cut does.
    func paste(_ clip: Clip) {
        let at = selection.topLeft
        if refusesEdit(CellRange(top: at.row, left: at.col, bottom: min(CellAddress.maxRows - 1, at.row + clip.range.rows - 1),
                                 right: min(CellAddress.maxCols - 1, at.col + clip.range.cols - 1)).cells) { return }
        let origin = selection.topLeft
        let dst = CellRange(top: origin.row, left: origin.col,
                            bottom: origin.row + clip.range.rows - 1, right: origin.col + clip.range.cols - 1)
        guard dst.bottom < CellAddress.maxRows, dst.right < CellAddress.maxCols else { return }
        if refusesPartOfAMerge(dst) { return }
        if clip.cut {
            structural { _move(clip, to: origin) }
        } else {
            // Excel's plain paste brings everything the copied cells carry: values, formulas and formats, and
            // their notes, validation, conditional formats and merged cells, in place of the pasted cells' own.
            // (The rows' and columns' sizes and hidden state stay the target's.)
            let ws = sheet
            let source: Worksheet? = clip.sheet < book.sheets.count ? book.sheets[clip.sheet] : nil
            structural {
                for row in dst.top ... dst.bottom {
                    for col in dst.left ... dst.right {
                        let a = CellAddress(row: row, col: col)
                        let rel = CellAddress(row: row - dst.top, col: col - dst.left)
                        ws.cells[a] = _copied(clip.cells[rel], from: CellAddress(row: clip.range.top + rel.row, col: clip.range.left + rel.col), to: a)
                    }
                }
                guard let source else { return }
                _pasteNotes(clip, source: source, at: origin, transpose: false, skipBlanks: false)
                _pasteValidation(clip, source: source, dst: dst, transpose: false)
                // (A rule whose relative formula would move with its first cell keeps the pasted cells: the
                // copied rules are laid over it.)
                _conditionalFormatsClearing([dst]).1?()
                _mergeConditionalFormats(clip, source: source, dst: dst, transpose: false)
                _pasteMerges(clip, source: source, dst: dst)
            }
        }
        select(range: dst, active: origin)
    }

    /// A paste over part of a merged cell is refused, with Excel's message, and changes nothing (Excel's lab,
    /// 2026-11-28: D1:E3 over the merge E2:F2).
    func refusesPartOfAMerge(_ dst: CellRange) -> Bool {
        guard sheet.merges.contains(where: { $0.intersects(dst) && !(dst.contains($0.topLeft) && dst.contains($0.bottomRight)) })
        else { return false }
        onCommand?(.status(Self.partOfAMergeMessage))
        return true
    }
    static let partOfAMergeMessage = "We can't do that to a merged cell."

    /// The copied block's merged cells, moved to the paste, in place of any merge the paste overlaps.
    func _pasteMerges(_ clip: Clip, source: Worksheet, dst: CellRange) {
        let dr = dst.top - clip.range.top, dc = dst.left - clip.range.left
        let landed = source.merges.filter { clip.range.contains($0.topLeft) && clip.range.contains($0.bottomRight) }.map {
            CellRange(top: $0.top + dr, left: $0.left + dc, bottom: $0.bottom + dr, right: $0.right + dc)
        }
        let ws = sheet
        ws.merges.removeAll { $0.intersects(dst) }
        ws.merges += landed
    }

    // MARK: Format Painter

    /// Largest source the painter takes (a whole column or row would tile a million cells).
    static let painterLimit = 100_000

    /// Pick up the selection's formats: the next selection made takes them (one use).
    func armFormatPainter() {
        let r = selection
        guard r.area <= Self.painterLimit else {
            onCommand?(.status("Select fewer cells to copy their format"))
            return
        }
        painterSource = (activeSheet, r)
        _notify(selectionOnly: true)
    }

    func cancelFormatPainter() {
        guard painterSource != nil else { return }
        painterSource = nil
        _notify(selectionOnly: true)
    }

    /// Put the armed formats on the selection and put the painter down.
    func applyFormatPainter() {
        guard let src = painterSource else { return }
        painterSource = nil
        paintFormats(from: src.range, sheet: src.sheet, to: selection)
    }

    /// Give `target` the formats (number format, font, fill, borders, alignment) of `src` on sheet `si`,
    /// leaving values and formulas alone. One cell selected takes the whole source's size; a larger
    /// selection repeats the source's pattern, as Excel does. One undo step.
    func paintFormats(from src: CellRange, sheet si: Int, to target: CellRange) {
        guard book.sheets.indices.contains(si) else { return }
        if refuses("formatCells") { return }
        let from = book.sheets[si], ws = sheet
        let single = target.rows == 1 && target.cols == 1
        let dst = single
            ? CellRange(top: target.top, left: target.left,
                        bottom: min(CellAddress.maxRows - 1, target.top + src.rows - 1),
                        right: min(CellAddress.maxCols - 1, target.left + src.cols - 1))
            : target
        guard dst.area <= Self.painterLimit * 4 else { return }
        if refusesEdit(dst.cells) { return }
        structural {
            for row in dst.top ... dst.bottom {
                for col in dst.left ... dst.right {
                    let sa = CellAddress(row: src.top + (row - dst.top) % src.rows, col: src.left + (col - dst.left) % src.cols)
                    let a = CellAddress(row: row, col: col)
                    let style = from.cells[sa]?.style ?? from.defaultStyle(at: sa)
                    if ws.cells[a] != nil {
                        ws.cells[a]!.style = style
                    } else if style != ws.defaultStyle(at: a) {
                        var c = Cell(input: "")
                        c.style = style
                        ws.cells[a] = c
                    }
                }
            }
        }
        select(range: dst, active: dst.topLeft)
    }

    private func _move(_ clip: Clip, to origin: CellAddress) {
        guard clip.sheet < book.sheets.count else { return }
        let src = book.sheets[clip.sheet]
        let dstSheet = sheet
        let dr = origin.row - clip.range.top, dc = origin.col - clip.range.left
        // Clear the source, then write the destination.
        for a in Array(src.cells.keys) where clip.range.contains(a) { src.cells[a] = nil }
        let dst = CellRange(top: origin.row, left: origin.col, bottom: origin.row + clip.range.rows - 1, right: origin.col + clip.range.cols - 1)
        for a in Array(dstSheet.cells.keys) where dst.contains(a) { dstSheet.cells[a] = nil }
        for (rel, c) in clip.cells {
            dstSheet.cells[CellAddress(row: dst.top + rel.row, col: dst.left + rel.col)] = c
        }
        _moveAttachments(clip, src: src, dst: dst)
        // References into the moved block follow it.
        let srcName = src.name
        let sameSheet = clip.sheet == activeSheet
        _rewriteFormulas { ref, home in
            let onSource = ref.sheet.map { $0.lowercased() == srcName.lowercased() } ?? (home == clip.sheet)
            guard onSource, ref.isCell, let r = ref.start.row, let c = ref.start.col,
                  clip.range.contains(CellAddress(row: r, col: c)) else {
                // A range wholly inside the block moves too.
                if onSource, !ref.isCell, ref.start.row != nil, ref.start.col != nil, clip.range.contains(ref.range.topLeft),
                   clip.range.contains(ref.range.bottomRight) {
                    var out = ref
                    out.start.row! += dr; out.start.col! += dc
                    out.end?.row? += dr; out.end?.col? += dc
                    if !sameSheet, home != activeSheet { out.sheet = dstSheet.name }
                    return out
                }
                return ref
            }
            var out = ref
            out.start.row = r + dr
            out.start.col = c + dc
            if !sameSheet {
                if home == activeSheet { out.sheet = nil } else { out.sheet = dstSheet.name }
            }
            return out
        }
    }
}

extension WorkbookController {
    /// A cut moves what the cells carry with them, as Excel does: notes, merged cells, and their place in
    /// validation and conditional format rules (each rule keeps its cells outside the block and gains the moved
    /// ones). The cells the block lands on lose their own.
    func _moveAttachments(_ clip: Clip, src: Worksheet, dst: CellRange) {
        let from = clip.range
        let dr = dst.top - from.top, dc = dst.left - from.left
        func shifted(_ r: CellRange) -> CellRange {
            CellRange(top: r.top + dr, left: r.left + dc, bottom: r.bottom + dr, right: r.right + dc)
        }
        let ws = sheet
        guard src !== ws else {
            // Notes: the block's go with it; the landing cells' own go.
            var notes: [SheetNote] = []
            for var n in ws.notes {
                if let a = n.at, from.contains(a) {
                    n.at = CellAddress(row: a.row + dr, col: a.col + dc)
                } else if let a = n.at, dst.contains(a) {
                    if n.origin == nil { continue }
                    n.at = nil
                }
                notes.append(n)
            }
            ws.notes = notes
            let inside = ws.merges.filter { from.contains($0.topLeft) && from.contains($0.bottomRight) }
            ws.merges.removeAll { $0.intersects(dst) || inside.contains($0) }
            ws.merges += inside.map(shifted)
            for k in ws.keptElements.indices.reversed() where ws.keptElements[k].name == "conditionalFormatting" {
                if let t = Self._cutRule(ws.keptElements[k].text, from: from, to: dst, trimTarget: false) { ws.keptElements[k].text = t }
                else { ws.keptElements.remove(at: k) }
            }
            if let i = ws.keptElements.firstIndex(where: { $0.name == "dataValidations" }) {
                let split = RawXML.split([UInt8](ws.keptElements[i].text.utf8))
                let kids = split.children.compactMap { kid -> String? in
                    guard kid.name == "dataValidation" || kid.name.hasSuffix(":dataValidation") else { return kid.text }
                    return Self._cutRule(kid.text, from: from, to: dst, trimTarget: true)
                }
                _setValidationKids(kids, root: split.rootStart, name: split.rootName, at: i)
            }
            return
        }
        // From another sheet: what the block carried, taken before the source loses it, lands as a paste would.
        let carried = Worksheet(name: src.name)
        carried.notes = src.notes
        carried.keptElements = src.keptElements
        carried.merges = src.merges
        if let si = book.sheets.firstIndex(where: { $0 === src }) {
            _onSheet(si) {
                Self._dropNotes(src, in: from)
                src.merges.removeAll { from.contains($0.topLeft) && from.contains($0.bottomRight) }
                _takeCellsOutOfValidations([from])
                _conditionalFormatsClearing([from]).1?()
            }
        }
        _pasteNotes(clip, source: carried, at: dst.topLeft, transpose: false, skipBlanks: false)
        _pasteValidation(clip, source: carried, dst: dst, transpose: false)
        // (A cut leaves the target's own conditional formats whole, as Excel does on one sheet: the cells it lands
        // on sit under both rules. A copy trims them.)
        _mergeConditionalFormats(clip, source: carried, dst: dst, transpose: false)
        _pasteMerges(clip, source: carried, dst: dst)
    }

    /// A rule (a `<conditionalFormatting>` or a `<dataValidation>`) after a cut on its own sheet moves `from` to
    /// `to`: its cells in the block move with them, its cells the block lands on (and did not bring) leave it.
    /// nil when it has no cells left. Its formulas are written for its first cell, so they follow that cell.
    /// `trimTarget` false keeps the rule's cells under the landing block (Excel's cut does so for a
    /// conditional format: a rule on D1:D9 stays D1:D9 when a block lands on D1:D3; validation is trimmed).
    /// The cells it kept come first, the moved ones after ("A4:A9 D1:D3"), as Excel writes them.
    static func _cutRule(_ text: String, from: CellRange, to dst: CellRange, trimTarget: Bool) -> String? {
        guard let tagEnd = text.firstIndex(of: ">"),
              let a = text.findRange(of: " sqref=\"", in: text.startIndex ..< tagEnd),
              let b = text.findRange(of: "\"", in: a.upperBound ..< text.endIndex) else { return text }
        let old = text[a.upperBound ..< b.lowerBound].split(separator: " ").compactMap { CellRange(String($0)) }
        let dr = dst.top - from.top, dc = dst.left - from.left
        var stay: [CellRange] = [], moved: [CellRange] = []
        for r in old {
            for p in _subtract(r, from) { stay += trimTarget ? _subtract(p, dst) : [p] }
            if let x = r.intersection(from) {
                moved.append(CellRange(top: x.top + dr, left: x.left + dc, bottom: x.bottom + dr, right: x.right + dc))
            }
        }
        let new = stay + moved
        if new == old { return text }
        guard !new.isEmpty else { return nil }
        var t = text
        t.replaceSubrange(a.upperBound ..< b.lowerBound, with: new.map { $0.isSingle ? $0.topLeft.a1 : $0.a1 }.joined(separator: " "))
        if let p = old.first?.topLeft, let q = new.first?.topLeft, p != q {
            let sr = q.row - p.row, sc = q.col - p.col
            t = KeptRefs.element(t, range: { $0 }, ref: { r in
                if case .ref(let s) = Formula.shifted(.ref(r), rows: sr, cols: sc) { return s }
                return nil
            }) ?? t
        }
        return t
    }
}

extension CellRange {
    func union(_ o: CellRange) -> CellRange {
        CellRange(top: Swift.min(top, o.top), left: Swift.min(left, o.left), bottom: Swift.max(bottom, o.bottom), right: Swift.max(right, o.right))
    }
}

// MARK: - Find and replace

extension WorkbookController {
    /// What a cell is searched as: its formula text for a formula (Excel's
    /// "Look in: Formulas"), else what it shows.
    func _searchText(_ c: Cell, _ a: CellAddress, sheet ws: Worksheet) -> String {
        if let f = c.formula { return Formula.text(f) }
        return NumberFormat.display(c.value, book.style(c.style).numberFormat, width: 255).text
    }

    /// The next cell after the active one (row by row, then the following
    /// sheets) whose text contains `query`, case-insensitively; selects it.
    @discardableResult
    func findNext(_ query: String, backwards: Bool = false) -> Bool {
        guard !query.isEmpty else { return false }
        let q = query.lowercased()
        let n = book.sheets.count
        for step in 0 ... n {
            let si = ((activeSheet + (backwards ? -step : step)) % n + n) % n
            let ws = book.sheets[si]
            var hits = ws.cells.filter { _searchText($0.value, $0.key, sheet: ws).lowercased().containsSubstring(q) }.map(\.key).sorted()
            if backwards { hits.reverse() }
            let here = active
            let next: CellAddress?
            if step == 0 {
                next = hits.first { backwards ? $0 < here : $0 > here }
            } else if step == n {
                next = hits.first   // wrapped back round to where we started
            } else {
                next = hits.first
            }
            if let a = next {
                if si != activeSheet { activeSheet = si }
                select(a)
                return true
            }
        }
        return false
    }

    /// Replace in the active cell if it matches, then move to the next match.
    @discardableResult
    func replaceCurrent(_ query: String, with replacement: String) -> Bool {
        let q = query.lowercased()
        if let c = sheet.cells[active], _searchText(c, active, sheet: sheet).lowercased().containsSubstring(q) {
            setInput(_replacing(input(active), query, replacement), at: active)
        }
        return findNext(query)
    }

    /// Every match on every sheet, as one undo step. Returns the count.
    @discardableResult
    func replaceAll(_ query: String, with replacement: String) -> Int {
        guard !query.isEmpty else { return 0 }
        let q = query.lowercased()
        var count = 0
        structural {
            for ws in book.sheets {
                for (a, c) in ws.cells where _searchText(c, a, sheet: ws).lowercased().containsSubstring(q) {
                    let text = c.formula.map(Formula.text) ?? c.input
                    let new = _replacing(text, query, replacement)
                    guard new != text else { continue }
                    count += 1
                    var cell = c
                    cell.input = new
                    cell.rawFormula = nil
                    if new.hasPrefix("="), let f = try? Formula.parse(new) {
                        cell.formula = f; cell.value = .empty
                    } else if let parsed = InputParser.parse(new) {
                        cell.formula = nil; cell.value = parsed.value
                    } else {
                        cell.formula = nil; cell.value = .text(new)
                    }
                    ws.cells[a] = cell
                }
            }
        }
        return count
    }

    /// Case-insensitive replace of every occurrence.
    func _replacing(_ s: String, _ query: String, _ replacement: String) -> String {
        var out = ""
        var from = s.startIndex
        while let r = s.findRange(of: query, caseSensitive: false, in: from ..< s.endIndex) {
            out += s[from ..< r.lowerBound]
            out += replacement
            from = r.upperBound
        }
        return out + s[from...]
    }
}
