// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Insert → PivotTable: a table made from a range. Its rows, columns, values (sum, count, average) and page filters are
// worked out here into ordinary cells (compact layout, as Excel lays one out) and written as Excel's own pivot parts
// (cache definition, cache records, pivot table), with the cache set to refresh when Excel opens the file.

import Foundation

enum PivotFunction: String, Sendable, CaseIterable {
    case sum, count, average, min, max
    var caption: String {
        switch self { case .sum: return "Sum of "; case .count: return "Count of "; case .average: return "Average of "; case .min: return "Min of "; case .max: return "Max of " }
    }
    /// The name Value Field Settings lists.
    var title: String {
        switch self { case .sum: return "Sum"; case .count: return "Count"; case .average: return "Average"; case .min: return "Min"; case .max: return "Max" }
    }
}

/// Show Values As: the figure itself, or its share of the grand total, of its row's total or of its column's total.
enum PivotShowAs: String, Sendable, CaseIterable {
    case normal, percentOfTotal, percentOfRow, percentOfCol
    var title: String {
        switch self {
        case .normal: return "No Calculation"; case .percentOfTotal: return "% of Grand Total"
        case .percentOfRow: return "% of Row Total"; case .percentOfCol: return "% of Column Total"
        }
    }
}

struct PivotDataField: Equatable, Sendable {
    var field: Int
    var function: PivotFunction
    /// The heading Value Field Settings gave it (nil: "Sum of Sales" and so on).
    var name: String? = nil
    /// A number format code for its cells (nil: General, or the percentage format Show Values As implies).
    var numberFormat: String? = nil
    var showAs: PivotShowAs = .normal
    /// The id the file gave `numberFormat`, kept while the format is the one the file chose (a custom code has no other id to write).
    var fileFormatId: Int? = nil
    /// The format its cells wear: the one chosen, else 0.00% for a share, else none.
    var cellFormat: String? { numberFormat ?? (showAs == .normal ? nil : "0.00%") }
}

/// A page filter: the field, and the one item the table is cut to (nil: all).
struct PivotFilter: Equatable, Sendable {
    var field: Int
    var item: String? = nil
}

/// What a pivot made here is made of. Fields are column positions in the source range (0 = its first column).
struct PivotSpec: Equatable, Sendable {
    /// Whether Insert PivotTable offers Filters (page fields): on again: the Excel crash on page-field pivots under COM refresh also hits Excel's own files
    /// (other-4efc4d8920, es-b129c8bac2), so it is that build, not what we write.
    static let offersFilters = true
    var name: String
    var rows: [Int]
    var cols: [Int]
    var data: [PivotDataField]
    var filters: [PivotFilter]
    /// Where the whole thing starts (its first page filter, or the table).
    var origin: CellAddress
    /// Fields grouped into number ranges or date parts (Excel keeps this with the cache, so every pivot on one source has the same).
    var groups: [Int: PivotGroup] = [:]
    /// Items left out (by their shown label), field by field: a slicer's unpicked items. A field here has its items listed in the
    /// file even when nothing is hidden, so a slicer can name them.
    var hidden: [Int: Set<String>] = [:]
    /// The Design tab's layout: report form, where subtotals go, the grand totals, and blank lines between outer items.
    var form: PivotForm = .compact
    var subtotals: PivotSubtotals = .top
    /// The grand total row at the bottom (`rowGrandTotals`) and the grand total columns at the right (`colGrandTotals`).
    var grandTotalRow = true
    var grandTotalColumn = true
    var blankRows = false
    /// Report Layout > Repeat All Item Labels: in outline and tabular form every line shows its outer items, not only the first.
    var repeatLabels = false
    /// No field on any axis and no values: an empty pivot, as Clear All leaves it.
    var isEmpty: Bool { rows.isEmpty && cols.isEmpty && data.isEmpty && filters.isEmpty }
}

/// Report Layout: compact (one indented label column), outline (a column per row field, each item on a line of its own) or
/// tabular (a column per row field, an item on its first child's line).
enum PivotForm: String, Sendable, CaseIterable { case compact, outline, tabular }
/// Subtotals of the outer row items: on the item's own line, on a line after its items ("East Total"), or none. Tabular form
/// has no own line, so top means bottom there.
enum PivotSubtotals: String, Sendable, CaseIterable { case top, bottom, none }

enum PivotDateUnit: String, Sendable, CaseIterable {
    case years, quarters, months
    var title: String { switch self { case .years: return "Years"; case .quarters: return "Quarters"; case .months: return "Months" } }
}

/// A field grouped by number ranges (`start` up to `end`, `by` wide) or by a part of a date.
enum PivotGroup: Equatable, Sendable {
    case numbers(start: Double, end: Double, by: Double)
    case dates(PivotDateUnit)

    /// The items of a grouped field, in order, empty ones included: "<first", the groups, ">last". Item `i` is group `i`.
    func items(_ values: [CellValue]) -> [PivotItem] {
        let nums = values.compactMap(\.number)
        func mk(_ labels: [String]) -> [PivotItem] { labels.enumerated().map { PivotItem(index: $0, label: $1) } }
        switch self {
        case .numbers(let start, let end, let by):
            guard by > 0, end >= start else { return [] }
            var labels = ["<" + PivotCalc.numText(start)]
            let whole = start == start.rounded() && by == by.rounded()
            for k in 0 ..< Self.bucketCount(start, end, by) {
                let lo = start + Double(k) * by
                // (The last bucket runs on to the end, inclusive, as in Excel.)
                let hi = lo + by >= end ? end : (whole ? lo + by - 1 : lo + by)
                labels.append(PivotCalc.numText(lo) + "-" + PivotCalc.numText(hi))
            }
            labels.append(">" + PivotCalc.numText(end))
            return mk(labels)
        case .dates(let unit):
            guard let lo = nums.min(), let hi = nums.max() else { return [] }
            let (y0, _, _) = ExcelDate.ymd(lo), (y1, _, _) = ExcelDate.ymd(hi)
            let first = "<" + PivotCalc.dateText(lo), last = ">" + PivotCalc.dateText(hi)
            switch unit {
            case .years: return mk([first] + (y0 ... y1).map { String($0) } + [last])
            case .quarters: return mk([first, "Qtr1", "Qtr2", "Qtr3", "Qtr4", last])
            case .months: return mk([first] + ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"] + [last])
            }
        }
    }

    static func bucketCount(_ start: Double, _ end: Double, _ by: Double) -> Int {
        var n = 1
        while start + Double(n) * by < end { n += 1 }
        return n
    }

    /// The index of the group a value falls in (see `items`), or nil when it is not a number.
    func index(of v: CellValue, minYear: Int) -> Int? {
        guard let x = v.number else { return nil }
        switch self {
        case .numbers(let start, let end, let by):
            let n = Self.bucketCount(start, end, by)
            if x < start { return 0 }
            if x > end { return n + 1 }
            return min(1 + Int(((x - start) / by).rounded(.down)), n)
        case .dates(let unit):
            let (y, m, _) = ExcelDate.ymd(x)
            switch unit {
            case .years: return 1 + y - minYear
            case .quarters: return 1 + (m - 1) / 3
            case .months: return m
            }
        }
    }
}

enum PivotProblem: Equatable, Sendable {
    case noSource, sourceNeedsHeaders, needsRowField, needsValues, fieldUsedTwice, destinationInsideSource, noSuchFilterItem, structureLocked, cannotGroup, slicerFieldGone

