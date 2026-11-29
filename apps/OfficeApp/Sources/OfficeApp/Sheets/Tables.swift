// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Excel tables (`xl/tables/tableN.xml`), kept so that Excel still opens a
// saved file without repairing it. A table names its range and lists one
// `<tableColumn>` per column, whose name must equal the header cell's
// text; Excel throws the table away ("Repaired Records: Table") when the
// two disagree. So:
//   - the range moves with rows and columns inserted or deleted, and the
//     column list follows (a column inserted inside gets a new entry, a
//     deleted one loses its own);
//   - on save the names are re-read from the header cells — unique and
//     never empty, as Excel requires.
// Everything else in the part (style, dxfs, calculated columns, totals)
// is written back as it was. Table styles are not drawn yet.

import Foundation

struct SheetTable: Equatable, Sendable {
    var path: String
    var ref: CellRange
    /// Per column, the `<tableColumn>` it came from (by id), nil for one
    /// inserted here.
    var columnIds: [Int?]
    var headerRow: Bool
    /// Something about it changed here: the part is rewritten on save.
    var edited = false
    /// `tableStyleInfo`: the style's name and which of its parts show.
    var style: String? = nil
    var rowStripes = true
    var columnStripes = false
    var firstColumn = false
    var lastColumn = false
    var totalsRow = false
    /// The name formulas use for it (displayName), and its columns' names
    /// as the file wrote them.
    var name = ""
    var columnNames: [String] = []
    /// A totals row made here: the label and function (`sum`, `count`) for
    /// the columns that carry one, by position in the table.
    var totalsLabels: [Int: String] = [:]
    var totalsFunctions: [Int: String] = [:]
    /// The part's `id` (what a table slicer names), nil for one made here.
    var id: Int? = nil
    /// Its own filter: by position in the table, the shown texts let through ("" is blanks). A
    /// table slicer's picks live here. `filtersModelled` is false when the file's filter has a kind
    /// not modelled (custom, top 10, colour): it is then kept as written and not changed here.
    var filters: [Int: Set<String>] = [:]
    var filtersModelled = true
    /// Its comparison, top 10, average, date and colour filters (X-DA-2), by position; a column has a list or a rule.
    var rules: [Int: FilterRule] = [:]
    /// Columns whose arrow Excel hides (`hiddenButton="1"`), by position.
    var hiddenButtons: Set<Int> = []
    /// The last sort of its data, as the `<sortState>` Excel writes in the part after `autoFilter`.
    var sortState: String? = nil
    /// The header row shows filter arrows: the part has an `autoFilter` (a table made here has one, as Excel's do).
    var filterButtons = true
    /// Whether any column is filtered.
    var isFiltered: Bool { !filters.isEmpty || !rules.isEmpty }
    /// The filter or its sort changed here: its `autoFilter` and `sortState` are written again on save.
    var filtersEdited = false
    /// Made here, with no part in the file yet.
    var isNew: Bool { path.isEmpty }
}

enum TablesXML {
    /// The tables a sheet's `tableParts` name.
    static func read(sheetPath: String, parts: [String: Data], sheet: XNode? = nil, book: Workbook? = nil) -> [SheetTable] {
        guard let sheet = sheet ?? parts[sheetPath].flatMap({ XNode.parse($0) }) else { return [] }
        let rels = SheetDrawingsXML._relTargets(parts, of: sheetPath)
        return (sheet.child("tableParts")?.kids("tablePart") ?? []).compactMap { tp in
            guard let id = tp["r:id"], let path = rels[id], let root = parts[path].flatMap({ XNode.parse($0) }),
                  let ref = root["ref"].flatMap({ CellRange($0) }) else { return nil }
            let ids = root.child("tableColumns")?.kids("tableColumn").map { Int($0["id"] ?? "") } ?? []
            var t = SheetTable(path: path, ref: ref, columnIds: ids, headerRow: root["headerRowCount"] != "0")
            if let info = root.child("tableStyleInfo") {
                t.style = info["name"]
                t.rowStripes = info["showRowStripes"] == "1"
                t.columnStripes = info["showColumnStripes"] == "1"
                t.firstColumn = info["showFirstColumn"] == "1"
                t.lastColumn = info["showLastColumn"] == "1"
            }
            t.totalsRow = (Int(root["totalsRowCount"] ?? "0") ?? 0) > 0
            t.name = root["displayName"] ?? root["name"] ?? ""
            t.columnNames = root.child("tableColumns")?.kids("tableColumn").map { $0["name"] ?? "" } ?? []
            t.id = Int(root["id"] ?? "")
            t.filterButtons = root.child("autoFilter") != nil
            for fc in root.child("autoFilter")?.kids("filterColumn") ?? [] {
                guard let pos = Int(fc["colId"] ?? "") else { t.filtersModelled = false; continue }
                if fc["hiddenButton"] == "1" || fc["showButton"] == "0" { t.hiddenButtons.insert(pos) }
                if fc.children.isEmpty, t.hiddenButtons.contains(pos) { continue }
                switch Xlsx._readFilterColumn(fc, book: book) {
                case .list(let allowed)?: t.filters[pos] = allowed
                case .rule(let rule)?: t.rules[pos] = rule
                case nil: t.filtersModelled = false
                }
            }
            if root.child("sortState") != nil, let data = parts[path] {
                t.sortState = RawXML.split([UInt8](data)).children.first { $0.name == "sortState" }?.text
            }
            return t
        }
    }

