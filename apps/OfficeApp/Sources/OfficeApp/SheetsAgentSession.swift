#if !os(WASI)
import Foundation
import OfficeText

/// A Sheets document an agent drives, one JSON request per line (W-AGENT-5, docs/plans/writer-agent-api.md section 11).
/// It works through the same `WorkbookController` the ribbon calls, so an op is the ribbon's command and one undo step.
/// Rows, columns and addresses are A1 text ("B3", "A1:C9"); `sheet` is a name or a 1-based number, default the active one.
final class SheetsAgentSession {
    typealias Op = AgentWire.Op<SheetsAgentSession>
    typealias Args = AgentWire.Args
    typealias Reply = AgentWire.Reply
    typealias Failure = AgentWire.Failure

    let controller: WorkbookController
    private(set) var path: String?

    init() {
        controller = WorkbookController()
        controller.load(Workbook())
    }

    /// The session of an open Sheets window: its own controller, nothing copied.
    init(controller: WorkbookController, path: String?) {
        self.controller = controller
        self.path = path
    }

    func open(_ file: String) throws {
        guard let data = FileManager.default.contents(atPath: file) else { throw Failure("cannot read \(file)") }
        do { controller.load(try Workbook.open(data, name: (file as NSString).lastPathComponent)) }
        catch { throw Failure("cannot open \(file): \(error)") }
        path = file
    }

    func handle(_ line: String) -> String {
        AgentWire.handle(line) { req in
            guard let name = req["op"] as? String else { throw Failure("no \"op\"; try help") }
            if name == "help" { return ["help": AgentWire.help("Sheets agent.", Self.ops)] }
            guard let op = Self.ops.first(where: { $0.name == name }) else { throw Failure("unknown op \"\(name)\"; try help") }
            return try op.run(self, req)
        }
    }

    // MARK: helpers

    func sheetIndex(_ a: Args) throws -> Int {
        guard let v = a["sheet"], !(v is NSNull) else { return controller.activeSheet }
        let sheets = controller.book.sheets
        if let n = v as? Int { guard n >= 1 && n <= sheets.count else { throw Failure("no sheet number \(n)") }; return n - 1 }
        if let s = v as? String {
            if let i = sheets.firstIndex(where: { $0.name.lowercased() == s.lowercased() }) { return i }
            throw Failure("no sheet named \"\(s)\"")
        }
        throw Failure("\"sheet\" is a name or a 1-based number")
    }

    /// Makes `a`'s sheet the active one for the op (the controller's edits all act on the active sheet).
    func activate(_ a: Args) throws {
        let i = try sheetIndex(a)
        if i != controller.activeSheet { controller.activeSheet = i }
    }

    func address(_ a: Args, _ key: String = "cell") throws -> CellAddress {
        guard let s = a[key] as? String, let c = CellAddress(s) else { throw Failure("\"\(key)\" is a cell like B3") }
        return c
    }

    func range(_ a: Args, _ key: String = "range") throws -> CellRange {
        guard let s = a[key] as? String else { throw Failure("\"\(key)\" is a range like A1:C9") }
        if let r = CellRange(s) { return r }
        if let c = CellAddress(s) { return CellRange(c) }
        throw Failure("\"\(key)\" is a range like A1:C9")
    }

    func cellJSON(_ ws: Worksheet, _ at: CellAddress) -> [String: Any] {
        let cell = ws.cells[at]
        var out: [String: Any] = [:]
        let value = cell?.value ?? .empty
        switch value {
        case .empty: out["value"] = NSNull()
        case .number(let n): out["value"] = n
        case .text(let t): out["value"] = t
        case .bool(let b): out["value"] = b
        case .error(let e): out["value"] = "\(e)"; out["error"] = true
        }
        if let cell, cell.isFormula { out["formula"] = cell.input }
        let code = controller.book.style(cell?.style ?? ws.defaultStyle(at: at)).numberFormat
        out["text"] = NumberFormat.display(value, code).text
        return out
    }

