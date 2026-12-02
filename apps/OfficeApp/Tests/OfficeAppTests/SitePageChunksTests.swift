// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp
@testable import OfficeText

/// R-WEB-6: a big page is published as a small head plus further parts, and the parts put back give the page whole.
final class SitePageChunksTests: XCTestCase {
    private func bigDocument(_ n: Int = 400) -> RichDocument {
        var paragraphs: [RichParagraph] = []
        for i in 0 ..< n {
            let words = (0 ..< 40 + i % 30).map { "word\(i)x\($0)" }.joined(separator: " ")
            paragraphs.append(RichParagraph(text: "Paragraph \(i): " + words + "."))
        }
        return RichDocument(paragraphs: paragraphs)
    }

    private func temp() throws -> String {
        let dir = NSTemporaryDirectory() + "/page-chunks-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    private func shape(_ document: RichDocument, _ setup: PageSetup?, growingFrom head: Int? = nil) -> (Int, Double) {
        let layout = RichLayout(theme: RichTextTheme(fontFamily: "Calibri"), paragraphCount: document.paragraphs.count)
        layout.pageSetup = setup
        layout.width = (setup?.columnWidth ?? 468) * 96 / 72
        layout.ensureLaidOut(document)
        return (layout.pageCount, layout.totalHeight)
    }

    func testABigPageIsSplitAndTheHeadIsSmall() throws {
        let json = try RichDocumentEnvelope.encode(bigDocument(), pageSetup: .letter)
        let out = try temp()
        let head = try SitePageChunks.split(json, into: out)
        XCTAssertLessThan(head.count, json.count / 3)
        let page = try XCTUnwrap(SiteFiles.decodePage(head))
        XCTAssertFalse(page.chunks.isEmpty)
        XCTAssertLessThan(page.document.paragraphs.count, 400)
        XCTAssertGreaterThanOrEqual(page.document.paragraphs.count, SitePageChunks.headMinParagraphs)
        var all = page.document.paragraphs
        for c in page.chunks {
            let part = try RichDocumentEnvelope.decodeParagraphs(Data(contentsOf: URL(fileURLWithPath: out + "/pages/" + c.file)))
            XCTAssertEqual(part.count, c.count)
            all += part
        }
        let whole = try XCTUnwrap(SiteFiles.decodePage(json))
        XCTAssertEqual(all.count, whole.document.paragraphs.count)
        XCTAssertEqual(all.map { $0.text }, whole.document.paragraphs.map { $0.text }, "the parts in order are the page")
    }

    func testASmallPageStaysWhole() throws {
        let json = try RichDocumentEnvelope.encode(bigDocument(30), pageSetup: .letter)
        let out = try temp()
        XCTAssertEqual(try SitePageChunks.split(json, into: out), json)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out + "/pages/chunks"))
    }

    func testAChunkedLoadLaysOutLikeAWholeLoad() throws {
        let json = try RichDocumentEnvelope.encode(bigDocument(), pageSetup: .letter)
        let out = try temp()
        let page = try XCTUnwrap(SiteFiles.decodePage(try SitePageChunks.split(json, into: out)))
        let whole = try XCTUnwrap(SiteFiles.decodePage(json))
        // As the reader does it: the head, then the parts added as the loaded paragraphs double.
        let controller = RichDocumentController(document: page.document)
        var held: [RichParagraph] = []
        for c in page.chunks {
            held += try RichDocumentEnvelope.decodeParagraphs(Data(contentsOf: URL(fileURLWithPath: out + "/pages/" + c.file)))
            if held.count >= controller.document.paragraphs.count { controller.extend(with: held); held = [] }
        }
        if !held.isEmpty { controller.extend(with: held) }
        let a = shape(controller.document, page.pageSetup), b = shape(whole.document, whole.pageSetup)
        XCTAssertEqual(a.0, b.0)
        XCTAssertEqual(a.1, b.1, accuracy: 0.001)
        XCTAssertGreaterThan(a.0, 3)
    }

    func testTheCountShowsEllipsisUntilTheLastPart() {
        let controller = RichDocumentController(document: bigDocument(5))
        XCTAssertNil(controller.pageCountText)
        controller.pageCountText = "…"
        controller.extend(with: [RichParagraph(text: "more")])
        XCTAssertEqual(controller.document.paragraphs.count, 6)
        XCTAssertEqual(controller.pageCountText, "…")
    }
}
