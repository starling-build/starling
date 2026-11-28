// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// S-CH-1: a chart that came from a file keeps its own chart part when the user edits it. The edit changes only what
// the user touched (title, legend, data, type) in the part's XML; every other element (fonts, colours, axes,
// gridlines, labels, shapes) stays as the file wrote it. Only the data edit also needs a new embedded workbook, so
// PowerPoint's "Edit Data" opens what the chart shows.

import Foundation

enum ChartPartPatcher {
    struct Result {
        var xml: String
        /// The cells of the embedded workbook the data edit changed; the rest of the workbook is the user's.
        var writes: [CellWrite]
    }

    struct CellWrite {
        enum Value { case text(String), number(Double), empty }
        var sheet: String
        var row: Int
        var col: Int
        var value: Value
    }

    /// `data` (the chart's embedded workbook as the file wrote it) with `writes` made in it and nothing else
    /// touched: other sheets, formulas, formats and names go through the Sheets reader and writer. nil leaves
    /// the workbook as it was.
    static func apply(_ writes: [CellWrite], to data: Data) -> Data? {
        guard !writes.isEmpty, let book = try? Xlsx.read(data) else { return nil }
        for w in writes {
            guard let ws = book.sheets.first(where: { $0.name.lowercased() == w.sheet.lowercased() }) else { continue }
            let a = CellAddress(row: w.row, col: w.col)
            let style = ws.cells[a]?.style ?? 0
            switch w.value {
            case .text(let t): ws.cells[a] = Cell(input: t, value: .text(t), style: style)
            case .number(let n): ws.cells[a] = Cell(input: ChartXML.number(n), value: .number(n), style: style)
            case .empty: if style == 0 { ws.cells[a] = nil } else { ws.cells[a] = Cell(input: "", value: .empty, style: style) }
            }
        }
        return try? Xlsx.write(book)
    }

    /// The part `xml` with the differences between `old` (as read) and `new` applied; nil when nothing differs
    /// that this patcher knows, or the part cannot be patched (the caller then writes a chart of its own).
    static func patch(_ xml: String, old: Chart, new: Chart) -> Result? {
        guard let parsed = XNode.parse(Data(xml.utf8)) else { return nil }
        let space = ChartXML.canonical(parsed)
        guard space.name == "c:chartSpace", let chart = space.first("c:chart"), let plot = chart.first("c:plotArea") else { return nil }
        var writes: [CellWrite] = []
        var old = old
        // Select Data's tick boxes: a series hidden or shown again moves into or out of the group's hidden list.
        if old.filtered != new.filtered {
            guard hideOrShow(plot, old: &old, new: new) else { return nil }
        }
        // Select Data: series removed or moved keep their own nodes (look, cells), so the rest compares like with like.
        if let picked = ChartElements.picked(old, new) {
            guard regroup(plot, old: old, picked: picked) else { return nil }
            old.series = picked.map { ChartElements.pinned(old.series)[$0] }
        }
        let dataChanged = old.categories != new.categories || old.series.map(\.name) != new.series.map(\.name)
            || old.series.map(\.values) != new.series.map(\.values)
        if old.type != new.type {
            guard ChartPartType.convert(plot, to: new) else { return nil }
        }
        // Clustered, stacked or 100% stacked (the conversion above writes a plain grouping).
        if (old.type != new.type && (new.stacked || new.percent)) || old.stacked != new.stacked || old.percent != new.percent {
            guard grouping(plot, stacked: new.stacked, percent: new.percent) else { return nil }
        }
        if old.valueGrid != new.valueGrid { valueGrid(plot, new.valueGrid) }
        if old.gapWidth != new.gapWidth || old.overlap != new.overlap { spacing(plot, new) }
        if old.valueAxisDeleted != new.valueAxisDeleted { valueAxis(plot, deleted: new.valueAxisDeleted) }
        if old.categoryGrid != new.categoryGrid { categoryGrid(plot, new.categoryGrid) }
        if old.categoryAxisDeleted != new.categoryAxisDeleted { categoryAxis(plot, deleted: new.categoryAxisDeleted) }
        if old.dataTable != new.dataTable { guard dataTable(plot, new.dataTable) else { return nil } }
        // Labels set series by series (a Quick Layout's size, position, or labels on one series only).
        let perSeries = old.series.count == new.series.count && zip(old.series, new.series).contains {
            $0.labelsShown != $1.labelsShown || $0.labelPos != $1.labelPos || $0.labelSize != $1.labelSize
        }
        if perSeries { seriesLabels(plot, new) }
        if dataChanged {
            // Switch Row/Column: the same cells read the other way, so only the references change, not the workbook.
            if ChartElements.isSwitch(old, new) {
                guard switchData(plot, old: old, new: new) else { return nil }
            } else {
                guard rewriteData(plot, new, covered: old.series.count, writes: &writes) else { return nil }
            }
        }
        // Format Axis: the value axis' bounds, major unit and order, the category axis' order.
        if old.valueMin != new.valueMin || old.valueMax != new.valueMax || old.valueStep != new.valueStep
            || old.valueReversed != new.valueReversed {
            guard valueScale(plot, old: old, new: new) else { return nil }
        }
        if old.categoryReversed != new.categoryReversed {
            guard let ax = plot.children.first(where: { $0.name == "c:catAx" || $0.name == "c:dateAx" }) else { return nil }
            orientation(ax, reversed: new.categoryReversed)
        }
        // Format Data Series: a series' own fill and border.
        if old.series.count == new.series.count { seriesLook(plot, old: old, new: new) }
        // Title and legend: the shared patches (Charts/ChartPartPatch) on the part's text.
        var out = PptxXML.serialize(space)
        if old.title != new.title { out = ChartPartPatch.title(out, new.title.map { .set($0) } ?? .remove, style: .powerPoint) }
        if old.legend != new.legend || old.legendPosition != new.legendPosition {
            out = ChartPartPatch.legend(out, new.legend ? .set(new.legendPosition) : .remove)
        }
        if old.dataLabels != new.dataLabels && !perSeries { out = ChartPartPatch.labels(out, ChartLabelEdit(show: new.dataLabels)) }
        if old.valueAxisTitle != new.valueAxisTitle {
            out = ChartPartPatch.axisTitle(out, .value, new.valueAxisTitle.map { .set($0) } ?? .remove)
        }
        if old.categoryAxisTitle != new.categoryAxisTitle {
            out = ChartPartPatch.axisTitle(out, .category, new.categoryAxisTitle.map { .set($0) } ?? .remove)
        }
        // Above the plot or over it (Add Chart Element > Chart Title), once the title above exists.
        if old.titleOverlay != new.titleOverlay, new.title != nil, let t = XNode.parse(Data(out.utf8)).map(ChartXML.canonical),
           let title = t.first("c:chart")?.first("c:title") {
            titleOverlay(title, new.titleOverlay)
            out = PptxXML.serialize(t)
        }
        // Format pane font sizes: the title's, the legend's, each axis' labels' and the chart's own text.
        if old.titleSize != new.titleSize || old.legendSize != new.legendSize || old.textSize != new.textSize
            || old.valueLabelSize != new.valueLabelSize || old.categoryLabelSize != new.categoryLabelSize,
           let t = XNode.parse(Data(out.utf8)).map(ChartXML.canonical), let ch = t.first("c:chart") {
            if old.textSize != new.textSize, let v = new.textSize {
                textSize(t, v, before: ["c:externalData", "c:printSettings", "c:userShapes", "c:extLst"])
            }
            if old.titleSize != new.titleSize, let v = new.titleSize, let title = ch.first("c:title") {
                textSize(title, v, before: ["c:extLst"])
            }
            if old.legendSize != new.legendSize, let v = new.legendSize, let legend = ch.first("c:legend") {
                textSize(legend, v, before: ["c:extLst"])
            }
            if let plot = ch.first("c:plotArea") {
                if old.valueLabelSize != new.valueLabelSize, let v = new.valueLabelSize, let ax = primaryValueAxis(plot) {
                    textSize(ax, v, before: ["c:crossAx"])
                }
                if old.categoryLabelSize != new.categoryLabelSize, let v = new.categoryLabelSize,
                   let ax = plot.children.first(where: { $0.name == "c:catAx" || $0.name == "c:dateAx" }) {
                    textSize(ax, v, before: ["c:crossAx"])
                }
            }
            out = PptxXML.serialize(t)
        }
        // Colours set as theme colours (Change Colors): each series' fill, or a pie's slices.
        var colours: [ChartColorEdit] = []
        for (i, s) in new.series.enumerated() where s.colorXML != nil && s.colorXML != old.series[safe: i]?.colorXML {
            colours.append(ChartColorEdit(series: i, point: nil, hex: nil, raw: s.colorXML))
        }
        for (p, x) in new.pointColorXML.sorted(by: { $0.key < $1.key }) where old.pointColorXML[p] != x {
            colours.append(ChartColorEdit(series: 0, point: p, hex: nil, raw: x))
        }
        if !colours.isEmpty { out = ChartPartPatch.colors(out, colours) }
        return Result(xml: out, writes: writes)
    }

