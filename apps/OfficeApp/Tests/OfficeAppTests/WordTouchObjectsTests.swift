// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// Word objects by touch on the iPad: a finger held on a picture, shape, chart or diagram selects that object (not the
/// word under it) and opens the menu a right click does; held on the selected object it opens the menu without moving it.
final class WordTouchObjectsTests: XCTestCase {
    private func settle(_ ui: WidgetTester) { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
    private func hold(_ ui: WidgetTester, _ p: Offset) {
        ui.drag(from: p, to: p, steps: 0, kind: .touch, whileHeld: { RunLoop.main.run(until: Date().addingTimeInterval(0.8)) })
    }

    /// Text, then a floating shape drawn over it, then nothing selected.
    private func page(menu: @escaping (Offset) -> Void) throws -> (WidgetTester, RichDocumentController, RichEditableState, Int) {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "one two three four five six seven")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true, pageSetup: .letter,
                                                                                                    onContextMenu: menu)),
                                        title: "T"), size: Size(1280, 800))
        settle(ui)
        c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: 1, page: (x, y)) }
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        ui.drag(from: box.localToGlobal(Offset(200, 260)), to: box.localToGlobal(Offset(340, 360)), steps: 6, kind: .touch)
        settle(ui)
        let i = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.float != nil })
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        settle(ui)
        XCTAssertNil(c.selectedImageIndex)
        return (ui, c, try XCTUnwrap(ui.state(RichEditableState.self)), i)
    }

    func testAHeldFingerOnAShapeSelectsTheShapeAndOpensTheMenu() throws {
        var opened = 0
        let (ui, c, state, i) = try page { _ in opened += 1 }
        defer { ui.dispose() }
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        hold(ui, box.localToGlobal(r.center))
        settle(ui)
        XCTAssertEqual(opened, 1, "the long press opens the menu")
        XCTAssertEqual(c.selectedImageIndex, i, "the shape is selected, not a word under it")
    }

    func testAHeldFingerOnTheSelectedShapeOpensTheMenuWithoutMovingIt() throws {
        var opened = 0
        let (ui, c, state, i) = try page { _ in opened += 1 }
        defer { ui.dispose() }
        c.selectImage(at: i)
        settle(ui)
        let before = try XCTUnwrap(c.document.paragraphs[i].image?.float)
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        hold(ui, box.localToGlobal(r.center))
        settle(ui)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(c.selectedImageIndex, i)
        XCTAssertEqual(c.document.paragraphs[i].image?.float, before, "not moved")

        // A finger that drags the selected shape still moves it, and opens no menu.
        let p = box.localToGlobal(r.center)
        ui.drag(from: p, to: Offset(p.dx + 60, p.dy + 30), steps: 6, kind: .touch)
        settle(ui)
        XCTAssertEqual(opened, 1)
        XCTAssertNotEqual(c.document.paragraphs.first { $0.image?.float != nil }?.image?.float, before, "the drag moved it")
    }

    /// The rotate knob above a selected floating shape: dragged a quarter round its centre, the shape turns 90°, one undo step.
    private func turnByKnob(touch: Bool) throws {
        if touch { SystemDisplay.update(DisplaySettings(touchFirst: true)) }
        defer { SystemDisplay.resetForTesting() }
        let (ui, c, state, i) = try page { _ in }
        defer { ui.dispose() }
        c.selectImage(at: i)
        settle(ui)
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        let knob = Offset(r.center.dx, r.top - (touch ? DisplaySettings.touchTarget : 22))
        let reach = r.center.dy - knob.dy
        // A quarter turn clockwise: from straight above the centre to straight right of it.
        let to = Offset(r.center.dx + reach, r.center.dy)
        ui.drag(from: box.localToGlobal(knob), to: box.localToGlobal(to), steps: 8, kind: touch ? .touch : .mouse)
        settle(ui)
        XCTAssertEqual(c.objectRotation(at: i), 90, accuracy: 1, "turned a quarter clockwise")
        let turned = try XCTUnwrap(c.document.paragraphs[i].image)
        XCTAssertNotNil(turned.float, "still floating, where it was")
        XCTAssertTrue(turned.sourceXML?.containsSubstring("<a:xfrm rot=\"5400000\"") == true, "its markup turned")
        let saved = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document
        let k = try XCTUnwrap(saved.paragraphs.firstIndex { $0.image?.float != nil })
        XCTAssertEqual(RichDocumentController(document: saved).objectRotation(at: k), 90, accuracy: 1, "saved with its turn")
        XCTAssertEqual(saved.paragraphs[k].image?.width ?? 0, turned.width, accuracy: 0.5, "its size kept")
        c.undo()
        XCTAssertEqual(c.objectRotation(at: i), 0, "one undo step")
    }

    func testAFingerTurnsAShapeByItsRotateKnob() throws { try turnByKnob(touch: true) }
    func testAMouseTurnsAShapeByItsRotateKnob() throws { try turnByKnob(touch: false) }
    /// The hold menu's Cut and Copy act on the selected object: copied, it pastes as a second one; cut, it goes, one undo
    /// brings it back.
    func testCopyAndCutActOnTheSelectedShape() throws {
        let (ui, c, _, i) = try page { _ in }
        defer { ui.dispose() }
        func shapes() -> Int { c.document.paragraphs.filter { $0.image?.float != nil }.count }
        c.selectImage(at: i)
        let data = try XCTUnwrap(c.copySelectionData(), "Copy has the shape to copy")
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        c.paste(data: data)
        XCTAssertEqual(shapes(), 2, "pasted, a second shape")
        c.undo()
        XCTAssertEqual(shapes(), 1)
        let j = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.float != nil })
        c.selectImage(at: j)
        XCTAssertNotNil(c.cutSelectionData(), "Cut has the shape to cut")
        XCTAssertEqual(shapes(), 0, "cut, it goes")
        c.undo()
        XCTAssertEqual(shapes(), 1, "one undo brings it back")
    }

    /// A cut or copied picture comes back whole with the plain Paste, at the caret, even when the clipboard hands it
    /// back without its text (the iPad's drops an empty string), and in the empty table cell the caret is in; a word
    /// selected is replaced by it, not just deleted.
    func testAPlainPasteBringsACutPictureBackAtTheCaretInATableCell() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "one two")]))
        c.clipboardCodec = OfficeClipboardCodec()
        c.moveTo(RichPosition(paragraph: 0, offset: 7), extend: false)
        c.paste(data: ClipboardData(text: nil, png: MediaPoster.png(video: false)))
        let pic = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image != nil })
        let id = try XCTUnwrap(c.document.paragraphs[pic].image).data
        c.selectImage(at: pic)
        let cut = try XCTUnwrap(c.cutSelectionData())
        XCTAssertTrue(c.document.paragraphs.allSatisfy { $0.image == nil }, "cut, it goes")
        // As the iPad hands it back: no text at all.
        let back = ClipboardData(text: nil, rtf: cut.rtf, html: cut.html, png: cut.png)
        c.moveTo(RichPosition(paragraph: c.document.paragraphs.count - 1, offset: 0), extend: false)
        c.insertTable(rows: 2, columns: 2)
        let cell = try XCTUnwrap(c.document.paragraphs.indices.first { c.document.paragraphs[$0].cell != nil })
        c.moveTo(RichPosition(paragraph: cell, offset: 0), extend: false)
        let where_ = c.document.paragraphs[cell].cell
        c.paste(data: back)
        let k = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image != nil }, "pasted back")
        XCTAssertEqual(c.document.paragraphs[k].image?.data, id, "the same picture")
        XCTAssertEqual(c.document.paragraphs[k].cell, where_, "in the cell the caret was in")
        XCTAssertEqual(c.selectedImageIndex, k, "and selected")
        c.undo()
        // A word selected: replaced by the picture. And a shape (no picture of its own) has text the clipboard keeps.
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        c.moveTo(RichPosition(paragraph: 0, offset: 3), extend: true)
        c.paste(data: ClipboardData(text: cut.text, png: nil))
        XCTAssertEqual(c.document.paragraphs.filter { $0.image != nil }.count, 1, "the word replaced by the picture")
        XCTAssertEqual(cut.text, RichDocumentController.objectClipText)
    }

    /// A drawn shape, an oval with no outline of its own too, gets Shape Format, not Picture Format.
    func testADrawnOvalGetsShapeFormat() throws {
        let session = OfficeSession()
        let c = session.controller
        c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "ellipse", width: w, height: h, number: 1, page: (x, y)) }
        _ = c.placePendingShape(x: 20, y: 20, width: 100, height: 60, at: RichPosition(paragraph: 0, offset: 0))
        let shape = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.float != nil })
        XCTAssertEqual(session.imageTab(at: shape), .shapeFormat)
    }

    /// Crop, Fit Picture to Width, Original Size, Change Picture and the aspect lock are a picture's menu items only:
    /// a shape, text box or SmartArt offers none of them.
    func testOnlyAPictureOffersThePictureItems() throws {
        let session = OfficeSession()
        let c = session.controller
        c.paste(data: ClipboardData(text: nil, png: MediaPoster.png(video: false)))
        let pic = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.isPNG == true })
        XCTAssertTrue(session.isPicture(at: pic))
        c.moveTo(RichPosition(paragraph: c.document.paragraphs.count - 1, offset: 0), extend: false)
        XCTAssertTrue(WordSmartArt.insert(SmartArtCatalog.layouts[0], into: c))
        XCTAssertFalse(session.isPicture(at: try XCTUnwrap(c.selectedImageIndex)), "a SmartArt")
        c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: 1, page: (x, y)) }
        _ = c.placePendingShape(x: 20, y: 20, width: 100, height: 60, at: RichPosition(paragraph: 0, offset: 0))
        let shape = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.float != nil })
        XCTAssertFalse(session.isPicture(at: shape), "a shape")
    }

    /// A turned shape's handles turn with it: the bottom-right handle, drawn where the turn carries that corner, resizes it.
    func testATurnedShapesHandlesTurnWithIt() throws {
        let (ui, c, state, i) = try page { _ in }
        defer { ui.dispose() }
        c.selectImage(at: i)
        settle(ui)
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let before = try XCTUnwrap(c.document.paragraphs[i].image).width
        _ = c.setRotation(at: i, degrees: 90)
        settle(ui)
        XCTAssertEqual(c.objectRotation(at: i), 90)
        // A quarter turn clockwise carries the bottom-right corner to the centre's left and below it.
        let corner = Offset(r.center.dx - r.height / 2, r.center.dy + r.width / 2)
        XCTAssertFalse(r.inflate(10).contains(corner), "away from the unturned frame")
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        // Dragged out along the turned diagonal: wider and taller.
        ui.drag(from: box.localToGlobal(corner), to: box.localToGlobal(Offset(corner.dx - 20, corner.dy + 20)), steps: 6, kind: .mouse)
        settle(ui)
        let k = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.float != nil })
        XCTAssertGreaterThan(try XCTUnwrap(c.document.paragraphs[k].image).width, before + 5, "resized by its turned handle")
        XCTAssertEqual(c.objectRotation(at: k), 90, "still turned")
    }

    /// A tap (finger or mouse) on a node of the selected SmartArt goes to the host, at the point in the diagram's own
    /// points, which types in that node. Touch-first (the iPad) too.
    private func tapNode(kind: PointerDeviceKind, touchFirst: Bool, layout: Int = 0) throws {
        if touchFirst { SystemDisplay.update(DisplaySettings(touchFirst: true)) }
        defer { SystemDisplay.resetForTesting() }
        WriterCharts.installHooks()
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "one two three")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true, pageSetup: .letter)),
                                        title: "T"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        c.moveTo(RichPosition(paragraph: 0, offset: 13), extend: false)
        c.insertParagraphBreak()
        XCTAssertTrue(WordSmartArt.insert(SmartArtCatalog.layouts[layout], into: c))
        settle(ui)
        let i = try XCTUnwrap(c.selectedImageIndex)
        let image = try XCTUnwrap(c.document.paragraphs[i].image)
        var nodePoint: Offset? = nil
        for y in stride(from: 4.0, to: image.height, by: 8) where nodePoint == nil {
            for x in stride(from: 4.0, to: image.width, by: 8) where WordSmartArt.node(at: Offset(x, y), index: i, in: c.document) != nil {
                nodePoint = Offset(x + 4, y + 4); break
            }
        }
        let p = try XCTUnwrap(nodePoint)
        let state = try XCTUnwrap(ui.state(RichEditableState.self))
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let scale = r.width / image.width
        var clicked: [(Int, Offset)] = []
        c.onSelectedObjectClick = { index, at in clicked.append((index, at)); return true }
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        ui.tap(at: box.localToGlobal(Offset(r.left + p.dx * scale, r.top + p.dy * scale)), kind: kind)
        settle(ui)
        XCTAssertEqual(clicked.count, 1, "the tap went to the host (\(SmartArtCatalog.layouts[layout].name))")
        XCTAssertEqual(clicked.first?.0, i)
        if let at = clicked.first?.1 {
            XCTAssertEqual(at.dx, p.dx, accuracy: 1); XCTAssertEqual(at.dy, p.dy, accuracy: 1)
            XCTAssertNotNil(WordSmartArt.node(at: at, index: i, in: c.document))
        }
        XCTAssertEqual(c.selectedImageIndex, i, "the diagram stays selected")
    }

    func testAFingerTapOnASmartArtNodeTypesInIt() throws { try tapNode(kind: .touch, touchFirst: false) }
    func testAFingerTapOnASmartArtNodeTypesInItTouchFirst() throws { try tapNode(kind: .touch, touchFirst: true) }
    func testAClickOnASmartArtNodeTypesInIt() throws { try tapNode(kind: .mouse, touchFirst: false) }
    func testAFingerTapOnEveryLayoutsNodeTypesInIt() throws {
        for k in SmartArtCatalog.layouts.indices { try tapNode(kind: .touch, touchFirst: true, layout: k) }
    }
    /// In the Word window (touch-first, as on the iPad): a finger tap on a node of a Step Process just inserted opens the
    /// Text pane on that node.
    func testAFingerTapOnANodeOpensTheTextPaneInTheWordWindow() throws {
        SystemDisplay.update(DisplaySettings(touchFirst: true))
        defer { SystemDisplay.resetForTesting() }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "T"), size: Size(1180, 820))
        defer { ui.dispose() }
        settle(ui)
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        XCTAssertTrue(WordSmartArt.insert(SmartArtCatalog.layouts[1], into: c))
        settle(ui)
        let i = try XCTUnwrap(c.selectedImageIndex)
        let image = try XCTUnwrap(c.document.paragraphs[i].image)
        var nodePoint: Offset? = nil
        for y in stride(from: 4.0, to: image.height, by: 8) where nodePoint == nil {
            for x in stride(from: 4.0, to: image.width, by: 8) where WordSmartArt.node(at: Offset(x, y), index: i, in: c.document) != nil {
                nodePoint = Offset(x + 4, y + 4); break
            }
        }
        let p = try XCTUnwrap(nodePoint)
        let element = try XCTUnwrap(ui.elements().first { ($0.widget as? RichEditable)?.controller === c })
        let state = try XCTUnwrap((element as? StatefulElement)?.state as? RichEditableState)
        let box = try XCTUnwrap(element.findRenderObject() as? RenderBox)
        let r = try XCTUnwrap(state.imageRectOnScreen(i))
        let scale = r.width / image.width
        XCTAssertFalse(ui.elements().contains { $0.widget is SmartArtTextPane })
        ui.tap(at: box.localToGlobal(Offset(r.left + p.dx * scale, r.top + p.dy * scale)), kind: .touch)
        settle(ui)
        XCTAssertTrue(ui.elements().contains { $0.widget is SmartArtTextPane }, "the Text pane opened")
        XCTAssertNotNil(shell.session.wordSmartArt?.smartArtNode, "on the node tapped")
    }
}
