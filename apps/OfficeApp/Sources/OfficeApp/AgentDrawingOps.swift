#if !os(WASI)
import Foundation
import OfficeText
import FlutterSwiftBridge

/// Charts, shapes, diagrams and SmartArt (W-AGENT-2, docs/plans/writer-agent-api.md milestone 2), through the same
/// helpers as the Insert tab: a chart is Insert > Chart then Edit Data in one call.
extension AgentSession {
    static let drawingOps: [Op] = [
        Op(name: "chart", args: "type?, categories, series:[{name, values}], title?, xTitle?, yTitle?, yMin?, yMax?, legend?, labels?, labelFormat?, width?, height?",
           summary: "insert a native chart as its own paragraph at the cursor, with its data (a chart part and its embedded workbook, as Insert > Chart and Edit Data make): type column (default), bar, line, pie, area, scatter, doughnut or radar; one value per category in each series (null for a gap); yMin and yMax fix the value axis (Format Axis > Bounds); labelFormat a number format for the data labels (e.g. 0.0); size in points (default 432 x 252); replies the chart's para",
           edits: true) { s, a in try s.chart(a) },
        Op(name: "shape", args: "preset?, x, y, width?, height?, text?, fill?, line?",
           summary: "Insert > Shapes: a floating shape standing x, y points from the page's top left corner (preset rect, roundRect, ellipse, triangle, rightArrow or another DrawingML preset; default 96 x 72 pt), anchored to the paragraph at the cursor; text typed in it, fill and line as RRGGBB or none; replies the anchor para",
           edits: true) { s, a in try s.shape(a) },
        Op(name: "diagram", args: "nodes:[{id, text, x, y, w, h, shape?, fill?, line?, color?, size?, bold?}], links?:[{from, to, elbow?, arrow?, color?, width?, fromSide?, toSide?}]",
           summary: "a diagram in line with the text as its own paragraph: one group of boxes with their words and connectors glued to them (Word moves a line with its box); positions in points from the diagram's top left; a link runs right to left between boxes side by side (heights overlap), else bottom to top, so a link to the next row goes down, not across (sides t, b, l, r to choose); replies the para",
           edits: true) { s, a in try s.diagram(a) },
        Op(name: "smartart", args: "layout, items:[text | {text, level}], colors?, style?, width?, height?",
           summary: "Insert > SmartArt as its own paragraph, its Text pane filled: layout blockList, stepProcess, circleCycle or hierarchyBlocks; items one a node in outline order (level 0 top, 1 under the item above...; a text's lines are its paragraphs); colors accent1 (default), colorful, accent2-6, dark2 or outline1; style simple (default), flat, bold or shadow; size in points (default 432 x 252); replies the para",
           edits: true) { s, a in try s.smartArt(a) },
        Op(name: "uishot", args: "out, app?, width?, height?, scale?, dark?, open?, document?, steps?, crop?",
           summary: "a screenshot of the app's own UI, with no window, written to out as PNG (place it with picture): app writer (default), sheets or slides, window width x height (default 1280 x 800), scale image pixels per pixel; open a file in it, or document true to show this session's document in Writer; steps [{tap: label} | {tip: tooltip} | {id: widget key} | {type: text} | {press: enter, escape, tab...} | {at: [x, y]}] as a person would; crop a widget key or [x, y, w, h]; replies out, width and height in pixels") { s, a in
            try s.uiShot(a)
        },
    ]

    func uiShot(_ a: Args) throws -> Reply {
        let out = try a.string("out")
        var spec = a
        var scratch: String? = nil
        defer { if let scratch { try? FileManager.default.removeItem(atPath: scratch) } }
        if a["document"] as? Bool == true {
            guard a["open"] == nil else { throw Failure("document and open are one or the other") }
            let dir = NSTemporaryDirectory() + "agent-uishot-\(ProcessInfo.processInfo.processIdentifier)-\(UInt32.random(in: 0 ... .max))"
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            scratch = dir
            let file = dir + "/Document.docx"
            do { try OfficeFormats.write(controller.document, to: file, pageSetup: pageSetup) } catch { throw Failure("cannot stage the document: \(error)") }
            spec["open"] = file
        }
        let png: Data
        do { png = try UIShot.shoot(spec) } catch let f as UIShot.Failure { throw Failure(f.message) }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { throw Failure("cannot write \(out): \(error)") }
        let px = ImageAttachment.headerPixelSize(png)
        return ["out": out, "width": px?.width ?? 0, "height": px?.height ?? 0]
    }

