import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// S-SH-1: the shape gallery and drawing a shape by dragging.
final class SlideInsertShapeTests: XCTestCase {
    func testTheGalleryHasPowerPointsNineGroups() {
        XCTAssertEqual(ShapeGallery.groups.map(\.name), ["Lines", "Rectangles", "Basic Shapes", "Block Arrows",
            "Equation Shapes", "Flowchart", "Stars and Banners", "Callouts", "Action Buttons"])
        XCTAssertTrue(ShapeGallery.groups.allSatisfy { !$0.presets.isEmpty })
    }

    func testEveryGalleryShapeInsertsAndSurvivesSaving() throws {
        let deck = DeckController()
        var names: [String] = []
        for g in ShapeGallery.groups { for p in g.presets {
            let s = deck.placeInsert(p, from: Offset(50, 50), to: Offset(250, 170), keepProportions: false)
            names.append(p.rawValue == "straightConnector1" ? "line" : p.rawValue); XCTAssertEqual(s.frame.width, 200, accuracy: 0.01)
            _ = deck.addSlide()
        } }
        let (state, _, _) = try Pptx.read(Pptx.write(deck))
        var back: [String] = []
        for sl in state.slides { for sh in sl.shapes { if case .geometry(let p) = sh.kind { back.append(p.rawValue) } } }
        XCTAssertEqual(back, names)
    }

    /// Every icon in the gallery draws something, so the grid flows with no blank cells.
    func testEveryGalleryShapeHasAnIcon() {
        for g in ShapeGallery.groups { for p in g.presets where !p.isLine {
            let geo = PresetGeometry.geometry(p.rawValue, width: 914_400, height: 914_400)
            XCTAssertFalse(geo?.subpaths.filter(\.stroke).isEmpty ?? true, "\(g.name): \(p.rawValue) draws nothing")
        } }
    }

    /// A drawn shape takes PowerPoint's default style: accent1 fill, an accent1
    /// shade 50% outline (so a smiley's mouth shows), saved as the style refs.
    func testANewShapeHasPowerPointsDefaultStyle() throws {
        XCTAssertEqual(DeckController.shadeLinear(Color(0xFF4472C4), 0.5).value, 0xFF2F528F)
        let deck = DeckController()
        let accent = deck.theme.accents[0]
        let s = deck.placeInsert(ShapePreset(rawValue: "smileyFace"), from: Offset(50, 50), to: Offset(250, 170), keepProportions: false)
        XCTAssertEqual(s.fill, accent)
        XCTAssertEqual(s.outline, DeckController.shadeLinear(accent, 0.5))
        let l = deck.placeInsert(.line, from: Offset(0, 300), to: Offset(200, 320), keepProportions: false)
        XCTAssertEqual(l.outline, accent)
        let data = try Pptx.write(deck)
        let xml = String(data: PptxPackage(try Zip.read(data)).parts["ppt/slides/slide1.xml"]!, encoding: .utf8)!
        XCTAssertTrue(xml.contains("<a:lnRef idx=\"2\"><a:schemeClr val=\"accent1\"><a:shade val=\"50000\"/></a:schemeClr></a:lnRef><a:fillRef idx=\"1\">"))
        XCTAssertTrue(xml.contains("<a:fontRef idx=\"minor\"><a:schemeClr val=\"lt1\"/></a:fontRef>"))
        XCTAssertTrue(xml.contains("<a:lnRef idx=\"1\"><a:schemeClr val=\"accent1\"/></a:lnRef><a:fillRef idx=\"0\">"))
        let (state, _, _) = try Pptx.read(data)
        let back = state.slides[0].shapes.first { if case .geometry(let p) = $0.kind { return p.rawValue == "smileyFace" }; return false }
        XCTAssertEqual(back?.outline, s.outline)
    }

    func testAClickDropsAnInchSquareAndUndoRemovesIt() {
        let deck = DeckController()
        let n = deck.currentSlide.shapes.count
        let s = deck.placeInsert(.rect, from: Offset(100, 100), to: Offset(101, 100), keepProportions: false)
        XCTAssertEqual(s.frame, Rect.fromLTWH(100, 100, 72, 72))
        deck.undo()
        XCTAssertEqual(deck.currentSlide.shapes.count, n)
    }

