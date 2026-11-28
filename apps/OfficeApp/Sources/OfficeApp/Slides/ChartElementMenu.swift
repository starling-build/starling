// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// S-CH-1: Chart Design > Add Chart Element (PowerPoint's and Word's): each element's choices as Office offers them for
// the chart's kind, as edits of the chart. A file chart saves them through its own part (ChartPartPatcher).

import Flutter
import FluentSystemIcons

/// The edits behind Add Chart Element, apart from the menu so they can be tested.
enum ChartElements {
    /// The chart's two primary axes as Office names them: on a bar chart the categories run up the side, so its
    /// horizontal axis is the value axis.
    enum Axis { case horizontal, vertical }

    static func isValueAxis(_ c: Chart, _ a: Axis) -> Bool { (c.type == .bar) == (a == .horizontal) }

    static func axisShown(_ c: Chart, _ a: Axis) -> Bool { isValueAxis(c, a) ? !c.valueAxisDeleted : !c.categoryAxisDeleted }
    static func setAxis(_ c: inout Chart, _ a: Axis, shown: Bool) {
        if isValueAxis(c, a) { c.valueAxisDeleted = !shown } else { c.categoryAxisDeleted = !shown }
    }

    static func axisTitle(_ c: Chart, _ a: Axis) -> String? { isValueAxis(c, a) ? c.valueAxisTitle : c.categoryAxisTitle }
    static func setAxisTitle(_ c: inout Chart, _ a: Axis, _ on: Bool) {
        let text: String? = on ? (axisTitle(c, a) ?? "Axis Title") : nil
        if isValueAxis(c, a) { c.valueAxisTitle = text } else { c.categoryAxisTitle = text }
    }

    /// Major gridlines running `lines` way: horizontal ones mark the values on a column chart, the categories on a bar.
    static func gridIsValue(_ c: Chart, lines: Axis) -> Bool { (c.type == .bar) == (lines == .vertical) }
    static func gridShown(_ c: Chart, lines: Axis) -> Bool { gridIsValue(c, lines: lines) ? c.valueGrid : c.categoryGrid }
    static func setGrid(_ c: inout Chart, lines: Axis, _ on: Bool) {
        if gridIsValue(c, lines: lines) { c.valueGrid = on } else { c.categoryGrid = on }
    }

    enum TitlePlace { case none, above, overlay }
    static func titlePlace(_ c: Chart) -> TitlePlace { c.title == nil ? .none : c.titleOverlay ? .overlay : .above }
    static func setTitle(_ c: inout Chart, _ p: TitlePlace) {
        if p == .none { c.title = nil; c.titleOverlay = false; return }
        if c.title == nil { c.title = c.series.count == 1 ? c.series[0].name : "Chart Title" }
        c.titleOverlay = p == .overlay
    }

    /// The label positions Office offers for the chart's kind (`c:dLblPos` values), with their names; empty where it
    /// offers only to show them.
    static func labelPlaces(_ c: Chart) -> [(String, String)] {
        switch c.type {
        case .column, .bar:
            let inside = [("Center", "ctr"), ("Inside End", "inEnd"), ("Inside Base", "inBase")]
            return c.stacked || c.percent ? inside : inside + [("Outside End", "outEnd")]
        case .line, .scatter: return [("Center", "ctr"), ("Left", "l"), ("Right", "r"), ("Above", "t"), ("Below", "b")]
        case .pie: return [("Center", "ctr"), ("Inside End", "inEnd"), ("Outside End", "outEnd"), ("Best Fit", "bestFit")]
        default: return []
        }
    }