    /// The first chart group's `c:grouping` set to clustered (standard), stacked or 100% stacked. A bar or column group
    /// stacks its bars on one another with `c:overlap` 100, as Office writes it, and a clustered one loses the overlap.
    /// false where the group has no grouping to set (pie, scatter, radar).
    static func grouping(_ plot: XNode, stacked: Bool, percent: Bool) -> Bool {
        guard let group = ChartPartType.groups(plot).first,
              ["c:barChart", "c:lineChart", "c:areaChart"].contains(group.name) else { return !stacked && !percent }
        let bar = group.name == "c:barChart"
        let val = percent ? "percentStacked" : stacked ? "stacked" : (bar ? "clustered" : "standard")
        if let g = group.first("c:grouping") { g.attrs["val"] = val } else {
            let at = (group.children.firstIndex { $0.name == "c:barDir" }).map { $0 + 1 } ?? 0
            group.children.insert(ChartPartType.node("c:grouping", ["val": val]), at: at)
        }
        guard bar else { return true }
        group.children.removeAll { $0.name == "c:overlap" }
        if stacked || percent {
            let at = (group.children.firstIndex { $0.name == "c:gapWidth" }).map { $0 + 1 }
                ?? group.children.firstIndex { ["c:serLines", "c:axId", "c:extLst"].contains($0.name) } ?? group.children.count
            group.children.insert(ChartPartType.node("c:overlap", ["val": "100"]), at: at)
        }
        return true
    }

    /// The value axis' major gridlines added (bare, as Office writes a new one: the theme draws them) or removed.
    static func valueGrid(_ plot: XNode, _ on: Bool) {
        for ax in plot.children where ax.name == "c:valAx" {
            if !on { ax.children.removeAll { $0.name == "c:majorGridlines" }; continue }
            guard ax.first("c:majorGridlines") == nil else { continue }
            let at = (ax.children.firstIndex { $0.name == "c:axPos" }).map { $0 + 1 } ?? ax.children.count
            ax.children.insert(newGridlines(plot), at: at)
        }
    }

    /// The category axis' major gridlines (lines between the categories) added bare, as Office writes a new one, or removed.
    static func categoryGrid(_ plot: XNode, _ on: Bool) {
        guard let ax = plot.children.first(where: { $0.name == "c:catAx" || $0.name == "c:dateAx" }) else { return }
        if !on { ax.children.removeAll { $0.name == "c:majorGridlines" }; return }
        guard ax.first("c:majorGridlines") == nil else { return }
        let at = (ax.children.firstIndex { $0.name == "c:axPos" }).map { $0 + 1 } ?? ax.children.count
        ax.children.insert(newGridlines(plot), at: at)
    }

    /// Gridlines added to an axis look like the ones the chart already has, else Office's own new ones: a 0.75 pt
    /// line in the text colour at 15 %. (A bare `c:majorGridlines` PowerPoint prints as a dark 0.5 pt line.)
    static func newGridlines(_ plot: XNode) -> XNode {
        let had = plot.children.lazy.compactMap { $0.first("c:majorGridlines")?.first("c:spPr") }.first
        let node = ChartPartType.node("c:majorGridlines", [:])
        if let had { node.children.append(SmartArtData.copy(had)) }
        else {
            func n(_ name: String, _ attrs: [String: String] = [:], _ kids: [XNode] = []) -> XNode {
                let x = ChartPartType.node(name, attrs); x.children = kids; return x
            }
            let ink = n("a:schemeClr", ["val": "tx1"], [n("a:lumMod", ["val": "15000"]), n("a:lumOff", ["val": "85000"])])
            let ln = n("a:ln", ["w": "9525", "cap": "flat", "cmpd": "sng", "algn": "ctr"], [n("a:solidFill", [:], [ink]), n("a:round")])
            node.children.append(n("c:spPr", [:], [ln, n("a:effectLst")]))
        }
        return node
    }

    /// The category axis deleted (no labels and no room for them) or shown again; the rest of it kept.
    static func categoryAxis(_ plot: XNode, deleted: Bool) {
        guard let ax = plot.children.first(where: { $0.name == "c:catAx" || $0.name == "c:dateAx" }) else { return }
        if let d = ax.first("c:delete") { d.attrs["val"] = deleted ? "1" : "0"; return }
        let at = (ax.children.firstIndex { $0.name == "c:scaling" }).map { $0 + 1 } ?? 0
        ax.children.insert(ChartPartType.node("c:delete", ["val": deleted ? "1" : "0"]), at: at)
    }

