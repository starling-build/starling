// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// W-ED-4: Home > Select > Select Objects. While on, a drag on the page boxes the floating objects wholly inside it and a
/// click takes the one under it; no text is selected; Escape ends it.
final class SelectObjectsTests: XCTestCase {
    func testABoxSelectsTheFloatingObjectsInsideIt() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1280, 800))
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        for n in 0 ..< 3 {
            c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: TextBoxInsert.nextShapeNumber(in: c.document), page: (x, y)) }
            XCTAssertTrue(c.placePendingShape(x: 80 + Double(n) * 140, y: 200, width: 100, height: 60, at: RichPosition(paragraph: 0, offset: 0)))
        }
        var shapes = c.document.paragraphs.indices.filter { c.document.paragraphs[$0].image?.float != nil }
        XCTAssertEqual(shapes.count, 3)
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let editor = try XCTUnwrap(ui.state(RichEditableState.self))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        // Left to right as drawn (each new shape went in before the last one).
        shapes.sort { editor.imageRectOnScreen($0)!.left < editor.imageRectOnScreen($1)!.left }
        let rects = try shapes.map { try XCTUnwrap(editor.imageRectOnScreen($0)) }
        XCTAssertLessThan(rects[0].right, rects[1].left); XCTAssertLessThan(rects[1].right, rects[2].left)

        c.selectingObjects = true
        ui.pump()
        // A box round the first two, starting and ending on bare page.
        let from = Offset(rects[0].left - 10, rects[0].top - 10), to = Offset(rects[1].right + 10, rects[1].bottom + 10)
        ui.drag(from: box.localToGlobal(from), to: box.localToGlobal(to), kind: .mouse)
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [shapes[0], shapes[1]].sorted(), "the two boxed shapes, not the third")
        XCTAssertTrue(c.selectingObjects, "the mode stays on until Escape")

        // A click takes the one under it alone.
        let mid = Offset((rects[2].left + rects[2].right) / 2, (rects[2].top + rects[2].bottom) / 2)
        ui.tap(at: box.localToGlobal(mid), kind: .mouse)
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [shapes[2]])

        // A box that holds only part of a shape takes nothing and leaves the selection as it was.
        ui.drag(from: box.localToGlobal(Offset(rects[0].left + 20, rects[0].top - 10)), to: box.localToGlobal(Offset(rects[0].right + 10, rects[0].bottom + 10)), kind: .mouse)
        ui.pump()
        XCTAssertEqual(c.pickedShapeIndexes, [shapes[2]])

        let text = try XCTUnwrap(c.document.paragraphs.indices.first { c.document.paragraphs[$0].image == nil })
        XCTAssertFalse(c.pickObjects([text]), "a paragraph with no floating object is not picked")
    }

    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

    /// A paragraph of text with three pictures anchored in it, side by side, each wrapped square: the floats are pictures set
    /// in the line (`inlineImages`), not paragraphs of their own.
    static func threeFloatsInOneParagraph() throws -> Data {
        let base = try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "Before"), RichParagraph(image: ImageAttachment(data: Self.png, width: 100, height: 50)), RichParagraph(text: "After")]), pageSetup: .letter)
        var entries = try Zip.read(base)
        let di = try XCTUnwrap(entries.firstIndex { $0.name == "word/document.xml" })
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        let embed = try XCTUnwrap(xml.rangeOfSubstring("r:embed=\""))
        let rid = String(xml[embed.upperBound...].prefix { $0 != "\"" })
        func anchor(_ n: Int) -> String {
            let x = 914400 / 2 + n * 2 * 914400   // 0.5in, 2.5in, 4.5in from the column
            return "<w:r><w:drawing><wp:anchor distT=\"0\" distB=\"0\" distL=\"114300\" distR=\"114300\" simplePos=\"0\" relativeHeight=\"\(251659264 + n * 1024)\" behindDoc=\"0\" locked=\"0\" layoutInCell=\"1\" allowOverlap=\"1\">"
                + "<wp:simplePos x=\"0\" y=\"0\"/><wp:positionH relativeFrom=\"column\"><wp:posOffset>\(x)</wp:posOffset></wp:positionH>"
                + "<wp:positionV relativeFrom=\"paragraph\"><wp:posOffset>381000</wp:posOffset></wp:positionV><wp:extent cx=\"1371600\" cy=\"685800\"/>"
                + "<wp:effectExtent l=\"0\" t=\"0\" r=\"0\" b=\"0\"/><wp:wrapSquare wrapText=\"bothSides\"/><wp:docPr id=\"\(n + 1)\" name=\"Picture \(n + 1)\"/>"
                + "<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" noChangeAspect=\"1\"/></wp:cNvGraphicFramePr>"
                + "<a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\">"
                + "<pic:pic xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:nvPicPr><pic:cNvPr id=\"\(n + 1)\" name=\"p\(n + 1).png\"/><pic:cNvPicPr/></pic:nvPicPr>"
                + "<pic:blipFill><a:blip r:embed=\"\(rid)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>"
                + "<pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1371600\" cy=\"685800\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:anchor></w:drawing></w:r>"
        }
        let drawing = try XCTUnwrap(xml.rangeOfSubstring("<w:drawing>"))
        let pStart = try XCTUnwrap(xml[..<drawing.lowerBound].ranges(of: "<w:p>").last ?? xml[..<drawing.lowerBound].ranges(of: "<w:p ").last)
        let pEnd = try XCTUnwrap(xml.rangeOfSubstring("</w:p>", in: drawing.upperBound ..< xml.endIndex))
        xml.replaceSubrange(pStart.lowerBound ..< pEnd.upperBound,
                            with: "<w:p><w:r><w:t xml:space=\"preserve\">Three pictures float in this paragraph. </w:t></w:r>" + (0 ..< 3).map(anchor).joined() + "</w:p>")
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        return try Zip.write(entries)
    }

    /// The same for floats anchored in a line of text (mac-ipad's case: three square-wrapped pictures in one paragraph).
    func testABoxSelectsFloatsAnchoredInOneParagraph() throws {
        let data = try Self.threeFloatsInOneParagraph()
        if let out = ProcessInfo.processInfo.environment["SELECTOBJ_LAB_OUT"] { try data.write(to: URL(fileURLWithPath: out)) }
        let path = NSTemporaryDirectory() + "selectobjects-\(getpid()).docx"
        try data.write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: path), title: "Test"), size: Size(1280, 800))
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        let k = try XCTUnwrap(c.document.paragraphs.firstIndex { $0.inlineImages.count == 3 })
        let ids = c.inlineImageOffsets(in: k).map(\.id)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(c.floatingObjects.count, 3, "the pane lists all three")
        let editor = try XCTUnwrap(ui.state(RichEditableState.self))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        let rects = try ids.map { id in
            let r = try XCTUnwrap(editor.layoutForTesting.inlineFloatRect(k, id: id).flatMap { editor.layoutForTesting.floatCanvasRect(k, $0) })
            return Rect.fromLTRB(editor.localPointForTesting(canvas: Offset(r.left, r.top)).dx, editor.localPointForTesting(canvas: Offset(r.left, r.top)).dy,
                                 editor.localPointForTesting(canvas: Offset(r.right, r.bottom)).dx, editor.localPointForTesting(canvas: Offset(r.right, r.bottom)).dy)
        }
        XCTAssertLessThan(rects[0].right, rects[1].left); XCTAssertLessThan(rects[1].right, rects[2].left)

        c.selectingObjects = true
        ui.pump()
        func picked() -> [String?] { c.pickedObjects.map(\.id) }
        ui.drag(from: box.localToGlobal(Offset(rects[0].left - 8, rects[0].top - 8)), to: box.localToGlobal(Offset(rects[1].right + 8, rects[1].bottom + 8)), kind: .mouse)
        ui.pump()
        XCTAssertEqual(picked(), [ids[0], ids[1]], "the two boxed pictures")
        let mid = Offset((rects[2].left + rects[2].right) / 2, (rects[2].top + rects[2].bottom) / 2)
        ui.tap(at: box.localToGlobal(mid), kind: .mouse)
        ui.pump()
        XCTAssertEqual(picked(), [ids[2]], "a click takes the one under it")
        XCTAssertEqual(c.selectedInlineImage?.id, ids[2])
        // Framed with handles where it is drawn (its character in the line has no box: the Mac drew no frame).
        XCTAssertEqual(editor._framedObjects(), [rects[2]])
        ui.drag(from: box.localToGlobal(Offset(rects[0].left - 8, rects[0].top - 8)), to: box.localToGlobal(Offset(rects[2].right + 8, rects[2].bottom + 8)), kind: .mouse)
        ui.pump()
        XCTAssertEqual(picked(), ids, "all three")
        XCTAssertEqual(editor._framedObjects(), rects, "each one framed")
    }
}
