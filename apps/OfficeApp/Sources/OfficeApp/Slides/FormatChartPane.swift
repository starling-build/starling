// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// S-CH-1: the chart's Format pane (PowerPoint's Format Data Series and Format Axis): one element at a time, picked at
// the top. A series' fill and border; the value axis' bounds, major unit and order; the category axis' order; the text
// size of the chart, its title, legend and each axis' labels. Each
// change is one undo step, and a chart from a file saves it through its own part (ChartPartPatcher).

import Flutter
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// The edits behind the Format pane, apart from it so they can be tested.
enum ChartFormat {
    /// The elements the pane formats: series by place, then the two axes.
    static let valueAxis = -1, categoryAxis = -2, chartArea = -3, chartTitle = -4, legend = -5

    static func elements(_ c: Chart) -> [(Int, String)] {
        var out: [(Int, String)] = [(chartArea, "Chart Area")]
        if c.title != nil { out.append((chartTitle, "Chart Title")) }
        if c.legend { out.append((legend, "Legend")) }
        if !c.type.isPie {
            out += c.series.indices.map { i in (i, "Series \"\(c.series[i].name.isEmpty ? "Series \(i + 1)" : c.series[i].name)\"") }
        }
        if c.type.hasAxes && c.type != .radar && c.type != .scatter {
            out.append((valueAxis, c.type == .bar ? "Horizontal (Value) Axis" : "Vertical (Value) Axis"))
            out.append((categoryAxis, c.type == .bar ? "Vertical (Category) Axis" : "Horizontal (Category) Axis"))
        }
        return out
    }

    /// The size an element's text is drawn in (its own, else what it takes from the chart), in points.
    static func size(_ c: Chart, _ e: Int) -> Double {
        switch e {
        case chartTitle: return c.titleSize ?? c.textSize.map { ($0 * 1.2).rounded() } ?? 18.6
        case legend: return c.legendSize ?? c.baseTextSize
        case valueAxis: return c.valueLabelSize ?? c.baseTextSize
        case categoryAxis: return c.categoryLabelSize ?? c.baseTextSize
        default: return c.baseTextSize
        }
    }

    /// The element's text set in `pt` points. The chart's own size is what the rest takes where it says none.
    static func setSize(_ c: inout Chart, _ e: Int, _ pt: Double) {
        switch e {
        case chartTitle: c.titleSize = pt
        case legend: c.legendSize = pt; c.legendSized = true
        case valueAxis: c.valueLabelSize = pt
        case categoryAxis: c.categoryLabelSize = pt
        case chartArea: c.textSize = pt; c.sizeUnstated = false
        default: break
        }
    }

    /// Values in reverse order applies (the bar chart's value axis is the one drawn reversed so far).
    static func canReverse(_ c: Chart) -> Bool { c.type == .bar }

    /// Categories in reverse order applies: a bar chart's run top to bottom, a column, line or area chart's right to left.
    static func canReverseCategories(_ c: Chart) -> Bool { [.bar, .column, .line, .area].contains(c.type) }

    /// Whether series `i` is drawn as a line (its colour is the line's, and it has no border of its own).
    static func isLine(_ c: Chart) -> Bool { c.type == .line || c.type == .scatter || (c.type == .radar && !c.radarFilled) }

    /// The series' fill: a colour of its own, or nil for the style's (Automatic).
    static func setFill(_ c: inout Chart, _ i: Int, _ colour: Color?) {
        guard c.series.indices.contains(i) else { return }
        c.series[i].color = colour
        c.series[i].colorXML = nil
        c.series[i].scheme = nil
    }

    /// The series' border: a colour and width, or nil for none.
    static func setBorder(_ c: inout Chart, _ i: Int, _ colour: Color?, width: Double? = nil) {
        guard c.series.indices.contains(i) else { return }
        c.series[i].outline = colour
        if let width { c.series[i].outlineWidth = width }
    }
}

final class FormatChartPane: StatefulWidget {
    let chart: () -> Chart?
    let set: (Chart) -> Void
    let accents: [Color]
    let onClose: () -> Void
    let onFieldFocus: ((Bool) -> Void)?

    init(key: (any Key)? = nil, chart: @escaping () -> Chart?, set: @escaping (Chart) -> Void, accents: [Color],
         onClose: @escaping () -> Void, onFieldFocus: ((Bool) -> Void)? = nil) {
        self.chart = chart
        self.set = set
        self.accents = accents
        self.onClose = onClose
        self.onFieldFocus = onFieldFocus
        super.init(key: key)
    }

