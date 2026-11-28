// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Print and PDF: the active sheet's used area, cut into pages the way
// Excel cuts it — Letter portrait with its Normal margins unless the
// file's page setup says otherwise, columns and rows never split, pages
// numbered down then over, no gridlines or headings unless asked. Each
// page is the grid's own region painter in printing mode (one pixel per
// point, no headers or panes), so a page shows exactly what the screen
// shows, charts and pictures included.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

struct SheetPrintSetup: Equatable {
    var paper = Size(612, 792)          // Letter, in points
    var landscape = false
    /// Excel's Normal margins: 0.7 in at the sides, 0.75 in top and bottom.
    var left = 50.4, right = 50.4, top = 54.0, bottom = 54.0
    /// `pageSetup@scale`, in percent.
    var scale = 100.0
    /// Fit to this many pages wide / tall (0: as many as it takes), when
    /// the sheet asks to fit (`sheetPr/pageSetUpPr@fitToPage`).
    var fitWidth: Int? = nil
    var fitHeight: Int? = nil
    var gridlines = false
    /// `printOptions@headings`: the column letters and row numbers print
    /// too, along the top and left of every page.
    var headings = false
    var centerHorizontally = false
    var centerVertically = false
    /// `pageMargins@header`/`@footer`: the header's top and the footer's
    /// bottom, from the paper's edge. Excel's Normal: 0.3 in.
    var headerMargin = 21.6, footerMargin = 21.6
    var headerFooter = HeaderFooter()
    /// `pageSetup@blackAndWhite`.
    var blackAndWhite = false
    /// `pageSetup@cellComments`: Page Setup > Sheet > Comments and notes.
    var notes = NotesPrint.none
    /// `pageSetup@pageOrder="overThenDown"`.
    var overThenDown = false
    /// `pageSetup@firstPageNumber`, when `useFirstPageNumber` is set.
    var firstPageNumber = 1
    /// Manual page breaks: the rows (columns) a new page starts on,
    /// zero-based as cells are one-based (`<brk id=…>`).
    var rowBreaks: Set<Int> = []
    var colBreaks: Set<Int> = []

    var pageSize: Size { landscape ? Size(paper.height, paper.width) : paper }
    /// The page's width between its side margins.
    var printableWidth: Double { max(36, pageSize.width - left - right) }

    /// The setup a sheet's file carried, from the elements kept as written.
    static func read(_ ws: Worksheet) -> SheetPrintSetup {
        var s = SheetPrintSetup()
        func node(_ name: String) -> XNode? {
            ws.keptElements.first { $0.name == name }.flatMap { XNode.parse(Data($0.text.utf8)) }
        }
        if let m = node("pageMargins") {
            func inch(_ k: String, _ d: Double) -> Double { (Double(m[k] ?? "") ?? d / 72) * 72 }
            // (A left margin no narrower than eight printer dots: at "0"
            // Excel's cells and frame stand 0.96 pt in from the paper's
            // edge — 49609's, lo-tdf131575's, lo-autofilter-colors' and
            // lo-tdf145054's, where ours stood at it. A top margin of 0
            // is 0.)
            s.left = max(0.96, inch("left", s.left)); s.right = inch("right", s.right)
            s.top = inch("top", s.top); s.bottom = inch("bottom", s.bottom)
            s.headerMargin = inch("header", s.headerMargin); s.footerMargin = inch("footer", s.footerMargin)
        }
        // (xsd:boolean: "true" as well as "1" — LibreOffice writes the first.)
        func yes(_ v: String?) -> Bool { v == "1" || v == "true" }
        let fit = yes(node("sheetPr")?.child("pageSetUpPr")?["fitToPage"])
        if let p = node("pageSetup") {
            // Windows' paper numbers (DMPAPER_*): Letter, Tabloid, Legal,
            // Executive, A3, A4 (and A4 Small), A5, B4 and B5 (JIS), A6, Statement,
            // Folio, Quarto, 10x14, 11x17 and Note.
            let papers: [Int: Size] = [1: Size(612, 792), 2: Size(612, 792), 3: Size(792, 1224), 5: Size(612, 1008),
                                       7: Size(522, 756), 8: Size(841.89, 1190.55), 9: Size(595.28, 841.89),
                                       10: Size(595.28, 841.89), 11: Size(419.53, 595.28), 12: Size(728.5, 1031.81),
                                       13: Size(515.91, 728.5), 70: Size(297.64, 419.53),
                                       6: Size(396, 612), 14: Size(612, 936), 15: Size(609.45, 779.53), 16: Size(720, 1008),
                                       17: Size(792, 1224), 18: Size(612, 792)]
            // (With usePrinterDefaults set false Excel takes the printer's paper,
            // not the sheet's: nine of the corpus say A4 that way and print Letter.)
            let printers = p["usePrinterDefaults"] == "false" || p["usePrinterDefaults"] == "0"
            if !printers, let n = Int(p["paperSize"] ?? ""), let size = papers[n] {
                // (The printer's paper is whole dots of its 600 dpi: A4 is 4961 x 7016, 595.2 x 841.92 pt,
                // not 595.28 x 841.89 — Excel's A4 page holds the room 28 rows of 121 and 5 of 133 dots fill.)
                s.paper = Size((size.width * 600 / 72).rounded() * 72 / 600, (size.height * 600 / 72).rounded() * 72 / 600)
            }
            s.landscape = p["orientation"] == "landscape"
            if let v = Double(p["scale"] ?? ""), v >= 10, v <= 400 { s.scale = v }
            s.overThenDown = p["pageOrder"] == "overThenDown"
            s.blackAndWhite = yes(p["blackAndWhite"])
            s.notes = NotesPrint(rawValue: p["cellComments"] ?? "") ?? .none
            if p["useFirstPageNumber"] == "1" || p["useFirstPageNumber"] == "true" { s.firstPageNumber = Int(p["firstPageNumber"] ?? "") ?? 1 }  // (Set and unnumbered: page 1, the schema's default.)
            if fit {
                s.fitWidth = Int(p["fitToWidth"] ?? "") ?? 1
                s.fitHeight = Int(p["fitToHeight"] ?? "") ?? 1
            }
        } else if fit {
            s.fitWidth = 1; s.fitHeight = 1
        }
        if let o = node("printOptions") {
            s.gridlines = o["gridLines"] == "1" || o["gridLines"] == "true"
            s.headings = o["headings"] == "1" || o["headings"] == "true"
            s.centerHorizontally = yes(o["horizontalCentered"])
            s.centerVertically = yes(o["verticalCentered"])
        }
        if let h = node("headerFooter") { s.headerFooter = HeaderFooter.read(h) }
        func breaks(_ name: String) -> Set<Int> {
            Set((node(name)?.kids("brk") ?? []).compactMap { Int($0["id"] ?? "") })
        }
        s.rowBreaks = breaks("rowBreaks"); s.colBreaks = breaks("colBreaks")
        return s
    }
}

/// One printed page: the columns and rows it shows.
/// A number handed back from an async job.
final class SheetJobBox<T> { var value: T; init(_ v: T) { value = v } }

struct SheetPage: Equatable {
    var cols: [Int]
    var rows: [Int]
}

