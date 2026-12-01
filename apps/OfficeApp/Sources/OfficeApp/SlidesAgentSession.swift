#if !os(WASI)
import Foundation
import OfficeText
import FlutterSwiftBridge

/// A Slides deck an agent drives, one JSON request per line (W-AGENT-5, docs/plans/writer-agent-api.md section 11).
/// It works through the same `DeckController` the ribbon calls, so an op is the ribbon's command and one undo step.
/// `slide` is 1-based (default the current one); `shape` is an id, a name, or title / subtitle / body. Positions are
/// points from the slide's top left; a 16:9 slide is 960 x 540.
final class SlidesAgentSession {
    typealias Op = AgentWire.Op<SlidesAgentSession>
    typealias Args = AgentWire.Args
    typealias Reply = AgentWire.Reply
    typealias Failure = AgentWire.Failure

    let deck: DeckController
    private(set) var path: String?

    init() {
        deck = DeckController()
        deck.newDeck()
    }

    /// The session of an open Slides window: its own controller, nothing copied.
    init(deck: DeckController, path: String?) {
        self.deck = deck
        self.path = path
    }

    func open(_ file: String) throws {
        guard let data = FileManager.default.contents(atPath: file) else { throw Failure("cannot read \(file)") }
        do {
            let (state, theme, package) = try Pptx.read(data)
            deck.load(state, theme: theme, package: package)
        } catch { throw Failure("cannot open \(file): \(error)") }
        path = file
    }

    func handle(_ line: String) -> String {
        AgentWire.handle(line) { req in
            guard let name = req["op"] as? String else { throw Failure("no \"op\"; try help") }
            if name == "help" { return ["help": Self.help()] }
            guard let op = Self.ops.first(where: { $0.name == name }) else { throw Failure("unknown op \"\(name)\"; try help") }
            return try op.run(self, req)
        }
    }

    // MARK: helpers

    func slideIndex(_ a: Args, key: String = "slide") throws -> Int {
        guard let v = a[key], !(v is NSNull) else { return deck.current }
        guard let n = v as? Int, n >= 1, n <= deck.slides.count else { throw Failure("\"\(key)\" is a slide number from 1 to \(deck.slides.count)") }
        return n - 1
    }

    /// Makes the op's slide the current one (every edit acts on it).
    func activate(_ a: Args) throws -> Slide {
        let i = try slideIndex(a)
        if i != deck.current { deck.select(i) }
        return deck.currentSlide
    }

    func find(_ a: Args, in slide: Slide, key: String = "shape") throws -> SlideShape {
        guard let v = a[key] else { throw Failure("\"\(key)\" is a shape id, name, or title, subtitle or body") }
        if let id = v as? Int, let s = slide.shapes.first(where: { $0.id == id }) { return s }
        if let name = v as? String {
            if let s = slide.shapes.first(where: { $0.name.lowercased() == name.lowercased() }) { return s }
            let roles: [String: [PlaceholderRole]] = ["title": [.title, .ctrTitle], "subtitle": [.subTitle], "body": [.body]]
            if let want = roles[name.lowercased()],
               let s = slide.shapes.first(where: { if case .placeholder(let r) = $0.kind { return want.contains(r) }; return false }) { return s }
        }
        throw Failure("no shape \(v) on slide \(deck.current + 1); info lists them")
    }

    static func kindName(_ s: SlideShape) -> String {
        switch s.kind {
        case .placeholder(let r): return "placeholder:\(r.rawValue)"
        case .textBox: return "textbox"
        case .geometry(let p): return "shape:\(p.rawValue)"
        case .picture: return "picture"
        case .chart: return "chart"
        case .opaque(let o): return o.diagram != nil ? "smartart" : "other"
        default: return "other"
        }
    }

    private func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    func shapeJSON(_ s: SlideShape) -> [String: Any] {
        var d: [String: Any] = ["id": s.id, "name": s.name, "kind": Self.kindName(s),
                                "left": r2(s.frame.left), "top": r2(s.frame.top), "width": r2(s.frame.width), "height": r2(s.frame.height)]
        if let t = s.text?.document.plainText(), !t.isEmpty { d["text"] = t }
        return d
    }

