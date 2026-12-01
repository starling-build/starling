// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The Draw tab: pen, highlighter and eraser on the slide in edit view. A stroke is a freeform shape on the slide (so it
// is drawn, moved, resized, selected and undone like any shape) that remembers the trace it came from; it is saved as
// InkML, the part PowerPoint writes for its own ink (`ppt/ink/inkN.xml` named by a `p:contentPart`), with the same
// freeform in the content part's fallback for a reader that does not know InkML.
import Flutter
import FlutterSwiftBridge
import OfficeText
import Foundation

/// What the pointer does on the slide while the Draw tab is up; nil is the ordinary pointer (select, move, type).
enum DrawTool: Equatable {
    case pen, highlighter, eraser
}

/// The trace a stroke shape came from, and the frame it had when it was drawn: the shape's frame since, if it was moved
/// or resized, maps the points to where they are now.
struct InkTrace: Equatable {
    var stroke: ShowInkStroke
    var origin: Rect
}

/// The colours the Draw tab offers: a pen takes one as it is, a highlighter as a half-seen-through version of it.
enum DrawPalette {
    static let colors: [(name: String, color: Color)] = [
        ("Black", Color(0xFF000000)), ("Red", Color(0xFFE81123)), ("Orange", Color(0xFFF7630C)), ("Yellow", Color(0xFFFFE600)),
        ("Green", Color(0xFF107C10)), ("Blue", Color(0xFF0063B1)), ("Purple", Color(0xFF8764B8)), ("White", Color(0xFFFFFFFF)),
    ]
    // Int64 throughout: on wasm Int is 32 bits, and an alpha of 0x80 or more does not fit it.
    static func highlighter(_ c: Color) -> Color { Color(Int64(0x80000000) | Int64(c.toARGB32() & 0xFFFFFF)) }
    static func opaque(_ c: Color) -> Color { Color(Int64(0xFF000000) | Int64(c.toARGB32() & 0xFFFFFF)) }
}

enum InkML {
    static let contentType = "application/inkml+xml"
    static let relationship = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXml"
    /// Centimetres in a point: InkML here is in cm, at a thousandth of a cm.
    static let cmPerPoint = 12700.0 / 360000.0

    /// `t`'s stroke with its points carried to where the shape is now, `frame`.
    static func mapped(_ t: InkTrace, to frame: Rect) -> ShowInkStroke {
        var s = t.stroke
        let o = t.origin
        guard o != frame else { return s }
        let sx = o.width > 0 ? frame.width / o.width : 1, sy = o.height > 0 ? frame.height / o.height : 1
        s.points = s.points.map { Offset(frame.left + ($0.dx - o.left) * sx, frame.top + ($0.dy - o.top) * sy) }
        return s
    }

    /// The InkML document of a box's strokes (points in points from the box's corner).
    static func document(_ strokes: [DocInkStroke], width: Double, height: Double) -> String {
        document(strokes.map { ShowInkStroke(points: $0.offsets, color: $0.color, width: $0.width, highlighter: $0.highlighter) },
                 bounds: Rect.fromLTWH(0, 0, width, height))
    }

    /// The InkML document of one stroke (points in slide points, written relative to `bounds`' corner).
    static func document(_ s: ShowInkStroke, bounds: Rect) -> String { document([s], bounds: bounds) }

