// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-NT-1: a threaded comment in the Sheets grid shows as a comment card (white, its people), with a purple mark,
// never as the yellow box and red mark of a legacy note.

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

final class SheetsCommentCardTests: XCTestCase {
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

    private func rgb(_ px: [UInt8], _ w: Int, _ p: Offset) -> [UInt8] {
        let i = (Int(p.dy) * w + Int(p.dx)) * 4
        return Array(px[i ..< i + 3])
    }

    private func shown(_ add: (WorkbookController, CellAddress) -> Void) throws -> (card: [UInt8], mark: [UInt8]) {
        let w = 1280, h = 800
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(Double(w), Double(h)))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        ui.pump()
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        let box = try XCTUnwrap(grid.context?.findRenderObject() as? RenderBox)
        let b2 = CellAddress("B2")!
        let e8 = CellAddress("E8")!   // its mark is read away from the selection's frame
        add(wb, e8)
        add(wb, b2)
        ui.pump()
        let r = grid.rect(b2)
        ui.tap(at: box.localToGlobal(r.center), kind: .touch)   // a finger's tap shows the cell's note or comment
        ui.pump()
        let px = try pixels(ui, w, h)
        // Inside the box's top padding, right of any heading text.
        let card = box.localToGlobal(Offset(r.right + 8 * grid.zoom + 190, r.top + 3))
        let m = grid.rect(e8)
        let mark = box.localToGlobal(Offset(m.right - 2.5, m.top + 1.5))
        return (rgb(px, w, card), rgb(px, w, mark))
    }

    func testACommentShowsAsAWhiteCardWithAPurpleMark() throws {
        let (card, mark) = try shown { wb, a in wb.newComment("Check this total", at: a) }
        XCTAssertEqual(card, [255, 255, 255], "a comment card is white, not a note's yellow")
        XCTAssertEqual(mark, [0x8A, 0x3F, 0xC7], "a comment's mark is purple")
    }

    func testANoteStaysAYellowBoxWithARedMark() throws {
        let (card, mark) = try shown { wb, a in wb.select(a); wb.setNote("Old style", at: a) }
        XCTAssertEqual(card, [255, 255, 0xE1])
        XCTAssertEqual(mark, [0xD0, 0, 0])
    }

    func testTheCardsDateAndBadgeColour() {
        XCTAssertEqual(SheetGridState.commentWhen("2020-04-06T13:40:03.06"), "2020-04-06 13:40")
        XCTAssertNil(SheetGridState.commentWhen("yesterday"))
        XCTAssertEqual(SheetGridState.badgeColour("{A}"), SheetGridState.badgeColour("{A}"))
    }
}
