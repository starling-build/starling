// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp
import Flutter
import OfficeText
import FlutterSwiftBridge

final class SheetsShapeTests: XCTestCase {
    private let ns = "xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\""

    func testRotationGradientAndArrows() throws {
        let xml = """
        <xdr:sp \(ns)><xdr:nvSpPr><xdr:cNvPr id="2" name="Arrow 1"/><xdr:cNvSpPr/></xdr:nvSpPr><xdr:spPr>
        <a:xfrm rot="2700000" flipH="1"><a:off x="0" y="0"/><a:ext cx="914400" cy="914400"/></a:xfrm>
        <a:prstGeom prst="hexagon"><a:avLst/></a:prstGeom>
        <a:gradFill><a:gsLst><a:gs pos="100000"><a:srgbClr val="0000FF"/></a:gs><a:gs pos="0"><a:srgbClr val="FF0000"/></a:gs></a:gsLst><a:lin ang="0"/></a:gradFill>
        <a:ln w="25400"><a:solidFill><a:srgbClr val="00FF00"/></a:solidFill><a:headEnd type="none"/><a:tailEnd type="triangle"/></a:ln>
        </xdr:spPr></xdr:sp>
        """
        let node = try XCTUnwrap(XNode.parse(Data(xml.utf8)))
        let s = SheetShape.read(node, colors: ColorContext(theme: PptxTheme(nil)))
        XCTAssertEqual(s.geometry, "hexagon")
        XCTAssertEqual(s.rotation, 45)
        XCTAssertTrue(s.flipH)
        XCTAssertEqual(s.fill, Color(0xFFFF0000))                 // the first stop, sorted by position
        XCTAssertEqual(s.gradient?.stops.map(\.position), [0, 1])
        XCTAssertEqual(s.gradient?.angle, 0)
        XCTAssertEqual(s.lineWidth, 2)
        XCTAssertFalse(s.headArrow)
        XCTAssertTrue(s.tailArrow)
    }

    /// A shape the file placed by one corner and a size, or by a fixed position, then moved: it is saved
    /// corner to corner where it now is, never dropped.
    func testAMovedOneCellOrFixedShapeIsKept() throws {
        let sp = "<xdr:sp macro=\"\" textlink=\"\"><xdr:nvSpPr><xdr:cNvPr id=\"2\" name=\"Oval 1\"/><xdr:cNvSpPr/></xdr:nvSpPr>"
            + "<xdr:spPr><a:prstGeom prst=\"ellipse\"><a:avLst/></a:prstGeom></xdr:spPr></xdr:sp><xdr:clientData/>"
        let raws = [
            "<xdr:oneCellAnchor><xdr:from><xdr:col>1</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>1</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>"
                + "<xdr:ext cx=\"914400\" cy=\"914400\"/>\(sp)</xdr:oneCellAnchor>",
            "<xdr:absoluteAnchor><xdr:pos x=\"0\" y=\"0\"/><xdr:ext cx=\"914400\" cy=\"914400\"/>\(sp)</xdr:absoluteAnchor>",
        ]
        let anchors: [SheetAnchor] = [.oneCell(from: SheetMarker(col: 1, colOff: 0, row: 1, rowOff: 0), width: 72, height: 72),
                                      .absolute(x: 0, y: 0, width: 72, height: 72)]
        for (raw, anchor) in zip(raws, anchors) {
            let c = WorkbookController()
            c.load(Workbook(sheets: [Worksheet(name: "S")]))
            let shape = SheetShape(geometry: "ellipse", fill: nil, line: nil, lineWidth: 1)
            c.sheet.drawings.append(SheetDrawing(name: "Oval 1", anchor: anchor, kind: .shape(shape), raw: raw, rawAnchor: anchor))
            c.setDrawingFrame(0, x: 200, y: 100, width: 72, height: 72)
            let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
            XCTAssertEqual(back.sheet.drawings.count, 1, raw)
            guard let d = back.sheet.drawings.first, case .shape(let s) = d.kind else { XCTFail("no shape"); continue }
            XCTAssertEqual(s.geometry, "ellipse")
            let f = back.sheet.frame(d.anchor)
            XCTAssertEqual(f.x, 200, accuracy: 1); XCTAssertEqual(f.y, 100, accuracy: 1)
            XCTAssertEqual(f.width, 72, accuracy: 1)
        }
    }

