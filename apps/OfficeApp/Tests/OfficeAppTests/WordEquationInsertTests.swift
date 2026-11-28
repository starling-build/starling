import XCTest
import OfficeText
@testable import OfficeApp

/// W-OB-5: Insert > Equation in Word. A new equation stands at the caret as one character, is drawn like an equation
/// read from a file, is saved in the paragraph as its OMML and is read back as an equation; undo takes it out.
final class WordEquationInsertTests: XCTestCase {
    static let square = "<m:oMath><m:sSup><m:e><m:r><m:t>x</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup></m:oMath>"

    func testInsertedEquationIsKeptAndUndone() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "ab")]))
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 1), focus: RichPosition(paragraph: 0, offset: 1))
        XCTAssertTrue(WordEquationInsert.insert(Self.square, into: c))

        let p = c.document.paragraphs[0]
        XCTAssertEqual(p.length, 3)
        let att = try XCTUnwrap(p.inlineImages.values.first)
        XCTAssertEqual(att.name, "m:oMath")
        XCTAssertTrue(WriterMath.has(att), "drawn by WriterMath")
        XCTAssertGreaterThan(att.width, 4)
        XCTAssertEqual(c.selection.focus.offset - c.selection.anchor.offset, 1, "the new equation selected")

        let docx = try DocxFormat.write(c.document, pageSetup: .letter)
        let body = String(decoding: try XCTUnwrap(try Zip.read(docx).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(body.containsSubstring("<m:sSup>"), "the OMML saved")
        XCTAssertTrue(body.containsSubstring("xmlns:m="), "the math namespace declared")
        let back = try DocxFormat.read(docx).document
        XCTAssertEqual(back.paragraphs[0].inlineImages.values.first?.name, "m:oMath", "read back as an equation")
        XCTAssertEqual(back.paragraphs[0].text.count, 3)

        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].text, "ab")
        XCTAssertTrue(c.document.paragraphs[0].inlineImages.isEmpty)
    }

    func testTypedEquationAloneIsDisplayInTextIsInline() throws {
        let alone = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
        XCTAssertTrue(WordEquationInsert.insertTyped("a/b", into: alone))
        XCTAssertEqual(alone.document.paragraphs[0].inlineImages.values.first?.name, "m:oMathPara")
        XCTAssertEqual(alone.document.paragraphs[0].style.alignment, .center, "a display equation stands centred")
        alone.undo()
        XCTAssertEqual(alone.document.paragraphs[0].style.alignment, .left, "one undo step takes the centring too")

        let inText = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "so ")]))
        inText.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 3), focus: RichPosition(paragraph: 0, offset: 3))
        XCTAssertTrue(WordEquationInsert.insertTyped("x^2", into: inText))
        XCTAssertEqual(inText.document.paragraphs[0].inlineImages.values.first?.name, "m:oMath")
        XCTAssertEqual(inText.document.paragraphs[0].style.alignment, .left)
        XCTAssertFalse(WordEquationInsert.insertTyped("  ", into: inText), "nothing typed, nothing inserted")
    }

    /// Each of Word's built-in equations (the Equation dialog's Built-in list) goes in as a drawn display equation and
    /// comes back from a saved file as the same markup.
    func testBuiltInEquationsInsertAndSurviveSaving() throws {
        for g in WordLinearMath.gallery {
            let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "")]))
            XCTAssertTrue(WordEquationInsert.insertTyped(g.linear, into: c), g.name)
            let att = try XCTUnwrap(c.document.paragraphs[0].inlineImages.values.first, g.name)
            XCTAssertEqual(att.name, "m:oMathPara", g.name)
            XCTAssertTrue(WriterMath.has(att), g.name)
            XCTAssertGreaterThan(att.width, 20, g.name)
            let docx = try DocxFormat.write(c.document, pageSetup: .letter)
            let back = try DocxFormat.read(docx).document
            // (alone in its paragraph, it is read back as the paragraph's one object, as a lone picture is)
            let read = back.paragraphs[0].image ?? back.paragraphs[0].inlineImages.values.first
            XCTAssertEqual(read?.name, "m:oMathPara", g.name)
            XCTAssertEqual(read?.sourceXML.map { $0.containsSubstring("<m:nary>") || !g.linear.containsSubstring("∑") }, true, g.name)
        }
    }

    func testNotEquationMarkupIsRefused() {
        XCTAssertNil(WordEquationInsert.attachment("<w:r><w:t>x</w:t></w:r>", size: 11))
    }
}