    /// A slide's chart.
    convenience init(key: (any Key)? = nil, deck: DeckController, shape: SlideShape, onClose: @escaping () -> Void,
                     onFieldFocus: ((Bool) -> Void)? = nil) {
        self.init(key: key, chart: { shape.chart }, set: { deck.setChart(shape, $0, coalesce: nil) }, accents: deck.theme.accents, onClose: onClose,
                  onFieldFocus: onFieldFocus)
    }

    override func createState() -> State<StatefulWidget> { FormatChartPaneState() }
}

final class FormatChartPaneState: State<StatefulWidget> {
    private var _w: FormatChartPane { widget as! FormatChartPane }
    private var _element = 0
    private var _controllers: [String: TextEditingController] = [:]
    private var _shown: [String: String] = [:]
    private var _focused: Set<String> = []

    override func dispose() {
        for c in _controllers.values { c.dispose() }
        if !_focused.isEmpty { _w.onFieldFocus?(false) }
        super.dispose()
    }

    private func _focus(_ id: String, _ on: Bool) {
        let was = !_focused.isEmpty
        if on { _focused.insert(id) } else { _focused.remove(id) }
        if was != !_focused.isEmpty { _w.onFieldFocus?(!_focused.isEmpty) }
    }

    /// The controller for `id`, its text brought up to `value` when that has changed since it was last set.
    private func _field(_ id: String, _ value: String) -> TextEditingController {
        let c = _controllers[id] ?? { let n = TextEditingController(text: value); _controllers[id] = n; _shown[id] = value; return n }()
        if _shown[id] != value { c.text = value; _shown[id] = value }
        return c
    }