    /// The title's `c:overlay`: over the plot (1) or above it (0), after its text and layout as the schema orders it.
    static func titleOverlay(_ title: XNode, _ on: Bool) {
        if let o = title.first("c:overlay") { o.attrs["val"] = on ? "1" : "0"; return }
        let at = (title.children.lastIndex { $0.name == "c:tx" || $0.name == "c:layout" }).map { $0 + 1 } ?? 0
        title.children.insert(ChartPartType.node("c:overlay", ["val": on ? "1" : "0"]), at: at)
    }

    /// An element's text set in `size` points: every paragraph's default run properties and every run of its own text
    /// (a title's `c:rich`) or of its `c:txPr`, which is made, ahead of the first of `before`, where it has none.
    /// Everything else the text says (face, colour, weight) stays.
    static func textSize(_ host: XNode, _ size: Double, before: [String]) {
        let sz = String(Int((size * 100).rounded()))
        let body = host.first("c:tx")?.first("c:rich") ?? host.first("c:txPr") ?? {
            let tx = ChartPartType.node("c:txPr", [:])
            let p = ChartPartType.node("a:p", [:])
            p.children = [ChartPartType.node("a:pPr", [:]), ChartPartType.node("a:endParaRPr", ["lang": "en-US"])]
            tx.children = [ChartPartType.node("a:bodyPr", [:]), ChartPartType.node("a:lstStyle", [:]), p]
            let at = host.children.firstIndex { before.contains($0.name) } ?? host.children.count
            host.children.insert(tx, at: at)
            return tx
        }()
        for p in body.children where p.name == "a:p" {
            let pPr = p.first("a:pPr") ?? { let n = ChartPartType.node("a:pPr", [:]); p.children.insert(n, at: 0); return n }()
            let def = pPr.first("a:defRPr") ?? {
                let n = ChartPartType.node("a:defRPr", [:])
                // CT_TextParagraphProperties: lnSpc, spcBef, spcAft, bullets..., tabLst, then defRPr, extLst.
                let at = pPr.children.firstIndex { $0.name == "a:extLst" } ?? pPr.children.count
                pPr.children.insert(n, at: at)
                return n
            }()
            def.attrs["sz"] = sz
            for r in p.children where r.name == "a:r" || r.name == "a:fld" { r.first("a:rPr")?.attrs["sz"] = sz }
            p.first("a:endParaRPr")?.attrs["sz"] = sz
        }
    }

    /// The value axis that crosses the categories (where a chart has two), else the first.
    static func primaryValueAxis(_ plot: XNode) -> XNode? {
        let axes = plot.children.filter { $0.name == "c:valAx" }
        let crossing = Set(plot.children.filter { $0.name == "c:catAx" || $0.name == "c:dateAx" }.compactMap { $0.first("c:axId")?["val"] })
        return axes.first(where: { crossing.contains($0.first("c:crossAx")?["val"] ?? "") }) ?? axes.first
    }

    /// The axis' `c:scaling` (made where it has none), its orientation set: maxMin reversed, minMax not.
    @discardableResult
    static func orientation(_ ax: XNode, reversed: Bool) -> XNode {
        let scaling: XNode
        if let s = ax.first("c:scaling") { scaling = s } else {
            scaling = ChartPartType.node("c:scaling", [:])
            let at = (ax.children.firstIndex { $0.name == "c:axId" }).map { $0 + 1 } ?? 0
            ax.children.insert(scaling, at: at)
        }
        let val = reversed ? "maxMin" : "minMax"
        if let o = scaling.first("c:orientation") { o.attrs["val"] = val } else {
            let at = (scaling.children.firstIndex { $0.name == "c:logBase" }).map { $0 + 1 } ?? 0
            scaling.children.insert(ChartPartType.node("c:orientation", ["val": val]), at: at)
        }
        return scaling
    }