    /// The InkML document of strokes: a brush and a trace each.
    static func document(_ strokes: [ShowInkStroke], bounds: Rect) -> String {
        func cm(_ v: Double) -> String { NumberFormat.fixed(v * cmPerPoint, decimals: 4) }   // not String(format:), which the web build cannot link
        var brushes = "", traces = ""
        for (i, s) in strokes.enumerated() {
            let hex = String(Int(s.color.toARGB32() & 0xFFFFFF) | 0x1000000, radix: 16).uppercased().dropFirst()
            let rows = s.points.map { p in
                "\(Int(((p.dx - bounds.left) * cmPerPoint * 1000).rounded())) \(Int(((p.dy - bounds.top) * cmPerPoint * 1000).rounded()))"
            }.joined(separator: ",")
            var brush = "<inkml:brushProperty name=\"width\" value=\"\(cm(s.width))\" units=\"cm\"/>"
                + "<inkml:brushProperty name=\"height\" value=\"\(cm(s.width))\" units=\"cm\"/>"
                + "<inkml:brushProperty name=\"color\" value=\"#\(hex)\"/>"
                + "<inkml:brushProperty name=\"tip\" value=\"\(s.highlighter ? "rectangle" : "ellipse")\"/>"
                + "<inkml:brushProperty name=\"ignorePressure\" value=\"1\"/>"
            if s.highlighter {
                brush += "<inkml:brushProperty name=\"transparency\" value=\"\(255 - Int((s.color.a * 255).rounded()))\"/>"
                    + "<inkml:brushProperty name=\"rasterOp\" value=\"maskPen\"/>"
            }
            brushes += "<inkml:brush xml:id=\"br\(i)\">\(brush)</inkml:brush>"
            traces += "<inkml:trace xml:id=\"tr\(i)\" contextRef=\"#ctx0\" brushRef=\"#br\(i)\">\(rows)</inkml:trace>"
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
            + "<inkml:ink xmlns:inkml=\"http://www.w3.org/2003/InkML\"><inkml:definitions>"
            + "<inkml:context xml:id=\"ctx0\"><inkml:inkSource xml:id=\"inkSrc0\"><inkml:traceFormat>"
            + "<inkml:channel name=\"X\" type=\"integer\" max=\"32767\" units=\"cm\"/><inkml:channel name=\"Y\" type=\"integer\" max=\"32767\" units=\"cm\"/>"
            + "</inkml:traceFormat><inkml:channelProperties>"
            + "<inkml:channelProperty channel=\"X\" name=\"resolution\" value=\"1000\" units=\"1/cm\"/>"
            + "<inkml:channelProperty channel=\"Y\" name=\"resolution\" value=\"1000\" units=\"1/cm\"/>"
            + "</inkml:channelProperties></inkml:inkSource></inkml:context>"
            + brushes + "</inkml:definitions>" + traces + "</inkml:ink>"
    }
}

extension DeckController {
    /// A stroke as a shape: a freeform with its outline the nib, carrying its trace for the file.
    func inkShape(_ stroke: ShowInkStroke, number: Int) -> SlideShape? {
        guard let (xml, frame, geometry) = stroke.freeformShape() else { return nil }
        var o = OpaqueObject(xml: xml, label: "Freeform", sourcePart: "")
        o.freeform = geometry
        o.ink = InkTrace(stroke: stroke, origin: frame)
        let shape = SlideShape(id: _id(), name: "\(stroke.highlighter ? "Highlighter" : "Ink") \(number)", kind: .opaque(o),
                               frame: frame, text: nil, textTheme: nil)
        shape.outline = stroke.color
        shape.outlineWidth = stroke.width
        shape.outlineCap = stroke.highlighter ? "sq" : "rnd"
        shape.outlineJoin = "round"
        return shape
    }

    /// Whether the shape is ink: a stroke drawn here, or the content part of one read from a file.
    static func isInk(_ shape: SlideShape) -> Bool {
        guard case .opaque(let o) = shape.kind else { return false }
        return o.ink != nil || o.label == "Ink"
    }

    /// The strokes an ink shape draws, as they lie on the slide now.
    static func strokes(of shape: SlideShape) -> [ShowInkStroke] {
        guard case .opaque(let o) = shape.kind else { return [] }
        if let t = o.ink { return [InkML.mapped(t, to: shape.frame)] }
        return o.rendering.compactMap { r -> ShowInkStroke? in
            guard case .opaque(let f) = r.kind, let g = f.freeform else { return nil }
            var pts: [Offset] = []
            for sub in g.subpaths {
                for c in sub.commands {
                    switch c {
                    case .move(let x, let y), .line(let x, let y):
                        pts.append(Offset(r.frame.left + x * r.frame.width, r.frame.top + y * r.frame.height))
                    default: break
                    }
                }
            }
            // A highlighter is the see-through one: that is how it is told from a pen once read from a file.
            let color = r.outline ?? Color(0xFF000000)
            return pts.isEmpty ? nil : ShowInkStroke(points: pts, color: color, width: max(0.5, r.outlineWidth), highlighter: color.a < 1)
        }
    }