    var message: String {
        switch self {
        case .noSource: return "That is not a range on a sheet of this workbook."
        case .sourceNeedsHeaders: return "The range needs a heading in each column of its first row, and at least one row below."
        case .needsRowField: return "Choose at least one field for Rows."
        case .needsValues: return "Choose at least one field for Values."
        case .fieldUsedTwice: return "A field can be in Rows, Columns or Filters, not in two of them."
        case .destinationInsideSource: return "The pivot table cannot be placed over its own source."
        case .noSuchFilterItem: return "A filter's item is not among that field's values."
        case .cannotGroup: return "That field cannot be grouped like that: it needs numbers or dates, and a start, an end and a step that fit."
        case .structureLocked: return "The workbook's structure is protected: a new sheet cannot be added."
        case .slicerFieldGone: return "A slicer on this PivotTable filters a field the new range does not have. Delete the slicer first."
        }
    }
}

/// An item of a field as the pivot sees it: numbers first, then text (case does not matter), then blank.
struct PivotItem: Hashable, Comparable, Sendable {
    enum Kind: Int, Sendable { case number, text, blank }
    var kind: Kind
    var number = 0.0
    var text = ""
    var shown = ""

    init(_ v: CellValue) {
        switch v {
        case .empty: kind = .blank; shown = "(blank)"
        case .number(let n): kind = .number; number = n; shown = NumberFormat.display(v, "General", width: 255).text
        case .text(let s): kind = .text; text = s.lowercased(); shown = s
        case .bool(let b): kind = .text; text = b ? "true" : "false"; shown = b ? "TRUE" : "FALSE"
        case .error(let e): kind = .text; text = e.rawValue.lowercased(); shown = e.rawValue
        }
    }
    /// A group of a grouped field: `index` puts it in order, `label` is what the table shows.
    init(index: Int, label: String) { kind = .number; number = Double(index); shown = label }
    static func == (a: PivotItem, b: PivotItem) -> Bool { a.kind == b.kind && a.number == b.number && a.text == b.text }
    func hash(into h: inout Hasher) { h.combine(kind); h.combine(number); h.combine(text) }
    static func < (a: PivotItem, b: PivotItem) -> Bool {
        if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
        return a.kind == .number ? a.number < b.number : a.text < b.text
    }
}

/// The source range read: its headings and its rows.
struct PivotSource {
    var sheet: String
    var ref: CellRange
    var headers: [String]
    var rows: [[CellValue]]

    static func read(_ text: String, book: Workbook) -> PivotSource? {
        guard let (sheet, refText) = PivotsXML.splitSource(text), let ref = CellRange(refText),
              let ws = book.sheets.first(where: { $0.name.lowercased() == sheet.lowercased() }) else { return nil }
        var headers: [String] = []
        for c in ref.left ... ref.right {
            headers.append(NumberFormat.display(ws.value(CellAddress(row: ref.top, col: c)), "General", width: 255).text)
        }
        var rows: [[CellValue]] = []
        if ref.bottom > ref.top {
            for r in (ref.top + 1) ... ref.bottom { rows.append((ref.left ... ref.right).map { ws.value(CellAddress(row: r, col: $0)) }) }
        }
        return PivotSource(sheet: ws.name, ref: ref, headers: headers, rows: rows)
    }
}

/// A pivot table worked out: its cells, and the structure its XML needs.
struct PivotLayout {
    var cells: [CellAddress: CellValue] = [:]
    /// The number format of data cells that have their own (a field's format, or a percentage).
    var formats: [CellAddress: String] = [:]
    /// Cells Excel draws as field buttons (it styles them `pivotButton`).
    var buttons: Set<CellAddress> = []
    /// An empty pivot: Excel writes its location as blank cells framed in grey (thin 999999 outside, the system
    /// background's white between the cells).
    var frame = false
    /// The table (without its page filters), and everything including them.
    var location = CellRange(top: 0, left: 0, bottom: 0, right: 0)
    var whole = CellRange(top: 0, left: 0, bottom: 0, right: 0)
    var firstHeaderRow = 1, firstDataRow = 1, firstDataCol = 1
    /// Each field's items, in the order the table shows them.
    var items: [Int: [PivotItem]] = [:]
    /// Row lines: (depth, item index). Column nodes, left to right: a leaf (every column field chosen) or the
    /// subtotal of an outer item, with the item index chosen at each column field so far.
    /// Row items as the file lists them: the kind (nil an item, "default" a subtotal, "blank", "grand"), how many leading
    /// fields it shares with the line above, and its item indices from there on.
    var rowItems: [(t: String?, r: Int, x: [Int])] = []
    /// Lines (from the table's top) that head an outer item's group on a line of their own, and its subtotal lines.
    /// (Line to the depth of its field.)
    var subheadingLines: [Int: Int] = [:]
    var subtotalLines: [Int: Int] = [:]
    /// Columns of row labels (one in compact form, one per row field in the others).
    var labelCols = 1
    var colNodes: [(subtotal: Bool, path: [Int])] = []
    var dataNames: [String] = []
    /// Grand total columns at the right (one per value field, when there are column fields).
    var grandTotalCols = 0
    var headerRows: Int { firstDataRow }
}

enum PivotCalc {
    static func numText(_ n: Double) -> String { NumberFormat.display(.number(n), "General", width: 255).text }
    static func dateText(_ serial: Double) -> String { let (y, m, d) = ExcelDate.ymd(serial); return "\(m)/\(d)/\(y)" }

    /// The item a source value goes to in field `f`: its group when the field is grouped.
    static func key(_ v: CellValue, _ f: Int, _ spec: PivotSpec, _ src: PivotSource) -> PivotItem {
        guard let g = spec.groups[f] else { return PivotItem(v) }
        let items = groupItems(spec, src, f) ?? []
        let minYear = src.rows.compactMap { $0[f].number }.min().map { ExcelDate.ymd($0).0 } ?? 0
        if let i = g.index(of: v, minYear: minYear), items.indices.contains(i) { return items[i] }
        return PivotItem(v)
    }

    static func groupItems(_ spec: PivotSpec, _ src: PivotSource, _ f: Int) -> [PivotItem]? {
        spec.groups[f]?.items(src.rows.map { $0[f] })
    }

    static func problem(_ spec: PivotSpec, _ src: PivotSource) -> PivotProblem? {
        if src.headers.isEmpty || src.rows.isEmpty { return .sourceNeedsHeaders }
        if spec.isEmpty { return nil }                      // Clear All's empty pivot
        if spec.rows.isEmpty { return .needsRowField }
        if spec.data.isEmpty { return .needsValues }
        let axes = spec.rows + spec.cols + spec.filters.map(\.field)
        if Set(axes).count != axes.count { return .fieldUsedTwice }
        if (axes + spec.data.map(\.field)).contains(where: { $0 < 0 || $0 >= src.headers.count }) { return .noSource }
        for f in spec.filters {
            if let i = f.item, !src.rows.contains(where: { key($0[f.field], f.field, spec, src).shown == i }) { return .noSuchFilterItem }
        }
        return nil
    }

