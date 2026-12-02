// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// R-SITE-2: a site page decoded from its JSON draws what Writer draws from the .docx: a drawing group's boxes and
/// connectors, and a chart with its data, not the group's text alone and a grey box.
final class SiteKeptObjectsTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

    private let ns = "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" "
        + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" "
        + "xmlns:wpg=\"http://schemas.microsoft.com/office/word/2010/wordprocessingGroup\" "
        + "xmlns:wps=\"http://schemas.microsoft.com/office/word/2010/wordprocessingShape\" "
        + "xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\""

    /// A box and an arrowed connector in one group, with text in the box.
    private var group: String {
        "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\" \(ns)><wp:extent cx=\"2540000\" cy=\"1270000\"/>"
            + "<wp:docPr id=\"7\" name=\"Group 7\"/><a:graphic><a:graphicData uri=\"http://schemas.microsoft.com/office/word/2010/wordprocessingGroup\">"
            + "<wpg:wgp><wpg:cNvGrpSpPr/><wpg:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"2540000\" cy=\"1270000\"/>"
            + "<a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"2540000\" cy=\"1270000\"/></a:xfrm></wpg:grpSpPr>"
            + "<wps:wsp><wps:cNvPr id=\"8\" name=\"Box\"/><wps:cNvSpPr/><wps:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1270000\" cy=\"635000\"/></a:xfrm>"
            + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"4472C4\"/></a:solidFill>"
            + "<a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill></a:ln></wps:spPr>"
            + "<wps:txbx><w:txbxContent><w:p><w:r><w:t>Engine</w:t></w:r></w:p></w:txbxContent></wps:txbx><wps:bodyPr/></wps:wsp>"
            + "<wps:wsp><wps:cNvPr id=\"9\" name=\"Connector\"/><wps:cNvCnPr/><wps:spPr><a:xfrm><a:off x=\"1270000\" y=\"317500\"/><a:ext cx=\"1270000\" cy=\"0\"/></a:xfrm>"
            + "<a:prstGeom prst=\"straightConnector1\"><a:avLst/></a:prstGeom><a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill>"
            + "<a:tailEnd type=\"triangle\"/></a:ln></wps:spPr><wps:bodyPr/></wps:wsp>"
            + "</wpg:wgp></a:graphicData></a:graphic></wp:inline></w:drawing>"
    }

    /// A group of one box and one WordArt shape (a wave warp) with its text.
    private var wordArtGroup: String {
        "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\" \(ns)><wp:extent cx=\"2540000\" cy=\"1270000\"/>"
            + "<wp:docPr id=\"11\" name=\"Group 11\"/><a:graphic><a:graphicData uri=\"http://schemas.microsoft.com/office/word/2010/wordprocessingGroup\">"
            + "<wpg:wgp><wpg:cNvGrpSpPr/><wpg:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"2540000\" cy=\"1270000\"/>"
            + "<a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"2540000\" cy=\"1270000\"/></a:xfrm></wpg:grpSpPr>"
            + "<wps:wsp><wps:cNvPr id=\"12\" name=\"Box\"/><wps:cNvSpPr/><wps:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"635000\" cy=\"635000\"/></a:xfrm>"
            + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"4472C4\"/></a:solidFill></wps:spPr><wps:bodyPr/></wps:wsp>"
            + "<wps:wsp><wps:cNvPr id=\"13\" name=\"Art\"/><wps:cNvSpPr/><wps:spPr><a:xfrm><a:off x=\"635000\" y=\"0\"/><a:ext cx=\"1905000\" cy=\"1270000\"/></a:xfrm>"
            + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></wps:spPr>"
            + "<wps:txbx><w:txbxContent><w:p><w:r><w:rPr><w:sz w:val=\"48\"/></w:rPr><w:t>Wavy words</w:t></w:r></w:p></w:txbxContent></wps:txbx>"
            + "<wps:bodyPr fromWordArt=\"1\"><a:prstTxWarp prst=\"textWave1\"><a:avLst/></a:prstTxWarp></wps:bodyPr></wps:wsp>"
            + "</wpg:wgp></a:graphicData></a:graphic></wp:inline></w:drawing>"
    }

    private var chartDrawing: String {
        "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\" \(ns)><wp:extent cx=\"3810000\" cy=\"2540000\"/>"
            + "<wp:docPr id=\"10\" name=\"Chart 10\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/chart\">"
            + "<c:chart r:id=\"rIdChart1\"/></a:graphicData></a:graphic></wp:inline></w:drawing>"
    }

    /// A .docx of three paragraphs: text, the group, the chart (a column chart of two series).
    private func docx(_ drawings: [String]? = nil) throws -> Data {
        let base = try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "text"), RichParagraph(image: ImageAttachment(data: png, width: 100, height: 50)),
                                                                  RichParagraph(image: ImageAttachment(data: png, width: 100, height: 50))].prefix(drawings.map { $0.count + 1 } ?? 3).map { $0 }), pageSetup: .letter)
        var entries = try Zip.read(base)
        let di = try XCTUnwrap(entries.firstIndex { $0.name == "word/document.xml" })
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        for drawing in drawings ?? [group, chartDrawing] {
            let start = try XCTUnwrap(xml.rangeOfSubstring("<w:drawing>"))
            let end = try XCTUnwrap(xml.rangeOfSubstring("</w:drawing>", in: start.upperBound ..< xml.endIndex))
            xml.replaceSubrange(start.lowerBound ..< end.upperBound, with: drawing.replacingOccurrences(of: "<w:drawing>", with: "<w:drawing >"))
        }
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.replacingOccurrences(of: "<w:drawing >", with: "<w:drawing>").utf8))
        let ri = try XCTUnwrap(entries.firstIndex { $0.name == "word/_rels/document.xml.rels" })
        let rels = String(decoding: entries[ri].data, as: UTF8.self).replacingOccurrences(of: "</Relationships>", with:
            "<Relationship Id=\"rIdChart1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"charts/chart1.xml\"/></Relationships>")
        entries[ri] = ZipEntry(name: "word/_rels/document.xml.rels", data: Data(rels.utf8))
        let ci = try XCTUnwrap(entries.firstIndex { $0.name == "[Content_Types].xml" })
        let types = String(decoding: entries[ci].data, as: UTF8.self).replacingOccurrences(of: "</Types>", with:
            "<Override PartName=\"/word/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/></Types>")
        entries[ci] = ZipEntry(name: "[Content_Types].xml", data: Data(types.utf8))
        let chart = Chart(type: .column, categories: ["a", "b"], series: [ChartSeries(name: "S1", values: [1, 2]), ChartSeries(name: "S2", values: [3, 4])])
        entries.append(ZipEntry(name: "word/charts/chart1.xml", data: Data(ChartXML.chartSpace(chart).utf8)))
        return try Zip.write(entries)
    }

    private func attachments(_ doc: RichDocument) -> [ImageAttachment] {
        doc.paragraphs.flatMap { p in (p.image.map { [$0] } ?? []) + p.inlineImages.keys.sorted().compactMap { p.inlineImages[$0] } }
    }

    func testADecodedPageDrawsItsGroupAndChart() throws {
        let read = try DocxFormat.read(try docx()).document
        let kept = attachments(read)
        let groupAtt = try XCTUnwrap(kept.first { $0.sourceXML?.containsSubstring("wpg:wgp") ?? false }, "the group is kept")
        let chartAtt = try XCTUnwrap(kept.first { $0.sourceXML?.containsSubstring("c:chart") ?? false }, "the chart is kept")
        XCTAssertTrue(WriterGroups.has(groupAtt), "the reader draws the group")
        XCTAssertTrue(WriterCharts.has(chartAtt), "the reader draws the chart")

        // The stored page, as a server or a fresh process holds it: the same drawings under ids no reader has
        // registered (this process's reader registered the originals).
        var json = String(decoding: try RichDocumentEnvelope.encode(read, pageSetup: .letter), as: UTF8.self)
        for att in [groupAtt, chartAtt] {
            XCTAssertTrue(json.containsSubstring("\"\(att.id)\""))
            json = json.replacingOccurrences(of: "\"\(att.id)\"", with: "\"\(att.id)-stored\"")
        }
        let page = try XCTUnwrap(SiteFiles.decodePage(Data(json.utf8)))
        let back = attachments(page.document)
        let g = try XCTUnwrap(back.first { $0.id == groupAtt.id + "-stored" })
        let c = try XCTUnwrap(back.first { $0.id == chartAtt.id + "-stored" })
        XCTAssertTrue(WriterGroups.has(g), "the decoded page draws the group's box and connector")
        XCTAssertTrue(WriterCharts.has(c), "the decoded page draws the chart")
        let drawn = try XCTUnwrap(WriterCharts.chart(c.id), "with its data")
        XCTAssertEqual(drawn.series.map(\.values), [[1, 2], [3, 4]])
    }

    /// The warped text of a WordArt shape in a group comes back with the page too: the reader draws it through the
    /// shape painter and keeps it out of the group's text box, so a decoded page lost it.
    func testADecodedPageDrawsItsWordArtInAGroup() throws {
        let read = try DocxFormat.read(try docx([wordArtGroup])).document
        let att = try XCTUnwrap(attachments(read).first { $0.sourceXML?.containsSubstring("fromWordArt") ?? false })
        XCTAssertEqual(WriterGroups.warpedText(att).map(\.text), ["Wavy words"], "the reader draws the warped text")
        var json = String(decoding: try RichDocumentEnvelope.encode(read, pageSetup: .letter), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"\(att.id)\"", with: "\"\(att.id)-stored\"")
        let page = try XCTUnwrap(SiteFiles.decodePage(Data(json.utf8)))
        let g = try XCTUnwrap(attachments(page.document).first { $0.id == att.id + "-stored" })
        let drawn = WriterGroups.warpedText(g)
        XCTAssertEqual(drawn.map(\.text), ["Wavy words"], "the decoded page draws the warped text")
        XCTAssertEqual(drawn.map(\.preset), ["textWave1"])
    }

    /// A flow (a phone's column, no page) fits a drawing wider than the column to it: the group of a native-stack diagram,
    /// 600 pt across, was drawn at its page size and ran off the right edge. The same group on a page keeps its size.
    func testAGroupWiderThanTheFlowColumnIsFittedToIt() throws {
        let wide = group.replacingOccurrences(of: "2540000", with: "7620000")
        let read = try DocxFormat.read(try docx([wide])).document
        let index = try XCTUnwrap(read.paragraphs.firstIndex { $0.image?.sourceXML?.containsSubstring("wpg:wgp") == true
                                                                  || $0.inlineImages.values.contains { $0.sourceXML?.containsSubstring("wpg:wgp") == true } })
        let natural = try XCTUnwrap(read.paragraphs[index].image)
        XCTAssertEqual(natural.width, 600, accuracy: 0.5)
        _ = OfficeFonts.register()
        func layout(width: Double, paged: Bool) -> RichLayout {
            let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
            theme.wordRules = true
            let l = RichLayout(theme: theme, paragraphCount: read.paragraphs.count)
            l.pageSetup = paged ? .letter : nil
            l.fitsWideObjects = !paged
            l.width = width
            l.ensureLaidOut(read)
            return l
        }
        let flow = layout(width: 300, paged: false)
        let box = try XCTUnwrap(flow.imageRect(index))
        XCTAssertLessThanOrEqual(box.right, 300 + 0.5, "the drawing stays inside the column")
        XCTAssertEqual(box.width / box.height, natural.width / natural.height, accuracy: 0.05, "and keeps its shape")
        XCTAssertEqual(box.width, 300, accuracy: 1, "at the column's width, whatever the page size was")
        // (The layout counts pixels, 4/3 to the point: the 600 pt group is 800.)
        let page = layout(width: 816, paged: true)
        XCTAssertEqual(try XCTUnwrap(page.imageRect(index)).width, 800, accuracy: 1, "a page keeps the drawing's size")
    }

    /// The same group drawn by the editor in a 393 pt phone column: scaled whole, its text with it, nothing past the column.
    /// (`SHOT_DIR` keeps the picture to look at.)
    func testTheFittedGroupIsDrawnInsideThePhoneColumn() throws {
        let wide = group.replacingOccurrences(of: "2540000", with: "7620000")
        let read = try DocxFormat.read(try docx([wide])).document
        _ = OfficeFonts.register()
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.wordRules = true
        theme.fontFamilyResolver = OfficeFonts.drawn
        let c = RichDocumentController(document: read)
        c.readOnly = true
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 393, height: 300, child: RichEditable(
                                            controller: c, theme: theme, autofocus: false)),
                                        title: "Test"), size: Size(393, 300))
        defer { ui.dispose() }
        ui.pump()
        let shot = try XCTUnwrap(ui.png(scale: 2))
        XCTAssertGreaterThan(shot.count, 2_000)
        if let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] { try shot.write(to: URL(fileURLWithPath: dir + "/flow-group.png")) }
    }

    /// The same group in a line of text: its line is as tall as the scaled drawing, not the 133 px it is at the file's size, and
    /// the editor draws it scaled (`SHOT_DIR` keeps the picture).
    func testAGroupInALineIsFittedToTheColumnAndItsLineFollows() throws {
        let wide = group.replacingOccurrences(of: "2540000", with: "7620000")
        let read = try DocxFormat.read(try docx([wide])).document
        let natural = try XCTUnwrap(read.paragraphs.compactMap(\.image).first { $0.sourceXML?.containsSubstring("wpg:wgp") == true })
        var p = RichParagraph(text: "see" + RichParagraph.inlineImageCharacter)
        p.inlineImages[natural.id] = natural
        p.applyStyle(3 ..< 4) { $0.inlineImage = natural.id }
        let doc = RichDocument(paragraphs: [p])
        _ = OfficeFonts.register()
        func layout(fits: Bool) -> RichLayout {
            let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
            theme.wordRules = true
            let l = RichLayout(theme: theme, paragraphCount: 1)
            l.fitsWideObjects = fits
            l.width = 300
            l.ensureLaidOut(doc)
            return l
        }
        XCTAssertGreaterThan(layout(fits: false).geometry(0).height, 140, "a page keeps the drawing's 133 px, and the text above it")
        let fitted = layout(fits: true)
        // (The text's line, and under it the drawing's: 300 x 50 px, not 800 x 133.)
        XCTAssertLessThan(fitted.geometry(0).height, 100, "the line follows the scaled drawing")
        XCTAssertLessThanOrEqual(fitted.geometry(0).painter.width, 300.5)

        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.wordRules = true
        theme.fontFamilyResolver = OfficeFonts.drawn
        let c = RichDocumentController(document: doc)
        c.readOnly = true
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 393, height: 200, child: RichEditable(controller: c, theme: theme, autofocus: false)),
                                        title: "Test"), size: Size(393, 200))
        defer { ui.dispose() }
        ui.pump()
        let shot = try XCTUnwrap(ui.png(scale: 2))
        if let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] { try shot.write(to: URL(fileURLWithPath: dir + "/flow-group-inline.png")) }
    }
}
