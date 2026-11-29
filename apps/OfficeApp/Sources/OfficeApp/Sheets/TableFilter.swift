/// A table's own filter arrows: the dropdowns on its header row when its part has an `autoFilter` (every table Excel
/// makes has one until Data > Filter turns it off), driving the same per-column picks a table slicer sets.
extension WorkbookController {
    /// The table whose filter arrow sits in cell `a` of this sheet, and the column's place in the table.
    func tableFilterButton(at a: CellAddress) -> (table: Int, pos: Int)? {
        for (i, t) in sheet.tables.enumerated()
        where t.headerRow && t.filterButtons && t.ref.top == a.row && t.ref.left <= a.col && a.col <= t.ref.right
            && !t.hiddenButtons.contains(a.col - t.ref.left) {
            return (i, a.col - t.ref.left)
        }
        return nil
    }

    /// The texts in a table column's data rows, once each, in the filter list's order (blanks last).
    func tableFilterValues(_ ti: Int, pos: Int) -> [String] {
        guard sheet.tables.indices.contains(ti), let rows = book.tableDataRows(sheet.tables[ti]) else { return [] }
        let t = sheet.tables[ti]
        var seen = Set<String>(), values: [(String, CellValue)] = []
        for row in rows {
            let a = CellAddress(row: row, col: t.ref.left + pos)
            let s = filterText(a)
            if seen.insert(s).inserted { values.append((s, sheet.value(a))) }
        }
        return values.sorted { a, b in
            if a.0.isEmpty != b.0.isEmpty { return b.0.isEmpty }
            let k = CalcEngine.compare(a.1, b.1)
            return k == 0 ? a.0 < b.0 : k < 0
        }.map { $0.0 }
    }

    /// Filter a table column to the texts `allowed` (nil: all), as one undoable step; false when nothing changed or the
    /// file's filter is of a kind not modelled here.
    @discardableResult
    func setTableFilter(_ ti: Int, pos: Int, allowed: Set<String>?) -> Bool {
        let ws = sheet
        guard ws.tables.indices.contains(ti), ws.tables[ti].filtersModelled,
              ws.tables[ti].filters[pos] != allowed || (allowed == nil && ws.tables[ti].rules[pos] != nil) else { return false }
        structural {
            ws.tables[ti].filters[pos] = allowed
            ws.tables[ti].rules[pos] = nil
            _refilterTable(ti)
        }
        return true
    }

    /// Inside a caller's undo step: the table's filter changed, so its rows are hidden again and it is saved again.
    func _refilterTable(_ ti: Int) {
        let ws = sheet
        ws.tables[ti].filtersEdited = true
        // (Rows a filter not modelled here hides stay hidden.)
        if ws.tables[ti].filtersModelled, let rows = book.tableDataRows(ws.tables[ti]) { ws.filteredRows.subtract(rows) }
        ws.filteredRows.formUnion(book.tableFilteredRows(ws))
    }

    /// The table's data (no header, no totals row), across all its columns.
    func _tableData(_ ti: Int) -> CellRange? {
        guard sheet.tables.indices.contains(ti), let rows = book.tableDataRows(sheet.tables[ti]) else { return nil }
        let t = sheet.tables[ti]
        return CellRange(top: rows.lowerBound, left: t.ref.left, bottom: rows.upperBound, right: t.ref.right)
    }

    /// Sort a table's data by one of its columns (a sheet column), on values or on a colour first, as its header
    /// menu's Sort A to Z / Z to A / Sort by Color do, recording the sort as Excel does in the table's part.
    func sortTable(_ ti: Int, key: SortKey) {
        if refuses("sort") { return }
        guard let data = _tableData(ti), data.rows > 1 else { return }
        structural {
            sortRows(data, keys: [key])
            sheet.tables[ti].sortState = _sortStateXML(data, keys: [key], byColumns: false, caseSensitive: false,
                                                       keysFrom: sheet.tables[ti].ref.top)
            _refilterTable(ti)
        }
    }

    /// Data > Filter with the selection in a table: its arrows go (its filter cleared, every row shown) or come back.
    func toggleTableFilter(_ ti: Int) {
        guard sheet.tables.indices.contains(ti), sheet.tables[ti].headerRow else { return }
        structural {
            let on = !sheet.tables[ti].filterButtons
            sheet.tables[ti].filterButtons = on
            if !on {
                sheet.tables[ti].filters = [:]
                sheet.tables[ti].rules = [:]
                sheet.tables[ti].filtersModelled = true
            }
            _refilterTable(ti)
        }
    }

    /// The table the selection is in, for Data > Filter.
    var selectedTable: Int? {
        sheet.tables.firstIndex { $0.ref.contains(active) }
    }

    /// Data > Filter is on here: the sheet's filter, or the arrows of the table the selection is in.
    var filterIsOn: Bool {
        if let ti = selectedTable { return sheet.tables[ti].headerRow && sheet.tables[ti].filterButtons }
        return sheet.autoFilter != nil
    }
}