    // MARK: ops

    static let ops: [Op] = [
        Op(name: "open", args: "path", summary: "load an .xlsx (the session starts on one blank sheet)") { s, a in
            try s.open(try a.string("path")); return s.info()
        },
        Op(name: "info", args: "", summary: "the sheets (name, used range), the active sheet, the file path, unsaved edits") { s, _ in s.info() },
        Op(name: "save", args: "path?, pdf?", summary: "write the workbook as .xlsx (path defaults to the opened file); pdf also writes every sheet as a PDF") { s, a in
            try s.save(a)
        },
        Op(name: "addSheet", args: "name?", summary: "add a sheet at the end and make it active; name renames it", edits: true) { s, a in
            let depth = s.controller.undoDepth
            defer { s.controller.coalesceUndo(since: depth) }
            s.controller.addSheet()
            if let n = try a.optionalString("name") {
                guard s.controller.renameSheet(s.controller.activeSheet, n) else { throw Failure("cannot name the sheet \"\(n)\" (empty, taken, too long, or has : \\ / ? * [ ])") }
            }
            return s.info()
        },
        Op(name: "renameSheet", args: "sheet?, name", summary: "rename a sheet", edits: true) { s, a in
            let i = try s.sheetIndex(a); let n = try a.string("name")
            guard s.controller.renameSheet(i, n) else { throw Failure("cannot name the sheet \"\(n)\" (empty, taken, too long, or has : \\ / ? * [ ])") }
            return s.info()
        },
        Op(name: "selectSheet", args: "sheet", summary: "make a sheet the active one") { s, a in
            s.controller.activeSheet = try s.sheetIndex(a); return s.info()
        },
        Op(name: "deleteSheet", args: "sheet?", summary: "delete a sheet (the last one cannot go)", edits: true) { s, a in
            guard s.controller.book.sheets.count > 1 else { throw Failure("a workbook keeps at least one sheet") }
            s.controller.deleteSheet(try s.sheetIndex(a)); return s.info()
        },
        Op(name: "set", args: "cell?, values?, cells?, sheet?", summary: "type into cells as the user would: values is a 2D array placed from cell (default A1), or cells is {\"B2\": \"=SUM(A1:A9)\"}; text starting with = is a formula, numbers and TRUE/FALSE are read as typed. Reply lists errors", edits: true) { s, a in
            try s.set(a)
        },
        Op(name: "get", args: "range, sheet?", summary: "the cells of a range: rows of {value, formula?, text} (text is what the cell displays)") { s, a in
            let r = try s.range(a); try s.activate(a)
            let ws = s.controller.sheet
            guard (r.bottom - r.top + 1) * (r.right - r.left + 1) <= 10000 else { throw Failure("that is more than 10000 cells; ask for less") }
            var rows: [[[String: Any]]] = []
            for row in r.top ... r.bottom {
                rows.append((r.left ... r.right).map { s.cellJSON(ws, CellAddress(row: row, col: $0)) })
            }
            return ["range": a["range"] as? String ?? "", "cells": rows]
        },
        Op(name: "clear", args: "range, sheet?", summary: "Delete: empty the cells' contents, keeping their formats", edits: true) { s, a in
            let r = try s.range(a); try s.activate(a); s.controller.clearContents(r); return [:]
        },
        Op(name: "format", args: "range, sheet?, numberFormat?, bold?, italic?, underline?, strike?, color?, fill?, font?, size?, align?, vAlign?, wrap?, border?, style?",
           summary: "format cells: numberFormat is an Excel code (0.00, #,##0, 0%, yyyy-mm-dd, General, @); color and fill RRGGBB or none; align left/center/right/general; vAlign top/center/bottom; border all/none; style a built-in cell style name (Good, Bad, Heading 1, Currency…)", edits: true) { s, a in
            try s.format(a)
        },
        Op(name: "insert", args: "rows? | cols?, count?, sheet?", summary: "insert blank rows (before the 1-based row) or columns (before the letter or 1-based number)", edits: true) { s, a in
            try s.restructure(a, insert: true)
        },
        Op(name: "delete", args: "rows? | cols?, count?, sheet?", summary: "delete rows or columns, as insert; formulas that point at them follow Excel's rules", edits: true) { s, a in
            try s.restructure(a, insert: false)
        },
        Op(name: "size", args: "col? | row?, width?, height?, sheet?", summary: "column width (characters) or row height (points)", edits: true) { s, a in
            try s.activate(a)
            if let c = a["col"] {
                guard let w = try a.optionalDouble("width") else { throw Failure("col needs width") }
                s.controller.setColumnWidth(try s.column(c), w)
            } else if let r = a["row"] as? Int {
                guard let h = try a.optionalDouble("height"), r >= 1 else { throw Failure("row needs height") }
                s.controller.setRowHeight(r - 1, h)
            } else { throw Failure("give col (with width) or row (with height)") }
            return [:]
        },
        Op(name: "chart", args: "range, type?, title?, categoryTitle?, valueTitle?, sheet?", summary: "Insert > Chart from a range (first row and column as labels, as Excel guesses): type column, bar, line, pie, area, scatter, doughnut, radar… (default column). Reply: index of the new chart", edits: true) { s, a in
            try s.chart(a)
        },
        Op(name: "render", args: "out, sheet?, width?, height?, scale?", summary: "the sheet's grid as it shows on screen, written to out as PNG (the shell's own drawing, no window)") { s, a in
            try s.render(a)
        },
        Op(name: "undo", args: "", summary: "undo the last edit") { s, _ in s.controller.undo(); return s.info() },
        Op(name: "redo", args: "", summary: "redo what undo took back") { s, _ in s.controller.redo(); return s.info() },
    ]

