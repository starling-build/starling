// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1: Shape Format > Shape Fill and Shape Outline for a shape on the sheet. The colour is written into the
// shape's own `xdr:spPr` (a theme pick as `a:schemeClr` with lumMod / lumOff, so a theme change recolours it, as
// Excel writes it); the rest of the shape's XML is kept as the file had it.
//
// Shared code (also built for the web).

import Flutter
import FlutterSwiftBridge
import Foundation
import OfficeText

extension WorkbookController {
    static let _paintNames: Set<String> = ["a:noFill", "a:solidFill", "a:gradFill", "a:pattFill", "a:blipFill", "a:grpFill"]

    /// The element of `raw` with local name `local` (`<x:local …>…</x:local>`, any prefix), the first one; nil when absent
    /// or empty (`<x:local/>`).
    static func _elementRange(_ raw: String, _ local: String) -> Range<String.Index>? {
        var from = raw.startIndex
        while let hit = raw.findRange(of: ":\(local)", in: from ..< raw.endIndex) {
            from = hit.upperBound
            guard hit.upperBound < raw.endIndex, raw[hit.upperBound] == ">" || raw[hit.upperBound] == " ",
                  let lt = raw[..<hit.lowerBound].lastIndex(of: "<"), raw[raw.index(after: lt)] != "/" else { continue }
            let prefix = raw[raw.index(after: lt) ..< hit.lowerBound]
            guard let close = raw.findRange(of: "</\(prefix):\(local)>", in: hit.upperBound ..< raw.endIndex) else { return nil }
            return lt ..< close.upperBound
        }
        return nil
    }

    /// A paint element: none, or a solid colour (a theme slot with its tint or shade, else the RGB of `color`).
    static func _paint(_ color: Color?, theme: (slot: Int, lumMod: Int, lumOff: Int)?) -> XNode {
        guard let color else { return XNode(name: "a:noFill", attrs: [:]) }
        let fill = XNode(name: "a:solidFill", attrs: [:])
        let names = ["bg1", "tx1", "bg2", "tx2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6"]
        if let t = theme, names.indices.contains(t.slot) {
            let c = XNode(name: "a:schemeClr", attrs: ["val": names[t.slot]])
            if t.lumMod < 100 { c.children.append(XNode(name: "a:lumMod", attrs: ["val": String(t.lumMod * 1000)])) }
            if t.lumOff > 0 { c.children.append(XNode(name: "a:lumOff", attrs: ["val": String(t.lumOff * 1000)])) }
            fill.children = [c]
        } else {
            let hex = String(color.value & 0xFF_FFFF, radix: 16, uppercase: true)
            fill.children = [XNode(name: "a:srgbClr", attrs: ["val": String(repeating: "0", count: max(0, 6 - hex.count)) + hex])]
        }
        return fill
    }

    /// Whether drawing `index` is a single shape whose fill and outline can be set (a line has only its outline).
    func shapeFormattable(_ index: Int) -> Bool {
        let ws = sheet
        guard ws.drawings.indices.contains(index), case .shape(let s) = ws.drawings[index].kind, !s.isGroup,
              let raw = ws.drawings[index].raw else { return false }
        return Self._elementRange(raw, "spPr") != nil
    }

    /// Whether the selected drawing is a shape the Shape Format tab works on.
    var shapeFormatSelected: Bool { selectedDrawing.map(shapeFormattable) ?? false }

    /// Shape Fill (`line` false) or Shape Outline (`line` true) of drawing `index`: `color` nil is No Fill / No Outline.
    /// One undo step; false when it is not a single shape, a line given a fill, or nothing changed.
    @discardableResult
    func setShapePaint(_ index: Int, line: Bool, _ color: Color?, theme: (slot: Int, lumMod: Int, lumOff: Int)? = nil) -> Bool {
        guard shapeFormattable(index), case .shape(let s) = sheet.drawings[index].kind,
              line || !SheetShape.lineGeometries.contains(s.geometry),
              let raw = sheet.drawings[index].raw, let range = Self._elementRange(raw, "spPr") else { return false }
        let wrapped = "<r xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">\(raw[range])</r>"
        guard let spPr = XNode.parse(Data(wrapped.utf8))?.children.first else { return false }
        let paint = Self._paint(color, theme: theme)
        if line {
            // The outline's paint is the first thing in `a:ln`, before its dash, join and arrow ends.
            let ln: XNode
            if let have = spPr.children.first(where: { $0.name == "a:ln" }) {
                ln = have
            } else {
                ln = XNode(name: "a:ln", attrs: [:])
                // (`a:ln` comes after the fill, before the effects, 3-D and extensions.)
                let at = spPr.children.firstIndex { ["a:effectLst", "a:effectDag", "a:scene3d", "a:sp3d", "a:extLst"].contains($0.name) }
                    ?? spPr.children.count
                spPr.children.insert(ln, at: at)
            }
            ln.children.removeAll { Self._paintNames.contains($0.name) }
            ln.children.insert(paint, at: 0)
        } else {
            // The fill stands after the geometry (in place of the one it had).
            if let k = spPr.children.firstIndex(where: { Self._paintNames.contains($0.name) }) {
                spPr.children[k] = paint
            } else {
                let at = (spPr.children.lastIndex { ["a:xfrm", "a:custGeom", "a:prstGeom"].contains($0.name) }).map { $0 + 1 } ?? 0
                spPr.children.insert(paint, at: at)
            }
        }
        var next = raw
        next.replaceSubrange(range, with: PptxXML.serialize(spPr))
        guard next != raw else { return false }
        return _setShapeRaw(index, next)
    }
}