    /// The part for a table, from the file's text: its ranges, and its
    /// column list rebuilt with names from the header cells.
    /// `filter` is the `autoFilter` element for the table's filter as it is now (`SheetTable.filtersEdited`).
    static func write(_ t: SheetTable, original: Data, filter: String? = nil, header: (Int) -> String) -> Data {
        var xml = String(decoding: original, as: UTF8.self)
        // ref on the root and on its autoFilter; the filter stops above the totals row, as Excel writes it.
        var filterRef = t.ref
        if t.totalsRow, filterRef.bottom > filterRef.top { filterRef.bottom -= 1 }
        func setRef(after start: String.Index, _ ref: CellRange) {
            guard let a = xml.findRange(of: " ref=\"", in: start ..< xml.endIndex),
                  let b = xml.findRange(of: "\"", in: a.upperBound ..< xml.endIndex) else { return }
            xml.replaceSubrange(a.upperBound ..< b.lowerBound, with: ref.a1)
        }
        if let r = xml.findRange(of: "<table ") { setRef(after: r.lowerBound, t.ref) }
        let filterAt = _element(xml, "autoFilter")
        if !t.filterButtons || !t.headerRow {
            // Data > Filter turned off: the part has no autoFilter.
            if let g = filterAt { xml.removeSubrange(g) }
        } else if t.filtersEdited && t.filtersModelled, let filter {
            if let g = filterAt { xml.replaceSubrange(g, with: filter) } else { _insertBeforeColumns(&xml, filter) }
        } else if let g = filterAt {
            setRef(after: g.lowerBound, filterRef)
        } else {
            _insertBeforeColumns(&xml, "<autoFilter ref=\"\(filterRef.a1)\"/>")
        }
        if t.filtersEdited {
            while let g = _element(xml, "sortState") { xml.removeSubrange(g) }
            if let s = t.sortState { _insertBeforeColumns(&xml, s) }
        }
        guard let a = xml.findRange(of: "<tableColumns"), let b = xml.findRange(of: "</tableColumns>") else { return Data(xml.utf8) }
        let block = String(xml[a.lowerBound ..< b.upperBound])
        var byId: [Int: String] = [:]
        for kid in RawXML.split([UInt8](block.utf8)).children where kid.name == "tableColumn" {
            if let id = _attr(kid.text, "id").flatMap({ Int($0) }) { byId[id] = kid.text }
        }
        // (A column given an id here, for a slicer, keeps it.)
        var nextId = max(byId.keys.max() ?? 0, t.columnIds.compactMap { $0 }.max() ?? 0) + 1
        var used = Set<String>()
        var cols = ""
        for (i, id) in t.columnIds.enumerated() {
            // Excel's rules: never empty, unique ignoring case, and exactly
            // the header cell's text — spaces at either end included, or
            // Excel repairs the table.
            // Control characters as Excel writes them in a name (_x000a_ for a
            // line break): a raw one in an attribute reads back as a space.
            var name = (t.headerRow ? header(t.ref.left + i) : "")
                .replacingAll("\r\n", with: "_x000d__x000a_").replacingAll("\n", with: "_x000a_")
                .replacingAll("\r", with: "_x000d_").replacingAll("\t", with: "_x0009_")
            if name.isEmpty { name = "Column\(i + 1)" }
            var unique = name, n = 2
            while used.contains(unique.lowercased()) { unique = name + "\(n)"; n += 1 }
            used.insert(unique.lowercased())
            var col: String
            if let id, let text = byId[id] {
                col = _setAttr(text, "name", Xlsx._esc(unique))
            } else {
                col = "<tableColumn id=\"\(id ?? nextId)\" name=\"\(Xlsx._esc(unique))\"/>"
                if id == nil { nextId += 1 }
            }
            if t.edited {
                // The totals row made or removed here.
                if t.totalsRow {
                    if let l = t.totalsLabels[i] { col = _setAttr(col, "totalsRowLabel", Xlsx._esc(l)) }
                    if let f = t.totalsFunctions[i] { col = _setAttr(col, "totalsRowFunction", f) }
                } else {
                    col = _removeAttr(col, "totalsRowLabel")
                    col = _removeAttr(col, "totalsRowFunction")
                    while let f = col.findRange(of: "<totalsRowFormula"), let e = col.findRange(of: "</totalsRowFormula>", in: f.upperBound ..< col.endIndex) {
                        col.removeSubrange(f.lowerBound ..< e.upperBound)
                    }
                }
            }
            cols += col
        }
        let start = String(block[..<(block.firstIndex(of: ">").map { block.index(after: $0) } ?? block.endIndex)])
        xml.replaceSubrange(a.lowerBound ..< b.upperBound,
                            with: _setAttr(start, "count", "\(t.columnIds.count)") + cols + "</tableColumns>")
        // Filters by column position no longer line up when columns moved.
        // (A filter edited here was moved with its columns and written fresh.)
        if !(t.filtersEdited && t.filtersModelled), t.columnIds.contains(where: { $0 == nil }) || byId.count != t.columnIds.count {
            while let g = _element(xml, "filterColumn") { xml.removeSubrange(g) }
        }
        if t.edited {
            if let r = xml.findRange(of: "<table "), let e = xml.findRange(of: ">", in: r.upperBound ..< xml.endIndex) {
                var tag = String(xml[r.lowerBound ..< e.upperBound])
                tag = t.totalsRow ? _removeAttr(_setAttr(tag, "totalsRowCount", "1"), "totalsRowShown") : _removeAttr(tag, "totalsRowCount")
                xml.replaceSubrange(r.lowerBound ..< e.upperBound, with: tag)
            }
            if let a = xml.findRange(of: "<tableStyleInfo"), let b = xml.findRange(of: "/>", in: a.upperBound ..< xml.endIndex) {
                xml.removeSubrange(a.lowerBound ..< b.upperBound)
            }
            if let name = t.style {
                let el = "<tableStyleInfo name=\"\(Xlsx._esc(name))\" showFirstColumn=\"\(t.firstColumn ? 1 : 0)\" showLastColumn=\"\(t.lastColumn ? 1 : 0)\" showRowStripes=\"\(t.rowStripes ? 1 : 0)\" showColumnStripes=\"\(t.columnStripes ? 1 : 0)\"/>"
                let at = xml.findRange(of: "<extLst")?.lowerBound ?? xml.findRange(of: "</table>")?.lowerBound ?? xml.endIndex
                xml.insert(contentsOf: el, at: at)
            }
        }
        return Data(xml.utf8)
    }

    /// Where an element (`<name …/>` or `<name …>…</name>`) is in the part's text.
    static func _element(_ xml: String, _ name: String) -> Range<String.Index>? {
        var from = xml.startIndex
        while let a = xml.findRange(of: "<" + name, in: from ..< xml.endIndex) {
            from = a.upperBound
            guard a.upperBound < xml.endIndex, " />\n\t\r".contains(xml[a.upperBound]),
                  let gt = xml.findRange(of: ">", in: a.upperBound ..< xml.endIndex) else { continue }
            if xml[xml.index(before: gt.lowerBound)] == "/" { return a.lowerBound ..< gt.upperBound }
            guard let e = xml.findRange(of: "</" + name + ">", in: gt.upperBound ..< xml.endIndex) else { return nil }
            return a.lowerBound ..< e.upperBound
        }
        return nil
    }

