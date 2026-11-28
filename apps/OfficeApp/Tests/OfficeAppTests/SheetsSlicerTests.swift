// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp

/// Slicers (X-PV-1): reading them, pressing their buttons, Clear Filter, and what a press writes.
final class SheetsSlicerTests: XCTestCase {
    /// The table fixture (Table1 over 'Single double'!D3:J10, a filter on its second column) with a slicer on that column.
    func withTableSlicer() throws -> Data {
        var entries = try Zip.read(try SheetsTableTests.tableFixture())
        let cache = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<slicerCacheDefinition xmlns=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\" xmlns:x15=\"http://schemas.microsoft.com/office/spreadsheetml/2010/11/main\" name=\"Slicer_gcc\" sourceName=\"gcc 4.4.0 (32)\"><extLst><x:ext xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" uri=\"{2F2917AC-EB37-4324-AD4E-5DD8C200BD13}\"><x15:tableSlicerCache tableId=\"1\" column=\"2\"/></x:ext></extLst></slicerCacheDefinition>"
        let slicers = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<slicers xmlns=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><slicer name=\"gcc\" cache=\"Slicer_gcc\" caption=\"GCC\" columnCount=\"2\" rowHeight=\"241300\"/></slicers>"
        entries.append(ZipEntry(name: "xl/slicerCaches/slicerCache1.xml", data: Data(cache.utf8)))
        entries.append(ZipEntry(name: "xl/slicers/slicer1.xml", data: Data(slicers.utf8)))
        for i in entries.indices where entries[i].name == "xl/worksheets/_rels/sheet1.xml.rels" {
            var s = String(decoding: entries[i].data, as: UTF8.self)
            let end = try XCTUnwrap(s.findRange(of: "</Relationships>"))
            s.replaceSubrange(end, with: "<Relationship Id=\"rIdS\" Type=\"http://schemas.microsoft.com/office/2007/relationships/slicer\" Target=\"../slicers/slicer1.xml\"/></Relationships>")
            entries[i] = ZipEntry(name: entries[i].name, data: Data(s.utf8))
        }
        return try Zip.write(entries)
    }

    func tableXML(_ c: WorkbookController) throws -> String {
        let saved = try Zip.read(try Xlsx.write(c.book))
        return String(decoding: try XCTUnwrap(saved.first { $0.name == "xl/tables/table1.xml" }).data, as: UTF8.self)
    }