    static let chartTypes: [String: ChartType] = {
        var m: [String: ChartType] = [:]
        for t in ChartType.allCases { m["\(t)".lowercased()] = t }
        return m
    }()

    // MARK: op bodies

    func info() -> Reply {
        let book = controller.book
        let sheets: [[String: Any]] = book.sheets.enumerated().map { i, ws in
            var d: [String: Any] = ["name": ws.name, "cells": ws.cells.count, "charts": ws.drawings.filter { if case .chart = $0.kind { return true }; return false }.count]
            let used = ws.cells.keys
            if let top = used.map(\.row).min(), let bottom = used.map(\.row).max(), let left = used.map(\.col).min(), let right = used.map(\.col).max() {
                d["used"] = "\(CellAddress(row: top, col: left).a1):\(CellAddress(row: bottom, col: right).a1)"
            }
            d["active"] = i == controller.activeSheet
            return d
        }
        var out: Reply = ["kind": "sheets", "sheets": sheets, "active": controller.sheet.name, "edited": controller.edits > 0]
        if let path { out["path"] = path }
        return out
    }

    func save(_ a: Args) throws -> Reply {
        guard let target = try a.optionalString("path") ?? path else { throw Failure("no path: pass \"path\"") }
        let data: Data
        do { data = try Xlsx.write(controller.book) } catch { throw Failure("cannot save: \(error)") }
        do { try data.write(to: URL(fileURLWithPath: target)) } catch { throw Failure("cannot write \(target): \(error)") }
        path = target
        controller.markSaved()
        var out: Reply = ["path": target, "bytes": data.count]
        if let pdf = try a.optionalString("pdf") {
            let grid = SheetGridState(headless: controller)
            var done: Bool? = nil
            Task { @MainActor in
                done = await grid.writePdf(to: pdf, title: ((target as NSString).lastPathComponent as NSString).deletingPathExtension, filePath: target, wholeBook: true, maxPages: 200)
            }
            let deadline = Date().addingTimeInterval(pdfExportSeconds())
            while done == nil && Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
            guard done == true else { throw Failure("the PDF did not finish") }
            out["pdf"] = pdf
        }
        return out
    }

