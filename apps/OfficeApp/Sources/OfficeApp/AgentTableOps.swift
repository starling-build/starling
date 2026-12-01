#if !os(WASI)
import Foundation
import OfficeText

/// Tables (W-AGENT-1 task 8): Insert > Table, cell text by row and column, Table Style Options > Header Row with
/// Repeat Header Rows, and Table Design > Table Styles, through the controller calls the ribbon makes. A table is
/// named by its key (dump lists them); a cell by {"table", "row", "col"}, 0-based grid positions, also usable as a place.
extension AgentSession {
    static let tableOps: [Op] = [
        Op(name: "table", args: "rows, columns, cells?, header?, style?, fit?, widths?",
           summary: "insert a rows x columns table at the cursor; cells is a list of rows of cell texts; header true marks row 1 a header (Header Row look, repeated on each page), false clears the look; style a table style id or name (\"Grid Table 4 - Accent 1\"); fit contents (default), window or fixed; widths the column widths in points (Layout > Width). Replies the table key and the paragraph after it",
           edits: true) { s, a in try s.table(a) },
        Op(name: "cell", args: "table, row, col, text",
           summary: "replace the text of the cell at row, col (0-based; \\n starts a paragraph in the cell)", edits: true) { s, a in try s.cell(a) },
        Op(name: "tableStyle", args: "table, style?, header?, widths?",
           summary: "restyle a table: a table style id or name, the header row on or off, or the column widths in points", edits: true) { s, a in try s.tableStyle(a) },
    ]

    /// The cell a place or op names: {"table", "row", "col"}. Its paragraph indices, first to last.
    func cellParagraphs(_ a: Args) throws -> [Int] {
        let table = try a.string("table")
        guard let row = try a.optionalInt("row"), let col = try a.optionalInt("col") else { throw Failure("a cell needs \"row\" and \"col\"") }
        let doc = controller.document
        guard doc.paragraphs.contains(where: { $0.cell?.table == table }) else { throw Failure("no table \"\(table)\" (dump lists them)") }
        let cell = doc.cellParagraphs(table: table, row: row, column: col)
        guard !cell.isEmpty else { throw Failure("table \(table) has no cell at row \(row), col \(col)") }
        return cell
    }

    func table(_ a: Args) throws -> Reply {
        guard let rows = try a.optionalInt("rows"), let columns = try a.optionalInt("columns") else {
            throw Failure("table needs \"rows\" and \"columns\"")
        }
        guard (1 ... 32767).contains(rows), (1 ... 63).contains(columns) else { throw Failure("a table is 1-32767 rows by 1-63 columns") }
        var cells: [[String]] = []
        if let v = a["cells"] {
            let grid = (v as? [Any])?.compactMap { $0 as? [String] }
            guard let grid, grid.count == (v as? [Any])?.count else { throw Failure("cells is a list of rows, each a list of strings") }
            guard grid.count <= rows, grid.allSatisfy({ $0.count <= columns }) else { throw Failure("cells has more rows or columns than the table") }
            cells = grid
        }
        let fit: RichDocumentController.TableFit
        switch try a.optionalString("fit") ?? "contents" {
        case "contents": fit = .contents
        case "window": fit = .window
        case "fixed": fit = .fixed
        default: throw Failure("fit is contents, window or fixed")
        }
        let style = try a.optionalString("style").map(tableStyleId)
        let header = try a.optionalBool("header")
        let widths = try columnWidths(a, columns)
        let c = controller
        let before = Set(c.document.paragraphs.compactMap { $0.cell?.table })
        c.insertTable(rows: rows, columns: columns, fit: fit, textWidth: pageSetup.contentWidth)
        guard let key = c.document.paragraphs.compactMap({ $0.cell?.table }).first(where: { !before.contains($0) }) else {
            throw Failure("the table was not inserted (a table in a table cell is kept as a block)")
        }
        for (r, row) in cells.enumerated() {
            for (col, text) in row.enumerated() where !text.isEmpty { try setCell(key, r, col, text) }
        }
        try restyle(key, style: style, header: header)
        if let widths { c.setTableColumnWidths(key, widths) }
        c.assignParagraphIDs()
        let doc = c.document
        let paras = doc.paragraphs(inTable: key)
        var out: Reply = ["table": key, "para": Self.idString(doc.paragraphs[paras[0]].id)]
        if let last = paras.last, last + 1 < doc.paragraphs.count {
            out["after"] = Self.idString(doc.paragraphs[last + 1].id)
            c.moveTo(RichPosition(paragraph: last + 1, offset: 0), extend: false)
        }
        return out
    }

