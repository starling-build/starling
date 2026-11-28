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
        XCTAssertEqual(Set(heights(c)).count, 3, "each new shape goes over the last one, not level with it")
        XCTAssertEqual(list.map(\.name), ["Rectangle 3", "Rectangle 2", "Rectangle 1"], "the one drawn last is in front")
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

    /// The eye hides an object: it is no longer drawn, a click passes through it, the save keeps `hidden="1"`, and Show All
    /// brings every one back (one undo step each).
    func testTheEyeHidesAnObjectAndShowAllBringsItBack() throws {
        let path = NSTemporaryDirectory() + "wselpane-hide-\(getpid()).docx"
        try SelectObjectsTests.threeFloatsInOneParagraph().write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: path), title: "Test"), size: Size(1280, 800))
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        let editor = try XCTUnwrap(ui.state(RichEditableState.self))
        func drawnPictures() -> Int {
            let spy = ImageSpyCanvas(), layout = editor.layoutForTesting
            layout.paint(spy, visible: layout.pageRect(0), document: c.document, selection: nil, caret: nil)
            return spy.images
        }
        let shown = drawnPictures()
        XCTAssertGreaterThanOrEqual(shown, 3, "the three pictures are drawn")

        shell.session.onToggleSelectionPane?()
        ui.pump()
        let list = c.floatingObjects
        XCTAssertEqual(list.count, 3)
        XCTAssertFalse(list.contains { $0.hidden })
        // Hiding the selected object leaves it unselected.
        c.pickObjects([(index: list[0].index, id: list[0].id)])
        XCTAssertTrue(ui.tap(id: "wselpane.eye.0"))
        ui.pump()
        XCTAssertEqual(c.floatingObjects.map(\.hidden), [true, false, false])
        XCTAssertTrue(c.pickedObjects.isEmpty)
        XCTAssertEqual(drawnPictures(), shown - 1, "a hidden picture is not drawn")
        let k = list[0].index, id = try XCTUnwrap(list[0].id)
        XCTAssertTrue(c.document.paragraphs[k].inlineImages[id]?.sourceXML?.containsSubstring("hidden=\"1\"") == true)
        XCTAssertEqual(try reopened(c).floatingObjects.map(\.hidden), [true, false, false], "kept by a save")

        // A click on the page where it stood does not select it.
        c.selectingObjects = true
        ui.pump()
        let r = try XCTUnwrap(editor.layoutForTesting.inlineFloatRect(k, id: id).flatMap { editor.layoutForTesting.floatCanvasRect(k, $0) })
        XCTAssertTrue(editor.objectsForMarquee(from: r.center, to: r.center).isEmpty)
        c.selectingObjects = false

        // Hide All, then Show All; each one undo step.
        XCTAssertTrue(c.setAllObjectsHidden(true))
        XCTAssertEqual(c.floatingObjects.map(\.hidden), [true, true, true])
        c.undo()
        XCTAssertEqual(c.floatingObjects.map(\.hidden), [true, false, false])
        XCTAssertTrue(ui.tap(id: "wselpane.showAll"))
        ui.pump()
        XCTAssertEqual(c.floatingObjects.map(\.hidden), [false, false, false])
        XCTAssertFalse(c.document.paragraphs[k].inlineImages[id]?.sourceXML?.containsSubstring("hidden=") == true, "shown, the attribute goes")
        XCTAssertEqual(drawnPictures(), shown)
        c.undo()
        XCTAssertEqual(c.floatingObjects.map(\.hidden), [true, false, false])
    }
}

/// Counts the pictures a paint draws.
private final class ImageSpyCanvas: Canvas {
    var images = 0
    func save() {}
    func saveLayer(_ bounds: Rect?, _ paint: Paint) {}
    func restore() {}
    func restoreToCount(_ count: Int) {}
    func getSaveCount() -> Int { 1 }
    func translate(_ dx: Double, _ dy: Double) {}
    func scale(_ sx: Double, _ sy: Double?) {}
    func rotate(_ radians: Double) {}
    func skew(_ sx: Double, _ sy: Double) {}
    func transform(_ matrix4: [Double]) {}
    func getTransform() -> [Double] { [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] }
    func clipRect(_ rect: Rect, clipOp: ClipOp, doAntiAlias: Bool) {}
    func clipRRect(_ rrect: RRect, doAntiAlias: Bool) {}
    func clipRSuperellipse(_ rsuperellipse: RSuperellipse, doAntiAlias: Bool) {}
    func clipPath(_ path: Path, doAntiAlias: Bool) {}
    func getLocalClipBounds() -> Rect { Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6) }
    func getDestinationClipBounds() -> Rect { Rect.fromLTWH(-1e6, -1e6, 2e6, 2e6) }
    func drawColor(_ color: Color, _ blendMode: BlendMode) {}
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) {}
    func drawPaint(_ paint: Paint) {}
    func drawRect(_ rect: Rect, _ paint: Paint) {}
    func drawRRect(_ rrect: RRect, _ paint: Paint) {}
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) {}
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) {}
    func drawOval(_ rect: Rect, _ paint: Paint) {}
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) {}
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {}
    func drawPath(_ path: Path, _ paint: Paint) {}
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) { images += 1 }
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) { images += 1 }
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) { images += 1 }
    func drawPicture(_ picture: any FlutterSwiftBridge.Picture) {}
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) {}
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) {}
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) {}
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) {}
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) {}
}