enum SheetPrintLayout {
    /// What prints: from A1 — Excel's pages start there however far in
    /// the first cell is — to the last cell holding a value or a visible
    /// format (fill or border), widened to take in drawings.
    static func usedArea(_ ws: Worksheet, book: Workbook) -> CellRange? {
        var top = Int.max, left = Int.max, bottom = -1, right = -1
        func take(_ row: Int, _ col: Int) {
            top = min(top, row); left = min(left, col); bottom = max(bottom, row); right = max(right, col)
        }
        // (A cell in a hidden row or column is not there to print, and does
        // not stretch the sheet to where it is.)
        // (A far corner that lands on the edge of hidden columns walks on
        // through all of them to the sheet's last: the drawing ends at the
        // last visible column before them, as Excel's pages do. pt-734a1b506b's
        // Índice, hidden J to XFD, made 200 blank pages.)
        func hiddenBack(_ c: Int) -> Int {
            var c = c
            while c > 0, ws.isColHidden(c) { c -= 1 }
            return c
        }
        for (a, c) in ws.cells where !ws.isRowHidden(a.row) && !ws.isColHidden(a.col) {
            if !c.value.isEmpty { take(a.row, a.col); continue }
            let st = book.style(c.style)
            if st.fill != nil || st.borders != CellStyle.Borders() { take(a.row, a.col) }
        }
        // What an array formula spills into its neighbours is there to print
        // as much as a cell's own value.
        for (a, v) in ws.spilled where !v.isEmpty { take(a.row, a.col) }
        // A merged area is something to print though its cells are empty:
        // Excel gives a sheet of nothing but merges its page.
        for m in ws.merges {
            // (One that runs to the sheet's last row is a whole-column merge, the counterpart: it prints down the rows in use, over the
            // columns it spans: ar-9da079ade9's H1:AW1048576 is four blank pages across in Excel's print.)
            if m.bottom == CellAddress.maxRows - 1, m.right != CellAddress.maxCols - 1, m.cols <= 1000,
               (m.left ... m.right).contains(where: { !ws.isColHidden($0) }) {
                take(m.top, m.left); take(m.top, m.right); continue
            }
            guard m.area <= 100_000 else { continue }
            // (Not one that is wholly in hidden rows or columns.)
            guard (m.top ... m.bottom).contains(where: { !ws.isRowHidden($0) }),
                  (m.left ... m.right).contains(where: { !ws.isColHidden($0) }) else { continue }
            // (One that runs to the sheet's last column is a whole-row merge,
            // like a row formatted as a whole: it prints across the columns
            // in use, not the 16,384 it spans: es-3837fc2e1e's A2:XFD2 made
            // two hundred blank pages where Excel prints one.)
            if m.right == CellAddress.maxCols - 1 { take(m.top, m.left); take(m.bottom, m.left); continue }
            take(m.top, m.left); take(m.bottom, m.right)
        }
        // A drawing prints whole, however it is anchored: every cell its
        // frame touches — the one its far corner only reaches the edge of
        // too, which is the cell Excel's anchor names for that corner.
        for d in ws.drawings where !d.hidden && !d.screenOnly {
            var f = ws.frame(d.anchor)
            // (A straight line lying along a row or column has no height or width, and still prints
            // where it lies, so its far end reaches the next cell: 0453e2c911's title rule ends at
            // column C's edge, and Excel's second page is that one rule.)
            var isLine = false
            if case .shape(let shape) = d.kind, SheetShape.lineGeometries.contains(shape.geometry) { isLine = true }
            guard isLine ? max(f.width, f.height) > 0 : f.width > 0 && f.height > 0 else { continue }
            // A turned shape covers what its turned outline covers, which is
            // not what its anchor spans.
            if case .shape(let shape) = d.kind, shape.rotation != 0 {
                let r = shape.unturned(Rect.fromLTWH(f.x, f.y, f.width, f.height))
                let a = shape.rotation * .pi / 180
                let w = abs(r.width * cos(a)) + abs(r.height * sin(a)), h = abs(r.width * sin(a)) + abs(r.height * cos(a))
                f = (max(0, r.center.dx - w / 2), max(0, r.center.dy - h / 2), w, h)
            }
            let a = ws.marker(x: f.x, y: f.y), b = ws.marker(x: f.x + f.width, y: f.y + f.height)
            take(a.row, a.col); take(b.row, hiddenBack(b.col))
        }
        for o in ws.objects where !o.screenOnly {
            let f = ws.frame(o.anchor)
            guard f.width > 0, f.height > 0 else { continue }
            let a = ws.marker(x: f.x, y: f.y), b = ws.marker(x: f.x + f.width, y: f.y + f.height)
            take(a.row, a.col); take(b.row, b.col)
        }
        // A table prints whole in its style's fills and rules, empty or not
        // (lo-TableEmptyHeaders: one empty header row, a table to row 16,
        // and Excel's page is all sixteen rows of it).
        for t in ws.tables where t.style != nil {
            take(t.ref.top, t.ref.left); take(t.ref.bottom, t.ref.right)
        }
        // A row formatted as a whole (a fill or borders on the row itself)
        // prints across the columns in use, cells or no cells.
        for r in ws.rowAttrs.keys {
            guard let s = ws.rowStyle(r) else { continue }
            let st = book.style(s)
            if st.fill != nil || st.borders != CellStyle.Borders() {
                top = min(top, r); bottom = max(bottom, r)
                // Across the row's span, the cells it has no record of take
                // the row's format; a visible one prints (FormatConditionTests'
                // row 1 to H, where lo-user_defined_function's rows record
                // every cell of theirs in their own formats).
                if let c = ws.rowSpanGaps[r]?.last(where: { !ws.isColHidden($0) }) { right = max(right, c) }
            }
        }
        guard bottom >= 0 else { return nil }
        return CellRange(top: 0, left: 0, bottom: bottom, right: max(0, right))
    }

    /// The sheet's print areas and repeated titles, from the file's
    /// built-in names (`_xlnm.Print_Area`, `_xlnm.Print_Titles`).
    /// An area that starts inside the repeated title rows prints from their first: ko-c8b9b7d29d's A2:L16 under titles
    /// $1:$3 has Excel's row 1 above row 2 on its one page, once.
    static func areaTop(_ top: Int, titleRows: ClosedRange<Int>?) -> Int {
        guard let t = titleRows, t.lowerBound < top, top <= t.upperBound else { return top }
        return t.lowerBound
    }

    static func printNames(_ book: Workbook, sheet: Int) -> (areas: [CellRange], titleRows: ClosedRange<Int>?, titleCols: ClosedRange<Int>?) {
        var areas: [CellRange] = []
        var rows: ClosedRange<Int>? = nil, cols: ClosedRange<Int>? = nil
        for n in book.fileNames where n.localSheet == sheet {
            // (Split at the commas outside a quoted sheet name: pt-8f96d7d880's 'VI.Zał., VII.Oświadcz'!$A$1:$AM$91 is one area, not two
            // refs that fail to parse, which printed the sheet's whole used range in 16 pages for Excel's 3.)
            var parts: [Substring] = []
            do {
                var quoted = false, start = n.text.startIndex
                for i in n.text.indices {
                    if n.text[i] == "'" { quoted.toggle() }
                    else if n.text[i] == ",", !quoted { parts.append(n.text[start..<i]); start = n.text.index(after: i) }
                }
                parts.append(n.text[start...])
            }
            for part in parts {
                // (A name that is INDIRECT of a cell holding the area's text: de-48adcf794a's Formblatt 5 and 6, "$A$1:$AE$21".)
                var part = part
                if part.hasPrefix("INDIRECT("), part.hasSuffix(")"),
                   case .ref(let c)? = try? Formula.parse("=" + part.dropFirst(9).dropLast()), c.isCell,
                   let si = c.sheet.flatMap({ book.sheet(named: $0) }) ?? Optional(sheet),
                   si < book.sheets.count, let row = c.start.row, let col = c.start.col,
                   case .text(let t)? = book.sheets[si].cells[CellAddress(row: row, col: col)]?.value {
                    part = Substring(t)
                }
                guard let e = try? Formula.parse("=" + part), case .ref(let r) = e else { continue }
                let end = r.end ?? r.start
                if n.name == "_xlnm.Print_Area" {
                    // (A file that names the same area twice prints it once.)
                    if !areas.contains(r.range) { areas.append(r.range) }
                } else if n.name == "_xlnm.Print_Titles" {
                    if r.start.col == nil, let a = r.start.row, let b = end.row { rows = min(a, b) ... max(a, b) }
                    if r.start.row == nil, let a = r.start.col, let b = end.col { cols = min(a, b) ... max(a, b) }
                }
            }
        }
        return (areas, rows, cols)
    }

