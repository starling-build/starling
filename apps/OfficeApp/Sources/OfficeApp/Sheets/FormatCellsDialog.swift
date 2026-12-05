// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-FM-1: the Format Cells dialog (⌘1 / Ctrl+1, the Home tab's Format button,
// the cell context menu). It starts from the active cell's format, and on OK
// hands back only what changed (CellFormatEdit), so the other cells of a
// selection keep their own fonts and fills. Tabs hold what the model keeps
// today; custom number codes (X-FM-2), border lines and colours (X-FM-3) and
// indent and orientation (X-FM-4) add to them in their own changes.

import Flutter
import FlutterSwiftBridge

final class FormatCellsDialog: StatefulWidget {
    let start: CellFormatEdit.Values
    let onApply: (CellFormatEdit) -> Void
    let onClose: () -> Void
    /// The tab to open on (3 is Border).
    var startTab = 0
    /// What the Number tab's sample shows: the active cell's value (nil for an empty cell, which shows a stand-in).
    var sample: CellValue? = nil
    init(start: CellFormatEdit.Values, onApply: @escaping (CellFormatEdit) -> Void, onClose: @escaping () -> Void) {
        self.start = start; self.onApply = onApply; self.onClose = onClose
        super.init()
    }
    override func createState() -> State<StatefulWidget> { FormatCellsDialogState() }

    /// Space between two fields stacked in one group, and between groups (the Fluent dialog spacing).
    static let fieldGap = 8.0
    static let groupGap = 12.0

    /// The line styles a side can take (the names the file format uses).
    static let lineKinds: [(String, String)] = [
        ("Thin", "thin"), ("Medium", "medium"), ("Thick", "thick"), ("Double", "double"),
        ("Dashed", "dashed"), ("Dotted", "dotted"), ("Hair", "hair"),
    ]

    static let swatches: [(String, UInt32)] = [
        ("Black", 0x000000), ("White", 0xFFFFFF), ("Dark Gray", 0x595959), ("Light Gray", 0xD9D9D9),
        ("Dark Red", 0xC00000), ("Red", 0xFF0000), ("Orange", 0xFFC000), ("Yellow", 0xFFFF00),
        ("Light Green", 0x92D050), ("Green", 0x00B050), ("Light Blue", 0x00B0F0), ("Blue", 0x0070C0),
        ("Dark Blue", 0x002060), ("Purple", 0x7030A0),
    ]
}

final class FormatCellsDialogState: State<StatefulWidget> {
    private var _w: FormatCellsDialog { widget as! FormatCellsDialog }
    /// The values the dialog shows; `_w.start` is what they are compared with on OK.
    private(set) var values: CellFormatEdit.Values!
    private let _fontName = TextEditingController()
    private let _fontSize = TextEditingController()
    private let _code = TextEditingController()
    /// Why the typed code cannot be kept (nil when it can); OK waits until it can.
    private(set) var codeProblem: String?
    /// The Number tab's choices: the category and its options. `.custom` is a code no category makes.
    private(set) var spec = NumberSpec()
    /// Custom was picked from the list: it stays selected while a code is typed, even one a category makes.
    private var _forceCustom = false