    /// Insert → Shapes and Text Box: the shape lands where it was drawn, selected, in the theme's colours,
    /// one undo step, and is saved as a shape the next read finds again.
    func testInsertShapeAndTextBox() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.pendingShape = ("ellipse", false)
        XCTAssertTrue(c.insertShape("ellipse", x: 100, y: 50, width: 80, height: 40))
        XCTAssertNil(c.pendingShape)
        XCTAssertTrue(c.insertShape("rect", textBox: true, x: 300, y: 50, width: 144, height: 36))
        XCTAssertTrue(c.insertShape("straightConnector1", x: 10, y: 200, width: 100, height: 0))
        XCTAssertEqual(c.sheet.drawings.count, 3)
        XCTAssertEqual(c.selectedDrawing, 2)
        guard case .shape(let oval) = c.sheet.drawings[0].kind, case .shape(let box) = c.sheet.drawings[1].kind else { return XCTFail("not shapes") }
        XCTAssertEqual(oval.geometry, "ellipse")
        XCTAssertNotNil(oval.fill)                       // accent 1
        XCTAssertEqual(box.fill, Color(0xFFFFFFFF))      // a text box: white
        let f = c.sheet.frame(c.sheet.drawings[0].anchor)
        XCTAssertEqual(f.x, 100, accuracy: 0.5); XCTAssertEqual(f.y, 50, accuracy: 0.5)
        XCTAssertEqual(f.width, 80, accuracy: 0.5); XCTAssertEqual(f.height, 40, accuracy: 0.5)
        // Ids unique in the part.
        let ids = c.sheet.drawings.compactMap { $0.raw.map(WorkbookController._maxShapeId) }
        XCTAssertEqual(Set(ids).count, 3)

        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        XCTAssertEqual(back.sheet.drawings.map { d -> String in
            if case .shape(let s) = d.kind { return s.geometry }; return "?" }, ["ellipse", "rect", "straightConnector1"])
        XCTAssertEqual(back.sheet.drawings.map(\.name), ["Oval 1", "TextBox 2", "Straight Connector 3"])
        let g = back.sheet.frame(back.sheet.drawings[0].anchor)
        XCTAssertEqual(g.x, 100, accuracy: 0.5); XCTAssertEqual(g.width, 80, accuracy: 0.5)

