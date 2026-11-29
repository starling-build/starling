// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1: Insert → Shapes and Text Box on a sheet. The new shape is written as Excel writes one
// (its colours by reference to the workbook theme: accent 1 filled, outlined darker; a text box white,
// outlined grey, its text dark), and drawn from that same XML, so the sheet shows what the file holds.

import Flutter
import FlutterSwiftBridge
import Foundation

extension WorkbookController {
    /// The anchor element Excel writes for a new shape (`textBox`: a text box) at `anchor`, its cNvPr `id`.
    static func newShapeXML(_ preset: String, textBox: Bool, id: Int, name: String, anchor: SheetAnchor) -> String {
        let line = SheetShape.lineGeometries.contains(preset)
        var sp = "<xdr:\(line ? "cxnSp macro=\"\"" : "sp macro=\"\" textlink=\"\"")>"
        if line {
            sp += "<xdr:nvCxnSpPr><xdr:cNvPr id=\"\(id)\" name=\"\(Xlsx._esc(name))\"/><xdr:cNvCxnSpPr/></xdr:nvCxnSpPr>"
        } else {
            sp += "<xdr:nvSpPr><xdr:cNvPr id=\"\(id)\" name=\"\(Xlsx._esc(name))\"/><xdr:cNvSpPr\(textBox ? " txBox=\"1\"" : "")/></xdr:nvSpPr>"
        }
        sp += "<xdr:spPr><a:prstGeom prst=\"\(Xlsx._esc(preset))\"><a:avLst/></a:prstGeom>"
        if textBox {
            sp += "<a:solidFill><a:schemeClr val=\"lt1\"/></a:solidFill>"
                + "<a:ln w=\"9525\" cmpd=\"sng\"><a:solidFill><a:schemeClr val=\"lt1\"><a:shade val=\"50000\"/></a:schemeClr></a:solidFill></a:ln>"
        } else if preset == "straightConnector1" {
            sp += "<a:ln><a:tailEnd type=\"triangle\"/></a:ln>"
        }
        sp += "</xdr:spPr>"
        if textBox {
            sp += "<xdr:style><a:lnRef idx=\"0\"><a:scrgbClr r=\"0\" g=\"0\" b=\"0\"/></a:lnRef><a:fillRef idx=\"0\"><a:scrgbClr r=\"0\" g=\"0\" b=\"0\"/></a:fillRef>"
                + "<a:effectRef idx=\"0\"><a:scrgbClr r=\"0\" g=\"0\" b=\"0\"/></a:effectRef><a:fontRef idx=\"minor\"><a:schemeClr val=\"dk1\"/></a:fontRef></xdr:style>"
        } else if line {
            sp += "<xdr:style><a:lnRef idx=\"1\"><a:schemeClr val=\"accent1\"/></a:lnRef><a:fillRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:fillRef>"
                + "<a:effectRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:effectRef><a:fontRef idx=\"minor\"><a:schemeClr val=\"tx1\"/></a:fontRef></xdr:style>"
        } else {
            sp += "<xdr:style><a:lnRef idx=\"2\"><a:schemeClr val=\"accent1\"><a:shade val=\"50000\"/></a:schemeClr></a:lnRef>"
                + "<a:fillRef idx=\"1\"><a:schemeClr val=\"accent1\"/></a:fillRef><a:effectRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:effectRef>"
                + "<a:fontRef idx=\"minor\"><a:schemeClr val=\"lt1\"/></a:fontRef></xdr:style>"
        }
        if !line {
            sp += "<xdr:txBody><a:bodyPr vertOverflow=\"clip\" horzOverflow=\"clip\"\(textBox ? " wrap=\"square\"" : "") rtlCol=\"0\" anchor=\"t\"/>"
                + "<a:lstStyle/><a:p>\(textBox ? "" : "<a:pPr algn=\"l\"/>")<a:endParaRPr lang=\"en-US\" sz=\"1100\"/></a:p></xdr:txBody>"
        }
        sp += "</xdr:\(line ? "cxnSp" : "sp")>"
        guard case .twoCell(let from, let to) = anchor else { return "" }
        func marker(_ tag: String, _ m: SheetMarker) -> String {
            "<xdr:\(tag)><xdr:col>\(m.col)</xdr:col><xdr:colOff>\(Int((m.colOff * SheetDrawingsXML.emuPerPt).rounded()))</xdr:colOff>"
                + "<xdr:row>\(m.row)</xdr:row><xdr:rowOff>\(Int((m.rowOff * SheetDrawingsXML.emuPerPt).rounded()))</xdr:rowOff></xdr:\(tag)>"
        }
        return "<xdr:twoCellAnchor>" + marker("from", from) + marker("to", to) + sp + "<xdr:clientData/></xdr:twoCellAnchor>"
    }

    /// The largest `cNvPr id` in a drawing's XML.
    static func _maxShapeId(_ xml: String) -> Int {
        var best = 0
        var from = xml.startIndex
        while let r = xml.findRange(of: "cNvPr id=\"", in: from ..< xml.endIndex) {
            from = r.upperBound
            best = max(best, Int(xml[from...].prefix { $0.isNumber }) ?? 0)
        }
        return best
    }

    /// The workbook theme's colours, for drawing a shape's theme references.
    var shapeColors: ColorContext {
        var theme = PptxTheme(nil)
        let names = ["lt1", "dk1", "lt2", "dk2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
        for (i, n) in names.enumerated() where book.themeColors.indices.contains(i) {
            theme.colors[n] = Color(0xFF00_0000 | Int64(book.themeColors[i]))
        }
        return ColorContext(theme: theme)
    }

    /// Insert → Shapes / Text Box: `preset` placed at a frame in points, selected (one undo step).
    @discardableResult
    func insertShape(_ preset: String, textBox: Bool = false, x: Double, y: Double, width: Double, height: Double) -> Bool {
        let ws = sheet
        let anchor = ws.anchor(x: max(0, x), y: max(0, y), width: max(0, width), height: max(0, height))
        let base = textBox ? "TextBox" : SheetShape.lineGeometries.contains(preset) ? "Straight Connector" : preset == "ellipse" ? "Oval" : preset == "rect" ? "Rectangle" : ShapeGallery.title(preset)
        // Excel names it by kind and the drawing's number on the sheet. The id is free in the part: past
        // every id the file's own drawings keep, and past the ones the writer numbers (index + 2).
        let n = ws.drawings.count + 1
        var id = ws.drawings.count + 2
        for d in ws.drawings { if let r = d.raw { id = max(id, Self._maxShapeId(r)) } }
        let raw = Self.newShapeXML(preset, textBox: textBox, id: id + 1, name: "\(base) \(n)", anchor: anchor)
        let wrapped = "<r xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">\(raw)</r>"
        guard !raw.isEmpty, let root = XNode.parse(Data(wrapped.utf8)),
              let sp = root.child("twoCellAnchor")?.children.first(where: { $0.name.hasSuffix("sp") || $0.name.hasSuffix("cxnSp") })
        else { return false }
        let shape = SheetShape.read(sp, colors: shapeColors)
        structural {
            ws.drawings.append(SheetDrawing(name: "\(base) \(n)", anchor: anchor, kind: .shape(shape), raw: raw, rawAnchor: anchor))
            ws.drawingsEdited = true
        }
        pendingShape = nil
        selectedDrawing = ws.drawings.count - 1
        _notify(selectionOnly: true)
        return true
    }
}
