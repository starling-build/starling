// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Ink in the slide show: what the pen and highlighter leave on a slide, and the freeform shapes it becomes when the
// presenter keeps it at the end of the show.
import Flutter
import FlutterSwiftBridge
import Foundation

/// What the pointer does in the show: the arrow clicks through, the laser points, the pen and highlighter draw, the
/// eraser takes strokes away.
enum ShowTool: Equatable {
    case arrow, laser, pen, highlighter, eraser

    var draws: Bool { self == .pen || self == .highlighter || self == .eraser }
}

/// One stroke drawn during the show, in slide points.
struct ShowInkStroke: Equatable {
    var points: [Offset]
    var color: Color
    /// The nib's width in points.
    var width: Double
    var highlighter: Bool

    static let penWidth = 2.5
    static let highlighterWidth = 14.0
    /// The colours the show offers for the pen; the highlighter is yellow, half seen through.
    static let penColors: [(name: String, color: Color)] = [
        ("Red", Color(0xFFE81123)), ("Blue", Color(0xFF0063B1)), ("Green", Color(0xFF107C10)), ("Black", Color(0xFF000000)),
    ]
    static let highlighterColor = Color(0x80FFE600)

    /// Whether `p` (slide points) lies within `radius` of the stroke's line.
    func touches(_ p: Offset, radius: Double) -> Bool {
        let r = radius + width / 2
        guard let first = points.first else { return false }
        if points.count == 1 { return (first - p).distance <= r }
        for i in 1 ..< points.count {
            let a = points[i - 1], b = points[i]
            let ab = b - a, len2 = ab.dx * ab.dx + ab.dy * ab.dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2))
            if (Offset(a.dx + ab.dx * t, a.dy + ab.dy * t) - p).distance <= r { return true }
        }
        return false
    }

    /// Draws the stroke on a canvas whose origin is the slide's top left, `k` pixels to a point.
    func paint(_ canvas: any Canvas, scale k: Double) {
        guard let first = points.first else { return }
        let p = Paint()
        p.color = color
        p.style = .stroke
        p.strokeWidth = width * k
        p.strokeCap = highlighter ? .square : .round
        p.strokeJoin = .round
        let path = Path()
        path.moveTo(first.dx * k, first.dy * k)
        // A dot is a line of no length: a round cap draws it.
        if points.count == 1 { path.lineTo(first.dx * k + 0.01, first.dy * k) }
        for q in points.dropFirst() { path.lineTo(q.dx * k, q.dy * k) }
        canvas.drawPath(path, p)
    }

    /// The stroke as a freeform `p:sp` (no fill, its line the nib), with its frame in slide points and the outline as
    /// drawn: the shape it becomes when the ink is kept.
    func freeformShape() -> (xml: String, frame: Rect, geometry: FreeformGeometry)? {
        guard !points.isEmpty else { return nil }
        let emu = Pptx.emu
        let xs = points.map(\.dx), ys = points.map(\.dy)
        let left = xs.min()!, top = ys.min()!
        // A dot or a straight stroke still has a frame: a point of room each way.
        let w = max(1, xs.max()! - left), h = max(1, ys.max()! - top)
        let cx = Int((w * emu).rounded()), cy = Int((h * emu).rounded())
        var path = ""
        for (i, q) in points.enumerated() {
            let x = Int(((q.dx - left) * emu).rounded()), y = Int(((q.dy - top) * emu).rounded())
            path += i == 0 ? "<a:moveTo><a:pt x=\"\(x)\" y=\"\(y)\"/></a:moveTo>" : "<a:lnTo><a:pt x=\"\(x)\" y=\"\(y)\"/></a:lnTo>"
        }
        if points.count == 1 { path += "<a:lnTo><a:pt x=\"1\" y=\"0\"/></a:lnTo>" }
        let geom = "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/>"
            + "<a:pathLst><a:path w=\"\(cx)\" h=\"\(cy)\" fill=\"none\">\(path)</a:path></a:pathLst></a:custGeom>"
        let argb = color.toARGB32()
        let hex = String(Int(argb & 0xFFFFFF) | 0x1000000, radix: 16).uppercased().dropFirst()
        let alpha = color.a < 1 ? "<a:alpha val=\"\(Int((color.a * 100000).rounded()))\"/>" : ""
        let line = "<a:ln w=\"\(Int((width * emu).rounded()))\" cap=\"\(highlighter ? "sq" : "rnd")\">"
            + "<a:solidFill><a:srgbClr val=\"\(hex)\">\(alpha)</a:srgbClr></a:solidFill><a:round/></a:ln>"
        let xml = "<p:sp xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
            + " xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""
            + " xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">"
            + "<p:nvSpPr><p:cNvPr id=\"0\" name=\"\(highlighter ? "Highlighter" : "Ink")\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>"
            + "<p:spPr><a:xfrm><a:off x=\"\(Int((left * emu).rounded()))\" y=\"\(Int((top * emu).rounded()))\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm>"
            + geom + "<a:noFill/>" + line + "</p:spPr></p:sp>"
        guard let node = XNode.parse(Data(xml.utf8)), let g = node.descendant("a:custGeom"),
              let geometry = FreeformGeometry.parse(g, width: Double(cx), height: Double(cy)) else { return nil }
        return (xml, Rect.fromLTWH(left, top, w, h), geometry)
    }
}

extension DeckController {
    /// The show's ink kept on its slides (keyed by index in `slides`), each stroke a freeform shape on top: one undo step.
    /// Returns the shapes added.
    @discardableResult
    func keepInk(_ ink: [Int: [ShowInkStroke]]) -> [SlideShape] {
        let strokes = ink.keys.sorted().flatMap { i in (ink[i] ?? []).map { (i, $0) } }.filter { slides.indices.contains($0.0) }
        guard !strokes.isEmpty else { return [] }
        _checkpoint()
        var added: [SlideShape] = []
        for (i, stroke) in strokes {
            guard let (xml, frame, geometry) = stroke.freeformShape() else { continue }
            var o = OpaqueObject(xml: xml, label: "Freeform", sourcePart: "")
            o.freeform = geometry
            let shape = SlideShape(id: _id(), name: "\(stroke.highlighter ? "Highlighter" : "Ink") \(added.count + 1)", kind: .opaque(o),
                                   frame: frame, text: nil, textTheme: nil)
            shape.outline = stroke.color
            shape.outlineWidth = stroke.width
            shape.outlineCap = stroke.highlighter ? "sq" : "rnd"
            shape.outlineJoin = "round"
            slides[i].shapes.append(shape)
            _watch(shape)
            added.append(shape)
        }
        _changed()
        return added
    }
}
