// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-OB-5: Chart Design > Chart Styles in Word. A chart style is written into the chart part as explicit formatting,
// as Word writes it: each place of the chart (the chart area, the title, the legend, the plot area, the axes and their
// gridlines, the series, a pie's slices, the data labels) gets what Word wrote there for that style, and an element
// the style does not show (gridlines, labels, a value axis, the legend) is taken out. The table
// (WordChartStylesData.swift) is generated from Word's own output for every style (test/lab/wobstyle). Series and
// slices take their colour from the chart's palette (Change Colors), the n-th item the palette's n-th colour.
// Word's styles are numbered per kind of chart; a kind's gallery starts at the style Word gives a new chart of it
// (lab 3): clustered column 201-214, clustered bar 216-226, line 227-239, scatter 240-250, pie 251-262, doughnut
// 251-261, area 276-285, radar 317-321 (the ends from labs 1 and 2, see gen-chart-styles.py).

import Foundation

enum WordChartStyles {
    enum Family { case column, bar, line, area, scatter, pie, doughnut, radar }

    /// The family of styles the chart part offers: a 2-D clustered column or bar chart, a standard line or area
    /// chart, a scatter, pie, doughnut or radar chart, with one group of series; nil for any other.
    static func family(_ space: XNode) -> Family? {
        guard space.name == "c:chartSpace", let chart = space.first("c:chart"), chart.first("c:view3D") == nil,
              let plot = chart.first("c:plotArea") else { return nil }
        let groups = plot.children.filter { $0.name.hasSuffix("Chart") }
        guard groups.count == 1, let g = groups.first else { return nil }
        let axes = plot.first("c:catAx") != nil && plot.first("c:valAx") != nil
        let grouping = g.first("c:grouping")?["val"]
        switch g.name {
        case "c:pieChart": return .pie
        case "c:doughnutChart": return .doughnut
        case "c:barChart" where axes && (grouping ?? "clustered") == "clustered":
            return g.first("c:barDir")?["val"] == "bar" ? .bar : .column
        case "c:lineChart" where axes && (grouping ?? "standard") == "standard": return .line
        case "c:areaChart" where axes && (grouping ?? "standard") == "standard": return .area
        case "c:scatterChart" where plot.all("c:valAx").count == 2: return .scatter
        case "c:radarChart" where axes: return .radar
        default: return nil
        }
    }

    static func ids(_ f: Family) -> [Int] { table(f).keys.sorted() }
    /// Word's name for the style: "Style 1" ... in the family's order.
    static func name(_ id: Int, _ f: Family) -> String { "Style \((ids(f).firstIndex(of: id) ?? 0) + 1)" }

    private static func table(_ f: Family) -> [Int: [(String, Int?)]] {
        switch f {
        case .column: column
        case .bar: bar
        case .line: line
        case .area: area
        case .scatter: scatter
        case .pie: pie
        case .doughnut: doughnut
        case .radar: radar
        }
    }

