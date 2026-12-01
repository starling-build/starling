// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FlutterSwiftBridge
import Flutter
@testable import OfficeApp

/// Center Across Selection (`alignment horizontal="centerContinuous"`) and Distributed survive a save, whatever else
/// is done to the cell: they read as Center and Left, and a style change used to write those back instead.
final class SheetsCenterAcrossTests: XCTestCase {
    /// A workbook whose A1 is centred across the selection and B1 distributed.
    private func book() throws -> Data {
        let styles = "<fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts>"
            + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
            + "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"3\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
            + "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\"><alignment horizontal=\"centerContinuous\"/></xf>"
            + "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\"><alignment horizontal=\"distributed\"/></xf></cellXfs>"
            + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
        let zip = try Zip.read(try SheetsRichTextTests.book(styles: styles))
        let out = zip.map { e -> ZipEntry in
            guard e.name == "xl/worksheets/sheet1.xml" else { return e }
            var s = String(decoding: e.data, as: UTF8.self)
            s = s.replacingOccurrences(of: "<c r=\"A1\" t=\"s\">", with: "<c r=\"A1\" s=\"1\" t=\"s\">")
                .replacingOccurrences(of: "<c r=\"B1\" t=\"s\">", with: "<c r=\"B1\" s=\"2\" t=\"s\">")
            return ZipEntry(name: e.name, data: Data(s.utf8))
        }
        return try Zip.write(out)
    }

    private func alignments(_ saved: Data) throws -> [String] {
        let styles = String(decoding: try XCTUnwrap(Zip.read(saved).first { $0.name == "xl/styles.xml" }).data, as: UTF8.self)
        return styles.components(separatedBy: "<alignment ").dropFirst().map { String($0.prefix { $0 != "/" }) }
    }

    func testAnUntouchedCellKeepsItsAlignmentKind() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try book()))
        let a = try alignments(try Xlsx.write(c.book)).joined(separator: "|")
        XCTAssertTrue(a.containsSubstring("centerContinuous"), a)
        XCTAssertTrue(a.containsSubstring("distributed"), a)
    }

    func testBoldOnACentredAcrossCellKeepsItCenteredAcross() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try book()))
        c.select(range: CellRange(top: 0, left: 0, bottom: 0, right: 1))
        c.setStyle { $0.bold = true }
        let a = try alignments(try Xlsx.write(c.book)).joined(separator: "|")
        XCTAssertTrue(a.containsSubstring("centerContinuous"), a)
        XCTAssertTrue(a.containsSubstring("distributed"), a)
    }

    func testTheModelReadsCenterAcrossAsCenterAcross() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try book()))
        let s = c.style(at: CellAddress("A1")!)
        XCTAssertEqual(s.hAlign, .center)
        XCTAssertTrue(s.centerAcross)
    }

    func testCenterOnACentredAcrossCellMakesItPlainCenter() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try book()))
        c.select(CellAddress("A1")!)
        c.setStyle { $0.hAlign = .right }
        c.setStyle { $0.hAlign = .center }
        let s = c.style(at: CellAddress("A1")!)
        XCTAssertFalse(s.centerAcross, "a plain Center replaces Center Across Selection")
        let a = try alignments(try Xlsx.write(c.book)).joined(separator: "|")
        XCTAssertTrue(a.containsSubstring("horizontal=\"center\""), a)
    }

    /// Format Cells' Center Across Selection sets it, and a later change to the cell leaves it.
    func testFormatCellsSetsCenterAcrossAndWritesIt() throws {
        let c = WorkbookController()
        c.setInput("Title", at: CellAddress("A1")!)
        let start = CellFormatEdit.Values(c.style(at: CellAddress("A1")!))
        var now = start
        now.hAlign = .center; now.centerAcross = true
        c.select(CellAddress("A1")!)
        c.setStyle { CellFormatEdit.between(start, now).apply(to: &$0) }
        XCTAssertTrue(c.style(at: CellAddress("A1")!).centerAcross)
        c.setStyle { $0.bold = true }
        XCTAssertTrue(c.style(at: CellAddress("A1")!).centerAcross, "bold leaves it")
        let a = try alignments(try Xlsx.write(c.book)).joined(separator: "|")
        XCTAssertTrue(a.containsSubstring("horizontal=\"centerContinuous\""), a)
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertTrue(back.style(back.sheets[0].cells[CellAddress("A1")!]!.style).centerAcross)
    }
}