    func slideJSON(_ i: Int) -> [String: Any] {
        let s = deck.slides[i]
        var d: [String: Any] = ["slide": i + 1, "layout": "\(s.layout)", "shapes": s.shapes.map(shapeJSON)]
        let notes = s.notes.document.plainText()
        if !notes.isEmpty { d["notes"] = notes }
        return d
    }

    /// Replaces a text body's words, keeping the formatting of its first paragraph (a placeholder keeps its bullets and size).
    func setText(_ c: RichDocumentController, _ text: String) {
        c.selectAll()
        let lines = text.replacingAll("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        for (k, line) in lines.enumerated() {
            if k > 0 { c.insertParagraphBreak() }
            if !line.isEmpty { c.insertText(String(line)) }
        }
        if text.isEmpty { c.insertText("") }
    }

    func frame(_ a: Args, default d: Rect) throws -> Rect {
        let l = try a.optionalDouble("left") ?? d.left, t = try a.optionalDouble("top") ?? d.top
        let w = try a.optionalDouble("width") ?? d.width, h = try a.optionalDouble("height") ?? d.height
        guard w > 0, h > 0, w <= 5000, h <= 5000 else { throw Failure("width and height are points above 0") }
        return Rect.fromLTWH(l, t, w, h)
    }

    func color(_ a: Args, _ key: String) throws -> Color?? {
        guard a[key] != nil else { return .none }
        if a[key] as? String == "none" { return .some(nil) }
        guard let n = try AgentWire.rgb(a[key], key) else { return .none }
        return .some(Color(0xFF00_0000 | Int64(n)))
    }

    // MARK: ops

    static let ops: [Op] = [
        Op(name: "open", args: "path", summary: "load a .pptx (the session starts on a new deck)") { s, a in try s.open(try a.string("path")); return s.info() },
        Op(name: "info", args: "slide?", summary: "the deck: slide size, each slide's layout, shapes (id, name, kind, position, text) and notes; with slide, that one only") { s, a in
            if a["slide"] != nil { return s.slideJSON(try s.slideIndex(a)) }
            return s.info()
        },
        Op(name: "save", args: "path?, pdf?", summary: "write the deck as .pptx (path defaults to the opened file); pdf also writes every slide as a PDF") { s, a in try s.save(a) },
        Op(name: "addSlide", args: "layout?, title?, body?", summary: "add a slide after the current one and go to it: layout titleSlide, titleAndContent, sectionHeader, twoContent, comparison, titleOnly, blank; title and body fill its placeholders", edits: true) { s, a in
            try s.addSlide(a)
        },
        Op(name: "deleteSlide", args: "slide?", summary: "delete a slide (the last one cannot go)", edits: true) { s, a in
            guard s.deck.slides.count > 1 else { throw Failure("a deck keeps at least one slide") }
            s.deck.deleteSlide(try s.slideIndex(a)); return s.info()
        },
        Op(name: "moveSlide", args: "slide?, to", summary: "move a slide to position `to` (1-based)", edits: true) { s, a in
            let from = try s.slideIndex(a)
            guard let to = try a.optionalInt("to"), to >= 1, to <= s.deck.slides.count else { throw Failure("\"to\" is a slide number from 1 to \(s.deck.slides.count)") }
            s.deck.moveSlide(from, to: to - 1); return s.info()
        },
        Op(name: "selectSlide", args: "slide", summary: "go to a slide") { s, a in _ = try s.activate(a); return s.info() },
        Op(name: "text", args: "shape, text, slide?", summary: "set a shape's words (a title or body placeholder, text box or shape); lines split on newline, the formatting of the first line stays", edits: true) { s, a in
            let slide = try s.activate(a); let shape = try s.find(a, in: slide)
            guard let c = shape.text else { throw Failure("that shape holds no text") }
            s.deck._checkpoint(); s.setText(c, try a.string("text")); return s.shapeJSON(shape)
        },
        Op(name: "textbox", args: "text, left?, top?, width?, slide?", summary: "Insert > Text Box with the words, near the middle unless placed", edits: true) { s, a in
            let slide = try s.activate(a)
            let at = a["left"] != nil || a["top"] != nil || a["width"] != nil ? try s.frame(a, default: Rect.fromLTWH(72, 72, s.deck.slideSize.width * 0.6, 40)) : nil
            let shape = s.deck.addTextBox(text: try a.string("text"), at: at)
            _ = slide; return s.shapeJSON(shape)
        },
        Op(name: "shape", args: "preset, left?, top?, width?, height?, fill?, line?, lineWidth?, text?, slide?", summary: "Insert > Shapes: preset is a DrawingML name (rect, roundRect, ellipse, triangle, rightArrow, line, star5, wedgeRectCallout…); fill and line RRGGBB or none; text goes inside", edits: true) { s, a in
            try s.shape(a)
        },
        Op(name: "picture", args: "path, left?, top?, width?, height?, slide?", summary: "Insert > Picture from a PNG or JPEG file; width alone keeps the proportions", edits: true) { s, a in
            try s.picture(a)
        },
        Op(name: "chart", args: "type?, categories, series, title?, xTitle?, yTitle?, legend?, labels?, left?, top?, width?, height?, slide?", summary: "Insert > Chart with your data: type column, bar, line, pie, area, scatter, doughnut or radar; categories a list of names; series a list of {name, values}", edits: true) { s, a in
            try s.chart(a)
        },
        Op(name: "smartart", args: "layout, items, colors?, style?, left?, top?, width?, height?, slide?", summary: "Insert > SmartArt: layout (see the Writer smartart op) with items as texts or {text, level}", edits: true) { s, a in
            try s.smartArt(a)
        },
        Op(name: "notes", args: "text, slide?", summary: "the slide's speaker notes", edits: true) { s, a in
            let slide = try s.activate(a); s.deck._checkpoint(); s.setText(slide.notes, try a.string("text")); return [:]
        },
        Op(name: "move", args: "shape, left?, top?, width?, height?, slide?", summary: "move or resize a shape", edits: true) { s, a in
            let slide = try s.activate(a); let shape = try s.find(a, in: slide)
            let f = try s.frame(a, default: shape.frame)
            s.deck._checkpoint(); shape.frame = f; s.deck._changed(); return s.shapeJSON(shape)
        },
        Op(name: "deleteShape", args: "shape, slide?", summary: "delete a shape", edits: true) { s, a in
            let slide = try s.activate(a); let shape = try s.find(a, in: slide)
            s.deck.selectShapes([shape]); s.deck.deleteSelection(); return [:]
        },
        Op(name: "render", args: "out, slide?, width?, scale?", summary: "the slide as the editor draws it, written to out as PNG (no window)") { s, a in try s.render(a) },
        Op(name: "undo", args: "", summary: "undo the last edit") { s, _ in s.deck.undo(); return s.info() },
        Op(name: "redo", args: "", summary: "redo what undo took back") { s, _ in s.deck.redo(); return s.info() },
    ]