    /// Cut `area` into pages. `width`/`height` give a column's or row's
    /// size in points (0 for hidden). Returns the pages, down then over
    /// (over then down when the setup says so), and the scale they print
    /// at. A manual break starts a page whatever room is left.
    /// `titleWidth`/`titleHeight`: the repeated title columns and rows, in
    /// points, kept free on every page — on every page that starts after
    /// them, given `titleColsEnd`/`titleRowsEnd` (the last title column or
    /// row): a page that shows them as its own does not repeat them, and
    /// has only `headWidth`/`headHeight` (the printed headings) kept free.
    /// lo-tdf113271's first page holds row 1, its title, once: 42 rows
    /// under it, as every page has, where ours kept room for it twice.
    /// A repeated title block whose last row has a thick bottom border stands
    /// 8 printer dots taller on the pages after the first of a fitted sheet
    /// (ja-f96922b5cf: Excel's rows start 0.96 pt below ours, 59 rows to a page
    /// where ours held 60).
    static func titleGap(_ ws: Worksheet, _ rows: ClosedRange<Int>?, _ setup: SheetPrintSetup) -> Double {
        guard let r = rows?.upperBound, setup.fitWidth != nil || setup.fitHeight != nil else { return 0 }
        return ["1", "true"].contains(ws.rowAttrs[r]?["thickBot"] ?? "") ? 8.0 * 72 / 600 : 0
    }

    static func pages(area: CellRange, setup: SheetPrintSetup, titleWidth: Double = 0, titleHeight: Double = 0,
                      titleColsEnd: Int? = nil, titleRowsEnd: Int? = nil, titleGap: Double = 0, headWidth: Double = 0, headHeight: Double = 0,
                      width: (Int) -> Double, height: (Int) -> Double) -> (pages: [SheetPage], scale: Double) {
        let page = setup.pageSize
        let availW0 = max(36, page.width - setup.left - setup.right)
        let availH0 = max(36, page.height - setup.top - setup.bottom)
        let cols = (area.left ... area.right).filter { width($0) > 0 }
        let rows = (area.top ... area.bottom).filter { height($0) > 0 }
        guard !cols.isEmpty, !rows.isEmpty else { return ([], 1) }
        var s = setup.scale / 100
        if setup.fitWidth != nil || setup.fitHeight != nil {
            // Fit only ever shrinks, never past 10%, as Excel's.
            s = 1
            let totalW = cols.reduce(0) { $0 + width($1) }, totalH = rows.reduce(0) { $0 + height($1) }
            if let n = setup.fitWidth, n > 0 { s = min(s, availW0 * Double(n) / (totalW + titleWidth * Double(n))) }
            // Excel holds the title rows on every page, the first too, so the first page's rows (which include them) count them twice (fit-titles lab, Excel 2026-11-23, 12 sheets of 1 page: rows x dots <= page less 8 dots). With 2 pages it is 3 times (fr-c8df50734c: 92%, not 94%), so 2n-1: two measurements, n=1 and n=2.
            if let n = setup.fitHeight, n > 0 { s = min(s, availH0 * Double(n) / (totalH + titleHeight * Double(2 * n - 1))) }
            // Excel's fit is a whole percent, the largest at which the pages
            // asked for hold everything.
            s = max(0.1, (s * 100).rounded(.down) / 100)
        }
        func bands(_ items: [Int], _ size: (Int) -> Double, _ avail: Double, _ breaks: Set<Int>,
                   own: (end: Int?, room: Double), wholeDots: Bool = false) -> [[Int]] {
            var out: [[Int]] = [[]]
            var used = 0.0
            // (The room of a band that starts on or before the last title.)
            func room(_ first: Int) -> Double { own.end.map { first <= $0 } ?? false ? own.room : avail }
            for i in items {
                // (A fitted sheet's rows are whole dots at the scale, as they are
                // drawn: en-667ad9b0a5's 15 pt rows at 34% are 42 dots, 5.04 pt,
                // 100 to a page in Excel where unrounded 5.1 held 98. Not yet with
                // repeated title rows: other-041c26c70a's, 114 pt of mixed heights,
                // fit its pages' rows exactly unrounded and one over rounded.)
                let w = wholeDots ? (size(i) * s * 600 / 72).rounded() * 72 / 600 : size(i) * s
                if let first = out[out.count - 1].first, used + w > room(first) + 0.01 || breaks.contains(i) { out.append([]); used = 0 }
                out[out.count - 1].append(i)
                used += w
            }
            return out
        }
        var colBands: [[Int]] = [], rowBands: [[Int]] = []
        while true {
            let availW = max(18, availW0 - titleWidth * s), availH = max(18, availH0 - titleHeight * s - titleGap)
            // (Fitting ignores manual breaks: they are for the unfitted sheet. Not
            // the rows' where the pages tall are left automatic (fitToHeight 0):
            // pt-84f1d99f8e's break after row 41 is a page in Excel's print.)
            let fitting = setup.fitWidth != nil || setup.fitHeight != nil
            // (Columns leave the same at a page's side: a lab of 230-dot columns
            // fits 18 with 12 dots to spare, 17 with 6 or none.)
            let side = 8.0 * 72 / 600
            colBands = bands(cols, width, availW - side, fitting ? [] : setup.colBreaks,
                             own: (titleColsEnd, max(18, availW0 - headWidth * s) - side))
            // (A page's rows leave 8 of the printer's dots free at its foot:
            // labs of 100-dot rows on 5,700 dots of room, Excel 16, 2026-10-16
            // — 57 rows fit with 8 dots to spare and not with 7, nor exactly.
            // lo-tdf113271's pages after the first, 5 dots short of that, hold
            // a row fewer than ours did.)
            let foot = 8.0 * 72 / 600
            rowBands = bands(rows, height, availH - foot, fitting && setup.fitHeight != 0 ? [] : setup.rowBreaks,
                             own: (titleRowsEnd, (fitting && (setup.fitHeight ?? 0) > 0 ? availH : max(18, availH0 - headHeight * s)) - foot), wholeDots: fitting)
            // (A manual break's page that holds only hidden rows is still a page, blank
            // but for its header and footer, ahead of the visible ones that follow:
            // ja-5563bee92c's rows 1-75, hidden, between breaks after 15, 30, 45, 60
            // and 75, are five blank pages in Excel's print before the first month.)
            if !(fitting && setup.fitHeight != 0), !setup.rowBreaks.isEmpty, let lastShown = rowBands.last?.first {
                let bounds = [area.top] + setup.rowBreaks.filter { $0 > area.top && $0 <= area.bottom }.sorted()
                var empties: [Int] = []
                for (k, start) in bounds.enumerated() where start < lastShown {
                    let end = (k + 1 < bounds.count ? bounds[k + 1] : area.bottom + 1) - 1
                    if !rows.contains(where: { $0 >= start && $0 <= end }) { empties.append(start) }
                }
                for start in empties.reversed() {
                    let at = rowBands.firstIndex(where: { ($0.first ?? Int.max) > start }) ?? rowBands.count
                    rowBands.insert([], at: at)
                }
            }
            // Rows and columns do not split, so the arithmetic's scale can
            // still be a page over: a percent less until it is not.
            let over = (setup.fitWidth.map { $0 > 0 && colBands.count > $0 } ?? false)
                || (setup.fitHeight.map { $0 > 0 && rowBands.count > $0 } ?? false)
            guard over, s > 0.1 else { break }
            s = max(0.1, s - 0.01)
        }
        var pages: [SheetPage] = []
        if setup.overThenDown {
            for rb in rowBands { for cb in colBands { pages.append(SheetPage(cols: cb, rows: rb)) } }
        } else {
            for cb in colBands { for rb in rowBands { pages.append(SheetPage(cols: cb, rows: rb)) } }
        }
        return (pages, s)
    }
}