    override func initState() {
        super.initState()
        values = _w.start
        _code.text = values.numberFormat
        if let d = NumberSpec.detect(values.numberFormat) { spec = d } else { spec.category = .custom }
        _fontName.text = values.fontName ?? ""
        _fontSize.text = values.fontSize.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    override func dispose() {
        _fontName.dispose(); _fontSize.dispose(); _code.dispose()
        super.dispose()
    }

    private func _set(_ change: (inout CellFormatEdit.Values) -> Void) { setState { change(&values) } }

    private func _ok() {
        if codeProblem != nil { return }
        _w.onApply(CellFormatEdit.between(_w.start, values))
        _w.onClose()
    }

    override func build(_ context: BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let shell = DialogShell(
            title: "Format Cells",
            tabs: [
                DialogTab(title: "Number", page: _numberPage(fluent)),
                DialogTab(title: "Alignment", page: _alignmentPage(fluent)),
                DialogTab(title: "Font", page: _fontPage(fluent)),
                DialogTab(title: "Border", page: _borderPage(fluent)),
                DialogTab(title: "Fill", page: _fillPage(fluent)),
                DialogTab(title: "Protection", page: _protectionPage(fluent)),
            ],
            width: 600, onOK: { [weak self] in self?._ok() }, onCancel: { [weak self] in self?._w.onClose() })
        shell.startTab = _w.startTab
        return shell
    }

    // MARK: pages

    private func _column(_ rows: [Widget]) -> Widget {
        Padding(padding: EdgeInsets(all: 8), child: Column(crossAxisAlignment: .start, children: rows))
    }

    private func _choice(_ id: String, _ label: String, selected: Bool, _ action: @escaping () -> Void) -> Widget {
        SizedBox(key: ValueKey(id), width: nil, height: Chrome.tap(28), child: FlatButton(
            child: Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 0), child: Text(label)),
            checked: selected, width: nil, height: Chrome.tap(28), alignLeft: true, action: action))
    }

    private func _check(_ id: String, _ label: String, _ on: Bool, _ set: @escaping (inout CellFormatEdit.Values, Bool) -> Void) -> Widget {
        Checkbox(key: ValueKey(id), checked: on, onChanged: { [weak self] v in self?._set { set(&$0, v ?? false) } }, content: Text(label))
    }

    /// A check box in a row of them: each gets its own column, so a label never runs into the next box.
    private func _rowCheck(_ id: String, _ label: String, _ on: Bool, _ set: @escaping (inout CellFormatEdit.Values, Bool) -> Void) -> Widget {
        SizedBox(width: Chrome.labelWidth(130), child: _check(id, label, on, set))
    }

    /// The category the list shows selected.
    var category: NumberCategory { _forceCustom ? .custom : spec.category }

    /// Writes the choices' code into the value and the code box (inside a `setState`).
    private func _writeSpec() {
        let c = spec.code
        _code.text = c
        codeProblem = nil
        values.numberFormat = c
    }

    private func _pickCategory(_ c: NumberCategory) {
        setState {
            _forceCustom = c == .custom
            if c == .custom { spec.category = .custom; return }
            spec.category = c
            spec.type = min(spec.type, max(0, NumberSpec.typeCount(c) - 1))
            _writeSpec()
        }
    }

    /// An option changed: the choices make a new code.
    private func _option(_ change: @escaping (inout NumberSpec) -> Void) {
        setState {
            if spec.category == .custom || spec.category == .general { return }
            change(&spec)
            spec.decimals = min(max(spec.decimals, 0), NumberSpec.maxDecimals)
            _writeSpec()
        }
    }

    /// A code typed in the box: kept if it can be, and the list follows it to the category that makes it (Custom if none).
    private func _typeCode(_ t: String) {
        setState {
            codeProblem = NumberFormat.problem(t)
            guard codeProblem == nil else { return }
            values.numberFormat = t
            if let d = NumberSpec.detect(t) { spec = d } else { spec.category = .custom }
        }
    }

    /// 14 March 2012, 13:30:55: what the date and time lists show.
    private static let sampleStamp: Double = {
        let day: Double = Double(ExcelDate.serial(2012, 3, 14))
        let seconds: Double = 13.0 * 3600.0 + 30.0 * 60.0 + 55.0
        return day + seconds / 86400.0
    }()

    private func _numberPage(_ fluent: FluentThemeData) -> Widget {
        let caption = fluent.typography.caption
        let cat = category
        let value = _w.sample
        func shown(_ code: String, _ v: CellValue) -> String { NumberFormat.display(v, code).text }
        let sampleText = shown(values.numberFormat, value ?? .number(1234.5678))
        var options: [Widget] = []

        func stepper() -> Widget {
            Row(children: [
                SizedBox(width: Chrome.labelWidth(110), child: Text("Decimal places")),
                SizedBox(key: ValueKey("fc-num-dec-less"), width: nil, height: Chrome.tap(28), child: FlatButton(child: Text("−"), checked: false, width: Chrome.tap(32), height: Chrome.tap(28), action: { [weak self] in self?._option { $0.decimals -= 1 } })),
                SizedBox(key: ValueKey("fc-num-dec"), width: 40, child: Center(child: Text("\(spec.decimals)"))),
                SizedBox(key: ValueKey("fc-num-dec-more"), width: nil, height: Chrome.tap(28), child: FlatButton(child: Text("+"), checked: false, width: Chrome.tap(32), height: Chrome.tap(28), action: { [weak self] in self?._option { $0.decimals += 1 } })),
            ])
        }
        func symbols() -> Widget {
            Row(children: [
                SizedBox(width: Chrome.labelWidth(110), child: Text("Symbol")),
                SizedBox(width: 160, child: ComboBox<Int>(
                    key: ValueKey("fc-num-symbol"), value: spec.symbol,
                    items: NumberSpec.symbols.enumerated().map { ComboBoxItem<Int>(value: $0.offset, child: Text($0.element.label)) },
                    onChanged: { [weak self] v in if let v { self?._option { $0.symbol = v } } }, semanticLabel: "Symbol")),
            ])
        }
        func negatives() -> Widget {
            var rows: [Widget] = [Text("Negative numbers", style: fluent.typography.bodyStrong)]
            for i in 0 ..< 4 {
                var probe = spec; probe.negative = i
                let r = NumberFormat.display(.number(-1234.1), probe.code)
                rows.append(_choice("fc-num-neg-\(i)", r.text + (r.color != nil ? "  (red)" : ""), selected: spec.negative == i) { [weak self] in self?._option { $0.negative = i } })
            }
            return Column(crossAxisAlignment: .start, children: rows)
        }
        func types(_ labels: [String]) -> Widget {
            var items: [Widget] = []
            for (i, l) in labels.enumerated() {
                items.append(SizedBox(width: 190, child: _choice("fc-num-type-\(i)", l, selected: spec.type == i) { [weak self] in self?._option { $0.type = i } }))
            }
            return Column(crossAxisAlignment: .start, children: [Text("Type", style: fluent.typography.bodyStrong), Wrap(spacing: 4, runSpacing: 0, children: items)])
        }
        func locales() -> Widget {
            Row(children: [
                SizedBox(width: Chrome.labelWidth(110), child: Text("Locale")),
                SizedBox(width: 200, child: ComboBox<Int>(
                    key: ValueKey("fc-num-locale"), value: spec.locale,
                    items: NumberSpec.locales.enumerated().map { ComboBoxItem<Int>(value: $0.offset, child: Text($0.element.label)) },
                    onChanged: { [weak self] v in if let v { self?._option { $0.locale = v } } }, semanticLabel: "Locale")),
            ])
        }

        switch cat {
        case .general: options = [Text("General cells have no specific number format.", style: caption)]
        case .number:
            options = [stepper(), Checkbox(key: ValueKey("fc-num-thousands"), checked: spec.thousands, onChanged: { [weak self] on in self?._option { $0.thousands = on ?? false } }, content: Text("Use 1000 Separator (,)")), negatives()]
        case .currency: options = [stepper(), symbols(), negatives()]
        case .accounting:
            options = [stepper(), symbols(), Text("Lines up the currency symbols and decimal points in a column.", style: caption)]
        case .date: options = [types(NumberSpec.typeLabels(.date, sample: Self.sampleStamp)), locales(),
                               Text("* follows the date setting of the computer.", style: caption)]
        case .time: options = [types(NumberSpec.typeLabels(.time, sample: Self.sampleStamp)), locales(),
                               Text("* follows the time setting of the computer.", style: caption)]
        case .percentage: options = [stepper(), Text("Multiplies the cell value by 100 and shows a percent sign.", style: caption)]
        case .fraction: options = [types(NumberSpec.typeLabels(.fraction, sample: 0))]
        case .scientific: options = [stepper()]
        case .text: options = [Text("Text cells show what was typed, even a number.", style: caption)]
        case .special: options = [types(NumberSpec.typeLabels(.special, sample: 0))]
        case .custom:
            var hint = "Type a format code, or pick a category and change its options."
            if let d = NumberSpec.detect(values.numberFormat), d.category != .custom { hint = "This is also the \(d.category.rawValue) category." }
            options = [Text(codeProblem ?? hint, style: caption)]
        }

        var categoryRows: [Widget] = []
        for c in NumberCategory.allCases {
            categoryRows.append(SizedBox(width: Chrome.labelWidth(120), child: _choice("fc-num-cat-\(c.rawValue)", c.rawValue, selected: cat == c) { [weak self] in self?._pickCategory(c) }))
        }
        var rightRows: [Widget] = [
            Text("Sample", style: fluent.typography.bodyStrong),
            SizedBox(key: ValueKey("fc-num-sample"), width: 300, height: Chrome.fieldHeight, child: Text(sampleText)),
            SizedBox(height: FormatCellsDialog.fieldGap),
        ]
        for option in options {
            rightRows.append(option)
            rightRows.append(SizedBox(height: FormatCellsDialog.fieldGap))
        }
        let codeBox: Widget = SizedBox(key: ValueKey("fc-num-code"), width: 220, height: Chrome.fieldHeight, child: FluentTextBox(controller: _code, onChanged: { [weak self] t in self?._typeCode(t) }))
        rightRows.append(Row(children: [SizedBox(width: Chrome.labelWidth(90), child: Text("Format code")), codeBox]))
        if let problem = codeProblem, cat != .custom { rightRows.append(Text(problem, style: caption)) }
        let list: Widget = Column(crossAxisAlignment: .start, children: categoryRows)
        let right: Widget = Expanded(child: Column(crossAxisAlignment: .start, children: rightRows))
        return _column([Row(crossAxisAlignment: .start, children: [list, SizedBox(width: FormatCellsDialog.groupGap), right])])
    }

    /// Indent steps: more or fewer; text that is not yet aligned to a side moves to the left, as Excel does.
    private func _indent(_ by: Int) {
        _set {
            $0.indent = max(0, min(15, $0.indent + by))
            if $0.indent > 0, $0.hAlign == .general || $0.hAlign == .center { $0.hAlign = .left }
        }
    }

    private func _alignmentPage(_ fluent: FluentThemeData) -> Widget {
        let h: [(String, CellStyle.HAlign)] = [("General", .general), ("Left", .left), ("Center", .center), ("Right", .right)]
        let v: [(String, CellStyle.VAlign)] = [("Top", .top), ("Middle", .center), ("Bottom", .bottom)]
        // Rotation: the quarter turns the sheet draws; any other angle in the file is kept until one of these is picked.
        let r: [(String, Int)] = [("Horizontal", 0), ("Up", 90), ("Down", 180)]
        let turned = r.contains { $0.1 == values.rotation }
        let degrees = values.rotation > 90 ? values.rotation - 90 : values.rotation
        let note = (values.rotation == 255 ? "Stacked text" : "Text turned \(degrees) degrees") + " in the file; kept unless you pick one above."
        return _column([
            Text("Horizontal", style: fluent.typography.bodyStrong),
            Row(children: h.map { n, a in
                _choice("fc-h-\(n)", n, selected: values.hAlign == a && !values.justify && !values.centerAcross) { [weak self] in self?._set { $0.hAlign = a; $0.centerAcross = false; $0.justify = false } }
            } + [
                _choice("fc-h-Justify", "Justify", selected: values.justify) { [weak self] in self?._set { $0.hAlign = .left; $0.justify = true; $0.wrap = true } },
            ]),
            Row(children: [
                _choice("fc-h-CenterAcross", "Center Across Selection", selected: values.centerAcross) { [weak self] in self?._set { $0.hAlign = .center; $0.centerAcross = true; $0.justify = false } },
            ]),
            Row(children: [
                SizedBox(width: Chrome.labelWidth(60), child: Text("Indent")),
                SizedBox(key: ValueKey("fc-indent-less"), width: nil, height: Chrome.tap(28), child: FlatButton(child: Text("−"), checked: false, width: Chrome.tap(32), height: Chrome.tap(28), action: { [weak self] in self?._indent(-1) })),
                SizedBox(width: 40, child: Center(child: Text("\(values.indent)"))),
                SizedBox(key: ValueKey("fc-indent-more"), width: nil, height: Chrome.tap(28), child: FlatButton(child: Text("+"), checked: false, width: Chrome.tap(32), height: Chrome.tap(28), action: { [weak self] in self?._indent(1) })),
            ]),
            Text("Vertical", style: fluent.typography.bodyStrong),
            Row(children: v.map { n, a in _choice("fc-v-\(n)", n, selected: values.vAlign == a) { [weak self] in self?._set { $0.vAlign = a } } }),
            Text("Text direction", style: fluent.typography.bodyStrong),
            Row(children: r.map { n, d in _choice("fc-rot-\(n)", n, selected: values.rotation == d) { [weak self] in self?._set { $0.rotation = d } } }),
            turned ? SizedBox(width: 1, height: 1) : Text(note, style: fluent.typography.caption),
            _check("fc-wrap", "Wrap text", values.wrap) { $0.wrap = $1 },
            _check("fc-shrink", "Shrink to fit", values.shrink) { $0.shrink = $1 },
        ])
    }

    private func _fontPage(_ fluent: FluentThemeData) -> Widget {
        _column([
            Row(children: [
                SizedBox(width: Chrome.labelWidth(60), child: Text("Font")),
                SizedBox(key: ValueKey("fc-font-name"), width: 200, height: Chrome.fieldHeight, child: FluentTextBox(controller: _fontName, onChanged: { [weak self] t in
                    self?._set { $0.fontName = t.isEmpty ? nil : t }
                })),
            ]),
            SizedBox(height: FormatCellsDialog.fieldGap),
            Row(children: [
                SizedBox(width: Chrome.labelWidth(60), child: Text("Size")),
                SizedBox(key: ValueKey("fc-font-size"), width: 80, height: Chrome.fieldHeight, child: FluentTextBox(controller: _fontSize, onChanged: { [weak self] t in
                    // (Text that is not a size leaves the size as it was.)
                    if let z = Double(t), z > 0, z < 410 { self?._set { $0.fontSize = z } } else if t.isEmpty { self?._set { $0.fontSize = nil } }
                })),
            ]),
            SizedBox(height: FormatCellsDialog.groupGap),
            Row(children: [
                _rowCheck("fc-bold", "Bold", values.bold) { $0.bold = $1 },
                _rowCheck("fc-italic", "Italic", values.italic) { $0.italic = $1 },
            ]),
            Wrap(children: [
                // Excel's Effects: Strikethrough, Superscript, Subscript. The two scripts are exclusive,
                // so ticking one clears the other.
                _rowCheck("fc-strike", "Strikethrough", values.strike) { $0.strike = $1 },
                _rowCheck("fc-superscript", "Superscript", values.script == 1) { $0.script = $1 ? 1 : 0 },
                _rowCheck("fc-subscript", "Subscript", values.script == -1) { $0.script = $1 ? -1 : 0 },
            ]),
            SizedBox(height: FormatCellsDialog.groupGap),
            // Excel's Underline list: None, Single, Double and the two accounting kinds.
            Row(children: [
                SizedBox(width: 72, child: Text("Underline")),
                SizedBox(width: 200, height: nil, child: ComboBox<String>(
                    key: ValueKey("fc-underline"), value: values.underline ?? "none",
                    items: [("none", "None"), ("single", "Single"), ("double", "Double"),
                            ("singleAccounting", "Single Accounting"), ("doubleAccounting", "Double Accounting")]
                        .map { ComboBoxItem<String>(value: $0.0, child: Text($0.1)) },
                    onChanged: { [weak self] v in if let v { self?._set { $0.underline = v == "none" ? nil : v } } },
                    semanticLabel: "Underline")),
            ]),
            SizedBox(height: FormatCellsDialog.groupGap),
            Text("Text colour", style: fluent.typography.bodyStrong),
            _swatches("fc-color", values.color, noneLabel: "Automatic") { [weak self] c in self?._set { $0.color = c } },
        ])
    }

    private func _borderPage(_ fluent: FluentThemeData) -> Widget {
        _column([
            Text("Draw a line on", style: fluent.typography.bodyStrong),
            _check("fc-border-top", "Top", values.top) { $0.top = $1 },
            _check("fc-border-left", "Left", values.left) { $0.left = $1 },
            _check("fc-border-bottom", "Bottom", values.bottom) { $0.bottom = $1 },
            _check("fc-border-right", "Right", values.right) { $0.right = $1 },
            Row(children: [
                _choice("fc-border-all", "All sides", selected: false) { [weak self] in self?._set { $0.top = true; $0.left = true; $0.bottom = true; $0.right = true } },
                _choice("fc-border-none", "None", selected: false) { [weak self] in self?._set { $0.top = false; $0.left = false; $0.bottom = false; $0.right = false } },
            ]),
            Text("Line style", style: fluent.typography.bodyStrong),
            Wrap(spacing: 4, runSpacing: 4, children: FormatCellsDialog.lineKinds.map { name, kind in
                SizedBox(width: Chrome.labelWidth(90), height: Chrome.tap(28), child: _choice("fc-line-\(name)", name, selected: values.lineKind == kind) { [weak self] in
                    self?._set { $0.lineKind = kind }
                })
            }),
            Text("Line colour", style: fluent.typography.bodyStrong),
            _swatches("fc-line-color", values.lineColor, noneLabel: "Automatic") { [weak self] c in self?._set { $0.lineColor = c } },
        ])
    }

    private func _protectionPage(_ fluent: FluentThemeData) -> Widget {
        _column([
            _check("fc-locked", "Locked", values.locked) { $0.locked = $1 },
            _check("fc-hidden", "Hidden (hide the formula)", values.formulaHidden) { $0.formulaHidden = $1 },
            Text("Locking has no effect until the sheet is protected (Review > Protect Sheet).", style: fluent.typography.caption),
        ])
    }

    private func _fillPage(_ fluent: FluentThemeData) -> Widget {
        _column([
            Text("Background colour", style: fluent.typography.bodyStrong),
            _swatches("fc-fill", values.fill, noneLabel: "No fill") { [weak self] c in self?._set { $0.fill = c } },
            SizedBox(height: FormatCellsDialog.groupGap),
            Text("Pattern Color", style: fluent.typography.bodyStrong),
            _swatches("fc-pattern-color", values.patternColor, noneLabel: "Automatic") { [weak self] c in self?._set { $0.patternColor = c } },
            SizedBox(height: FormatCellsDialog.groupGap),
            Text("Pattern Style", style: fluent.typography.bodyStrong),
            Wrap(spacing: 4, runSpacing: 4, children: [
                _choice("fc-pattern-none", "None", selected: values.pattern == nil) { [weak self] in self?._set { $0.pattern = nil } },
                _choice("fc-pattern-solid", "Solid", selected: values.pattern == "solid") { [weak self] in self?._set { $0.pattern = "solid" } },
            ] + CellPattern.kinds.map { kind, name in
                SizedBox(key: ValueKey("fc-pattern-\(kind)"), width: Chrome.tap(28), height: Chrome.tap(28), child: FlatButton(
                    child: SizedBox(width: 18, height: 18, child: CustomPaint(painter: CellPatternSwatchPainter(
                        CellPattern(kind: kind, color: values.patternColor, background: values.fill), pixel: 1))),
                    tip: name, checked: values.pattern == kind, action: { [weak self] in self?._set { $0.pattern = kind } }))
            }),
            SizedBox(height: FormatCellsDialog.groupGap),
            Text("Sample", style: fluent.typography.bodyStrong),
            SizedBox(key: ValueKey("fc-fill-sample"), width: 240, height: 36, child: CustomPaint(painter: CellPatternSwatchPainter(
                values.pattern.flatMap { $0 == "solid" ? nil : CellPattern(kind: $0, color: values.patternColor, background: values.fill) },
                solid: values.pattern == "solid" ? (values.patternColor ?? 0) : values.fill, pixel: 1))),
        ])
    }

    private func _swatches(_ id: String, _ current: UInt32?, noneLabel: String, _ pick: @escaping (UInt32?) -> Void) -> Widget {
        Column(crossAxisAlignment: .start, children: [
            _choice("\(id)-none", noneLabel, selected: current == nil) { pick(nil) },
            Wrap(spacing: 4, runSpacing: 4, children: FormatCellsDialog.swatches.map { name, rgb in
                SizedBox(key: ValueKey("\(id)-\(name)"), width: Chrome.tap(28), height: Chrome.tap(28), child: FlatButton(
                    child: DecoratedBox(decoration: BoxDecoration(color: Color(Int64(0xFF000000 | rgb))), child: SizedBox(width: 18, height: 18)),
                    tip: name, checked: current == rgb, action: { pick(rgb) }))
            }),
        ])
    }
}
