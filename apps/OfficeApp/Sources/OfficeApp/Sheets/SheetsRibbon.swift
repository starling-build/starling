// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The ribbon's tabs for a workbook: Home (clipboard, font, alignment,
// number, editing), Insert, Formulas, Data and View. Each button acts on
// the selection through the workbook's controller; the few that need the
// grid (the clipboard, starting a formula in the editor) go through
// `WorkbookController.onCommand`, which the shell points at the grid.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// What the ribbon asks of the grid.
enum SheetCommand {
    case cut, copy, paste, pasteSpecial, formatPainter
    case symbol                    // Insert → Symbol: the shared picker
    case startFormula(String)      // "=SUM(" into the editor, the selection's range filled in
    case zoom(Double)
    case toggleSplit               // View → Split: four panes at the active cell, or none
    case toggleGridlines
    case status(String)
    case cellsDialog(insert: Bool)   // Insert / Delete Cells…
    case sizeDialog(SizeKind)        // Row Height…, Column Width…, Default Width…
    case conditionalFormat         // Home → Conditional Formatting
    case conditionalRules          // Home → Conditional Formatting → Manage Rules
    case dataValidation            // Data → Data Validation
    case consolidate               // Data → Consolidate
    case fillSeries                // Home → Fill → Series
    case flashFill                 // Home → Fill → Flash Fill (Ctrl+E): Excel's message when it finds no pattern
    case goToSpecial               // Home → Find & Select → Go To Special
    case scenarioManager           // Data → What-If Analysis → Scenario Manager
    case chartTitles(Int)          // Chart Design → Edit Titles
    case dataTable                 // Data → What-If Analysis → Data Table
    case chartSeries(Int)          // Chart Design → Select Data
    case chartColors(Int)          // Chart Design → Format Data Series
    case chartAxis(Int)            // Chart Design → Axis Options
    case chartLabels(Int)          // Chart Design → Add Chart Element → Data Labels
    case chartForm(ChartFormKind)  // Insert → Charts: Stock or Bubble, asking for the data the chart lacks
    case sparklineDialog(SparklineGroup.Kind?)   // Insert → Sparklines: make them, or (nil) change the ones under the active cell
    case goalSeek                  // Data → What-If Analysis → Goal Seek
    case insertFunction            // Formulas → Insert Function (Shift+F3, the formula bar's fx)
    case removeDuplicates          // Data → Remove Duplicates
    case cellStyleDialog(String?)  // Home → Cell Styles → New Cell Style… (nil), or Modify… the named style
    case mergeStyles               // Home → Cell Styles → Merge Styles…
    case textToColumns             // Data → Text to Columns
    case subtotal                  // Data → Subtotal
    case sortDialog                // Data → Sort…
    case insertPivotTable          // Insert → PivotTable
    case insertSlicer              // Insert → Slicer: pick the fields of the table or pivot at the active cell
    case pivotFieldSettings        // PivotTable Analyze → Field Settings: the value field, or the grouping of the row field, under the active cell
    case pivotChangeSource         // PivotTable Analyze → Change Data Source
    case editLinks                 // Data → Edit Links: the workbooks this one links to
    case slicerSettings            // Slicer → Slicer Settings: the selected slicer's caption, header, sorting… (one dialog)
    case tableDialog               // Insert → Table: create one, or the options of the table at the cell
    case columnFilter(col: Int, kind: String, table: Int? = nil)   // a filter dropdown's Number/Text/Date/Colour Filters…
    case nameManager               // Formulas → Name Manager
    case formatCells(tab: Int)     // Home → Borders → More Borders… (the Format Cells dialog on a tab)
    case moreColors(fill: Bool)    // Home → Fill Color / Font Color → More Colors… (a colour by hex or RGB)
    case moreShapeColor(line: Bool) // Shape Format → Shape Fill / Shape Outline → More Colors…
    case moreLineColor             // Home → Borders → Line Color → More Colors… (the border pen's colour)
    case createNames               // Formulas → Create from Selection
    case useName(String)           // Formulas → Use in Formula: the name into the formula being typed
    case protectSheetDialog        // Review → Protect Sheet / Unprotect Sheet
    case protectWorkbookDialog     // Review → Protect Workbook / Unprotect Workbook
    case pageSetup                 // Layout → Page Setup: the dialog
    case insertPicture             // Insert → Pictures: choose an image file and place it
    case altText                   // Insert → Alt Text: the selected picture's description
    case editNote                  // Review → New/Edit Note: the editor beside the active cell
    case newComment                // Review → New Comment: a thread on the active cell, or a reply to its thread
    case showComments              // Review → Show Comments: the Comments pane, on or off
}

extension Ribbon {
    func sheetsGroups(_ fluent: FluentThemeData) -> [Widget]? {
        guard let wb = session.workbook else { return nil }
        switch tab {
        case .home: return _sheetsHome(wb, fluent)
        case .insert: return [_tablesGroup(wb, fluent), _illustrationsGroup(wb, fluent), _chartsGroup(wb, fluent), _sparklinesGroup(wb, fluent), _filtersGroup(wb, fluent), _functionsGroup(wb, fluent), _symbolsGroup(wb, fluent)]
        case .formulas: return [_autoSumGroup(wb, fluent), _functionsGroup(wb, fluent), _namesGroup(wb, fluent)]
        case .data: return [_sortGroup(wb, fluent), _dataToolsGroup(wb, fluent), _outlineGroup(wb, fluent)]
        case .draw: return _sheetsDrawGroups(wb, fluent)
        case .layout: return [_pageSetupGroup(wb, fluent), _scaleToFitGroup(wb, fluent), _sheetOptionsGroup(wb, fluent)]
        case .view: return [_sheetsZoomGroup(wb, fluent)]
        case .review: return [_commentsGroup(wb, fluent), _notesGroup(wb, fluent), _protectGroup(wb, fluent)]
        case .slicer: return _slicerGroups(wb, fluent)
        case .pivotAnalyze: return _pivotAnalyzeGroups(wb, fluent)
        case .sparkline: return _sparklineGroups(wb, fluent)
        case .pivotDesign: return _pivotDesignGroups(wb, fluent)
        case .shapeFormat: return _shapeFormatGroups(wb, fluent)
        case .chartDesign: return _chartDesignGroups(wb, fluent)
        default: return nil
        }
    }

