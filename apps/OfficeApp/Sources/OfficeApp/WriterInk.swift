// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Ink in Writer: the Draw tab's strokes, saved the way Word stores its own. A stroke is a floating drawing
// (`wp:anchor`) whose content is an InkML part (`word/ink/inkN.xml`, named by a `w14:contentPart` inside a graphic whose
// uri is the Word 2010 ink one), wrapped in `mc:AlternateContent` with a VML drawing of the same stroke for a reader that
// does not know ink. The reader turns such a part back into strokes, so ink from a file draws, erases and saves again.
import Flutter
import FlutterSwiftBridge
import OfficeText
import Foundation

enum WriterInk {
    static let graphicURI = "http://schemas.microsoft.com/office/word/2010/wordprocessingInk"
    private static let cmToPoints = 72.0 / 2.54

    static func has(_ image: ImageAttachment) -> Bool { image.ink != nil }

    // MARK: Making a stroke

    /// The object for one stroke: `stroke`'s points are in points from the box's corner; the box stands `x`, `y` from the
    /// page's corner and is `width` × `height`. Its InkML is made when the document is saved (`inkPart`).
    static func make(_ stroke: DocInkStroke, x: Double, y: Double, width: Double, height: Double, number: Int) -> ImageAttachment? {
        let cx = Int((width * 12700).rounded()), cy = Int((height * 12700).rounded())
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" "
            + "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" "
            + "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" "
            + "xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\" "
            + "xmlns:a14=\"http://schemas.microsoft.com/office/drawing/2010/main\""
        let xml = "<w:drawing \(ns)><wp:anchor distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\" simplePos=\"0\" relativeHeight=\"251659264\" "
            + "behindDoc=\"0\" locked=\"0\" layoutInCell=\"0\" allowOverlap=\"1\"><wp:simplePos x=\"0\" y=\"0\"/>"
            + "<wp:positionH relativeFrom=\"page\"><wp:posOffset>\(Int((x * 12700).rounded()))</wp:posOffset></wp:positionH>"
            + "<wp:positionV relativeFrom=\"page\"><wp:posOffset>\(Int((y * 12700).rounded()))</wp:posOffset></wp:positionV>"
            + "<wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:effectExtent l=\"0\" t=\"0\" r=\"0\" b=\"0\"/><wp:wrapNone/>"
            + "<wp:docPr id=\"\(number)\" name=\"Ink \(number)\"/><wp:cNvGraphicFramePr/>"
            + "<a:graphic><a:graphicData uri=\"\(graphicURI)\"><w14:contentPart bwMode=\"auto\" r:id=\"\(newPartRelID)\">"
            + "<w14:nvContentPartPr><w14:cNvPr id=\"0\" name=\"Ink \(number)\"/><w14:cNvContentPartPr><a14:cpLocks noRot=\"1\" noChangeAspect=\"1\"/></w14:cNvContentPartPr></w14:nvContentPartPr>"
            + "<w14:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></w14:xfrm></w14:contentPart></a:graphicData></a:graphic></wp:anchor></w:drawing>"
        var image = ImageAttachment(data: Data(), width: width, height: height, name: "w:drawing")
        image.sourceXML = xml
        image.sourceWidth = width
        image.sourceHeight = height
        image.ink = [stroke]
        guard let float = RichDocumentController.floatReader?(xml) else { return nil }
        image.float = float
        image.altText = "Ink \(number)"
        image.sourceAltText = image.altText
        return image
    }

    /// The relationship id a new stroke's markup names until the save gives its part a place.
    static let newPartRelID = "rIdInkNew"

    // MARK: Saving

    /// The InkML document of an object's strokes (points in points from the object's corner).
    static func inkML(_ image: ImageAttachment) -> String {
        InkML.document((image.ink ?? []).map { ShowInkStroke(points: points($0), color: $0.color, width: $0.width, highlighter: $0.highlighter) },
                       bounds: Rect.fromLTWH(0, 0, image.width, image.height))
    }

    private static func points(_ s: DocInkStroke) -> [Offset] {
        stride(from: 0, to: s.points.count - 1, by: 2).map { Offset(s.points[$0], s.points[$0 + 1]) }
    }