    /// Put an element in the table before its `tableColumns` (autoFilter, then sortState, come first in the schema).
    static func _insertBeforeColumns(_ xml: inout String, _ el: String) {
        if let c = xml.findRange(of: "<tableColumns") { xml.insert(contentsOf: el, at: c.lowerBound) }
    }

    /// The part for a table made here: its ranges, columns and style are
    /// filled in by `write`.
    static func newPart(_ t: SheetTable, id: Int) -> Data {
        Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<table xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" id=\"\(id)\" name=\"\(Xlsx._esc(t.name))\" displayName=\"\(Xlsx._esc(t.name))\" ref=\"A1\" totalsRowShown=\"0\"><autoFilter ref=\"A1\"/><tableColumns count=\"0\"></tableColumns></table>").utf8)
    }

    private static func _removeAttr(_ text: String, _ name: String) -> String {
        var s = text
        let tagEnd = s.firstIndex(of: ">") ?? s.endIndex
        if let a = s.findRange(of: " \(name)=\"", in: s.startIndex ..< tagEnd), let b = s.findRange(of: "\"", in: a.upperBound ..< s.endIndex) {
            s.removeSubrange(a.lowerBound ..< b.upperBound)
        }
        return s
    }

    private static func _attr(_ tag: String, _ name: String) -> String? {
        guard let a = tag.findRange(of: " \(name)=\""), let b = tag.findRange(of: "\"", in: a.upperBound ..< tag.endIndex) else { return nil }
        return String(tag[a.upperBound ..< b.lowerBound])
    }

    /// `name="value"` in an element's start tag, replaced or added.
    static func _setAttr(_ text: String, _ name: String, _ value: String) -> String {
        var s = text
        let tagEnd = s.firstIndex(of: ">") ?? s.endIndex
        if let a = s.findRange(of: " \(name)=\"", in: s.startIndex ..< tagEnd), let b = s.findRange(of: "\"", in: a.upperBound ..< s.endIndex) {
            s.replaceSubrange(a.upperBound ..< b.lowerBound, with: value)
        } else {
            let insertAt = s.index(before: tagEnd) < s.endIndex && s[s.index(before: tagEnd)] == "/" ? s.index(before: tagEnd) : tagEnd
            s.insert(contentsOf: " \(name)=\"\(value)\"", at: insertAt)
        }
        return s
    }
}

// MARK: - Drawing

/// A pivot table, as far as its style needs: where it stands, how many
/// of its rows are headings, whether its last row is the grand total,
/// and its style.
struct SheetPivot: Equatable, Sendable {
    var ref: CellRange
    /// `firstDataRow`: the rows from the top that are headings.
    var headerRows: Int
    var grandTotalRow: Bool
    var style: String?
    /// Rows heading a group of an outer field's items, set on a line of
    /// their own (outline and compact form).
    var subheadingRows: [Int: Int] = [:]
    /// Subtotal lines after an outer field's items (row to the depth of its field), and the columns of row labels.
    var subtotalRows: [Int: Int] = [:]
    var labelColumns = 1
    /// Columns at the right that hold grand totals (one per value field, when there are column fields).
    var grandTotalColumns = 0
    /// The style options (`pivotTableStyleInfo`): row and column headers, banded rows and columns.
    var rowHeaders = true
    var colHeaders = true
    var rowStripes = false
    var colStripes = false
    /// Set when the style or its options were changed here: a save writes them into the file's own pivot part.
    var styleEdited = false
    /// The parts, so a save can follow what moved: the pivot table part, its cache definition, the cache's source
    /// (`'Sheet 1'!A1:D20`, as a formula would write it) and the two as the file had them.
    var path: String? = nil
    var cachePath: String? = nil
    var source: String? = nil
    var originalSource: String? = nil
    var originalRef: CellRange? = nil
    /// A pivot table made here (its cells are ordinary cells; its parts are written on save).
    var made: PivotSpec? = nil
    /// What a pivot that came with the file is made of, when it is one this app can lay out again (compact form, sums, counts and
    /// averages, no hidden or grouped items); nil for the rest, which only Excel refreshes.
    var fileSpec: PivotSpec? = nil
    /// Set once the cells were laid out again here: the saved cache then tells Excel to read its source again on open.
    var refreshedHere = false
    /// Why this file pivot cannot be edited here (another pivot, a slicer, a timeline or a pivot chart uses its cache, or it has calculated
    /// items); nil when it can. An edit would otherwise drop what hangs on it.
    var editBlocker: String? = nil
    /// The cache id the file gave it (kept when an edit turns it into one made here).
    var cacheId: Int? = nil
    /// Its cache's x14 `pivotCacheId`, which slicers name it by.
    var slicerCacheId: Int? = nil
}

