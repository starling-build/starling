// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1: Shape Format > Shape Fill and Shape Outline on a sheet's shape: a theme pick saved as a theme colour, a
// custom one as RGB, No Fill / No Outline, one undo step each, and a line given an outline but no fill.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsShapeFormatTests: XCTestCase {
    private func book() -> WorkbookController {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        return c
    }

    private func spPr(_ c: WorkbookController, _ i: Int = 0) throws -> String {
        let raw = try XCTUnwrap(c.sheet.drawings[i].raw)
        return String(raw[try XCTUnwrap(WorkbookController._elementRange(raw, "spPr"))])
    }

    func testThemeFillIsSavedAsTheThemeColour() throws {
        let c = book()
        XCTAssertTrue(c.insertShape("ellipse", x: 100, y: 50, width: 80, height: 40))
        // Accent 2, lighter 40%: lumMod 60%, lumOff 40%.
        XCTAssertTrue(c.setShapePaint(0, line: false, Color(0xFFF4_B183), theme: (slot: 5, lumMod: 60, lumOff: 40)))
        let sp = try spPr(c)
        XCTAssertTrue(sp.containsSubstring("<a:prstGeom prst=\"ellipse\">"))
        XCTAssertTrue(sp.containsSubstring("<a:solidFill><a:schemeClr val=\"accent2\"><a:lumMod val=\"60000\"/><a:lumOff val=\"40000\"/></a:schemeClr></a:solidFill>"))
        // The fill stands after the geometry and before the outline, one fill only.
        let geom = try XCTUnwrap(sp.findRange(of: "</a:prstGeom>")), fill = try XCTUnwrap(sp.findRange(of: "<a:solidFill>"))
        XCTAssertLessThan(geom.lowerBound, fill.lowerBound)
        if let ln = sp.findRange(of: "<a:ln") { XCTAssertLessThan(fill.lowerBound, ln.lowerBound) }
        guard case .shape(let s) = c.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        let accent2 = c.book.themeColors[5]
        XCTAssertNotNil(s.fill)
        XCTAssertNotEqual(s.fill.map { UInt32($0.value & 0xFF_FFFF) }, accent2)   // tinted, not the plain accent

        let back = WorkbookController(); back.load(try Xlsx.read(try Xlsx.write(c.book)))
        XCTAssertTrue(try spPr(back).containsSubstring("schemeClr val=\"accent2\""))
        c.undo()
        XCTAssertFalse(try spPr(c).containsSubstring("accent2"))
    }

    func testOutlineCustomColourAndNoFill() throws {
        let c = book()
        XCTAssertTrue(c.insertShape("rect", x: 100, y: 50, width: 80, height: 40))
        XCTAssertTrue(c.setShapePaint(0, line: true, Color(0xFF12_34AB)))
        XCTAssertTrue(c.setShapePaint(0, line: false, nil))
        let sp = try spPr(c)
        XCTAssertTrue(sp.containsSubstring("<a:noFill/>"))
        let ln = try XCTUnwrap(WorkbookController._elementRange(sp, "ln"))
        XCTAssertTrue(sp[ln].hasPrefix("<a:ln"))
        XCTAssertTrue(String(sp[ln]).containsSubstring("<a:solidFill><a:srgbClr val=\"1234AB\"/></a:solidFill>"))
        XCTAssertEqual(String(sp[ln]).components(separatedBy: "Fill").count, 3)   // one paint in the outline (open and close)
        guard case .shape(let s) = c.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        XCTAssertNil(s.fill)
        XCTAssertEqual(s.line.map { $0.value & 0xFF_FFFF }, 0x12_34AB)
        // Setting the same again changes nothing.
        XCTAssertFalse(c.setShapePaint(0, line: true, Color(0xFF12_34AB)))
        XCTAssertTrue(c.setShapePaint(0, line: true, nil))
        guard case .shape(let t) = c.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        XCTAssertNil(t.line)
    }

    func testALineTakesAnOutlineButNoFill() throws {
        let c = book()
        XCTAssertTrue(c.insertShape("straightConnector1", x: 10, y: 200, width: 100, height: 0))
        XCTAssertFalse(c.setShapePaint(0, line: false, Color(0xFFFF_0000)))
        XCTAssertTrue(c.setShapePaint(0, line: true, Color(0xFFFF_0000)))
        guard case .shape(let s) = c.sheet.drawings[0].kind else { return XCTFail("not a shape") }
        XCTAssertEqual(s.line.map { $0.value & 0xFF_FFFF }, 0xFF_0000)
    }

    func testTheTabShowsForAShapeOnly() throws {
        let c = book()
        XCTAssertFalse(c.shapeFormatSelected)
        XCTAssertTrue(c.insertShape("rect", x: 100, y: 50, width: 80, height: 40))
        c.selectDrawing(0)
        XCTAssertTrue(c.shapeFormatSelected)
    }
}