    private func _sheetsHome(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        let st = wb.style(at: wb.active)
        let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72]
        let family = wb.book.fontName(st)
        let size = wb.book.fontSize(st)
        let clipboard = Chrome.group("Clipboard", fluent, [
            Chrome.big(FluentSystemIcons.paste, "Paste", fluent) { wb.onCommand?(.paste) },
            Chrome.rows([
                Chrome.small(FluentSystemIcons.cut, "Cut", fluent) { wb.onCommand?(.cut) },
                Chrome.small(FluentSystemIcons.copy, "Copy", fluent) { wb.onCommand?(.copy) },
                Chrome.small(FluentSystemIcons.paste, "Paste Special", fluent) { wb.onCommand?(.pasteSpecial) },
                Chrome.small(FluentSystemIcons.paste, wb.painterSource == nil ? "Format Painter" : "Painter: pick cells", fluent) { wb.onCommand?(.formatPainter) },
            ]),
        ])
        let colors: [(String, Color)] = [
            ("Black", Color(0xFF000000)), ("White", Color(0xFFFFFFFF)), ("Dark Gray", Color(0xFF595959)),
            ("Light Gray", Color(0xFFD9D9D9)), ("Dark Red", Color(0xFFC00000)), ("Red", Color(0xFFFF0000)),
            ("Orange", Color(0xFFFFC000)), ("Yellow", Color(0xFFFFFF00)), ("Light Green", Color(0xFF92D050)),
            ("Green", Color(0xFF00B050)), ("Light Blue", Color(0xFF00B0F0)), ("Blue", Color(0xFF0070C0)),
            ("Dark Blue", Color(0xFF002060)), ("Purple", Color(0xFF7030A0)),
        ]
        func rgb(_ c: Color?) -> UInt32? { c.map { UInt32(truncatingIfNeeded: $0.value) & 0xFFFFFF } }
        let font = Chrome.group("Font", fluent, [Chrome.rows([
            Chrome.row([
                SizedBox(width: 140, height: nil, child: ComboBox<String>(
                    value: family,
                    items: OfficeFonts.families(including: family).map { f in
                        ComboBoxItem<String>(value: f, child: Text(f, style: fluent.typography.body?.copyWith(color: nil)))
                    },
                    onChanged: { f in if let f { wb.setStyle { $0.fontName = f } } }, semanticLabel: "Font")),
                Chrome.gap(),
                SizedBox(width: 64, height: nil, child: ComboBox<Double>(
                    value: sizes.contains(size) ? size : nil,
                    items: sizes.map { n in ComboBoxItem<Double>(value: n, child: Text(n == n.rounded() ? "\(Int(n))" : "\(n)")) },
                    onChanged: { n in if let n { wb.setStyle { $0.fontSize = n } } },
                    placeholder: Text("\(Int(size))"), semanticLabel: "Font Size")),
            ]),
            Chrome.vgap(4),
            Chrome.row([
                Chrome.toggle(FluentSystemIcons.textBold, "Bold (⌘B)".keys, st.bold, fluent) { wb.toggleStyle(\.bold) },
                Chrome.toggle(FluentSystemIcons.textItalic, "Italic (⌘I)".keys, st.italic, fluent) { wb.toggleStyle(\.italic) },
                Chrome.toggle(FluentSystemIcons.textUnderline, "Underline (⌘U)".keys, st.underline, fluent) { wb.toggleStyle(\.underline) },
                // Excel's Underline split: its list holds Underline and Double Underline, the cell's own checked.
                Chrome.splitChevron("Underline Options", fluent, items: [
                    ToggleMenuFlyoutItem(text: Text("Underline"), isChecked: st.underlineKind == "single",
                                         onChanged: { _ in wb.toggleUnderline("single") }),
                    ToggleMenuFlyoutItem(text: Text("Double Underline"), isChecked: st.underlineKind == "double",
                                         onChanged: { _ in wb.toggleUnderline("double") }),
                ]),
                Chrome.toggle(FluentSystemIcons.textStrikethrough, "Strikethrough", st.strike, fluent) { wb.toggleStyle(\.strike) },
                Chrome.gap(4),
                Chrome.menu(nil, Icon(FluentSystemIcons.grid, size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary), fluent,
                            WorkbookController.BorderPreset.allCases.map { p in (p.title, { wb.applyBorders(p) }) },
                            keyPrefix: "borders", tip: "Borders", tail: [
                                MenuFlyoutSeparator(),
                                // Excel's Draw Borders section: the three pen modes (checked while on), then the pen.
                                // Picking a colour or style turns Draw Border on, as Excel does.
                                ToggleMenuFlyoutItem(text: Text("Draw Border"), isChecked: wb.borderDrawMode == .draw,
                                                     onChanged: { _ in wb.borderDrawMode = wb.borderDrawMode == .draw ? nil : .draw }),
                                ToggleMenuFlyoutItem(text: Text("Draw Border Grid"), isChecked: wb.borderDrawMode == .grid,
                                                     onChanged: { _ in wb.borderDrawMode = wb.borderDrawMode == .grid ? nil : .grid }),
                                ToggleMenuFlyoutItem(text: Text("Erase Border"), isChecked: wb.borderDrawMode == .erase,
                                                     onChanged: { _ in wb.borderDrawMode = wb.borderDrawMode == .erase ? nil : .erase }),
                                MenuFlyoutSubItem(text: Text("Line Color"), items:
                                    [MenuFlyoutItem(text: Text("Automatic"), onPressed: { wb.borderPenColor = nil; wb.penPicked() }) as MenuFlyoutItemBase,
                                     MenuFlyoutSeparator()]
                                    + colors.map { name, c in MenuFlyoutItem(text: Text(name), leading: Chrome.swatch(c, fluent),
                                                                             onPressed: { wb.borderPenColor = rgb(c); wb.penPicked() }) as MenuFlyoutItemBase }
                                    + [MenuFlyoutSeparator(),
                                       MenuFlyoutItem(text: Text("More Colors…"), onPressed: { wb.onCommand?(.moreLineColor) })]),
                                MenuFlyoutSubItem(text: Text("Line Style"), items: FormatCellsDialog.lineKinds.map { name, kind in
                                    ToggleMenuFlyoutItem(text: Text(name), isChecked: wb.borderPenKind == kind,
                                                         onChanged: { _ in wb.borderPenKind = kind; wb.penPicked() }) as MenuFlyoutItemBase }),
                                MenuFlyoutItem(text: Padding(key: ValueKey("borders.More Borders…"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Text("More Borders…")), onPressed: { wb.onCommand?(.formatCells(tab: 3)) }),
                            ]),
                Chrome.colorMenu(FluentSystemIcons.paintBrush, "Fill Color", fluent, colors: colors, none: "No Fill",
                                 more: { wb.onCommand?(.moreColors(fill: true)) }) { c in
                    wb.setStyle { $0.fill = rgb(c) }
                },
                Chrome.colorMenu(FluentSystemIcons.textColor, "Font Color", fluent, colors: colors, none: "Automatic",
                                 more: { wb.onCommand?(.moreColors(fill: false)) }) { c in
                    wb.setStyle { $0.color = rgb(c) }
                },
            ]),
        ])])
        let alignment = Chrome.group("Alignment", fluent, [Chrome.rows([
            Chrome.row([
                Chrome.toggle(FluentSystemIcons.alignLeft, "Align Left", st.hAlign == .left, fluent) {
                    wb.toggleAlign(.left)
                },
                Chrome.toggle(FluentSystemIcons.alignCenter, "Center", st.hAlign == .center, fluent) {
                    wb.toggleAlign(.center)
                },
                Chrome.toggle(FluentSystemIcons.alignRight, "Align Right", st.hAlign == .right, fluent) {
                    wb.toggleAlign(.right)
                },
                Chrome.toggle(FluentSystemIcons.indentDecrease, "Decrease Indent", false, fluent) { wb.indent(by: -1) },
                Chrome.toggle(FluentSystemIcons.indentIncrease, "Increase Indent", false, fluent) { wb.indent(by: 1) },
            ]),
            Chrome.vgap(4),
            Chrome.row([
                Chrome.textToggle("Wrap Text", st.wrap, fluent, style: fluent.typography.caption) { wb.toggleStyle(\.wrap) },
                Chrome.textToggle("Merge & Center", wb.sheet.merges.contains(where: { $0.contains(wb.selection.topLeft) }), fluent, style: fluent.typography.caption) { wb.toggleMerge() },
                Chrome.menu(nil, nil, fluent, [
                    ("Merge & Center", { wb.merge(.center) }),
                    ("Merge Across", { wb.merge(.across) }),
                    ("Merge Cells", { wb.merge(.cells) }),
                    ("Unmerge Cells", { wb.unmerge() }),
                ], keyPrefix: "merge", tip: "Merge options"),
                Chrome.menu(Text("Vertical", style: fluent.typography.caption), nil, fluent, [
                    ("Top", { wb.setStyle { $0.vAlign = .top } }),
                    ("Middle", { wb.setStyle { $0.vAlign = .center } }),
                    ("Bottom", { wb.setStyle { $0.vAlign = .bottom } }),
                ]),
            ]),
        ])])
        let formats: [(String, String)] = [
            ("General", "General"), ("Number", "0.00"), ("Currency", "$#,##0.00"),
            ("Accounting", "_($* #,##0.00_);_($* (#,##0.00);_($* \"-\"??_);_(@_)"),
            ("Short Date", "m/d/yyyy"), ("Long Date", "dddd, mmmm d, yyyy"), ("Time", "h:mm:ss AM/PM"),
            ("Percentage", "0.00%"), ("Scientific", "0.00E+00"), ("Text", "@"),
        ]
        let currentName = formats.first { $0.1 == st.numberFormat }?.0 ?? "Custom"
        let number = Chrome.group("Number", fluent, [Chrome.rows([
            Chrome.row([
                Chrome.menu(Text(currentName, style: fluent.typography.body), nil, fluent,
                            formats.map { name, code in (name, { wb.setStyle { $0.numberFormat = code } }) }),
            ]),
            Chrome.vgap(4),
            Chrome.row([
                FlatButton(child: Text("$", style: fluent.typography.bodyStrong), tip: "Currency") { wb.setStyle { $0.numberFormat = "$#,##0.00" } },
                FlatButton(child: Text("%", style: fluent.typography.bodyStrong), tip: "Percent Style") { wb.setStyle { $0.numberFormat = "0%" } },
                FlatButton(child: Text(",", style: fluent.typography.bodyStrong), tip: "Comma Style") { wb.setStyle { $0.numberFormat = "#,##0.00" } },
                FlatButton(child: Text(".0+", style: fluent.typography.caption), tip: "Increase Decimal") {
                    wb.setStyle { $0.numberFormat = Self._decimals($0.numberFormat, wb, +1) }
                },
                FlatButton(child: Text(".0−", style: fluent.typography.caption), tip: "Decrease Decimal") {
                    wb.setStyle { $0.numberFormat = Self._decimals($0.numberFormat, wb, -1) }
                },
            ]),
        ])])
        let cells = Chrome.group("Cells", fluent, [Chrome.rows([
            Chrome.menuButton(FluentSystemIcons.add, "Insert", "Insert cells", fluent, items: [
                MenuFlyoutItem(text: Text("Insert Cells…"), onPressed: { wb.onCommand?(.cellsDialog(insert: true)) }),
                MenuFlyoutItem(text: Text("Insert Sheet Rows"), onPressed: { wb.insertAtSelection(.rows) }),
                MenuFlyoutItem(text: Text("Insert Sheet Columns"), onPressed: { wb.insertAtSelection(.cols) }),
                MenuFlyoutItem(text: Text("Insert Sheet"), onPressed: { wb.addSheet() }),
            ]),
            Chrome.menuButton(FluentSystemIcons.delete, "Delete", "Delete cells", fluent, items: [
                MenuFlyoutItem(text: Text("Delete Cells…"), onPressed: { wb.onCommand?(.cellsDialog(insert: false)) }),
                MenuFlyoutItem(text: Text("Delete Sheet Rows"), onPressed: { wb.deleteAtSelection(.rows) }),
                MenuFlyoutItem(text: Text("Delete Sheet Columns"), onPressed: { wb.deleteAtSelection(.cols) }),
                MenuFlyoutItem(text: Text("Delete Sheet"), onPressed: wb.book.sheets.count > 1 ? { wb.requestDeleteSheet(wb.activeSheet) } : nil),
            ]),
            Chrome.menuButton(FluentSystemIcons.ruler, "Format", "Format cells size", fluent, items: [
                MenuFlyoutItem(text: Text("Row Height…"), onPressed: { wb.onCommand?(.sizeDialog(.rowHeight)) }),
                MenuFlyoutItem(text: Text("Column Width…"), onPressed: { wb.onCommand?(.sizeDialog(.columnWidth)) }),
                MenuFlyoutItem(text: Text("Default Width…"), onPressed: { wb.onCommand?(.sizeDialog(.defaultWidth)) }),
            ]),
        ])])
        let styles = Chrome.group("Styles", fluent, [
            wb.cellStylesGallery(fluent), Chrome.gap(4),
            Chrome.menuButton(FluentSystemIcons.paintBrush, "Conditional Formatting", "Conditional formatting", fluent, items: [
                MenuFlyoutItem(text: Text("New Rule…"), onPressed: { wb.onCommand?(.conditionalFormat) }),
                MenuFlyoutItem(text: Text("Manage Rules…"), onPressed: { wb.onCommand?(.conditionalRules) }),
            ]),
        ])
        let editing = Chrome.group("Editing", fluent, [Chrome.rows([
            Chrome.menu(Text("AutoSum", style: fluent.typography.caption), Icon(FluentSystemIcons.mathFormula, size: Chrome.iconSize,
                        color: fluent.resources.textFillColorPrimary), fluent,
                        Self.autoSumChoices.map { c in (c.title, { Self._autoSum(wb, function: c.function) }) },
                        tip: "AutoSum (Alt+=)",
                        tail: [MenuFlyoutSeparator(), MenuFlyoutItem(text: Text("More Functions…"), onPressed: { wb.onCommand?(.insertFunction) })]),
            Chrome.menu(Text("Fill", style: fluent.typography.caption), Icon(FluentSystemIcons.grid, size: Chrome.iconSize,
                        color: fluent.resources.textFillColorPrimary), fluent, [
                ("Down (⌘D)".keys, { wb.fillDown() }),
                ("Right (⌘R)".keys, { wb.fillRight() }),
                ("Up", { wb.fillUp() }),
                ("Left", { wb.fillLeft() }),
                ("Series…", { wb.onCommand?(.fillSeries) }),
                ("Flash Fill (⌘E)".keys, { wb.onCommand?(.flashFill) }),
            ]),
            Chrome.menu(Text("Clear", style: fluent.typography.caption), Icon(FluentSystemIcons.textClearFormatting, size: Chrome.iconSize,
                        color: fluent.resources.textFillColorPrimary), fluent, [
                ("Clear All", { wb.clearAll() }),
                ("Clear Formats", { wb.setStyle { $0 = .plain } }),
                ("Clear Contents", { wb.clearContents() }),
                ("Clear Comments", { wb.clearComments() }),
                ("Clear Hyperlinks", { wb.removeLink(wb.selection) }),
            ], keyPrefix: "sheets.clear"),
        ]), Chrome.rows([
            Chrome.small(FluentSystemIcons.search, "Find", fluent) { [session] in session.onFind?(false) },
            Chrome.small(FluentSystemIcons.textGrammarWand, "Replace", fluent) { [session] in session.onFind?(true) },
            Chrome.small(FluentSystemIcons.chevronRight, "Go To Special…", fluent) { wb.onCommand?(.goToSpecial) },
            // A finger has no Shift: while this is on, a tap on a cell, row or column heading extends the selection from its anchor.
            Chrome.small(FluentSystemIcons.check, "Select Multiple", fluent, checked: wb.selectMultiple) {
                wb.selectMultiple.toggle()
                wb._notify(selectionOnly: true)
            },
        ])])
        return [clipboard, font, alignment, number, styles, cells, editing]
    }