enum PivotsXML {
    /// The pivot tables a sheet's relationships name.
    static func read(sheetPath: String, parts: [String: Data]) -> [SheetPivot] {
        let formats = customFormats(parts)
        return SheetDrawingsXML._relTargets(parts, of: sheetPath).values.sorted().compactMap { path -> SheetPivot? in
            guard path.containsSubstring("pivotTables/"), let root = Xlsx._part(parts, path).flatMap({ XNode.parse($0) }),
                  let loc = root.child("location"), let ref = loc["ref"].flatMap({ CellRange($0) }) else { return nil }
            // (The grand total row is there unless turned off, where rows
            // are grouped by a field at all.)
            let fields = root.child("rowFields")?.kids("field").count ?? 0
            var p = SheetPivot(ref: ref, headerRows: Int(loc["firstDataRow"] ?? "1") ?? 1,
                               grandTotalRow: fields > 0 && root["rowGrandTotals"] != "0",
                               style: root.child("pivotTableStyleInfo")?["name"])
            // An item of the outermost of two or more row fields, alone on
            // its row: `<i>` with no type, nothing repeated from the row
            // above, and fewer items than fields (tabular form puts the
            // first inner item beside it).
            p.path = path; p.originalRef = ref
            if let info = root.child("pivotTableStyleInfo") {
                p.rowHeaders = info["showRowHeaders"] != "0"; p.colHeaders = info["showColHeaders"] != "0"
                p.rowStripes = info["showRowStripes"] == "1"; p.colStripes = info["showColStripes"] == "1"
            }
            p.grandTotalColumns = root.child("colItems")?.kids("i").filter { $0["t"] == "grand" }.count ?? 0
            let cacheRoot = SheetDrawingsXML._relTargets(parts, of: path).values.sorted().first(where: { $0.containsSubstring("pivotCacheDefinition") })
                .flatMap { c in Xlsx._part(parts, c).flatMap { XNode.parse($0) }.map { (c, $0) } }
            p.fileSpec = spec(root, formats: formats, labels: { f in
                guard let cf = cacheRoot?.1.child("cacheFields")?.kids("cacheField"), cf.indices.contains(f) else { return nil }
                return (cf[f].child("fieldGroup")?.child("groupItems") ?? cf[f].child("sharedItems"))?.children.map(SlicersXML._label)
            })
            p.cacheId = root["cacheId"].flatMap { Int($0) }
            p.slicerCacheId = cacheRoot.flatMap { SlicersXML._anyLocal($0.1, "pivotCacheDefinition") }.flatMap { Int($0["pivotCacheId"] ?? "") }
            p.editBlocker = blocker(root, name: root["name"] ?? "", path: path, parts: parts)
            if let (_, croot) = cacheRoot, p.fileSpec != nil {
                // (Groups live in the cache, where Excel keeps them for every pivot over it; a kind we cannot group the same way leaves the pivot to Excel.)
                if let g = groups(cache: croot) { p.fileSpec?.groups = g } else { p.fileSpec = nil }
            }
            if let cache = cacheRoot?.0,
               let src = cacheRoot?.1.child("cacheSource"), src["type"] == "worksheet",
               let ws = src.child("worksheetSource"), let sheet = ws["sheet"], let r = ws["ref"], ws["r:id"] == nil {
                p.cachePath = cache
                p.source = Formula.quoteSheet(sheet) + "!" + r
                p.originalSource = p.source
            }
            // The row lines: an outer item on a line of its own (fewer items than row fields), a subtotal, the grand total.
            let lines = root.child("rowItems")?.kids("i") ?? []
            for (j, i) in lines.enumerated() {
                let depth = (Int(i["r"] ?? "0") ?? 0) + i.kids("x").count - 1
                if i["t"] == nil, depth < fields - 1 { p.subheadingRows[ref.top + p.headerRows + j] = depth }
                if i["t"] == "default" { p.subtotalRows[ref.top + p.headerRows + j] = depth }
            }
            if !lines.isEmpty { p.grandTotalRow = lines.last?["t"] == "grand" }
            p.labelColumns = max(1, Int(loc["firstDataCol"] ?? "1") ?? 1)
            return p
        }
    }
}

extension PivotsXML {
    /// The spec of a file's pivot table, or nil when it uses anything the compact layout here would not reproduce.
    /// `labels` gives a field's shared items as shown, for the items the file hides.
    static func spec(_ root: XNode, formats: [Int: String] = [:], labels: (Int) -> [String]? = { _ in nil }) -> PivotSpec? {
        func idx(_ n: XNode?, _ tag: String, _ attr: String) -> [Int] { (n?.kids(tag) ?? []).compactMap { Int($0[attr] ?? "") } }
        if root["dataOnRows"] == "1" { return nil }
        // The report form: compact, outline (compact off) or tabular (outline off too), which every field on an axis must follow.
        let form: PivotForm = root["compact"] != "0" ? .compact : root["outline"] == "1" ? .outline : .tabular
        let fields = root.child("pivotFields")?.kids("pivotField") ?? []
        let rowsAt = idx(root.child("rowFields"), "field", "x").filter { $0 >= 0 }
        let colsAt = idx(root.child("colFields"), "field", "x").filter { $0 >= 0 }
        var hidden: [Int: Set<String>] = [:]
        var subtotal = Set<Bool>(), top = Set<Bool>(), blank = Set<Bool>(), fill = Set<Bool>()
        for (k, f) in fields.enumerated() {
            if rowsAt.contains(k) || colsAt.contains(k) {
                let fc = f["compact"] != "0", fo = f["outline"] != "0"
                if (form == .compact) != fc || (form == .tabular) == fo { return nil }
                subtotal.insert(f["defaultSubtotal"] != "0")
                // (Only an outer row field's own settings show.)
                if rowsAt.dropLast().contains(k) { top.insert(f["subtotalTop"] != "0"); blank.insert(f["insertBlankRow"] == "1")
                    fill.insert((f.child("extLst")?.kids("ext") ?? []).contains { $0.child("pivotField")?["fillDownLabels"] == "1" })
                }
            }
            if f["sortType"] != nil && f["sortType"] != "manual"
                || f.child("fieldGroup") != nil || f["calculatedField"] == "1" { return nil }
            for i in f.child("items")?.kids("item") ?? [] where i["sd"] == "0" || i["f"] == "1" { return nil }
            // Items hidden (by a slicer, or the field's own list): by label, as the pivot here filters.
            for i in f.child("items")?.kids("item") ?? [] where i["h"] == "1" {
                guard i["t"] == nil, let x = Int(i["x"] ?? ""), let ls = labels(k), ls.indices.contains(x) else { return nil }
                hidden[k, default: []].insert(ls[x])
            }
        }
        let rows = rowsAt, cols = colsAt
        var data: [PivotDataField] = []
        for d in root.child("dataFields")?.kids("dataField") ?? [] {
            guard let f = Int(d["fld"] ?? ""), d["showDataAs"] == nil || d["showDataAs"] == "normal", d["baseField"] == nil || d["baseField"] == "0" else { return nil }
            var df: PivotDataField
            switch d["subtotal"] ?? "sum" {
            case "sum": df = PivotDataField(field: f, function: .sum)
            case "count": df = PivotDataField(field: f, function: .count)
            case "average": df = PivotDataField(field: f, function: .average)
            default: return nil
            }
            df.name = d["name"]
            if let id = d["numFmtId"].flatMap({ Int($0) }), id != 0, let code = Xlsx.builtinFormats[id] ?? formats[id] {
                df.numberFormat = code; df.fileFormatId = id
            }
            data.append(df)
        }
        var filters: [PivotFilter] = []
        for g in root.child("pageFields")?.kids("pageField") ?? [] {
            guard let f = Int(g["fld"] ?? ""), g["item"] == nil else { return nil }
            filters.append(PivotFilter(field: f, item: nil))
        }
        if rows.isEmpty || data.isEmpty { return nil }
        var out = PivotSpec(name: root["name"] ?? "PivotTable1", rows: rows, cols: cols, data: data, filters: filters, origin: CellAddress(row: 0, col: 0))
        out.hidden = hidden
        if subtotal.count > 1 || top.count > 1 || blank.count > 1 || fill.count > 1 { return nil }
        out.form = form
        out.subtotals = subtotal.first == false ? .none : top.first == false || form == .tabular ? .bottom : .top
        out.blankRows = blank.first == true
        out.repeatLabels = fill.first == true
        out.grandTotalRow = root["rowGrandTotals"] != "0"
        out.grandTotalColumn = root["colGrandTotals"] != "0"
        return out
    }