    /// The items of every field used on an axis or as a filter.
    static func items(_ spec: PivotSpec, _ src: PivotSource) -> [Int: [PivotItem]] {
        var out: [Int: [PivotItem]] = [:]
        for f in spec.rows + spec.cols + spec.filters.map(\.field) + spec.hidden.keys.sorted() where out[f] == nil {
            if let g = groupItems(spec, src, f) { out[f] = g; continue }
            out[f] = Array(Set(src.rows.map { PivotItem($0[f]) })).sorted()
        }
        return out
    }

    private static func aggregate(_ recs: [[CellValue]], _ d: PivotDataField) -> CellValue {
        switch d.function {
        // Blank source cells add nothing and count as nothing; a crossing with only blanks stays empty.
        case .count:
            let n = recs.filter { !$0[d.field].isEmpty }.count
            return n == 0 ? .empty : .number(Double(n))
        case .sum:
            guard recs.contains(where: { !$0[d.field].isEmpty }) else { return .empty }
            return .number(recs.compactMap { $0[d.field].number }.reduce(0, +))
        case .average:
            let n = recs.compactMap { $0[d.field].number }
            return n.isEmpty ? .empty : .number(n.reduce(0, +) / Double(n.count))
        case .min: return recs.compactMap { $0[d.field].number }.min().map { .number($0) } ?? .empty
        case .max: return recs.compactMap { $0[d.field].number }.max().map { .number($0) } ?? .empty
        }
    }