    /// One more or one fewer decimal place in a format (General becomes
    /// 0.0 from the active cell's value, as Excel's buttons do).
    static func _decimals(_ code: String, _ wb: WorkbookController, _ step: Int) -> String {
        var c = code
        if c == "General" {
            var places = 0
            if case .number(let n) = wb.sheet.value(wb.active) {
                let s = NumberFormat.general(n)
                places = s.split(separator: ".").count > 1 ? s.split(separator: ".")[1].count : 0
            }
            c = places == 0 ? "0" : "0." + String(repeating: "0", count: places)
        }
        // Change the zeros after the first decimal point of each section.
        let sections = NumberFormat._sections(c).map { s -> String in
            guard let dot = s.firstIndex(of: ".") else {
                guard step > 0, let lastZero = s.lastIndex(where: { $0 == "0" || $0 == "#" }) else { return s }
                var t = s; t.insert(contentsOf: ".0", at: t.index(after: lastZero)); return t
            }
            var end = s.index(after: dot)
            while end < s.endIndex, s[end] == "0" || s[end] == "#" { end = s.index(after: end) }
            let count = s.distance(from: s.index(after: dot), to: end)
            let n = max(0, count + step)
            return String(s[..<dot]) + (n == 0 ? "" : "." + String(repeating: "0", count: n)) + String(s[end...])
        }
        return sections.joined(separator: ";")
    }

    /// The AutoSum menu: Excel's five, and the dialog for the rest.
    static let autoSumChoices: [(title: String, function: String)] = [
        ("Sum", "SUM"), ("Average", "AVERAGE"), ("Count Numbers", "COUNT"), ("Max", "MAX"), ("Min", "MIN"),
    ]

    static func _autoSumItems(_ wb: WorkbookController) -> [MenuFlyoutItemBase] {
        autoSumChoices.map { c in MenuFlyoutItem(text: Text(c.title), onPressed: { _autoSum(wb, function: c.function) }) as MenuFlyoutItemBase }
            + [MenuFlyoutSeparator(), MenuFlyoutItem(text: Text("More Functions…"), onPressed: { wb.onCommand?(.insertFunction) })]
    }

    /// AutoSum: =SUM over the numbers above the active cell (or left of
    /// it). The total takes the summed cells' number format, as Excel's does,
    /// when they agree on one and the cell has none of its own.
    static func _autoSum(_ wb: WorkbookController, function: String = "SUM") {
        let a = wb.active
        func isNum(_ x: CellAddress) -> Bool { wb.sheet.value(x).number != nil }
        func start(_ r: CellRange) {
            let addresses = (r.top ... r.bottom).flatMap { row in (r.left ... r.right).map { CellAddress(row: row, col: $0) } }
            let formats = Set(addresses.map { wb.book.style(wb.sheet.cells[$0]?.style ?? 0).numberFormat })
            if formats.count == 1, let f = formats.first, f != "General",
               wb.book.style(wb.sheet.cells[a]?.style ?? 0).numberFormat == "General" {
                wb.setStyle({ $0.numberFormat = f }, range: CellRange(a))
            }
            wb.onCommand?(.startFormula("=" + function + "(" + r.a1 + ")"))
        }
        var top = a.row
        while top > 0, isNum(CellAddress(row: top - 1, col: a.col)) { top -= 1 }
        if top < a.row {
            start(CellRange(top: top, left: a.col, bottom: a.row - 1, right: a.col))
            return
        }
        var left = a.col
        while left > 0, isNum(CellAddress(row: a.row, col: left - 1)) { left -= 1 }
        if left < a.col {
            start(CellRange(top: a.row, left: left, bottom: a.row, right: a.col - 1))
            return
        }
        wb.onCommand?(.startFormula("=" + function + "("))
    }

