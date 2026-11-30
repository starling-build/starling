// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import Foundation
@testable import OfficeApp

/// SmartArt edited as content: a node's text typed over, nodes added and moved in the outline. Each edit goes
/// into the diagram's data part, which is what PowerPoint lays the diagram out from.
final class SmartArtEditTests: XCTestCase {
    private func open(_ name: String) throws -> (DeckController, SlideShape) {
        let path = "/data/corpus-cache/test/corpus/pptx/decks/" + name
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { throw XCTSkip("no corpus cache") }
        let (state, theme, pkg) = try Pptx.read(data)
        let deck = DeckController()
        deck.load(state, theme: theme, package: pkg)
        let shape = try XCTUnwrap(deck.slides[0].shapes.first { $0.opaque?.diagram != nil })
        return (deck, shape)
    }

    private func parts(_ data: Data) throws -> [String: Data] {
        Dictionary(try Zip.read(data).map { ($0.name, $0.data) }, uniquingKeysWith: { a, _ in a })
    }

    private func texts(_ xml: Data?) -> [String] {
        guard let xml, let root = XNode.parse(xml) else { return [] }
        return root.descendants("a:t").map(\.text)
    }

    func testTheOutlineIsTheDiagramsNodes() throws {
        let (_, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        let lines = try XCTUnwrap(shape.opaque?.diagram).outline
        XCTAssertEqual(lines.map(\.text), [["Topic A"], ["Detail One"], ["Detail Two"], ["Topic B"], ["Detail Three"], ["Detail Four"]])
        XCTAssertEqual(lines.map(\.depth), [0, 1, 1, 0, 1, 1])
    }

    func testEachNodeCanBeFoundWhereItIsDrawn() throws {
        let (_, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        let doc = try XCTUnwrap(shape.opaque?.diagram)
        let topicA = doc.outline[0].id
        let hit = try XCTUnwrap(doc.hits.first { $0.point == topicA })
        XCTAssertEqual(doc.point(at: hit.rect.center), topicA)
        let hit_ = Set(doc.hits.map(\.point)), nodes = Set(doc.outline.map(\.id))
        XCTAssertEqual(hit_.subtracting(nodes), [], "drawn but no node")
        XCTAssertEqual(nodes.subtracting(hit_).map { id in doc.outline.first { $0.id == id }!.text.joined() }, [], "node not drawn")
    }

    /// The same deck saves to the same bytes every time: a kept diagram's links (dm, lo, qs, cs) went into the
    /// slide's rels in whatever order the attribute table gave them, so 72 corpus decks saved differently each run.
    func testAKeptDiagramSavesTheSameRelsEachTime() throws {
        let (deck, _) = try open("SmartArt.pptx")
        let first = try XCTUnwrap(try parts(try Pptx.write(deck))["ppt/slides/_rels/slide1.xml.rels"])
        for _ in 0 ..< 12 { XCTAssertEqual(try parts(try Pptx.write(deck))["ppt/slides/_rels/slide1.xml.rels"], first) }
    }

    func testTypingIntoANodeIsSavedInTheDiagramsData() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        let id = try XCTUnwrap(shape.opaque?.diagram?.outline.first?.id)
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(id, ["Subject A"]) })
        // Drawn with the new text at once.
        XCTAssertTrue(shape.rendered.contains { $0.text?.document.plainText() == "Subject A" })
        XCTAssertFalse(shape.rendered.contains { $0.text?.document.plainText() == "Topic A" })
        let saved = try Pptx.write(deck)
        let p = try parts(saved)
        XCTAssertEqual(texts(p["ppt/diagrams/data1.xml"]).first, "Subject A")
        XCTAssertFalse(texts(p["ppt/diagrams/data1.xml"]).contains("Topic A"))
        // The drawing PowerPoint keeps beside the data says the same.
        XCTAssertTrue(texts(p["ppt/diagrams/drawing1.xml"]).contains("Subject A"))
        XCTAssertFalse(texts(p["ppt/diagrams/drawing1.xml"]).contains("Topic A"))
        // Read back, the node says it.
        let (state, theme, pkg) = try Pptx.read(saved)
        let again = DeckController()
        again.load(state, theme: theme, package: pkg)
        let back = try XCTUnwrap(again.slides[0].shapes.first { $0.opaque?.diagram != nil })
        XCTAssertEqual(back.opaque?.diagram?.outline.first?.text, ["Subject A"])
        // One undo step brings the old text back.
        deck.undo()
        XCTAssertEqual(shape.opaque?.diagram?.outline.first?.text, ["Topic A"])
        XCTAssertTrue(shape.rendered.contains { $0.text?.document.plainText() == "Topic A" })
    }

    func testABoxShowingTwoNodesKeepsTheOneNotEdited() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        let id = try XCTUnwrap(shape.opaque?.diagram?.outline[1].id)
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(id, ["First detail"]) })
        let drawing = try XCTUnwrap(shape.opaque?.diagram?.drawing)
        let said = texts(Data(drawing.utf8))
        XCTAssertTrue(said.contains("First detail"))
        XCTAssertTrue(said.contains("Detail Two"))
        XCTAssertTrue(shape.rendered.contains { ($0.text?.document.plainText() ?? "").containsSubstring("Detail Two") })
    }

    func testANodeAddedAndDemotedIsSavedAsTheNewHierarchy() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        // Enter at the end of "Detail Two", then Tab: a third detail under Topic A... and a Topic C after Topic B.
        XCTAssertTrue(deck.editSmartArt(shape) { m in
            var lines = m.outline
            let n = m.addNode(["Detail Two and a half"])
            lines = SmartArtOutline.after(lines, 2, id: n)
            let c = m.addNode(["Topic C"])
            lines = SmartArtOutline.after(lines, 4, id: c)
            m.apply(lines)
        })
        let doc = try XCTUnwrap(shape.opaque?.diagram)
        XCTAssertEqual(doc.outline.map { $0.text.joined() },
                       ["Topic A", "Detail One", "Detail Two", "Detail Two and a half", "Topic B", "Detail Three", "Detail Four", "Topic C"])
        XCTAssertEqual(doc.outline.map(\.depth), [0, 1, 1, 1, 0, 1, 1, 0])
        XCTAssertNil(doc.drawing)
        XCTAssertTrue(shape.rendered.contains { $0.text?.document.plainText() == "Topic C" })
        let saved = try Pptx.write(deck)
        let p = try parts(saved)
        // The data no longer names a drawing, and the stale drawing is not written.
        let data = try XCTUnwrap(p["ppt/diagrams/data1.xml"])
        XCTAssertNotNil(XNode.parse(data))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).containsSubstring("dataModelExt"))
        XCTAssertFalse(p.keys.contains { $0.hasPrefix("ppt/diagrams/drawing") })
        let rels = String(decoding: try XCTUnwrap(p["ppt/slides/_rels/slide1.xml.rels"]), as: UTF8.self)
        XCTAssertFalse(rels.containsSubstring("diagramDrawing"))
        let (state, theme, pkg) = try Pptx.read(saved)
        let again = DeckController()
        again.load(state, theme: theme, package: pkg)
        let back = try XCTUnwrap(again.slides[0].shapes.first { $0.opaque?.diagram != nil })
        XCTAssertEqual(back.opaque?.diagram?.outline.map(\.depth), [0, 1, 1, 1, 0, 1, 1, 0])
        XCTAssertEqual(back.opaque?.diagram?.outline.last?.text, ["Topic C"])
    }

    func testRemovingANodeTakesItsConnectionsWithIt() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        let gone = try XCTUnwrap(shape.opaque?.diagram?.outline[1].id)
        XCTAssertTrue(deck.editSmartArt(shape) { m in m.apply(SmartArtOutline.remove(m.outline, 1)) })
        let data = try XCTUnwrap(shape.opaque?.diagram?.data)
        XCTAssertFalse(data.containsSubstring(gone))
        XCTAssertEqual(shape.opaque?.diagram?.outline.map { $0.text.joined() },
                       ["Topic A", "Detail Two", "Topic B", "Detail Three", "Detail Four"])
    }

    /// The Text pane's keys: Enter after "Topic A" starts a new line at its level (the details now under it), Tab
    /// indents it, Backspace on it empty deletes it, and the outline is as it was.
    func testTextPaneKeys() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        func press(_ k: FluentTextBoxKey, shift: Bool = false, _ i: Int, _ text: String) -> Int? {
            let lines = shape.opaque!.diagram!.outline
            guard let a = SmartArtTextKeys.action(k, shift: shift, line: i, text: text, lines: lines) else { return nil }
            if let e = a.edit { let ok = deck.editSmartArt(shape, e); XCTAssertTrue(ok) }
            return a.focus
        }
        func depths() -> [Int] { shape.opaque!.diagram!.outline.map(\.depth) }
        XCTAssertEqual(press(.enter, 0, "Topic A"), 1)
        XCTAssertEqual(depths(), [0, 0, 1, 1, 0, 1, 1])
        XCTAssertEqual(shape.opaque!.diagram!.outline[1].text.joined(), "")
        let new = shape.opaque!.diagram!.outline[1].id
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(new, ["Overview"]) })
        XCTAssertEqual(press(.tab, 1, "Overview"), 1)
        XCTAssertEqual(depths(), [0, 1, 2, 2, 0, 1, 1])
        XCTAssertEqual(press(.tab, shift: true, 1, "Overview"), 1)
        XCTAssertEqual(depths(), [0, 0, 1, 1, 0, 1, 1])
        // Backspace inside text is the box's own; on an empty line it deletes the node.
        XCTAssertNil(press(.backspace, 1, "Overview"))
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(new, [""]) })
        XCTAssertEqual(press(.backspace, 1, ""), 0)
        XCTAssertEqual(shape.opaque!.diagram!.outline.map { $0.text.joined() },
                       ["Topic A", "Detail One", "Detail Two", "Topic B", "Detail Three", "Detail Four"])
        XCTAssertEqual(depths(), [0, 1, 1, 0, 1, 1])
        XCTAssertTrue(shape.rendered.contains { $0.text?.document.plainText() == "Topic B" })
        XCTAssertNil(press(.up, 0, "Topic A"))
        XCTAssertEqual(press(.down, 0, "Topic A"), 1)
    }

    func testOutlineMoves() {
        func l(_ d: [Int]) -> [SmartArtLine] { d.enumerated().map { SmartArtLine(id: "\($0.offset)", depth: $0.element, text: [""]) } }
        let base = l([0, 1, 1, 0, 1])
        XCTAssertEqual(SmartArtOutline.demote(base, 2)?.map(\.depth), [0, 1, 2, 0, 1])
        XCTAssertNil(SmartArtOutline.demote(base, 0))
        XCTAssertEqual(SmartArtOutline.demote(base, 3)?.map(\.depth), [0, 1, 1, 1, 2])
        XCTAssertEqual(SmartArtOutline.promote(base, 1)?.map(\.depth), [0, 0, 1, 0, 1])
        XCTAssertEqual(SmartArtOutline.above(base, 3, id: "n").map(\.id), ["0", "1", "2", "n", "3", "4"])
        XCTAssertEqual(SmartArtOutline.above(base, 3, id: "n").map(\.depth), [0, 1, 1, 0, 1, 2])
        XCTAssertEqual(SmartArtOutline.below(base, 0, id: "n").map(\.id), ["0", "n", "1", "2", "3", "4"])
        XCTAssertEqual(SmartArtOutline.after(base, 0, id: "n").map(\.id), ["0", "1", "2", "n", "3", "4"])
        XCTAssertEqual(SmartArtOutline.move(base, 3, up: true)?.map(\.id), ["3", "4", "0", "1", "2"])
        XCTAssertEqual(SmartArtOutline.move(base, 1, up: false)?.map(\.id), ["0", "2", "1", "3", "4"])
    }

    /// The canvas paints a SmartArt with its node text (the slide's own boxes are typed into on top; a diagram's are not).
    func testTheCanvasDrawsTheNodeText() throws {
        let (_, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        let spy = TextSpyCanvas()
        ShapePainter(shape: shape, px: 1, revision: 0, cache: SlideTextCache(), theme: DeckTheme()).paint(spy, Size(960, 540))
        XCTAssertGreaterThanOrEqual(spy.paragraphs, 6)
    }

    /// In the Text pane Tab indents the line and Shift+Tab brings it back, instead of moving to the next line.
    func testTabInThePaneIndentsTheLine() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        deck.selectShapes([shape])
        let id = try XCTUnwrap(shape.opaque?.diagram?.outline[2].id)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SmartArtTextPane(host: deck, focus: id + "#1", onClose: {}), title: "T"),
                              size: Size(1280, 800))
        defer { ui.dispose() }
        ui.pump()
        ui.press(.tab)
        XCTAssertEqual(shape.opaque!.diagram!.outline.map(\.depth), [0, 1, 2, 0, 1, 1])
        ui.press(.tab, shift: true)
        XCTAssertEqual(shape.opaque!.diagram!.outline.map(\.depth), [0, 1, 1, 0, 1, 1])
    }


    /// SmartArt Design: Add Shape After/Before/Above/Below beside the node the user is on, the new node then the
    /// current one; with none, after the last top-level shape. Each is one undo step.
    func testDesignTabAddsShapesBesideTheCurrentNode() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        deck.selectShapes([shape])
        func texts() -> [String] { shape.opaque!.diagram!.outline.map { $0.text.joined() } }
        func depths() -> [Int] { shape.opaque!.diagram!.outline.map(\.depth) }
        XCTAssertTrue(deck.smartArtAddShape(.after))
        XCTAssertEqual(texts(), ["Topic A", "Detail One", "Detail Two", "Topic B", "Detail Three", "Detail Four", ""])
        XCTAssertEqual(deck.smartArtNode, shape.opaque!.diagram!.outline.last?.id)
        deck.undo()
        XCTAssertEqual(texts().count, 6)
        deck.smartArtNode = shape.opaque!.diagram!.outline[1].id      // Detail One
        XCTAssertTrue(deck.smartArtAddShape(.before))
        XCTAssertEqual(texts(), ["Topic A", "", "Detail One", "Detail Two", "Topic B", "Detail Three", "Detail Four"])
        XCTAssertEqual(depths(), [0, 1, 1, 1, 0, 1, 1])
        deck.undo()
        deck.smartArtNode = shape.opaque!.diagram!.outline[3].id      // Topic B
        XCTAssertTrue(deck.smartArtAddShape(.below))
        XCTAssertEqual(depths(), [0, 1, 1, 0, 1, 1, 1])
        XCTAssertEqual(texts()[4], "")
        deck.undo()
        deck.smartArtNode = shape.opaque!.diagram!.outline[3].id
        XCTAssertTrue(deck.smartArtAddShape(.above))
        XCTAssertEqual(depths(), [0, 1, 1, 0, 1, 2, 2])
        XCTAssertEqual(texts()[3], "")
    }

    /// Promote, Demote, Move Up and Move Down take the node's branch with it, and are greyed where they cannot act.
    func testDesignTabMovesTheCurrentNode() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        deck.selectShapes([shape])
        func texts() -> [String] { shape.opaque!.diagram!.outline.map { $0.text.joined() } }
        func depths() -> [Int] { shape.opaque!.diagram!.outline.map(\.depth) }
        deck.smartArtNode = shape.opaque!.diagram!.outline[3].id      // Topic B
        XCTAssertFalse(deck.smartArtCanMove(.promote))
        XCTAssertFalse(deck.smartArtCanMove(.down))
        XCTAssertTrue(deck.smartArtMove(.up))
        XCTAssertEqual(texts(), ["Topic B", "Detail Three", "Detail Four", "Topic A", "Detail One", "Detail Two"])
        XCTAssertTrue(deck.smartArtMove(.down))
        XCTAssertEqual(texts()[3], "Topic B")
        deck.smartArtNode = shape.opaque!.diagram!.outline[2].id      // Detail Two
        XCTAssertTrue(deck.smartArtMove(.demote))
        XCTAssertEqual(depths(), [0, 1, 2, 0, 1, 1])
        XCTAssertTrue(deck.smartArtMove(.promote))
        XCTAssertTrue(deck.smartArtMove(.promote))
        XCTAssertEqual(depths(), [0, 1, 0, 0, 1, 1])
        XCTAssertEqual(texts(), ["Topic A", "Detail One", "Detail Two", "Topic B", "Detail Three", "Detail Four"])
    }

    /// A structural edit lays the diagram out again from its layout, and the arrows' detail lines keep the bullets
    /// PowerPoint drew them with: hProcess6 draws them in the arrow (bullets on) though the text box over it, a hidden
    /// shape, does not switch bullets on itself.
    func testARelayoutKeepsTheBulletsOfTheShapeTheTextIsDrawnIn() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        // (One chained flatMap/filter/map made the compiler give up on the expression, "unable to type-check in
        // reasonable time", and so on the whole OfficeApp test target on the Mac: plain loops, same list.)
        func bulleted() -> [String] {
            var found: [String] = []
            for piece in shape.opaque!.rendering {
                for paragraph in piece.text?.paragraphs ?? [] where paragraph.style.list == .bullet {
                    found.append(paragraph.text)
                }
            }
            return found
        }
        XCTAssertEqual(bulleted(), ["Detail One", "Detail Two", "Detail Three", "Detail Four"])
        deck.selectShapes([shape])
        deck.smartArtNode = shape.opaque!.diagram!.outline[2].id      // Detail Two
        XCTAssertTrue(deck.smartArtMove(.demote))
        XCTAssertTrue(deck.smartArtMove(.promote))
        XCTAssertNil(shape.opaque!.diagram!.drawing)                   // laid out again, not the file's drawing
        XCTAssertEqual(bulleted(), ["Detail One", "Detail Two", "Detail Three", "Detail Four"])
    }

    /// Change Colors: the graphic is drawn afresh in the scheme picked, which is saved as the diagram's colours part
    /// and kept through later edits; one undo step puts the file's colours back.
    func testChangeColorsRecoloursTheGraphicAndIsSaved() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        func fills() -> Set<Color> { Set(shape.opaque!.rendering.compactMap { $0.fill }) }
        let accent2 = deck.theme.accents[1]
        let before = fills()
        XCTAssertFalse(before.contains(accent2))
        deck.selectShapes([shape])
        XCTAssertNil(deck.smartArtColors)
        let scheme = try XCTUnwrap(SmartArtCatalog.colors.first { $0.id == "accent2" })
        XCTAssertTrue(deck.setSmartArtColors(scheme))
        XCTAssertEqual(deck.smartArtColors, scheme)
        XCTAssertNil(shape.opaque!.diagram!.drawing)
        XCTAssertTrue(fills().contains(accent2), "\(fills())")
        // A node typed into afterwards keeps the new colours.
        let id = shape.opaque!.diagram!.outline[0].id
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(id, ["Subject A"]) })
        XCTAssertTrue(fills().contains(accent2))
        // Saved: the colours part is the scheme's, the data names it, PowerPoint's old drawing is gone.
        let saved = try Pptx.write(deck)
        let p = try parts(saved)
        let colors = String(decoding: try XCTUnwrap(p["ppt/diagrams/colors1.xml"]), as: UTF8.self)
        XCTAssertTrue(colors.containsSubstring(scheme.uniqueId))
        XCTAssertTrue(String(decoding: try XCTUnwrap(p["ppt/diagrams/data1.xml"]), as: UTF8.self).containsSubstring(scheme.uniqueId))
        XCTAssertNil(p["ppt/diagrams/drawing1.xml"])
        let (state, theme, pkg) = try Pptx.read(saved)
        let again = DeckController()
        again.load(state, theme: theme, package: pkg)
        let back = try XCTUnwrap(again.slides[0].shapes.first { $0.opaque?.diagram != nil })
        XCTAssertTrue(back.opaque!.rendering.contains { $0.fill == accent2 })
        // Undo the text, then the colours.
        deck.undo()
        deck.undo()
        XCTAssertNil(deck.smartArtColors)
        XCTAssertEqual(fills(), before)
    }

    /// SmartArt Styles: Flat takes the outlines off the graphic's shapes; Bold Outline thickens them.
    func testSmartArtStyleSetsTheShapesOutlines() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        func widths() -> [Double] {
            shape.opaque!.rendering.filter { $0.fill != nil && $0.outline != nil }.map(\.outlineWidth)
        }
        deck.selectShapes([shape])
        let flat = try XCTUnwrap(SmartArtCatalog.styles.first { $0.id == "flat" })
        let bold = try XCTUnwrap(SmartArtCatalog.styles.first { $0.id == "bold" })
        XCTAssertTrue(deck.setSmartArtStyle(bold))
        XCTAssertEqual(deck.smartArtStyle, bold)
        XCTAssertFalse(widths().isEmpty)
        XCTAssertTrue(widths().allSatisfy { $0 >= 2.9 }, "\(widths())")
        XCTAssertTrue(deck.setSmartArtStyle(flat))
        XCTAssertTrue(widths().isEmpty, "\(widths())")
        let saved = try Pptx.write(deck)
        let qs = String(decoding: try XCTUnwrap(try parts(saved)["ppt/diagrams/quickStyle1.xml"]), as: UTF8.self)
        XCTAssertTrue(qs.containsSubstring(flat.uniqueId))
    }

    /// Every colours and style definition the Design tab writes names each style label a layout may use, so no
    /// shape is left without colours.
    func testTheCatalogsDefinitionsNameEveryLabel() throws {
        for c in SmartArtCatalog.colors {
            let root = try XCTUnwrap(XNode.parse(Data(SmartArtCatalog.colorsXML(c).utf8)))
            XCTAssertEqual(root.all("dgm:styleLbl").compactMap { $0["name"] }, SmartArtCatalog.labels)
        }
        for s in SmartArtCatalog.styles {
            let root = try XCTUnwrap(XNode.parse(Data(SmartArtCatalog.styleXML(s).utf8)))
            XCTAssertEqual(root.all("dgm:styleLbl").compactMap { $0["name"] }, SmartArtCatalog.labels)
        }
    }

    /// Change Layout: the same nodes arranged another way. Hierarchy Blocks gives every node its own box (the
    /// details were bullets inside their topic's box), each one found where it is drawn; saved, the layout part is
    /// the new one and the old layout's shapes are gone from the data; undo brings the old arrangement back.
    func testChangeLayoutArrangesTheNodesAnotherWayAndIsSaved() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        func boxes() -> [String] {
            shape.opaque!.rendering.compactMap { $0.text?.plainText() }.filter { !$0.isEmpty }.sorted()
        }
        let before = boxes()
        XCTAssertTrue(before.contains("Detail One\nDetail Two"), "\(before)")
        deck.selectShapes([shape])
        XCTAssertNil(deck.smartArtLayout)
        let tree = try XCTUnwrap(SmartArtCatalog.layouts.first { $0.id == "hierarchyBlocks" })
        XCTAssertTrue(deck.setSmartArtLayout(tree))
        XCTAssertEqual(deck.smartArtLayout, tree)
        XCTAssertEqual(boxes(), ["Detail Four", "Detail One", "Detail Three", "Detail Two", "Topic A", "Topic B"])
        let doc = try XCTUnwrap(shape.opaque?.diagram)
        for line in doc.outline {
            let hit = try XCTUnwrap(doc.hits.first { $0.point == line.id }, "\(line.text)")
            XCTAssertEqual(doc.point(at: hit.rect.center), line.id)
        }
        // A detail sits below its topic.
        let rects = Dictionary(doc.hits.map { ($0.point, $0.rect) }, uniquingKeysWith: { a, _ in a })
        XCTAssertGreaterThan(rects[doc.outline[1].id]!.top, rects[doc.outline[0].id]!.bottom - 0.01)
        // The text pane still edits it.
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(doc.outline[0].id, ["Subject A"]) })
        XCTAssertTrue(boxes().contains("Subject A"))
        let saved = try Pptx.write(deck)
        let p = try parts(saved)
        XCTAssertTrue(String(decoding: try XCTUnwrap(p["ppt/diagrams/layout1.xml"]), as: UTF8.self).containsSubstring(tree.uniqueId))
        let data = String(decoding: try XCTUnwrap(p["ppt/diagrams/data1.xml"]), as: UTF8.self)
        XCTAssertFalse(data.containsSubstring("type=\"pres\""))
        XCTAssertFalse(data.containsSubstring("presOf"))
        let (state, theme, pkg) = try Pptx.read(saved)
        let again = DeckController()
        again.load(state, theme: theme, package: pkg)
        let back = try XCTUnwrap(again.slides[0].shapes.first { $0.opaque?.diagram != nil })
        XCTAssertEqual(back.opaque!.rendering.compactMap { $0.text?.plainText() }.filter { !$0.isEmpty }.count, 6)
        deck.undo()
        deck.undo()
        XCTAssertNil(deck.smartArtLayout)
        XCTAssertEqual(boxes(), before)
    }

    /// Every layout the Design tab offers draws each of a diagram's nodes, and Step Process puts an arrow between steps.
    func testEveryLayoutDrawsEveryNode() throws {
        for layout in SmartArtCatalog.layouts {
            let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
            deck.selectShapes([shape])
            XCTAssertTrue(deck.setSmartArtLayout(layout), layout.name)
            let doc = try XCTUnwrap(shape.opaque?.diagram)
            let text = shape.opaque!.rendering.compactMap { $0.text?.plainText() }.joined(separator: "\n")
            for line in doc.outline { XCTAssertTrue(text.containsSubstring(line.text.joined()), "\(layout.name): \(line.text)") }
            XCTAssertFalse(doc.hits.isEmpty, layout.name)
            for h in doc.hits {
                XCTAssertGreaterThan(h.rect.width, 10, layout.name)
                XCTAssertTrue(shape.frame.inflate(1).contains(h.rect.center), "\(layout.name) \(h.rect) outside \(shape.frame)")
            }
        }
    }

    /// PowerPoint refuses a layout definition that gives two of its parts the same name (layout nodes, loops,
    /// choices and their branches share one namespace) and draws its default Basic Block List instead.
    func testEveryLayoutNamesEachPartOnce() throws {
        for layout in SmartArtCatalog.layouts {
            let root = try XCTUnwrap(XNode.parse(Data(SmartArtCatalog.layoutXML(layout).utf8)), layout.name)
            var seen: [String: Int] = [:]
            func walk(_ n: XNode) {
                if ["dgm:layoutNode", "dgm:forEach", "dgm:choose", "dgm:if", "dgm:else"].contains(n.name), let name = n["name"] {
                    seen[name, default: 0] += 1
                }
                n.children.forEach(walk)
            }
            walk(root)
            XCTAssertEqual(seen.filter { $0.value > 1 }.keys.sorted(), [], layout.name)
        }
    }

    /// In the Outline scheme every level is drawn outlined, the details too.
    func testOutlineSchemeOutlinesTheDetails() throws {
        let outline = try XCTUnwrap(SmartArtCatalog.colors.first { $0.outlined })
        let root = try XCTUnwrap(XNode.parse(Data(SmartArtCatalog.colorsXML(outline).utf8)))
        let follow = try XCTUnwrap(root.all("dgm:styleLbl").first { $0["name"] == "fgAccFollowNode1" })
        XCTAssertEqual(follow.first("dgm:fillClrLst")?.descendant("a:schemeClr")?["val"], "lt1")
        XCTAssertEqual(follow.first("dgm:linClrLst")?.descendant("a:schemeClr")?["val"], "accent1")
    }

    /// The SmartArt Design tab shows while a SmartArt graphic is selected, and its Add Shape menu adds one.
    func testTheDesignTabShowsForASelectedSmartArt() throws {
        let (deck, shape) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        XCTAssertFalse(RibbonTab.smartArtDesign.title.isEmpty)
        XCTAssertTrue(RibbonTab.smartArtDesign.isContextual)
        XCTAssertNil(deck.selectedSmartArt)
        deck.selectShapes([shape])
        XCTAssertTrue(deck.selectedSmartArt === shape)
    }

    /// Insert > SmartArt puts a new diagram of the chosen layout on the slide, three empty items ready to type
    /// into; it saves as a full diagram (data, layout, style and colours parts) that reads back, and undo takes it away.
    private func checkInserted(_ deck: DeckController, _ layout: SmartArtCatalog.Layout) throws {
        let count = deck.currentSlide.shapes.count
        let shape = try XCTUnwrap(deck.addSmartArt(layout), layout.name)
        XCTAssertEqual(deck.currentSlide.shapes.count, count + 1)
        let doc = try XCTUnwrap(shape.opaque?.diagram)
        XCTAssertEqual(doc.outline.count, 3, layout.name)
        XCTAssertFalse(shape.opaque!.rendering.isEmpty, layout.name)
        XCTAssertFalse(doc.hits.isEmpty, layout.name)
        XCTAssertTrue(deck.editSmartArt(shape) { $0.setText(doc.outline[0].id, ["Inserted item"]) }, layout.name)
        let typed = try XCTUnwrap(deck.currentSlide.shapes.last)
        XCTAssertTrue(typed.opaque!.rendering.contains { $0.text?.plainText() == "Inserted item" }, layout.name)
        let saved = try Pptx.write(deck)
        let p = try parts(saved)
        let types = String(decoding: try XCTUnwrap(p["[Content_Types].xml"]), as: UTF8.self)
        for kind in ["diagramData", "diagramLayout", "diagramStyle", "diagramColors"] {
            XCTAssertTrue(types.containsSubstring("drawingml.\(kind)+xml"), "\(layout.name) \(kind)")
        }
        let layoutPart = try XCTUnwrap(p.first { $0.key.hasPrefix("ppt/diagrams/layout") && String(decoding: $0.value, as: UTF8.self).containsSubstring(layout.uniqueId) }, layout.name)
        XCTAssertNotNil(layoutPart)
        let (state, theme, pkg) = try Pptx.read(saved)
        let again = DeckController()
        again.load(state, theme: theme, package: pkg)
        let back = try XCTUnwrap(again.slides[deck.current].shapes.last { $0.opaque?.diagram != nil }, layout.name)
        XCTAssertEqual(back.opaque!.diagram!.outline.first?.text, ["Inserted item"], layout.name)
        XCTAssertTrue(back.opaque!.rendering.contains { $0.text?.plainText() == "Inserted item" }, layout.name)
        deck.undo()
        deck.undo()
        XCTAssertEqual(deck.currentSlide.shapes.count, count, layout.name)
    }

    func testInsertSmartArtIntoLoadedDeck() throws {
        let (deck, _) = try open("lo-tdf132302_SmartArt_rightArrow.pptx")
        try checkInserted(deck, SmartArtCatalog.layouts[0])
    }

    /// A cycle is closed: an arrow from every circle to the next, the last one back to the first
    /// (PowerPoint drops the last item's arrow unless the layout says to keep it).
    func testInsertedCircleCycleHasAnArrowForEveryItem() throws {
        let deck = DeckController()
        let layout = try XCTUnwrap(SmartArtCatalog.layouts.first { $0.id == "circleCycle" })
        let shape = try XCTUnwrap(deck.addSmartArt(layout))
        func preset(_ s: ShapeState) -> String {
            if case .geometry(let p) = s.kind { return p.rawValue }
            return "-"
        }
        let drawn = shape.opaque!.rendering.map(preset)
        XCTAssertEqual(drawn.filter { $0 == "rightArrow" }.count, 3, drawn.joined(separator: " "))
        XCTAssertTrue(SmartArtCatalog.layoutXML(layout).containsSubstring("hideLastTrans=\"0\""))
    }

    func testInsertEveryLayoutIntoNewDeck() throws {
        for layout in SmartArtCatalog.layouts {
            let deck = DeckController()
            try checkInserted(deck, layout)
        }
    }
}

private final class TextSpyCanvas: Canvas {
    var paragraphs = 0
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
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) {}
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) {}
    func drawPicture(_ picture: any FlutterSwiftBridge.Picture) {}
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) { paragraphs += 1 }
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) {}
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) {}
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) {}
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {}
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) {}
}
