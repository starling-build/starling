// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A finger placing the caret or dragging a handle in an open Sheets cell gets a magnifier over the cell, as Writer's and
// Slides' text does; a mouse does not.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsEditLoupeTests: XCTestCase {
    override func setUp() { super.setUp(); SystemDisplay.update(DisplaySettings(touchFirst: true)) }
    override func tearDown() { SystemDisplay.resetForTesting(); super.tearDown() }

    private func open() throws -> (WidgetTester, WorkbookController, SheetGridState, Rect) {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        let w = SheetGrid(controller: c, zoom: 1, onEditText: { _ in }, onShortcut: { _, _ in false }, onStatus: { _ in },
                          onContextMenu: { _, _ in })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: w, title: "Test"), size: Size(1200, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        let g = try XCTUnwrap(ui.state(SheetGridState.self))
        c.select(CellAddress(row: 0, col: 0))
        g.beginEdit(replace: "hello brave new world")
        ui.pump()
        let el = try XCTUnwrap(ui.elements().first { $0.widget is SheetGrid })
        let box = try XCTUnwrap(el.findRenderObject() as? RenderBox)
        let r = g.rect(CellAddress(row: 0, col: 0))
        let tl = box.localToGlobal(Offset(r.left, r.top))
        return (ui, c, g, Rect.fromLTWH(tl.dx, tl.dy, r.width, r.height))
    }

    /// A pointer down at `a`, moved to `b` and held there while `during` runs, then lifted.
    private func hold(_ ui: WidgetTester, kind: PointerDeviceKind, from a: Offset, to b: Offset, during: () -> Void) {
        var hit: HitTestResult?
        func send(_ e: PointerEvent) {
            LastPointerKind.note(e)
            if e is PointerDownEvent { hit = HitTestResult(); _ = ui.renderView.hitTest(hit!, position: e.position) }
            guard let hit else { return }
            for entry in hit.path { entry.target.handleEvent(e.transformed(entry.transform), entry: entry) }
        }
        send(PointerDownEvent(pointer: 977, kind: kind, position: a, buttons: kPrimaryButton))
        var last = a
        for i in 1 ... 6 {
            let t = Double(i) / 6
            let p = Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t)
            send(PointerMoveEvent(pointer: 977, kind: kind, position: p, delta: p - last, buttons: kPrimaryButton))
            last = p
        }
        ui.pump()
        during()
        send(PointerUpEvent(pointer: 977, kind: kind, position: b))
        ui.pump()
    }

    func testTheMagnifierShowsWhileAFingerDragsTheCaretAndGoesWhenItLifts() throws {
        let (ui, _, g, cell) = try open()
        let y = cell.center.dy
        XCTAssertFalse(g.editLoupeShown)
        var shown = false
        hold(ui, kind: .touch, from: Offset(cell.left + 30, y), to: Offset(cell.left + 70, y)) { shown = g.editLoupeShown }
        XCTAssertTrue(shown, "the finger is placing the caret")
        XCTAssertFalse(g.editLoupeShown, "and the magnifier goes with it")
    }

    func testAMouseDragShowsNoMagnifier() throws {
        let (ui, _, g, cell) = try open()
        let y = cell.center.dy
        var shown = true
        hold(ui, kind: .mouse, from: Offset(cell.left + 30, y), to: Offset(cell.left + 70, y)) { shown = g.editLoupeShown }
        XCTAssertFalse(shown)
    }

    func testAPlainTapShowsNoMagnifier() throws {
        let (ui, _, g, cell) = try open()
        var shown = true
        let p = Offset(cell.left + 30, cell.center.dy)
        hold(ui, kind: .touch, from: p, to: p) { shown = g.editLoupeShown }
        XCTAssertFalse(shown, "a tap that does not travel only places the caret")
    }
}