    // MARK: The tools

    /// Picks a tool (nil: the ordinary pointer). Taking one clears the selection and any shape waiting to be drawn.
    func setDrawTool(_ tool: DrawTool?) {
        guard tool != drawTool else { return }
        if tool != nil { cancelInsert(); selectShapes([]) }
        drawTool = tool
        liveStroke = nil
        _erasing = false
        notifyListeners()
    }

    func setDrawColor(_ c: Color) { drawColor = DrawPalette.opaque(c); notifyListeners() }

    /// The nib's width, for the pen or the highlighter (whichever is in hand; the pen's if neither).
    var drawWeight: Double { drawTool == .highlighter ? highlighterWeight : penWeight }

    func setDrawWeight(_ w: Double) {
        let v = max(0.25, min(48, w))
        if drawTool == .highlighter { highlighterWeight = v } else { penWeight = v }
        notifyListeners()
    }

    func setDrawWithTouch(_ on: Bool) { drawWithTouch = on; notifyListeners() }

    /// A press at `p` (slide points): the eraser takes what is under it, the pen and highlighter start a stroke.
    func inkDown(_ p: Offset, radius: Double = 6) {
        guard let tool = drawTool else { return }
        if tool == .eraser { _erasing = true; _erasedInGesture = false; eraseInk(at: p, radius: radius); return }
        let hi = tool == .highlighter
        liveStroke = ShowInkStroke(points: [p], color: hi ? DrawPalette.highlighter(drawColor) : drawColor,
                                   width: hi ? highlighterWeight : penWeight, highlighter: hi)
        notifyListeners()
    }

    func inkMove(_ p: Offset, radius: Double = 6) {
        if drawTool == .eraser { if _erasing { eraseInk(at: p, radius: radius) }; return }
        guard var s = liveStroke, let end = s.points.last, (end - p).distance >= 0.5 else { return }
        s.points.append(p)
        liveStroke = s
        notifyListeners()
    }

    /// The finger or pen lifts: the stroke becomes a shape on the slide, one undo step.
    func inkUp() {
        _erasing = false
        guard let s = liveStroke else { return }
        liveStroke = nil
        let number = slides[current].shapes.filter { Self.isInk($0) }.count + 1
        guard let shape = inkShape(s, number: number) else { notifyListeners(); return }
        _checkpoint()
        slides[current].shapes.append(shape)
        _watch(shape)
        _changed()
    }

    /// A stroke given up (a second finger came down): nothing is left on the slide.
    func cancelInk() {
        guard liveStroke != nil else { return }
        liveStroke = nil
        notifyListeners()
    }

    /// Takes away every ink shape within `radius` of `p`; one undo step for a whole drag of the eraser.
    @discardableResult
    func eraseInk(at p: Offset, radius: Double) -> Bool {
        let hit = slides[current].shapes.filter { s in Self.isInk(s) && Self.strokes(of: s).contains { $0.touches(p, radius: radius) } }
        guard !hit.isEmpty else { return false }
        if !_erasedInGesture { _checkpoint(); _erasedInGesture = true }
        let ids = Set(hit.map(\.id))
        slides[current].shapes.removeAll { ids.contains($0.id) }
        _changed()
        return true
    }

    /// Takes all the ink off the current slide (one undo step); false when there was none.
    @discardableResult
    func clearInk() -> Bool {
        let ids = Set(slides[current].shapes.filter { Self.isInk($0) }.map(\.id))
        guard !ids.isEmpty else { return false }
        _checkpoint()
        slides[current].shapes.removeAll { ids.contains($0.id) }
        _changed()
        return true
    }

    var hasInkOnSlide: Bool { slides[current].shapes.contains { Self.isInk($0) } }
}