    func set(_ a: Args) throws -> Reply {
        try activate(a)
        var items: [(CellAddress, String)] = []
        if let values = a["values"] {
            guard let grid = values as? [Any] else { throw Failure("\"values\" is a 2D array: [[1,2],[3,4]]") }
            let origin = a["cell"] == nil ? CellAddress(row: 0, col: 0) : try address(a)
            let rows: [[Any]] = grid.first is [Any] ? grid.compactMap { $0 as? [Any] } : [grid]
            for (r, row) in rows.enumerated() {
                for (c, v) in row.enumerated() {
                    guard let t = AgentWire.text(v) else { throw Failure("a value is a string, number or boolean") }
                    items.append((CellAddress(row: origin.row + r, col: origin.col + c), t))
                }
            }
        }
        if let cells = a["cells"] {
            guard let map = cells as? [String: Any] else { throw Failure("\"cells\" is {\"B2\": value}") }
            for key in map.keys.sorted() {
                guard let at = CellAddress(key) else { throw Failure("\"\(key)\" is not a cell") }
                guard let t = AgentWire.text(map[key]!) else { throw Failure("a value is a string, number or boolean") }
                items.append((at, t))
            }
        }
        guard !items.isEmpty else { throw Failure("give values (with cell) or cells") }
        guard items.allSatisfy({ $0.0.row < 1_048_576 && $0.0.col < CellAddress.maxCols }) else { throw Failure("that is off the sheet") }
        controller.setInputs(items)
        let ws = controller.sheet
        var errors: [[String: String]] = []
        for (at, _) in items {
            if case .error = ws.cells[at]?.value ?? .empty { errors.append(["cell": at.a1, "text": NumberFormat.display(ws.cells[at]!.value, "General").text]) }
        }
        var out: Reply = ["set": items.count]
        if !errors.isEmpty { out["errors"] = errors }
        return out
    }

    func format(_ a: Args) throws -> Reply {
        let r = try range(a); try activate(a)
        var edits: [(inout CellStyle) -> Void] = []
        if let n = try a.optionalString("numberFormat") { edits.append { $0.numberFormat = n } }
        for (key, apply) in [("bold", { (st: inout CellStyle, v: Bool) in st.bold = v }), ("italic", { $0.italic = $1 }),
                             ("underline", { $0.underline = $1 }), ("strike", { $0.strike = $1 }), ("wrap", { $0.wrap = $1 })] as [(String, (inout CellStyle, Bool) -> Void)] {
            if let v = try a.optionalBool(key) { edits.append { apply(&$0, v) } }
        }
        if a["color"] != nil { let c = a["color"] as? String == "none" ? nil : try AgentWire.rgb(a["color"], "color"); edits.append { $0.color = c } }
        if a["fill"] != nil { let c = a["fill"] as? String == "none" ? nil : try AgentWire.rgb(a["fill"], "fill"); edits.append { $0.fill = c } }
        if let f = try a.optionalString("font") { edits.append { $0.fontName = f } }
        if let z = try a.optionalDouble("size") { guard z >= 1 && z <= 409 else { throw Failure("size is 1 to 409 points") }; edits.append { $0.fontSize = z } }
        if let h = try a.optionalString("align") {
            guard let v = CellStyle.HAlign(rawValue: h) else { throw Failure("align is left, center, right or general") }
            edits.append { $0.hAlign = v }
        }
        if let h = try a.optionalString("vAlign") {
            guard let v = CellStyle.VAlign(rawValue: h) else { throw Failure("vAlign is top, center or bottom") }
            edits.append { $0.vAlign = v }
        }
        if let b = try a.optionalString("border") {
            switch b {
            case "all": edits.append { $0.borders.top = true; $0.borders.left = true; $0.borders.bottom = true; $0.borders.right = true }
            case "none": edits.append { $0.borders = CellStyle.Borders() }
            default: throw Failure("border is all or none")
            }
        }
        if let n = try a.optionalString("style") { edits.append { $0.namedStyle = n == "Normal" ? nil : n } }
        guard !edits.isEmpty else { throw Failure("nothing to change: give numberFormat, bold, fill…") }
        controller.setStyle({ st in for e in edits { e(&st) } }, range: r)
        return [:]
    }