extension SheetGridState {
    /// The active sheet as PDF pages — or, with `wholeBook`, every visible
    /// sheet in tab order, as Excel's "Entire Workbook" prints: one job,
    /// its pages numbered and counted across the sheets. False when there
    /// is nothing to print or the file could not be written. `maxPages`
    /// stops a runaway sheet (the rendering gate's cap).
    @MainActor
    func writePdf(to path: String, title: String, filePath: String? = nil,
                  wholeBook: Bool = false, selection: CellRange? = nil, maxPages: Int? = nil,
                  pages only: [Int]? = nil, countOnly: SheetJobBox<Int>? = nil,
                  deliver: ((Data) -> Void)? = nil) async -> Bool {
        let c = controller
        let book = c.book
        let savedSheet = c.activeSheet
        let savedX = scrollX, savedY = scrollY
        printing = true
        defer {
            printing = false
            _clearReachMemo()
            printRowScale = 0
            printSetScaled = false; printNoFit = false
            printColumnMax = 0
            printMono = false
            if c.activeSheet != savedSheet { c.activeSheet = savedSheet }
            scrollX = savedX; scrollY = savedY
        }
        /// One sheet's part of the job: what it prints and how it is cut.
        struct Part {
            var sheet: Int
            var setup: SheetPrintSetup
            var names: (areas: [CellRange], titleRows: ClosedRange<Int>?, titleCols: ClosedRange<Int>?)
            var jobs: [(pages: [SheetPage], scale: Double)]
            /// "At end of sheet": the notes pages after the sheet's.
            var notePages: [[(label: String, text: String, bold: Bool)]] = []
        }
        var parts: [Part] = []
        let indices = wholeBook ? book.sheets.indices.filter { !book.sheets[$0].hidden } : [savedSheet]
        for si in indices {
            if c.activeSheet != si { c.activeSheet = si }
            let ws = c.sheet
            if ws.isChartSheet {
                // A chart sheet is one page, its chart filling it.
                guard ws.drawings.contains(where: { $0.isChart && !$0.hidden }) else { continue }
                var setup = SheetPrintSetup.read(ws)
                if !ws.keptElements.contains(where: { $0.name == "pageSetup" && $0.text.containsSubstring("orientation=") }) { setup.landscape = true }
                parts.append(Part(sheet: si, setup: setup, names: ([], nil, nil), jobs: [([SheetPage(cols: [], rows: [])], 1)]))
                continue
            }
            guard var used = SheetPrintLayout.usedArea(ws, book: book) else { continue }
            // Text running over empty cells prints to its end, as Excel's does:
            // the columns it crosses are part of what prints.
            for (a, cell) in ws.cells where cell.value.isText {
                guard let reach = textReach(a, cell, ws: ws, book: book) else { continue }
                used.left = min(used.left, reach.lowerBound); used.right = max(used.right, reach.upperBound)
            }
            let names = SheetPrintLayout.printNames(book, sheet: si)
            // A print area prints instead of the used one (each of several on
            // its own pages); it stops where the sheet does going down, and
            // going across only when it is whole rows: StructuredRefs-lots-
            // with-lookups' List!A5:L121 is fitted to its width with the empty
            // K and L, at Excel's 65% where ours left them out and made 75%.
            // (Fitted to a number of pages tall, the area is the whole height
            // that is fitted, empty rows too: lo-tdf148820's A1:I35 is
            // Excel's 74%, where the used rows alone gave 91%. A print area
            // runs to its own last row, empty rows too, unless it is whole
            // columns: fr-6f58bbeee7's A1:M152 over a sheet used to 144 is a
            // fifth row band in Excel's print; blank pages at the end are
            // dropped below as before.)
            let setup = SheetPrintSetup.read(ws)
            let fitsTall = (setup.fitHeight ?? 0) > 0
            // "Print selection": the chosen cells, in place of the print area and the used area.
            var areas = (selection != nil && !wholeBook && si == savedSheet) ? [selection!] : names.areas.isEmpty ? [used] : names.areas.map { a in
                CellRange(top: SheetPrintLayout.areaTop(a.top, titleRows: names.titleRows), left: a.left, bottom: fitsTall || a.bottom < CellAddress.maxRows - 1 ? a.bottom : min(a.bottom, max(a.top, used.bottom)),
                          right: a.right == CellAddress.maxCols - 1 ? max(a.left, used.right) : a.right)
            }
            await _preloadPictures(ws)
            printRowScale = setup.fitWidth == nil && setup.fitHeight == nil ? setup.scale / 100 : 0
            printNoFit = setup.fitWidth == nil && setup.fitHeight == nil
            printSetScaled = setup.fitWidth == nil && setup.fitHeight == nil && setup.scale < 100
            printPct = Double(setup.scale)
            printMono = setup.blackAndWhite
            printColumnMax = setup.fitWidth == nil && setup.fitHeight == nil ? setup.printableWidth / (setup.scale / 100) : 0
            let ca = cols, ra = rows   // in points while printing
            // (Text running on past the last used column prints on a page of its
            // own, as far as it runs: Excel's pt-ab21143732, the Indice of one
            // column of 677 pt, cut to the page's 494, has the tails of its
            // longer lines on two more pages, where ours stopped at the column.)
            if names.areas.isEmpty, selection == nil, setup.fitWidth == nil, areas.count == 1 {
                var right = areas[0].right
                for (a, cell) in ws.cells where cell.value.isText && a.row >= areas[0].top && a.row <= areas[0].bottom && a.col <= areas[0].right {
                    if let reach = textReach(a, cell, ws: ws, book: book) { right = max(right, reach.upperBound) }
                }
                areas[0].right = min(right, CellAddress.maxCols - 1)
            }
            let head = _headingSize(setup, lastRow: areas.map(\.bottom).max() ?? 0)
            let titleH = (names.titleRows.map { $0.reduce(0) { $0 + ra.size($1) } } ?? 0) + head.height
            let titleW = (names.titleCols.map { $0.reduce(0) { $0 + ca.size($1) } } ?? 0) + head.width
            // Every area's pages first: page numbers and the count run across
            // all of them.
            let jobs = areas.map { area -> (pages: [SheetPage], scale: Double) in
                let job = SheetPrintLayout.pages(area: area, setup: setup, titleWidth: titleW, titleHeight: titleH,
                                                 titleColsEnd: names.titleCols?.upperBound, titleRowsEnd: names.titleRows?.upperBound,
                                                 titleGap: SheetPrintLayout.titleGap(ws, names.titleRows, setup),
                                                 headWidth: head.width, headHeight: head.height,
                                                 width: { ca.size($0) }, height: { ra.size($0) })
                // (With titles repeating, no page is blank: Excel prints them all.)
                if names.titleRows != nil || names.titleCols != nil { return job }
                return (_withoutTrailingBlanks(job.pages, ws: ws, book: book, overThenDown: setup.overThenDown, styledBlanks: !names.areas.isEmpty, usedRows: names.areas.isEmpty ? nil : used.top ... used.bottom), job.scale)
            }
            parts.append(Part(sheet: si, setup: setup, names: names, jobs: jobs,
                              notePages: setup.notes == .atEnd ? _noteSheetPages(ws, setup: setup, pitch: rows.def) : []))
        }
        let pageCount = parts.reduce(0) { $0 + $1.notePages.count + $1.jobs.reduce(0) { $0 + $1.pages.count } }
        guard pageCount > 0 else { return false }
        if let countOnly { countOnly.value = pageCount; return true }
        func paint() -> [PdfDocument.Page] {
            var out: [PdfDocument.Page] = []
            for part in parts {
                if let maxPages, out.count >= maxPages { break }
                if c.activeSheet != part.sheet { c.activeSheet = part.sheet }
                _paintPart(sheet: part.sheet, setup: part.setup, names: part.names, jobs: part.jobs, notePages: part.notePages, pageCount: pageCount,
                           title: title, filePath: filePath, maxPages: maxPages, into: &out)
            }
            return out
        }
        var out = paint()
        #if os(WASI)
        // In the browser a face is fetched when text first asks for it, and
        // a header or footer is laid out only here: chart-bartest-stroke's
        // "Times New Roman" footer went out in the fallback sans. Painted
        // again once the faces it asked for are in.
        if await PdfExport.fontsArrived() { out = paint() }
        #endif
        // Chosen pages (1-based, in the order asked, a page twice when copies are wanted).
        if let only { out = only.compactMap { out.indices.contains($0 - 1) ? out[$0 - 1] : nil } }
        return PdfDocument.write(to: path, pages: out, title: title, author: PdfExport.authorName(), deliver: deliver)
    }