    // MARK: op bodies

    func info() -> Reply {
        var out: Reply = ["kind": "slides", "width": r2(deck.slideSize.width), "height": r2(deck.slideSize.height),
                          "current": deck.current + 1, "slides": (0 ..< deck.slides.count).map(slideJSON), "edited": deck.edits > 0]
        if let path { out["path"] = path }
        return out
    }

    /// A window sets this to learn that the deck was written, so it can clear its edited mark (a headless session has none).
    var onSaved: ((String) -> Void)?

    func save(_ a: Args) throws -> Reply {
        guard let target = try a.optionalString("path") ?? path else { throw Failure("no path: pass \"path\"") }
        let data: Data
        do { data = try Pptx.write(deck) } catch { throw Failure("cannot save: \(error)") }
        do { try data.write(to: URL(fileURLWithPath: target)) } catch { throw Failure("cannot write \(target): \(error)") }
        path = target
        onSaved?(target)
        var out: Reply = ["path": target, "bytes": data.count]
        if let pdf = try a.optionalString("pdf") {
            var done: Bool? = nil
            Task { @MainActor in
                done = await SlidesPdf.write(deck, cache: SlideTextCache(), to: pdf, title: ((target as NSString).lastPathComponent as NSString).deletingPathExtension)
            }
            let deadline = Date().addingTimeInterval(pdfExportSeconds())
            while done == nil && Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
            guard done == true else { throw Failure("the PDF did not finish") }
            out["pdf"] = pdf
        }
        return out
    }

    static let layouts: [String: SlideLayoutKind] = ["titleslide": .titleSlide, "titleandcontent": .titleAndContent, "sectionheader": .sectionHeader,
                                                     "twocontent": .twoContent, "comparison": .comparison, "titleonly": .titleOnly, "blank": .blank]

