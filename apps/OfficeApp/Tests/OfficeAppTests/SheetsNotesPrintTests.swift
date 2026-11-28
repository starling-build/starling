// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Page Setup > Sheet > Comments and notes: None / At end of sheet / As displayed (lab xnt2, Excel's prints).

import XCTest
@testable import OfficeApp
import Flutter
import FlutterSwiftBridge

final class SheetsNotesPrintTests: XCTestCase {
    private func a(_ s: String) -> CellAddress { CellAddress(s)! }

    func testTheSettingSurvivesSaveAndNoneRemovesIt() throws {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        XCTAssertEqual(SheetPrintSetup.read(c.sheet).notes, NotesPrint.none)
        c.setPageSetup(PageSetupChange(notes: .atEnd))
        var back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(SheetPrintSetup.read(back.sheets[0]).notes, .atEnd)
        c.setPageSetup(PageSetupChange(notes: .asDisplayed))
        back = try Xlsx.read(try Xlsx.write(c.book))
        XCTAssertEqual(SheetPrintSetup.read(back.sheets[0]).notes, .asDisplayed)
        c.setPageSetup(PageSetupChange(notes: NotesPrint.none))
        let xml = String(decoding: try Xlsx.write(c.book), as: UTF8.self)
        XCTAssertFalse(xml.containsSubstring("cellComments"))
        XCTAssertEqual(SheetPrintSetup.read(try Xlsx.read(try Xlsx.write(c.book)).sheets[0]).notes, NotesPrint.none)
    }

    func testTheFormCarriesTheChoice() {
        var s = SheetPrintSetup()
        s.notes = .asDisplayed
        var f = PageSetupForm(s, paper: 9)
        XCTAssertEqual(f.notes, .asDisplayed)
        f.notes = .atEnd
        XCTAssertEqual(f.change().0?.notes, .atEnd)
        XCTAssertEqual(NotesPrint.allCases.map(\.label), ["None", "At end of sheet", "As displayed on sheet"])
    }

    func testTheBoxIsTheFilesUntilTheNoteMoves() {
        let anchor = NotesXML.anchor([2, 15, 0, 10, 4, 15, 4, 4])
        XCTAssertNotNil(anchor)
        XCTAssertNil(NotesXML.anchor([2, 15, -1, 10, 4, 15, 4, 4]))
        XCTAssertNil(NotesXML.anchor([1, 2, 3]))
        var n = SheetNote(origin: a("B2"), at: a("B2"), author: "Ada", text: "Ada:\nNote on B2")
        n.anchor = anchor
        XCTAssertEqual(n.box, anchor)
        n.at = a("D6")                                    // moved: Excel's place for a new note
        XCTAssertEqual(n.box, NotesXML.anchor([4, 15, 4, 10, 6, 15, 8, 4]))
        n.at = nil
        XCTAssertNil(n.box)
    }

    func testTheHeadingLineIsBold() {
        let n = SheetNote(origin: nil, at: a("A1"), author: "Ada", text: "Ada:\r\nfirst\nsecond")
        let l = SheetGridState.noteLines(n)
        XCTAssertEqual(l.map(\.text), ["Ada:", "first", "second"])
        XCTAssertEqual(l.map(\.bold), [true, false, false])
        XCTAssertEqual(SheetGridState.noteLines(SheetNote(origin: nil, at: a("A1"), author: "", text: "x")).map(\.bold), [false])
    }