    /// The labels' one position where every series has the same, nil where they differ or none is set.
    static func labelPlace(_ c: Chart) -> String? {
        let set = Set(c.series.map { $0.labelPos ?? "" })
        return set.count == 1 ? set.first.flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    /// Labels off, or on every series at `pos` (nil: where the kind puts them).
    static func setLabels(_ c: inout Chart, shown: Bool, at pos: String? = nil) {
        c.dataLabels = shown
        for i in c.series.indices {
            c.series[i].labelsShown = true
            c.series[i].labelPos = shown ? pos : nil
        }
    }

    enum TablePlace { case none, keys, noKeys }
    static func tablePlace(_ c: Chart) -> TablePlace { c.dataTable.map { $0.keys ? .keys : .noKeys } ?? .none }
    static func setTable(_ c: inout Chart, _ p: TablePlace) {
        guard p != .none else { c.dataTable = nil; return }
        var t = c.dataTable ?? DataTable(size: 9, lineWidth: 0.75, squareKeys: true)
        t.keys = p == .keys
        c.dataTable = t
    }

    static func setLegend(_ c: inout Chart, _ pos: String?) {
        c.legend = pos != nil
        if let pos { c.legendPosition = pos }
    }
}

extension Ribbon {
    /// Add Chart Element: the chart's elements, each with Office's choices for it, the current one checked.
    func addChartElementItems(_ chart: Chart, _ fluent: FluentThemeData, apply: @escaping (Chart) -> Void) -> [MenuFlyoutItemBase] {
        typealias E = ChartElements
        func item(_ name: String, _ on: Bool, _ edit: @escaping (inout Chart) -> Void) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(name),
                           leading: on ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary) : nil,
                           onPressed: { var c = chart; edit(&c); apply(c) })
        }
        func sub(_ name: String, _ items: [MenuFlyoutItemBase]) -> MenuFlyoutItemBase { MenuFlyoutSubItem(text: Text(name), items: items) }
        let axes: [(String, E.Axis)] = [("Primary Horizontal", .horizontal), ("Primary Vertical", .vertical)]
        var out: [MenuFlyoutItemBase] = []
        if chart.type.hasAxes && chart.type != .radar {
            out.append(sub("Axes", axes.map { name, a in item(name, E.axisShown(chart, a)) { E.setAxis(&$0, a, shown: !E.axisShown(chart, a)) } }))
            out.append(sub("Axis Titles", axes.map { name, a in item(name, E.axisTitle(chart, a) != nil) { E.setAxisTitle(&$0, a, E.axisTitle(chart, a) == nil) } }))
        }
        let place = E.titlePlace(chart)
        out.append(sub("Chart Title", [item("None", place == .none) { E.setTitle(&$0, .none) },
                                       item("Above Chart", place == .above) { E.setTitle(&$0, .above) },
                                       item("Centered Overlay", place == .overlay) { E.setTitle(&$0, .overlay) }]))
        let at = E.labelPlace(chart)
        var labels = [item("None", !chart.dataLabels) { E.setLabels(&$0, shown: false) }]
        let places = E.labelPlaces(chart)
        if places.isEmpty {
            labels.append(item("Show", chart.dataLabels) { E.setLabels(&$0, shown: true) })
        } else {
            labels += places.map { name, pos in item(name, chart.dataLabels && at == pos) { E.setLabels(&$0, shown: true, at: pos) } }
        }
        out.append(sub("Data Labels", labels))
        if [.column, .bar, .line, .area].contains(chart.type) {
            let t = E.tablePlace(chart)
            out.append(sub("Data Table", [item("None", t == .none) { E.setTable(&$0, .none) },
                                          item("With Legend Keys", t == .keys) { E.setTable(&$0, .keys) },
                                          item("No Legend Keys", t == .noKeys) { E.setTable(&$0, .noKeys) }]))
        }
        if chart.type.hasAxes && chart.type != .radar {
            out.append(sub("Gridlines", [("Primary Major Horizontal", E.Axis.horizontal), ("Primary Major Vertical", E.Axis.vertical)].map { name, lines in
                item(name, E.gridShown(chart, lines: lines)) { E.setGrid(&$0, lines: lines, !E.gridShown(chart, lines: lines)) }
            }))
        }
        out.append(sub("Legend", [item("None", !chart.legend) { E.setLegend(&$0, nil) }]
            + [("Right", "r"), ("Top", "t"), ("Left", "l"), ("Bottom", "b")].map { name, pos in
                item(name, chart.legend && chart.legendPosition == pos) { E.setLegend(&$0, pos) } }))
        return out
    }
}