    /// The custom number formats of the file's styles, by id.
    static func customFormats(_ parts: [String: Data]) -> [Int: String] {
        guard let d = parts["xl/styles.xml"], let st = XNode.parse(d) else { return [:] }
        var out: [Int: String] = [:]
        for nf in st.child("numFmts")?.kids("numFmt") ?? [] { if let id = Int(nf["numFmtId"] ?? ""), let c = nf["formatCode"] { out[id] = c } }
        return out
    }

    /// Why a file pivot cannot be turned into one made here, or nil. Editing writes a fresh pivot table and cache; anything
    /// else that hangs on the old ones would be lost, so the edit is refused instead.
    static func blocker(_ root: XNode, name: String, path: String, parts: [String: Data]) -> String? {
        let file = String(path[path.index(after: path.lastIndex(of: "/") ?? path.index(before: path.startIndex))...])
        let relPath = "xl/pivotTables/_rels/" + file + ".rels"
        let cache = parts[relPath].flatMap { d in String(decoding: d, as: UTF8.self).components(separatedBy: "Target=\"").dropFirst().first?.components(separatedBy: "\"").first }
            .map { String($0[$0.index(after: ($0.lastIndex(of: "/") ?? $0.index(before: $0.startIndex)))...]) }
        if let cache {
            var users = 0
            for (k, v) in parts where k.hasPrefix("xl/pivotTables/_rels/") && k.hasSuffix(".rels") {
                if String(decoding: v, as: UTF8.self).containsSubstring("/" + cache + "\"") { users += 1 }
            }
            if users > 1 { return "This PivotTable shares its data with another PivotTable, so it cannot be changed here yet. Change it in Excel." }
            if let c = parts["xl/pivotCache/" + cache].map({ String(decoding: $0, as: UTF8.self) }),
               c.containsSubstring("<calculatedItems") || c.containsSubstring("databaseField=\"0\"") {
                return "This PivotTable has calculated fields or items, so it cannot be changed here yet. Change it in Excel."
            }
        }
        // (A slicer is kept: its items are written again over the pivot's new cache. A timeline is not modelled.)
        for (k, v) in parts where k.hasPrefix("xl/timelineCaches/") && k.hasSuffix(".xml") {
            if String(decoding: v, as: UTF8.self).containsSubstring("name=\"" + Xlsx._esc(name) + "\"") {
                return "A timeline uses this PivotTable, so it cannot be changed here yet. Change it in Excel."
            }
        }
        for (k, v) in parts where k.hasPrefix("xl/charts/chart") && k.hasSuffix(".xml") {
            let t = String(decoding: v, as: UTF8.self)
            if t.containsSubstring("pivotSource"), t.containsSubstring("]" ) , t.containsSubstring("!" + Xlsx._esc(name) + "<") {
                return "A PivotChart uses this PivotTable, so it cannot be changed here yet. Change it in Excel."
            }
        }
        if root.child("chartFormats") != nil { return "A PivotChart uses this PivotTable, so it cannot be changed here yet. Change it in Excel." }
        if root.child("conditionalFormats") != nil { return "This PivotTable has conditional formatting, so it cannot be changed here yet. Change it in Excel." }
        return nil
    }

    /// The groups of a cache's fields by source column, or nil when one is of a kind the pivot here cannot lay out (days, hours, groups
    /// stacked on one another, items grouped by hand).
    static func groups(cache: XNode) -> [Int: PivotGroup]? {
        var out: [Int: PivotGroup] = [:]
        let fields = cache.child("cacheFields")?.kids("cacheField") ?? []
        for (f, cf) in fields.enumerated() {
            guard let g = cf.child("fieldGroup") else { continue }
            if g["par"] != nil || g["base"].flatMap({ Int($0) }) != f || g.child("discretePr") != nil { return nil }
            guard let r = g.child("rangePr") else { return nil }
            switch r["groupBy"] ?? "range" {
            case "range":
                guard let a = Double(r["startNum"] ?? ""), let b = Double(r["endNum"] ?? ""), let by = Double(r["groupInterval"] ?? "1"), by > 0, b >= a else { return nil }
                out[f] = .numbers(start: a, end: b, by: by)
            case let u:
                guard let unit = PivotDateUnit(rawValue: u) else { return nil }
                out[f] = .dates(unit)
            }
        }
        return out
    }

    /// `'Sheet 1'!$A$1:$D$20` as the two attributes of a worksheetSource.
    static func splitSource(_ t: String) -> (sheet: String, ref: String)? {
        guard let bang = t.lastIndex(of: "!") else { return nil }
        var sheet = String(t[t.startIndex ..< bang])
        if sheet.hasPrefix("'"), sheet.hasSuffix("'"), sheet.count >= 2 { sheet = String(sheet.dropFirst().dropLast()).replacingAll("''", with: "'") }
        let ref = String(t[t.index(after: bang)...]).replacingAll("$", with: "")
        guard CellRange(ref) != nil else { return nil }
        return (sheet, ref)
    }

    /// The attribute `name="..."` of the first `<tag ...>` in `xml` set to `value` (escaped); nil when there is none.
    private static func setAttr(_ xml: String, tag: String, _ name: String, _ value: String) -> String? {
        guard let a = xml.findRange(of: "<" + tag), let end = xml.findRange(of: ">", in: a.upperBound ..< xml.endIndex),
              let k = xml.findRange(of: " " + name + "=\"", in: a.upperBound ..< end.lowerBound),
              let q = xml.findRange(of: "\"", in: k.upperBound ..< end.lowerBound) else { return nil }
        return String(xml[..<k.upperBound]) + Xlsx._esc(value) + String(xml[q.lowerBound...])
    }