    static func layout(_ spec: PivotSpec, _ src: PivotSource) -> PivotLayout {
        var out = PivotLayout()
        if spec.isEmpty {
            // An empty pivot (Clear All) holds no cells; Excel keeps its place as 3 columns by 18 rows (A3:C20 from A3).
            out.location = CellRange(top: spec.origin.row, left: spec.origin.col, bottom: spec.origin.row + 17, right: spec.origin.col + 2)
            out.whole = out.location
            out.firstDataCol = 0
            out.frame = true
            out.items = items(spec, src)
            return out
        }
        out.items = items(spec, src)
        out.dataNames = spec.data.map { $0.name ?? $0.function.caption + src.headers[$0.field] }
        var recs = src.rows
        for f in spec.filters { if let i = f.item { recs = recs.filter { key($0[f.field], f.field, spec, src).shown == i } } }
        for (f, h) in spec.hidden where !h.isEmpty { recs = recs.filter { !h.contains(key($0[f], f, spec, src).shown) } }

        // Rows, in the order the table shows them: items (an outer item heading its own in compact and outline form, with its
        // subtotal there when subtotals are at the top), subtotal lines, blank lines, and the grand total.
        enum Kind { case item, heading, subtotal, blank }
        struct Line { var kind: Kind; var path: [Int]; var recs: [[CellValue]] }
        let form = spec.form, n = spec.rows.count
        let subtotals: PivotSubtotals = form == .tabular && spec.subtotals == .top ? .bottom : spec.subtotals
        var lines: [Line] = []
        func walk(_ rs: [[CellValue]], _ path: [Int]) {
            let f = spec.rows[path.count]
            var groups: [PivotItem: [[CellValue]]] = [:]
            for r in rs { groups[key(r[f], f, spec, src), default: []].append(r) }
            for (k, it) in (out.items[f] ?? []).enumerated() {
                guard let g = groups[it] else { continue }
                let p = path + [k]
                if p.count == n { lines.append(Line(kind: .item, path: p, recs: g)); continue }
                if form != .tabular { lines.append(Line(kind: .heading, path: p, recs: g)) }
                walk(g, p)
                if subtotals == .bottom { lines.append(Line(kind: .subtotal, path: p, recs: g)) }
                if spec.blankRows { lines.append(Line(kind: .blank, path: p, recs: [])) }
            }
        }
        walk(recs, [])
        func label(_ path: [Int]) -> String { out.items[spec.rows[path.count - 1]]![path.last!].shown }
        // The file's row items: each line's item indices after the ones it shares with the line above.
        var above: [Int] = []
        for l in lines {
            var r = 0
            while r < l.path.count - 1, r < above.count, above[r] == l.path[r] { r += 1 }
            let t: String? = l.kind == .subtotal ? "default" : l.kind == .blank ? "blank" : nil
            out.rowItems.append((t, r, Array(l.path[r...])))
            above = l.path
        }

        let labelCols = form == .compact ? 1 : n
        out.labelCols = labelCols
        let pageRows = spec.filters.isEmpty ? 0 : spec.filters.count + 1
        let top = spec.origin.row + pageRows, left = spec.origin.col
        let rowHeads: [CellValue] = form == .compact ? [.text("Row Labels")] : spec.rows.map { .text(src.headers[$0]) }
        var grid: [[CellValue]] = []
        var buttons: [(Int, Int)] = []
        let lead = Array(repeating: CellValue.empty, count: labelCols)
        // The value columns of a line over `rs`.
        var values: ([[CellValue]]) -> [CellValue]
        if spec.cols.isEmpty {
            // Several values: Excel puts a "Values" caption row above the headings.
            let several = spec.data.count > 1
            out.firstHeaderRow = 1
            out.firstDataRow = several ? 2 : 1
            if several { grid.append(lead + [.text("Values")] + Array(repeating: .empty, count: spec.data.count - 1)) }
            grid.append(rowHeads + out.dataNames.map { .text($0) })
            for c in 0 ..< labelCols { buttons.append((grid.count - 1, c)) }
            values = { rs in spec.data.map { aggregate(rs, $0) } }
        } else {
            // Column fields: a tree like the rows, but an outer item's subtotal comes after its items.
            struct ColNode { var subtotal: Bool; var path: [Int]; var label: String; var recs: [[CellValue]] }
            var nodes: [ColNode] = []
            let n = spec.cols.count
            func walkCols(_ rs: [[CellValue]], _ depth: Int, _ path: [Int]) {
                let f = spec.cols[depth]
                var groups: [PivotItem: [[CellValue]]] = [:]
                for r in rs { groups[key(r[f], f, spec, src), default: []].append(r) }
                for (k, it) in (out.items[f] ?? []).enumerated() {
                    guard let g = groups[it] else { continue }
                    if depth + 1 < n {
                        walkCols(g, depth + 1, path + [k])
                        if spec.subtotals != .none { nodes.append(ColNode(subtotal: true, path: path + [k], label: it.shown + " Total", recs: g)) }
                    } else {
                        nodes.append(ColNode(subtotal: false, path: path + [k], label: it.shown, recs: g))
                    }
                }
            }
            walkCols(recs, 0, [])
            out.colNodes = nodes.map { ($0.subtotal, $0.path) }
            let several = spec.data.count > 1
            let v = several ? spec.data.count : 1
            let headerRows = 1 + n + (several ? 1 : 0)
            out.firstHeaderRow = 1
            out.firstDataRow = headerRows
            let width = labelCols + (nodes.count + 1) * v
            func blankRow() -> [CellValue] { Array(repeating: .empty, count: width) }
            var head = (0 ..< headerRows).map { _ in blankRow() }
            head[0][0] = several ? .empty : .text(out.dataNames[0])
            // (Compact form: one "Column Labels" button; the others: a button per column field.)
            if form == .compact { head[0][labelCols] = .text("Column Labels"); buttons.append((0, labelCols)) }
            else { for (j, f) in spec.cols.enumerated() { head[0][labelCols + j] = .text(src.headers[f]); buttons.append((0, labelCols + j)) } }
            for c in 0 ..< labelCols { head[headerRows - 1][c] = rowHeads[c]; buttons.append((headerRows - 1, c)) }
            var seen = Set<[Int]>()
            for (i, nd) in nodes.enumerated() {
                let c0 = labelCols + i * v
                // The outer items' labels sit over the first column of their group.
                for d in 0 ..< n - 1 where !seen.contains(Array(nd.path.prefix(d + 1))) {
                    seen.insert(Array(nd.path.prefix(d + 1)))
                    if nd.path.count > d { head[1 + d][c0] = .text(out.items[spec.cols[d]]![nd.path[d]].shown) }
                }
                head[1 + (nd.subtotal ? nd.path.count - 1 : n - 1)][c0] = .text(nd.label)
                if several { for k in 0 ..< v { head[headerRows - 1][c0 + k] = .text(out.dataNames[k]) } }
            }
            let g0 = labelCols + nodes.count * v
            out.grandTotalCols = v
            for k in 0 ..< v { head[1][g0 + k] = .text(several ? "Total " + out.dataNames[k] : "Grand Total") }
            grid += head
            values = { rs in
                var row: [CellValue] = []
                // (A row and column that no record falls in is blank in Excel, not a 0.)
                for nd in nodes {
                    let here = rs.filter { r in nd.path.indices.allSatisfy { key(r[spec.cols[$0]], spec.cols[$0], spec, src) == out.items[spec.cols[$0]]![nd.path[$0]] } }
                    for k in 0 ..< v { row.append(here.isEmpty ? .empty : aggregate(here, spec.data[k])) }
                }
                for k in 0 ..< v { row.append(aggregate(rs, spec.data[k])) }
                return row
            }
        }
        let valueCount = values(recs).count
        // Tabular form shows an outer item on the first line under it; outline and compact on its own line.
        var shown: [Int] = []
        for l in lines {
            var row = lead
            let d = l.path.count - 1, at = form == .compact ? 0 : d
            switch l.kind {
            case .item, .heading:
                row[at] = .text(label(l.path))
                if form != .compact, spec.repeatLabels, l.kind == .item {
                    for j in 0 ..< d { row[j] = .text(label(Array(l.path.prefix(j + 1)))) }
                } else if form == .tabular {
                    for j in 0 ..< d where shown.count <= j || shown[j] != l.path[j] { row[j] = .text(label(Array(l.path.prefix(j + 1)))) }
                }
                shown = l.path
            case .subtotal: row[at] = .text(label(l.path) + " Total")
            case .blank: break
            }
            if l.kind == .heading { out.subheadingLines[grid.count] = d }
            if l.kind == .subtotal { out.subtotalLines[grid.count] = d }
            let empty = l.kind == .blank || (l.kind == .heading && subtotals != .top)
            grid.append(row + (empty ? Array(repeating: .empty, count: valueCount) : values(l.recs)))
        }
        grid.append([.text("Grand Total")] + Array(lead.dropFirst()) + values(recs))
        out.firstDataCol = labelCols
        // Show Values As: replace each data cell by its share of the grand total, its row's total or its column's total.
        if spec.data.contains(where: { $0.showAs != .normal }), grid.count > out.firstDataRow {
            let v = spec.data.count, last = grid.count - 1
            let g0 = spec.cols.isEmpty ? nil : labelCols + out.colNodes.count * v
            let old = grid
            for r in out.firstDataRow ... last {
                for c in labelCols ..< old[r].count {
                    let k = spec.cols.isEmpty ? c - labelCols : (c - labelCols) % v
                    guard k < v, let x = old[r][c].number else { continue }
                    let rowTotal = g0.flatMap { old[r][$0 + k].number }
                    let colTotal = old[last][c].number
                    let grand = old[last][g0 ?? labelCols + k].number
                    let den: Double?
                    switch spec.data[k].showAs {
                    case .normal: continue
                    case .percentOfTotal: den = grand
                    case .percentOfRow: den = g0 == nil ? x : rowTotal
                    case .percentOfCol: den = colTotal
                    }
                    if let den, den != 0 { grid[r][c] = .number(x / den) } else { grid[r][c] = .empty }
                }
            }
        }
        // Grand totals turned off: the row and columns go once the shares above have used them.
        if spec.grandTotalRow { out.rowItems.append(("grand", 0, [0])) } else { grid.removeLast() }
        if !spec.cols.isEmpty && !spec.grandTotalColumn {
            let v = out.grandTotalCols
            grid = grid.map { Array($0.prefix(max(labelCols, $0.count - v))) }
            out.grandTotalCols = 0
        }
        // Per-field number formats.
        for r in out.firstDataRow ..< grid.count {
            for c in labelCols ..< grid[r].count {
                let v = spec.data.count, k = spec.cols.isEmpty ? c - labelCols : (c - labelCols) % v
                if k < v, let f = spec.data[k].cellFormat { out.formats[CellAddress(row: top + r, col: left + c)] = f }
            }
        }
        let width = grid.map(\.count).max() ?? 1
        for (r, row) in grid.enumerated() {
            for c in 0 ..< width {
                let v = c < row.count ? row[c] : .empty
                if !v.isEmpty { out.cells[CellAddress(row: top + r, col: left + c)] = v }
            }
        }
        // Page filters above the table: the field and the item (or "(All)").
        for (k, f) in spec.filters.enumerated() {
            out.cells[CellAddress(row: spec.origin.row + k, col: left)] = .text(src.headers[f.field])
            out.buttons.insert(CellAddress(row: spec.origin.row + k, col: left))
            out.cells[CellAddress(row: spec.origin.row + k, col: left + 1)] = .text(f.item ?? "(All)")
        }
        for (r, c) in buttons { out.buttons.insert(CellAddress(row: top + r, col: left + c)) }
        out.location = CellRange(top: top, left: left, bottom: top + grid.count - 1, right: left + width - 1)
        out.whole = CellRange(top: spec.origin.row, left: left, bottom: out.location.bottom, right: max(out.location.right, spec.filters.isEmpty ? 0 : left + 1))
        return out
    }
}

// MARK: - The Excel parts

enum PivotWriter {
    private static func esc(_ s: String) -> String { Xlsx._esc(s) }
    private static func num(_ n: Double) -> String { Xlsx._num(n) }
    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    private static func isoDate(_ serial: Double) -> String {
        let (y, m, d) = ExcelDate.ymd(serial)
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "\(y)-\(two(m))-\(two(d))T00:00:00"
    }

    private static func itemXML(_ it: PivotItem, date: Bool = false) -> String {
        switch it.kind {
        case .number where date: return "<d v=\"\(isoDate(it.number))\"/>"
        case .number: return "<n v=\"\(num(it.number))\"/>"
        case .text: return "<s v=\"\(esc(it.shown))\"/>"
        case .blank: return "<m/>"
        }
    }

