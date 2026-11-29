import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-OB-6: SmartArt in Word, on Slides' SmartArt model.
final class WordSmartArtTests: XCTestCase {
    func testInsertSmartArtWritesItsPartsReadsBackAndUndoes() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        let layout = SmartArtCatalog.layouts[0]
        XCTAssertTrue(WordSmartArt.insert(layout, into: c))
        let i = try XCTUnwrap(c.selectedImageIndex, "the new diagram is selected")
        let image = try XCTUnwrap(c.document.paragraphs[i].image)
        XCTAssertNil(image.float, "in line with the text")
        XCTAssertEqual(image.width, 432); XCTAssertEqual(image.height, 252)
        XCTAssertEqual(WordSmartArt.dataPart(image), "word/diagrams/data1.xml")
        // Laid out from its layout definition: three node shapes drawn as a group.
        XCTAssertTrue(image.sourceXML?.containsSubstring("dgm:relIds") == true)
        let data = try XCTUnwrap(c.document.keptParts["word/diagrams/data1.xml"])
        XCTAssertEqual(SmartArtData(String(decoding: data, as: UTF8.self))?.outline.count, 3)

        let saved = try Zip.read(try DocxFormat.write(c.document, pageSetup: .letter))
        func text(_ name: String) -> String { String(decoding: saved.first { $0.name == name }?.data ?? Data(), as: UTF8.self) }
        let types = text("[Content_Types].xml")
        for (part, kind) in [("data1", "diagramData"), ("layout1", "diagramLayout"), ("quickStyle1", "diagramStyle"), ("colors1", "diagramColors")] {
            XCTAssertTrue(types.containsSubstring("PartName=\"/word/diagrams/\(part).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.\(kind)+xml\""), part)
            XCTAssertTrue(text("word/_rels/document.xml.rels").containsSubstring("Target=\"diagrams/\(part).xml\""), part)
        }
        let doc = text("word/document.xml")
        XCTAssertTrue(doc.containsSubstring("<wp:inline") && doc.containsSubstring("drawingml/2006/diagram"), "written as a diagram, not as its drawn group")
        let back = try DocxFormat.read(try Zip.write(saved)).document
        let reread = try XCTUnwrap(back.paragraphs.compactMap(\.image).first)
        XCTAssertEqual(WordSmartArt.dataPart(reread), "word/diagrams/data1.xml", "read back as a diagram")