    func cell(_ a: Args) throws -> Reply {
        let paras = try cellParagraphs(a)
        let text = try a.string("text")
        let cell = controller.document.paragraphs[paras[0]].cell!
        try setCell(cell.table, cell.row, cell.column, text)
        controller.assignParagraphIDs()
        let now = controller.document.cellParagraphs(table: cell.table, row: cell.row, column: cell.column)
        return ["para": Self.idString(controller.document.paragraphs[now[0]].id)]
    }

    func tableStyle(_ a: Args) throws -> Reply {
        let table = try a.string("table")
        guard controller.document.paragraphs.contains(where: { $0.cell?.table == table }) else { throw Failure("no table \"\(table)\"") }
        let style = try a.optionalString("style").map(tableStyleId)
        let header = try a.optionalBool("header")
        let columns = controller.document.paragraphs.compactMap { $0.cell }.filter { $0.table == table }.map { $0.column + $0.span }.max() ?? 0
        let widths = try columnWidths(a, columns)
        guard style != nil || header != nil || widths != nil else { throw Failure("tableStyle needs \"style\", \"header\" or \"widths\"") }
        if style != nil || header != nil { try restyle(table, style: style, header: header) }
        if let widths { controller.setTableColumnWidths(table, widths) }
        return [:]
    }

    /// The "widths" argument: one width in points per column, each 9...1584 (a column is at least an eighth of an inch).
    private func columnWidths(_ a: Args, _ columns: Int) throws -> [Double]? {
        guard let v = a["widths"], !(v is NSNull) else { return nil }
        let list = (v as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue }
        guard let list, list.count == (v as? [Any])?.count, list.count == columns else { throw Failure("widths is a list of \(columns) numbers (points), one per column") }
        guard list.allSatisfy({ $0 >= 9 && $0 <= 1584 }) else { throw Failure("each width is 9...1584 points") }
        return list
    }

    /// Replace the whole text of the cell at grid row `r`, column `col` of `table`.
    private func setCell(_ table: String, _ r: Int, _ col: Int, _ text: String) throws {
        let c = controller
        let paras = c.document.cellParagraphs(table: table, row: r, column: col)
        guard let first = paras.first, let last = paras.last else { throw Failure("table \(table) has no cell at row \(r), col \(col)") }
        c.moveTo(RichPosition(paragraph: first, offset: 0), extend: false)
        c.moveTo(RichPosition(paragraph: last, offset: c.document.paragraphs[last].length), extend: true)
        if !c.selection.isCollapsed { c.deleteSelection() }
        if !text.isEmpty { c.insertText(text) }
    }

    /// The table style and header row the ribbon's Table Design tab sets, on `table` (the caret goes into it).
    private func restyle(_ table: String, style: String?, header: Bool?) throws {
        let c = controller
        guard let first = c.document.paragraphs(inTable: table).first else { return }
        c.moveTo(RichPosition(paragraph: first, offset: 0), extend: false)
        if let style { TableStyleGallery.apply(style, to: c) }
        if let header {
            TableStyleGallery.install()
            c.setTableLook(TableLook.firstRow, on: header)
            c.setRepeatedHeaderRows(header ? 1 : 0)
        }
    }

    /// A table style by id ("GridTable4-Accent1") or gallery name ("Grid Table 4 - Accent 1"); "TableNormal" clears.
    func tableStyleId(_ name: String) throws -> String {
        if TableStyleGallery.xml(name) != nil { return name }
        let key = name.lowercased()
        for (_, entries) in TableStyleGallery.groups {
            if let e = entries.first(where: { $0.name.lowercased() == key || $0.id.lowercased() == key }) { return e.id }
        }
        throw Failure("no table style \"\(name)\" (ids like TableGrid, GridTable4-Accent1, ListTable3)")
    }
}

extension Dictionary where Key == String, Value == Any {
    func optionalBool(_ key: String) throws -> Bool? {
        guard let v = self[key], !(v is NSNull) else { return nil }
        guard let b = v as? Bool else { throw AgentSession.Failure("\"\(key)\" must be true or false") }
        return b
    }
}
#endif