    /// The cache definition: every field with its heading, the axis fields with their items.
    /// `slicerId` is the x14 `pivotCacheId` slicers name the cache by.
    static func cacheDefinition(_ spec: PivotSpec, _ src: PivotSource, items: [Int: [PivotItem]], relId: String, slicerId: Int? = nil) -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<pivotCacheDefinition xmlns=\"\(main)\" xmlns:r=\"\(rel)\" r:id=\"\(relId)\""
        s += " refreshOnLoad=\"1\" refreshedBy=\"Starling\" refreshedDate=\"\(num(((Date().timeIntervalSince1970 / 86400 + 25569) * 100000).rounded() / 100000))\" createdVersion=\"8\" refreshedVersion=\"8\" minRefreshableVersion=\"3\" recordCount=\"\(src.rows.count)\">"
        s += "<cacheSource type=\"worksheet\"><worksheetSource ref=\"\(esc(src.ref.a1))\" sheet=\"\(esc(src.sheet))\"/></cacheSource>"
        s += "<cacheFields count=\"\(src.headers.count)\">"
        for (f, h) in src.headers.enumerated() {
            let col = src.rows.map { $0[f] }
            let nums = col.compactMap(\.number)
            let hasText = col.contains { if case .text = $0 { return true }; if case .bool = $0 { return true }; if case .error = $0 { return true }; return false }
            let hasBlank = col.contains(where: \.isEmpty)
            var a = ""
            if !nums.isEmpty {
                if !hasText {
                    a = hasBlank ? " containsString=\"0\" containsBlank=\"1\" containsNumber=\"1\"" : " containsSemiMixedTypes=\"0\" containsString=\"0\" containsNumber=\"1\""
                } else {
                    a = " containsMixedTypes=\"1\" containsNumber=\"1\"" + (hasBlank ? " containsBlank=\"1\"" : "")
                }
                if nums.allSatisfy({ $0 == $0.rounded() && abs($0) < 1e15 }) { a += " containsInteger=\"1\"" }
                a += " minValue=\"\(num(nums.min()!))\" maxValue=\"\(num(nums.max()!))\""
            } else if hasBlank {
                a = hasText ? " containsBlank=\"1\"" : " containsString=\"0\" containsBlank=\"1\""
            }
            var group: PivotGroup?
            if items[f] != nil { group = spec.groups[f] }
            var isDate = false
            if case .dates = group, let lo = nums.min(), let hi = nums.max() {
                isDate = true
                a = " containsSemiMixedTypes=\"0\" containsNonDate=\"0\" containsDate=\"1\" containsString=\"0\" minDate=\"\(isoDate(lo))\" maxDate=\"\(isoDate(hi))\""
            }
            s += "<cacheField name=\"\(esc(h))\" numFmtId=\"\(isDate ? 14 : 0)\">"
            if let its = items[f] { s += "<sharedItems\(a) count=\"\(its.count)\">" + its.map { itemXML($0, date: isDate) }.joined() + "</sharedItems>" }
            else { s += "<sharedItems\(a)/>" }
            if let group, let lo = nums.min(), let hi = nums.max() {
                var range = ""
                switch group {
                case .numbers(let start, let end, let by): range = "autoStart=\"0\" autoEnd=\"0\" startNum=\"\(num(start))\" endNum=\"\(num(end))\" groupInterval=\"\(num(by))\""
                case .dates(let unit): range = "groupBy=\"\(unit.rawValue)\" startDate=\"\(isoDate(lo))\" endDate=\"\(isoDate(hi))\""
                }
                let gi = group.items(col)
                s += "<fieldGroup base=\"\(f)\"><rangePr \(range)/><groupItems count=\"\(gi.count)\">" + gi.map { "<s v=\"\(esc($0.shown))\"/>" }.joined() + "</groupItems></fieldGroup>"
            }
            s += "</cacheField>"
        }
        // (Excel's own extension block: the 2009 cache marker.)
        return s + "</cacheFields><extLst><ext uri=\"{725AE2AE-9491-48be-B2B4-4EB974FC3084}\" xmlns:x14=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><x14:pivotCacheDefinition\(slicerId.map { " pivotCacheId=\"\($0)\"" } ?? "")/></ext></extLst></pivotCacheDefinition>"
    }

    static func cacheRecords(_ src: PivotSource, items: [Int: [PivotItem]]) -> String {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<pivotCacheRecords xmlns=\"\(main)\" xmlns:r=\"\(rel)\" count=\"\(src.rows.count)\">"
        var index: [Int: [PivotItem: Int]] = [:]
        for (f, its) in items { index[f] = Dictionary(uniqueKeysWithValues: its.enumerated().map { ($1, $0) }) }
        for r in src.rows {
            s += "<r>"
            for (f, v) in r.enumerated() {
                if let k = index[f]?[PivotItem(v)] { s += "<x v=\"\(k)\"/>"; continue }
                switch v {
                case .number(let n): s += "<n v=\"\(num(n))\"/>"
                case .text(let t): s += "<s v=\"\(esc(t))\"/>"
                case .bool(let b): s += "<b v=\"\(b ? 1 : 0)\"/>"
                case .error(let e): s += "<e v=\"\(esc(e.rawValue))\"/>"
                case .empty: s += "<m/>"
                }
            }
            s += "</r>"
        }
        return s + "</pivotCacheRecords>"
    }

    static func table(_ spec: PivotSpec, _ src: PivotSource, _ lay: PivotLayout, cacheId: Int, style: String, styleInfo: String? = nil) -> String {
        let loc = lay.location
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<pivotTableDefinition xmlns=\"\(main)\" name=\"\(esc(spec.name))\" cacheId=\"\(cacheId)\""
        s += " applyNumberFormats=\"0\" applyBorderFormats=\"0\" applyFontFormats=\"0\" applyPatternFormats=\"0\" applyAlignmentFormats=\"0\" applyWidthHeightFormats=\"1\""
        s += " dataCaption=\"Values\" updatedVersion=\"8\" minRefreshableVersion=\"3\" useAutoFormatting=\"1\" itemPrintTitles=\"1\" createdVersion=\"8\" indent=\"0\""
        switch spec.form {
        case .compact: s += " outline=\"1\" outlineData=\"1\""
        case .outline: s += " compact=\"0\" compactData=\"0\" outline=\"1\" outlineData=\"1\""
        case .tabular: s += " compact=\"0\" compactData=\"0\""
        }
        // (`rowGrandTotals` is the grand total row after the row items, `colGrandTotals` the columns after the column items: an
        // Excel file with colGrandTotals="0" lists a grand row item and no grand column item, lo-column-style-autofilter.)
        if !spec.grandTotalRow { s += " rowGrandTotals=\"0\"" }
        if !spec.grandTotalColumn { s += " colGrandTotals=\"0\"" }
        s += " multipleFieldFilters=\"0\">"
        s += "<location ref=\"\(loc.a1)\" firstHeaderRow=\"\(lay.firstHeaderRow)\" firstDataRow=\"\(lay.firstDataRow)\" firstDataCol=\"\(lay.firstDataCol)\""
        if !spec.filters.isEmpty { s += " rowPageCount=\"\(spec.filters.count)\" colPageCount=\"1\"" }
        s += "/>"
        s += "<pivotFields count=\"\(src.headers.count)\">"
        for f in src.headers.indices {
            let axis = spec.rows.contains(f) ? "axisRow" : spec.cols.contains(f) ? "axisCol" : spec.filters.contains { $0.field == f } ? "axisPage" : nil
            var a = ""
            if let axis { a += " axis=\"\(axis)\"" }
            if spec.data.contains(where: { $0.field == f }) { a += " dataField=\"1\"" }
            if spec.form != .compact { a += " compact=\"0\"" }
            if spec.form == .tabular { a += " outline=\"0\"" }
            a += " showAll=\"0\""
            let total = spec.subtotals != .none
            if !total { a += " defaultSubtotal=\"0\"" }
            if spec.rows.contains(f) {
                if spec.blankRows { a += " insertBlankRow=\"1\"" }
                if spec.subtotals == .bottom && spec.form != .tabular { a += " subtotalTop=\"0\"" }
            }
            // (Repeat All Item Labels: Excel 2010's fillDownLabels on each outer row field.)
            let fill = spec.repeatLabels && spec.rows.dropLast().contains(f)
                ? "<extLst><ext uri=\"{2946ED86-A175-432a-8AC1-64E0C546D7DE}\" xmlns:x14=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><x14:pivotField fillDownLabels=\"1\"/></ext></extLst>" : ""
            if let its = lay.items[f] {
                let h = spec.hidden[f] ?? []
                s += "<pivotField\(a)><items count=\"\(its.count + (total ? 1 : 0))\">" + its.indices.map { h.contains(its[$0].shown) ? "<item h=\"1\" x=\"\($0)\"/>" : "<item x=\"\($0)\"/>" }.joined() + (total ? "<item t=\"default\"/>" : "") + "</items>" + fill + "</pivotField>"
            } else { s += fill.isEmpty ? "<pivotField\(a)/>" : "<pivotField\(a)>" + fill + "</pivotField>" }
        }
        s += "</pivotFields>"
        // (An empty pivot, as Excel writes one after Clear All: its fields and its style, nothing else; rowFields, rowItems and
        // dataFields may not be empty.)
        if spec.isEmpty { return s + (styleInfo ?? SheetPivot.styleInfo(style)) + "</pivotTableDefinition>" }
        s += "<rowFields count=\"\(spec.rows.count)\">" + spec.rows.map { "<field x=\"\($0)\"/>" }.joined() + "</rowFields>"
        func x(_ v: Int) -> String { v == 0 ? "<x/>" : "<x v=\"\(v)\"/>" }
        s += "<rowItems count=\"\(lay.rowItems.count)\">"
        for l in lay.rowItems { s += "<i" + (l.t.map { " t=\"\($0)\"" } ?? "") + (l.r > 0 ? " r=\"\(l.r)\"" : "") + ">" + l.x.map(x).joined() + "</i>" }
        s += "</rowItems>"
        if !spec.cols.isEmpty {
            let several = spec.data.count > 1, v = several ? spec.data.count : 1
            s += "<colFields count=\"\(spec.cols.count + (several ? 1 : 0))\">" + (spec.cols.map { "<field x=\"\($0)\"/>" } + (several ? ["<field x=\"-2\"/>"] : [])).joined() + "</colFields>"
            let grand = lay.grandTotalCols > 0
            s += "<colItems count=\"\((lay.colNodes.count + (grand ? 1 : 0)) * v)\">"
            for nd in lay.colNodes {
                for k in 0 ..< v {
                    s += "<i" + (nd.subtotal ? " t=\"default\"" : "") + (k > 0 ? " i=\"\(k)\"" : "") + ">" + nd.path.map(x).joined() + (several ? x(k) : "") + "</i>"
                }
            }
            for k in 0 ..< v where grand { s += "<i t=\"grand\"" + (k > 0 ? " i=\"\(k)\"" : "") + ">" + x(several ? k : 0) + "</i>" }
            s += "</colItems>"
        } else if spec.data.count > 1 {
            s += "<colFields count=\"1\"><field x=\"-2\"/></colFields><colItems count=\"\(spec.data.count)\">"
            for k in spec.data.indices { s += "<i" + (k > 0 ? " i=\"\(k)\"" : "") + ">" + x(k) + "</i>" }
            s += "</colItems>"
        } else { s += "<colItems count=\"1\"><i/></colItems>" }
        if !spec.filters.isEmpty {
            s += "<pageFields count=\"\(spec.filters.count)\">"
            for f in spec.filters {
                let k = f.item.flatMap { it in lay.items[f.field]?.firstIndex(where: { $0.shown == it }) }
                s += "<pageField fld=\"\(f.field)\"" + (k.map { " item=\"\($0)\"" } ?? "") + " hier=\"-1\"/>"
            }
            s += "</pageFields>"
        }
        s += "<dataFields count=\"\(spec.data.count)\">"
        for (k, d) in spec.data.enumerated() {
            // (Built in steps: as one `+` chain the compiler gives up type-checking it, and the iOS build fails.)
            var df = "<dataField name=\"\(esc(lay.dataNames[k]))\" fld=\"\(d.field)\""
            if d.function != .sum { df += " subtotal=\"\(d.function.rawValue)\"" }
            if d.showAs != .normal { df += " showDataAs=\"\(d.showAs.rawValue)\"" }
            if let id = d.cellFormat.flatMap({ f in Xlsx.builtinFormats.first { $0.value == f }?.key ?? d.fileFormatId }) { df += " numFmtId=\"\(id)\"" }
            s += df + " baseField=\"0\" baseItem=\"0\"/>"
        }
        s += "</dataFields>"
        s += styleInfo ?? SheetPivot.styleInfo(style)
        // (Excel's own extension blocks: the 2009 table marker, and the 2016 default layout one.)
        s += "<extLst><ext uri=\"{962EF5D1-5CA2-4c93-8EF4-DBF5C05439D2}\" xmlns:x14=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><x14:pivotTableDefinition\(spec.data.count == 1 ? " hideValuesRow=\"1\"" : "") xmlns:xm=\"http://schemas.microsoft.com/office/excel/2006/main\"/></ext>"
        s += "<ext uri=\"{747A6164-185A-40DC-8AA5-F01512510D54}\" xmlns:xpdl=\"http://schemas.microsoft.com/office/spreadsheetml/2016/pivotdefaultlayout\"><xpdl:pivotTableDefinition16/></ext></extLst>"
        return s + "</pivotTableDefinition>"
    }
}