    /// A pivot part with its `pivotTableStyleInfo` replaced by `info` (or added where the schema puts it: before `extLst`).
    static func withStyleInfo(_ xml: String, _ info: String) -> String {
        if let a = xml.findRange(of: "<pivotTableStyleInfo"), let e = xml.findRange(of: ">", in: a.upperBound ..< xml.endIndex) {
            var end = e.upperBound
            if xml[xml.index(before: e.lowerBound)] != "/", let c = xml.findRange(of: "</pivotTableStyleInfo>", in: end ..< xml.endIndex) { end = c.upperBound }
            return String(xml[..<a.lowerBound]) + info + String(xml[end...])
        }
        // (After the last of the elements that come before it; a field's own extLst may come earlier.)
        let before = ["</pivotFields>", "</rowFields>", "</rowItems>", "</colFields>", "</colItems>", "</pageFields>",
                      "</dataFields>", "</formats>", "</conditionalFormats>", "</chartFormats>", "</pivotHierarchies>"]
        guard let at = before.compactMap({ xml.findRange(of: $0)?.upperBound }).max() else { return xml }
        return String(xml[..<at]) + info + String(xml[at...])
    }

    /// The pivot parts a save must change because the sheet's cells moved or its source sheet was renamed:
    /// nothing for a pivot whose source and place are as the file had them (those parts stay byte for byte).
    static func patched(sheets: [Worksheet], parts: [String: Data]) -> [String: Data] {
        var out: [String: Data] = [:]
        for ws in sheets {
            for p in ws.pivots where p.made == nil {
                if let path = p.path, let ref = p.ref as CellRange?, let was = p.originalRef, ref != was,
                   let d = out[path] ?? parts[path], var x = Optional(String(decoding: d, as: UTF8.self)),
                   let y = setAttr(x, tag: "location", "ref", ref.a1) { x = y; out[path] = Data(x.utf8) }
                if p.styleEdited, let path = p.path, let d = out[path] ?? parts[path] {
                    out[path] = Data(withStyleInfo(String(decoding: d, as: UTF8.self), p.styleInfo).utf8)
                }
                if p.refreshedHere, let cp = p.cachePath, let d = out[cp] ?? parts[cp] {
                    var x = String(decoding: d, as: UTF8.self)
                    if x.findRange(of: "refreshOnLoad=") == nil, let a = x.findRange(of: "<pivotCacheDefinition"),
                       let e = x.findRange(of: ">", in: a.upperBound ..< x.endIndex) {
                        x.insert(contentsOf: " refreshOnLoad=\"1\"", at: e.lowerBound)
                        out[cp] = Data(x.utf8)
                    }
                }
                if let cp = p.cachePath, let src = p.source, src != p.originalSource, let (sheet, ref) = splitSource(src),
                   let d = out[cp] ?? parts[cp] {
                    var x = String(decoding: d, as: UTF8.self)
                    if let y = setAttr(x, tag: "worksheetSource", "sheet", sheet) { x = y }
                    if let y = setAttr(x, tag: "worksheetSource", "ref", ref) { x = y }
                    out[cp] = Data(x.utf8)
                }
            }
        }
        return out
    }
}