    private func _namesGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Defined Names", fluent, [
            Chrome.big(FluentSystemIcons.rename, "Name Manager", fluent) { wb.onCommand?(.nameManager) },
            Chrome.big(FluentSystemIcons.rename, "Create from Selection", fluent) { wb.onCommand?(.createNames) },
            Chrome.menu(Text("Use in Formula", style: fluent.typography.caption), nil, fluent,
                        wb.definedNameEntries().filter { $0.scopeSheet == nil || $0.scopeSheet == wb.activeSheet }
                            .map { e in (e.name, { wb.onCommand?(.useName(e.name)) }) }
                        + [("Name Manager…", { wb.onCommand?(.nameManager) })]),
        ])
    }

    private func _autoSumGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Function Library", fluent, [
            Chrome.big(FluentSystemIcons.mathFormula, "Insert Function", fluent) { wb.onCommand?(.insertFunction) },
            Chrome.menuButton(FluentSystemIcons.mathFormula, "AutoSum", "AutoSum (Alt+=)", fluent, items: Self._autoSumItems(wb)),
        ])
    }

    private func _functionsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let groups: [(String, [String])] = [
            ("Math", ["SUM", "AVERAGE", "MIN", "MAX", "COUNT", "ROUND", "SUMIF", "SUMIFS", "SUMPRODUCT", "MOD", "ABS"]),
            ("Logical", ["IF", "IFS", "IFERROR", "AND", "OR", "NOT"]),
            ("Lookup", ["VLOOKUP", "XLOOKUP", "INDEX", "MATCH", "HLOOKUP"]),
            ("Text", ["CONCAT", "TEXTJOIN", "LEFT", "RIGHT", "MID", "LEN", "TRIM", "UPPER", "LOWER", "TEXT", "SUBSTITUTE"]),
            ("Date & Time", ["TODAY", "NOW", "DATE", "YEAR", "MONTH", "DAY", "EDATE", "EOMONTH", "NETWORKDAYS"]),
            ("Financial", ["PMT", "FV", "PV", "NPV"]),
        ]
        return Chrome.group("Functions", fluent, [Chrome.rows([
            Chrome.row(groups.prefix(3).map { name, fns in
                Chrome.menu(Text(name, style: fluent.typography.caption), nil, fluent,
                            fns.map { f in (f, { wb.onCommand?(.startFormula("=" + f + "(")) }) })
            }),
            Chrome.vgap(4),
            Chrome.row(groups.dropFirst(3).map { name, fns in
                Chrome.menu(Text(name, style: fluent.typography.caption), nil, fluent,
                            fns.map { f in (f, { wb.onCommand?(.startFormula("=" + f + "(")) }) })
            }),
        ])])
    }

    /// Insert → Symbols.
    private func _symbolsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Symbols", fluent, [
            Chrome.big(FluentSystemIcons.add, "Symbol", fluent) { wb.onCommand?(.symbol) },
        ])
    }

    /// Insert → Charts: a chart of the selection; with a chart selected,
    /// that chart becomes the kind clicked (as Excel's buttons do).
    private func _chartsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        func button(_ t: ChartType) -> Widget {
            Chrome.small(t.icon, t.name, fluent) {
                if let i = wb.selectedDrawing, wb.sheet.drawings.indices.contains(i), wb.sheet.drawings[i].isChart {
                    wb.setChartType(i, t)
                } else {
                    wb.insertChart(t)
                }
            }
        }
        func form(_ icon: IconData, _ name: String, _ kind: ChartFormKind?) -> Widget {
            Chrome.small(icon, name, fluent) {
                if wb.selectedDrawing == nil || !(wb.selectedDrawing.map { wb.sheet.drawings.indices.contains($0) && wb.sheet.drawings[$0].isChart } ?? false) {
                    wb.insertChart(kind == nil ? .column : .line)
                }
                guard let i = wb.selectedDrawing else { return }
                if let kind { wb.onCommand?(.chartForm(kind)) } else { wb.setChartVariant(i, .threeD) }
            }
        }
        var parts: [Widget] = [
            Chrome.rows([button(.column), button(.bar), button(.line)]),
            Chrome.rows([button(.pie), button(.area), button(.scatter)]),
            Chrome.rows([form(ChartType.column.icon, "3-D", nil), form(ChartType.line.icon, "Stock", .stock(ohlc: false)),
                         form(ChartType.scatter.icon, "Bubble", .bubble)]),
            Chrome.rows([form(ChartType.line.icon, "Open-High-Low-Close", .stock(ohlc: true))]),
        ]
        return Chrome.group("Charts", fluent, parts)
    }

    /// The Chart Design tab, while a chart is selected: its elements (titles, legend, labels, axis, gridlines), its data and its colours.
    /// (These stood in Insert > Charts, eight to a column with their labels over one another.)
    func _chartDesignGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        guard let i = wb.selectedChartIndex, case .chart(let sc) = wb.sheet.drawings[i].kind else { return [] }
        let c = sc.chart
        let cap = fluent.typography.caption
        let axisSet = c.valueMin != nil || c.valueMax != nil || c.valueStep != nil || c.valueFormat != nil
        var elements: [Widget] = [
            Chrome.rows([
                Chrome.textToggle("Chart Title", c.title != nil, fluent, style: cap) { wb.setChartTitle(i, c.title == nil ? "Chart Title" : nil) },
                Chrome.textToggle("Axis Titles", c.categoryAxisTitle != nil || c.valueAxisTitle != nil, fluent, style: cap) {
                    let on = c.categoryAxisTitle != nil || c.valueAxisTitle != nil
                    wb.setChartAxisTitles(i, category: on ? nil : "Axis Title", value: on ? nil : "Axis Title")
                },
                Chrome.textToggle("Edit Titles", false, fluent, style: cap) { wb.onCommand?(.chartTitles(i)) },
            ]),
            Chrome.rows([
                Chrome.textToggle("Legend", c.legend, fluent, style: cap) {
                    wb.setChartLegend(i, position: c.legend ? nil : (c.legendPosition.isEmpty ? "b" : c.legendPosition))
                },
                Chrome.textToggle("Data Labels", c.dataLabels || c.pieLabels != nil, fluent, style: cap) { wb.onCommand?(.chartLabels(i)) },
                Chrome.textToggle("Axis Options", axisSet, fluent, style: cap) { wb.onCommand?(.chartAxis(i)) },
            ]),
        ]
        if let g = wb.chartGridlines(i) {
            elements.append(Chrome.rows([
                Chrome.textToggle("Horizontal Gridlines", g.horizontal, fluent, style: cap) {
                    wb.setChartGridlines(i, horizontal: !g.horizontal, vertical: g.vertical)
                },
                Chrome.textToggle("Vertical Gridlines", g.vertical, fluent, style: cap) {
                    wb.setChartGridlines(i, horizontal: g.horizontal, vertical: !g.vertical)
                },
            ]))
        }
        var dataRows: [Widget] = [
            Chrome.textToggle("Select Data", false, fluent, style: cap) { wb.onCommand?(.chartSeries(i)) },
            Chrome.textToggle("Series Colours", false, fluent, style: cap) { wb.onCommand?(.chartColors(i)) },
        ]
        // (Only where the series are one block of cells that can be turned.)
        if wb.switchedChartSeries(i) != nil { dataRows.append(Chrome.textToggle("Switch Row/Column", false, fluent, style: cap) { wb.switchChartRowColumn(i) }) }
        // Trendline: one kind on every series (where the chart can have one).
        if let current = wb.chartTrendline(i) {
            let kinds: [ChartTrendline.Kind] = [.linear, .exponential, .logarithmic, .polynomial(2), .power, .movingAverage(2)]
            var items: [MenuFlyoutItemBase] = [MenuFlyoutItem(text: Text((current == nil ? "✓ " : "    ") + "None"), onPressed: { wb.setChartTrendline(i, nil) })]
            for k in kinds { items.append(MenuFlyoutItem(text: Text((current == k ? "✓ " : "    ") + k.title), onPressed: { wb.setChartTrendline(i, k) })) }
            // What the line shows and how far it runs on (not for a moving average, which has no forecast).
            if let t = wb.chartTrendlineOptions(i) {
                items.append(MenuFlyoutSeparator())
                items.append(MenuFlyoutItem(text: Text((t.equation ? "✓ " : "    ") + "Display Equation on Chart"), onPressed: { wb.setChartTrendlineOptions(i, equation: !t.equation) }))
                items.append(MenuFlyoutItem(text: Text((t.rSquared ? "✓ " : "    ") + "Display R-squared Value on Chart"), onPressed: { wb.setChartTrendlineOptions(i, rSquared: !t.rSquared) }))
                // (A category chart's axis does not reach past its categories: forecasts are a scatter chart's.)
                if c.type == .scatter, !{ if case .movingAverage = t.kind { return true } else { return false } }() {
                    items.append(MenuFlyoutItem(text: Text((t.forward > 0 ? "✓ " : "    ") + "Forecast Forward 2 Periods"), onPressed: { wb.setChartTrendlineOptions(i, forward: t.forward > 0 ? 0 : 2) }))
                    items.append(MenuFlyoutItem(text: Text((t.backward > 0 ? "✓ " : "    ") + "Forecast Backward 2 Periods"), onPressed: { wb.setChartTrendlineOptions(i, backward: t.backward > 0 ? 0 : 2) }))
                }
            }
            elements.append(Chrome.rows([Chrome.menuButton(nil, "Trendline", "Add a trendline to the series", fluent, items: items)]))
        }
        // Error Bars: one rule on every series (where the chart can have them).
        if let current = wb.chartErrorBars(i) {
            var items: [MenuFlyoutItemBase] = [MenuFlyoutItem(text: Text((current == nil ? "✓ " : "    ") + "None"), onPressed: { wb.setChartErrorBars(i, nil) })]
            for k in [ChartErrSpec.Kind.stdErr, .percentage, .stdDev, .fixedVal] {
                items.append(MenuFlyoutItem(text: Text((current?.kind == k ? "✓ " : "    ") + k.title), onPressed: { wb.setChartErrorBars(i, ChartErrSpec(kind: k)) }))
            }
            elements.append(Chrome.rows([Chrome.menuButton(nil, "Error Bars", "Add error bars to the series", fluent, items: items)]))
        }
        let sides = ["b": "Legend Bottom", "r": "Legend Right", "t": "Legend Top"].sorted { $0.value < $1.value }
        return [
            Chrome.group("Chart Elements", fluent, elements),
            Chrome.group("Legend", fluent, [Chrome.rows(sides.map { side in
                Chrome.textToggle(side.value, c.legend && c.legendPosition == side.key, fluent, style: cap) { wb.setChartLegend(i, position: side.key) }
            })]),
            Chrome.group("Data", fluent, [Chrome.rows(dataRows)]),
        ]
    }

    /// Insert → Pictures; Alt Text once a picture is selected.
    private func _illustrationsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        var items: [Widget] = [Chrome.big(FluentSystemIcons.image, "Pictures", fluent) { wb.onCommand?(.insertPicture) }]
        // Shapes and Text Box: the next drag on the sheet draws it (a tap, Excel's default size).
        let shapes = [ShapeGridMenuItem(ink: fluent.resources.textFillColorPrimary, hover: fluent.resources.subtleFillColorSecondary) { preset in
            wb.pendingShape = (preset.rawValue, false)
            wb.onCommand?(.status("Drag on the sheet to draw the shape"))
        } as MenuFlyoutItemBase]
        items.append(Chrome.menuButton(FluentSystemIcons.shapes, "Shapes", "Insert a shape", fluent, items: shapes))
        items.append(Chrome.big(FluentSystemIcons.textT, "Text Box", fluent) {
            wb.pendingShape = ("rect", true)
            wb.onCommand?(.status("Drag on the sheet to draw the text box"))
        })
        if let i = wb.selectedDrawing, wb.sheet.drawings.indices.contains(i), wb.sheet.drawings[i].kind != .other {
            items.append(Chrome.big(FluentSystemIcons.image, "Alt Text", fluent) { wb.onCommand?(.altText) })
        }
        if wb.selectedDrawing != nil {
            // A finger has no Shift: while this is on, a tap on another chart or picture picks it along with this one.
            items.append(Chrome.small(FluentSystemIcons.check, "Select Multiple", fluent, checked: wb.selectMultiple) {
                wb.selectMultiple.toggle()
                wb._notify(selectionOnly: true)
            })
        }
        return Chrome.group("Illustrations", fluent, items)
    }

    /// The Shape Format tab, while a shape is selected: Shape Fill and Shape Outline (the shared colour picker; a theme pick is
    /// saved as the theme colour). A line has only its outline.
    private func _shapeFormatGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        guard let i = wb.selectedDrawing, wb.shapeFormattable(i), case .shape(let s) = wb.sheet.drawings[i].kind else { return [] }
        let theme = Array((wb.book.themeColors.count >= 10 ? wb.book.themeColors : ColorMath.officeTheme).prefix(10))
        func menu(_ icon: IconData, _ tip: String, line: Bool) -> Widget {
            Chrome.menuButton(icon, nil, tip, fluent, items: [
                ColorGridMenuItem(theme: theme, recent: [], noneLabel: line ? "No Outline" : "No Fill", onChoose: { choice in
                    guard let rgb = choice.resolved(theme: theme) else { wb.setShapePaint(i, line: line, nil); return }
                    var slot: (slot: Int, lumMod: Int, lumOff: Int)?
                    if case .theme(let k, let mod, let off) = choice { slot = (k, mod, off) }
                    wb.setShapePaint(i, line: line, Color(0xFF00_0000 | Int64(rgb)), theme: slot)
                }, onMore: { wb.onCommand?(.moreShapeColor(line: line)) }),
            ])
        }
        var items: [Widget] = []
        if !SheetShape.lineGeometries.contains(s.geometry) { items.append(menu(FluentSystemIcons.paintBrush, "Shape Fill", line: false)) }
        items.append(menu(FluentSystemIcons.edit, "Shape Outline", line: true))
        return [Chrome.group("Shape Styles", fluent, items)]
    }

    private func _sparklinesGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        var items: [Widget] = [
            Chrome.big(ChartType.line.icon, "Line", fluent) { wb.onCommand?(.sparklineDialog(.line)) },
            Chrome.big(ChartType.column.icon, "Column", fluent) { wb.onCommand?(.sparklineDialog(.column)) },
            Chrome.big(ChartType.bar.icon, "Win/Loss", fluent) { wb.onCommand?(.sparklineDialog(.winLoss)) },
        ]
        if wb.sparklineAt(wb.active) != nil { items.append(Chrome.big(ChartType.line.icon, "Edit Sparklines", fluent) { wb.onCommand?(.sparklineDialog(nil)) }) }
        return Chrome.group("Sparklines", fluent, items)
    }

    private func _tablesGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Tables", fluent, [
            Chrome.big(FluentSystemIcons.grid, "PivotTable", fluent) { wb.onCommand?(.insertPivotTable) },
            Chrome.big(FluentSystemIcons.grid, "Table", fluent) { wb.onCommand?(.tableDialog) },
        ])
    }

    private func _filtersGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Filters", fluent, [
            Chrome.big(FluentSystemIcons.table, "Slicer", fluent) { wb.onCommand?(.insertSlicer) },
        ])
    }

    /// The PivotTable Analyze tab: the table's name, the field under the active cell, Refresh, Change Data Source, Select, Insert Slicer
    /// and the Field List switch. A file PivotTable this app cannot change shows why in place of its editing buttons.
    private func _pivotAnalyzeGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        guard let k = wb.pivotIndex(at: wb.active) else { return [] }
        let editable = wb.editableSpec(wb.sheet, k) != nil
        let field = editable ? wb.pivotActiveField(k) : nil
        var fieldName = ""
        if let st = wb.pivotPaneState() {
            switch field {
            case .value(let i)?: fieldName = st.spec.data[i].name ?? st.spec.data[i].function.caption + st.fields[st.spec.data[i].field]
            case .axis(let f)?: fieldName = st.fields[f]
            case nil: break
            }
        }
        var groupable = false
        if case .axis(let f)? = field, let st = wb.pivotPaneState() { groupable = st.spec.rows.contains(f) }
        var isValue = false
        if case .value? = field { isValue = true }
        return [
            Chrome.group("PivotTable", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.grid, wb.pivotName(k), fluent, enabled: false) {},
            ])]),
            Chrome.group("Active Field", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.textT, fieldName.isEmpty ? "(no field)" : fieldName, fluent, enabled: false) {},
                Chrome.small(FluentSystemIcons.settings, "Field Settings", fluent, enabled: groupable || isValue) {
                    wb.onCommand?(.pivotFieldSettings)
                },
            ])]),
            Chrome.group("Data", fluent, [
                Chrome.big(FluentSystemIcons.refresh, "Refresh", fluent) {
                    wb.onCommand?(.status(wb.refreshPivot(k) ? "PivotTable refreshed." : "Excel refreshes this PivotTable when it opens the file; it cannot be refreshed here."))
                },
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.refresh, "Refresh All", fluent) {
                        let n = wb.refreshPivots()
                        wb.onCommand?(.status(n == 0 ? "No PivotTables here this app can refresh (Excel refreshes the others)" : "\(n) PivotTable\(n == 1 ? "" : "s") refreshed."))
                    },
                    Chrome.small(FluentSystemIcons.tableEdit, "Change Data Source", fluent, enabled: editable) { wb.onCommand?(.pivotChangeSource) },
                ]),
            ]),
            Chrome.group("Actions", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.grid, "Select PivotTable", fluent) { wb.selectPivot(k) },
                Chrome.small(FluentSystemIcons.delete, "Clear All", fluent, enabled: editable) {
                    wb.onCommand?(.status(wb.clearPivot(sheet: wb.sheet, pivot: k) == nil ? "PivotTable cleared." : "This PivotTable cannot be cleared here."))
                },
            ])]),
            Chrome.group("Filter", fluent, [Chrome.big(FluentSystemIcons.table, "Insert Slicer", fluent, enabled: editable) { wb.onCommand?(.insertSlicer) }]),
            Chrome.group("Show", fluent, [Chrome.bigToggle(FluentSystemIcons.bulletList, "Field List", !wb.pivotFieldListHidden, fluent) {
                wb.pivotFieldListHidden.toggle()
                wb.onCommand?(.status(wb.pivotFieldListHidden ? "Field List hidden." : "Field List shown."))
            }]),
        ]
    }

    /// The Slicer tab: its settings, its buttons' columns and height, its size and style, Clear Filter and Multi-Select.
    /// Sparkline (contextual, while the active cell shows a sparkline): Edit Data, Type, Show, the axis, Group / Ungroup and Clear.
    /// Each change applies to the whole group under the active cell, as Excel's does; colours are in Edit Sparklines.
    private func _sparklineGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        guard let (gi, _) = wb.sparklineAt(wb.active) else { return [] }
        let g = wb.sparklineGroups()[gi], cell = wb.active
        func change(_ f: @escaping (inout SparklineGroup) -> Void) { wb.updateSparklineGroup(at: cell, f) }
        func show(_ label: String, _ key: String) -> Widget {
            Chrome.small(FluentSystemIcons.check, label, fluent, checked: g.flag(key)) { change { $0.set(key, !$0.flag(key)) } }
        }
        let same = g.minType == "group"
        return [
            Chrome.group("Sparkline", fluent, [Chrome.big(FluentSystemIcons.tableEdit, "Edit Sparklines", fluent) { wb.onCommand?(.sparklineDialog(nil)) }]),
            Chrome.group("Type", fluent, [
                Chrome.bigToggle(ChartType.line.icon, "Line", g.kind == .line, fluent) { change { $0.kind = .line } },
                Chrome.bigToggle(ChartType.column.icon, "Column", g.kind == .column, fluent) { change { $0.kind = .column } },
                Chrome.bigToggle(ChartType.bar.icon, "Win/Loss", g.kind == .winLoss, fluent) { change { $0.kind = .winLoss } },
            ]),
            Chrome.group("Show", fluent, [
                Chrome.rows([show("High Point", "high"), show("Low Point", "low"), show("Negative Points", "negative")]),
                Chrome.rows([show("First Point", "first"), show("Last Point", "last"), show("Markers", "markers")]),
            ]),
            Chrome.group("Group", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.check, "Show Axis", fluent, checked: g.flag("displayXAxis")) { change { $0.set("displayXAxis", !$0.flag("displayXAxis")) } },
                Chrome.small(FluentSystemIcons.check, "Same Axis for All", fluent, checked: same) {
                    change { $0.attrs["minAxisType"] = same ? nil : "group"; $0.attrs["maxAxisType"] = same ? nil : "group" }
                },
            ]), Chrome.rows([
                Chrome.small(FluentSystemIcons.grid, "Group", fluent) {
                    if !wb.groupSparklines(in: wb.selection, active: cell) { wb.onCommand?(.status("Select sparklines of more than one group to group them.")) }
                },
                Chrome.small(FluentSystemIcons.grid, "Ungroup", fluent, enabled: g.items.count > 1) { wb.ungroupSparklines(in: wb.selection) },
                Chrome.small(FluentSystemIcons.textClearFormatting, "Clear", fluent) { wb.clearSparklines(in: wb.selection) },
            ])]),
        ]
    }

    private func _slicerGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        guard let name = wb.selectedSlicer, let s = wb.sheet.slicers.first(where: { $0.name == name }),
              let i = wb.sheet.drawings.firstIndex(where: { $0.kind == .slicer(name) }) else { return [] }
        let f = wb.sheet.frame(wb.sheet.drawings[i].anchor)
        func pt(_ v: Double) -> String { let r = (v * 10).rounded() / 10; return r == r.rounded() ? "\(Int(r)) pt" : "\(r) pt" }
        let multi = wb.slicerMultiSelect.contains(name)
        return [
            Chrome.group("Slicer", fluent, [
                Chrome.big(FluentSystemIcons.settings, "Slicer Settings", fluent) { wb.onCommand?(.slicerSettings) },
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.textClearFormatting, "Clear Filter", fluent) { wb.clearSlicer(name) },
                    Chrome.small(FluentSystemIcons.check, multi ? "Multi-Select: On" : "Multi-Select: Off", fluent) {
                        if multi { wb.slicerMultiSelect.remove(name) } else { wb.slicerMultiSelect.insert(name) }
                        wb.onCommand?(.status(multi ? "Multi-Select off" : "Multi-Select on"))
                    },
                ]),
            ]),
            Chrome.group("Slicer Styles", fluent, WorkbookController.slicerStyleNames.filter { $0.hasSuffix("1") || $0.hasSuffix("2") }.map { st in
                Chrome.small(FluentSystemIcons.paintBrush, (st == s.style ? "✓ " : "") + String(st.dropFirst("SlicerStyle".count)), fluent) { wb.setSlicer(name, style: st) }
            }),
            Chrome.group("Buttons", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.zoomIn, "Columns: \(s.columnCount) (more)", fluent) { wb.setSlicer(name, columns: s.columnCount + 1) },
                Chrome.small(FluentSystemIcons.zoomOut, "Fewer columns", fluent) { wb.setSlicer(name, columns: s.columnCount - 1) },
                Chrome.small(FluentSystemIcons.zoomIn, "Height: \(pt(s.rowHeight)) (taller)", fluent) { wb.setSlicer(name, buttonHeight: s.rowHeight + 1.8) },
                Chrome.small(FluentSystemIcons.zoomOut, "Shorter buttons", fluent) { wb.setSlicer(name, buttonHeight: s.rowHeight - 1.8) },
            ])]),
            Chrome.group("Size", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.zoomIn, "Width: \(pt(f.width)) (wider)", fluent) { wb.setSlicerSize(name, width: f.width + 9, height: f.height) },
                Chrome.small(FluentSystemIcons.zoomOut, "Narrower", fluent) { wb.setSlicerSize(name, width: f.width - 9, height: f.height) },
                Chrome.small(FluentSystemIcons.zoomIn, "Height: \(pt(f.height)) (taller)", fluent) { wb.setSlicerSize(name, width: f.width, height: f.height + 9) },
                Chrome.small(FluentSystemIcons.zoomOut, "Shorter", fluent) { wb.setSlicerSize(name, width: f.width, height: f.height - 9) },
            ])]),
        ]
    }

    /// PivotTable Design, as Excel's: Layout (Subtotals, Grand Totals, Report Layout, Blank Rows), PivotTable Style Options and
    /// PivotTable Styles. A pivot from a file that cannot be laid out here keeps its layout and takes only a new style.
    private func _pivotDesignGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        guard let k = wb.activePivot else { return [] }
        let ws = wb.sheet, p = ws.pivots[k], spec = wb.editableSpec(ws, k)
        func lay(_ edit: @escaping (inout PivotSpec) -> Void) -> (() -> Void)? {
            guard spec != nil else { return nil }
            return {
                if let problem = wb.setPivotLayout(sheet: ws, pivot: k, edit) { wb.onCommand?(.status(problem.message)) }
            }
        }
        func item(_ title: String, _ on: Bool, _ edit: @escaping (inout PivotSpec) -> Void) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(on ? "\(title) ✓" : title), onPressed: on ? nil : lay(edit))
        }
        let layout = Chrome.group("Layout", fluent, [
            Chrome.menuButton(FluentSystemIcons.table, "Subtotals", "Show or hide subtotals", fluent, items: [
                item("Do Not Show Subtotals", spec?.subtotals == PivotSubtotals.none) { $0.subtotals = .none },
                item("Show all Subtotals at Bottom of Group", spec?.subtotals == .bottom) { $0.subtotals = .bottom },
                item("Show all Subtotals at Top of Group", spec?.subtotals == .top) { $0.subtotals = .top },
            ], enabled: spec != nil),
            Chrome.menuButton(FluentSystemIcons.table, "Grand Totals", "Show or hide grand totals", fluent, items: [
                item("Off for Rows and Columns", spec.map { !$0.grandTotalRow && !$0.grandTotalColumn } ?? false) { $0.grandTotalRow = false; $0.grandTotalColumn = false },
                item("On for Rows and Columns", spec.map { $0.grandTotalRow && $0.grandTotalColumn } ?? false) { $0.grandTotalRow = true; $0.grandTotalColumn = true },
                // (Excel's "for Rows" is the total of each row: the Grand Total column.)
                item("On for Rows Only", spec.map { !$0.grandTotalRow && $0.grandTotalColumn } ?? false) { $0.grandTotalRow = false; $0.grandTotalColumn = true },
                item("On for Columns Only", spec.map { $0.grandTotalRow && !$0.grandTotalColumn } ?? false) { $0.grandTotalRow = true; $0.grandTotalColumn = false },
            ], enabled: spec != nil),
            Chrome.menuButton(FluentSystemIcons.table, "Report Layout", "Lay the report out in compact, outline or tabular form", fluent, items: [
                item("Show in Compact Form", spec?.form == .compact) { $0.form = .compact },
                item("Show in Outline Form", spec?.form == .outline) { $0.form = .outline },
                item("Show in Tabular Form", spec?.form == .tabular) { $0.form = .tabular },
                item("Repeat All Item Labels", spec?.repeatLabels == true) { $0.repeatLabels = true },
                item("Do Not Repeat Item Labels", spec?.repeatLabels == false) { $0.repeatLabels = false },
            ], enabled: spec != nil),
            Chrome.menuButton(FluentSystemIcons.table, "Blank Rows", "Insert or remove a blank line after each item", fluent, items: [
                item("Insert Blank Line after Each Item", spec?.blankRows == true) { $0.blankRows = true },
                item("Remove Blank Line after Each Item", spec?.blankRows == false) { $0.blankRows = false },
            ], enabled: spec != nil),
        ])
        func option(_ title: String, _ on: Bool, _ set: @escaping (inout SheetPivot, Bool) -> Void) -> Widget {
            Chrome.textToggle(title, on, fluent) { wb.setPivotStyle(sheet: ws, pivot: k) { set(&$0, !on) } }
        }
        let options = Chrome.group("PivotTable Style Options", fluent, [
            Chrome.rows([
                option("Row Headers", p.rowHeaders) { $0.rowHeaders = $1 },
                option("Column Headers", p.colHeaders) { $0.colHeaders = $1 },
            ]),
            Chrome.rows([
                option("Banded Rows", p.rowStripes) { $0.rowStripes = $1 },
                option("Banded Columns", p.colStripes) { $0.colStripes = $1 },
            ]),
        ])
        // PivotTable Styles: Excel's built-in 85 (None, then Light 1-28, Medium 1-28, Dark 1-28), a submenu each, swatched in the theme.
        let theme = wb.book.themeColors
        func styleItem(_ name: String?, _ title: String) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(name == p.style ? "\(title) ✓" : title),
                           leading: SizedBox(width: 14, height: 14, child: DecoratedBox(decoration: BoxDecoration(
                               color: Color(Int64(0xFF00_0000) | Int64(name.map { PivotStyles.swatch($0, theme: theme) } ?? 0xFFFFFF)),
                               border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1)))),
                           onPressed: { wb.setPivotStyle(sheet: ws, pivot: k) { $0.style = name } })
        }
        var styleItems: [MenuFlyoutItemBase] = [styleItem(nil, "None")]
        for family in ["Light", "Medium", "Dark"] {
            let names = PivotStyles.builtIn(family)
            styleItems.append(MenuFlyoutSubItem(text: Text(family), items: names.map { styleItem($0, family + " " + String($0.dropFirst(("PivotStyle" + family).count))) }))
        }
        let styles = Chrome.group("PivotTable Styles", fluent, [
            Chrome.menuButton(FluentSystemIcons.table, "PivotTable Styles", "Choose a PivotTable style", fluent, items: styleItems),
        ])
        return [layout, options, styles]
    }

    private func _protectGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Protect", fluent, [
            Chrome.big(FluentSystemIcons.lock, wb.protection() != nil ? "Unprotect Sheet" : "Protect Sheet", fluent) { wb.onCommand?(.protectSheetDialog) },
            Chrome.big(FluentSystemIcons.lock, wb.book.structureLocked ? "Unprotect Workbook" : "Protect Workbook", fluent) { wb.onCommand?(.protectWorkbookDialog) },
        ])
    }

    /// Review > Comments, as Excel 365's: New Comment (a reply on a cell with a thread), Delete, Previous, Next, Show Comments.
    private func _commentsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let has = wb.thread(at: wb.active) != nil
        return Chrome.group("Comments", fluent, [
            Chrome.big(FluentSystemIcons.comment, has ? "Reply" : "New Comment", fluent) { wb.onCommand?(.newComment) },
            Chrome.rows([
                Chrome.small(FluentSystemIcons.delete, "Delete", fluent, enabled: has) { wb.deleteThread(at: wb.active) },
                Chrome.small(FluentSystemIcons.chevronUp, "Previous Comment", fluent) { wb.goToComment(-1) },
                Chrome.small(FluentSystemIcons.chevronDown, "Next Comment", fluent) { wb.goToComment(1) },
            ]),
            Chrome.bigToggle(FluentSystemIcons.comment, "Show Comments", wb.commentsPaneShown, fluent) { wb.onCommand?(.showComments) },
        ])
    }

    private func _notesGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let has = wb.plainNote(at: wb.active) != nil
        return Chrome.group("Notes", fluent, [
            // (A cell takes a note or a comment, not both: on a comment's cell there is no note to make.)
            Chrome.big(FluentSystemIcons.comment, has ? "Edit Note" : "New Note", fluent,
                       enabled: wb.thread(at: wb.active) == nil) { wb.onCommand?(.editNote) },
            Chrome.rows([
                Chrome.small(FluentSystemIcons.delete, "Delete", fluent) { wb.deleteNote(at: wb.active) },
                Chrome.small(FluentSystemIcons.chevronUp, "Previous", fluent) { wb.goToNote(-1) },
                Chrome.small(FluentSystemIcons.chevronDown, "Next", fluent) { wb.goToNote(1) },
            ]),
            Chrome.rows([
                Chrome.small(FluentSystemIcons.comment, "Show/Hide Note", fluent, enabled: has,
                             checked: wb.note(at: wb.active)?.shown ?? false) { wb.toggleNoteShown() },
                Chrome.small(FluentSystemIcons.comment, "Show All Notes", fluent, checked: wb.showAllNotes) { wb.toggleShowAllNotes() },
            ]),
        ])
    }

    private func _sortGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Sort & Filter", fluent, [Chrome.rows([
            Chrome.small(FluentSystemIcons.sort, "Sort A to Z", fluent) { wb.sortSelection(ascending: true) },
            Chrome.small(FluentSystemIcons.sort, "Sort Z to A", fluent) { wb.sortSelection(ascending: false) },
            Chrome.small(FluentSystemIcons.sort, "Sort…", fluent) { wb.onCommand?(.sortDialog) },
        ]), Chrome.bigToggle(FluentSystemIcons.grid, "Filter", wb.filterIsOn, fluent) { wb.toggleAutoFilter() },
        Chrome.rows([
            Chrome.small(FluentSystemIcons.close, "Clear", fluent) { wb.clearFilters() },
            Chrome.small(FluentSystemIcons.refresh, "Reapply", fluent) { wb.structural { wb.reapplyFilter() } },
        ])])
    }

    private func _dataToolsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Data Tools", fluent, [
            Chrome.big(FluentSystemIcons.check, "Data Validation", fluent) { wb.onCommand?(.dataValidation) },
            Chrome.big(FluentSystemIcons.delete, "Remove Duplicates", fluent) { wb.onCommand?(.removeDuplicates) },
            Chrome.big(FluentSystemIcons.columns, "Text to Columns", fluent) { wb.onCommand?(.textToColumns) },
            Chrome.big(FluentSystemIcons.numberList, "Subtotal", fluent) { wb.onCommand?(.subtotal) },
            Chrome.big(FluentSystemIcons.numberList, "Consolidate", fluent) { wb.onCommand?(.consolidate) },
            Chrome.big(FluentSystemIcons.numberList, "Scenario Manager", fluent) { wb.onCommand?(.scenarioManager) },
            Chrome.big(FluentSystemIcons.link, "Edit Links", fluent, enabled: !wb.book.externals.isEmpty) { wb.onCommand?(.editLinks) },
            Chrome.big(FluentSystemIcons.grid, "Refresh PivotTables", fluent) {
                let n = wb.refreshPivots()
                wb.onCommand?(.status(n == 0 ? "No PivotTables here Excel did not make in a way this app can refresh (Excel refreshes the others)" : "\(n) PivotTable\(n == 1 ? "" : "s") refreshed"))
            },
            Chrome.rows([
                Chrome.small(FluentSystemIcons.check, "Circle Invalid Data", fluent) {
                    let n = wb.circleInvalidData()
                    wb.onCommand?(.status(n == 0 ? "No invalid data found" : "\(n) invalid cell\(n == 1 ? "" : "s") circled"))
                },
                Chrome.small(FluentSystemIcons.close, "Clear Validation Circles", fluent) { wb.clearValidationCircles() },
            ]),
            Chrome.big(FluentSystemIcons.check, "Goal Seek", fluent) { wb.onCommand?(.goalSeek) },
            Chrome.big(FluentSystemIcons.table, "Data Table", fluent) { wb.onCommand?(.dataTable) },
        ])
    }

    private func _outlineGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Outline", fluent, [Chrome.rows([
            Chrome.small(FluentSystemIcons.indentIncrease, "Group", fluent) { wb.group(true) },
            Chrome.small(FluentSystemIcons.indentDecrease, "Ungroup", fluent) { wb.group(false) },
        ])])
    }

    private func _pageSetupGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let setup = SheetPrintSetup.read(wb.sheet)
        let landscape = setup.landscape
        // Excel's three margin presets, in inches: top/bottom, left/right, header/footer.
        // The preset the sheet's margins match is ticked, as Excel highlights it.
        func margins(_ name: String, _ tb: Double, _ lr: Double, _ hf: Double) -> MenuFlyoutItem {
            let pt = [setup.top, setup.bottom, setup.left, setup.right, setup.headerMargin, setup.footerMargin]
            let on = zip(pt, [tb, tb, lr, lr, hf, hf]).allSatisfy { abs($0 - $1 * 72) < 0.01 }
            return MenuFlyoutItem(text: Text(on ? "\u{2713} " + name : name), onPressed: {
                wb.setPageSetup(PageSetupChange(left: lr, right: lr, top: tb, bottom: tb, header: hf, footer: hf))
            })
        }
        let paper = wb.paperNumber
        let sizes: [MenuFlyoutItemBase] = PageSetupForm.papers.map { n, name in
            MenuFlyoutItem(text: Text(n == paper ? "\u{2713} " + name : name), onPressed: { wb.setPageSetup(PageSetupChange(paperSize: n)) })
        } + [MenuFlyoutItem(text: Text("More Paper Sizes…"), onPressed: { wb.onCommand?(.pageSetup) })]
        let hasArea = !SheetPrintLayout.printNames(wb.book, sheet: wb.activeSheet).areas.isEmpty
        return Chrome.group("Page Setup", fluent, [
            Chrome.menuButton(FluentSystemIcons.grid, "Margins", "Page margins", fluent, items: [
                margins("Normal", 0.75, 0.7, 0.3), margins("Wide", 1, 1, 0.5), margins("Narrow", 0.75, 0.25, 0.3),
                MenuFlyoutItem(text: Text("Custom Margins…"), onPressed: { wb.onCommand?(.pageSetup) }),
            ]),
            Chrome.menuButton(FluentSystemIcons.grid, "Orientation", landscape ? "Landscape" : "Portrait", fluent, items: [
                MenuFlyoutItem(text: Text(landscape ? "Portrait" : "\u{2713} Portrait"), onPressed: { wb.setPageSetup(PageSetupChange(landscape: false)) }),
                MenuFlyoutItem(text: Text(landscape ? "\u{2713} Landscape" : "Landscape"), onPressed: { wb.setPageSetup(PageSetupChange(landscape: true)) }),
            ]),
            Chrome.menuButton(FluentSystemIcons.grid, "Size", "Paper size", fluent, items: sizes),
            Chrome.menuButton(FluentSystemIcons.grid, "Print Area", "What part of the sheet prints", fluent, items: [
                MenuFlyoutItem(text: Text("Set Print Area"), onPressed: { wb.setPrintArea(wb.selection) }),
            ] + (hasArea ? [MenuFlyoutItem(text: Text("Clear Print Area"), onPressed: { wb.setPrintArea(nil) })] : [])),
            Chrome.menuButton(FluentSystemIcons.grid, "Breaks", "Page breaks", fluent, items: [
                MenuFlyoutItem(text: Text("Insert Page Break"), onPressed: { wb.insertPageBreak(row: wb.active.row, col: wb.active.col) }),
                MenuFlyoutItem(text: Text("Remove Page Break"), onPressed: { wb.removePageBreak(row: wb.active.row, col: wb.active.col) }),
                MenuFlyoutItem(text: Text("Reset All Page Breaks"), onPressed: { wb.resetPageBreaks() }),
            ]),
            Chrome.big(FluentSystemIcons.grid, "Print Titles", fluent) { wb.onCommand?(.pageSetup) },
            Chrome.big(FluentSystemIcons.grid, "Page Setup", fluent) { wb.onCommand?(.pageSetup) },
        ])
    }

    /// Scale to Fit: pages wide, pages tall (Automatic = as many as it takes) and the
    /// scale, which applies only while both are Automatic, as in Excel.
    private func _scaleToFitGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let setup = SheetPrintSetup.read(wb.sheet)
        let fitting = setup.fitWidth != nil || setup.fitHeight != nil
        let wide = fitting ? setup.fitWidth ?? 1 : 0, tall = fitting ? setup.fitHeight ?? 1 : 0
        func pages(_ n: Int) -> String { n == 0 ? "Automatic" : n == 1 ? "1 page" : "\(n) pages" }
        func items(_ width: Bool) -> [MenuFlyoutItemBase] {
            (0...9).map { n in
                MenuFlyoutItem(text: Text(pages(n)), onPressed: {
                    wb.setPageSetup(SheetPrintLayout.fitChange(wide: width ? n : wide, tall: width ? tall : n,
                                                               scale: Int(setup.scale.rounded())))
                })
            } + [MenuFlyoutItem(text: Text("More Pages…"), onPressed: { wb.onCommand?(.pageSetup) })]
        }
        // Three rows share the group's 80 pt, so each is 26 tall (a button's own 28 would overflow by 4).
        func row(_ w: Widget) -> Widget { SizedBox(width: nil, height: 26, child: w) }
        return Chrome.group("Scale to Fit", fluent, [Chrome.rows([
            row(Chrome.menuButton(nil, "Width: " + pages(wide), "Pages wide", fluent, items: items(true))),
            row(Chrome.menuButton(nil, "Height: " + pages(tall), "Pages tall", fluent, items: items(false))),
            row(Chrome.spinner("Scale", setup.scale, fluent, step: 5, unit: "%", minimum: 10) { v in
                // Excel greys the scale while a fit is set.
                if !fitting { wb.setPageSetup(PageSetupChange(scale: Int(min(400, v).rounded()))) }
            }),
        ])])
    }

    /// Sheet Options: gridlines and headings, on screen (View) and on paper (Print).
    private func _sheetOptionsGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let setup = SheetPrintSetup.read(wb.sheet)
        let cap = fluent.typography.caption
        return Chrome.group("Sheet Options", fluent, [Chrome.rows([
            Chrome.textToggle("View Gridlines", wb.sheet.showGridlines, fluent, style: cap) { wb.toggleGridlines() },
            Chrome.textToggle("Print Gridlines", setup.gridlines, fluent, style: cap) {
                wb.setPageSetup(PageSetupChange(gridlines: !setup.gridlines))
            },
        ]), Chrome.rows([
            Chrome.textToggle("View Headings", wb.sheet.showHeadings, fluent, style: cap) { wb.toggleHeadings() },
            Chrome.textToggle("Print Headings", setup.headings, fluent, style: cap) {
                wb.setPageSetup(PageSetupChange(headings: !setup.headings))
            },
        ])])
    }

    private func _sheetsZoomGroup(_ wb: WorkbookController, _ fluent: FluentThemeData) -> Widget {
        let frozen = wb.sheet.freezeRows > 0 || wb.sheet.freezeCols > 0
        return Chrome.group("Window", fluent, [
            Chrome.menuButton(FluentSystemIcons.grid, "Freeze Panes", "Keep rows and columns in view", fluent, items: [
                MenuFlyoutItem(text: Text(frozen ? "Unfreeze Panes" : "Freeze Panes"), onPressed: {
                    wb.freeze(at: frozen ? CellAddress(row: 0, col: 0) : wb.active)
                }),
                MenuFlyoutItem(text: Text("Freeze Top Row"), onPressed: { wb.freeze(at: CellAddress(row: 1, col: 0)) }),
                MenuFlyoutItem(text: Text("Freeze First Column"), onPressed: { wb.freeze(at: CellAddress(row: 0, col: 1)) }),
            ]),
            Chrome.textToggle("Split", wb.sheet.splitPane != nil && !frozen, fluent, style: fluent.typography.caption) {
                wb.onCommand?(.toggleSplit)
            },
            Chrome.textToggle("Gridlines", wb.sheet.showGridlines, fluent, style: fluent.typography.caption) {
                wb.toggleGridlines()
            },
            Chrome.textToggle("Headings", wb.sheet.showHeadings, fluent, style: fluent.typography.caption) { wb.toggleHeadings() },
            Chrome.textToggle("Show Formulas", wb.sheet.showFormulas, fluent, style: fluent.typography.caption) { wb.toggleShowFormulas() },
            Chrome.textToggle("Sheet Right-to-Left", wb.sheet.rightToLeft, fluent, style: fluent.typography.caption) { wb.toggleRightToLeft() },
            Chrome.textToggle("Page Break Preview", wb.breakPreview, fluent, style: fluent.typography.caption) {
                wb.breakPreview.toggle(); wb._notify()
            },
            Chrome.big(FluentSystemIcons.zoomIn, "Zoom In", fluent) { wb.onCommand?(.zoom(1.1)) },
            Chrome.big(FluentSystemIcons.zoomOut, "Zoom Out", fluent) { wb.onCommand?(.zoom(1 / 1.1)) },
            Chrome.big(FluentSystemIcons.grid, "100%", fluent) { wb.onCommand?(.zoom(0)) },
        ])
    }
}

