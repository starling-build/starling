import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-OB-5: WordArt's Text Effects > Transform. The box's text takes the picked shape (`a:prstTxWarp`, marked as WordArt's),
/// is drawn warped, keeps the shape through a save, and is one undo step.
final class WordArtTransformTests: XCTestCase {
    private func inserted(style: Int = 1) throws -> (RichDocumentController, Int) {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "body")]))
        c.insertImage(try XCTUnwrap(TextBoxInsert.makeWordArt(style: style)))
        return (c, try XCTUnwrap(c.document.paragraphs.firstIndex { $0.image?.textBox != nil }))
    }

    func testTransformShapesTheTextAndUndoes() throws {
        let (c, i) = try inserted()
        let before = try XCTUnwrap(c.document.paragraphs[i].image?.sourceXML)
        XCTAssertEqual(TextBoxInsert.wordArtTransform(before), "textNoShape")
        XCTAssertTrue(TextBoxInsert.transform(c, at: i, preset: "textArchUp"))
        let image = try XCTUnwrap(c.document.paragraphs[i].image)
        let xml = try XCTUnwrap(image.sourceXML)
        XCTAssertEqual(TextBoxInsert.wordArtTransform(xml), "textArchUp")
        XCTAssertTrue(xml.containsSubstring("fromWordArt=\"1\""))
        let shape = try XCTUnwrap(XNode.parse(Data(xml.utf8))?.descendant("wps:wsp"))
        XCTAssertEqual(WriterGroups.textWarp(shape)?.preset, "textArchUp", "drawn as warped WordArt")
        XCTAssertFalse(TextBoxInsert.transform(c, at: i, preset: "textArchUp"), "the same shape again changes nothing")

        // A save and reopen keeps the shape, and the text and its look.
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document
        let kept = try XCTUnwrap(back.paragraphs.compactMap { $0.image?.sourceXML }.first { $0.containsSubstring("<wps:wsp") })
        XCTAssertEqual(TextBoxInsert.wordArtTransform(kept), "textArchUp")
        XCTAssertTrue(kept.containsSubstring("Your text here") && kept.containsSubstring("<w14:"), "its text and look")

        // No Transform takes the mark off again.
        XCTAssertTrue(TextBoxInsert.transform(c, at: i, preset: "textNoShape"))
        XCTAssertTrue(c.document.paragraphs[i].image?.sourceXML?.containsSubstring("fromWordArt=\"0\"") == true)
        c.undo(); c.undo()
        XCTAssertEqual(c.document.paragraphs[i].image?.sourceXML, before, "each transform one undo step")
    }

    /// Every shape on the menu is one the drawing can warp the text by, so none draws as plain text.
    func testEveryTransformIsDrawn() {
        for t in TextBoxInsert.wordArtTransforms where t.preset != "textNoShape" {
            XCTAssertTrue(WordArt.draws(TextWarp(preset: t.preset, xml: "")), t.name)
        }
    }

    /// The Word lab: every gallery style, then the second style in every shape, as Insert > WordArt and Transform make
    /// them, saved to $WORDART_LAB (only when it is set).
    func testWriteWordLab() throws {
        guard let out = ProcessInfo.processInfo.environment["WORDART_LAB"] else { return }
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "WordArt lab")]))
        for k in TextBoxInsert.wordArtStyles.indices {
            c.insertImage(try XCTUnwrap(TextBoxInsert.makeWordArt(style: k, text: "Style \(k + 1)", number: k + 1)))
        }
        for (n, t) in TextBoxInsert.wordArtTransforms.enumerated() {
            c.insertImage(try XCTUnwrap(TextBoxInsert.makeWordArt(style: 1, text: t.name, number: 100 + n)))
            let i = try XCTUnwrap(c.document.paragraphs.lastIndex { $0.image?.textBox != nil })
            if t.preset != "textNoShape" { XCTAssertTrue(TextBoxInsert.transform(c, at: i, preset: t.preset), t.name) }
        }
        try DocxFormat.write(c.document, pageSetup: .letter).write(to: URL(fileURLWithPath: out))
    }

    /// Lab wobwarp (round 2): shaped WordArt with a visible outline, one box a page, as inserted, twice as tall, and half
    /// as wide again, so Word's print shows how shaped text fills its box. Saved to $WORDART_WARP_LAB when set.
    func testWriteWarpLab() throws {
        guard let out = ProcessInfo.processInfo.environment["WORDART_WARP_LAB"] else { return }
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        var n = 1
        for preset in ["textNoShape", "textPlain", "textArchUp", "textInflate", "textWave1", "textTriangle"] {
            for size in 0 ..< 3 {
                if n > 1 { c.insertPageBreak() }
                c.insertImage(try XCTUnwrap(TextBoxInsert.makeWordArt(style: 1, text: "Square", number: n)))
                n += 1
                let i = try XCTUnwrap(c.document.paragraphs.lastIndex { $0.image?.sourceXML != nil })
                if preset != "textNoShape" { XCTAssertTrue(TextBoxInsert.transform(c, at: i, preset: preset), preset) }
                let image = try XCTUnwrap(c.document.paragraphs[i].image)
                if size == 1 { c.setImageSize(at: i, width: image.width, height: image.height * 2) }
                if size == 2 { c.setImageSize(at: i, width: image.width * 1.5, height: image.height) }
                XCTAssertTrue(c.setShapeOutline(at: i, Color(0xFF7F7F7F)))
            }
        }
        try DocxFormat.write(c.document, pageSetup: .letter).write(to: URL(fileURLWithPath: out))
    }
}