    func testTableSlicerIsReadWithItsTable() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try withTableSlicer()))
        XCTAssertEqual(c.book.slicerCaches.first?.source, .table(tableId: 1, columnId: 2))
        let s = try XCTUnwrap(c.sheet.slicers.first)
        XCTAssertEqual(s.caption, "GCC")
        XCTAssertEqual(s.columnCount, 2)
        XCTAssertEqual(s.rowHeight, 19, accuracy: 0.01)
        let v = try XCTUnwrap(c.book.slicerView("gcc", on: c.sheet))
        XCTAssertEqual(v.buttons.filter(\.selected).map(\.key), ["0.737"], "the table's own filter is the slicer's picks")
        XCTAssertTrue(v.filtered)
    }

    func testPressFiltersTheTableAndClearShowsEverything() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try withTableSlicer()))
        let data = 3 ... 9                                     // rows 4-10
        let keys = try XCTUnwrap(c.book.slicerView("gcc", on: c.sheet)).buttons.map(\.key)
        XCTAssertGreaterThan(keys.count, 2)

        c.clearSlicer("gcc")
        XCTAssertTrue(c.sheet.tables[0].filters.isEmpty)
        XCTAssertTrue(c.sheet.filteredRows.isDisjoint(with: Set(data)))
        XCTAssertFalse(try tableXML(c).containsSubstring("filterColumn"))

        c.pressSlicer("gcc", key: keys[0], additive: false)    // that one alone
        let shown = data.filter { !c.sheet.filteredRows.contains($0) }
        XCTAssertFalse(shown.isEmpty)
        for r in data { XCTAssertEqual(c.sheet.filteredRows.contains(r), c.book.shownText(c.sheet, CellAddress(row: r, col: 4)) != keys[0], "row \(r)") }
        var xml = try tableXML(c)
        XCTAssertTrue(xml.containsSubstring("<filterColumn colId=\"1\"><filters><filter val=\"\(keys[0])\"/></filters></filterColumn>"), xml)

        c.pressSlicer("gcc", key: keys[1], additive: true)     // Ctrl: a second one
        XCTAssertEqual(c.sheet.tables[0].filters[1], [keys[0], keys[1]])
        c.pressSlicer("gcc", key: keys[1], additive: true)     // and out again
        c.pressSlicer("gcc", key: keys[0], additive: true)     // the last one stays
        XCTAssertEqual(c.sheet.tables[0].filters[1], [keys[0]])

        c.slicerMultiSelect.insert("gcc")                      // Multi-Select: a plain press toggles
        c.pressSlicer("gcc", key: keys[2], additive: false)
        XCTAssertEqual(c.sheet.tables[0].filters[1], [keys[0], keys[2]])

        c.undo()
        XCTAssertEqual(c.sheet.tables[0].filters[1], [keys[0]])
        c.clearSlicer("gcc")
        XCTAssertTrue(c.sheet.filteredRows.isDisjoint(with: Set(data)))
        xml = try tableXML(c)
        XCTAssertFalse(xml.containsSubstring("filterColumn"), xml)
        XCTAssertNotNil(XNode.parse(Data(xml.utf8)))
    }

    func testRowsTheTableFilterHidIncomeAsFiltered() throws {
        var entries = try Zip.read(try withTableSlicer())
        for i in entries.indices where entries[i].name == "xl/worksheets/sheet1.xml" {
            var s = String(decoding: entries[i].data, as: UTF8.self)
            let r = try XCTUnwrap(s.findRange(of: "<row r=\"5\""))
            s.replaceSubrange(r, with: "<row r=\"5\" hidden=\"1\"")
            entries[i] = ZipEntry(name: entries[i].name, data: Data(s.utf8))
        }
        let c = WorkbookController()
        c.load(try Xlsx.read(try Zip.write(entries)))
        XCTAssertTrue(c.sheet.filteredRows.contains(4))
        XCTAssertFalse(c.sheet.hiddenRows.contains(4))
        c.clearSlicer("gcc")
        XCTAssertFalse(c.sheet.filteredRows.contains(4), "Clear Filter shows what the filter hid")
    }

    func testFilterColumnsAreWrittenFresh() {
        let xml = "<table><autoFilter ref=\"A1:C9\"><filterColumn colId=\"0\"><filters><filter val=\"x\"/></filters></filterColumn></autoFilter><tableColumns/></table>"
        let out = TablesXML._writeFilters(xml, [2: ["b", "a", ""]])
        XCTAssertEqual(out, "<table><autoFilter ref=\"A1:C9\"><filterColumn colId=\"2\"><filters blank=\"1\"><filter val=\"a\"/><filter val=\"b\"/></filters></filterColumn></autoFilter><tableColumns/></table>")
        let closed = TablesXML._writeFilters("<table><autoFilter ref=\"A1:C9\"/></table>", [0: ["x"]])
        XCTAssertEqual(closed, "<table><autoFilter ref=\"A1:C9\"><filterColumn colId=\"0\"><filters><filter val=\"x\"/></filters></filterColumn></autoFilter></table>")
    }

    // MARK: pivot slicers

    private func pivotBook() -> WorkbookController {
        let wc = WorkbookController()
        let rows: [[String]] = [["Region", "Product", "Sales"], ["East", "Pen", "10"], ["West", "Pen", "20"], ["East", "Ink", "5"],
                                ["East", "Pen", "30"], ["West", "Ink", "8"], ["North", "Pen", "7"]]
        var inputs: [(CellAddress, String)] = []
        for (r, row) in rows.enumerated() { for (c, v) in row.enumerated() { inputs.append((CellAddress(row: r, col: c), v)) } }
        wc.setInputs(inputs)
        XCTAssertNil(wc.insertPivotTable(source: "Sheet1!A1:C7", rows: [0], cols: [], data: [PivotDataField(field: 2, function: .sum)], filters: [],
                                         origin: CellAddress("F1")!, newSheet: false))
        let name = wc.sheet.pivots[0].made!.name
        wc.sheet.sheetId = 1                                   // (Insert > Slicer gives its sheet an id)
        var c = SlicerCache(name: "Slicer_Region", sourceName: "Region",
                            source: .pivot(cacheId: 1, pivots: [SlicerPivot(tabId: 1, name: name)]))
        c.items = ["East", "North", "West"].enumerated().map { SlicerItem(x: $0.offset, label: $0.element) }
        wc.book.slicerCaches = [c]
        wc.sheet.slicers = [SheetSlicer(name: "Region", cache: "Slicer_Region", caption: "Region")]
        return wc
    }

    private func column(_ wc: WorkbookController, _ col: String, rows: ClosedRange<Int>) -> [String] {
        rows.map { wc.input(CellAddress("\(col)\($0)")!) }
    }

    func testPivotSlicerHidesItsItemsAndWritesThem() throws {
        let wc = pivotBook()
        XCTAssertEqual(column(wc, "F", rows: 2 ... 5), ["East", "North", "West", "Grand Total"])
        wc.pressSlicer("Region", key: "West", additive: false)
        XCTAssertEqual(wc.book.slicerCaches[0].selected, ["West"])
        XCTAssertEqual(column(wc, "F", rows: 2 ... 3), ["West", "Grand Total"])
        XCTAssertEqual(wc.input(CellAddress("G3")!), "28")
        wc.pressSlicer("Region", key: "East", additive: true)
        XCTAssertEqual(column(wc, "F", rows: 2 ... 4), ["East", "West", "Grand Total"])

        let saved = try Zip.read(try Xlsx.write(wc.book))
        let pt = String(decoding: try XCTUnwrap(saved.first { $0.name.hasPrefix("xl/pivotTables/pivotTable") && $0.name.hasSuffix(".xml") }).data, as: UTF8.self)
        XCTAssertTrue(pt.containsSubstring("h=\"1\""), pt)
        let back = WorkbookController()
        back.load(try Xlsx.read(try Xlsx.write(wc.book)))
        let spec = try XCTUnwrap(back.sheet.pivots.first?.fileSpec, "a pivot with hidden items is still one this app can edit")
        XCTAssertEqual(spec.hidden[0], ["North"])

        wc.clearSlicer("Region")
        XCTAssertEqual(column(wc, "F", rows: 2 ... 5), ["East", "North", "West", "Grand Total"])
    }

    func testSlicerCachePartGetsTheWrittenItems() {
        var c = SlicerCache(name: "Slicer_R", sourceName: "R", source: .pivot(cacheId: 7, pivots: []))
        c.selected = ["b"]
        let orig = Data("<slicerCacheDefinition><data><tabular pivotCacheId=\"3\"><items count=\"1\"><i x=\"0\" s=\"1\"/></items></tabular></data></slicerCacheDefinition>".utf8)
        let out = String(decoding: SlicersXML.rewritePivotCache(orig, c, cacheId: 9, labels: ["a", "b"]), as: UTF8.self)
        XCTAssertEqual(out, "<slicerCacheDefinition><data><tabular pivotCacheId=\"9\"><items count=\"2\"><i x=\"0\"/><i x=\"1\" s=\"1\"/></items></tabular></data></slicerCacheDefinition>")
        c.descending = true
        let closed = String(decoding: SlicersXML.rewritePivotCache(Data("<x><tabular pivotCacheId=\"3\"/></x>".utf8), c, cacheId: 4, labels: ["a", "b"]), as: UTF8.self)
        XCTAssertEqual(closed, "<x><tabular pivotCacheId=\"4\"><items count=\"2\"><i x=\"1\" s=\"1\"/><i x=\"0\"/></items></tabular></x>")
    }

    // MARK: Insert > Slicer, save, delete

    private func part(_ entries: [ZipEntry], _ name: String) -> String {
        entries.first { $0.name == name }.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
    }

    func testInsertTableSlicerIsSavedAndReadBack() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
        c.select(CellAddress("E5")!)
        let fields = try XCTUnwrap(c.slicerFields())
        XCTAssertEqual(fields.count, 7)
        XCTAssertTrue(c.insertSlicers([fields[1]]))
        XCTAssertEqual(c.sheet.slicers.count, 1)
        let name = c.sheet.slicers[0].name
        XCTAssertEqual(c.book.slicerCaches.first?.source, .table(tableId: 1, columnId: 2))
        XCTAssertEqual(c.sheet.drawings.last?.kind, .slicer(name))

        let saved = try Zip.read(try Xlsx.write(c.book))
        let wb = part(saved, "xl/workbook.xml")
        XCTAssertTrue(wb.containsSubstring("{46BE6895-7355-4a93-B00E-2C351335B9C9}"), wb)
        XCTAssertTrue(wb.containsSubstring(">#N/A</definedName>"), wb)
        let sheet = part(saved, "xl/worksheets/sheet1.xml")
        XCTAssertTrue(sheet.containsSubstring("{3A4CF648-6AED-40f4-86FF-DC5316D8AED3}"), sheet)
        let types = part(saved, "[Content_Types].xml")
        XCTAssertTrue(types.containsSubstring("application/vnd.ms-excel.slicerCache+xml"))
        XCTAssertTrue(types.containsSubstring("application/vnd.ms-excel.slicer+xml"))
        for e in saved where e.name.hasSuffix(".xml") || e.name.hasSuffix(".rels") {
            XCTAssertNotNil(XNode.parse(e.data), "\(e.name) is well-formed")
        }

        let back = WorkbookController()
        back.load(try Xlsx.read(try Zip.write(saved)))
        XCTAssertEqual(back.book.slicerCaches.map(\.source), [.table(tableId: 1, columnId: 2)])
        XCTAssertEqual(back.sheet.slicers.map(\.name), [name])
        XCTAssertEqual(back.sheet.slicers.first?.caption, fields[1])
        XCTAssertTrue(back.sheet.drawings.contains { $0.kind == .slicer(name) })
        XCTAssertNotNil(back.book.slicerView(name, on: back.sheet))

        c.undo()
        XCTAssertTrue(c.sheet.slicers.isEmpty)
        XCTAssertTrue(c.book.slicerCaches.isEmpty)
    }

    func testInsertPivotSlicerFiltersAndIsSavedAndReadBack() throws {
        let wc = pivotBook()
        wc.book.slicerCaches = []; wc.sheet.slicers = []; wc.sheet.sheetId = nil
        wc.select(CellAddress("F3")!)
        XCTAssertEqual(wc.slicerFields(), ["Region", "Product", "Sales"])
        XCTAssertTrue(wc.insertSlicers(["Region"]))
        XCTAssertNotNil(wc.sheet.sheetId, "the sheet gets the id its pivot slicer names it by")
        let name = try XCTUnwrap(wc.sheet.slicers.first?.name)
        XCTAssertEqual(wc.book.slicerView(name, on: wc.sheet)?.buttons.map(\.label), ["East", "North", "West"])
        wc.pressSlicer(name, key: "West", additive: false)
        XCTAssertEqual(column(wc, "F", rows: 2 ... 3), ["West", "Grand Total"])

        let saved = try Zip.read(try Xlsx.write(wc.book))
        let wb = part(saved, "xl/workbook.xml")
        XCTAssertTrue(wb.containsSubstring("{BBE1A952-AA13-448e-AADC-164F8A28A991}"), wb)
        let sheet = part(saved, "xl/worksheets/sheet1.xml")
        XCTAssertTrue(sheet.containsSubstring("{A8765BA9-456A-4dab-B4F3-ACF838C121DE}"), sheet)
        let cache = part(saved, "xl/slicerCaches/slicerCache1.xml")
        XCTAssertTrue(cache.containsSubstring("<i x=\"2\" s=\"1\"/>"), cache)

        let back = WorkbookController()
        back.load(try Xlsx.read(try Zip.write(saved)))
        let c = try XCTUnwrap(back.book.slicerCaches.first)
        XCTAssertEqual(c.selected, ["West"])
        XCTAssertEqual(c.items.map(\.label), ["East", "North", "West"])
        XCTAssertNil(back.pivotSlicerBlocker(c), "the pivot stays editable through its slicer")
        back.clearSlicer(name)
        XCTAssertEqual(column(back, "F", rows: 2 ... 5), ["East", "North", "West", "Grand Total"])
    }

    func testDeletingASlicerTakesItsPartsAway() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
        c.select(CellAddress("E5")!)
        let fields = try XCTUnwrap(c.slicerFields())
        XCTAssertTrue(c.insertSlicers([fields[1]]))
        let back = WorkbookController()
        back.load(try Xlsx.read(try Xlsx.write(c.book)))
        let k = try XCTUnwrap(back.sheet.drawings.firstIndex { if case .slicer = $0.kind { return true }; return false })
        back.deleteDrawing(k)
        XCTAssertTrue(back.sheet.slicers.isEmpty)
        XCTAssertTrue(back.book.slicerCaches.isEmpty)
        let saved = try Zip.read(try Xlsx.write(back.book))
        XCTAssertFalse(saved.contains { $0.name.hasPrefix("xl/slicer") }, saved.map(\.name).joined(separator: " "))
        for name in ["xl/workbook.xml", "xl/_rels/workbook.xml.rels", "xl/worksheets/sheet1.xml", "xl/worksheets/_rels/sheet1.xml.rels", "[Content_Types].xml"] {
            XCTAssertFalse(part(saved, name).lowercased().containsSubstring("slicer"), name + ": " + part(saved, name))
        }
    }

    func testAnEditedSlicerKeepsWhatItDoesNotChange() {
        let orig = Data("<slicers xmlns=\"x\"><slicer name=\"a\" cache=\"Slicer_a\" caption=\"A\" startItem=\"3\" rowHeight=\"241300\"/><slicer name=\"b\" cache=\"Slicer_b\" caption=\"B\"><extLst/></slicer></slicers>".utf8)
        var a = SheetSlicer(name: "a", cache: "Slicer_a", caption: "Region")
        a.columnCount = 2; a.rowHeight = 19; a.edited = true
        let b = SheetSlicer(name: "b", cache: "Slicer_b", caption: "B")
        XCTAssertEqual(SlicersXML.slicersPart([b, a], original: orig),
                       "<slicers xmlns=\"x\"><slicer name=\"b\" cache=\"Slicer_b\" caption=\"B\"><extLst/></slicer><slicer name=\"a\" cache=\"Slicer_a\" caption=\"Region\" startItem=\"3\" rowHeight=\"241300\" columnCount=\"2\" style=\"SlicerStyleLight1\"/></slicers>")
    }

    func testSlicerTabSettingsAreOneUndoStepAndSaved() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
        c.select(CellAddress("E5")!)
        let field = try XCTUnwrap(c.slicerFields())[1]
        XCTAssertTrue(c.insertSlicers([field]))
        let name = try XCTUnwrap(c.selectedSlicer)
        XCTAssertTrue(c.setSlicer(name, caption: "Pick one", showCaption: false, columns: 3, buttonHeight: 25, style: "SlicerStyleDark2"))
        XCTAssertFalse(c.setSlicer(name, columns: 3), "nothing changed")
        XCTAssertTrue(c.setSlicer(name, columns: 0), "held to one column")
        let s = c.sheet.slicers[0]
        XCTAssertEqual(s.caption, "Pick one")
        XCTAssertFalse(s.showCaption)
        XCTAssertEqual(s.columnCount, 1)
        XCTAssertEqual(s.rowHeight, 25)
        XCTAssertEqual(s.style, "SlicerStyleDark2")
        let v = try XCTUnwrap(c.book.slicerView(name, on: c.sheet))
        XCTAssertEqual(v.caption, "Pick one")
        XCTAssertEqual(v.style, "SlicerStyleDark2")

        c.setSlicerSize(name, width: 200, height: 120)
        let i = try XCTUnwrap(c.sheet.drawings.firstIndex { $0.kind == .slicer(name) })
        let f = c.sheet.frame(c.sheet.drawings[i].anchor)
        XCTAssertEqual(f.width, 200, accuracy: 0.5)
        XCTAssertEqual(f.height, 120, accuracy: 0.5)

        c.setSlicer(name, columns: 2)
        let saved = try Zip.read(try Xlsx.write(c.book))
        let back = WorkbookController()
        back.load(try Xlsx.read(try Zip.write(saved)))
        let b = try XCTUnwrap(back.sheet.slicers.first)
        XCTAssertEqual(b.caption, "Pick one")
        XCTAssertFalse(b.showCaption)
        XCTAssertEqual(b.columnCount, 2)
        XCTAssertEqual(b.rowHeight, 25, accuracy: 0.001)
        XCTAssertEqual(b.style, "SlicerStyleDark2")

        c.undo(); c.undo()
        XCTAssertEqual(c.sheet.slicers[0].columnCount, 1, "the size step and the columns step undo one at a time")
        c.undo(); c.undo()
        XCTAssertEqual(c.sheet.slicers[0].caption, field)
        XCTAssertTrue(c.sheet.slicers[0].showCaption)
    }

    func testSelectedSlicerIsTheSelectedFrame() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
        XCTAssertNil(c.selectedSlicer)
        c.select(CellAddress("E5")!)
        XCTAssertTrue(c.insertSlicers([try XCTUnwrap(c.slicerFields())[0]]))
        XCTAssertEqual(c.selectedSlicer, c.sheet.slicers[0].name)
        c.selectedDrawing = nil
        XCTAssertNil(c.selectedSlicer)
        c.select(CellAddress("Z99")!)
        XCTAssertNil(c.slicerFields(), "Insert > Slicer needs a table or pivot at the active cell")
    }

    /// A slicer that does not size with its cells (editAs absolute or oneCell) keeps its size when its own
    /// filter hides the rows under it, and is saved anchored so: Excel draws it from the saved cells.
    func testFixedSizeSlicerKeepsItsSizeWhenRowsUnderItHide() throws {
        for mode in ["absolute", "oneCell"] {
            let c = WorkbookController()
            c.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
            c.select(CellAddress("E5")!)
            let field = try XCTUnwrap(c.slicerFields())[1]
            XCTAssertTrue(c.insertSlicers([field]))
            let name = c.sheet.slicers[0].name
            let di = try XCTUnwrap(c.sheet.drawings.firstIndex { $0.kind == .slicer(name) })
            XCTAssertEqual(c.sheet.drawings[di].editAs, "oneCell", "inserted as Excel inserts it: filtering must not shrink it")
            c.sheet.drawings[di].editAs = mode
            let before = c.sheet.frame(c.sheet.drawings[di].anchor)
            let keys = try XCTUnwrap(c.book.slicerView(name, on: c.sheet)).buttons.map(\.key)
            c.pressSlicer(name, key: keys[0], additive: false)
            XCTAssertFalse(c.sheet.filteredRows.isEmpty, mode)
            let after = c.sheet.frame(c.sheet.drawings[di].anchor)
            XCTAssertEqual(after.height, before.height, accuracy: 0.01, mode)
            XCTAssertEqual(after.width, before.width, accuracy: 0.01, mode)
            if mode == "absolute" { XCTAssertEqual(after.y, before.y, accuracy: 0.01) }

            let back = try Xlsx.read(try Xlsx.write(c.book))
            let d = try XCTUnwrap(back.sheets[0].drawings.first { $0.kind == .slicer(name) })
            XCTAssertEqual(d.editAs, mode)
            XCTAssertEqual(back.sheets[0].frame(d.anchor).height, before.height, accuracy: 0.05, mode)

            c.clearSlicer(name)
            XCTAssertEqual(c.sheet.frame(c.sheet.drawings[di].anchor).height, before.height, accuracy: 0.01, mode)
        }
    }

    /// A table part the file's content types leave out (Excel refuses such a file) gets its type when saved.
    func testSavedTablePartHasItsContentType() throws {
        let fixture = try Zip.read(try SheetsTableTests.tableFixture())
        XCTAssertFalse(part(fixture, "[Content_Types].xml").containsSubstring("/xl/tables/table1.xml"))
        let saved = try Zip.read(try Xlsx.write(try Xlsx.read(try Zip.write(fixture))))
        let types = part(saved, "[Content_Types].xml")
        XCTAssertTrue(types.containsSubstring("<Override PartName=\"/xl/tables/table1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml\"/>"), types)
    }
}