// MARK: - The controller

extension WorkbookController {
    /// The headings of a source range (for the dialog's field list), or nil when it is not a range of this book.
    func pivotFields(source: String) -> [String]? {
        PivotSource.read(source, book: book).map(\.headers)
    }

    /// Insert a pivot table: one undoable step. `newSheet` puts it on a new sheet (at `origin`), else on the active sheet.
    @discardableResult
    func insertPivotTable(source: String, rows: [Int], cols: [Int], data: [PivotDataField], filters: [PivotFilter],
                          origin: CellAddress, newSheet: Bool) -> PivotProblem? {
        if newSheet && book.structureLocked { return .structureLocked }
        guard let src = PivotSource.read(source, book: book), let (sheetName, refText) = PivotsXML.splitSource(source), CellRange(refText) != nil else { return .noSource }
        var spec = PivotSpec(name: "", rows: rows, cols: cols, data: data, filters: filters, origin: origin)
        if let p = PivotCalc.problem(spec, src) { return p }
        let canon = Formula.quoteSheet(src.sheet) + "!" + src.ref.a1
        _ = sheetName
        if !newSheet {
            let lay = PivotCalc.layout(spec, src)
            if sheet.name == src.sheet, lay.whole.top <= src.ref.bottom, lay.whole.bottom >= src.ref.top, lay.whole.left <= src.ref.right, lay.whole.right >= src.ref.left {
                return .destinationInsideSource
            }
        }
        // (Excel groups in the cache, so a new pivot over a source already grouped has the same groups.)
        for ws in book.sheets { for p in ws.pivots where p.source == canon { if let g = p.made?.groups, !g.isEmpty { spec.groups = g } } }
        if let p = PivotCalc.problem(spec, src) { return p }
        spec.name = "PivotTable\(1 + book.sheets.reduce(0) { $0 + $1.pivots.count })"
        let lay = PivotCalc.layout(spec, src)
        structural {
            if newSheet { _insertFreshSheet() }
            let target = sheet
            _writePivot(lay, on: target, replacing: nil)
            var p = SheetPivot(ref: lay.location, headerRows: lay.firstDataRow, grandTotalRow: true, style: "PivotStyleLight16")
            p.shape(lay)
            p.source = canon
            p.made = spec
            target.pivots.append(p)
        }
        return nil
    }

