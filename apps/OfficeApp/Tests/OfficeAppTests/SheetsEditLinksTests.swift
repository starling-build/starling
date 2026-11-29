import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// Data > Edit Links: the linked workbooks listed, Change Source and Break Link, and what each leaves in the saved file.
final class SheetsEditLinksTests: XCTestCase {
    private static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    /// A book reading two linked workbooks: A1 = [1]Data!A1 (5), A2 = [2]Data!A1*2 (7 there), A3 plain.
    static func linked() throws -> Data {
        let wc = WorkbookController()
        wc.setInputs([(CellAddress("A1")!, "='[1]Data'!A1"), (CellAddress("A2")!, "='[2]Data'!A1*2"), (CellAddress("A3")!, "3")])
        var parts: [String: Data] = [:]
        var order: [String] = []
        for e in try Zip.read(try Xlsx.write(wc.book)) { parts[e.name] = e.data; order.append(e.name) }
        func edit(_ name: String, _ f: (String) -> String) { parts[name] = Data(f(String(decoding: parts[name]!, as: UTF8.self)).utf8) }
        edit("xl/workbook.xml") { $0.replacingAll("</sheets>", with: "</sheets><externalReferences><externalReference r:id=\"rIdX1\"/><externalReference r:id=\"rIdX2\"/></externalReferences>") }
        edit("xl/_rels/workbook.xml.rels") { $0.replacingAll("</Relationships>", with:
            "<Relationship Id=\"rIdX1\" Type=\"\(relNS)/externalLink\" Target=\"externalLinks/externalLink1.xml\"/>"
            + "<Relationship Id=\"rIdX2\" Type=\"\(relNS)/externalLink\" Target=\"externalLinks/externalLink2.xml\"/></Relationships>") }
        edit("[Content_Types].xml") { $0.replacingAll("</Types>", with:
            "<Override PartName=\"/xl/externalLinks/externalLink1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.externalLink+xml\"/>"
            + "<Override PartName=\"/xl/externalLinks/externalLink2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.externalLink+xml\"/></Types>") }
        for (k, v) in [(1, 5), (2, 7)] {
            let p = "xl/externalLinks/externalLink\(k).xml"
            parts[p] = Data(("<externalLink xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\(relNS)\"><externalBook r:id=\"rId1\">"
                + "<sheetNames><sheetName val=\"Data\"/></sheetNames><sheetDataSet><sheetData sheetId=\"0\"><row r=\"1\"><cell r=\"A1\"><v>\(v)</v></cell></row></sheetData></sheetDataSet>"
                + "</externalBook></externalLink>").utf8)
            parts["xl/externalLinks/_rels/externalLink\(k).xml.rels"] = Data(("<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
                + "<Relationship Id=\"rId1\" Type=\"\(relNS)/externalLinkPath\" Target=\"file:///C:/Work/Book%20\(k).xlsx\" TargetMode=\"External\"/></Relationships>").utf8)
            order += [p, "xl/externalLinks/_rels/externalLink\(k).xml.rels"]
        }
        return try Zip.write(order.map { ZipEntry(name: $0, data: parts[$0]!) })
    }
    private func open(_ d: Data) throws -> WorkbookController { let wc = WorkbookController(); wc.load(try Xlsx.read(d)); return wc }
    private func parts(_ wc: WorkbookController) throws -> [String: String] {
        var out: [String: String] = [:]
        for e in try Zip.read(try Xlsx.write(wc.book)) { out[e.name] = String(decoding: e.data, as: UTF8.self) }
        return out
    }
    private func v(_ wc: WorkbookController, _ a: String) -> CellValue { wc.sheet.value(CellAddress(a)!) }

    func testListed() throws {
        let wc = try open(try Self.linked())
        XCTAssertEqual(wc.book.externals.map(\.shownName), ["Book 1.xlsx", "Book 2.xlsx"])
        XCTAssertEqual(wc.cellsReadingLink(0), 1)
        XCTAssertEqual(wc.cellsReadingLink(1), 1)
        XCTAssertEqual(v(wc, "A1"), .number(5))
        XCTAssertEqual(v(wc, "A2"), .number(14))
    }

    func testUnchangedSaveKeepsTheLinks() throws {
        let d = try Self.linked()
        let p = try parts(try open(d))
        for k in ["xl/externalLinks/externalLink1.xml", "xl/externalLinks/externalLink2.xml", "xl/externalLinks/_rels/externalLink1.xml.rels"] {
            XCTAssertEqual(p[k], try Zip.read(d).first { $0.name == k }.map { String(decoding: $0.data, as: UTF8.self) }, k)
        }
        XCTAssertTrue(try XCTUnwrap(p["xl/workbook.xml"]).containsSubstring("<externalReference r:id=\"rIdX2\"/>"))
    }