    /// The pages without the blank ones Excel leaves out: those after the
    /// last page that has anything on it — a value, a fill or border, a
    /// merged area, a drawing, text running in from a neighbour. A blank
    /// page between printed ones stays, and the first always does.
    private func _withoutTrailingBlanks(_ pages: [SheetPage], ws: Worksheet, book: Workbook, overThenDown: Bool, styledBlanks: Bool = false, usedRows: ClosedRange<Int>? = nil) -> [SheetPage] {
        guard pages.count > 1 else { return pages }
        // Each row and column to the band it prints in.
        var rowBands: [[Int]] = [], colBands: [[Int]] = []
        for p in pages {
            if !rowBands.contains(p.rows) { rowBands.append(p.rows) }
            if !colBands.contains(p.cols) { colBands.append(p.cols) }
        }
        var rowBand: [Int: Int] = [:], colBand: [Int: Int] = [:]
        for (i, b) in rowBands.enumerated() { for r in b { rowBand[r] = i } }
        for (i, b) in colBands.enumerated() { for c in b { colBand[c] = i } }
        var filled: Set<[Int]> = []   // [row band, column band]
        func fill(_ range: CellRange) {
            let rs = Set((range.top ... range.bottom).compactMap { rowBand[$0] }), cs = Set((range.left ... range.right).compactMap { colBand[$0] })
            for r in rs { for c in cs { filled.insert([r, c]) } }
        }
        for (a, cell) in ws.cells {
            guard let r = rowBand[a.row], let c = colBand[a.col] else { continue }
            if !cell.value.isEmpty {
                filled.insert([r, c])
                if cell.value.isText, let reach = textReach(a, cell, ws: ws, book: book) {
                    fill(CellRange(top: a.row, left: reach.lowerBound, bottom: a.row, right: reach.upperBound))
                }
            } else if cell.style != 0 {
                let st = book.style(cell.style)
                // (Inside a print area a blank cell of any style of its own is in the used range: xls-20af187900's
                // area A1:X20 with a column break at V has Excel print the page of V1:V4, blank but for a font.)
                if st.fill != nil || st.borders != CellStyle.Borders() || (styledBlanks && st != book.style(0)) { filled.insert([r, c]) }
            }
        }
        for (a, v) in ws.spilled where !v.isEmpty { fill(CellRange(top: a.row, left: a.col, bottom: a.row, right: a.col)) }
        // (A row formatted as a whole is on every page across it.)
        for row in ws.rowAttrs.keys {
            guard let r = rowBand[row], let style = ws.rowStyle(row) else { continue }
            let st = book.style(style)
            if st.fill != nil || st.borders != CellStyle.Borders() { for c in colBands.indices { filled.insert([r, c]) } }
        }
        // (A column formatted as a whole, fill or border, is on every row band of its page inside a print area:
        // ja-32063d7d28's grey columns B to AC under a print area to row 60 are Excel's second page, rows past the data.)
        if styledBlanks {
            for (c, band) in colBand {
                guard let style = ws.colStyle(c) else { continue }
                let st = book.style(style)
                if st.fill != nil || st.borders != CellStyle.Borders() { for r in rowBands.indices { filled.insert([r, band]) } }
            }
        }
        for m in ws.merges {
            if m.area <= 100_000 { fill(m); continue }
            // (A whole-column merge is on the pages of the rows in use, over its columns.)
            if m.bottom == CellAddress.maxRows - 1, m.cols <= 1000, let lastRow = rowBand.keys.max() { fill(CellRange(top: m.top, left: m.left, bottom: max(m.top, lastRow), right: m.right)) }
        }
        func cover(_ anchor: SheetAnchor, line: Bool = false) {
            let f = ws.frame(anchor)
            guard line ? max(f.width, f.height) > 0 : f.width > 0 && f.height > 0 else { return }
            let a = ws.marker(x: f.x, y: f.y), b = ws.marker(x: f.x + f.width, y: f.y + f.height)
            fill(CellRange(top: a.row, left: a.col, bottom: b.row, right: b.col))
        }
        for d in ws.drawings where !d.hidden && !d.screenOnly {
            var isLine = false
            if case .shape(let shape) = d.kind, SheetShape.lineGeometries.contains(shape.geometry) { isLine = true }
            cover(d.anchor, line: isLine)
        }
        for o in ws.objects where !o.screenOnly { cover(o.anchor) }
        // (Inside a print area, a page whose rows lie within the sheet's used rows is printed even if the
        // area holds nothing there: en-7e987a08ce's A1:A86 with its text in column B is six pages in Excel.)
        if let ur = usedRows { for r in rowBands.indices where rowBands[r].contains(where: { ur.contains($0) }) { for c in colBands.indices { filled.insert([r, c]) } } }
        // Only from the end: a blank page with a printed one after it stays.
        var kept = pages
        while kept.count > 1, let last = kept.last,
              let r = rowBands.firstIndex(of: last.rows), let c = colBands.firstIndex(of: last.cols), !filled.contains([r, c]) {
            kept.removeLast()
        }
        return kept
    }