    /// Cells of a pivot written (the old ones, if it is being refreshed, cleared first).
    func _writePivot(_ lay: PivotLayout, on ws: Worksheet, replacing old: CellRange?) {
        if let old {
            for r in old.top ... old.bottom { for c in old.left ... old.right { ws.cells[CellAddress(row: r, col: c)] = nil } }
        }
        if lay.frame {
            let g = lay.location
            for r in g.top ... g.bottom {
                for col in g.left ... g.right {
                    let a = CellAddress(row: r, col: col)
                    var st = book.style(ws.defaultStyle(at: a)), b = CellStyle.Borders()
                    b.left = true; b.top = true
                    b.colors["left"] = col == g.left ? 0x999999 : 0xFFFFFF
                    b.colors["top"] = r == g.top ? 0x999999 : 0xFFFFFF
                    if col == g.right { b.right = true; b.colors["right"] = 0x999999 }
                    if r == g.bottom { b.bottom = true; b.colors["bottom"] = 0x999999 }
                    st.borders = b
                    var c = Cell(input: ""); c.style = book.styleIndex(st)
                    ws.cells[a] = c
                }
            }
        }
        for (a, v) in lay.cells {
            var c = ws.cells[a] ?? Cell(input: "")
            c.formula = nil; c.arrayRef = nil; c.rawFormula = nil
            c.input = NumberFormat.display(v, "General", width: 255).text
            c.value = v; c.cached = v
            if let f = lay.formats[a] { var st = book.style(c.style ?? ws.defaultStyle(at: a)); st.numberFormat = f; c.style = book.styleIndex(st) }
            if lay.buttons.contains(a) { var st = book.style(c.style ?? ws.defaultStyle(at: a)); st.pivotButton = true; c.style = book.styleIndex(st) }
            ws.cells[a] = c
        }
    }

    /// Lay pivot `k` of `ws` out again from `spec` over `src`, where it stands now (rows may have been inserted above it since it was made).
    func _relayPivot(_ ws: Worksheet, _ k: Int, _ made: PivotSpec, _ src: PivotSource) {
        var spec = made
        let pageRows = spec.filters.isEmpty ? 0 : spec.filters.count + 1
        var old = ws.pivots[k].ref
        // (The page filters sit above the table, of the OLD spec's count: take the old origin from the old spec.)
        let oldPage = (ws.pivots[k].made ?? ws.pivots[k].fileSpec).map { $0.filters.isEmpty ? 0 : $0.filters.count + 1 } ?? pageRows
        spec.origin = CellAddress(row: old.top - oldPage, col: old.left)
        if oldPage > 0 { old = CellRange(top: spec.origin.row, left: old.left, bottom: old.bottom, right: max(old.right, old.left + 1)) }
        let lay = PivotCalc.layout(spec, src)
        if ws.pivots[k].made != nil { ws.pivots[k].made = spec } else { ws.pivots[k].refreshedHere = true }
        _writePivot(lay, on: ws, replacing: old)
        ws.pivots[k].shape(lay)
    }

    /// The pivot made here that the active cell is in (its page filters included).
    func madePivotIndex(on ws: Worksheet, at a: CellAddress) -> Int? {
        ws.pivots.indices.first { k in
            guard let m = ws.pivots[k].made ?? (ws.pivots[k].editBlocker == nil ? ws.pivots[k].fileSpec : nil) else { return false }
            let r = ws.pivots[k].ref, pr = m.filters.isEmpty ? 0 : m.filters.count + 1
            return a.row >= r.top - pr && a.row <= r.bottom && a.col >= r.left && a.col <= r.right
        }
    }