    /// Child orders of the elements a style writes into (ECMA-376 Part 1, the chart schema).
    private static let orders: [String: [String]] = [
        "c:chartSpace": ["c:date1904", "c:lang", "c:roundedCorners", "mc:AlternateContent", "c:style", "c:clrMapOvr",
                         "c:pivotSource", "c:protection", "c:chart", "c:spPr", "c:txPr", "c:externalData",
                         "c:printSettings", "c:userShapes", "c:extLst"],
        "c:chart": ["c:title", "c:autoTitleDeleted", "c:pivotFmts", "c:view3D", "c:floor", "c:sideWall", "c:backWall",
                    "c:plotArea", "c:legend", "c:plotVisOnly", "c:dispBlanksAs", "c:showDLblsOverMax", "c:extLst"],
        "c:title": ["c:tx", "c:layout", "c:overlay", "c:spPr", "c:txPr", "c:extLst"],
        "c:legend": ["c:legendPos", "c:legendEntry", "c:layout", "c:overlay", "c:spPr", "c:txPr", "c:extLst"],
        "c:plotArea": ["c:layout", "c:dTable", "c:spPr", "c:extLst"],
        "c:barChart": ["c:barDir", "c:grouping", "c:varyColors", "c:ser", "c:dLbls", "c:gapWidth", "c:overlap",
                       "c:serLines", "c:axId", "c:extLst"],
        "c:pieChart": ["c:varyColors", "c:ser", "c:dLbls", "c:firstSliceAng", "c:extLst"],
        "c:doughnutChart": ["c:varyColors", "c:ser", "c:dLbls", "c:firstSliceAng", "c:holeSize", "c:extLst"],
        "c:lineChart": ["c:grouping", "c:varyColors", "c:ser", "c:dLbls", "c:dropLines", "c:hiLowLines", "c:upDownBars",
                        "c:marker", "c:smooth", "c:axId", "c:extLst"],
        "c:areaChart": ["c:grouping", "c:varyColors", "c:ser", "c:dLbls", "c:dropLines", "c:axId", "c:extLst"],
        "c:scatterChart": ["c:scatterStyle", "c:varyColors", "c:ser", "c:dLbls", "c:axId", "c:extLst"],
        "c:radarChart": ["c:radarStyle", "c:varyColors", "c:ser", "c:dLbls", "c:axId", "c:extLst"],
        // A series' children, by the group it is in.
        "c:barChart/c:ser": ["c:idx", "c:order", "c:tx", "c:spPr", "c:invertIfNegative", "c:pictureOptions", "c:dPt",
                             "c:dLbls", "c:trendline", "c:errBars", "c:cat", "c:val", "c:shape", "c:extLst"],
        "c:pieChart/c:ser": pieSer, "c:doughnutChart/c:ser": pieSer,
        "c:lineChart/c:ser": ["c:idx", "c:order", "c:tx", "c:spPr", "c:marker", "c:dPt", "c:dLbls", "c:trendline",
                              "c:errBars", "c:cat", "c:val", "c:smooth", "c:extLst"],
        "c:areaChart/c:ser": ["c:idx", "c:order", "c:tx", "c:spPr", "c:pictureOptions", "c:dPt", "c:dLbls", "c:trendline",
                              "c:errBars", "c:cat", "c:val", "c:extLst"],
        "c:scatterChart/c:ser": ["c:idx", "c:order", "c:tx", "c:spPr", "c:marker", "c:dPt", "c:dLbls", "c:trendline",
                                 "c:errBars", "c:xVal", "c:yVal", "c:smooth", "c:extLst"],
        "c:radarChart/c:ser": ["c:idx", "c:order", "c:tx", "c:spPr", "c:marker", "c:dPt", "c:dLbls", "c:cat", "c:val",
                               "c:extLst"],
        "c:catAx": axis, "c:valAx": axis,
    ]
    private static let pieSer = ["c:idx", "c:order", "c:tx", "c:spPr", "c:explosion", "c:dPt", "c:dLbls", "c:cat", "c:val",
                                 "c:extLst"]
    /// Word's automatic marker shapes, series by series (the first three from the lab, the rest Excel's order).
    static let symbols = ["diamond", "square", "triangle", "x", "star", "circle", "plus", "dot", "dash"]
    private static let axis = ["c:axId", "c:scaling", "c:delete", "c:axPos", "c:majorGridlines", "c:minorGridlines",
                               "c:title", "c:numFmt", "c:majorTickMark", "c:minorTickMark", "c:tickLblPos", "c:spPr",
                               "c:txPr", "c:crossAx", "c:crosses", "c:crossesAt", "c:crossBetween", "c:auto",
                               "c:lblAlgn", "c:lblOffset", "c:majorUnit", "c:minorUnit", "c:noMultiLvlLbl", "c:extLst"]

    /// `node`'s child `name` set to `new` (in schema order where it is new), or taken out where `new` is nil.
    private static func put(_ node: XNode, _ name: String, _ new: XNode?, order: [String]) {
        node.children.removeAll { $0.name == name }
        guard let new else { return }
        let rank = order.firstIndex(of: name) ?? order.count
        let at = node.children.firstIndex { (order.firstIndex(of: $0.name) ?? -1) > rank } ?? node.children.count
        node.children.insert(new, at: at)
    }

    private static let declarations = " xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\""
        + " xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""

