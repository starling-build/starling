// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A table's own filter arrows (iPad check, f135-table.xlsx: a table with an autoFilter showed none), and a new
// threaded comment shown as its thread, never as its legacy "tc={id}" note.

import XCTest
@testable import OfficeApp

final class SheetsTableFilterTests: XCTestCase {
    private func a(_ s: String) -> CellAddress { CellAddress(s)! }

    private func table() -> WorkbookController {
        let c = WorkbookController()
        c.setInputs([(a("A1"), "Fruit"), (a("B1"), "Qty"), (a("A2"), "Apple"), (a("B2"), "3"),
                     (a("A3"), "Pear"), (a("B3"), "5"), (a("A4"), "Apple"), (a("B4"), "7")])
        XCTAssertNil(c.createTable(CellRange("A1:B4")!, hasHeaders: true))
        return c
    }

    func testTableHeaderTakesFilterArrows() throws {
        let c = table()
        XCTAssertTrue(c.sheet.tables[0].filterButtons)
        XCTAssertEqual(c.tableFilterButton(at: a("A1"))?.pos, 0)
        XCTAssertEqual(c.tableFilterButton(at: a("B1"))?.pos, 1)
        XCTAssertNil(c.tableFilterButton(at: a("A2")))        // only the header row
        XCTAssertNil(c.tableFilterButton(at: a("C1")))
        XCTAssertEqual(c.tableFilterValues(0, pos: 0), ["Apple", "Pear"])
        XCTAssertTrue(c.setTableFilter(0, pos: 0, allowed: ["Pear"]))
        XCTAssertEqual(c.sheet.filteredRows, [1, 3])          // the Apple rows hide
        c.undo()
        XCTAssertTrue(c.sheet.filteredRows.isEmpty)
        // A table whose part has no autoFilter shows none.
        c.sheet.tables[0].filterButtons = false
        XCTAssertNil(c.tableFilterButton(at: a("A1")))
    }

    func testTableFilterReadFromTheFile() throws {
        let c = table()
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(back.sheets[0].tables.first?.filterButtons, true)
    }

    func testANewCommentIsNotANote() {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        c.newComment("Check this figure", at: a("B2"))
        XCTAssertNil(c.plainNote(at: a("B2")))                     // Review offers New Comment / Reply, not Edit Note
        let t = c.thread(at: a("B2"))!
        let card = c.threadCard(t)
        XCTAssertFalse(card.heading?.hasPrefix("tc=") ?? false)
        XCTAssertEqual(card.heading, c.personName(t.top!.personId) + ":")
        XCTAssertEqual(card.text, "Check this figure")
        c.replyToComment("Done", at: a("B2"))
        XCTAssertTrue(c.threadCard(c.thread(at: a("B2"))!).text.hasSuffix("Done"))
    }
}