    func column(_ v: Any) throws -> Int {
        if let n = v as? Int { guard n >= 1 && n <= CellAddress.maxCols else { throw Failure("no column \(n)") }; return n - 1 }
        if let s = v as? String, let c = CellAddress.columnIndex(Substring(s)) { return c }
        throw Failure("a column is a letter (C) or a 1-based number")
    }

    func restructure(_ a: Args, insert: Bool) throws -> Reply {
        try activate(a)
        let count = try a.optionalInt("count") ?? 1
        guard count >= 1 && count <= 10000 else { throw Failure("count is 1 to 10000") }
        if let r = a["rows"] {
            guard let n = r as? Int, n >= 1 else { throw Failure("rows is a 1-based row number") }
            if insert { controller.insert(.rows, at: n - 1, count: count) } else { controller.delete(.rows, at: n - 1, count: count) }
        } else if let c = a["cols"] {
            let i = try column(c)
            if insert { controller.insert(.cols, at: i, count: count) } else { controller.delete(.cols, at: i, count: count) }
        } else { throw Failure("give rows or cols") }
        return [:]
    }

    func chart(_ a: Args) throws -> Reply {
        let r = try range(a); try activate(a)
        let depth = controller.undoDepth
        defer { controller.coalesceUndo(since: depth) }
        let name = (try a.optionalString("type") ?? "column").lowercased()
        guard let type = Self.chartTypes[name] else { throw Failure("unknown chart type \"\(name)\"; one of: \(Self.chartTypes.keys.sorted().joined(separator: ", "))") }
        controller.select(range: r)
        let before = controller.sheet.drawings.count
        guard controller.insertChart(type), controller.sheet.drawings.count > before else { throw Failure("that range holds nothing to chart") }
        let index = controller.sheet.drawings.count - 1
        if a["title"] != nil || a["categoryTitle"] != nil || a["valueTitle"] != nil {
            controller.setChartTitles(index, title: try a.optionalString("title"), category: try a.optionalString("categoryTitle"), value: try a.optionalString("valueTitle"))
        }
        return ["chart": index, "sheet": controller.sheet.name]
    }

    func render(_ a: Args) throws -> Reply {
        let out = try a.string("out")
        let was = controller.activeSheet
        controller.activeSheet = try sheetIndex(a)
        defer { controller.activeSheet = was }
        let dir = try AgentWire.scratch("sheet")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = dir + "/Book.xlsx"
        do { try Xlsx.write(controller.book).write(to: URL(fileURLWithPath: file)) } catch { throw Failure("cannot stage the workbook: \(error)") }
        var spec: [String: Any] = ["app": "sheets", "open": file, "crop": "sheet-grid", "width": try a.optionalDouble("width") ?? 1100, "height": try a.optionalDouble("height") ?? 700]
        if let z = try a.optionalDouble("scale") { spec["scale"] = z }
        let png: Data
        do { png = try UIShot.shoot(spec) } catch let f as UIShot.Failure { throw Failure(f.message) }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { throw Failure("cannot write \(out): \(error)") }
        let px = ImageAttachment.headerPixelSize(png)
        return ["out": out, "width": px?.width ?? 0, "height": px?.height ?? 0]
    }

    static func help() -> String { AgentWire.help("Sheets agent: one JSON request per line, {\"op\": ..., ...}.", ops) }
    static func opsJSON() -> String { AgentWire.opsJSON(ops) }
}
#endif