    private static func node(_ xml: String) -> XNode? {
        XNode.parse(Data(("<r" + declarations + ">" + xml + "</r>").utf8))?.children.first
    }

    /// A templated fragment for item `i` of `n` in `palette`: {C} its colour element, {O} that element's opening (with
    /// its variation) where the fragment adds children, {I} its index, {S} its automatic marker shape; {L}...{L}
    /// repeated for each of `points`.
    static func fill(_ fragment: String, item i: Int, of n: Int, palette: ChartPalette, points: Int) -> String {
        var x = fragment
        if let a = x.rangeOfSubstring("{L}"), let b = x.rangeOfSubstring("{L}", in: a.upperBound ..< x.endIndex) {
            let one = String(x[a.upperBound ..< b.lowerBound])
            let each = (0 ..< points).map { one.replacingAll("{I}", with: String($0)) }.joined()
            x = String(x[..<a.lowerBound]) + each + String(x[b.upperBound...])
        }
        let colour = palette.element(i, of: n)
        var open = colour
        if open.hasSuffix("/>") { open = String(open.dropLast(2)) + ">" }
        else if let end = open.rangeOfSubstring("</a:schemeClr>") { open = String(open[..<end.lowerBound]) }
        return x.replacingAll("{C}", with: colour).replacingAll("{O}", with: open).replacingAll("{I}", with: String(i))
            .replacingAll("{S}", with: symbols[i % symbols.count])
    }

    /// The number of points of a series (its values' cache).
    private static func points(_ ser: XNode) -> Int {
        let val = ser.first("c:val") ?? ser.first("c:yVal")
        if let n = val?.descendant("c:ptCount")?["val"].flatMap(Int.init) { return n }
        return val?.descendants("c:pt").count ?? 0
    }

