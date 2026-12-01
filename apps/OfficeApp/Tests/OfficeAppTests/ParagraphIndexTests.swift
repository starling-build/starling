// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeText

/// The paragraphs a per-paragraph test holds for (mirror indents, frames placed on the page), kept from key to key:
/// a key rereads only the paragraphs the change log names (W-PERF-19).
final class ParagraphIndexTests: XCTestCase {
    private func document(_ n: Int, marked: Set<Int>) -> RichDocument {
        RichDocument(paragraphs: (0 ..< n).map { RichParagraph(text: marked.contains($0) ? "mark" : "plain") })
    }

    func testAKeyRereadsOnlyTheParagraphItChanged() {
        var index = _ParagraphIndex()
        var doc = document(100, marked: [3, 40])
        var reads = 0
        let test = { (p: RichParagraph) -> Bool in reads += 1; return p.text == "mark" }
        XCTAssertEqual(index.update(doc, test), [3, 40])
        XCTAssertEqual(reads, 100, "the first look reads every paragraph")
        reads = 0
        doc.paragraphs[7].text = "mark"
        doc.paragraphs[3].text = "plain"
        index.note(.changed(7))
        index.note(.changed(3))
        XCTAssertEqual(index.update(doc, test), [7, 40])
        XCTAssertEqual(reads, 2, "a key reads the two paragraphs it changed, not the document")
        reads = 0
        XCTAssertEqual(index.update(doc, test), [7, 40])
        XCTAssertEqual(reads, 0, "nothing changed: nothing read")
    }

    func testAnInsertedParagraphOrAnotherDocumentReadsThemAll() {
        var index = _ParagraphIndex()
        var doc = document(10, marked: [2])
        var reads = 0
        let test = { (p: RichParagraph) -> Bool in reads += 1; return p.text == "mark" }
        _ = index.update(doc, test)
        doc.paragraphs.insert(RichParagraph(text: "mark"), at: 0)
        index.note(.inserted(at: 0, count: 1))
        reads = 0
        XCTAssertEqual(index.update(doc, test), [0, 3], "the marks below the new paragraph moved down one")
        XCTAssertEqual(reads, 11)
        // (A document of another length, no change reported: read again, not trusted.)
        reads = 0
        XCTAssertEqual(index.update(document(5, marked: [4]), test), [4])
        XCTAssertEqual(reads, 5)
        // (Every paragraph replaced, as a reload reports it.)
        index.note(.all)
        reads = 0
        XCTAssertEqual(index.update(document(5, marked: [1]), test), [1])
        XCTAssertEqual(reads, 5)
    }
}