    /// The room printed headings take: a default row's height above the
    /// cells, and to their left the row numbers' digits (three at least)
    /// and 0.42 of the default font's size, in the default font's — Excel's
    /// own strip, 23.4 pt wide in Verdana 10, 16.7 in Arial 8
    /// (lo-tdf131575), 17.1 in Microsoft Sans Serif 8.25 (49609), where
    /// three digits and two thirds of one made 16.2 and 16.6. Nothing when
    /// the sheet prints none.
    private func _headingSize(_ setup: SheetPrintSetup, lastRow: Int) -> Size {
        guard setup.headings else { return Size(0, 0) }
        let book = controller.book
        let size = book.defaultFontSize ?? 11
        let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: size, bold: book.defaultFontBold)
        return Size(Double(max(3, String(lastRow + 1).count)) * m.digit + 0.42 * size, m.defaultRow)
    }

    /// The active sheet's pages, appended to `out`.
    private func _paintPart(sheet: Int, setup: SheetPrintSetup,
                            names: (areas: [CellRange], titleRows: ClosedRange<Int>?, titleCols: ClosedRange<Int>?),
                            jobs: [(pages: [SheetPage], scale: Double)], notePages: [[(label: String, text: String, bold: Bool)]] = [], pageCount: Int,
                            title: String, filePath: String?, maxPages: Int?, into out: inout [PdfDocument.Page]) {
        let c = controller
        let ws = c.sheet, book = c.book
        if ws.isChartSheet {
            _paintChartSheet(ws, setup: setup, pageCount: pageCount, title: title, filePath: filePath, maxPages: maxPages, into: &out)
            return
        }
        // (A fitted sheet's rows are whole dots at the scale its pages came
        // out at, as a scaled one's are: lo-tdf58243's 30.75 pt rows step
        // 15.12 at 51% in Excel's print, 126 dots, where ours, unrounded,
        // stepped 15.18 and stood 1.2 low by its page's foot.)
        printRowScale = setup.fitWidth == nil && setup.fitHeight == nil ? setup.scale / 100 : jobs.count == 1 ? jobs[0].scale : 0
        printNoFit = setup.fitWidth == nil && setup.fitHeight == nil
            printSetScaled = setup.fitWidth == nil && setup.fitHeight == nil && setup.scale < 100
            printPct = Double(setup.scale)
        printMono = setup.blackAndWhite
        printColumnMax = setup.fitWidth == nil && setup.fitHeight == nil ? setup.printableWidth / (setup.scale / 100) : 0
        let ca = cols, ra = rows   // in points while printing
        let titleRows = names.titleRows.map { Array($0).filter { ra.size($0) > 0 } } ?? []
        let titleCols = names.titleCols.map { Array($0).filter { ca.size($0) > 0 } } ?? []
        let titleH = titleRows.reduce(0) { $0 + ra.size($1) }, titleW = titleCols.reduce(0) { $0 + ca.size($1) }
        let head = _headingSize(setup, lastRow: jobs.flatMap { $0.pages }.compactMap { $0.rows.last }.max() ?? 0)
        let size = setup.pageSize
        // (Excel prints its gridlines black.)
        let colors = _Colors(ink: Color(0xFF000000), paper: Color(0xFFFFFFFF), grid: Color(0xFF000000), showGrid: setup.gridlines)
        let charts = ws.drawings.map { d -> Chart? in
            if case .chart(let sc) = d.kind { return c.liveChart(sc) }
            return nil
        }
        var fields = HeaderFooterText.Fields(pages: pageCount, file: title, sheet: ws.name,
                                             path: filePath.map { $0.deletingLastPathComponent } ?? "")
        let hfStyle = book.style(0)
        let hfFont = GridTextStyle(family: OfficeFonts.sheetFace(book.fontName(hfStyle)),
                                   size: book.fontSize(hfStyle), color: Int64(0xFF000000))
        let rtl = ws.viewAttrs["rightToLeft"] == "1" || ws.viewAttrs["rightToLeft"] == "true"
        for (pages, s) in jobs {
            printTextScale = s
            defer { printTextScale = 0 }
            for page in pages {
                if let maxPages, out.count >= maxPages { return }
                // (A page of hidden rows only: the header and footer, no cells.)
                if page.rows.isEmpty, !page.cols.isEmpty {
                    let recorder = NativePictureRecorder()
                    let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, size.width, size.height))
                    fields.page = setup.firstPageNumber + out.count
                    _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: hfFont, size: size, scale: s, ws: ws, pictures: true)
                    _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: hfFont, size: size, scale: s, ws: ws)
                    out.append(PdfDocument.Page(picture: recorder.endRecording(), width: size.width, height: size.height))
                    continue
                }
                guard let c0 = page.cols.first, let c1 = page.cols.last, let r0 = page.rows.first, let r1 = page.rows.last else { continue }
                // Titles repeat on pages that do not already show them.
                let tRows = titleRows.last.map { r0 > $0 } ?? false ? titleRows : []
                let tCols = titleCols.last.map { c0 > $0 } ?? false ? titleCols : []
                let tx = (tCols.isEmpty ? 0 : titleW) + head.width, ty = (tRows.isEmpty ? 0 : titleH + SheetPrintLayout.titleGap(ws, names.titleRows, setup) / s) + head.height
                let bandW = ca.start(c1) + ca.size(c1) - ca.start(c0) + tx
                let bandH = ra.start(r1) + ra.size(r1) - ra.start(r0) + ty
                let recorder = NativePictureRecorder()
                let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, size.width, size.height))
                // (The header's pictures lie under the cells: they show through the unfilled ones.)
                _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: hfFont, size: size, scale: s, ws: ws, pictures: true)
                // (The cells four printer dots, 0.48 pt, in from the margins
                // and down from them, the drawings not: Excel's first fills
                // at (+0.48, +0.48) from ours in 140 of the 210 workbooks
                // whose page 1 has one — any face, any size; those that
                // were not had a drawing first, which stood where ours did.
                // Not along an axis the page is centred on: there ours stood
                // where Excel's did, or 0.4 right — AverageTaxRates', Tables'
                // and lo-tdf58243's pages, centred, 2.8, 1.8 and 1.8% worse
                // for it, where simple-monthly-budget's, centred across
                // only, came 0.48 nearer down. Across a centred page the
                // cells stand as far the other way: Excel centres them as if
                // 0.96 wider, from its left — the first fills of eleven such
                // pages, at any scale (lo-bnc762542's 36%, 45544's 100%),
                // 0.24 to 0.55 pt left of where plain centring put ours.)
                let inset = 0.48
                // (Down a centred page likewise, as if 0.96 taller: AverageTaxRates'
                // rules, centred both ways, stand 0.48 above plain centring's.)
                // (Excel's first rule stands 5 x (1 - scale) printer dots right of the margin, 0 at 100%: the column lab of 2026-11-23, six scales, rules at 420 421 421 422 422 423 dots; the cells' text stands 4 dots further in than it did when the rules stood 4 dots right.)
                let insetX = setup.centerHorizontally ? -inset - 0.48 : 0.6 * (1 - s), insetY = setup.centerVertically ? -inset : inset
                var ox = setup.left + insetX, oy = setup.top + insetY
                let availW = size.width - setup.left - setup.right, availH = size.height - setup.top - setup.bottom
                if setup.centerHorizontally { ox += max(0, (availW - bandW * s) / 2) }
                // (A right-to-left sheet's page starts at the right margin: Excel's p1 and p3 stand 34 and 127 pt right of a left-set page.)
                else if rtl { ox += max(0, availW - bandW * s) }
                if setup.centerVertically { oy += max(0, (availH - bandH * s) / 2) }
                canvas.save()
                canvas.translate(ox, oy)
                canvas.scale(s, s)
                /// One block of rows and columns with its top-left at (x, y).
                func band(_ rs: [Int], _ cs: [Int], _ x: Double, _ y: Double) {
                    guard let br0 = rs.first, let br1 = rs.last, let bc0 = cs.first, let bc1 = cs.last else { return }
                    scrollX = ca.start(bc0) - x
                    scrollY = ra.start(br0) - y
                    let clip = Rect.fromLTWH(x, y, ca.start(bc1) + ca.size(bc1) - ca.start(bc0), ra.start(br1) + ra.size(br1) - ra.start(br0))
                    if rtl {
                        printMirror = (x, clip.width, bc0)
                    }
                    defer { printMirror = nil }
                    let view = CellRange(top: br0, left: bc0, bottom: br1, right: bc1)
                    var covered: Set<CellAddress> = []
                    var merges: [CellRange] = []
                    for m in ws.merges where m.intersects(view) && m.area <= 100_000 {
                        merges.append(m)
                        for rr in m.top ... m.bottom { for cc in m.left ... m.right where !(rr == m.top && cc == m.left) {
                            covered.insert(CellAddress(row: rr, col: cc))
                        } }
                    }
                    canvas.save()
                    canvas.clipRect(clip)
                    _paintRegion(canvas, rows: rs, cols: cs, clip: clip, ws: ws, book: book, merges: merges, covered: covered, colors: colors)
                    for (i, d) in ws.drawings.enumerated() {
                        let r = drawingRect(d.anchor).shift(Offset(-insetX / s, -insetY / s))
                        // (Nor one set not to print: chart-tdf140489's "Tip"
                        // callout, which the pages' extent already left out.)
                        guard r.overlaps(clip), !d.hidden, !d.screenOnly else { continue }
                        _paintDrawing(canvas, d, chart: charts[i], in: r, theme: book.chartTheme, ws: ws)
                    }
                    if setup.notes == .asDisplayed { _paintPrintedNotes(canvas, ws, book, clip: clip, shift: Offset(-insetX / s, -insetY / s)) }
                    canvas.save()
                    canvas.translate(-insetX / s, -insetY / s)
                    _paintObjects(canvas, ws, clip: clip.shift(Offset(insetX / s, insetY / s)))
                    canvas.restore()
                    canvas.restore()
                }
                band(tRows, tCols, head.width, head.height)
                band(tRows, page.cols, tx, head.height)
                band(page.rows, tCols, head.width, ty)
                band(page.rows, page.cols, tx, ty)
                if setup.headings {
                    // The strips: a ruled cell per column and per row, its
                    // letter or number centred across it and at its foot,
                    // in the default font (NumberFormatTests' "2" at the
                    // foot of its 26 pt row, where ours stood in the middle)
                    // — set as a centred cell's text is, at a cell's foot
                    // and four printer dots right of the middle: the
                    // headings of twelve workbooks stood 0.6 to 2 pt lower
                    // in their own style, where their cells' text was on
                    // Excel's baselines.
                    let rule = Paint()
                    rule.style = .stroke
                    rule.strokeWidth = 0.96   // eight printer dots, as Excel rules its headings
                    rule.color = Color(0xFF000000)
                    let headStyle = _textStyle(book.style(0), color: nil, ink: Color(0xFF000000))
                    let centre = 4 * 72 / 600 * scale / s
                    // (The column letters four dots lower again: 0.5 to 0.7 pt
                    // over Excel's in Verdana, Arial and Calibri, where the
                    // row numbers were on its baselines.)
                    func label(_ text: String, in r: Rect, drop: Double = 0) {
                        canvas.drawRect(r, rule)
                        let tp = texts.painter(text, headStyle)
                        canvas.save()
                        canvas.clipRect(r)
                        tp.paint(canvas, Offset(r.left + (r.width - tp.width) / 2 + centre, r.bottom - tp.height - 1 + drop))
                        canvas.restore()
                    }
                    canvas.drawRect(Rect.fromLTWH(0, 0, head.width, head.height), rule)
                    var x = head.width
                    for col in tCols + page.cols {
                        label(CellAddress.columnName(col), in: Rect.fromLTWH(x, 0, ca.size(col), head.height), drop: centre)
                        x += ca.size(col)
                    }
                    var y = head.height
                    for row in tRows + page.rows {
                        label(String(row + 1), in: Rect.fromLTWH(0, y, head.width, ra.size(row)))
                        y += ra.size(row)
                    }
                }
                if setup.headings || setup.gridlines {
                    // A frame round all of it, eight printer dots inside its
                    // edge at any scale (DateFormatTests' black right and
                    // foot, where ours ended in a gridline; lo-tdf100034's
                    // gridlines alone, lo-tdf167019's at 85%).
                    let frame = Paint()
                    frame.style = .stroke
                    frame.strokeWidth = 0.96 / s
                    frame.color = Color(0xFF000000)
                    let h = frame.strokeWidth / 2
                    canvas.drawRect(Rect.fromLTRB(h, h, bandW - h, bandH - h), frame)
                }
                canvas.restore()
                fields.page = setup.firstPageNumber + out.count
                _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: hfFont, size: size, scale: s, ws: ws)
                out.append(PdfDocument.Page(picture: recorder.endRecording(), width: size.width, height: size.height))
            }
        }
        // The notes pages, with the sheet's header and footer, numbered on.
        let pitch = rows.def
        for lines in notePages {
            if let maxPages, out.count >= maxPages { return }
            let recorder = NativePictureRecorder()
            let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, size.width, size.height))
            fields.page = setup.firstPageNumber + out.count
            _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: hfFont, size: size, scale: 1, ws: ws, pictures: true)
            _paintNoteSheet(canvas, ws, lines, setup: setup, book: book, pitch: pitch)
            _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: hfFont, size: size, scale: 1, ws: ws)
            out.append(PdfDocument.Page(picture: recorder.endRecording(), width: size.width, height: size.height))
        }
    }

    /// A chart sheet's page: the chart between the margins, in from them
    /// by as much as the drawing stands in from the sheet's corner (Excel's
    /// 2.7 pt), landscape unless the sheet says otherwise.
    private func _paintChartSheet(_ ws: Worksheet, setup: SheetPrintSetup, pageCount: Int, title: String, filePath: String?,
                                  maxPages: Int?, into out: inout [PdfDocument.Page]) {
        if let maxPages, out.count >= maxPages { return }
        guard let d = ws.drawings.first(where: { $0.isChart && !$0.hidden }), case .chart(let sc) = d.kind else { return }
        let book = controller.book
        let size = setup.pageSize
        var inset = 0.0
        if case .absolute(let x, _, _, _) = d.anchor { inset = min(18, max(0, x)) }
        var r = Rect.fromLTRB(setup.left + inset, setup.top + inset, size.width - setup.right - inset, size.height - setup.bottom - inset)
        // (Excel prints a chart sheet's chart at the size its drawing states, from the margins plus its position: 47813, 56557,
        // 60255, lo-tdf107586, WithChartSheet's frames are the extents to 0.1 pt, even past the right margin.)
        if case .absolute(let x, let y, let w, let h) = d.anchor, w > 0, h > 0 {
            r = Rect.fromLTWH(setup.left + x, setup.top + y, w, h)
        }
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, size.width, size.height))
        _paintDrawing(canvas, d, chart: controller.liveChart(sc), in: r, theme: book.chartTheme)
        var fields = HeaderFooterText.Fields(pages: pageCount, file: title, sheet: ws.name,
                                             path: filePath.map { $0.deletingLastPathComponent } ?? "")
        fields.page = setup.firstPageNumber + out.count
        let st = book.style(0)
        let font = GridTextStyle(family: OfficeFonts.sheetFace(book.fontName(st)), size: book.fontSize(st), color: Int64(0xFF000000))
        _paintHeaderFooter(canvas, setup: setup, fields: fields, position: out.count + 1, base: font, size: size, ws: ws)
        out.append(PdfDocument.Page(picture: recorder.endRecording(), width: size.width, height: size.height))
    }

    /// The page's header along the top margin and footer along the bottom:
    /// left, centre and right sections between the side margins. `position`
    /// is the page's place in the job, from 1, which picks the first/even
    /// variant; `fields.page` is the number printed.
    private func _paintHeaderFooter(_ canvas: any Canvas, setup: SheetPrintSetup, fields: HeaderFooterText.Fields,
                                    position: Int, base: GridTextStyle, size: Size, scale: Double = 1, ws: Worksheet? = nil, pictures: Bool = false) {
        let hf = setup.headerFooter
        guard !hf.isEmpty else { return }
        let k = hf.scaleWithDoc ? scale : 1
        var base = base
        base.size *= k
        func span(_ runs: [HeaderFooterText.Run]) -> TextSpan {
            TextSpan(children: runs.map { r in
                var st = base
                st.bold = r.style.bold; st.italic = r.style.italic
                st.underline = r.style.underline; st.strike = r.style.strike
                if let n = r.style.size { st.size = n * k }
                if let f = r.style.family { st.family = OfficeFonts.sheetFace(f) }
                if let c = r.style.color { st.color = c }
                return TextSpan(text: r.text, style: st.flutter)
            }, style: base.flutter)
        }
        let inL = hf.alignWithMargins ? setup.left : 54.9, inR = hf.alignWithMargins ? setup.right : 54.9
        let innerW = size.width - inL - inR
        func paint(_ text: String, top: Double?, bottom: Double?) {
            guard !text.isEmpty else { return }
            let sections = HeaderFooterText.parse(text)
            if pictures {
            // A picture (`&G`) stands in its section on the margin's line:
            // a header's from the header margin down, a footer's up to the
            // footer margin (ar-82457ecd08: 196.5 x 106.5 pt, centred, its
            // top 21.6 = the header margin, in Excel's print).
            for i in Set(sections.pictures) {
                let key = (i == 0 ? "L" : i == 1 ? "C" : "R") + (top != nil ? "H" : "F")
                guard let pic = ws?.headerPictures[key] else { continue }
                // (Its height follows the picture's own proportions from the
                // width: Excel's print 108.5 high for the VML's 106.5.)
                let w = pic.width * k
                let h = _image(pic.path, pic.data).map { w * Double($0.height) / Double($0.width) } ?? pic.height * k
                let x = i == 0 ? inL : i == 1 ? inL + (innerW - w) / 2 : size.width - inR - w
                let y = top ?? (bottom! - h)
                _paintPicture(canvas, pic.path, pic.data, in: Rect.fromLTWH(x, y, w, h))
            }
                return
            }
            for (i, items) in [sections.left, sections.center, sections.right].enumerated() where !items.isEmpty {
                // A line break inside a section starts a new line, each aligned
                // on its own (lo-tdf124525's footer, lo-tdf58243's centre).
                var lines: [[HeaderFooterText.Run]] = [[]]
                for r in HeaderFooterText.runs(items, fields: fields) {
                    let parts = r.text.replacingAll("\r", with: "").split(separator: "\n", omittingEmptySubsequences: false)
                    for (j, part) in parts.enumerated() {
                        if j > 0 { lines.append([]) }
                        if !part.isEmpty { var rr = r; rr.text = String(part); lines[lines.count - 1].append(rr) }
                    }
                }
                // Blank lines at either end are not drawn (lo-tdf124525's
                // "&L\nGrSA 6.0\nGenerado...\n" is two lines in Excel's print).
                while let f = lines.first, f.isEmpty, lines.count > 1 { lines.removeFirst() }
                while let l = lines.last, l.isEmpty, lines.count > 1 { lines.removeLast() }
                var painters: [TextPainter] = []
                for line in lines {
                    let tp = TextPainter(text: span(line.isEmpty ? [HeaderFooterText.Run(text: " ", style: HeaderFooterText.RunStyle())] : line),
                                         textAlign: i == 0 ? .left : i == 1 ? .center : .right, textDirection: .ltr)
                    tp.layout(minWidth: 0, maxWidth: .infinity)
                    painters.append(tp)
                }
                let total = painters.reduce(0) { $0 + $1.height }
                // Excel's header stands 1.2 pt below its margin's line, its
                // footer 1.75 above: on the first pages of the corpus a header
                // at Times 12 is 12.18 under the header margin (ours 11.0),
                // Arial 9.96 10.14 (ours 9.0); a footer's baseline 4.64 over
                // the footer margin at Times 12 (ours 3.05), 3.92 at Arial
                // 9.96 (2.05), 4.8 at Calibri 11.04 (3.0).
                var y = top.map { $0 + 1.2 } ?? (bottom! - total - 1.75)
                for tp in painters {
                    let x = i == 0 ? inL : i == 1 ? inL + (innerW - tp.width) / 2 : size.width - inR - tp.width
                    tp.paint(canvas, Offset(x, y))
                    y += tp.height
                    tp.dispose()
                }
            }
        }
        paint(hf.header(page: position), top: setup.headerMargin, bottom: nil)
        paint(hf.footer(page: position), top: nil, bottom: size.height - setup.footerMargin)
    }

    /// Decode every picture first: a page records what is decoded now.
    /// Awaited, not started and polled for: an export waits exactly as
    /// long as the decode takes, and not at all for one that failed.
    @MainActor
    private func _preloadPictures(_ ws: Worksheet) async {
        var pictures: [(String, Data)] = ws.drawings.compactMap { d in
            if case .picture(let key, let data) = d.kind { return (key, data) }
            return nil
        }
        pictures += ws.headerPictures.values.map { ($0.path, $0.data) }
        pictures += ws.objects.compactMap { o in
            if case .preview(let key, let data) = o.kind { return (key, data) }
            return nil
        }
        for (key, data) in pictures {
            // A metafile is played, not decoded — but the bitmaps it draws are.
            if let played = _metafile(key, data) {
                for bitmap in played.bitmaps { await _decodeNow(bitmap.id, bitmap.data) }
            } else {
                await _decodeNow(key, data)
            }
        }
    }
}

