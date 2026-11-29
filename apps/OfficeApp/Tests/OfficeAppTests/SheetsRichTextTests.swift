// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FlutterSwiftBridge
import Flutter
@testable import OfficeApp

/// X-P0-1: a rich string in a cell survives a save.
final class SheetsRichTextTests: XCTestCase {
    static let rich = "<si><r><rPr><b/><u val=\"double\"/><sz val=\"14\"/><color theme=\"4\"/><rFont val=\"Calibri\"/><family val=\"2\"/><scheme val=\"minor\"/></rPr><t xml:space=\"preserve\">Bold </t></r>"
        + "<r><rPr><i/><vertAlign val=\"superscript\"/><rFont val=\"Calibri\"/></rPr><t>sup</t></r><rPh sb=\"0\" eb=\"2\"><t>ふり</t></rPh><phoneticPr fontId=\"1\" type=\"Hiragana\"/></si>"

    static func book(strings: String? = nil, styles: String? = nil) throws -> Data {
        func e(_ n: String, _ s: String) -> ZipEntry { ZipEntry(name: n, data: Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + s).utf8)) }
        let ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
        let r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        return try Zip.write([
            e("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>"),
            e("_rels/.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(r)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            e("xl/workbook.xml", "<workbook \(ns) xmlns:r=\"\(r)\"><sheets><sheet name=\"S\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            e("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(r)/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"\(r)/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"),
            e("xl/worksheets/sheet1.xml", "<worksheet \(ns)><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"s\"><v>1</v></c><c r=\"C1\" t=\"s\"><v>0</v></c></row></sheetData></worksheet>"),
            e("xl/sharedStrings.xml", "<sst \(ns) count=\"3\" uniqueCount=\"2\">\(strings ?? (rich + "<si><t>plain</t></si>"))</sst>"),
        ] + (styles.map { [e("xl/styles.xml", "<styleSheet \(ns)>\($0)</styleSheet>")] } ?? []))
    }

    func sst(_ data: Data) throws -> String {
        let out = try Zip.read(data)
        return String(decoding: try XCTUnwrap(out.first { $0.name == "xl/sharedStrings.xml" }).data, as: UTF8.self)
    }

    func testRichStringSurvivesASave() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try Self.book()))
        let saved = try Xlsx.write(c.book)
        // (Set RICHTEXT_SAMPLE to keep the saved file, to open it in Excel.)
        if let out = ProcessInfo.processInfo.environment["RICHTEXT_SAMPLE"] { try saved.write(to: URL(fileURLWithPath: out)) }
        let s = try sst(saved)
        for keep in ["<u val=\"double\"", "<sz val=\"14\"", "<color theme=\"4\"", "<family val=\"2\"", "<scheme val=\"minor\"", "<vertAlign val=\"superscript\"",
                     "<rPh", "ふり", "<phoneticPr", "xml:space=\"preserve\">Bold </t>", "<t>plain</t>"] {
            XCTAssertTrue(s.containsSubstring(keep), keep)
        }
        // Two cells share the rich string and the plain neighbour stays plain.
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(back.sheets[0].cells[CellAddress("A1")!]?.richRuns?.count, 2)
        XCTAssertEqual(back.sheets[0].cells[CellAddress("C1")!]?.richRuns?.count, 2)
        XCTAssertNil(back.sheets[0].cells[CellAddress("B1")!]?.richRuns)
        XCTAssertEqual(back.sheets[0].cells[CellAddress("A1")!]?.value, .text("Bold sup"))
    }

    func testEditedRichCellIsPlainAndItsNeighboursStayRich() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try Self.book()))
        c.setInput("typed", at: CellAddress("A1")!)
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertNil(back.sheets[0].cells[CellAddress("A1")!]?.richRuns)
        XCTAssertEqual(back.sheets[0].cells[CellAddress("A1")!]?.value, .text("typed"))
        XCTAssertEqual(back.sheets[0].cells[CellAddress("C1")!]?.richRuns?.count, 2)
    }

    /// The same check on a workbook built here (a Japanese base, two readings, phonetic settings), so it runs where the corpus is absent.
    func testBuiltJapaneseReadingsSurviveAnEditElsewhere() throws {
        let si = "<si><t>漢字仮名</t><rPh sb=\"0\" eb=\"2\"><t>カンジ</t></rPh><rPh sb=\"2\" eb=\"4\"><t>カナ</t></rPh><phoneticPr fontId=\"1\" type=\"Hiragana\"/></si><si><t>plain</t></si>"
        let data = try Self.book(strings: si)
        let c = WorkbookController()
        c.load(try Xlsx.read(data))
        c.setInput("edited", at: CellAddress("ZZ900")!)
        let s = try sst(try Xlsx.write(c.book))
        for keep in ["<rPh eb=\"2\" sb=\"0\"><t>カンジ</t></rPh>", "<rPh eb=\"4\" sb=\"2\"><t>カナ</t></rPh>", "<phoneticPr fontId=\"1\" type=\"Hiragana\"/>", "<t>漢字仮名</t>"] {
            XCTAssertTrue(s.containsSubstring(keep), keep)
        }
    }

    /// Editing a cell keeps the reading guides over the text the edit left alone (those after it move with it) and drops
    /// the ones whose text changed; typing over the cell drops them all.
    func testAnEditKeepsTheReadingsOverTextItLeftAlone() throws {
        let si = "<si><t>漢字仮名</t><rPh sb=\"0\" eb=\"2\"><t>カンジ</t></rPh><rPh sb=\"2\" eb=\"4\"><t>カナ</t></rPh><phoneticPr fontId=\"1\" type=\"Hiragana\"/></si><si><t>plain</t></si>"
        let c = WorkbookController()
        c.load(try Xlsx.read(try Self.book(strings: si)))
        let a1 = CellAddress("A1")!
        XCTAssertEqual(c.input(a1), "漢字仮名")
        c.setInput("漢字と仮名", at: a1)                 // (from the formula bar or Replace)
        var s = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(s.containsSubstring("<si><t>漢字と仮名</t><rPh sb=\"0\" eb=\"2\"><t>カンジ</t></rPh><rPh sb=\"3\" eb=\"5\"><t>カナ</t></rPh><phoneticPr fontId=\"1\" type=\"Hiragana\"/></si>"), s)
        c.select(a1)
        let g = try grid(c)
        g.beginEdit()
        g.typeText("!")                                  // (at the end, in the editor)
        XCTAssertTrue(g.commitEdit())
        XCTAssertEqual(c.sheet.cells[a1]?.richText?.guides.map(\.sb), [0, 3])
        c.setInput("感じと仮名!", at: a1)                // the first word retyped: its reading goes
        s = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(s.containsSubstring("<si><t>感じと仮名!</t><rPh sb=\"3\" eb=\"5\"><t>カナ</t></rPh><phoneticPr"), s)
        c.select(a1)
        g.beginEdit(replace: "new")
        XCTAssertTrue(g.commitEdit())
        XCTAssertNil(c.sheet.cells[a1]?.richText)
        c.undo()
        XCTAssertEqual(c.sheet.cells[a1]?.richText?.guides.count, 1)
    }

    /// Every phonetic run (the reading over Japanese text) and the phonetic settings
    /// of a real Japanese workbook survive opening it, editing a far cell and saving.
    func testJapanesePhoneticRunsSurviveAnEditElsewhere() throws {
        let dir = "/data/corpus-cache/test/corpus/xlsx-cjk-r3/ja-xlsx-r3-dev/"
        var checked = 0
        for name in ["ja-00fe50819c.xlsx", "ja-03505c36b8.xlsx", "ja-04f8b3a829.xlsx"] {
            guard let data = FileManager.default.contents(atPath: dir + name) else { continue }
            func phonetics(_ d: Data) throws -> (runs: Set<String>, pr: Int) {
                let x = try sst(d)
                var runs = Set<String>()
                for part in x.components(separatedBy: "<rPh").dropFirst() {
                    let body = part.components(separatedBy: "</rPh>")[0]
                    runs.insert(body.components(separatedBy: "<t").dropFirst().map { $0.components(separatedBy: ">").dropFirst().joined(separator: ">").components(separatedBy: "</t")[0] }.joined())
                }
                return (runs, x.components(separatedBy: "<phoneticPr").count - 1)
            }
            let before = try phonetics(data)
            XCTAssertFalse(before.runs.isEmpty, name)
            let c = WorkbookController()
            c.load(try Xlsx.read(data))
            c.setInput("edited", at: CellAddress("ZZ900")!)
            let after = try phonetics(try Xlsx.write(c.book))
            XCTAssertEqual(after.runs, before.runs, name)
            XCTAssertGreaterThan(after.pr, 0, name)
            checked += 1
        }
        if checked == 0 { throw XCTSkip("the ja workbook set is not in the cache") }
    }

    // MARK: X-FM-5: runs that move with their cell, and formatting part of a cell while editing it

    /// The editor of a cell, on a grid mounted for the test.
    private func grid(_ c: WorkbookController) throws -> SheetGridState {
        let w = SheetGrid(controller: c, zoom: 1, onEditText: { _ in }, onShortcut: { _, _ in false }, onStatus: { _ in })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: w, title: "Test"))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        return try XCTUnwrap(ui.state(SheetGridState.self))
    }

    private func select(_ g: SheetGridState, _ r: Range<Int>) {
        g.textInputValue = TextEditingValue(text: g.textInputValue.text, selection: TextSelection(baseOffset: r.lowerBound, extentOffset: r.upperBound))
    }

    func testRichCellMovesWithAnInsertedRowAndASort() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try Self.book()))
        c.insert(.rows, at: 0)
        XCTAssertEqual(c.sheet.cells[CellAddress("A2")!]?.richRuns?.count, 2)
        XCTAssertNil(c.sheet.cells[CellAddress("A1")!]?.richRuns)
        let s = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(s.containsSubstring("<u val=\"double\""), "the moved cell keeps the file's own runs")
        c.undo()
        XCTAssertEqual(c.sheet.cells[CellAddress("A1")!]?.richRuns?.count, 2)
    }

    func testBoldAndColourOnPartOfACell() throws {
        let c = WorkbookController()
        c.setInput("Hello world", at: CellAddress("A1")!)
        c.select(CellAddress("A1")!)
        let g = try grid(c)
        g.beginEdit()
        select(g, 0 ..< 5)
        XCTAssertTrue(c.toggleStyle(\.bold))
        c.setStyle { $0.color = 0xFF0000 }
        XCTAssertFalse(c.style(at: CellAddress("A1")!).bold, "the cell's own font is left alone")
        XCTAssertTrue(g.commitEdit())
        let runs = try XCTUnwrap(c.sheet.cells[CellAddress("A1")!]?.richRuns)
        XCTAssertEqual(runs.map(\.text), ["Hello", " world"])
        XCTAssertEqual(runs[0].bold, true); XCTAssertEqual(runs[0].color, 0xFF0000)
        XCTAssertNil(runs[1].bold)
        let s = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(s.containsSubstring("<r><rPr><b/><sz val=\"11\"/><color rgb=\"FFFF0000\"/>"), s)
        XCTAssertTrue(s.containsSubstring("<r><t xml:space=\"preserve\"> world</t></r>"), s)
        let back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(back.sheets[0].cells[CellAddress("A1")!]?.richRuns?.map(\.text), ["Hello", " world"])
        c.undo()
        XCTAssertNil(c.sheet.cells[CellAddress("A1")!]?.richRuns)
        XCTAssertEqual(c.sheet.cells[CellAddress("A1")!]?.value, .text("Hello world"))
    }

    /// A click in a cell being edited measures each run in its own size, as the editor draws it.
    func testTheEditorMeasuresEachRunInItsOwnSize() throws {
        let c = WorkbookController()
        c.setInput("Hello world", at: CellAddress("A1")!)
        c.select(CellAddress("A1")!)
        let g = try grid(c)
        g.beginEdit()
        let style = g._textStyle(c.style(at: CellAddress("A1")!), color: nil, ink: Color(0xFF000000))
        let plain = g._textWidth(try XCTUnwrap(g.edit), 5, style)
        select(g, 0 ..< 5)
        c.setStyle { $0.fontSize = 44 }
        let e = try XCTUnwrap(g.edit)
        XCTAssertGreaterThan(g._textWidth(e, 5, style), plain * 3, "\"Hello\" is 44 pt now, four times as wide")
        XCTAssertEqual(g._textWidth(e, 7, style) - g._textWidth(e, 5, style),
                       g.texts.painter(" w", style).width, accuracy: 0.01,
                       "the rest keeps the cell's size")
    }

    func testTypingInARichCellKeepsItsRunsFonts() throws {
        let c = WorkbookController()
        c.load(try Xlsx.read(try Self.book()))
        c.select(CellAddress("A1")!)
        let g = try grid(c)
        g.beginEdit()
        g.typeText("!")
        XCTAssertTrue(g.commitEdit())
        let runs = try XCTUnwrap(c.sheet.cells[CellAddress("A1")!]?.richRuns)
        XCTAssertEqual(runs.map(\.text), ["Bold ", "sup!"], "what is typed takes the font of the character before it")
        let s = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(s.containsSubstring("<u val=\"double\"/><sz val=\"14\"/><color theme=\"4\"/>"), "the file's own run properties: \(s)")
        XCTAssertTrue(s.containsSubstring("<t>sup!</t>"), s)
    }

    /// A run restyled in the editor keeps the family, charset, scheme and theme colour of the font it was made from,
    /// whether that is the run's own `rPr` or the cell's `<font>`, while its face and colour are unchanged.
    func testARunRestyledInTheEditorKeepsItsFontsFamilyAndScheme() throws {
        let strings = "<si><r><rPr><sz val=\"14\"/><color theme=\"4\"/><rFont val=\"Calibri\"/><family val=\"2\"/><charset val=\"128\"/><scheme val=\"minor\"/></rPr><t>Run</t></r>"
            + "<r><t>Cell</t></r></si><si><t>x</t></si>"
        let styles = "<fonts count=\"1\"><font><sz val=\"11\"/><color theme=\"1\"/><name val=\"Calibri\"/><family val=\"2\"/><charset val=\"134\"/><scheme val=\"minor\"/></font></fonts>"
            + "<fills count=\"1\"><fill><patternFill patternType=\"none\"/></fill></fills><borders count=\"1\"><border/></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/></cellXfs>"
        let c = WorkbookController()
        c.load(try Xlsx.read(try Self.book(strings: strings, styles: styles)))
        c.select(CellAddress("A1")!)
        let g = try grid(c)
        g.beginEdit()
        select(g, 1 ..< 5)
        XCTAssertTrue(c.toggleStyle(\.italic))
        XCTAssertTrue(g.commitEdit())
        let runs = try XCTUnwrap(c.sheet.cells[CellAddress("A1")!]?.richRuns)
        XCTAssertEqual(runs.map(\.text), ["R", "un", "Ce", "ll"])
        let s = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(s.containsSubstring("<r><rPr><i/><sz val=\"14\"/><color theme=\"4\"/><rFont val=\"Calibri\"/><family val=\"2\"/><charset val=\"128\"/><scheme val=\"minor\"/></rPr><t>un</t></r>"), s)
        XCTAssertTrue(s.containsSubstring("<r><rPr><i/><sz val=\"11\"/><color theme=\"1\"/><rFont val=\"Calibri\"/><family val=\"2\"/><charset val=\"134\"/><scheme val=\"minor\"/></rPr><t>Ce</t></r>"), s)
        // A changed face takes none of the old one's family, charset or scheme.
        g.beginEdit()
        select(g, 0 ..< 1)
        c.setStyle { $0.fontName = "Arial" }
        XCTAssertTrue(g.commitEdit())
        let t = try sst(try Xlsx.write(c.book))
        XCTAssertTrue(t.containsSubstring("<rFont val=\"Arial\"/></rPr><t>R</t>"), t)
    }

    func testAFillWhileEditingGoesOnTheCell() throws {
        let c = WorkbookController()
        c.setInput("Hello", at: CellAddress("A1")!)
        c.select(CellAddress("A1")!)
        let g = try grid(c)
        g.beginEdit()
        select(g, 0 ..< 2)
        c.setStyle { $0.fill = 0xFFFF00 }
        XCTAssertEqual(c.style(at: CellAddress("A1")!).fill, 0xFFFF00)
        XCTAssertTrue(g.commitEdit())
        XCTAssertNil(c.sheet.cells[CellAddress("A1")!]?.richRuns)
    }
}
