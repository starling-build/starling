// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// W-ED-4: Word's Selection Pane lists the floating objects front first, selects one from its row, renames it (kept by a
/// save) and reorders the stack by the chevrons or a drag.
final class WordSelectionPaneTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
    }

    private func reopened(_ c: RichDocumentController) throws -> RichDocumentController {
        RichDocumentController(document: try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document)
    }

    /// Front first: a shape drawn later is on top, so it leads the list.
    private func heights(_ c: RichDocumentController) -> [Int64] {
        c.floatingObjects.map { String._relativeHeight(c.document.paragraphs[$0.index].image?.sourceXML ?? "") ?? -1 }
    }

    func testThePaneListsSelectsRenamesAndReorders() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1280, 800))
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        for n in 0 ..< 3 {
            c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: TextBoxInsert.nextShapeNumber(in: c.document), page: (x, y)) }
            XCTAssertTrue(c.placePendingShape(x: 80 + Double(n) * 140, y: 200, width: 100, height: 60, at: RichPosition(paragraph: 0, offset: 0)))
        }
        let list = c.floatingObjects
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(heights(c), heights(c).sorted(by: >), "front first")
        XCTAssertFalse(list.contains { $0.name.isEmpty }, "each shape has its docPr name")

        // Opened from Home > Select > Selection Pane.
        shell.session.onToggleSelectionPane?()
        ui.pump()
        let pane = try XCTUnwrap(ui.state(WordSelectionPaneState.self))
        XCTAssertEqual(pane.objects, list)

        // A row selects its object; Shift adds another.
        XCTAssertTrue(ui.tap(id: "wselpane.row.1"))
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [list[1].index])
        c.heldModifiers = [.shift]
        XCTAssertTrue(ui.tap(id: "wselpane.row.2"))
        ui.pump()
        c.heldModifiers = []
        XCTAssertEqual(c.pickedShapeIndexes, [list[1].index, list[2].index].sorted())

        // Rename, one undo step, escaped in the markup and kept by a save.
        XCTAssertTrue(c.renameObject(at: list[0].index, "  Logo & mark "))
        XCTAssertEqual(c.floatingObjects[0].name, "Logo & mark")
        XCTAssertTrue(c.document.paragraphs[list[0].index].image?.sourceXML?.containsSubstring("name=\"Logo &amp; mark\"") == true)
        XCTAssertFalse(c.renameObject(at: list[0].index, "Logo & mark"), "unchanged")
        XCTAssertFalse(c.renameObject(at: list[0].index, "   "), "empty")
        XCTAssertEqual(try reopened(c).floatingObjects.map(\.name), c.floatingObjects.map(\.name))
        c.undo()
        XCTAssertEqual(c.floatingObjects[0].name, list[0].name)

        // A drag of the back row onto the front row puts it in front; the chevron sends it back a step.
        XCTAssertTrue(pane.drop(row: 2, onto: 0))
        ui.pump()
        XCTAssertEqual(c.floatingObjects.map(\.index), [list[2].index, list[0].index, list[1].index])
        XCTAssertEqual(heights(c), heights(c).sorted(by: >))
        XCTAssertEqual(try reopened(c).floatingObjects.map(\.index), c.floatingObjects.map(\.index), "the order is saved")
        XCTAssertTrue(ui.tap(id: "wselpane.back.0"))
        ui.pump()
        XCTAssertEqual(c.floatingObjects.map(\.index), [list[0].index, list[2].index, list[1].index])
        c.undo(); c.undo()
        XCTAssertEqual(c.floatingObjects.map(\.index), list.map(\.index))

        // Behind the text is a stack of its own, listed after the one in front; a drag does not cross over.
        XCTAssertTrue(c.setPictureWrap(at: list[0].index, .behindText))
        let after = c.floatingObjects
        XCTAssertEqual(after.last?.index, list[0].index)
        XCTAssertEqual(after.last?.behindText, true)
        ui.pump()
        XCTAssertFalse(pane.drop(row: 2, onto: 0))

        shell.session.onToggleSelectionPane?()
        ui.pump()
        XCTAssertNil(ui.state(WordSelectionPaneState.self))
    }
}