    /// The `mc:Fallback` of an ink drawing: each stroke as a VML shape on the same box, for a reader that knows no ink.
    static func fallbackXML(_ image: ImageAttachment) -> String {
        guard let strokes = image.ink, let float = image.float else { return "" }
        func rel(_ from: String, vertical: Bool) -> String {
            switch from {
            case "page": return "page"
            case "margin": return "margin"
            default: return vertical ? "text" : "text"
            }
        }
        var out = ""
        for (n, s) in strokes.enumerated() {
            let p = points(s)
            guard let first = p.first else { continue }
            func c(_ v: Double) -> Int { Int((v * 20).rounded()) }
            var path = "m\(c(first.dx)),\(c(first.dy))l"
            path += (p.count == 1 ? [first, first] : Array(p.dropFirst())).map { "\(c($0.dx)),\(c($0.dy))" }.joined(separator: ",")
            let hex = String(Int(s.color.toARGB32() & 0xFFFFFF) | 0x1000000, radix: 16).uppercased().dropFirst()
            out += "<w:pict><v:shape id=\"Ink\(n + 1)_\(abs(image.id.hashValue % 100000))\" o:spid=\"_x0000_s\(1030 + n)\" "
                + "style=\"position:absolute;margin-left:\(fmt(float.x))pt;margin-top:\(fmt(float.y))pt;width:\(fmt(image.width))pt;height:\(fmt(image.height))pt;"
                + "z-index:251659264;mso-position-horizontal-relative:\(rel(float.horizontalFrom, vertical: false));mso-position-vertical-relative:\(rel(float.verticalFrom, vertical: true))\" "
                + "coordsize=\"\(c(image.width)),\(c(image.height))\" path=\"\(path)e\" filled=\"f\" strokecolor=\"#\(hex)\" strokeweight=\"\(fmt(s.width))pt\">"
                + "<v:stroke endcap=\"\(s.highlighter ? "flat" : "round")\" joinstyle=\"round\"\(s.highlighter ? " opacity=\"\(fmt(s.color.a))\"" : "")/></v:shape></w:pict>"
        }
        return out
    }

    // NumberFormat.fixed, not String(format:), which the web build cannot link.
    private static func fmt(_ v: Double) -> String { NumberFormat.fixed(v, decimals: 2) }

    // MARK: Reading

    /// The strokes of an ink drawing (`w:drawing` over a `w14:contentPart` or `wpi:contentPart`), from its InkML part;
    /// nil where `node` is no ink or its part is missing. The ink is set in the object's box as Word sets it: centred.
    static func read(_ node: XNode, rels: [KeptRel], part: (String) -> Data?, width: Double, height: Double) -> [DocInkStroke]? {
        guard let data = node.descendant("a:graphicData"), data["uri"] == graphicURI,
              let content = data.children.first(where: { $0.name.hasSuffix(":contentPart") }),
              let rid = content["r:id"], let rel = rels.first(where: { $0.id == rid && !$0.external }),
              let bytes = part(DocxFormat._resolvePath("word", rel.target)), let root = XNode.parse(bytes) else { return nil }
        let traces = InkStrokes.traces(root)
        guard let minX = traces.flatMap({ $0.points.map(\.x) }).min(), let maxX = traces.flatMap({ $0.points.map(\.x) }).max(),
              let minY = traces.flatMap({ $0.points.map(\.y) }).min(), let maxY = traces.flatMap({ $0.points.map(\.y) }).max() else { return [] }
        let dx = max(0, (width - (maxX - minX) * cmToPoints) / 2), dy = max(0, (height - (maxY - minY) * cmToPoints) / 2)
        return traces.map { t in
            var pts: [Double] = []
            for p in t.points { pts.append((p.x - minX) * cmToPoints + dx); pts.append((p.y - minY) * cmToPoints + dy) }
            let rgb = Int64(t.color.prefix(6), radix: 16) ?? 0
            let nib = (t.highlighter ? t.heightCm : t.widthCm) * cmToPoints
            return DocInkStroke(points: pts, color: Color((t.highlighter ? Int64(0x80000000) : Int64(0xFF000000)) | rgb), width: max(0.25, nib), highlighter: t.highlighter)
        }
    }

    // MARK: Drawing

    /// The strokes in `rect` (pixels), scaled with the object if it was resized.
    static func paint(_ image: ImageAttachment, _ canvas: any Canvas, _ rect: Rect, _ pxPerPt: Double) -> Bool {
        guard let strokes = image.ink else { return false }
        let sx = image.width > 0 ? rect.width / (image.width * pxPerPt) : 1
        let sy = image.height > 0 ? rect.height / (image.height * pxPerPt) : 1
        for s in strokes {
            let p = points(s)
            guard let first = p.first else { continue }
            let paint = Paint()
            paint.style = .stroke
            paint.strokeWidth = max(1, s.width * pxPerPt)
            paint.strokeCap = s.highlighter ? .square : .round
            paint.strokeJoin = .round
            paint.isAntiAlias = true
            paint.color = s.color
            let path = Path()
            func at(_ o: Offset) -> Offset { Offset(rect.left + o.dx * pxPerPt * sx, rect.top + o.dy * pxPerPt * sy) }
            path.moveTo(at(first).dx, at(first).dy)
            if p.count == 1 { path.lineTo(at(first).dx + 0.01, at(first).dy) }
            for o in p.dropFirst() { path.lineTo(at(o).dx, at(o).dy) }
            canvas.drawPath(path, paint)
        }
        return true
    }
}
