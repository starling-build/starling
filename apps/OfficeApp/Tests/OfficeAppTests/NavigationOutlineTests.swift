// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeText

/// W-ED-5: the Navigation pane's Headings tab — sections, drag to move, promote/demote, new headings, delete,
/// and the search hits it washes yellow.
final class NavigationOutlineTests: XCTestCase {
    /// "#n text" is a Heading n paragraph, anything else body text.
    private func doc(_ lines: [String]) -> RichDocumentController {
        let paras = lines.map { l -> RichParagraph in
            guard l.hasPrefix("#"), let sp = l.firstIndex(of: " ") else { return RichParagraph(text: l) }
            var p = RichParagraph(text: String(l[l.index(after: sp)...]))
            p.style.heading = Int(l.dropFirst().prefix { $0.isNumber })
            return p
        }
        return RichDocumentController(document: RichDocument(paragraphs: paras))
    }

    private func texts(_ c: RichDocumentController) -> [String] { c.document.paragraphs.map(\.text) }

    private let sample = ["#1 A", "a1", "#2 A.1", "a2", "#1 B", "b1", "#1 C", "c1"]

    func testOutlineAndSections() {
        let c = doc(sample + ["#1 "])
        XCTAssertEqual(c.outlineHeadings().map(\.text), ["A", "A.1", "B", "C"])
        XCTAssertEqual(c.outlineHeadings(keeping: 8).count, 5)
        XCTAssertEqual(c.headingSection(0), 0 ..< 4)
        XCTAssertEqual(c.headingSection(2), 2 ..< 4)
        XCTAssertEqual(c.headingSection(6), 6 ..< 8)
    }

    func testMoveSectionDownAndUpAndUndo() {
        let c = doc(sample)
        XCTAssertFalse(c.canMoveHeadingSection(0, before: 2), "into itself")
        XCTAssertFalse(c.canMoveHeadingSection(0, before: 4), "where it is")
        XCTAssertTrue(c.moveHeadingSection(0, before: 6))
        XCTAssertEqual(texts(c), ["B", "b1", "A", "a1", "A.1", "a2", "C", "c1"])
        XCTAssertEqual(c.selection.start.paragraph, 2)
        c.undo()
        XCTAssertEqual(texts(c), sample.map { $0.hasPrefix("#") ? String($0.split(separator: " ")[1]) : $0 })
        XCTAssertTrue(c.moveHeadingSection(6, before: 0))
        XCTAssertEqual(texts(c), ["C", "c1", "A", "a1", "A.1", "a2", "B", "b1"])
        XCTAssertTrue(c.moveHeadingSection(2, before: 8))
        XCTAssertEqual(texts(c), ["C", "c1", "B", "b1", "A", "a1", "A.1", "a2"])
    }

    func testPromoteDemoteAndNewHeadings() {
        let c = doc(sample)
        c.shiftHeadingLevel(2, by: -1)
        XCTAssertEqual(c.document.paragraphs[2].style.heading, 1)
        c.shiftHeadingLevel(0, by: -1)
        XCTAssertEqual(c.document.paragraphs[0].style.heading, 1, "Heading 1 does not promote")
        c.undo()
        XCTAssertEqual(c.document.paragraphs[2].style.heading, 2)

        c.insertHeading(.after, relativeTo: 0)
        XCTAssertEqual(c.document.paragraphs[4].text, "")
        XCTAssertEqual(c.document.paragraphs[4].style.heading, 1)
        XCTAssertEqual(c.selection.start.paragraph, 4)
        c.undo()
        c.insertHeading(.subheading, relativeTo: 4)
        XCTAssertEqual(c.document.paragraphs[6].style.heading, 2)
        c.undo()
        c.insertHeading(.before, relativeTo: 4)
        XCTAssertEqual(c.document.paragraphs[4].style.heading, 1)
        XCTAssertEqual(c.document.paragraphs[5].text, "B")
    }

    func testDeleteAndSelectSection() {
        let c = doc(sample)
        c.selectHeadingSection(0)
        XCTAssertEqual(c.selection.start, RichPosition(paragraph: 0, offset: 0))
        XCTAssertEqual(c.selection.end, RichPosition(paragraph: 3, offset: 2))
        c.deleteHeadingSection(0)
        XCTAssertEqual(texts(c), ["B", "b1", "C", "c1"])
        let one = doc(["#1 Only", "x"])
        one.deleteHeadingSection(0)
        XCTAssertEqual(texts(one), [""], "the document keeps one paragraph")
    }

    func testHighlightedHits() throws {
        let c = doc(sample)
        XCTAssertEqual(c.highlightedHits.count, 0)
        c.highlightPattern = try TextPattern("a", FindOptions())
        XCTAssertEqual(c.highlightedHits.count, 4)   // A, a1, A.1, a2 (any case)
        c.highlightPattern = nil
        XCTAssertEqual(c.highlightedHits.count, 0)
    }
}
