import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// W-OB-5: three pictures wrapped square, anchored in one paragraph, in the whole app on the Mac path (no Windows page rules).
/// The paragraph under them is set beside them, not through them; the arrow
/// keys nudge a selected one, as Word does.
final class WordFloatsInOneParagraphTests: XCTestCase {
    static func anchor(_ id: Int, x: Int) -> String {
        """
        <w:r><w:drawing><wp:anchor distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="\(id)" behindDoc="0" \
        locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="column"><wp:posOffset>\(x)\
        </wp:posOffset></wp:positionH><wp:positionV relativeFrom="paragraph"><wp:posOffset>381000</wp:posOffset></wp:positionV>\
        <wp:extent cx="1270000" cy="635000"/><wp:wrapSquare wrapText="bothSides"/><wp:docPr id="\(id)" name="Picture \(id)"/>\
        <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr>\
        <pic:cNvPr id="0" name="p"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rIdImage1"/><a:stretch><a:fillRect/>\
        </a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1270000" cy="635000"/></a:xfrm>\
        <a:prstGeom prst="rect"/></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>
        """
    }

    /// The lab's fl3.docx: "text", the three pictures' paragraph (x 20, 149.6 and 283.5 pt, 30 pt down), five lines of body.
    static func docx() throws -> Data {
        let spacing = "<w:pPr><w:spacing w:after=\"160\" w:line=\"259\" w:lineRule=\"auto\"/></w:pPr>"
        var body = "<w:p>\(spacing)<w:r><w:t>text</w:t></w:r></w:p><w:p>\(spacing)"
            + anchor(5, x: 254000) + anchor(6, x: 1900000) + anchor(7, x: 3600000) + "</w:p>"
        for n in 1 ... 5 { body += "<w:p>\(spacing)<w:r><w:t>Line of body text number \(n) that should not be selected by an object drag.</w:t></w:r></w:p>" }
        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
        xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>\
        <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr></w:body></w:document>
        """
        let types = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" \
        ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>\
        <Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" \
        Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """
        let docRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdImage1" \
        Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.png"/></Relationships>
        """
        // A 1x1 grey PNG.
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01,
                            0x00, 0x00, 0x00, 0x01, 0x08, 0x00, 0x00, 0x00, 0x00, 0x3A, 0x7E, 0x9B, 0x55, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
                            0x54, 0x78, 0x9C, 0x63, 0x68, 0x00, 0x00, 0x00, 0x82, 0x00, 0x81, 0x4C, 0x17, 0xD7, 0xDF, 0x00, 0x00, 0x00, 0x00, 0x49,
                            0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
        return try Zip.write([ZipEntry(name: "[Content_Types].xml", data: Data(types.utf8)), ZipEntry(name: "_rels/.rels", data: Data(rels.utf8)),
                              ZipEntry(name: "word/document.xml", data: Data(document.utf8)),
                              ZipEntry(name: "word/_rels/document.xml.rels", data: Data(docRels.utf8)),
                              ZipEntry(name: "word/media/image1.png", data: Data(png))])
    }

    func testTextWrapsBesideThreeFloatsAndAClickedOneIsNudged() throws {
        XCTAssertFalse(RichTextTheme.wordWindowsPages, "the Mac path")
        let path = NSTemporaryDirectory() + "fl3-\(getpid()).docx"
        try Self.docx().write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: path), title: "T"), size: Size(1280, 900))
        func settle(_ n: Int = 4) { for _ in 0 ..< n { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        settle(10)
        let el = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable })
        let controller = (el.widget as! RichEditable).controller
        let st = try XCTUnwrap((el as? StatefulElement)?.state as? RichEditableState)
        let box = try XCTUnwrap(el.findRenderObject() as? RenderBox)
        let doc = controller.document
        let ids = doc.paragraphs[1].inlineImages.inOrder.map(\.id)
        XCTAssertEqual(ids.count, 3)
        let L = st._layoutForTests
        let floats = try ids.map { try XCTUnwrap(L.inlineFloatRect(1, id: $0)) }
        let px = L.theme.pixelsPerPoint * L.scale

        // Wrap: the body's first line starts right of the third picture (and its 9 pt of room); it does not run through them.
        let first = try XCTUnwrap(L.caretRect(RichPosition(paragraph: 2, offset: 0), doc))
        XCTAssertGreaterThan(first.top + first.height, floats[2].top, "the line stands level with the pictures")
        XCTAssertGreaterThanOrEqual(first.left, floats[2].right + 9 * px - 0.5, "set beside them, at their right")

        // A click on the middle picture selects it.
        let canvas = try XCTUnwrap(L.floatCanvasRect(1, floats[1]))
        ui.click(at: box.localToGlobal(st.localPointForTesting(canvas: Offset((canvas.left + canvas.right) / 2, (canvas.top + canvas.bottom) / 2))), kind: .mouse)
        settle()
        XCTAssertEqual(controller.selectedInlineImage?.id, ids[1])

        // Nudge: Right moves it a point right, Down a point down.
        let x0 = try XCTUnwrap(controller.document.paragraphs[1].inlineImages[ids[1]]?.float?.x)
        let y0 = try XCTUnwrap(controller.document.paragraphs[1].inlineImages[ids[1]]?.float?.y)
        XCTAssertTrue(ui.press(.right)); settle()
        XCTAssertTrue(ui.press(.down)); settle()
        let f = try XCTUnwrap(controller.document.paragraphs[1].inlineImages[ids[1]]?.float)
        XCTAssertEqual(f.x, x0 + 1, accuracy: 0.01)
        XCTAssertEqual(f.y, y0 + 1, accuracy: 0.01)
        XCTAssertEqual(controller.selectedInlineImage?.id, ids[1], "still selected")
        controller.undo()
        XCTAssertEqual(controller.document.paragraphs[1].inlineImages[ids[1]]?.float?.y ?? 0, y0, accuracy: 0.01, "one undo step a press")
    }
}