    func testShiftKeepsASquareAndLinesAreUnfilled() {
        let deck = DeckController()
        let s = deck.placeInsert(.ellipse, from: Offset(100, 100), to: Offset(300, 150), keepProportions: true)
        XCTAssertEqual(s.frame.width, s.frame.height, accuracy: 0.01)
        let l = deck.placeInsert(.line, from: Offset(0, 0), to: Offset(200, 20), keepProportions: false)
        XCTAssertNil(l.fill)
        let a = deck.placeInsert(ShapePreset(rawValue: "straightConnector1"), from: Offset(0, 0), to: Offset(100, 0), keepProportions: false)
        XCTAssertEqual(a.tailEnd?.kind, "triangle")
    }

    func testDrawingOnTheCanvasMakesTheShapeWhereTheMouseWent() throws {
        let deck = DeckController()
        let n = deck.currentSlide.shapes.count
        deck.beginInsert(.ellipse)
        let canvas = SlideCanvas(deck: deck, cache: SlideTextCache(), active: nil, onEdit: { _ in },
                                 onShortcut: { _, _ in false }, modifiers: { [] }, spellChecker: nil)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: canvas, title: "Test"))
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        ui.pump()
        let state = try XCTUnwrap(ui.state(SlideCanvasState.self))
        ui.drag(from: state.screenPoint(Offset(100, 100)), to: state.screenPoint(Offset(340, 220)), steps: 6, kind: .mouse)
        XCTAssertEqual(deck.currentSlide.shapes.count, n + 1)
        let s = try XCTUnwrap(deck.currentSlide.shapes.last)
        // The ends land on the 6 pt grid (snap is on by default): 100 goes to 102.
        XCTAssertEqual(s.frame.left, 102, accuracy: 0.001); XCTAssertEqual(s.frame.width, 240, accuracy: 1)
        XCTAssertEqual(s.frame.height, 120, accuracy: 1)
        XCTAssertNil(deck.pendingInsert)
    }

    /// With a shape picked, a drag that starts over a placeholder draws too, as on the empty slide (Mac job 121).
    func testDrawingStartsOverAPlaceholder() throws {
        let deck = DeckController()
        let ph = try XCTUnwrap(deck.currentSlide.shapes.first { $0.text != nil })
        let n = deck.currentSlide.shapes.count
        deck.beginInsert(.ellipse)
        var edited: SlideShape? = nil
        let canvas = SlideCanvas(deck: deck, cache: SlideTextCache(), active: nil, onEdit: { edited = $0 },
                                 onShortcut: { _, _ in false }, modifiers: { [] }, spellChecker: nil)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: canvas, title: "Test"))
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        ui.pump()
        let state = try XCTUnwrap(ui.state(SlideCanvasState.self))
        let c = ph.frame.center
        ui.drag(from: state.screenPoint(c), to: state.screenPoint(Offset(c.dx + 120, c.dy + 60)), steps: 6, kind: .mouse)
        XCTAssertEqual(deck.currentSlide.shapes.count, n + 1)
        XCTAssertNil(edited, "the placeholder is not typed into")
        XCTAssertFalse(deck.isSelected(ph))
        XCTAssertNil(deck.pendingInsert)
    }

    func testCtrlDrawsOutFromTheCentre() {
        let deck = DeckController()
        let s = deck.placeInsert(.rect, from: Offset(200, 200), to: Offset(260, 230), keepProportions: false, fromCentre: true)
        XCTAssertEqual(s.frame, Rect.fromLTRB(140, 170, 260, 230))
        // Ctrl+Shift: a square about the centre.
        let q = deck.placeInsert(.ellipse, from: Offset(200, 200), to: Offset(260, 220), keepProportions: true, fromCentre: true)
        XCTAssertEqual(q.frame, Rect.fromLTRB(140, 140, 260, 260))
        let l = deck.placeInsert(.line, from: Offset(100, 100), to: Offset(150, 100), keepProportions: false, fromCentre: true)
        XCTAssertEqual(l.frame.width, 100, accuracy: 0.01)
    }

    func testDrawnShapesSnapToTheGridUnlessAltIsHeld() throws {
        for alt in [false, true] {
            let deck = DeckController()
            var g = deck.grid; g.snapToGrid = true; g.spacing = 6; deck.setGrid(g)
            deck.beginInsert(.rect)
            let canvas = SlideCanvas(deck: deck, cache: SlideTextCache(), active: nil, onEdit: { _ in },
                                     onShortcut: { _, _ in false }, modifiers: { alt ? [.alt] : [] }, spellChecker: nil)
            let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: canvas, title: "Test"))
            for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
            ui.pump()
            let state = try XCTUnwrap(ui.state(SlideCanvasState.self))
            ui.drag(from: state.screenPoint(Offset(101.5, 98.5)), to: state.screenPoint(Offset(340.5, 220.5)), steps: 6, kind: .mouse)
            let f = try XCTUnwrap(deck.currentSlide.shapes.last).frame
            if alt {
                XCTAssertNotEqual(f.left.truncatingRemainder(dividingBy: 6), 0, "Alt draws off the grid")
            } else {
                for v in [f.left, f.top, f.right, f.bottom] {
                    XCTAssertEqual(v.truncatingRemainder(dividingBy: 6), 0, accuracy: 0.001, "\(f) is on the 6 pt grid")
                }
            }
        }
    }

    func testWritesThePowerPointCheckFile() throws {
        let deck = DeckController()
        var i = 0
        for g in ShapeGallery.groups { for p in g.presets {
            let col = Double(i % 8), row = Double((i / 8) % 5)
            _ = deck.placeInsert(p, from: Offset(30 + col * 112, 30 + row * 100), to: Offset(110 + col * 112, 100 + row * 100), keepProportions: false)
            i += 1
            if i % 40 == 0 { _ = deck.addSlide() }
        } }
        let dir = "/data/s/amd-6/ui-check"
        guard FileManager.default.fileExists(atPath: dir) else { return }
        try Pptx.write(deck).write(to: URL(fileURLWithPath: dir + "/shapes.pptx"))
    }
}