    private func _edit(_ change: (inout Chart) -> Void) {
        guard var c = _w.chart() else { return }
        let before = c
        change(&c)
        if c != before { _w.set(c) }
        setState {}
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        guard let chart = _w.chart() else { return SizedBox(width: 0, height: 0, child: nil) }
        let caption = fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary)
        let elements = ChartFormat.elements(chart)
        if !elements.contains(where: { $0.0 == _element }) { _element = elements.first?.0 ?? 0 }
        func gap(_ h: Double) -> Widget { SizedBox(width: nil, height: h, child: nil) }
        /// A field applied on Enter or on leaving it; `parse` nil puts the shown text back.
        func field<T>(_ id: String, _ label: String, _ shown: String, unit: String = "", enabled: Bool = true,
                      parse: @escaping (String) -> T??, _ apply: @escaping (T?) -> Void) -> Widget {
            let key = "\(_element).\(id)"
            let c = _field(key, shown)
            let submit: (String) -> Void = { [weak self] text in
                if let v = parse(text) { apply(v) } else { c.text = shown; self?._shown[key] = shown }
            }
            return Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 6), child: Row(children: [
                SizedBox(width: 120, height: nil, child: Text(label, style: caption)),
                SizedBox(key: ValueKey("fmtchart.\(id)"), width: 90, height: Chrome.fieldHeight, child: FluentTextBox(
                    controller: c, onSubmitted: submit, enabled: enabled,
                    onFocusChanged: { [weak self] on in
                        self?._focus(key, on)
                        if !on, c.text != shown { submit(c.text) }
                    })),
                SizedBox(width: 6, height: nil, child: nil),
                Text(unit, style: caption),
            ]))
        }
        /// "RRGGBB"; empty is nil (automatic).
        func hex(_ t: String) -> Color?? {
            let s = FormatShapePaneState.digits(t)
            if s.isEmpty { return .some(nil) }
            return FormatShapePaneState.parseHex(s).map { Color(Int64(0xFF00_0000) | Int64($0)) }
        }
        /// A number; empty is nil (automatic) where `auto` allows it.
        func number(_ auto: Bool, min lo: Double? = nil) -> (String) -> Double?? {
            { t in
                let s = FormatShapePaneState.digits(t)
                if s.isEmpty { return auto ? .some(nil) : nil }
                guard let v = Double(s), lo.map({ v >= $0 }) ?? true else { return nil }
                return .some(v)
            }
        }
        let num: (Double?) -> String = { $0.map(FormatShapePaneState.text) ?? "" }

        var rows: [Widget] = []
        let i = _element
        let sizeField = { [weak self] (label: String) -> Widget in
            field("size", label, FormatShapePaneState.text(ChartFormat.size(chart, i)), unit: "pt", parse: number(false, min: 1)) { v in
                guard let v, v <= 400 else { return }
                self?._edit { ChartFormat.setSize(&$0, i, v) }
            }
        }
        if chart.series.indices.contains(i) {
            let s = chart.series[i]
            let line = ChartFormat.isLine(chart)
            rows += [Text(line ? "Line" : "Fill", style: fluent.typography.bodyStrong), gap(6),
                     Checkbox(key: ValueKey("fmtchart.fill.auto"), checked: s.color == nil, onChanged: { [weak self] v in
                         guard let self, let c = self._w.chart() else { return }
                         let shown = c.color(series: i, accents: self._w.accents)
                         self._edit { ChartFormat.setFill(&$0, i, (v ?? false) ? nil : shown) }
                     }, content: Text("Automatic")), gap(6),
                     field("fill", "Colour (hex)", s.color.map(FormatShapePaneState.hex) ?? "", enabled: s.color != nil, parse: hex) { [weak self] v in
                         self?._edit { ChartFormat.setFill(&$0, i, v) }
                     }]
            if !line {
                rows += [gap(8), Text("Border", style: fluent.typography.bodyStrong), gap(6),
                         Checkbox(key: ValueKey("fmtchart.border.none"), checked: s.outline == nil, onChanged: { [weak self] v in
                             self?._edit { ChartFormat.setBorder(&$0, i, (v ?? false) ? nil : Color(0xFF40_4040)) }
                         }, content: Text("No line")), gap(6),
                         field("border", "Colour (hex)", s.outline.map(FormatShapePaneState.hex) ?? "", enabled: s.outline != nil,
                               parse: hex) { [weak self] v in
                             self?._edit { ChartFormat.setBorder(&$0, i, v) }
                         },
                         field("border.width", "Width", FormatShapePaneState.text(s.outlineWidth), unit: "pt", enabled: s.outline != nil,
                               parse: number(false, min: 0)) { [weak self] v in
                             guard let v else { return }
                             self?._edit { ChartFormat.setBorder(&$0, i, $0.series[i].outline, width: v) }
                         }]
            }
        } else if i == ChartFormat.valueAxis {
            rows += [Text("Axis Options", style: fluent.typography.bodyStrong), gap(4),
                     Text("Leave a bound empty for Auto", style: caption), gap(6),
                     field("min", "Minimum", num(chart.valueMin), parse: number(true)) { [weak self] v in self?._edit { $0.valueMin = v } },
                     field("max", "Maximum", num(chart.valueMax), parse: number(true)) { [weak self] v in self?._edit { $0.valueMax = v } },
                     field("major", "Major unit", num(chart.valueStep), parse: number(true, min: 1e-9)) { [weak self] v in
                         self?._edit { $0.valueStep = v }
                     },
                     ChartFormat.canReverse(chart) ? Checkbox(key: ValueKey("fmtchart.value.reversed"), checked: chart.valueReversed, onChanged: { [weak self] v in
                         self?._edit { $0.valueReversed = v ?? false }
                     }, content: Text("Values in reverse order")) : gap(0),
                     gap(8), Text("Text", style: fluent.typography.bodyStrong), gap(6), sizeField("Label size")]
        } else if i == ChartFormat.categoryAxis {
            rows += [Text("Axis Options", style: fluent.typography.bodyStrong), gap(6),
                     !ChartFormat.canReverseCategories(chart) ? gap(0) : Checkbox(key: ValueKey("fmtchart.category.reversed"), checked: chart.categoryReversed, onChanged: { [weak self] v in
                         self?._edit { $0.categoryReversed = v ?? false }
                     }, content: Text("Categories in reverse order")),
                     gap(8), Text("Text", style: fluent.typography.bodyStrong), gap(6), sizeField("Label size")]
        } else {
            rows += [Text("Text", style: fluent.typography.bodyStrong), gap(6), sizeField("Font size")]
        }

        let header = Row(children: [
            Expanded(child: Text("Format Chart", style: fluent.typography.bodyStrong)),
            IconButton(icon: Icon(FluentSystemIcons.close, size: 14, color: fluent.resources.textFillColorPrimary),
                       onPressed: { [weak self] in self?._w.onClose() }),
        ])
        let picker = SizedBox(width: 260, height: nil, child: ComboBox<Int>(
            key: ValueKey("fmtchart.element"), value: _element,
            items: elements.map { ComboBoxItem<Int>(value: $0.0, child: Text($0.1)) },
            onChanged: { [weak self] v in if let v { self?.setState { self?._element = v } } }))
        let body = Column(crossAxisAlignment: .start, children: [header, gap(10), picker, gap(14)] + rows)
        return SizedBox(width: 300, height: nil, child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border(left: BorderSide(color: fluent.resources.controlStrokeColorDefault, width: 1))),
            child: SingleChildScrollView(child: Padding(padding: EdgeInsets(all: 12), child: body))))
    }
}
