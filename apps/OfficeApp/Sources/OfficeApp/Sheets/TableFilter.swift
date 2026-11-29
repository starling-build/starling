/// A table's own filter arrows: the dropdowns on its header row when its part has an `autoFilter` (every table Excel
/// makes has one until Data > Filter turns it off), driving the same per-column picks a table slicer sets.
extension WorkbookController {
    /// The table whose filter arrow sits in cell `a` of this sheet, and the column's place in the table.
    func tableFilterButton(at a: CellAddress) -> (table: Int, pos: Int)? {
        for (i, t) in sheet.tables.enumerated()
        where t.headerRow && t.filterButtons && t.ref.top == a.row && t.ref.left <= a.col && a.col <= t.ref.right {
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
        guard ws.tables.indices.contains(ti), ws.tables[ti].filtersModelled, ws.tables[ti].filters[pos] != allowed else { return false }
        structural {
            ws.tables[ti].filters[pos] = allowed
            ws.tables[ti].filtersEdited = true
            if let rows = book.tableDataRows(ws.tables[ti]) { ws.filteredRows.subtract(rows) }
            ws.filteredRows.formUnion(book.tableFilteredRows(ws))
        }
        return true
    }
}