        XCTAssertTrue(WordSmartArt.insert(layout, into: c))
        XCTAssertNotNil(c.document.keptParts["word/diagrams/data2.xml"])
        c.undo()
        XCTAssertNil(c.document.keptParts["word/diagrams/data2.xml"], "one undo step")
        c.undo()
        XCTAssertNil(c.document.keptParts["word/diagrams/data1.xml"])
        XCTAssertTrue(c.document.paragraphs.allSatisfy { $0.image == nil })
    }

    func testTypingInANodeRewritesTheDataAndRedrawsAsOneStep() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        XCTAssertTrue(WordSmartArt.insert(SmartArtCatalog.layouts[0], into: c))
        let i = try XCTUnwrap(c.selectedImageIndex)
        let before = try XCTUnwrap(WordSmartArt.diagram(at: i, in: c.document))
        let lines = before.model.outline
        XCTAssertTrue(WordSmartArt.edit(c, at: i) { m in
            for (n, l) in lines.enumerated() { m.setText(l.id, ["Node \(n + 1)"]) }
        })
        let after = try XCTUnwrap(WordSmartArt.diagram(at: i, in: c.document))
        XCTAssertEqual(after.model.outline.map(\.text), [["Node 1"], ["Node 2"], ["Node 3"]])
        XCTAssertNotEqual(after.image.id, before.image.id, "redrawn")
        XCTAssertEqual(after.image.sourceXML, before.image.sourceXML, "its markup kept for the save")
        let saved = try DocxFormat.write(c.document, pageSetup: .letter)
        let back = try DocxFormat.read(saved).document
        let j = try XCTUnwrap(back.paragraphs.firstIndex { $0.image != nil })
        XCTAssertEqual(WordSmartArt.diagram(at: j, in: back)?.model.outline.map(\.text), [["Node 1"], ["Node 2"], ["Node 3"]])
        c.undo()
        XCTAssertEqual(WordSmartArt.diagram(at: i, in: c.document)?.model.outline.map(\.text), [[""], [""], [""]], "one undo step")
    }

    func testDesignTabActsOnTheSelectedDiagramThroughTheSharedHost() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        let host = WordSmartArtHost { c }
        XCTAssertNil(host.smartArtOutline, "nothing selected")
        XCTAssertTrue(WordSmartArt.insert(SmartArtCatalog.layouts[0], into: c))
        let i = try XCTUnwrap(c.selectedImageIndex)
        let lines = try XCTUnwrap(host.smartArtOutline)
        XCTAssertEqual(host.smartArtLayout, SmartArtCatalog.layouts[0])

        // The Text pane's typing: one node's text, one undo step per run of typing.
        host.smartArtNode = lines[1].id
        XCTAssertTrue(host.editSelectedSmartArt(coalesce: "satext.\(lines[1].id)") { $0.setText(lines[1].id, ["B"]) })
        XCTAssertTrue(host.editSelectedSmartArt(coalesce: "satext.\(lines[1].id)") { $0.setText(lines[1].id, ["Bee"]) })
        XCTAssertEqual(host.smartArtOutline?.map(\.text), [[""], ["Bee"], [""]])
        c.undo()
        XCTAssertEqual(host.smartArtOutline?.map(\.text), [[""], [""], [""]], "typing in one node is one step")
        c.redo()

        // Add Shape After the current node, then Demote it under that node.
        XCTAssertTrue(host.smartArtAddShape(.after))
        let added = try XCTUnwrap(host.smartArtNode)
        XCTAssertEqual(host.smartArtOutline?.map(\.id), [lines[0].id, lines[1].id, added, lines[2].id])
        XCTAssertTrue(host.smartArtCanMove(.demote))
        XCTAssertTrue(host.smartArtMove(.demote))
        XCTAssertEqual(host.smartArtOutline?.first { $0.id == added }?.depth, 1)

        // Change Layout and Change Colors: the definition parts replaced, the text kept.
        let other = SmartArtCatalog.layouts[2]
        XCTAssertTrue(host.setSmartArtLayout(other))
        XCTAssertEqual(host.smartArtLayout, other)
        XCTAssertEqual(String(decoding: try XCTUnwrap(c.document.keptParts["word/diagrams/layout1.xml"]), as: UTF8.self),
                       SmartArtCatalog.layoutXML(other))
        let colors = SmartArtCatalog.colors[3]
        XCTAssertTrue(host.setSmartArtColors(colors))
        XCTAssertEqual(host.smartArtColors, colors)
        XCTAssertFalse(host.setSmartArtColors(colors), "the same colours again change nothing")
        XCTAssertEqual(host.smartArtOutline?.map(\.text).contains(["Bee"]), true)
        XCTAssertEqual(c.selectedImageIndex, i, "the diagram stays selected")

        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document
        let j = try XCTUnwrap(back.paragraphs.firstIndex { $0.image != nil })
        let model = try XCTUnwrap(WordSmartArt.diagram(at: j, in: back)?.model)
        XCTAssertEqual(model.docProperty("loTypeId"), other.uniqueId)
        XCTAssertEqual(model.outline.count, 4)

        c.undo()
        XCTAssertEqual(host.smartArtColors, SmartArtCatalog.colors[0], "Change Colors is one undo step")
        c.undo()
        XCTAssertEqual(host.smartArtLayout, SmartArtCatalog.layouts[0], "and Change Layout")
    }

    func testAClickOnTheDiagramFindsTheNodeDrawnThere() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        XCTAssertTrue(WordSmartArt.insert(SmartArtCatalog.layouts[0], into: c))
        let i = try XCTUnwrap(c.selectedImageIndex)
        let image = try XCTUnwrap(c.document.paragraphs[i].image)
        let ids = try XCTUnwrap(WordSmartArt.diagram(at: i, in: c.document)).model.outline.map(\.id)
        // A click anywhere over the diagram: every node's box is under some point of it.
        var found = Set<String>()
        for x in stride(from: 4.0, to: image.width, by: 8) {
            for y in stride(from: 4.0, to: image.height, by: 8) {
                if let n = WordSmartArt.node(at: Offset(x, y), index: i, in: c.document) { found.insert(n) }
            }
        }
        XCTAssertEqual(found, Set(ids), "every node is under some point")
        XCTAssertNil(WordSmartArt.node(at: Offset(-5, -5), index: i, in: c.document), "outside the diagram")
        XCTAssertNil(WordSmartArt.node(at: Offset(10, 10), index: i + 1, in: c.document), "not a diagram")
    }

    /// The Insert > SmartArt lab: new diagrams saved here, for Word to open and print (WORD_SMARTART_LAB_OUT).
    func testWriteInsertSmartArtLab() throws {
        guard let out = ProcessInfo.processInfo.environment["WORD_SMARTART_LAB_OUT"] else { throw XCTSkip("no WORD_SMARTART_LAB_OUT") }
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        for layout in SmartArtCatalog.layouts.prefix(4) {
            c.moveTo(RichPosition(paragraph: c.document.paragraphs.count - 1, offset: 0), extend: false)
            c.insertText(layout.name)
            c.insertParagraphBreak()
            XCTAssertTrue(WordSmartArt.insert(layout, into: c))
            let k = try XCTUnwrap(c.selectedImageIndex)
            let lines = try XCTUnwrap(WordSmartArt.diagram(at: k, in: c.document)).model.outline
            XCTAssertTrue(WordSmartArt.edit(c, at: k) { m in
                for (n, l) in lines.enumerated() { m.setText(l.id, ["Step \(n + 1)"]) }
            })
            c.moveTo(RichPosition(paragraph: c.document.paragraphs.count - 1, offset: 0), extend: false)
            c.insertParagraphBreak()
        }
        try DocxFormat.write(c.document, pageSetup: .letter).write(to: URL(fileURLWithPath: out))
    }
}