/// Page Setup > Sheet > Comments and notes, as `pageSetup@cellComments` writes it.
enum NotesPrint: String, CaseIterable {
    case none, atEnd, asDisplayed
    var label: String {
        switch self {
        case .none: return "None"
        case .atEnd: return "At end of sheet"
        case .asDisplayed: return "As displayed on sheet"
        }
    }
}

// Page Setup > Sheet > Comments and notes (X-NT-2). Measured against Excel's
// print of lab xnt2 (Calibri 11 book, notes with no font of their own).
extension SheetGridState {
    /// The lines of a note's text, the author's heading ("Ada:") marked bold.
    static func noteLines(_ n: SheetNote) -> [(text: String, bold: Bool)] {
        // (Split on scalars: "\r\n" is one Character, so splitting the String on "\n" misses it.)
        let lines = n.text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0.filter { $0 != "\r" })) }
        return lines.enumerated().map { i, l in (l, i == 0 && !n.author.isEmpty && l == n.author + ":") }
    }

    /// The notes' font: the book's default (Excel's notes in the lab carry none of their own).
    func _noteFont(_ book: Workbook, bold: Bool = false) -> GridTextStyle {
        let st = book.style(0)
        var f = GridTextStyle(family: OfficeFonts.sheetFace(book.fontName(st)), size: book.fontSize(st), color: Int64(0xFF000000))
        f.bold = bold
        return f
    }

    /// One line of a note, set as a cell's text is at the foot of a default row from `top` (Excel's notes page and
    /// boxes step one printed default row, 14.52 pt for Calibri 11, each line's baseline 10.56 under its top as the
    /// cells' are under theirs).
    func _noteLine(_ canvas: any Canvas, _ ws: Worksheet, _ book: Workbook, _ text: String, _ style: GridTextStyle, x: Double, top: Double, pitch: Double, right: Bool = false) {
        let tp = texts.painter(text, style)
        tp.paint(canvas, Offset(right ? x - tp.width : x, _footTop(book.style(0), book, ws, row: 0, tp, bottom: top + pitch)))
    }

    /// "As displayed": the shown notes' boxes over the band (every note's with Show All Notes), each at its anchor,
    /// pale yellow (#FFFFE1) in a 0.75 pt black rule, its connector a hairline to the cell's top-right corner ending
    /// in a black arrowhead 5.7 pt long and 5.4 wide (Excel's is a picture of one). `shift` is where the band's drawings stand from its cells.
    func _paintPrintedNotes(_ canvas: any Canvas, _ ws: Worksheet, _ book: Workbook, clip: Rect, shift: Offset) {
        let all = book.showComments == "commIndAndComment"
        let pitch = rows.def
        for n in ws.notes {
            guard let a = n.at, n.shown || all, let anchor = n.box else { continue }
            let box = drawingRect(anchor).shift(shift)
            let corner = drawingRect(.oneCell(from: SheetMarker(col: a.col + 1, colOff: 0, row: a.row, rowOff: 0), width: 0, height: 0)).topLeft
            // (The tip on the cell's own corner, which does not shift with the drawings.)
            let tip = corner
            guard box.overlaps(clip) || clip.contains(tip) else { continue }
            let p = Paint()
            p.style = .stroke
            p.color = Color(0xFF000000)
            p.strokeWidth = 0.14
            // The connector from the box's top-left corner, its arrowhead's tip on the cell's corner.
            let from = box.topLeft
            let dx = tip.dx - from.dx, dy = tip.dy - from.dy, len = (dx * dx + dy * dy).squareRoot()
            if len > 4 {
                let ux = dx / len, uy = dy / len, head = 5.7, half = 2.7
                let base = Offset(tip.dx - ux * head, tip.dy - uy * head)
                canvas.drawLine(from, base, p)
                let tri = Path()
                tri.moveTo(tip.dx, tip.dy)
                tri.lineTo(base.dx - uy * half, base.dy + ux * half)
                tri.lineTo(base.dx + uy * half, base.dy - ux * half)
                tri.close()
                let f = Paint()
                f.style = .fill
                f.color = Color(0xFF000000)
                canvas.drawPath(tri, f)
            }
            let fill = Paint()
            fill.style = .fill
            fill.color = Color(0xFFFFFFE1)
            canvas.drawRect(box, fill)
            p.strokeWidth = 0.75
            canvas.drawRect(box, p)
            // The text 15 printer dots in and 3 down from the box's corner, clipped to the box.
            canvas.save()
            canvas.clipRect(box)
            var top = box.top + 3 * 72 / 600
            for l in Self.noteLines(n) {
                _noteLine(canvas, ws, book, l.text, _noteFont(book, bold: l.bold), x: box.left + 15 * 72 / 600, top: top, pitch: pitch)
                top += pitch
                if top > box.bottom { break }
            }
            canvas.restore()
        }
    }

    /// "At end of sheet": every note in reading order (hidden ones too), in pages of lines: "Cell:" and its
    /// address, "Comment:" and the note's first line, its further lines below, a blank line between notes.
    /// Labels bold and set right to 48 pt in from the left margin, the values 2.54 pt past that.
    func _noteSheetPages(_ ws: Worksheet, setup: SheetPrintSetup, pitch: Double) -> [[(label: String, text: String, bold: Bool)]] {
        let notes = ws.notes.filter { $0.at != nil }.sorted { ($0.at!.row, $0.at!.col) < ($1.at!.row, $1.at!.col) }
        guard !notes.isEmpty, pitch > 0 else { return [] }
        let perPage = max(1, Int(((setup.pageSize.height - setup.top - setup.bottom) / pitch).rounded(.down)))
        var pages: [[(label: String, text: String, bold: Bool)]] = [[]]
        for n in notes {
            var entry: [(label: String, text: String, bold: Bool)] = [("Cell:", n.at!.a1, false)]
            for (i, l) in Self.noteLines(n).enumerated() { entry.append((i == 0 ? "Comment:" : "", l.text, false)) }
            // (A note never splits across pages; the blank line after it may fall off the page's foot.)
            if !pages[pages.count - 1].isEmpty, pages[pages.count - 1].count + entry.count > perPage { pages.append([]) }
            pages[pages.count - 1] += entry
            if pages[pages.count - 1].count < perPage { pages[pages.count - 1].append(("", "", false)) }
        }
        return pages
    }

    func _paintNoteSheet(_ canvas: any Canvas, _ ws: Worksheet, _ lines: [(label: String, text: String, bold: Bool)], setup: SheetPrintSetup, book: Workbook, pitch: Double) {
        var top = setup.top
        let x = setup.left + 48
        for l in lines {
            if !l.label.isEmpty { _noteLine(canvas, ws, book, l.label, _noteFont(book, bold: true), x: x, top: top, pitch: pitch, right: true) }
            if !l.text.isEmpty { _noteLine(canvas, ws, book, l.text, _noteFont(book, bold: l.bold), x: x + 2.54, top: top, pitch: pitch) }
            top += pitch
        }
    }
}