    /// The value axis' bounds, major unit and order where they changed from `old` to `new`; nil bounds go back to
    /// automatic. The rest of the axis (number format, ticks, look) stays. false where the part has no value axis.
    static func valueScale(_ plot: XNode, old: Chart, new: Chart) -> Bool {
        guard let ax = primaryValueAxis(plot) else { return false }
        let scaling = orientation(ax, reversed: new.valueReversed)
        func num(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v) }
        // Schema order in c:scaling: logBase, orientation, max, min, extLst.
        func bound(_ name: String, _ v: Double?, after: [String]) {
            scaling.children.removeAll { $0.name == name }
            guard let v else { return }
            let at = (scaling.children.lastIndex { after.contains($0.name) }).map { $0 + 1 } ?? 0
            scaling.children.insert(ChartPartType.node(name, ["val": num(v)]), at: at)
        }
        if old.valueMax != new.valueMax { bound("c:max", new.valueMax, after: ["c:logBase", "c:orientation"]) }
        if old.valueMin != new.valueMin { bound("c:min", new.valueMin, after: ["c:logBase", "c:orientation", "c:max"]) }
        if old.valueStep != new.valueStep {
            ax.children.removeAll { $0.name == "c:majorUnit" }
            if let v = new.valueStep {
                let at = ax.children.firstIndex { ["c:minorUnit", "c:dispUnits", "c:extLst"].contains($0.name) } ?? ax.children.count
                ax.children.insert(ChartPartType.node("c:majorUnit", ["val": num(v)]), at: at)
            }
        }
        return true
    }

    /// Each series' own fill (a colour, or the style's where it has none) and a bar or area series' border (a colour
    /// and width, or none) where they changed; the rest of its look stays. A line's colour is its line's.
    static func seriesLook(_ plot: XNode, old: Chart, new: Chart) {
        guard let group = ChartPartType.groups(plot).first else { return }
        let line = ChartFormat.isLine(new)
        let fills: Set<String> = ["a:noFill", "a:solidFill", "a:gradFill", "a:blipFill", "a:pattFill", "a:grpFill"]
        func solid(_ hex: String) -> XNode {
            let f = ChartPartType.node("a:solidFill", [:])
            f.children = [ChartPartType.node("a:srgbClr", ["val": hex])]
            return f
        }
        func spPr(_ ser: XNode) -> XNode {
            if let p = ser.first("c:spPr") { return p }
            let p = ChartPartType.node("c:spPr", [:])
            let at = (ser.children.lastIndex { ["c:idx", "c:order", "c:tx"].contains($0.name) }).map { $0 + 1 } ?? 0
            ser.children.insert(p, at: at)
            return p
        }
        func ln(_ pr: XNode) -> XNode {
            if let l = pr.first("a:ln") { return l }
            let l = ChartPartType.node("a:ln", [:])
            let at = (pr.children.lastIndex { $0.name == "a:xfrm" || fills.contains($0.name) }).map { $0 + 1 } ?? 0
            pr.children.insert(l, at: at)
            return l
        }
        for (k, ser) in group.all("c:ser").enumerated() where k < new.series.count {
            let o = old.series[k], n = new.series[k]
            if n.colorXML == nil, n.color != o.color || n.scheme != o.scheme || o.colorXML != nil {
                let pr = spPr(ser)
                let holder = line ? ln(pr) : pr
                holder.children.removeAll { fills.contains($0.name) }
                if let c = n.color {
                    let at = line ? 0 : (holder.children.firstIndex { $0.name == "a:xfrm" }).map { $0 + 1 } ?? 0
                    holder.children.insert(solid(PptxText.hex(c)), at: at)
                }
            }
            if !line, n.outline != o.outline || (n.outline != nil && n.outlineWidth != o.outlineWidth) {
                let l = ln(spPr(ser))
                l.children.removeAll { fills.contains($0.name) }
                if let c = n.outline {
                    l.attrs["w"] = String(Int((n.outlineWidth * 12700).rounded()))
                    l.children.insert(solid(PptxText.hex(c)), at: 0)
                } else {
                    l.children.insert(ChartPartType.node("a:noFill", [:]), at: 0)
                }
            }
        }
    }

    /// The value axis (the one across the categories, where a chart has two) deleted, as Word's Quick Layout 2 hides
    /// it: no labels and no room for them, its scale and number format kept; or shown again.
    static func valueAxis(_ plot: XNode, deleted: Bool) {
        guard let ax = primaryValueAxis(plot) else { return }
        if let d = ax.first("c:delete") { d.attrs["val"] = deleted ? "1" : "0"; return }
        let at = (ax.children.firstIndex { $0.name == "c:scaling" }).map { $0 + 1 } ?? 0
        ax.children.insert(ChartPartType.node("c:delete", ["val": deleted ? "1" : "0"]), at: at)
    }

    /// The plot's data table (`c:dTable`, after its axes) as Word's Quick Layout 5 adds it, or removed. A table the
    /// part already has gives way to the new one. false where the new table cannot be made.
    static func dataTable(_ plot: XNode, _ t: DataTable?) -> Bool {
        guard let t else { plot.children.removeAll { $0.name == "c:dTable" }; return true }
        let wrapped = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">" + ChartXML.dataTable(t) + "</c:chartSpace>"
        guard let parsed = XNode.parse(Data(wrapped.utf8)), let table = ChartXML.canonical(parsed).first("c:dTable") else { return false }
        if let i = plot.children.firstIndex(where: { $0.name == "c:dTable" }) { plot.children[i] = table; return true }
        let axes = ["c:catAx", "c:valAx", "c:dateAx", "c:serAx"]
        let at = (plot.children.lastIndex { axes.contains($0.name) }).map { $0 + 1 }
            ?? plot.children.firstIndex { $0.name == "c:spPr" || $0.name == "c:extLst" } ?? plot.children.count
        plot.children.insert(table, at: at)
        return true
    }

    /// A bar or column group's gap width and overlap as `c` has them (an overlap of 0 is left out, as Word writes it).
    static func spacing(_ plot: XNode, _ c: Chart) {
        guard let group = ChartPartType.groups(plot).first, group.name == "c:barChart" else { return }
        let gap = c.gapWidth ?? (c.stacked ? 150 : 219), overlap = c.overlap ?? (c.stacked ? 100 : -27)
        group.children.removeAll { $0.name == "c:gapWidth" || $0.name == "c:overlap" }
        var at = group.children.firstIndex { ["c:serLines", "c:axId", "c:extLst"].contains($0.name) } ?? group.children.count
        group.children.insert(ChartPartType.node("c:gapWidth", ["val": String(gap)]), at: at)
        at += 1
        if overlap != 0 { group.children.insert(ChartPartType.node("c:overlap", ["val": String(overlap)]), at: at) }
    }

    /// Each series' own labels as `c` has them: shown with its position and size (the text as Word's chart style writes
    /// it), or deleted where other series show theirs; the number format and fill a series' labels had stay. The group's
    /// own `c:dLbls` goes, every series saying for itself.
    static func seriesLabels(_ plot: XNode, _ c: Chart) {
        guard let group = ChartPartType.groups(plot).first else { return }
        let n = ChartPartType.node
        func val(_ name: String, _ v: String) -> XNode { n(name, ["val": v]) }
        for (k, ser) in group.all("c:ser").enumerated() where k < c.series.count {
            let s = c.series[k], old = ser.first("c:dLbls")
            ser.children.removeAll { $0.name == "c:dLbls" }
            guard c.dataLabels else { continue }
            let d = n("c:dLbls", [:])
            if s.labelsShown {
                d.children += [old?.first("c:numFmt"), old?.first("c:spPr")].compactMap { $0 }
                if let size = s.labelSize {
                    let run = n("a:defRPr", ["sz": String(Int((size * 100).rounded())), "b": "0", "i": "0", "u": "none",
                                             "strike": "noStrike", "kern": "1200", "baseline": "0"])
                    let scheme = n("a:schemeClr", ["val": "tx1"])
                    scheme.children = [val("a:lumMod", "75000"), val("a:lumOff", "25000")]
                    let fill = n("a:solidFill", [:]); fill.children = [scheme]
                    run.children = [fill, n("a:latin", ["typeface": "+mn-lt"]), n("a:ea", ["typeface": "+mn-ea"]), n("a:cs", ["typeface": "+mn-cs"])]
                    let pPr = n("a:pPr", [:]); pPr.children = [run]
                    let para = n("a:p", [:]); para.children = [pPr, n("a:endParaRPr", ["lang": "en-US"])]
                    let tx = n("c:txPr", [:]); tx.children = [n("a:bodyPr", [:]), n("a:lstStyle", [:]), para]
                    d.children.append(tx)
                } else if let t = old?.first("c:txPr") { d.children.append(t) }
                if let pos = s.labelPos { d.children.append(val("c:dLblPos", pos)) }
                d.children += [val("c:showLegendKey", "0"), val("c:showVal", "1"), val("c:showCatName", "0"), val("c:showSerName", "0"),
                               val("c:showPercent", "0"), val("c:showBubbleSize", "0")]
            } else {
                d.children = [val("c:delete", "1")]
            }
            put(ser, "c:dLbls", d, before: ["c:trendline", "c:errBars", "c:cat", "c:val", "c:xVal", "c:yVal", "c:smooth", "c:shape", "c:extLst"])
        }
        group.children.removeAll { $0.name == "c:dLbls" }
    }

    // MARK: Data



    private static func col(_ i: Int) -> String { ChartXML.column(i) }

    private static func ref(_ name: String, _ f: String, strings: [String], text: Bool) -> XNode {
        let node = XNode(name: name, attrs: [:])
        let fn = XNode(name: "c:f", attrs: [:]); fn.text = f
        let cacheName = text ? "c:strCache" : "c:numCache"
        let cache = XNode(name: cacheName, attrs: [:])
        if !text {
            let fc = XNode(name: "c:formatCode", attrs: [:]); fc.text = "General"
            cache.children.append(fc)
        }
        cache.children.append(XNode(name: "c:ptCount", attrs: ["val": "\(strings.count)"]))
        for (i, s) in strings.enumerated() where !(s.isEmpty && !text) {
            let pt = XNode(name: "c:pt", attrs: ["idx": "\(i)"]), v = XNode(name: "c:v", attrs: [:])
            v.text = s
            pt.children = [v]
            cache.children.append(pt)
        }
        node.children = [fn, cache]
        return node
    }

    /// Replaces (or inserts before `before`'s first present name) the child `name` of `ser`.
    private static func put(_ ser: XNode, _ name: String, _ node: XNode, before: [String]) {
        node.name = name
        if let i = ser.children.firstIndex(where: { $0.name == name }) { ser.children[i] = node; return }
        let at = ser.children.firstIndex { before.contains($0.name) } ?? ser.children.count
        ser.children.insert(node, at: at)
    }

    /// A reference "Sheet!$C$2:$C$5" read from a formula.
    struct Span {
        var sheetText: String
        var sheet: String
        var c0: Int, r0: Int, c1: Int, r1: Int
        init?(_ f: String) {
            guard let bang = f.lastIndex(of: "!") else { return nil }
            sheetText = String(f[..<bang])
            var name = sheetText
            if name.hasPrefix("'"), name.hasSuffix("'"), name.count >= 2 {
                name = String(name.dropFirst().dropLast()).replacingAll("''", with: "'")
            }
            sheet = name
            let cells = f[f.index(after: bang)...].split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard cells.count <= 2, let a = CellAddress(cells[0]), let z = cells.count == 2 ? CellAddress(cells[1]) : a else { return nil }
            c0 = a.col; r0 = a.row; c1 = z.col; r1 = z.row
        }
        init(sheetText: String, sheet: String, c0: Int, r0: Int, c1: Int, r1: Int) {
            self.sheetText = sheetText; self.sheet = sheet; self.c0 = c0; self.r0 = r0; self.c1 = c1; self.r1 = r1
        }
        var text: String {
            let first = "$\(ChartXML.column(c0))$\(r0 + 1)"
            return sheetText + "!" + (c0 == c1 && r0 == r1 ? first : first + ":$\(ChartXML.column(c1))$\(r1 + 1)")
        }
        var isRow: Bool { r0 == r1 && c1 > c0 }
        /// The same start with `n` cells, along its own direction (down for a single cell).
        func resized(_ n: Int) -> Span {
            var s = self
            if isRow { s.c1 = c0 + max(n, 1) - 1 } else { s.r1 = r0 + max(n, 1) - 1; s.c1 = c0 }
            return s
        }
        func cell(_ i: Int) -> (row: Int, col: Int) { isRow ? (r0, c0 + i) : (r0 + i, c0) }
        var count: Int { isRow ? c1 - c0 + 1 : r1 - r0 + 1 }
    }

    private static func span(_ ser: XNode, _ name: String) -> Span? {
        guard let f = ser.first(name)?.descendant("c:f")?.text else { return nil }
        return Span(f)
    }

    /// Where new series go: the columns after the chart's own, on the sheet its values live on.
    private struct Alloc {
        var sheetText: String
        var sheet: String
        var nextCol: Int
        var row0: Int
        var cat: Span?
    }

    /// Writes `values` into `sp` (a span resized to them), clearing the old span's cells past the new end.
    private static func write(_ values: [CellWrite.Value], old: Span?, into sp: Span, _ out: inout [CellWrite]) {
        for (i, v) in values.enumerated() {
            let c = sp.cell(i)
            out.append(CellWrite(sheet: sp.sheet, row: c.row, col: c.col, value: v))
        }
        if let old, old.sheet == sp.sheet, old.count > values.count {
            for i in values.count ..< old.count {
                let c = old.cell(i)
                out.append(CellWrite(sheet: old.sheet, row: c.row, col: c.col, value: .empty))
            }
        }
    }

    private static func literal(_ name: String, _ strings: [String], text: Bool) -> XNode {
        let node = XNode(name: name, attrs: [:])
        if !text {
            let fc = XNode(name: "c:formatCode", attrs: [:]); fc.text = "General"
            node.children.append(fc)
        }
        node.children.append(XNode(name: "c:ptCount", attrs: ["val": "\(strings.count)"]))
        for (i, s) in strings.enumerated() where !(s.isEmpty && !text) {
            let pt = XNode(name: "c:pt", attrs: ["idx": "\(i)"]), v = XNode(name: "c:v", attrs: [:])
            v.text = s
            pt.children = [v]
            node.children.append(pt)
        }
        return node
    }

    /// One series' name, categories and values rewritten in place: its own cells (resized to the new length) where
    /// it has them, new columns (`alloc`) where it has none; the cell changes go to `writes`.
    private static func fill(_ ser: XNode, index i: Int, _ c: Chart, scatter: Bool, alloc: inout Alloc, writes: inout [CellWrite]) {
        let n = c.categories.count
        let s = c.series[i]
        let vName = scatter ? "c:yVal" : "c:val", cName = scatter ? "c:xVal" : "c:cat"
        let oldVal = span(ser, vName), oldCat = span(ser, cName), oldTx = span(ser, "c:tx")
        let fmt = ser.first(vName)?.descendant("c:formatCode")?.text
        // Values.
        var valSpan = oldVal?.resized(n)
        if valSpan == nil, oldVal == nil, ser.first(vName) == nil || ser.first(vName)?.descendant("c:f") == nil, alloc.cat != nil {
            let col = alloc.nextCol; alloc.nextCol += 1
            valSpan = Span(sheetText: alloc.sheetText, sheet: alloc.sheet, c0: col, r0: alloc.row0, c1: col, r1: alloc.row0).resized(n)
        }
        let values = (0 ..< n).map { r in r < s.values.count ? s.values[r] : nil }
        let valStrings = values.map { $0.map { ChartXML.number($0) } ?? "" }
        let vNode = XNode(name: vName, attrs: [:])
        if let vs = valSpan {
            vNode.children = [ref("c:numRef", vs.text, strings: valStrings, text: false)]
            if let fmt { vNode.first("c:numRef")?.first("c:numCache")?.first("c:formatCode")?.text = fmt }
            write(values.map { $0.map { .number($0) } ?? .empty }, old: oldVal, into: vs, &writes)
        } else {
            vNode.children = [literal("c:numLit", valStrings, text: false)]
        }
        // Name: its own cell, else the one above the values, else literal text.
        // A series the file never named stays unnamed (PowerPoint numbers it by position), unless the user named it.
        let unnamed = ser.first("c:tx") == nil && s.name == "Series\(i + 1)"
        let tx = XNode(name: "c:tx", attrs: [:])
        var nameSpan = oldTx
        if nameSpan == nil, let vs = valSpan, oldVal == nil || oldTx != nil {
            if vs.isRow { if vs.c0 > 0 { nameSpan = Span(sheetText: vs.sheetText, sheet: vs.sheet, c0: vs.c0 - 1, r0: vs.r0, c1: vs.c0 - 1, r1: vs.r0) } }
            else if vs.r0 > 0 { nameSpan = Span(sheetText: vs.sheetText, sheet: vs.sheet, c0: vs.c0, r0: vs.r0 - 1, c1: vs.c0, r1: vs.r0 - 1) }
        }
        if let ns = nameSpan {
            tx.children = [ref("c:strRef", ns.text, strings: [s.name], text: true)]
            writes.append(CellWrite(sheet: ns.sheet, row: ns.r0, col: ns.c0, value: .text(s.name)))
        } else {
            let v = XNode(name: "c:v", attrs: [:]); v.text = s.name
            tx.children = [v]
        }
        if !unnamed {
            put(ser, "c:tx", tx, before: ["c:spPr", "c:invertIfNegative", "c:marker", "c:dPt", "c:dLbls", "c:trendline", "c:errBars",
                                          "c:cat", "c:val", "c:xVal", "c:yVal", "c:smooth"])
        }
        // A multi-level category axis keeps its levels: the names are its inner level (the last column of its cells, or the
        // last row where the categories run across), the outer levels stay as they are, cut to the new count.
        if !scatter, let multi = ser.first("c:cat")?.first("c:multiLvlStrRef"), let f = multi.first("c:f"), let sp = Span(f.text),
           let cache = multi.first("c:multiLvlStrCache") {
            let oldCount = cache.first("c:ptCount")?["val"].flatMap(Int.init) ?? (sp.r1 - sp.r0 + 1)
            let down = sp.r1 - sp.r0 + 1 == oldCount || sp.c1 - sp.c0 + 1 != oldCount
            var ns = sp
            if down { ns.r1 = sp.r0 + max(n, 1) - 1 } else { ns.c1 = sp.c0 + max(n, 1) - 1 }
            f.text = ns.text
            cache.first("c:ptCount")?.attrs["val"] = "\(n)"
            for (k, lvl) in cache.all("c:lvl").enumerated() {
                if k == 0 {
                    lvl.children = lvl.children.filter { $0.name != "c:pt" }
                    for (j, name) in c.categories.enumerated() {
                        let pt = XNode(name: "c:pt", attrs: ["idx": "\(j)"]), v = XNode(name: "c:v", attrs: [:])
                        v.text = name
                        pt.children = [v]
                        lvl.children.append(pt)
                    }
                } else {
                    lvl.children = lvl.children.filter { $0.name != "c:pt" || ($0["idx"].flatMap(Int.init) ?? 0) < n }
                }
            }
            let inner = down ? Span(sheetText: sp.sheetText, sheet: sp.sheet, c0: sp.c1, r0: sp.r0, c1: sp.c1, r1: sp.r0 + max(n, 1) - 1)
                             : Span(sheetText: sp.sheetText, sheet: sp.sheet, c0: sp.c0, r0: sp.r1, c1: sp.c0 + max(n, 1) - 1, r1: sp.r1)
            let oldInner = down ? Span(sheetText: sp.sheetText, sheet: sp.sheet, c0: sp.c1, r0: sp.r0, c1: sp.c1, r1: sp.r1)
                                : Span(sheetText: sp.sheetText, sheet: sp.sheet, c0: sp.c0, r0: sp.r1, c1: sp.c1, r1: sp.r1)
            write(c.categories.map { .text($0) }, old: oldInner, into: inner, &writes)
            put(ser, vName, vNode, before: ["c:smooth", "c:shape"])
            if alloc.cat == nil { alloc.cat = inner }
            return
        }
        // Categories (or x values): shared by the series, so a new series reuses the first one's cells.
        let catSpan = (oldCat ?? alloc.cat)?.resized(n)
        let cNode = XNode(name: cName, attrs: [:])
        let catStrings = scatter ? c.categories.indices.map { ChartXML.number(c.x($0)) } : c.categories
        if let cs = catSpan {
            cNode.children = [ref(scatter ? "c:numRef" : "c:strRef", cs.text, strings: catStrings, text: !scatter)]
            if oldCat != nil || i == 0 {
                write(scatter ? c.categories.indices.map { .number(c.x($0)) } : c.categories.map { .text($0) }, old: oldCat, into: cs, &writes)
            }
        } else {
            cNode.children = [literal(scatter ? "c:numLit" : "c:strLit", catStrings, text: !scatter)]
        }
        put(ser, cName, cNode, before: scatter ? ["c:yVal", "c:smooth"] : ["c:val", "c:smooth"])
        put(ser, vName, vNode, before: ["c:smooth", "c:shape"])
        if alloc.cat == nil { alloc.cat = catSpan }
    }


    /// The same type, new data: each series keeps its own look; extra series are cloned from the last (without its
    /// colour, so the style's next one shows), fewer drop the last ones.
    private static func rewriteData(_ plot: XNode, _ c: Chart, covered: Int, writes: inout [CellWrite]) -> Bool {
        let gs = ChartPartType.groups(plot)
        guard !gs.isEmpty, !gs.contains(where: { ["c:stockChart", "c:bubbleChart"].contains($0.name) }) else { return false }
        let wanted = c.type.isPie ? Array(c.series.prefix(1)) : c.series
        let scatter = c.type == .scatter
        var all: [(group: XNode, ser: XNode)] = []
        for g in gs { for s in g.all("c:ser") { all.append((g, s)) } }
        // Series the app did not read (a second chart group) are not its to rewrite: they stay as they are.
        let rest = covered > 0 && covered < all.count ? Array(all[covered...]) : []
        if !rest.isEmpty { all = Array(all[..<covered]) }
        guard let template = all.last else { return false }
        let vName = scatter ? "c:yVal" : "c:val"
        var alloc = Alloc(sheetText: "Sheet1", sheet: "Sheet1", nextCol: 1, row0: 1, cat: nil)
        if let tv = span(template.ser, vName) {
            alloc.sheetText = tv.sheetText; alloc.sheet = tv.sheet; alloc.row0 = tv.r0
            let spans = (all + rest).compactMap { span($0.ser, vName) }.filter { $0.sheet == tv.sheet }
            alloc.nextCol = (spans.map { max($0.c1, $0.c0) }.max() ?? tv.c1) + 1
            alloc.cat = span(template.ser, scatter ? "c:xVal" : "c:cat")
        }
        resize(plot, &all, to: wanted.count)
        var shown = c
        shown.series = wanted
        for (i, e) in all.enumerated() { fill(e.ser, index: i, shown, scatter: scatter, alloc: &alloc, writes: &writes) }
        return true
    }

    /// `all` (the series in order) cut or grown to `count`: extra ones dropped, new ones cloned from the last (without its
    /// colour, its points or its data, its outline kept, so the style's next colour shows), with the next free index and order.
    private static func resize(_ plot: XNode, _ all: inout [(group: XNode, ser: XNode)], to count: Int) {
        guard let template = all.last else { return }
        if all.count > count {
            for (g, s) in all[count...] { g.children.removeAll { $0 === s } }
            all = Array(all[..<count])
        }
        while all.count < count {
            let clone = ChartPartType.copy(template.ser)
            clone.children.removeAll { ["c:dPt", "c:dLbls", "c:trendline", "c:errBars", "c:marker", "c:extLst",
                                        "c:tx", "c:cat", "c:val", "c:xVal", "c:yVal"].contains($0.name) }
            // Its shape properties stay (a series with none gets the default black outline where the others have
            // "no line"); only its colour goes: the fill, and on a line the line's own colour.
            if let spPr = clone.first("c:spPr") {
                let fills: Set<String> = ["a:noFill", "a:solidFill", "a:gradFill", "a:pattFill", "a:blipFill", "a:grpFill"]
                let g = template.group
                let line = g.name == "c:lineChart" || g.name == "c:scatterChart"
                    || (g.name == "c:radarChart" && g.first("c:radarStyle")?["val"] != "filled")
                if !line { spPr.children.removeAll { fills.contains($0.name) } }
                if line, let ln = spPr.first("a:ln"), ln.first("a:noFill") == nil { ln.children.removeAll { fills.contains($0.name) } }
                if spPr.children.isEmpty { clone.children.removeAll { $0 === spPr } }
            }
            var top = -1
            for g in ChartPartType.groups(plot) { for e in g.all("c:ser") {
                top = max(top, Int(e.first("c:idx")?["val"] ?? "") ?? -1, Int(e.first("c:order")?["val"] ?? "") ?? -1)
            } }
            clone.first("c:idx")?.attrs["val"] = "\(top + 1)"
            clone.first("c:order")?.attrs["val"] = "\(top + 1)"
            let at = (template.group.children.lastIndex { $0.name == "c:ser" } ?? template.group.children.count - 1) + 1
            template.group.children.insert(clone, at: at)
            all.append((template.group, clone))
        }
    }

    static let c15URI = "http://schemas.microsoft.com/office/drawing/2012/chart"
    static let filteredExt = "{02D57815-91ED-43cb-92C2-25804820EDAC}"

    /// One series hidden or shown again (`new` is `ChartElements.hidden` or `.shown` of `old`, perhaps with more edits on top):
    /// its own ser node moves into the group's `c15:filtered…Series` list, or back among the drawn series, and `old` is
    /// changed to match, so the rest compares like with like. false for anything else, or a chart of more than one group.
    private static func hideOrShow(_ plot: XNode, old: inout Chart, new: Chart) -> Bool {
        let gs = ChartPartType.groups(plot)
        guard gs.count == 1, let g = gs.first else { return false }
        let sers = g.all("c:ser"), hidden = ChartXML.filteredNodes(g)
        guard sers.count == old.series.count, hidden.count == old.filtered.count else { return false }
        let was = ChartElements.pinned(old.series)
        if new.filtered.count == old.filtered.count + 1, Array(new.filtered.prefix(old.filtered.count)).map(\.series) == old.filtered.map(\.series),
           let f = new.filtered.last, let i = was.firstIndex(of: f.series) {
            let n = sers[i]
            g.children.removeAll { $0 === n }
            hide(n, in: g)
            old.series = was
            old.series.remove(at: i)
            old.filtered = new.filtered
            return true
        }
        if new.filtered.count + 1 == old.filtered.count,
           let k = old.filtered.indices.first(where: { k in var o = old.filtered; o.remove(at: k); return o.map(\.series) == new.filtered.map(\.series) }) {
            let s = old.filtered[k].series
            let now = ChartElements.pinned(new.series)
            guard let j = now.firstIndex(of: s) else { return false }
            let n = hidden[k]
            guard let wrapper = (g.first("c:extLst")?.children ?? []).flatMap(\.children).first(where: { w in w.children.contains { $0 === n } }) else { return false }
            if wrapper.children.count == 1 {
                for e in g.first("c:extLst")?.children ?? [] { e.children.removeAll { $0 === wrapper } }
            } else {
                wrapper.children.removeAll { $0 === n }
            }
            if let ext = g.first("c:extLst") {
                ext.children.removeAll { $0.attrs["uri"] == filteredExt && $0.children.isEmpty }
                if ext.children.isEmpty { g.children.removeAll { $0 === ext } }
            }
            show(n)
            var shown = was
            let at = min(j, shown.count)
            // Among the drawn series in the file, at the same place it takes in the app.
            if at < sers.count, let pos = g.children.firstIndex(where: { $0 === sers[at] }) {
                g.children.insert(n, at: pos)
            } else if let last = sers.last, let pos = g.children.firstIndex(where: { $0 === last }) {
                g.children.insert(n, at: pos + 1)
            } else {
                return false
            }
            // The orders handed out again in file order, so it is drawn where it stands.
            let all = g.all("c:ser")
            let orders = all.map { Int($0.first("c:order")?["val"] ?? "") ?? 0 }.sorted()
            for (q, x) in all.enumerated() { x.first("c:order")?.attrs["val"] = "\(orders[q])" }
            shown.insert(s, at: at)
            old.series = shown
            old.filtered = new.filtered
            return true
        }
        return false
    }

    /// Ser node `n`, taken out of group `g`, written into its hidden list as PowerPoint writes one: `c15:ser` inside
    /// a `c15:filtered…Series`, and each reference's formula in a `c15:formulaRef` (a hidden series has no `c:f`).
    static func hide(_ n: XNode, in g: XNode) {
        n.name = "c15:ser"
        for ref in refs(n) {
            guard let f = ref.first("c:f") else { continue }
            ref.children.removeAll { $0 === f }
            let sq = ChartPartType.node("c15:sqref", [:])
            sq.text = f.text
            let fr = ChartPartType.node("c15:formulaRef", [:])
            fr.children = [sq]
            let ext = ChartPartType.node("c:ext", ["uri": filteredExt, "xmlns:c15": c15URI])
            ext.children = [fr]
            let lst = ChartPartType.node("c:extLst", [:])
            lst.children = [ext]
            ref.children.insert(lst, at: 0)
        }
        let kind: String
        switch g.name {
        case "c:barChart", "c:bar3DChart": kind = "Bar"
        case "c:lineChart", "c:line3DChart", "c:stockChart": kind = "Line"
        case "c:areaChart", "c:area3DChart": kind = "Area"
        case "c:pieChart", "c:pie3DChart", "c:doughnutChart", "c:ofPieChart": kind = "Pie"
        case "c:scatterChart": kind = "Scatter"
        case "c:radarChart": kind = "Radar"
        case "c:bubbleChart": kind = "Bubble"
        default: kind = "Surface"
        }
        let wrapper = ChartPartType.node("c15:filtered\(kind)Series", [:])
        wrapper.children = [n]
        let lst: XNode
        if let have = g.first("c:extLst") { lst = have } else { lst = ChartPartType.node("c:extLst", [:]); g.children.append(lst) }
        let ext: XNode
        if let have = lst.children.first(where: { $0.attrs["uri"] == filteredExt }) { ext = have } else {
            ext = ChartPartType.node("c:ext", ["uri": filteredExt, "xmlns:c15": c15URI])
            lst.children.append(ext)
        }
        ext.children.append(wrapper)
    }

    /// A series' cell references (its name's, categories' and values').
    private static func refs(_ n: XNode) -> [XNode] {
        ["c:strRef", "c:numRef", "c:multiLvlStrRef"].flatMap { n.descendants($0) }
    }

    /// A hidden ser node made a drawn one again: `c:ser`, each reference's formula back in its `c:f`.
    static func show(_ n: XNode) {
        n.name = "c:ser"
        for ref in refs(n) {
            guard let lst = ref.first("c:extLst"),
                  let ext = lst.children.first(where: { $0.attrs["uri"] == filteredExt && $0.first("c15:formulaRef") != nil }),
                  let sq = ext.first("c15:formulaRef")?.first("c15:sqref") else { continue }
            lst.children.removeAll { $0 === ext }
            if lst.children.isEmpty { ref.children.removeAll { $0 === lst } }
            let f = ChartPartType.node("c:f", [:])
            f.text = sq.text
            ref.children.insert(f, at: 0)
        }
    }

    /// Select Data's removals and moves on the part: the series nodes kept are `picked` (old positions, in their new
    /// order), each with its own index, look and cells; the orders they had are handed out again in the new sequence.
    /// Series the app did not read (a second chart group's) stay as they are. false where the ones it read are not all
    /// one group's (the caller then writes a chart of its own).
    private static func regroup(_ plot: XNode, old: Chart, picked: [Int]) -> Bool {
        var all: [(group: XNode, ser: XNode)] = []
        for g in ChartPartType.groups(plot) { for s in g.all("c:ser") { all.append((g, s)) } }
        guard old.series.count <= all.count, let g = all.first?.group else { return false }
        let sers = all.prefix(old.series.count).map(\.ser)
        guard all.prefix(old.series.count).allSatisfy({ $0.group === g }), Set(picked).count == picked.count,
              picked.allSatisfy({ sers.indices.contains($0) }) else { return false }
        let orders = sers.map { Int($0.first("c:order")?["val"] ?? "") ?? 0 }.sorted()
        guard let first = g.children.firstIndex(where: { $0 === sers[0] }) else { return false }
        g.children.removeAll { n in sers.contains { $0 === n } }
        for (k, i) in picked.enumerated() { sers[i].first("c:order")?.attrs["val"] = "\(orders[k])" }
        g.children.insert(contentsOf: picked.map { sers[$0] }, at: first)
        return true
    }

    /// Switch Row/Column on the part: series j now reads category j's row of cells across the old series, named by that
    /// category's cell, over the old series' name cells. Each series keeps its look; points past the new count lose
    /// their own fills and labels. false where the cells do not form that grid (literal data, a second sheet, cells
    /// that do not run on), and the caller writes a chart of its own.
    private static func switchData(_ plot: XNode, old: Chart, new: Chart) -> Bool {
        let gs = ChartPartType.groups(plot)
        guard !gs.isEmpty, plot.first("c:dateAx") == nil,
              !gs.contains(where: { ["c:stockChart", "c:bubbleChart", "c:scatterChart", "c:pieChart", "c:pie3DChart",
                                     "c:doughnutChart", "c:ofPieChart"].contains($0.name) }) else { return false }
        var all: [(group: XNode, ser: XNode)] = []
        for g in gs { for s in g.all("c:ser") { all.append((g, s)) } }
        let m = old.series.count, n = old.categories.count
        guard all.count == m, m > 0, n > 0, new.series.count == n else { return false }
        var names: [Span] = [], vals: [Span] = []
        for e in all {
            guard let t = span(e.ser, "c:tx"), t.count == 1, let v = span(e.ser, "c:val"), v.count == n else { return false }
            names.append(t); vals.append(v)
        }
        guard let catNode = all[0].ser.first("c:cat"), catNode.first("c:strRef") != nil || catNode.first("c:numRef") != nil,
              let cats = span(all[0].ser, "c:cat"), cats.count == n else { return false }
        guard Set(names.map(\.sheet) + vals.map(\.sheet) + [cats.sheet]).count == 1 else { return false }
        /// Cells that run on along one row or one column, as one span.
        func line(_ cells: [(row: Int, col: Int)]) -> Span? {
            guard let a = cells.first, let z = cells.last else { return nil }
            let across = cells.count > 1 && a.row == z.row
            for (k, c) in cells.enumerated() where across ? (c.row != a.row || c.col != a.col + k) : (c.col != a.col || c.row != a.row + k) {
                return nil
            }
            return Span(sheetText: cats.sheetText, sheet: cats.sheet, c0: a.col, r0: a.row, c1: z.col, r1: z.row)
        }
        guard let newCat = line(names.map { ($0.r0, $0.c0) }) else { return false }
        var newVals: [Span] = []
        for j in 0 ..< n {
            guard let s = line(vals.map { $0.cell(j) }) else { return false }
            newVals.append(s)
        }
        let fmt = all[0].ser.first("c:val")?.descendant("c:formatCode")?.text
        resize(plot, &all, to: n)
        for (j, e) in all.enumerated() {
            let ser = e.ser, s = new.series[j], c = cats.cell(j)
            let nameSpan = Span(sheetText: cats.sheetText, sheet: cats.sheet, c0: c.col, r0: c.row, c1: c.col, r1: c.row)
            let tx = XNode(name: "c:tx", attrs: [:])
            tx.children = [ref("c:strRef", nameSpan.text, strings: [s.name], text: true)]
            put(ser, "c:tx", tx, before: ["c:spPr", "c:invertIfNegative", "c:marker", "c:dPt", "c:dLbls", "c:trendline", "c:errBars",
                                          "c:cat", "c:val", "c:smooth"])
            let cat = XNode(name: "c:cat", attrs: [:])
            cat.children = [ref("c:strRef", newCat.text, strings: new.categories, text: true)]
            put(ser, "c:cat", cat, before: ["c:val", "c:smooth"])
            let val = XNode(name: "c:val", attrs: [:])
            val.children = [ref("c:numRef", newVals[j].text, strings: s.values.map { $0.map { ChartXML.number($0) } ?? "" }, text: false)]
            if let fmt { val.first("c:numRef")?.first("c:numCache")?.first("c:formatCode")?.text = fmt }
            put(ser, "c:val", val, before: ["c:smooth", "c:shape"])
            // A point's own fill or label past the new count has no point left.
            ser.children.removeAll { $0.name == "c:dPt" && (Int($0.first("c:idx")?["val"] ?? "") ?? 0) >= m }
            if let dl = ser.first("c:dLbls") {
                dl.children.removeAll { $0.name == "c:dLbl" && (Int($0.first("c:idx")?["val"] ?? "") ?? 0) >= m }
            }
        }
        return true
    }

}
