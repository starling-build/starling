// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The iPad's on-screen keyboard return key ("done") in a Sheets cell: it reaches the grid as the text-input plugin's
// action, not as a key, and must do what Return does: commit the cell and choose the next one down.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsKeyboardDoneTests: XCTestCase {
    func testDoneCommitsTheCellAndMovesDown() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "T"),
                              size: Size(1024, 768))
        defer { ui.dispose() }
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.select(CellAddress("B2")!); ui.pump()
        grid.beginEdit(replace: "42"); ui.pump()
        XCTAssertTrue(grid.isEditing)
        grid.textInputPerformAction("TextInputAction.done"); ui.pump()
        XCTAssertFalse(grid.isEditing, "the cell is committed")
        XCTAssertEqual(wb.input(CellAddress("B2")!), "42")
        XCTAssertEqual(wb.active, CellAddress("B3")!, "and the next one down chosen, as Return does")
        // Not editing: done moves down too, as Return does on a chosen cell.
        grid.textInputPerformAction("TextInputAction.done"); ui.pump()
        XCTAssertEqual(wb.active, CellAddress("B4")!)
    }

    private func pixels(_ tester: WidgetTester, _ w: Int, _ h: Int) throws -> [UInt8] {
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, Double(w), Double(h)))
        func walk(_ layer: Layer) {
            if let p = layer as? PictureLayer, let pic = p.picture { canvas.drawPicture(pic); return }
            guard let c = layer as? ContainerLayer else { return }
            canvas.save()
            if let t = c as? TransformLayer, let m = t.transform { canvas.transform(m.storage) }
            if let l = c as? LeaderLayer { canvas.translate(l.offset.dx, l.offset.dy) }
            if let o = c as? OpacityLayer { canvas.translate(o.offset.dx, o.offset.dy) }
            if let r = c as? ClipRRectLayer, let rr = r.clipRRect { canvas.clipRRect(rr) }
            if let r = c as? ClipRectLayer, let rect = r.clipRect { canvas.clipRect(rect) }
            var child = c.firstChild
            while let k = child { walk(k); child = k.nextSibling }
            canvas.restore()
        }
        if let root = tester.renderView.layer { walk(root) }
        let image = try XCTUnwrap(recorder.endRecording().toImageSync(width: w, height: h))
        return [UInt8](try image.toByteData(format: .rawRgba))
    }

    /// Typed on the iPad's letters keyboard and done: the committed text is drawn in its cell in the next frame.
    func testDoneOnATextCellDrawsItsText() throws {
        let w = 1024, h = 768
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "T"),
                              size: Size(Double(w), Double(h)))
        defer { ui.dispose() }
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let box = try XCTUnwrap(grid.context?.findRenderObject() as? RenderBox)
        let b2 = CellAddress("B2")!
        ui.pump()
        ui.tap(at: box.localToGlobal(grid.rect(b2).center), kind: .touch); ui.pump()
        grid.textInputValue = TextEditingValue(text: "W", selection: TextSelection(offset: 1)); ui.pump()
        grid.textInputValue = TextEditingValue(text: "WWWW", selection: TextSelection(offset: 4)); ui.pump()
        grid.textInputPerformAction("TextInputAction.done")
        // The keyboard's stale copy of the committed text, sent back: it must not reopen a cell (which hid the text).
        grid.textInputValue = TextEditingValue(text: "WWWW", selection: TextSelection(offset: 4))
        ui.pump()
        XCTAssertFalse(grid.isEditing)
        let px = try pixels(ui, w, h)
        let r = grid.rect(b2)
        var ink = 0
        for y in Int(r.top) + 2 ..< Int(r.bottom) - 2 { for x in Int(r.left) + 2 ..< Int(r.right) - 2 {
            let p = box.localToGlobal(Offset(Double(x), Double(y)))
            let i = (Int(p.dy) * w + Int(p.dx)) * 4
            if px[i] < 120 && px[i + 1] < 120 && px[i + 2] < 120 { ink += 1 }
        } }
        XCTAssertGreaterThan(ink, 10, "the committed text is drawn")
    }
}
