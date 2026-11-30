// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A finger held still on a chart or picture in Sheets opens its menu (the touch stand-in for a right click, which is where
// Duplicate and Delete are), as it does on a cell, a header and a Slides shape.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsDrawingHoldTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    private func open(_ opened: @escaping (GridMenuArea) -> Void) throws -> (WidgetTester, WorkbookController, SheetGridState) {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        let w = SheetGrid(controller: c, zoom: 1, onEditText: { _ in }, onShortcut: { _, _ in false }, onStatus: { _ in },
                          onContextMenu: { _, area in opened(area) })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: w, title: "Test"), size: Size(1200, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        return (ui, c, try XCTUnwrap(ui.state(SheetGridState.self)))
    }

    private func centre(_ ui: WidgetTester, _ g: SheetGridState, _ c: WorkbookController) throws -> Offset {
        let r = g.drawingRect(c.sheet.drawings[0].anchor)
        let el = try XCTUnwrap(ui.elements().first { $0.widget is SheetGrid })
        let box = try XCTUnwrap(el.findRenderObject() as? RenderBox)
        return box.localToGlobal(Offset((r.left + r.right) / 2, (r.top + r.bottom) / 2))
    }

    func testAHoldOnAPictureNotYetSelectedOpensItsMenuAndSelectsIt() throws {
        var opened: [GridMenuArea] = []
        let (ui, c, g) = try open { opened.append($0) }
        XCTAssertTrue(c.insertPicture(name: "a.png", data: png, width: 200, height: 100))
        c.selectedDrawing = nil
        ui.pump()
        let p = try centre(ui, g, c)
        ui.drag(from: p, to: p, steps: 0, kind: .touch, whileHeld: { RunLoop.main.run(until: Date().addingTimeInterval(0.8)) })
        XCTAssertEqual(opened, [.drawing(0)])
        XCTAssertEqual(c.selectedDrawing, 0)
    }

    func testAHoldOnTheSelectedPictureOpensItsMenuAndDoesNotMoveIt() throws {
        var opened: [GridMenuArea] = []
        let (ui, c, g) = try open { opened.append($0) }
        XCTAssertTrue(c.insertPicture(name: "a.png", data: png, width: 200, height: 100))
        ui.pump()
        let was = c.sheet.drawings[0].anchor
        let p = try centre(ui, g, c)
        ui.drag(from: p, to: p, steps: 0, kind: .touch, whileHeld: { RunLoop.main.run(until: Date().addingTimeInterval(0.8)) })
        XCTAssertEqual(opened, [.drawing(0)])
        XCTAssertEqual(c.sheet.drawings[0].anchor, was)
    }

    func testAQuickTapOpensNoMenu() throws {
        var opened: [GridMenuArea] = []
        let (ui, c, g) = try open { opened.append($0) }
        XCTAssertTrue(c.insertPicture(name: "a.png", data: png, width: 200, height: 100))
        ui.pump()
        let p = try centre(ui, g, c)
        ui.tap(at: p, kind: .touch)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertTrue(opened.isEmpty)
    }
}