    /// A colour argument: RRGGBB (a leading # allowed), or none for nil.
    static func hex(_ v: Any?, _ name: String) throws -> String?? {
        guard let v, !(v is NSNull) else { return .none }
        guard var s = v as? String else { throw Failure("\(name) is RRGGBB or none") }
        if s == "none" { return .some(nil) }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit) else { throw Failure("\(name) is RRGGBB or none") }
        return .some(s.uppercased())
    }

    /// Whether black words read better than white on the fill RRGGBB (its luminance, as WCAG weighs the channels).
    static func lightFill(_ hex: String) -> Bool {
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return true }
        let r = Double((v >> 16) & 0xFF), g = Double((v >> 8) & 0xFF), b = Double(v & 0xFF)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 140
    }

    func shape(_ a: Args) throws -> Reply {
        let preset = try a.optionalString("preset") ?? "rect"
        guard !preset.isEmpty, preset.allSatisfy({ $0.isLetter || $0.isNumber }) else { throw Failure("preset is a DrawingML preset name") }
        guard let x = try a.optionalDouble("x"), let y = try a.optionalDouble("y") else { throw Failure("shape needs x and y") }
        let width = try a.optionalDouble("width") ?? 96, height = try a.optionalDouble("height") ?? 72
        for v in [width, height] where !(v > 0 && v <= 1584) { throw Failure("width and height are points above 0 and at most 1584") }
        let fill = try Self.hex(a["fill"], "fill"), line = try Self.hex(a["line"], "line")
        let text = try a.optionalString("text")
        guard let shape = TextBoxInsert.makeShape(preset: preset, width: width, height: height,
                                                  number: TextBoxInsert.nextShapeNumber(in: controller.document), page: (x, y)) else {
            throw Failure("the shape was not made")
        }
        controller.insertImage(shape)
        guard let i = controller.document.paragraphs.firstIndex(where: { $0.image?.id == shape.id }) else { throw Failure("the shape was not inserted") }
        func color(_ hex: String?) -> Color? { hex.flatMap { Int64($0, radix: 16) }.map { Color(0xFF00_0000 | $0) } }
        if let text, !text.isEmpty {
            // Typed into the shape as the in-place editor commits it: centred lines, one paragraph each, with no space after
        // so the words stand in the shape's middle. (Before the colours: the text step rebuilds the shape.)
            let paras = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> RichParagraph in
                var p = RichParagraph(text: String(line))
                p.style.alignment = .center
                p.style.spaceAfter = 0
                return p
            }
            guard controller.giveShapeText(at: i), let xml = TextBoxInsert.contentXML(paras),
                  controller.setTextBoxContent(at: i, paragraphs: paras, contentXML: xml) else { throw Failure("the shape did not take text") }
        }
        if let fill { _ = controller.setShapeFill(at: i, color(fill)) }
        if let line { _ = controller.setShapeOutline(at: i, color(line)) }
        controller.assignParagraphIDs()
        return ["para": Self.idString(controller.document.paragraphs[i].id)]
    }

    func diagram(_ a: Args) throws -> Reply {
        guard let rawNodes = a["nodes"] as? [Any], !rawNodes.isEmpty else { throw Failure("nodes is a list of {id, text, x, y, w, h}") }
        func num(_ o: Args, _ k: String, _ what: String) throws -> Double? {
            guard let v = o[k], !(v is NSNull) else { return nil }
            guard let n = v as? NSNumber else { throw Failure("\(what): \(k) is a number") }
            return n.doubleValue
        }
        var nodes: [WordDiagram.Node] = []
        for (k, item) in rawNodes.enumerated() {
            guard let o = item as? Args else { throw Failure("node \(k + 1) is an object") }
            let key = (o["id"] as? String) ?? (o["id"] as? NSNumber).map { "\($0)" } ?? String(k + 1)
            let what = "node \"\(key)\""
            guard let x = try num(o, "x", what), let y = try num(o, "y", what), let w = try num(o, "w", what), let h = try num(o, "h", what) else {
                throw Failure("\(what) needs x, y, w and h")
            }
            var n = WordDiagram.Node(key: key, text: (o["text"] as? String) ?? "", x: x, y: y, width: w, height: h)
            if let p = o["shape"] as? String { n.preset = p }
            guard !n.preset.isEmpty, n.preset.allSatisfy({ $0.isLetter || $0.isNumber }) else { throw Failure("\(what): shape is a DrawingML preset name") }
            if case let .some(f) = try Self.hex(o["fill"], "\(what) fill") { n.fill = f ?? "FFFFFF" }
            if case let .some(l) = try Self.hex(o["line"], "\(what) line") { n.line = l }
            if case let .some(c) = try Self.hex(o["color"], "\(what) color") { n.textColor = c ?? "000000" } else if o["fill"] != nil {
                // (No colour given: words that show on the fill asked for, black on a light one, else white. The white
                // default left text on a pale fill invisible.)
                n.textColor = Self.lightFill(n.fill) ? "000000" : "FFFFFF"
            }
            if let s = try num(o, "size", what) { n.size = s }
            n.bold = o["bold"] as? Bool ?? false
            nodes.append(n)
        }
        var links: [WordDiagram.Link] = []
        for (k, item) in ((a["links"] as? [Any]) ?? []).enumerated() {
            guard let o = item as? Args, let from = o["from"] as? String, let to = o["to"] as? String else {
                throw Failure("link \(k + 1) is {from, to}")
            }
            var l = WordDiagram.Link(from: from, to: to)
            l.elbow = o["elbow"] as? Bool ?? false
            l.arrow = o["arrow"] as? Bool ?? true
            if case let .some(c) = try Self.hex(o["color"], "link \(k + 1) color") { l.color = c ?? "000000" }
            if let w = try num(o, "width", "link \(k + 1)") { l.width = w }
            for (field, keyPath) in [("fromSide", \WordDiagram.Link.fromSide), ("toSide", \WordDiagram.Link.toSide)] {
                guard let v = o[field] as? String else { continue }
                guard v.count == 1, let c = v.first, "tblr".contains(c) else { throw Failure("link \(k + 1): \(field) is t, b, l or r") }
                l[keyPath: keyPath] = c
            }
            links.append(l)
        }
        let image: ImageAttachment
        do {
            image = try WordDiagram.make(nodes: nodes, links: links, number: TextBoxInsert.nextShapeNumber(in: controller.document))
        } catch let f as WordDiagram.Failure { throw Failure(f.message) }
        guard image.width <= pageSetup.contentWidth + 0.01 else {
            throw Failure("the diagram is \(Self.number(image.width)) pt wide; the text is \(Self.number(pageSetup.contentWidth)) pt")
        }
        controller.insertImage(image)
        guard let i = controller.document.paragraphs.firstIndex(where: { $0.image?.id == image.id }) else { throw Failure("the diagram was not inserted") }
        ownParagraph(i)
        controller.assignParagraphIDs()
        return ["para": Self.idString(controller.document.paragraphs[i].id), "width": image.width, "height": image.height]
    }

    func chart(_ a: Args) throws -> Reply {
        let typeName = try a.optionalString("type") ?? "column"
        guard let type = ChartType(rawValue: typeName) else {
            throw Failure("type is one of \(ChartType.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        guard let rawCategories = a["categories"] as? [Any], !rawCategories.isEmpty else { throw Failure("categories is a list of names") }
        let categories = rawCategories.map { v -> String in
            if let s = v as? String { return s }
            if let n = v as? NSNumber { return Self.number(n.doubleValue) }
            return "\(v)"
        }
        guard let rawSeries = a["series"] as? [Any], !rawSeries.isEmpty else { throw Failure("series is a list of {name, values}") }
        var series: [ChartSeries] = []
        for (k, item) in rawSeries.enumerated() {
            guard let o = item as? Args, let values = o["values"] as? [Any] else { throw Failure("series \(k + 1) is {name, values}") }
            guard values.count == categories.count else {
                throw Failure("series \(k + 1) has \(values.count) values for \(categories.count) categories")
            }
            let numbers = try values.map { v -> Double? in
                if v is NSNull { return nil }
                guard let n = v as? NSNumber else { throw Failure("series \(k + 1) values are numbers or null") }
                return n.doubleValue
            }
            series.append(ChartSeries(name: (o["name"] as? String) ?? "Series \(k + 1)", values: numbers))
        }
        if type.isPie, series.count > 1 { throw Failure("a \(typeName) chart takes one series") }
        var chart = Chart(type: type, title: try a.optionalString("title"), categories: categories, series: series)
        chart.legend = try a.optionalBool("legend") ?? (series.count > 1 || type.isPie)
        chart.dataLabels = try a.optionalBool("labels") ?? false
        if let code = try a.optionalString("labelFormat"), !code.isEmpty, code.lowercased() != "general" { chart.labelFormat = code }
        if type.hasAxes {
            chart.categoryAxisTitle = try a.optionalString("xTitle")
            chart.valueAxisTitle = try a.optionalString("yTitle")
            // (Sized as Word's Add Chart Element writes a new axis title: 10 pt bold. With no size, Word draws one at 18.)
            chart.sizeNewAxisTitles()
            // (Format Axis > Bounds: the value axis fixed at a minimum and a maximum, written as c:scaling's c:min and c:max.)
            chart.valueMin = try a.optionalDouble("yMin")
            chart.valueMax = try a.optionalDouble("yMax")
            if let lo = chart.valueMin, let hi = chart.valueMax, !(hi > lo) { throw Failure("yMax must be above yMin") }
        }
        let width = try a.optionalDouble("width") ?? 432, height = try a.optionalDouble("height") ?? 252
        for v in [width, height] where !(v >= 36 && v <= 1584) { throw Failure("width and height are points from 36 to 1584") }
        guard let image = WordChartInsert.insert(chart, into: controller, width: width, height: height),
              let i = controller.document.paragraphs.firstIndex(where: { $0.image?.id == image.id }) else {
            throw Failure("the chart was not inserted")
        }
        ownParagraph(i)
        controller.assignParagraphIDs()
        return ["para": Self.idString(controller.document.paragraphs[i].id), "width": width, "height": height]
    }

    func smartArt(_ a: Args) throws -> Reply {
        func pick<T>(_ key: String, _ all: [T], _ id: (T) -> String, _ name: (T) -> String) throws -> T? {
            guard let v = try a.optionalString(key) else { return nil }
            let k = v.lowercased().filter { $0 != " " }
            guard let hit = all.first(where: { id($0).lowercased() == k || name($0).lowercased().filter { $0 != " " } == k }) else {
                throw Failure("\(key) is one of \(all.map(id).joined(separator: ", "))")
            }
            return hit
        }
        guard let layout = try pick("layout", SmartArtCatalog.layouts, \.id, \.name) else {
            throw Failure("smartart needs a layout: \(SmartArtCatalog.layouts.map(\.id).joined(separator: ", "))")
        }
        let colors = try pick("colors", SmartArtCatalog.colors, \.id, \.name) ?? SmartArtCatalog.colors[0]
        let style = try pick("style", SmartArtCatalog.styles, \.id, \.name) ?? SmartArtCatalog.styles[0]
        guard let rawItems = a["items"] as? [Any], !rawItems.isEmpty else { throw Failure("items is a list of texts or {text, level}") }
        var items: [(text: [String], level: Int)] = []
        for (k, item) in rawItems.enumerated() {
            var text: String?, level = 0
            if let s = item as? String { text = s } else if let o = item as? Args {
                text = o["text"] as? String
                if let l = o["level"] { guard let n = l as? NSNumber, n.doubleValue == n.doubleValue.rounded(), n.intValue >= 0 else {
                    throw Failure("item \(k + 1): level is a whole number from 0") }
                    level = n.intValue
                }
            }
            guard let text else { throw Failure("item \(k + 1) is a text or {text, level}") }
            guard level <= (items.last?.level ?? -1) + 1 else { throw Failure("item \(k + 1) is level \(level), deeper than one under the item above") }
            items.append((text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), level))
        }
        let width = try a.optionalDouble("width") ?? 432, height = try a.optionalDouble("height") ?? 252
        for v in [width, height] where !(v >= 36 && v <= 1584) { throw Failure("width and height are points from 36 to 1584") }
        guard width <= pageSetup.contentWidth + 0.01 else {
            throw Failure("the SmartArt is \(Self.number(width)) pt wide; the text is \(Self.number(pageSetup.contentWidth)) pt")
        }
        guard let image = WordSmartArt.insert(layout, colors: colors, style: style, width: width, height: height, into: controller),
              let i = controller.document.paragraphs.firstIndex(where: { $0.image?.id == image.id }) else {
            throw Failure("the SmartArt was not inserted")
        }
        ownParagraph(i)
        // Typed into its Text pane: the sample nodes take the items in turn, more are added, the rest let go.
        let filled = WordSmartArt.edit(controller, at: i) { model in
            let have = model.outline.map(\.id)
            var lines: [SmartArtLine] = []
            for (k, item) in items.enumerated() {
                let id = k < have.count ? have[k] : model.addNode(item.text)
                model.setText(id, item.text)
                lines.append(SmartArtLine(id: id, depth: item.level, text: item.text))
            }
            model.apply(lines)
        }
        // (Redrawn in place: the diagram is still paragraph i.)
        guard filled, WordSmartArt.diagram(at: i, in: controller.document) != nil else { throw Failure("the SmartArt did not take its items") }
        controller.assignParagraphIDs()
        return ["para": Self.idString(controller.document.paragraphs[i].id)]
    }

    /// A number as a category name: whole numbers without ".0".
    static func number(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v)
    }
}
#endif