    func addSlide(_ a: Args) throws -> Reply {
        var kind: SlideLayoutKind? = nil
        if let n = try a.optionalString("layout") {
            guard let k = Self.layouts[n.lowercased()] else { throw Failure("layout is one of titleSlide, titleAndContent, sectionHeader, twoContent, comparison, titleOnly, blank") }
            kind = k
        }
        let slide = deck.addSlide(kind)
        for (key, role) in [("title", "title"), ("body", "body")] {
            guard let t = try a.optionalString(key) else { continue }
            guard let shape = try? find(["shape": role], in: slide), let c = shape.text else { throw Failure("this layout has no \(key) placeholder") }
            setText(c, t)
        }
        return slideJSON(deck.current)
    }

    func shape(_ a: Args) throws -> Reply {
        _ = try activate(a)
        let depth = deck.undoDepth
        defer { deck.coalesceUndo(since: depth) }
        let name = try a.string("preset")
        guard name.allSatisfy({ $0.isLetter || $0.isNumber }), !name.isEmpty else { throw Failure("preset is a DrawingML name like rect or ellipse") }
        let d = deck.slideSize
        let f = try frame(a, default: Rect.fromLTWH(d.width / 2 - 100, d.height / 2 - 60, 200, 120))
        let shape = deck.addShape(ShapePreset(rawValue: name), frame: f)
        if let fill = try color(a, "fill") { deck.setFill(fill) }
        if let line = try color(a, "line") { deck.setOutline(line) }
        if let w = try a.optionalDouble("lineWidth") { guard w >= 0 && w <= 100 else { throw Failure("lineWidth is 0 to 100 points") }; deck.setOutlineWidth(w) }
        if let t = try a.optionalString("text") {
            guard let c = shape.text else { throw Failure("a \(name) holds no text") }
            setText(c, t)
        }
        return shapeJSON(shape)
    }

    func picture(_ a: Args) throws -> Reply {
        _ = try activate(a)
        let path = try a.string("path")
        guard let data = FileManager.default.contents(atPath: path) else { throw Failure("cannot read \(path)") }
        guard let px = ImageAttachment.headerPixelSize(data) else { throw Failure("\(path) is not a PNG or JPEG") }
        let image = ImageAttachment.inserted(data: data, name: (path as NSString).lastPathComponent,
                                             pixelWidth: Double(px.width), pixelHeight: Double(px.height), maxWidth: deck.slideSize.width)
        var natural = Size(Double(px.width) * 0.75, Double(px.height) * 0.75)
        let w = try a.optionalDouble("width"), h = try a.optionalDouble("height")
        for v in [w, h].compactMap({ $0 }) where !(v > 0 && v <= 5000) { throw Failure("width and height are points above 0") }
        switch (w, h) {
        case let (w?, h?): natural = Size(w, h)
        case let (w?, nil): natural = Size(w, natural.height * w / natural.width)
        case let (nil, h?): natural = Size(natural.width * h / natural.height, h)
        default: break
        }
        var at: Rect? = nil
        if a["left"] != nil || a["top"] != nil {
            at = Rect.fromLTWH(try a.optionalDouble("left") ?? 0, try a.optionalDouble("top") ?? 0, natural.width, natural.height)
        }
        let shape = deck.addPicture(image, naturalSize: natural, at: at)
        if at == nil, w != nil || h != nil { var f = shape.frame; f = Rect.fromLTWH(f.left, f.top, natural.width, natural.height); shape.frame = f }
        return shapeJSON(shape)
    }