        c.undo()
        XCTAssertEqual(c.sheet.drawings.count, 2)
    }

    func testTypingInANewTextBoxSavesTheText() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        XCTAssertTrue(c.insertShape("rect", textBox: true, x: 100, y: 50, width: 144, height: 36))
        let old = try XCTUnwrap(c.shapeText(0))
        XCTAssertEqual(old.paragraphs.map(\.text), [""])
        var bold = CharStyle.plain; bold.bold = true
        let new = RichDocument(paragraphs: [
            RichParagraph(text: "Total sales", runs: [Run(length: 6, style: .plain), Run(length: 5, style: bold)], style: .body),
            RichParagraph(text: "Q4", runs: [Run(length: 2, style: .plain)], style: .body),
        ])
        XCTAssertTrue(c.setShapeText(0, old: old, new: new))
        guard case .shape(let box) = c.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        XCTAssertEqual(box.paragraphs.map { $0.runs.map(\.text).joined() }, ["Total sales", "Q4"])
        XCTAssertEqual(box.paragraphs[0].runs.map(\.bold), [false, true])
        // The text box keeps its theme colours: nothing in the file names a colour of its own.
        let raw = try XCTUnwrap(c.sheet.drawings[0].raw)
        XCTAssertFalse(raw.containsSubstring("srgbClr"))
        XCTAssertTrue(raw.containsSubstring("schemeClr val=\"lt1\""))

        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        XCTAssertEqual(back.shapeText(0)?.paragraphs.map(\.text), ["Total sales", "Q4"])
        c.undo()
        XCTAssertEqual(c.shapeText(0)?.paragraphs.map(\.text), [""])
    }

    func testEditingShapeTextKeepsTheRunsLook() throws {
        let xml = """
        <xdr:twoCellAnchor \(ns)><xdr:from><xdr:col>1</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>1</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>
        <xdr:to><xdr:col>4</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>5</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to>
        <xdr:sp macro="" textlink=""><xdr:nvSpPr><xdr:cNvPr id="2" name="Rectangle 1"/><xdr:cNvSpPr/></xdr:nvSpPr>
        <xdr:spPr><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr>
        <xdr:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr algn="ctr"/><a:r><a:rPr lang="en-US" sz="1400" b="1"><a:solidFill><a:schemeClr val="accent2"/></a:solidFill></a:rPr><a:t>Hello</a:t></a:r></a:p></xdr:txBody>
        </xdr:sp><xdr:clientData/></xdr:twoCellAnchor>
        """
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        let anchor = c.sheet.anchor(x: 50, y: 20, width: 150, height: 60)
        let root = try XCTUnwrap(XNode.parse(Data(xml.utf8)))
        let sp = try XCTUnwrap(root.children.first { $0.name == "xdr:sp" })
        c.sheet.drawings.append(SheetDrawing(name: "Rectangle 1", anchor: anchor, kind: .shape(SheetShape.read(sp, colors: c.shapeColors)), raw: xml, rawAnchor: anchor))
        let old = try XCTUnwrap(c.shapeText(0))
        XCTAssertEqual(old.paragraphs[0].text, "Hello")
        XCTAssertEqual(old.paragraphs[0].style.alignment, .center)
        XCTAssertEqual(old.paragraphs[0].runs.first?.style.bold, true)
        var new = old
        new.paragraphs[0] = RichParagraph(text: "Hello world", runs: [Run(length: 11, style: old.paragraphs[0].runs[0].style)], style: old.paragraphs[0].style)
        XCTAssertTrue(c.setShapeText(0, old: old, new: new))
        let raw = try XCTUnwrap(c.sheet.drawings[0].raw)
        XCTAssertTrue(raw.containsSubstring("<a:t>Hello world</a:t>"))
        XCTAssertTrue(raw.containsSubstring("schemeClr val=\"accent2\""))  // the run's theme colour kept
        XCTAssertTrue(raw.containsSubstring("algn=\"ctr\""))
    }

    func testGroupPlacesChildrenByItsChildSpace() throws {
        // A group 2in by 1in whose child space runs 1000…3000 by 500…1500:
        // a child at (1000,500) 1000×500 fills the group's left half.
        let xml = """
        <xdr:grpSp \(ns)><xdr:nvGrpSpPr><xdr:cNvPr id="5" name="Group 4"/><xdr:cNvGrpSpPr/></xdr:nvGrpSpPr>
        <xdr:grpSpPr><a:xfrm rot="5400000"><a:off x="0" y="0"/><a:ext cx="1828800" cy="914400"/><a:chOff x="1000" y="500"/><a:chExt cx="2000" cy="1000"/></a:xfrm></xdr:grpSpPr>
        <xdr:sp><xdr:nvSpPr><xdr:cNvPr id="6" name="Rectangle 5"/><xdr:cNvSpPr/></xdr:nvSpPr><xdr:spPr>
        <a:xfrm><a:off x="1000" y="500"/><a:ext cx="1000" cy="500"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
        <a:solidFill><a:srgbClr val="112233"/></a:solidFill></xdr:spPr></xdr:sp>
        <xdr:grpSp><xdr:nvGrpSpPr><xdr:cNvPr id="7" name="Group 6"/><xdr:cNvGrpSpPr/></xdr:nvGrpSpPr>
        <xdr:grpSpPr><a:xfrm><a:off x="2000" y="1000"/><a:ext cx="1000" cy="500"/><a:chOff x="0" y="0"/><a:chExt cx="10" cy="10"/></a:xfrm></xdr:grpSpPr>
        <xdr:cxnSp><xdr:nvCxnSpPr><xdr:cNvPr id="8" name="Connector 7"/><xdr:cNvCxnSpPr/></xdr:nvCxnSpPr><xdr:spPr>
        <a:xfrm><a:off x="5" y="0"/><a:ext cx="5" cy="10"/></a:xfrm><a:prstGeom prst="straightConnector1"><a:avLst/></a:prstGeom></xdr:spPr></xdr:cxnSp>
        </xdr:grpSp>
        <xdr:pic><xdr:nvPicPr><xdr:cNvPr id="9" name="Picture 8"/><xdr:cNvPicPr/></xdr:nvPicPr><xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1" cy="1"/></a:xfrm></xdr:spPr></xdr:pic>
        </xdr:grpSp>
        """
        let node = try XCTUnwrap(XNode.parse(Data(xml.utf8)))
        let g = SheetShape.readGroup(node, colors: ColorContext(theme: PptxTheme(nil)))
        XCTAssertTrue(g.isGroup)
        XCTAssertEqual(g.rotation, 90)
        XCTAssertEqual(g.children.count, 2)   // the picture is not drawn
        XCTAssertEqual(g.children[0].frame, Rect.fromLTWH(0, 0, 0.5, 0.5))
        XCTAssertEqual(g.children[0].shape.fill, Color(0xFF112233))
        XCTAssertEqual(g.children[1].frame, Rect.fromLTWH(0.5, 0.5, 0.5, 0.5))
        XCTAssertTrue(g.children[1].shape.isGroup)
        XCTAssertEqual(g.children[1].shape.children.first?.frame, Rect.fromLTWH(0.5, 0, 0.5, 1))
        XCTAssertEqual(g.children[1].shape.children.first?.shape.geometry, "straightConnector1")
    }
}
