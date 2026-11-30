// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText

/// Duplicate on a selected picture (the touch path to Word's Ctrl-drag copy): a copy beside it with an identity of its own,
/// selected, in one undo step.
final class PictureDuplicateTests: XCTestCase {
    private func picture() -> ImageAttachment {
        ImageAttachment(data: Data([1, 2, 3]), width: 120, height: 60, name: "a.png")
    }

    func testAPictureInItsOwnParagraphGetsACopyBelowItThatIsSelected() throws {
        let c = RichDocumentController()
        c.load(RichDocument(paragraphs: [RichParagraph(text: "Before"), RichParagraph(image: picture()), RichParagraph(text: "After")]))
        let original = try XCTUnwrap(c.document.paragraphs[1].image)
        XCTAssertTrue(c.duplicatePicture(at: 1))
        let ps = c.document.paragraphs
        XCTAssertEqual(ps.count, 4)
        let copy = try XCTUnwrap(ps[2].image)
        XCTAssertEqual(copy.data, original.data)
        XCTAssertEqual([copy.width, copy.height], [120, 60])
        XCTAssertNotEqual(copy.id, original.id, "a picture of its own, not the same one twice")
        XCTAssertEqual(ps[1].image?.id, original.id)
        XCTAssertEqual(ps[3].text, "After")
        XCTAssertEqual(c.selectedImageIndex, 2, "the copy is the selection")
        c.undo()
        XCTAssertEqual(c.document.paragraphs.count, 3, "one undo takes the copy away")
    }

    func testAPictureInALineOfTextGetsACopyRightAfterIt() throws {
        let c = RichDocumentController()
        c.load(RichDocument(paragraphs: [RichParagraph(text: "ab")]))
        c.moveTo(RichPosition(paragraph: 0, offset: 1), extend: false)
        XCTAssertTrue(c.insertInlineObject(picture()))
        let first = try XCTUnwrap(c.selectedInlineImage)
        XCTAssertTrue(c.duplicatePicture(at: first.paragraph, inline: first.id))
        let p = c.document.paragraphs[0]
        XCTAssertEqual(p.inlineImages.count, 2)
        XCTAssertEqual(p.text, "a\u{FFFC}\u{FFFC}b")
        let second = try XCTUnwrap(c.selectedInlineImage)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(second.offset, first.offset + 1, "the copy stands after the original, and is selected")
        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].inlineImages.count, 1)
        XCTAssertEqual(c.document.paragraphs[0].text, "a\u{FFFC}b")
    }

    func testNothingThereIsNothingToDuplicate() {
        let c = RichDocumentController()
        c.load(RichDocument(paragraphs: [RichParagraph(text: "Just text")]))
        XCTAssertFalse(c.duplicatePicture(at: 0))
        XCTAssertFalse(c.duplicatePicture(at: 7))
        XCTAssertFalse(c.duplicatePicture(at: 0, inline: "nope"))
        XCTAssertEqual(c.document.paragraphs.count, 1)
    }
}