    /// The PivotTable Fields pane: put the fields where the user dragged them. One undoable step; the problem when the new setup cannot be laid out.
    @discardableResult
    func setPivotFields(sheet ws: Worksheet, pivot k: Int, rows: [Int], cols: [Int], data: [PivotDataField], filters: [PivotFilter]) -> PivotProblem? {
        guard ws.pivots.indices.contains(k), var spec = editableSpec(ws, k), let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book) else { return .noSource }
        // A heading still the automatic one ("Sum of Score") follows a change of function ("Count of Score");
        // one the user typed stays.
        var data = data
        for i in data.indices where i < spec.data.count {
            let old = spec.data[i]
            guard old.field == data[i].field, old.function != data[i].function, data[i].name == old.name,
                  let n = old.name, src.headers.indices.contains(old.field), n == old.function.caption + src.headers[old.field] else { continue }
            data[i].name = nil
        }
        spec.rows = rows; spec.cols = cols; spec.data = data; spec.filters = filters
        if let p = PivotCalc.problem(spec, src) { return p }
        // (A page filter added or removed moves the table down or up: the old page rows are cleared by `_relayPivot`, and the table keeps its top.)
        structural { adoptFilePivot(ws, k); _relayPivot(ws, k, spec, src) }
        return nil
    }

    /// PivotTable Analyze > Actions > Clear > Clear All: every field off the pivot, which stays as an empty one in its place (its name,
    /// style and source kept). One undoable step.
    @discardableResult
    func clearPivot(sheet ws: Worksheet, pivot k: Int) -> PivotProblem? {
        guard ws.pivots.indices.contains(k), var spec = editableSpec(ws, k), let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book) else { return .noSource }
        spec.rows = []; spec.cols = []; spec.data = []; spec.filters = []
        spec.hidden = spec.hidden.mapValues { _ in [] }      // (a slicer's field keeps its items listed)
        structural { adoptFilePivot(ws, k); _relayPivot(ws, k, spec, src) }
        return nil
    }

    /// The pivot the active cell is in (its page filters included), for the PivotTable Design tab: one made here or a file's.
    var activePivot: Int? { pivotIndex(at: active) }

    /// PivotTable Design > Layout (Subtotals, Grand Totals, Report Layout, Blank Rows): change the pivot's layout options and lay it
    /// out again. One undoable step.
    @discardableResult
    func setPivotLayout(sheet ws: Worksheet, pivot k: Int, _ edit: (inout PivotSpec) -> Void) -> PivotProblem? {
        guard ws.pivots.indices.contains(k), var spec = editableSpec(ws, k), let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book) else { return .noSource }
        edit(&spec)
        if let p = PivotCalc.problem(spec, src) { return p }
        structural { adoptFilePivot(ws, k); _relayPivot(ws, k, spec, src) }
        return nil
    }

    /// PivotTable Design > PivotTable Style Options and Styles: the pivot's style and which of its parts take it. A file pivot keeps
    /// its parts; a save writes only its new style. One undoable step.
    func setPivotStyle(sheet ws: Worksheet, pivot k: Int, _ edit: (inout SheetPivot) -> Void) {
        guard ws.pivots.indices.contains(k) else { return }
        structural {
            edit(&ws.pivots[k])
            if ws.pivots[k].made == nil { ws.pivots[k].styleEdited = true }
        }
    }

    /// The spec of pivot `k` as an edit starts from: the one made here, or a file pivot's when it may be edited.
    func editableSpec(_ ws: Worksheet, _ k: Int) -> PivotSpec? {
        ws.pivots[k].made ?? (ws.pivots[k].editBlocker == nil ? ws.pivots[k].fileSpec : nil)
    }

    /// A file pivot's first edit: from here on it is one made here (same name, cache id, place, style and number formats), and a
    /// save writes fresh parts for it in place of the file's.
    func adoptFilePivot(_ ws: Worksheet, _ k: Int) {
        if ws.pivots[k].made == nil, ws.pivots[k].editBlocker == nil, let fs = ws.pivots[k].fileSpec { ws.pivots[k].made = fs }
    }

    /// Why the pivot under `a` cannot be edited (a file pivot with something hanging on it), or nil.
    func pivotEditBlocker(on ws: Worksheet, at a: CellAddress) -> String? {
        ws.pivots.first { p in p.made == nil && p.editBlocker != nil && p.fileSpec != nil && a.row >= p.ref.top - (p.fileSpec!.filters.isEmpty ? 0 : p.fileSpec!.filters.count + 1) && a.row <= p.ref.bottom && a.col >= p.ref.left && a.col <= p.ref.right }?.editBlocker
    }

    /// Group field `f` of pivot `k` (or ungroup it with nil). Every pivot made here over the same source gets the same grouping, as
    /// Excel keeps groups in the cache the pivots share. One undoable step.
    @discardableResult
    func setPivotGroup(sheet ws: Worksheet, pivot k: Int, field f: Int, group: PivotGroup?) -> PivotProblem? {
        guard ws.pivots.indices.contains(k), editableSpec(ws, k) != nil, let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book), f >= 0, f < src.headers.count else { return .noSource }
        var plans: [(Worksheet, Int, PivotSpec)] = []
        for w in book.sheets {
            for j in w.pivots.indices where w.pivots[j].source == s {
                guard var spec = editableSpec(w, j) else { continue }
                spec.groups[f] = group
                if let group, group.items(src.rows.map { $0[f] }).isEmpty { return .cannotGroup }
                for i in spec.filters.indices where spec.filters[i].field == f { spec.filters[i].item = nil }
                if let p = PivotCalc.problem(spec, src) { return p }
                plans.append((w, j, spec))
            }
        }
        structural { for (w, j, spec) in plans { adoptFilePivot(w, j); _relayPivot(w, j, spec, src) } }
        return nil
    }

    /// Refresh the pivot tables made here from their sources as they are now; returns how many were refreshed.
    /// (A pivot table from a file is laid out again too when it is a kind made here; its parts stay as the file had them, and its cache is
    /// set to refresh when Excel opens the file. Any other kind is left for Excel.)
    @discardableResult
    func refreshPivots() -> Int {
        var n = 0
        structural {
            for ws in book.sheets {
                for k in ws.pivots.indices {
                    guard let made = ws.pivots[k].made ?? ws.pivots[k].fileSpec, let s = ws.pivots[k].source, let src = PivotSource.read(s, book: book),
                          PivotCalc.problem(made, src) == nil else { continue }
                    _relayPivot(ws, k, made, src)
                    n += 1
                }
            }
        }
        return n
    }
}

/// The parts of one pivot table made here, and where they go in the package.
struct MadePivotParts {
    var sheet: Int
    var spec: PivotSpec
    var src: PivotSource
    var location: CellRange
    var style: String
    /// The `pivotTableStyleInfo` element, with the pivot's options (nil: the defaults).
    var styleInfo: String? = nil
    var table: String, cache: String, records: String
    var cacheId: Int
    /// Pivots over the same source range share one cache: the first of them writes it (with the items of every
    /// field any of them puts on an axis or a filter), the others only point at it.
    var ownsCache = true
    var cacheFields: Set<Int> = []
    /// The x14 cache id its slicers name it by (kept from the file).
    var slicerCacheId: Int? = nil
    /// The workbook's relationship id for the cache definition.
    var workbookRel: String

    /// Every part this pivot adds (the sheet's and the workbook's relationships are added by the writer).
    func parts() -> [(String, String)] {
        var lay = PivotCalc.layout(spec, src)
        lay.location = location
        let items = lay.items
        func name(_ p: String) -> String { String(p[p.index(after: p.lastIndex(of: "/")!)...]) }
        func rels(_ type: String, _ target: String) -> String {
            "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(type)\" Target=\"\(target)\"/></Relationships>"
        }
        var out: [(String, String)] = []
        if ownsCache {
            var all = spec; all.rows = cacheFields.sorted(); all.cols = []; all.filters = []; all.groups = [:]
            let shared = PivotCalc.items(all, src)
            out += [
                (cache, PivotWriter.cacheDefinition(spec, src, items: shared, relId: "rId1", slicerId: slicerCacheId)),
                ("xl/pivotCache/_rels/" + name(cache) + ".rels", rels("pivotCacheRecords", name(records))),
                (records, PivotWriter.cacheRecords(src, items: shared)),
            ]
        }
        out += [
            (table, PivotWriter.table(spec, src, lay, cacheId: cacheId, style: style, styleInfo: styleInfo)),
            ("xl/pivotTables/_rels/" + name(table) + ".rels", rels("pivotCacheDefinition", "../pivotCache/" + name(cache))),
        ]
        return out
    }
}

extension SheetPivot {
    /// The `pivotTableStyleInfo` element for a style and these options.
    static func styleInfo(_ name: String, rowHeaders: Bool = true, colHeaders: Bool = true, rowStripes: Bool = false, colStripes: Bool = false) -> String {
        func b(_ v: Bool) -> String { v ? "1" : "0" }
        return "<pivotTableStyleInfo name=\"\(Xlsx._esc(name))\" showRowHeaders=\"\(b(rowHeaders))\" showColHeaders=\"\(b(colHeaders))\" showRowStripes=\"\(b(rowStripes))\" showColStripes=\"\(b(colStripes))\" showLastColumn=\"1\"/>"
    }
    var styleInfo: String {
        Self.styleInfo(style ?? "PivotStyleLight16", rowHeaders: rowHeaders, colHeaders: colHeaders, rowStripes: rowStripes, colStripes: colStripes)
    }
    /// Where its parts fall, from a layout made here: the table, its
    /// headings, the outer items' own lines and the grand total columns.
    mutating func shape(_ lay: PivotLayout) {
        ref = lay.location
        headerRows = lay.firstDataRow
        grandTotalColumns = lay.grandTotalCols
        // (The layout's lines count from the table's top.)
        subheadingRows = Dictionary(uniqueKeysWithValues: lay.subheadingLines.map { (ref.top + $0.key, $0.value) })
        subtotalRows = Dictionary(uniqueKeysWithValues: lay.subtotalLines.map { (ref.top + $0.key, $0.value) })
        labelColumns = lay.labelCols
        grandTotalRow = lay.rowItems.last?.t == "grand"
    }
}