    func chart(_ a: Args) throws -> Reply {
        _ = try activate(a)
        let depth = deck.undoDepth
        defer { deck.coalesceUndo(since: depth) }
        let typeName = try a.optionalString("type") ?? "column"
        guard let type = ChartType(rawValue: typeName) else { throw Failure("type is one of \(ChartType.allCases.map(\.rawValue).joined(separator: ", "))") }
        guard let rawCategories = a["categories"] as? [Any], !rawCategories.isEmpty else { throw Failure("categories is a list of names") }
        let categories = rawCategories.map { AgentWire.text($0) ?? "\($0)" }
        guard let rawSeries = a["series"] as? [Any], !rawSeries.isEmpty else { throw Failure("series is a list of {name, values}") }
        var series: [ChartSeries] = []
        for (k, item) in rawSeries.enumerated() {
            guard let o = item as? Args, let values = o["values"] as? [Any] else { throw Failure("series \(k + 1) is {name, values}") }
            guard values.count == categories.count else { throw Failure("series \(k + 1) has \(values.count) values for \(categories.count) categories") }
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
        if type.hasAxes {
            chart.categoryAxisTitle = try a.optionalString("xTitle")
            chart.valueAxisTitle = try a.optionalString("yTitle")
            chart.sizeNewAxisTitles()
        }
        let shape = deck.addChart(type)
        deck.setChart(shape, chart)
        if a["left"] != nil || a["top"] != nil || a["width"] != nil || a["height"] != nil { shape.frame = try frame(a, default: shape.frame); deck._changed() }
        return shapeJSON(shape)
    }

    func smartArt(_ a: Args) throws -> Reply {
        _ = try activate(a)
        let depth = deck.undoDepth
        defer { deck.coalesceUndo(since: depth) }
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
        let colors = try pick("colors", SmartArtCatalog.colors, \.id, \.name)
        let style = try pick("style", SmartArtCatalog.styles, \.id, \.name)
        guard let rawItems = a["items"] as? [Any], !rawItems.isEmpty else { throw Failure("items is a list of texts or {text, level}") }
        var items: [(text: [String], level: Int)] = []
        for (k, item) in rawItems.enumerated() {
            var text: String?, level = 0
            if let s = item as? String { text = s } else if let o = item as? Args {
                text = o["text"] as? String
                if let l = o["level"] {
                    guard let n = l as? Int, n >= 0 else { throw Failure("item \(k + 1): level is a whole number from 0") }
                    level = n
                }
            }
            guard let text else { throw Failure("item \(k + 1) is a text or {text, level}") }
            guard level <= (items.last?.level ?? -1) + 1 else { throw Failure("item \(k + 1) is level \(level), deeper than one under the item above") }
            items.append((text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), level))
        }
        guard let shape = deck.addSmartArt(layout) else { throw Failure("the SmartArt was not inserted") }
        if let colors { _ = deck.setSmartArtColors(colors) }
        if let style { _ = deck.setSmartArtStyle(style) }
        let filled = deck.editSmartArt(shape) { model in
            let have = model.outline.map(\.id)
            var lines: [SmartArtLine] = []
            for (k, item) in items.enumerated() {
                let id = k < have.count ? have[k] : model.addNode(item.text)
                model.setText(id, item.text)
                lines.append(SmartArtLine(id: id, depth: item.level, text: item.text))
            }
            model.apply(lines)
        }
        guard filled else { throw Failure("the SmartArt did not take its items") }
        if a["left"] != nil || a["top"] != nil || a["width"] != nil || a["height"] != nil { shape.frame = try frame(a, default: shape.frame); deck._changed() }
        return shapeJSON(shape)
    }

    func render(_ a: Args) throws -> Reply {
        let out = try a.string("out")
        let index = try slideIndex(a)
        let dir = try AgentWire.scratch("slides")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = dir + "/Deck.pptx"
        do {
            // The window opens on the first slide: stage a copy with the wanted one moved there.
            let staged = DeckController()
            let (state, theme, package) = try Pptx.read(try Pptx.write(deck))
            staged.load(state, theme: theme, package: package)
            if index != 0 { staged.moveSlide(index, to: 0) }
            try Pptx.write(staged).write(to: URL(fileURLWithPath: file))
        } catch { throw Failure("cannot stage the deck: \(error)") }
        let width = try a.optionalDouble("width") ?? 1280
        var spec: [String: Any] = ["app": "slides", "open": file, "crop": "background", "width": width + 600, "height": width * 0.5625 + 400]
        if let z = try a.optionalDouble("scale") { spec["scale"] = z }
        let png: Data
        do { png = try UIShot.shoot(spec) } catch let f as UIShot.Failure { throw Failure(f.message) }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { throw Failure("cannot write \(out): \(error)") }
        let px = ImageAttachment.headerPixelSize(png)
        return ["out": out, "width": px?.width ?? 0, "height": px?.height ?? 0]
    }

    static func help() -> String { AgentWire.help("Slides agent: one JSON request per line, {\"op\": ..., ...}.", ops) }
    static func opsJSON() -> String { AgentWire.opsJSON(ops) }
}
#endif