    /// The chart part `xml` in style `id`, its series and slices in `palette`; nil where the part does not take it.
    static func apply(_ id: Int, to xml: String, palette: ChartPalette = ChartPalette(id: 10)) -> String? {
        guard let space = XNode.parse(Data(xml.utf8)), let f = family(space), let roles = table(f)[id],
              let chart = space.first("c:chart"), let plot = chart.first("c:plotArea"),
              let group = plot.children.first(where: { $0.name.hasSuffix("Chart") }) else { return nil }
        let sers = group.all("c:ser")
        let serOrder = orders[group.name + "/c:ser"] ?? []
        if roles.contains(where: { $0.0 == "legend" && $0.1 == nil }) {
            chart.children.removeAll { $0.name == "c:legend" }
        } else if chart.first("c:legend") == nil, roles.contains(where: { $0.0.hasPrefix("legend/") }) {
            put(chart, "c:legend", XNode(name: "c:legend", attrs: [:]), order: orders["c:chart"] ?? [])
        }
        for (role, k) in roles where role != "legend" {
            guard let slash = role.lastIndex(of: "/") else { continue }
            let place = String(role[..<slash]), name = String(role[role.index(after: slash)...])
            let fragment = k.map { fragments[$0] }
            if place == "ser" {
                for (i, ser) in sers.enumerated() {
                    if name == "c:dPt" {
                        // A pie's slices: one c:dPt each, in the palette's colour of the slice.
                        ser.children.removeAll { $0.name == "c:dPt" }
                        guard let fragment else { continue }
                        let n = points(ser)
                        let at = ser.children.firstIndex { (serOrder.firstIndex(of: $0.name) ?? -1) > (serOrder.firstIndex(of: "c:dPt") ?? 0) }
                            ?? ser.children.count
                        let dpts = (0 ..< n).compactMap { node(fill(fragment, item: $0, of: n, palette: palette, points: n)) }
                        ser.children.insert(contentsOf: dpts, at: at)
                    } else {
                        put(ser, name, fragment.flatMap { node(fill($0, item: i, of: sers.count, palette: palette, points: points(ser))) },
                            order: serOrder)
                    }
                }
                continue
            }
            let target: XNode?
            switch place {
            case "space": target = space
            case "title": target = chart.first("c:title")
            case "legend": target = chart.first("c:legend")
            case "plotArea": target = plot
            case "group": target = group
            case "c:valAx2": target = plot.all("c:valAx").dropFirst().first
            default: target = plot.first(place)
            }
            guard let target, let order = orders[target.name] else { continue }
            put(target, name, fragment.flatMap(node), order: order)
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n" + PptxXML.serialize(space)
    }

    static let styleRelType = "http://schemas.microsoft.com/office/2011/relationships/chartStyle"
    static let styleType = "application/vnd.ms-office.chartstyle+xml"

    /// Word's chart style part (cs:chartStyle) for style `id`, the part its gallery ticks the style from; nil for an
    /// id without one.
    static func stylePart(_ id: Int) -> String? {
        guard let row = styleParts[id] else { return nil }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\r\n"
            + "<cs:chartStyle xmlns:cs=\"http://schemas.microsoft.com/office/drawing/2012/chartStyle\""
            + " xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" id=\"\(id)\">"
            + row.map { styleEntries[$0] }.joined() + "</cs:chartStyle>"
    }

    /// The chart part at `path` given the style part of style `id`: the parts to write (the style part, and the chart's
    /// relationships where they gain the style's) and the new part's content type. The style part keeps the target of
    /// the chart's chartStyle relationship where it has one; otherwise it is the first free word/charts/styleN.xml,
    /// N the chart's own number where free, as Word names it.
    static func styleParts(_ id: Int, chart path: String, parts: [String: Data]) -> (parts: [(String, Data?)], types: [String: String])? {
        guard let xml = stylePart(id), let slash = path.lastIndex(of: "/") else { return nil }
        let dir = String(path[..<slash]), file = String(path[path.index(after: slash)...])
        let relsPath = dir + "/_rels/" + file + ".rels"
        guard let relsData = parts[relsPath], let rels = XNode.parse(relsData) else { return nil }
        let style = Data(xml.utf8)
        if let rel = rels.relationships().first(where: { $0["Type"] == styleRelType }), let target = rel["Target"] {
            let at = DocxFormat._resolvePath(dir, target)
            return ([(at, style)], [at: styleType])
        }
        let digits = file.filter(\.isNumber)
        var n = Int(digits) ?? 1
        while parts[dir + "/style\(n).xml"] != nil { n += 1 }
        let at = dir + "/style\(n).xml"
        let ids = Set(rels.relationships().compactMap { $0["Id"] })
        var k = 1
        while ids.contains("rId\(k)") { k += 1 }
        var text = String(decoding: relsData, as: UTF8.self)
        guard let end = text.rangeOfSubstring("</Relationships>") else { return nil }
        text.insert(contentsOf: "<Relationship Id=\"rId\(k)\" Type=\"\(styleRelType)\" Target=\"style\(n).xml\"/>", at: end.lowerBound)
        return ([(at, style), (relsPath, Data(text.utf8))], [at: styleType])
    }

    /// The style the part is in: the one whose every place holds what that style writes there; nil for none.
    /// Some styles write the same chart part (Word's pie Style 1 and Style 12): there the style part's id (`hint`)
    /// decides, as it does in Word's gallery.
    static func current(_ xml: String, palette: ChartPalette = ChartPalette(id: 10), hint: Int? = nil) -> Int? {
        guard let space = XNode.parse(Data(xml.utf8)), let f = family(space) else { return nil }
        let now = PptxXML.serialize(space)
        let order = hint.map { h in ids(f).contains(h) ? [h] + ids(f).filter { $0 != h } : ids(f) } ?? ids(f)
        return order.first { apply($0, to: xml, palette: palette)?.hasSuffix(now) == true }
    }

    /// The id of the chart's style part (cs:chartStyle, reached from the chart part at `path`); nil where it has none.
    static func styleID(chart path: String, parts: [String: Data]) -> Int? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        let dir = String(path[..<slash]), file = String(path[path.index(after: slash)...])
        guard let rels = parts[dir + "/_rels/" + file + ".rels"].flatMap({ XNode.parse($0) }),
              let target = rels.relationships().first(where: { $0["Type"] == styleRelType })?["Target"],
              let style = parts[DocxFormat._resolvePath(dir, target)].flatMap({ XNode.parse($0) }) else { return nil }
        return style["id"].flatMap { Int($0) }
    }
}