extension Ribbon {
    /// Sheets' Draw tab: the same tools as Writer's and Slides' (pen, highlighter, eraser, the colours, the weight, Draw with
    /// Touch); the strokes lie on the sheet as drawings of their own. Picking a tool puts it in the workbook's hand; leaving
    /// the tab puts it down.
    func _sheetsDrawGroups(_ wb: WorkbookController, _ fluent: FluentThemeData) -> [Widget] {
        func tool(_ icon: IconData, _ label: String, _ t: InkTool) -> Widget {
            Chrome.bigToggle(icon, label, wb.inkTool == t, fluent) { [wb] in wb.inkTool = wb.inkTool == t ? nil : t }
        }
        let inking = wb.inkTool == .pen || wb.inkTool == .highlighter
        let swatches: [Widget] = DrawPalette.colors.map { (name, color) in
            let on = inking && DrawPalette.opaque(wb.inkColor) == color
            return SizedBox(key: ValueKey("draw.color.\(name)"), width: 32, height: 32, child: FlatButton(
                child: Chrome.swatch(color, fluent), tip: name, checked: on, isToggle: true, width: 32, height: 32) { [wb] in
                    wb.inkColor = color
                    if wb.inkTool == nil || wb.inkTool == .eraser { wb.inkTool = .pen }
                })
        }
        let weight = wb.inkTool == .highlighter ? wb.highlighterWeight : wb.penWeight
        return [
            Chrome.group("Tools", fluent, [
                tool(FluentSystemIcons.edit, "Pen", .pen),
                tool(FluentSystemIcons.highlight, "Highlighter", .highlighter),
                tool(FluentSystemIcons.textClearFormatting, "Eraser", .eraser),
            ]),
            Chrome.group("Colour and Weight", fluent, [
                Chrome.rows([Chrome.row(Array(swatches.prefix(4))), Chrome.row(Array(swatches.dropFirst(4)))]),
                Chrome.rows([
                    Chrome.spinner("Weight", weight, fluent, step: 0.5, unit: "pt", minimum: 0.25) { [wb] in
                        let v = max(0.25, min(48, $0))
                        if wb.inkTool == .highlighter { wb.highlighterWeight = v } else { wb.penWeight = v }
                    },
                ]),
            ]),
            Chrome.group("Ink", fluent, [
                Chrome.rows([
                    Chrome.textToggle("Draw with Touch", wb.inkWithTouch, fluent) { [wb] in wb.inkWithTouch = !wb.inkWithTouch },
                    Chrome.small(FluentSystemIcons.delete, "Clear Ink", fluent, enabled: wb.hasInk) { [wb] in wb.clearInk() },
                ]),
            ]),
        ]
    }
}