    func testBreakLink() throws {
        let wc = try open(try Self.linked())
        wc.breakLink(0)
        XCTAssertNil(wc.sheet.cells[CellAddress("A1")!]?.formula, "the cell keeps its value, not its formula")
        XCTAssertEqual(v(wc, "A1"), .number(5))
        XCTAssertEqual(wc.book.externals.map(\.shownName), ["Book 2.xlsx"])
        XCTAssertEqual(wc.sheet.cells[CellAddress("A2")!]?.input, "='[1]Data'!A1*2", "the second book is [1] now")
        XCTAssertEqual(v(wc, "A2"), .number(14))
        let p = try parts(wc)
        XCTAssertNil(p["xl/externalLinks/externalLink1.xml"])
        XCTAssertNil(p["xl/externalLinks/_rels/externalLink1.xml.rels"])
        XCTAssertNotNil(p["xl/externalLinks/externalLink2.xml"])
        XCTAssertFalse(try XCTUnwrap(p["[Content_Types].xml"]).containsSubstring("externalLink1.xml"))
        let wbx = try XCTUnwrap(p["xl/workbook.xml"])
        XCTAssertFalse(wbx.containsSubstring("rIdX1"))
        XCTAssertTrue(wbx.containsSubstring("<externalReference r:id=\"rIdX2\"/>"))
        XCTAssertFalse(try XCTUnwrap(p["xl/_rels/workbook.xml.rels"]).containsSubstring("externalLink1.xml"))
        // Read back: one link, still giving A2 its value.
        let back = try open(try Xlsx.write(wc.book))
        XCTAssertEqual(back.book.externals.count, 1)
        XCTAssertEqual(v(back, "A2"), .number(14))
        wc.undo()
        XCTAssertEqual(wc.book.externals.count, 2)
        XCTAssertNotNil(wc.sheet.cells[CellAddress("A1")!]?.formula)
        XCTAssertEqual(wc.sheet.cells[CellAddress("A2")!]?.input, "='[2]Data'!A1*2")
    }

    func testBreakingBothDropsExternalReferences() throws {
        let wc = try open(try Self.linked())
        wc.breakLink(1)
        wc.breakLink(0)
        XCTAssertTrue(wc.book.externals.isEmpty)
        let p = try parts(wc)
        XCTAssertFalse(try XCTUnwrap(p["xl/workbook.xml"]).containsSubstring("externalReference"))
        XCTAssertFalse(p.keys.contains { $0.hasPrefix("xl/externalLinks/") })
        XCTAssertEqual(v(try open(try Xlsx.write(wc.book)), "A2"), .number(14))
    }

    func testChangeSource() throws {
        let wc = try open(try Self.linked())
        XCTAssertFalse(wc.changeLinkSource(0, to: "  "))
        XCTAssertTrue(wc.changeLinkSource(0, to: "Budget & Plan.xlsx"))
        XCTAssertEqual(wc.book.externals[0].shownName, "Budget & Plan.xlsx")
        XCTAssertEqual(v(wc, "A1"), .number(5), "the saved values stay until Excel updates the link")
        let rels = try XCTUnwrap(try parts(wc)["xl/externalLinks/_rels/externalLink1.xml.rels"])
        XCTAssertTrue(rels.containsSubstring("Target=\"Budget &amp; Plan.xlsx\""))
        XCTAssertEqual(try open(try Xlsx.write(wc.book)).book.externals[0].target, "Budget & Plan.xlsx")
        wc.undo()
        XCTAssertEqual(wc.book.externals[0].shownName, "Book 1.xlsx")
    }

    /// The dialog lists each linked book with its status and the two actions.
    func testDialogShowsTheLinks() throws {
        let wc = try open(try Self.linked())
        let t = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: Center(child:
            SizedBox(width: 800, height: 500, child: EditLinksDialog(controller: wc, onClose: {})))))
        defer { t.dispose() }
        let labels = t.semantics().compactMap(\.label)
        for s in ["Book 1.xlsx", "Book 2.xlsx", "Values as saved", "Change Source...", "Break Link"] { XCTAssertTrue(labels.contains { $0.containsSubstring(s) }, s) }
    }
}