    /// In the shell: At end of sheet adds a page listing every note (hidden ones too) in reading order;
    /// None and As displayed keep the sheet's own page count.
    func testAtEndAddsANotesPage() async {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"), size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        guard let shell = ui.state(SheetsShellState.self), let grid = shell._grid else { return XCTFail("no shell") }
        let wb = shell.wb
        wb.setInputs([(a("A1"), "x")])
        wb.setNote("on D6", at: a("D6"))
        wb.setNote("on B2", at: a("B2"))
        ui.pump()
        func pages(_ p: NotesPrint) async -> Int {
            wb.setPageSetup(PageSetupChange(notes: p))
            let n = SheetJobBox(0)
            _ = await grid.writePdf(to: "", title: "", countOnly: n)
            return n.value
        }
        let none = await pages(NotesPrint.none)
        let shown = await pages(.asDisplayed)
        let atEnd = await pages(.atEnd)
        XCTAssertEqual(shown, none)
        XCTAssertEqual(atEnd, none + 1)
        let list = grid._noteSheetPages(wb.sheet, setup: SheetPrintSetup.read(wb.sheet), pitch: 14.52)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].filter { $0.label == "Cell:" }.map(\.text), ["B2", "D6"])
        XCTAssertEqual(list[0].first { $0.label == "Comment:" }.map { $0.text.isEmpty }, false)
    }

    func testANoteNeverSplitsAcrossPages() {
        let ws = Worksheet(name: "S")
        for r in 0..<30 { ws.notes.append(SheetNote(origin: nil, at: CellAddress(row: r, col: 0), author: "", text: "one\ntwo\nthree")) }
        var s = SheetPrintSetup()
        s.top = 0; s.bottom = 0
        let pitch = s.pageSize.height / 10                  // ten lines a page: two notes (4 lines + a blank) each
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"), size: Size(800, 600))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        guard let grid = ui.state(SheetsShellState.self)?._grid else { return XCTFail("no shell") }
        let pages = grid._noteSheetPages(ws, setup: s, pitch: pitch)
        XCTAssertEqual(pages.count, 15)
        for p in pages { XCTAssertEqual(p.filter { $0.label == "Cell:" }.count, 2); XCTAssertLessThanOrEqual(p.count, 10) }
    }

    /// In the Sheets window at the Mac driver's size: Layout > Page Setup, the Comments and notes list, At end of sheet, OK.
    /// SCREEN_MARKS_DIR writes the marks the Mac script (lab/xnt2/xnt2.script) clicks.
    func testCommentsAndNotesInTheDialog() throws {
        let size = Size(1440, 932)
        let path = NSTemporaryDirectory() + "xnt2-ui-\(getpid()).xlsx"
        try Xlsx.write(Workbook()).write(to: URL(fileURLWithPath: path))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SheetsShell(initialPath: path, onSwitch: { _, _ in }), title: "Test"), size: size)
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let shell = try XCTUnwrap(ui.state(SheetsShellState.self))
        var lines = ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "Layout")); ui.pump()
        lines += ["# Layout tab"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "Page Setup")); ui.pump()
        lines += ["# Page Setup open"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        var at = try XCTUnwrap(ui.centre(id: "pagesetup-notes"))
        var turns = 0
        let ok = try XCTUnwrap(ui.centre(ofText: "OK"))
        while at.dy > ok.dy - 40, turns < 20 {                 // below the dialog's fold: wheel it up
            ui.scroll(at: Offset(540, size.height / 2), delta: Offset(0, 100)); ui.pump(); turns += 1
            at = try XCTUnwrap(ui.centre(id: "pagesetup-notes"))
        }
        lines.append("# wheel turns of 100 at 540, 466 (inside the dialog, left of its boxes): \(turns)")
        lines.append("combo\tComments and notes\t\(at.dx) \(at.dy)\t0 0")
        ui.tap(at: at); ui.pump()
        lines += ["# list open"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "At end of sheet")); ui.pump()
        lines += ["# At end of sheet picked"] + ScreenMarks.lines(root: ui.elements().first, view: size)
        XCTAssertTrue(ui.tap(text: "OK")); ui.pump()
        XCTAssertEqual(SheetPrintSetup.read(shell.wb.sheet).notes, .atEnd)
        if let dir = ProcessInfo.processInfo.environment["SCREEN_MARKS_DIR"], !dir.isEmpty {
            FileManager.default.createFile(atPath: dir + "/sheets-notes-print-1440x932.txt", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
        }
    }
}
