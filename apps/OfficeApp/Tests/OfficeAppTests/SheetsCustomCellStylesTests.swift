// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FlutterSwiftBridge
import Flutter
@testable import OfficeApp

/// Cell styles of the workbook's own: New Cell Style, Modify, Delete, Merge Styles, and their round trip through xlsx.
final class SheetsCustomCellStylesTests: XCTestCase {
    private let a1 = CellAddress("A1")!, b1 = CellAddress("B1")!, c1 = CellAddress("C1")!

    private func controller() -> WorkbookController {
        let c = WorkbookController()
        c.setInput("12", at: a1)
        c.setInput("x", at: b1)
        c.setInput("y", at: c1)
        c.select(a1)
        return c
    }

    private func styles(_ data: Data) throws -> String {
        String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "xl/styles.xml" }).data, as: UTF8.self)
    }

    /// A1 is red bold, number format 0.00, right aligned.
    private func formatted() -> WorkbookController {
        let c = controller()
        c.setStyle { $0.bold = true; $0.color = 0xFF0000; $0.numberFormat = "0.00"; $0.hAlign = .right }
        return c
    }

    func testNewStyleTakesTheActiveCellsFormatting() throws {
        let c = formatted()
        XCTAssertTrue(c.newCellStyle(named: "Money", includes: [.number, .font]))
        XCTAssertEqual(c.book.cellStyleDefs.map(\.name), ["Money"])
        c.select(b1)
        c.applyCellStyle("Money")
        let s = c.style(at: b1)
        XCTAssertEqual(s.namedStyle, "Money")
        XCTAssertTrue(s.bold)
        XCTAssertEqual(s.color, 0xFF0000)
        XCTAssertEqual(s.numberFormat, "0.00")
        XCTAssertNotEqual(s.hAlign, .right, "alignment was not included")
    }

    func testTheNameMustBeNewAndNotBuiltIn() {
        let c = formatted()
        XCTAssertNotNil(c.cellStyleNameProblem(""))
        XCTAssertNotNil(c.cellStyleNameProblem("Good"))
        XCTAssertNotNil(c.cellStyleNameProblem("normal"))
        XCTAssertFalse(c.newCellStyle(named: "Good", includes: [.font]))
        XCTAssertTrue(c.newCellStyle(named: "Mine", includes: [.font]))
        XCTAssertNotNil(c.cellStyleNameProblem("mine"))
        XCTAssertFalse(c.newCellStyle(named: "MINE", includes: [.font]))
        XCTAssertEqual(c.book.cellStyleDefs.count, 1)
    }

    func testNewStyleIsOneUndoStep() {
        let c = controller()
        c.newCellStyle(named: "Plain", includes: [.font])
        XCTAssertEqual(c.style(at: a1).namedStyle, "Plain")
        c.undo()
        XCTAssertTrue(c.book.cellStyleDefs.isEmpty)
        XCTAssertNil(c.style(at: a1).namedStyle)
    }

    func testModifyFollowsEveryCellThatWearsIt() throws {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        c.select(b1); c.applyCellStyle("Money")
        // Change A1's look and fold it back into the style.
        c.select(a1)
        c.setStyle { $0.color = 0x0000FF; $0.italic = true }
        c.modifyCellStyle("Money", includes: [.number, .font, .fill], fromActiveCell: true)
        XCTAssertEqual(c.style(at: b1).color, 0x0000FF)
        XCTAssertTrue(c.style(at: b1).italic)
        XCTAssertEqual(c.book.cellStyleDefs[0].includes, [.number, .font, .fill])
        c.undo()
        XCTAssertEqual(c.style(at: b1).color, 0xFF0000)
        XCTAssertFalse(c.style(at: b1).italic)
    }

    func testDeleteReturnsCellsToNormal() {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        c.deleteCellStyle("Money")
        XCTAssertTrue(c.book.cellStyleDefs.isEmpty)
        let s = c.style(at: a1)
        XCTAssertNil(s.namedStyle)
        XCTAssertFalse(s.bold)
        XCTAssertEqual(s.hAlign, .right, "alignment was the cell's")
        c.undo()
        XCTAssertEqual(c.style(at: a1).namedStyle, "Money")
    }

    func testTheStyleSurvivesSaveAndReopen() throws {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        c.select(b1); c.applyCellStyle("Money")
        let data = try Xlsx.write(c.book)
        let x = try styles(data)
        XCTAssertTrue(x.containsSubstring("<cellStyle name=\"Money\" xfId=\"1\"/>"), x)
        XCTAssertTrue(x.containsSubstring("applyAlignment=\"0\""), "the style leaves alignment to the cell: " + x)
        let back = try Xlsx.read(data)
        XCTAssertEqual(back.cellStyleDefs.map(\.name), ["Money"])
        XCTAssertEqual(back.cellStyleDefs[0].includes, [.number, .font])
        XCTAssertEqual(back.cellStyleDefs[0].look.color, 0xFF0000)
        XCTAssertEqual(back.style(back.sheets[0].cells[b1]!.style).namedStyle, "Money")
        XCTAssertEqual(back.style(back.sheets[0].cells[a1]!.style).namedStyle, "Money")
        // Written again unchanged: the same style, once.
        let again = try styles(try Xlsx.write(back))
        XCTAssertEqual(again.components(separatedBy: "name=\"Money\"").count, 2, again)
    }

    func testAModifiedFileStyleIsRewrittenInPlace() throws {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        let first = try Xlsx.read(try Xlsx.write(c.book))
        let c2 = WorkbookController(); c2.load(first)
        c2.select(a1)
        c2.setStyle { $0.color = 0x00FF00 }
        c2.modifyCellStyle("Money", includes: [.number, .font], fromActiveCell: true)
        let back = try Xlsx.read(try Xlsx.write(c2.book))
        XCTAssertEqual(back.cellStyleDefs.count, 1)
        XCTAssertEqual(back.cellStyleDefs[0].look.color, 0x00FF00)
    }

    func testADeletedFileStyleIsNotWrittenAgain() throws {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        let first = try Xlsx.read(try Xlsx.write(c.book))
        let c2 = WorkbookController(); c2.load(first)
        c2.deleteCellStyle("Money")
        let data = try Xlsx.write(c2.book)
        XCTAssertFalse(try styles(data).containsSubstring("name=\"Money\""))
        XCTAssertTrue(try Xlsx.read(data).cellStyleDefs.isEmpty)
    }

    func testMergeBringsTheOtherBooksStylesAndSkipsNameClashes() {
        let a = formatted()
        a.newCellStyle(named: "Money", includes: [.number])
        a.newCellStyle(named: "Shared", includes: [.font])
        let b = controller()
        b.setStyle { $0.italic = true }
        b.newCellStyle(named: "Shared", includes: [.font])
        b.newCellStyle(named: "Other", includes: [.font])
        XCTAssertEqual(b.mergeCellStyles(from: a.book.cellStyleDefs), 1)
        XCTAssertEqual(b.book.cellStyleDefs.map(\.name), ["Shared", "Other", "Money"])
        XCTAssertTrue(b.book.cellStyleDef(named: "Shared")!.look.italic, "the clash keeps this book's own")
        b.undo()
        XCTAssertEqual(b.book.cellStyleDefs.map(\.name), ["Shared", "Other"])
    }

    func testTheGalleryListsCustomStylesUnderCustom() {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        XCTAssertEqual(c.book.cellStyleDefs[0].entry.group, .custom)
        XCTAssertEqual(c.book.cellStyleDefs[0].entry.style.color, 0xFF0000)
    }

    // MARK: Dialogs

    private func open(_ dialog: Widget) -> WidgetTester {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: dialog, title: "T"), size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        return ui
    }

    func testNewCellStyleDialogMakesTheStyleAndUntickedPartsStayOut() {
        let c = formatted(); var closed = 0
        let ui = open(CellStyleDialog(controller: c, modifying: nil, onClose: { closed += 1 }))
        XCTAssertTrue(ui.has(text: "Number: 0.00"), "the boxes say what the cell has")
        XCTAssertTrue(ui.tap(id: "cellstyle-name"))
        ui.type("Money")
        XCTAssertTrue(ui.tap(id: "cellstyle-number"))      // unticked
        ui.press(.enter)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(c.book.cellStyleDefs.map(\.name), ["Money"])
        XCTAssertFalse(c.book.cellStyleDefs[0].includes.contains(.number))
        XCTAssertTrue(c.book.cellStyleDefs[0].includes.contains(.font))
    }

    func testNewCellStyleDialogRefusesABuiltInName() {
        let c = formatted(); var closed = 0
        let ui = open(CellStyleDialog(controller: c, modifying: nil, onClose: { closed += 1 }))
        XCTAssertTrue(ui.tap(id: "cellstyle-name"))
        ui.type("Good")
        ui.press(.enter)
        XCTAssertEqual(closed, 0)
        XCTAssertTrue(c.book.cellStyleDefs.isEmpty)
        XCTAssertTrue(ui.texts().contains { $0.containsSubstring("built-in") })
    }

    func testModifyDialogTakesTheCellsLookOnlyWhenItWasChanged() {
        let c = formatted()
        c.newCellStyle(named: "Money", includes: [.number, .font])
        var closed = 0
        // The cell wears the style as made: nothing to take.
        var ui = open(CellStyleDialog(controller: c, modifying: "Money", onClose: { closed += 1 }))
        XCTAssertNotNil(ui.state(CellStyleDialogState.self))
        XCTAssertFalse(ui.state(CellStyleDialogState.self)!.fromCell)
        // Changed since: the box starts ticked, and OK folds the change into the style.
        c.setStyle { $0.color = 0x123456 }
        ui = open(CellStyleDialog(controller: c, modifying: "Money", onClose: { closed += 1 }))
        XCTAssertTrue(ui.state(CellStyleDialogState.self)!.fromCell)
        ui.press(.enter)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(c.book.cellStyleDef(named: "Money")?.look.color, 0x123456)
    }

    func testMergeDialogMergesTheChosenWorkbook() {
        let a = formatted()
        a.newCellStyle(named: "Money", includes: [.number])
        let b = controller(); var said: [String] = []; var closed = 0
        b.onCommand = { if case .status(let m) = $0 { said.append(m) } }
        let ui = open(MergeStylesDialog(controller: b, sources: [(name: "Prices.xlsx", defs: a.book.cellStyleDefs)], onClose: { closed += 1 }))
        XCTAssertTrue(ui.has(text: "Prices.xlsx  (1 style)"))
        XCTAssertTrue(ui.tap(id: "merge-styles-0"))
        ui.press(.enter)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(b.book.cellStyleDefs.map(\.name), ["Money"])
        XCTAssertEqual(said.last, "1 style merged")
    }

    func testMergeDialogWithNothingToTakeSaysSo() {
        let b = controller()
        let ui = open(MergeStylesDialog(controller: b, sources: [], onClose: {}))
        XCTAssertTrue(ui.texts().contains { $0.containsSubstring("No other open workbook") })
    }

    func testOtherWindowsOfferTheirStyles() {
        let here = OfficeScene(), there = OfficeScene()
        let owner = NSObject()
        let a = formatted(); a.newCellStyle(named: "Money", includes: [.number])
        there.setCellStyleSource({ ("Prices.xlsx", a.book.cellStyleDefs) }, owner: owner)
        XCTAssertEqual(OfficeScene.cellStyleSources(besides: here).map(\.name), ["Prices.xlsx"])
        XCTAssertEqual(OfficeScene.cellStyleSources(besides: there).map(\.name), [], "a window does not offer its own")
        there.setCellStyleSource(nil, owner: NSObject())
        XCTAssertNotNil(there.cellStyleSource, "another editor cannot withdraw it")
        there.setCellStyleSource(nil, owner: owner)
        XCTAssertNil(there.cellStyleSource)
    }

    /// (Set CELLSTYLES_CUSTOM_DIR to keep workbooks that carry styles of their own, new and re-edited, to open in Excel.)
    func testSampleWorkbooksForExcel() throws {
        guard let dir = ProcessInfo.processInfo.environment["CELLSTYLES_CUSTOM_DIR"] else { return }
        let c = formatted()
        c.setStyle { $0.fill = 0xFFFF99; $0.borders.top = true; $0.borders.bottom = true }
        c.newCellStyle(named: "Money", includes: [.number, .font, .fill, .border])
        c.select(b1); c.setStyle { $0.italic = true; $0.wrap = true }
        c.newCellStyle(named: "Label (mine)", includes: [.font, .alignment])
        c.select(c1); c.applyCellStyle("Money")
        let url = URL(fileURLWithPath: dir)
        let first = try Xlsx.write(c.book)
        try first.write(to: url.appendingPathComponent("custom-new.xlsx"))
        let d = WorkbookController(); d.load(try Xlsx.read(first))
        d.select(a1); d.setStyle { $0.color = 0x0000FF }
        d.modifyCellStyle("Money", includes: [.number, .font], fromActiveCell: true)
        d.deleteCellStyle("Label (mine)")
        d.select(b1); d.newCellStyle(named: "Third", includes: [.fill, .protection])
        try Xlsx.write(d.book).write(to: url.appendingPathComponent("custom-reedited.xlsx"))
    }
}
