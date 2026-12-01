import XCTest
import Foundation
import OfficeText
@testable import OfficeApp

/// The agent's drawing ops (W-AGENT-2, docs/plans/writer-agent-api.md milestone 2): charts with their data, shapes,
/// diagrams of shapes and connectors, SmartArt. Each test checks the model and the saved file, not the reply text.
final class AgentDrawingTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-draw-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    func send(_ s: AgentSession, _ request: [String: Any]) -> [String: Any] {
        let line = String(data: try! JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]), encoding: .utf8)!
        return (try? JSONSerialization.jsonObject(with: s.handle(line).data(using: .utf8)!)) as? [String: Any] ?? [:]
    }

    func ok(_ reply: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(reply["ok"] as? Bool, true, "\(reply)", file: file, line: line)
    }

    func fails(_ reply: [String: Any], _ fragment: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(reply["ok"] as? Bool, false, file: file, line: line)
        XCTAssertTrue((reply["error"] as? String ?? "").contains(fragment), "\(reply)", file: file, line: line)
    }

    func session(_ texts: [String]) -> AgentSession {
        let s = AgentSession()
        for (k, t) in texts.enumerated() { ok(send(s, ["id": k, "op": "text", "text": t, "at": "end"])) }
        return s
    }

    /// The document saved and read back.
    func reread(_ s: AgentSession, _ name: String) throws -> RichDocument {
        let path = dir.appendingPathComponent(name).path
        ok(send(s, ["id": 90, "op": "save", "path": path]))
        return try OfficeFormats.read(path).document
    }

    // MARK: chart

    func testChartInsertsItsDataInOneCall() throws {
        let s = session(["Scores"])
        let r = send(s, ["id": 1, "op": "chart", "at": "end", "type": "column", "title": "Line match",
                         "categories": ["756", "lo", "xa"],
                         "series": [["name": "Before", "values": [80.5, 70, 60]], ["name": "After", "values": [90, 75.5, NSNull()]]],
                         "yTitle": "Score", "height": 216])
        ok(r)
        let doc = s.controller.document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.image != nil })
        XCTAssertEqual(r["para"] as? String, AgentSession.idString(doc.paragraphs[i].id))
        let image = try XCTUnwrap(doc.paragraphs[i].image)
        XCTAssertEqual(image.width, 432, accuracy: 0.01)
        XCTAssertEqual(image.height, 216, accuracy: 0.01)
        let chart = try XCTUnwrap(WordChartEdit.chart(image, in: doc), "a chart part the Chart Design tab can edit")
        XCTAssertEqual(chart.type, .column)
        XCTAssertEqual(chart.title, "Line match")
        XCTAssertEqual(chart.categories, ["756", "lo", "xa"])
        XCTAssertEqual(chart.series.map(\.name), ["Before", "After"])
        XCTAssertEqual(chart.series[1].values, [90, 75.5, nil])
        XCTAssertEqual(chart.valueAxisTitle, "Score")
        XCTAssertNotNil(doc.keptParts["word/embeddings/Microsoft_Excel_Worksheet.xlsx"], "its workbook, for Word's Edit Data")
        // Saved and read back, it is still that chart.
        let back = try reread(s, "chart.docx")
        let again = try XCTUnwrap(back.paragraphs.compactMap(\.image).first)
        let read = try XCTUnwrap(WordChartEdit.chart(again, in: back))
        XCTAssertEqual(read.series.map(\.values), chart.series.map(\.values))
        XCTAssertEqual(read.categories, chart.categories)
        ok(send(s, ["id": 2, "op": "undo"]))
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil }, "a chart is one undo step")
    }

    /// Word's print of lab agent2-m2: with no theme part Word paints the chart's scheme colours from its own current
    /// default (teal accent1, not our 4472C4), and an axis title with no size at 18 pt.
    func testChartDocumentSavesItsThemeAndSizedAxisTitles() throws {
        let s = session(["Scores"])
        ok(send(s, ["id": 1, "op": "chart", "at": "end", "type": "column", "categories": ["a", "b"],
                    "series": [["name": "S", "values": [1, 2]]], "xTitle": "Set", "yTitle": "Score"]))
        let parts = try Zip.read(try DocxFormat.write(s.controller.document, pageSetup: .letter))
        func part(_ name: String) -> String { parts.first { $0.name == name }.map { String(decoding: $0.data, as: UTF8.self) } ?? "" }
        XCTAssertTrue(part("word/theme/theme1.xml").containsSubstring("<a:accent1><a:srgbClr val=\"4472C4\"/>"), "the theme its colours come from")
        XCTAssertTrue(part("word/_rels/document.xml.rels").containsSubstring("relationships/theme\" Target=\"theme/theme1.xml\""))
        XCTAssertTrue(part("[Content_Types].xml").containsSubstring("/word/theme/theme1.xml"))
        let chart = part("word/charts/chart1.xml")
        XCTAssertEqual(chart.components(separatedBy: "<a:defRPr sz=\"1000\" b=\"1\"").count - 1, 2, "both axis titles 10 pt bold")
        // And drawn bold here, as Word draws them.
        let image = try XCTUnwrap(s.controller.document.paragraphs.compactMap(\.image).first)
        let read = try XCTUnwrap(WordChartEdit.chart(image, in: s.controller.document))
        XCTAssertFalse(read.onSheet || read.onSlide)
        XCTAssertTrue(read.axisTitleDrawsBold)
    }

    func testChartAxisBoundsAndLabelFormatAreSaved() throws {
        let s = session(["Scores"])
        ok(send(s, ["id": 1, "op": "chart", "at": "end", "type": "bar", "categories": ["a", "b"], "labels": true,
                    "series": [["name": "S", "values": [73, 99.1]]], "yMin": 0, "yMax": 110, "labelFormat": "0.0"]))
        let parts = try Zip.read(try DocxFormat.write(s.controller.document, pageSetup: .letter))
        let chart = parts.first { $0.name == "word/charts/chart1.xml" }.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
        XCTAssertTrue(chart.containsSubstring("<c:max val=\"110\"/><c:min val=\"0\"/>"), "Format Axis > Bounds")
        XCTAssertTrue(chart.containsSubstring("<c:dLbls><c:numFmt formatCode=\"0.0\" sourceLinked=\"0\"/>"), "the labels' own format")
        let image = try XCTUnwrap(s.controller.document.paragraphs.compactMap(\.image).first)
        let read = try XCTUnwrap(WordChartEdit.chart(image, in: s.controller.document))
        XCTAssertEqual(read.valueMax, 110)
        XCTAssertEqual(read.labelFormat, "0.0")
        fails(send(s, ["id": 2, "op": "chart", "at": "end", "categories": ["a"], "series": [["name": "S", "values": [1]]],
                       "yMin": 5, "yMax": 5]), "yMax must be above yMin")
    }

    func testDiagramTextColourFollowsTheFill() {
        XCTAssertTrue(AgentSession.lightFill("DCE6F2"))
        XCTAssertTrue(AgentSession.lightFill("FFFFFF"))
        XCTAssertFalse(AgentSession.lightFill("1F3864"))
        XCTAssertFalse(AgentSession.lightFill("2E5597"))
    }

    func testChartNumbersAsCategoriesAndAPie() throws {
        let s = session(["x"])
        ok(send(s, ["id": 1, "op": "chart", "type": "pie", "categories": [2024, 2025.5], "series": [["name": "Share", "values": [3, 1]]]]))
        let image = try XCTUnwrap(s.controller.document.paragraphs.compactMap(\.image).first)
        let chart = try XCTUnwrap(WordChartEdit.chart(image, in: s.controller.document))
        XCTAssertEqual(chart.categories, ["2024", "2025.5"])
        XCTAssertEqual(chart.type, .pie)
    }

    func testChartErrorsNameTheProblem() {
        let s = session(["x"])
        fails(send(s, ["id": 1, "op": "chart", "type": "cone", "categories": ["a"], "series": [["values": [1]]]]), "type is one of")
        fails(send(s, ["id": 2, "op": "chart", "categories": ["a", "b"], "series": [["values": [1]]]]), "1 values for 2 categories")
        fails(send(s, ["id": 3, "op": "chart", "categories": ["a"], "series": [["values": ["1"]]]]), "numbers or null")
        fails(send(s, ["id": 4, "op": "chart", "type": "pie", "categories": ["a"], "series": [["values": [1]], ["values": [2]]]]), "one series")
        fails(send(s, ["id": 5, "op": "chart", "series": [["values": [1]]]]), "categories")
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil }, "a failed op leaves nothing")
    }

    // MARK: shape

    /// A shape's text anchored in its middle (bodyPr anchor="ctr", what Insert > Shapes writes) is drawn there in the
    /// app's own mode too, not only when laying out with Word for Windows' fonts: it stood at the shape's top.
    func testShapeTextStandsInTheShapesMiddleOnThePaintedPage() throws {
        let s = session(["Anchor"])
        ok(send(s, ["id": 1, "op": "shape", "preset": "rect", "x": 144, "y": 216, "width": 160, "height": 120,
                    "text": "Engine", "fill": "#70AD47", "line": "none"]))
        let painter = PagePainter(document: s.controller.document, setup: s.pageSetup, theme: s.theme)
        let image = try XCTUnwrap(painter.image(page: 0, scale: 1))
        defer { image.dispose() }
        let w = image.width, h = image.height
        let px = [UInt8](try image.toByteData(format: .rawRgba))
        // Rows holding the green fill, and rows where a pixel inside the green's span is not green: the text, whatever
        // its colour.
        func isGreen(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return abs(Int(px[i]) - 0x70) < 8 && abs(Int(px[i + 1]) - 0xAD) < 8 && abs(Int(px[i + 2]) - 0x47) < 8
        }
        var green: [Int] = [], text: [Int] = []
        for y in 0 ..< h {
            guard let left = (0 ..< w).first(where: { isGreen($0, y) }), let right = (0 ..< w).last(where: { isGreen($0, y) }) else { continue }
            green.append(y)
            if right - left > 8, (left + 4 ..< right - 4).contains(where: { !isGreen($0, y) }) { text.append(y) }
        }
        let shapeTop = try XCTUnwrap(green.first), shapeBottom = try XCTUnwrap(green.last)
        let textTop = try XCTUnwrap(text.first), textBottom = try XCTUnwrap(text.last)
        XCTAssertEqual(Double(shapeBottom - shapeTop), 120 * 4 / 3, accuracy: 2, "the shape is 120 pt tall (the page paints at 96 dpi)")
        let mid = Double(shapeTop + shapeBottom) / 2, textMid = Double(textTop + textBottom) / 2
        XCTAssertEqual(textMid, mid, accuracy: 4, "the word stands in the shape's middle (rows \(textTop)-\(textBottom) in \(shapeTop)-\(shapeBottom))")
    }

    func testShapeStandsOnThePageWithItsTextAndColours() throws {
        let s = session(["Anchor"])
        ok(send(s, ["id": 1, "op": "shape", "preset": "ellipse", "x": 144, "y": 216, "width": 120, "height": 60,
                    "text": "Engine", "fill": "#70AD47", "line": "none"]))
        let doc = s.controller.document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.image != nil })
        let shape = try XCTUnwrap(doc.paragraphs[i].image)
        XCTAssertNotNil(shape.float, "a shape floats, as Insert > Shapes makes it")
        XCTAssertEqual(shape.width, 120, accuracy: 0.01)
        let xml = try XCTUnwrap(shape.sourceXML)
        XCTAssertTrue(xml.contains("prst=\"ellipse\""))
        XCTAssertTrue(xml.contains("<wp:posOffset>\(144 * 12700)</wp:posOffset>"))
        XCTAssertTrue(xml.contains("70AD47"), "its fill")
        XCTAssertEqual(s.controller.document.paragraphs[i].image?.textBox?.paragraphs.map(\.text), ["Engine"])
        XCTAssertEqual(s.controller.document.paragraphs[i].image?.textBox?.paragraphs.first?.style.alignment, .center)
        // What paints is the live shape: its colours, not only the file's.
        let painted = WriterGroups.colors(try XCTUnwrap(s.controller.document.paragraphs[i].image))
        XCTAssertEqual(painted.count, 1)
        XCTAssertEqual(painted.first?.fill.map { $0.value & 0xFFFFFF }, 0x70AD47, "painted green")
        XCTAssertNil(painted.first?.line ?? nil, "painted with no line")
        XCTAssertEqual(s.controller.document.paragraphs[i].image?.textBox?.paragraphs.first?.style.spaceAfter, 0, "centred in the shape")
        // Its markup says anchor="ctr" and Word draws the words in the shape's middle (lab agent2-m2): so must the live box.
        XCTAssertTrue(xml.contains("anchor=\"ctr\""))
        XCTAssertEqual(s.controller.document.paragraphs[i].image?.textBox?.anchor, "ctr", "drawn in the middle, not at the top")
        ok(send(s, ["id": 2, "op": "undo"]))
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil }, "a shape with its text and colours is one undo step")
        fails(send(s, ["id": 3, "op": "shape", "x": 0, "y": 0, "fill": "green"]), "RRGGBB")
        fails(send(s, ["id": 4, "op": "shape", "x": 0]), "x and y")
    }

    // MARK: diagram

    private func diagramRequest() -> [String: Any] {
        ["id": 1, "op": "diagram", "at": "end",
         "nodes": [["id": "app", "text": "Apps", "x": 0, "y": 0, "w": 200, "h": 40],
                   ["id": "sdk", "text": "SDK\nFlutterSwift", "x": 0, "y": 80, "w": 200, "h": 40, "fill": "ED7D31", "bold": true],
                   ["id": "eng", "text": "Engine", "x": 260, "y": 160, "w": 140, "h": 40, "shape": "rect", "line": "000000"]],
         "links": [["from": "app", "to": "sdk"], ["from": "sdk", "to": "eng", "elbow": true]]]
    }

    func testDiagramIsOneInlineGroupOfBoxesAndGluedConnectors() throws {
        let s = session(["Stack"])
        let r = send(s, diagramRequest())
        ok(r)
        let doc = s.controller.document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.image != nil })
        XCTAssertEqual(r["para"] as? String, AgentSession.idString(doc.paragraphs[i].id))
        let g = try XCTUnwrap(doc.paragraphs[i].image)
        XCTAssertNil(g.float, "in line with the text")
        XCTAssertEqual(g.width, 400, accuracy: 0.01)
        XCTAssertEqual(g.height, 200, accuracy: 0.01)
        XCTAssertTrue(g.sourceXML?.contains("<wp:inline") == true && g.sourceXML?.contains("<wpg:wgp") == true, "one group in line")
        let xml = try XCTUnwrap(g.sourceXML)
        XCTAssertEqual(xml.components(separatedBy: "<wps:cNvCnPr>").count - 1, 2, "two connectors")
        XCTAssertTrue(xml.contains("<a:stCxn id=\"1\" idx=\"2\"/><a:endCxn id=\"2\" idx=\"0\"/>"), "apps' bottom to sdk's top")
        XCTAssertTrue(xml.contains("<a:stCxn id=\"2\" idx=\"2\"/><a:endCxn id=\"3\" idx=\"0\"/>"), "the engine stands lower (no height shared): bottom to top")
        XCTAssertTrue(xml.contains("bentConnector3"))
        XCTAssertTrue(xml.contains("<a:tailEnd type=\"triangle\"/>"))
        XCTAssertTrue(xml.contains("FlutterSwift"))
        // The group's boxes keep their words through a save.
        let back = try reread(s, "diagram.docx")
        let again = try XCTUnwrap(back.paragraphs.compactMap(\.image).first)
        XCTAssertTrue(again.sourceXML?.contains("<a:endCxn id=\"3\" idx=\"0\"/>") == true)
        XCTAssertNil(again.float)
        ok(send(s, ["id": 2, "op": "undo"]))
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil })
    }

    /// W-AGENT-4: a link from the end of one row of boxes to the start of the next is wider apart than tall, and used to
    /// run right to left at the first row's height, across every box in it. Boxes side by side (sharing height) join
    /// right to left; any other pair joins bottom to top, through the gap between the rows.
    func testALinkToTheNextRowGoesDownNotAcrossTheRow() throws {
        let row1 = (0 ..< 3).map { WordDiagram.Node(key: "a\($0)", text: "", x: Double($0) * 150, y: 0, width: 120, height: 40) }
        let next = WordDiagram.Node(key: "b", text: "", x: 0, y: 80, width: 120, height: 40)
        let g = try WordDiagram.groupXML(nodes: row1 + [next],
                                         links: [WordDiagram.Link(from: "a0", to: "a1", elbow: false),
                                                 WordDiagram.Link(from: "a2", to: "b", elbow: true)])
        XCTAssertTrue(g.xml.contains("<a:stCxn id=\"1\" idx=\"3\"/><a:endCxn id=\"2\" idx=\"1\"/>"), "side by side: right to left")
        XCTAssertTrue(g.xml.contains("<a:stCxn id=\"3\" idx=\"2\"/><a:endCxn id=\"4\" idx=\"0\"/>"), "to the next row: bottom to top")
    }

    func testElbowDownAndRightRunsFromItsStartToItsEnd() throws {
        // Turned a quarter, the elbow's box is stored with width and height swapped about the same centre, flipped so
        // it starts at the upper box: sdk bottom (100, 120) to engine top (330, 160).
        let g = try WordDiagram.groupXML(nodes: [WordDiagram.Node(key: "a", text: "", x: 0, y: 80, width: 200, height: 40),
                                                 WordDiagram.Node(key: "b", text: "", x: 260, y: 160, width: 140, height: 40)],
                                         links: [WordDiagram.Link(from: "a", to: "b", elbow: true, fromSide: "b", toSide: "t")])
        // centre (215, 140); stored 40 wide, 230 high.
        XCTAssertTrue(g.xml.contains("<a:xfrm rot=\"5400000\" flipV=\"1\"><a:off x=\"\(195 * 12700)\" y=\"\(25 * 12700)\"/><a:ext cx=\"\(40 * 12700)\" cy=\"\(230 * 12700)\"/>"), g.xml)
    }

    func testDiagramErrors() {
        let s = session(["x"])
        var r = diagramRequest()
        r["links"] = [["from": "app", "to": "nowhere"]]
        fails(send(s, r), "\"nowhere\", which is no node")
        r = diagramRequest()
        r["nodes"] = [["id": "a", "x": 0, "y": 0, "w": 900, "h": 40]]
        r["links"] = []
        fails(send(s, r), "the text is")
        fails(send(s, ["id": 3, "op": "diagram", "nodes": [["id": "a", "x": 0]]]), "needs x, y, w and h")
        r = diagramRequest()
        r["links"] = [["from": "app", "to": "sdk", "fromSide": "l", "toSide": "l"]]
        fails(send(s, r), "sides pair t with b")
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil })
    }

    // MARK: SmartArt

    func testSmartArtTakesItsLayoutColoursAndOutline() throws {
        let s = session(["Loop"])
        let r = send(s, ["id": 1, "op": "smartart", "at": "end", "layout": "Step Process", "colors": "colorful", "style": "flat",
                         "items": ["Edit", ["text": "swift build", "level": 1], "Render", "Compare\nwith Word", "Land"], "height": 180])
        ok(r)
        let doc = s.controller.document
        let i = try XCTUnwrap(doc.paragraphs.firstIndex { $0.image != nil })
        XCTAssertEqual(r["para"] as? String, AgentSession.idString(doc.paragraphs[i].id))
        XCTAssertEqual(try XCTUnwrap(doc.paragraphs[i].image).height, 180, accuracy: 0.01)
        let d = try XCTUnwrap(WordSmartArt.diagram(at: i, in: doc), "a SmartArt the Text pane and SmartArt Design edit")
        XCTAssertEqual(d.model.outline.map(\.text), [["Edit"], ["swift build"], ["Render"], ["Compare", "with Word"], ["Land"]])
        XCTAssertEqual(d.model.outline.map(\.depth), [0, 1, 0, 0, 0])
        let parts = doc.keptParts.keys.filter { $0.hasPrefix("word/diagrams/") }.sorted()
        let layoutXML = String(decoding: try XCTUnwrap(parts.first { $0.contains("layout") }.flatMap { doc.keptParts[$0] }), as: UTF8.self)
        XCTAssertTrue(layoutXML.contains("stepProcess"))
        let colorsXML = String(decoding: try XCTUnwrap(parts.first { $0.contains("colors") }.flatMap { doc.keptParts[$0] }), as: UTF8.self)
        XCTAssertTrue(colorsXML.contains("colorful"))
        // Saved and read back, the outline stands.
        let back = try reread(s, "smartart.docx")
        let j = try XCTUnwrap(back.paragraphs.firstIndex { $0.image != nil })
        XCTAssertEqual(WordSmartArt.diagram(at: j, in: back)?.model.outline.map(\.text).first, ["Edit"])
        ok(send(s, ["id": 2, "op": "undo"]))
        XCTAssertNil(s.controller.document.paragraphs.first { $0.image != nil }, "a SmartArt with its items is one undo step")
        fails(send(s, ["id": 3, "op": "smartart", "layout": "pyramid", "items": ["a"]]), "layout is one of")
        fails(send(s, ["id": 4, "op": "smartart", "layout": "blockList", "items": [["text": "a", "level": 2]]]), "deeper than one")
        fails(send(s, ["id": 5, "op": "smartart", "layout": "blockList", "items": ["a"], "colors": "pink"]), "colors is one of")
    }

    // MARK: uishot

    func testUIShotPhotographsTheAppAfterItsStepsAndCanShowTheSessionsDocument() throws {
        let s = session(["The agent's own words"])
        let out = dir.appendingPathComponent("ribbon.png").path
        let r = send(s, ["id": 1, "op": "uishot", "out": out, "app": "writer", "steps": [["tap": "Insert"]],
                         "crop": [0, 0, 640, 200], "scale": 2])
        ok(r)
        XCTAssertEqual(r["width"] as? Int, 1280)
        XCTAssertEqual(r["height"] as? Int, 400)
        let png = try Data(contentsOf: URL(fileURLWithPath: out))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        // The document being built, opened in the window: the shot is no undo step and leaves the document alone.
        let doc = dir.appendingPathComponent("doc.png").path
        ok(send(s, ["id": 2, "op": "uishot", "out": doc, "document": true, "width": 800, "height": 600]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: doc))
        XCTAssertEqual(s.controller.document.paragraphs.first?.text, "The agent's own words")
        fails(send(s, ["id": 3, "op": "uishot", "out": out, "steps": [["tap": "No Such Tab"]]]), "step 1: no control labelled")
        fails(send(s, ["id": 4, "op": "uishot", "out": out, "app": "paint"]), "app is writer, sheets or slides")
        fails(send(s, ["id": 5, "op": "uishot", "out": out, "document": true, "open": out]), "document and open")
    }
}
