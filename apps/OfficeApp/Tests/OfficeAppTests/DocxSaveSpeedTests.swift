import XCTest
import OfficeText
@testable import OfficeApp

/// Saving a long document is linear in its size: AutoSave writes the whole file on the main thread two seconds after
/// the last key, and bug65649 (177 pages, a 480-row table) took 100 seconds, every one of them a frozen window. The
/// shortcuts (each row's cells from an index, the namespace prefixes from one pass) must write what the scans wrote.
final class DocxSaveSpeedTests: XCTestCase {
    /// Body text, then a table whose first column is merged down three rows at a time, then body text.
    private func document(rows: Int) -> RichDocument {
        var ps = [RichParagraph(text: "Before the table.")]
        for r in 0 ..< rows {
            if r % 3 == 0 {
                var m = RichParagraph(text: "Merged \(r)")
                m.cell = CellRef(table: "t", row: r, column: 0)
                m.cell?.rowSpan = min(3, rows - r)
                ps.append(m)
            }
            for c in 1 ... 2 {
                var p = RichParagraph(text: "Row \(r) column \(c)")
                p.cell = CellRef(table: "t", row: r, column: c)
                ps.append(p)
            }
        }
        ps.append(RichParagraph(text: "After the table."))
        var doc = RichDocument(paragraphs: ps)
        doc.tableColumns["t"] = [100, 150, 150]
        return doc
    }

    private func cells(_ doc: RichDocument) -> [String] {
        doc.paragraphs.map { p in p.cell.map { "\($0.row),\($0.column),\($0.rowSpan) \(p.text)" } ?? p.text }
    }

    func testALongTableWithMergedCellsSavesEveryCellInPlace() throws {
        let doc = document(rows: 600)
        let t = DispatchTime.now().uptimeNanoseconds
        let data = try DocxFormat.write(doc, pageSetup: .letter)
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9
        let back = try DocxFormat.read(data).document
        XCTAssertEqual(cells(back), cells(doc))
        let xml = String(decoding: try XCTUnwrap(try Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<w:vMerge w:val=\"restart\"/>").count - 1, 200)
        XCTAssertEqual(xml.components(separatedBy: "<w:vMerge/>").count - 1, 400)
        // (Scanning the table for each cell took minutes at this size; a debug build writes it in well under one.)
        XCTAssertLessThan(seconds, 20, "600 rows took \(seconds) s to save")
    }

    func testTheUndeclaredPrefixesAreThoseTheBodyUses() {
        let declared = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        func prefixes(_ xml: String) -> [String] {
            DocxFormat._undeclaredPrefixes(xml, declared: declared).split(separator: " ").map { String($0.split(separator: "=")[0].dropFirst(6)) }.sorted()
        }
        XCTAssertEqual(prefixes("<w:p><w:r><w:t>plain</w:t></w:r></w:p>"), [])
        // An element's prefix, an attribute's, and the words of an mc:Choice's Requires.
        XCTAssertEqual(prefixes("<w:p><wpg:x/></w:p>"), ["wpg"])
        XCTAssertEqual(prefixes("<w:p w16du:dateUtc=\"1\"/>"), ["w16du"])
        XCTAssertEqual(prefixes("<mc:AlternateContent><mc:Choice Requires=\"wps w16se\"/></mc:AlternateContent>"), ["w16se", "wps"])
        // A longer prefix is not a shorter one ("<w16cid:" does not declare "w16"), and a declared one is not repeated.
        XCTAssertEqual(prefixes("<w16cid:x/>"), ["w16cid"])
        XCTAssertEqual(DocxFormat._undeclaredPrefixes("<wps:x/>", declared: declared + " xmlns:wps=\"u\""), "")
    }
}