final class SlideShapeGridUITests: XCTestCase {
    /// Home > Shapes. With wider (Mac) fonts the ribbon can fold Home's Drawing group into one button at the
    /// tester's width: then that button opens the group first.
    private func openShapes(_ ui: WidgetTester) -> Bool {
        if ui.tap(tip: "Insert a shape") { return true }
        guard ui.tap(tip: "Drawing group") else { return false }
        ui.pump()
        return ui.tap(tip: "Insert a shape")
    }

    /// Home > Shapes is one grid panel that fits a small window; a click on an icon picks that shape.
    func testShapesGalleryIsOneGridThatFitsTheWindow() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1000, 700))
        let session = try XCTUnwrap(ui.state(SlidesShellState.self)?.session)
        var picked: [String] = []
        session.onInsertShape = { picked.append($0.rawValue) }
        XCTAssertTrue(openShapes(ui))
        let grid = try XCTUnwrap(ui.elements().first { ($0.widget.key as? ValueKey<String>)?.value == "shape-grid-panel" }?
            .findRenderObject() as? RenderBox)
        let top = grid.localToGlobal(Offset(0, 0)).dy
        XCTAssertLessThanOrEqual(top + grid.size.height, 700)
        XCTAssertTrue(ui.has(tip: "Smiley Face"))
        XCTAssertTrue(ui.tap(id: "shape-grid-smileyFace"))
        XCTAssertEqual(picked, ["smileyFace"])
        XCTAssertFalse(ui.has(id: "shape-grid-smileyFace"))
        XCTAssertFalse(ui.has(tip: "Insert a shape") && ui.has(tip: "Drawing group"), "a pick closes a folded group's popup too")
        // The shape just picked heads a Recently Used Shapes row the next time.
        XCTAssertFalse(ui.has(id: "shape-grid-recent-smileyFace"))
        ui.pump()
        XCTAssertTrue(openShapes(ui))
        XCTAssertTrue(ui.has(text: "Recently Used Shapes"))
        XCTAssertTrue(ui.tap(id: "shape-grid-recent-smileyFace"))
        XCTAssertEqual(picked, ["smileyFace", "smileyFace"])
    }
}