/// Excel's built-in pivot styles (PresetTableStyles), by the parts of a
/// pivot each element formats.
enum PivotStyles {
    /// The built-in pivot styles of one family ("Light", "Medium", "Dark"), by number.
    static func builtIn(_ family: String) -> [String] {
        let prefix = "PivotStyle" + family
        return PresetTableStyles.all.keys.compactMap { k -> (Int, String)? in
            guard k.hasPrefix(prefix), let n = Int(k.dropFirst(prefix.count)) else { return nil }
            return (n, k)
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    /// A gallery swatch for a style: its header's fill, else the whole table's, else its header rule, else white.
    static func swatch(_ name: String, theme: [UInt32]) -> UInt32 {
        guard let parts = PresetTableStyles.all[name] else { return 0xFFFFFF }
        let head = parts["headerRow"], whole = parts["wholeTable"]
        if let c = head?.fill ?? whole?.fill ?? head?.rules["b"].flatMap({ $0?.0 }) ?? whole?.rules["t"].flatMap({ $0?.0 }) {
            return PresetTableStyles.resolve(c, theme: theme)
        }
        return 0xFFFFFF
    }

    static func look(_ p: SheetPivot, _ a: CellAddress, theme: [UInt32]) -> TableCellLook? {
        guard p.ref.contains(a), p.made?.isEmpty != true, let name = p.style, let parts = PresetTableStyles.all[name] else { return nil }
        return PresetTableStyles.look(parts, regions(p, a), a, theme: theme)
    }

    /// The elements that hold a cell, each with the range it spans, in the
    /// order Excel's Modify PivotTable Style dialog lists them (a later one
    /// wins where two set the same thing).
    static func regions(_ p: SheetPivot, _ a: CellAddress) -> [(String, CellRange)] {
        let r = p.ref
        let headBottom = r.top + p.headerRows - 1
        let header = a.row <= headBottom
        let totalRow = p.grandTotalRow && a.row == r.bottom && !header
        let totalCols = p.grandTotalColumns > 0 ? r.right - p.grandTotalColumns + 1 ... r.right : nil
        let body = CellRange(top: headBottom + 1, left: r.left, bottom: r.bottom - (p.grandTotalRow ? 1 : 0), right: r.right)
        func row(_ y: Int) -> CellRange { CellRange(top: y, left: r.left, bottom: y, right: r.right) }
        var out: [(String, CellRange)] = [("wholeTable", r)]
        if p.colStripes && a.col >= r.left + max(1, p.labelColumns) && !header && !totalRow && !(totalCols?.contains(a.col) ?? false) {
            out.append(((a.col - r.left - max(1, p.labelColumns)) % 2 == 0 ? "firstColumnStripe" : "secondColumnStripe",
                        CellRange(top: body.top, left: a.col, bottom: body.bottom, right: a.col)))
        }
        if p.rowStripes && !header && !totalRow {
            out.append(((a.row - body.top) % 2 == 0 ? "firstRowStripe" : "secondRowStripe", row(a.row)))
        }
        let labels = r.left ... r.left + max(1, p.labelColumns) - 1
        if p.rowHeaders && labels.contains(a.col) && !header && !totalRow {
            out.append(("firstColumn", CellRange(top: body.top, left: r.left, bottom: body.bottom, right: labels.upperBound)))
        }
        if p.colHeaders && header { out.append(("headerRow", CellRange(top: r.top, left: r.left, bottom: headBottom, right: r.right))) }
        if p.colHeaders && p.rowHeaders && a.row == headBottom && a.col == r.left {
            out.append(("firstHeaderCell", CellRange(top: a.row, left: a.col, bottom: a.row, right: a.col)))
        }
        // (An outer item's own line in compact form, its subtotal at the
        // top: ruled off from its items, not boxed as a subtotal row, in
        // Excel's print of lo-pivottable_outline_mode.)
        let levels = ["first", "second", "third"]
        if p.rowHeaders, !header, let d = p.subheadingRows[a.row] { out.append((levels[min(d, 2)] + "RowSubheading", row(a.row))) }
        if !header, let d = p.subtotalRows[a.row] { out.append((levels[min(d, 2)] + "SubtotalRow", row(a.row))) }
        if let g = totalCols, g.contains(a.col) {
            out.append(("lastColumn", CellRange(top: r.top, left: g.lowerBound, bottom: r.bottom, right: r.right)))
        }
        if totalRow { out.append(("totalRow", row(r.bottom))) }
        return out
    }
}

/// How a table's built-in style dresses one cell.
struct TableCellLook: Equatable {
    var fill: UInt32? = nil
    var bold = false
    var color: UInt32? = nil
    /// Lines under / over the cell, and down its left and right.
    var bottom: UInt32? = nil
    var top: UInt32? = nil
    var left: UInt32? = nil
    var right: UInt32? = nil
    var sides: UInt32? { get { left } set { left = newValue; right = newValue } }
    /// Each line's weight by side (t b l r): 2 medium, 3 thick, 4 double; thin where absent.
    var weights: [Character: Int] = [:]
}

/// Excel's built-in table styles (PresetTableStyles), and the ones a file
/// defines, laid over a cell part by part.
enum TableStyles {
    static func look(_ t: SheetTable, _ a: CellAddress, theme: [UInt32], book: Workbook? = nil) -> TableCellLook? {
        guard t.ref.contains(a), let name = t.style else { return nil }
        if let parts = book?.tableStyles[name], let book { return custom(t, a, parts: parts, dxfs: book.dxfs) }
        guard name.hasPrefix("TableStyle"), let parts = PresetTableStyles.all[name] else { return nil }
        return PresetTableStyles.look(parts, regions(t, a), a, theme: theme)
    }

    /// The parts that hold a cell, each with the range it spans, in Excel's
    /// order: the whole table, column stripes, row stripes, last and first
    /// columns, header and totals rows (a later part wins).
    static func regions(_ t: SheetTable, _ a: CellAddress) -> [(String, CellRange)] {
        let r = t.ref
        let header = t.headerRow && a.row == r.top
        let totals = t.totalsRow && a.row == r.bottom
        let body = CellRange(top: r.top + (t.headerRow ? 1 : 0), left: r.left, bottom: r.bottom - (t.totalsRow ? 1 : 0), right: r.right)
        let inBody = !header && !totals
        let dataRow = a.row - body.top, dataCol = a.col - r.left
        var regions: [(String, CellRange)] = [("wholeTable", r)]
        if t.columnStripes && inBody {
            regions.append((dataCol % 2 == 0 ? "firstColumnStripe" : "secondColumnStripe",
                            CellRange(top: body.top, left: a.col, bottom: body.bottom, right: a.col)))
        }
        if t.rowStripes && inBody {
            regions.append((dataRow % 2 == 0 ? "firstRowStripe" : "secondRowStripe",
                            CellRange(top: a.row, left: r.left, bottom: a.row, right: r.right)))
        }
        if t.lastColumn && a.col == r.right { regions.append(("lastColumn", CellRange(top: r.top, left: r.right, bottom: r.bottom, right: r.right))) }
        if t.firstColumn && a.col == r.left { regions.append(("firstColumn", CellRange(top: r.top, left: r.left, bottom: r.bottom, right: r.left))) }
        if header { regions.append(("headerRow", CellRange(top: r.top, left: r.left, bottom: r.top, right: r.right))) }
        if totals { regions.append(("totalRow", CellRange(top: r.bottom, left: r.left, bottom: r.bottom, right: r.right))) }
        return regions
    }

    /// A style the file defines: each part's differential format laid over
    /// the last — its fill, font and the rules at that part's edges and
    /// between its cells (lo-Book1_custom's green stripes and blue header,
    /// printed plain).
    static func custom(_ t: SheetTable, _ a: CellAddress, parts: [String: Int], dxfs: [DxfStyle]) -> TableCellLook {
        var x = TableCellLook()
        for (type, g) in regions(t, a) {
            guard let d = parts[type], d >= 0, d < dxfs.count else { continue }
            let s = dxfs[d]
            if let f = s.fill { x.fill = f }
            if let b = s.bold { x.bold = b }
            if let c = s.color { x.color = c }
            let b = s.borders
            if let c = a.row == g.top ? b["top"] : b["horizontal"] { x.top = c }
            if let c = a.row == g.bottom ? b["bottom"] : b["horizontal"] { x.bottom = c }
            if let c = a.col == g.left ? b["left"] : b["vertical"] { x.left = c }
            if let c = a.col == g.right ? b["right"] : b["vertical"] { x.right = c }
        }
        return x
    }
}

// MARK: - Structured references

extension CalcEngine {
    /// `Table1[Amount]` and its kin, as cells: the table by name (or the
    /// one the formula sits in, for `[@Qty]`), the rows by special item
    /// (#All, #Data, #Headers, #Totals, #This Row / @), the columns by
    /// name or `[A]:[B]` span. Unknown tables or columns are #REF!.
    /// `evaluate`, except a structured reference stays a range even for one cell (ROW, COLUMN).
    func refValue(_ e: FormulaExpr, _ ctx: EvalContext) -> EvalValue {
        if case .structured(let t) = e { return resolveStructured(t, ctx, asRange: true) }
        return evaluate(e, ctx)
    }

    func resolveStructured(_ text: String, _ ctx: EvalContext, asRange: Bool = false) -> EvalValue {
        guard let open = text.firstIndex(of: "[") else { return .error(.ref) }
        let tableName = String(text[..<open]).lowercased()
        var found: (Int, SheetTable)? = nil
        for (si, ws) in book.sheets.enumerated() {
            for t in ws.tables {
                if tableName.isEmpty ? (si == ctx.sheet && t.ref.contains(ctx.cell)) : t.name.lowercased() == tableName {
                    found = (si, t)
                }
            }
        }
        guard let (si, t) = found else { return .error(.ref) }
        let ws = book.sheets[si]
        // What is inside the outer brackets, split into items.
        var inner = String(text[text.index(after: open)...].dropLast())
        var items: [String] = []
        if inner.hasPrefix("@") {
            items = ["#This Row"]
            inner.removeFirst()
            if !inner.isEmpty { items.append(inner.hasPrefix("[") ? inner : "[" + inner + "]") }
        } else if !inner.hasPrefix("[") {
            if !inner.isEmpty { items = [inner.hasPrefix("#") ? inner : "[" + inner + "]"] }
        } else {
            // [a],[b]:[c] — split at top-level commas.
            var depth = 0, cur = "", escaped = false
            for ch in inner {
                if escaped { cur.append(ch); escaped = false; continue }
                if ch == "'" { cur.append(ch); escaped = true; continue }
                if ch == "[" { depth += 1 }
                if ch == "]" { depth -= 1 }
                if ch == "," && depth == 0 { items.append(cur); cur = ""; continue }
                cur.append(ch)
            }
            if !cur.isEmpty { items.append(cur) }
        }
        func unbracket(_ s: String) -> String {
            var x = s.trimmingWhitespace()
            if x.hasPrefix("[") && x.hasSuffix("]") { x = String(x.dropFirst().dropLast()) }
            var out = "", esc = false
            for ch in x { if esc { out.append(ch); esc = false } else if ch == "'" { esc = true } else { out.append(ch) } }
            return out
        }
        // Rows.
        let header = t.headerRow ? t.ref.top : nil
        let totals = t.totalsRow ? t.ref.bottom : nil
        let dataTop = t.ref.top + (t.headerRow ? 1 : 0), dataBottom = t.ref.bottom - (t.totalsRow ? 1 : 0)
        var rows: ClosedRange<Int>? = nil
        var cols: ClosedRange<Int>? = nil
        func addRows(_ r: ClosedRange<Int>) { rows = rows.map { min($0.lowerBound, r.lowerBound) ... max($0.upperBound, r.upperBound) } ?? r }
        func column(_ name: String) -> Int? {
            let n = name.lowercased()
            for c in t.ref.left ... t.ref.right {
                let i = c - t.ref.left
                let shown = NumberFormat.display(ws.value(CellAddress(row: t.ref.top, col: c)), "General", width: 255).text
                if t.headerRow && shown.lowercased() == n { return c }
                if i < t.columnNames.count && t.columnNames[i].lowercased() == n { return c }
            }
            return nil
        }
        for item in items {
            let x = unbracket(item)
            switch x.lowercased() {
            case "#all": addRows(t.ref.top ... t.ref.bottom)
            case "#data": if dataTop <= dataBottom { addRows(dataTop ... dataBottom) }
            case "#headers": guard let h = header else { return .error(.ref) }; addRows(h ... h)
            case "#totals": guard let r = totals else { return .error(.ref) }; addRows(r ... r)
            case "#this row":
                guard ctx.cell.row >= dataTop, ctx.cell.row <= dataBottom else { return .error(.value) }
                addRows(ctx.cell.row ... ctx.cell.row)
            default:
                // A column, or a span of them: [A]:[B].
                let parts = item.split(separator: ":", maxSplits: 1).map { unbracket(String($0)) }
                let found = parts.compactMap(column)
                guard found.count == parts.count, let a = found.first, let b = found.last else { return .error(.ref) }
                let span = min(a, b) ... max(a, b)
                cols = cols.map { min($0.lowerBound, span.lowerBound) ... max($0.upperBound, span.upperBound) } ?? span
            }
        }
        let r = rows ?? (dataTop <= dataBottom ? dataTop ... dataBottom : dataTop ... dataTop)
        let c = cols ?? (t.ref.left ... t.ref.right)
        let range = CellRange(top: r.lowerBound, left: c.lowerBound, bottom: r.upperBound, right: c.upperBound)
        return range.isSingle && !asRange ? .scalar(value(si, range.topLeft)) : .range(sheet: si, range)
    }
}

extension WorkbookController {
    /// Header cells about to change: (table, old name) for each, so the
    /// structured references to them can follow (as Excel's do).
    func _tableHeaderNames(_ addresses: [CellAddress], sheet si: Int) -> [CellAddress: (table: SheetTable, name: String)] {
        let ws = book.sheets[si]
        var out: [CellAddress: (SheetTable, String)] = [:]
        for t in ws.tables where t.headerRow {
            for a in addresses where a.row == t.ref.top && a.col >= t.ref.left && a.col <= t.ref.right {
                out[a] = (t, NumberFormat.display(ws.value(a), "General", width: 255).text)
            }
        }
        return out
    }

    /// After header cells changed: every formula's `[Old]` / `[@Old]` for
    /// that table becomes the new name.
    func _renameTableColumns(_ before: [CellAddress: (table: SheetTable, name: String)], sheet si: Int) {
        let ws = book.sheets[si]
        func escape(_ s: String) -> String {
            var out = ""
            for ch in s { if "[]#'".contains(ch) { out.append("'") }; out.append(ch) }
            return out
        }
        for (a, old) in before {
            let new = NumberFormat.display(ws.value(a), "General", width: 255).text
            guard !old.name.isEmpty, !new.isEmpty, old.name != new else { continue }
            let table = old.table
            for (osi, other) in book.sheets.enumerated() {
                for (addr, cell) in other.cells {
                    guard let f = cell.formula else { continue }
                    let g = Formula.mapStructured(f) { text in
                        let lower = text.lowercased()
                        let named = lower.hasPrefix(table.name.lowercased() + "[")
                        let implicit = text.hasPrefix("[") && osi == si && table.ref.contains(addr)
                        guard named || implicit else { return text }
                        var t = text
                        for (from, to) in [("[" + escape(old.name) + "]", "[" + escape(new) + "]"),
                                           ("[@" + escape(old.name) + "]", "[@" + escape(new) + "]"),
                                           ("@" + escape(old.name) + "]", "@" + escape(new) + "]")] {
                            t = t.replacingAll(from, with: to)
                        }
                        return t
                    }
                    if g != f { other.cells[addr]?.formula = g; other.cells[addr]?.input = Formula.text(g) }
                }
            }
        }
    }
}
