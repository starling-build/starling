// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A table's own filter arrows, Data > Filter in a table, its sorts and rule filters (iPad check, f135-table.xlsx: a table with an autoFilter showed none), and a new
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

    private func tablePart(_ c: WorkbookController) throws -> String {
        String(decoding: try XCTUnwrap(try Zip.read(try Xlsx.write(c.book)).first { $0.name == "xl/tables/table1.xml" }).data, as: UTF8.self)
    }

    func testDataFilterInATableTogglesTheTablesArrows() throws {
        let c = table()
        c.select(a("A2"))
        XCTAssertTrue(c.filterIsOn)
        XCTAssertTrue(c.setTableFilter(0, pos: 0, allowed: ["Pear"]))
        c.toggleAutoFilter()                                  // off: no second, sheet filter; the table's rows show
        XCTAssertNil(c.sheet.autoFilter)
        XCTAssertFalse(c.sheet.tables[0].filterButtons)
        XCTAssertFalse(c.filterIsOn)
        XCTAssertTrue(c.sheet.filteredRows.isEmpty)
        XCTAssertFalse(try tablePart(c).containsSubstring("<autoFilter"))
        c.toggleAutoFilter()                                  // on again
        XCTAssertNil(c.sheet.autoFilter)
        XCTAssertTrue(c.sheet.tables[0].filterButtons)
        XCTAssertTrue(try tablePart(c).containsSubstring("<autoFilter ref=\"A1:B4\"/>"))
        c.undo(); c.undo()
        XCTAssertTrue(c.sheet.tables[0].filterButtons)
        XCTAssertEqual(c.sheet.filteredRows, [1, 3])
    }

    func testTableNumberFilterIsSavedAsExcelWritesIt() throws {
        let c = table()
        XCTAssertNil(c.setFilterRule(col: 1, .compare(FilterCondition(op: "greaterThan", value: "4"), and: false, nil), table: 0))
        XCTAssertNil(c.sheet.autoFilter)
        XCTAssertEqual(c.sheet.filteredRows, [1])            // Qty 3 hides
        let xml = try tablePart(c)
        XCTAssertTrue(xml.containsSubstring("<autoFilter ref=\"A1:B4\"><filterColumn colId=\"1\"><customFilters><customFilter operator=\"greaterThan\" val=\"4\"/></customFilters></filterColumn></autoFilter>"))
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(back.sheets[0].tables[0].rules[1], .compare(FilterCondition(op: "greaterThan", value: "4"), and: false, nil))
        XCTAssertTrue(back.sheets[0].tables[0].filtersModelled)
        XCTAssertEqual(back.sheets[0].filteredRows, [1])
        c.undo()
        XCTAssertTrue(c.sheet.filteredRows.isEmpty)
        XCTAssertNil(c.sheet.tables[0].rules[1])
        // Top 1 and a list filter together.
        XCTAssertNil(c.setFilterRule(col: 1, .top(top: true, percent: false, count: 1), table: 0))
        XCTAssertEqual(c.sheet.filteredRows, [1, 2])
        XCTAssertTrue(try tablePart(c).containsSubstring("<top10 val=\"1\" filterVal=\"7\"/>"))
    }

    func testTableSortIsUndoableAndRecordedInThePart() throws {
        let c = table()
        c.sortFilter(col: 1, ascending: false, table: 0)
        XCTAssertEqual(c.sheet.cells[a("B2")]?.input, "7")
        XCTAssertEqual(c.sheet.cells[a("A3")]?.input, "Pear")
        XCTAssertNil(c.sheet.autoFilter)
        let xml = try tablePart(c)
        // As Excel writes a table's sort: after its autoFilter, the data rows, each key from the header row.
        XCTAssertTrue(xml.containsSubstring("<autoFilter ref=\"A1:B4\"/><sortState ref=\"A2:B4\"><sortCondition descending=\"1\" ref=\"B1:B4\"/></sortState><tableColumns"))
        c.undo()
        XCTAssertEqual(c.sheet.cells[a("B2")]?.input, "3")
        XCTAssertNil(c.sheet.tables[0].sortState)
        // Sort by Colour: the yellow cell first.
        var st = c.book.style(0); st.fill = 0xFFFF00
        c.sheet.cells[a("A3")]?.style = c.book.styleIndex(st)
        XCTAssertEqual(c.filterColors(col: 0, fill: true, table: 0), [0xFFFF00])
        c.sortFilterByColor(col: 0, fill: true, rgb: 0xFFFF00, table: 0)
        XCTAssertEqual(c.sheet.cells[a("A2")]?.input, "Pear")
        XCTAssertTrue(try tablePart(c).containsSubstring("sortBy=\"cellColor\" ref=\"A1:A4\""))
    }

    func testHiddenButtonsStayHidden() throws {
        let c = table()
        var entries = try Zip.read(try Xlsx.write(c.book))
        let i = try XCTUnwrap(entries.firstIndex { $0.name == "xl/tables/table1.xml" })
        let xml = String(decoding: entries[i].data, as: UTF8.self)
            .replacingAll("<autoFilter ref=\"A1:B4\"/>", with: "<autoFilter ref=\"A1:B4\"><filterColumn colId=\"1\" hiddenButton=\"1\"/></autoFilter>")
        entries[i] = ZipEntry(name: entries[i].name, data: Data(xml.utf8))
        let c2 = WorkbookController()
        c2.load(try Xlsx.read(try Zip.write(entries)))
        let t = c2.sheet.tables[0]
        XCTAssertTrue(t.filtersModelled)
        XCTAssertEqual(t.hiddenButtons, [1])
        XCTAssertNotNil(c2.tableFilterButton(at: a("A1")))
        XCTAssertNil(c2.tableFilterButton(at: a("B1")))      // no arrow on Qty
        XCTAssertTrue(c2.setTableFilter(0, pos: 0, allowed: ["Apple"]))
        XCTAssertTrue(try tablePart(c2).containsSubstring("<filterColumn colId=\"1\" hiddenButton=\"1\"/>"))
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
