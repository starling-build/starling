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

    /// The reader's way: one layout kept, the head laid out, then each part appended and the layout told so.
    private func streamedShape(_ page: SitePage, parts: [[RichParagraph]]) -> (Int, Double, Int) {
        let controller = RichDocumentController(document: page.document)
        let layout = RichLayout(theme: RichTextTheme(fontFamily: "Calibri"), paragraphCount: page.document.paragraphs.count)
        layout.pageSetup = page.pageSetup
        layout.width = (page.pageSetup?.columnWidth ?? 468) * 96 / 72
        layout.apply(controller.drainChanges(), paragraphCount: controller.document.paragraphs.count)
        layout.ensureLaidOut(controller.document)
        for part in parts {
            DocxFormat.registerKeptObjects(in: controller.document, only: part)
            controller.extend(with: part)
            layout.apply(controller.drainChanges(), paragraphCount: controller.document.paragraphs.count)
            layout.ensureLaidOut(controller.document)
        }
        return (layout.pageCount, layout.totalHeight, controller.document.paragraphs.count)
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

    func testTheHeadListsEverySectionOfTheWholePage() throws {
        var doc = bigDocument()
        var landscape = PageSetup.letter
        landscape.width = 792; landscape.height = 612
        doc.paragraphs[150].style.sectionPage = landscape
        doc.paragraphs[150].style.sectionXML = "<w:sectPr/>"
        doc.paragraphs[300].style.sectionBreaksPage = true
        doc.paragraphs[300].style.sectionXML = "<w:sectPr/>"
        let json = try RichDocumentEnvelope.encode(doc, pageSetup: .letter)
        let page = try XCTUnwrap(SiteFiles.decodePage(try SitePageChunks.split(json, into: try temp())))
        XCTAssertLessThan(page.document.paragraphs.count, 150, "the section ends are in later parts")
        XCTAssertEqual(page.sections.map { $0.endsAtParagraph }.prefix(2), [150, 300])
        XCTAssertEqual(page.sections[0].setup, landscape)
        XCTAssertEqual(page.sections[1].breaksPage, true)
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
        var parts: [[RichParagraph]] = []
        for c in page.chunks { parts.append(try RichDocumentEnvelope.decodeParagraphs(Data(contentsOf: URL(fileURLWithPath: out + "/pages/" + c.file)))) }
        let a = streamedShape(page, parts: parts), b = shape(whole.document, whole.pageSetup)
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

    /// The 50 largest Word files of the corpus, each split into many small parts and put back as the reader does
    /// (each part appended to one kept layout): same page count and same height as the file loaded whole.
    func testFiftyLargeCorpusFilesLayOutTheSameChunkedAsWhole() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test/corpus/docx/docs")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { throw XCTSkip("the corpus is not checked out") }
        let files = names.filter { $0.hasSuffix(".docx") }.compactMap { n -> (String, Int)? in
            let size = (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(n).path)[.size] as? Int) ?? 0
            return size < 3_000_000 ? (n, size) : nil
        }.sorted { $0.1 > $1.1 }.prefix(50)
        var checked = 0
        for (name, _) in files {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                  let opened = try? DocxFormat.read(data), opened.document.paragraphs.count > 30 else { continue }
            let json = try RichDocumentEnvelope.encode(opened.document, pageSetup: opened.pageSetup)
            let out = try temp()
            let head = try SitePageChunks.split(json, into: out, headBytes: 30_000, chunkBytes: 60_000, minRest: 0)
            let page = try XCTUnwrap(SiteFiles.decodePage(head), name)
            let whole = try XCTUnwrap(SiteFiles.decodePage(json), name)
            XCTAssertFalse(page.chunks.isEmpty, name)
            var parts: [[RichParagraph]] = []
            for c in page.chunks { parts.append(try RichDocumentEnvelope.decodeParagraphs(Data(contentsOf: URL(fileURLWithPath: out + "/pages/" + c.file)))) }
            let a = streamedShape(page, parts: parts), b = shape(whole.document, whole.pageSetup)
            XCTAssertEqual(a.2, whole.document.paragraphs.count, name)
            XCTAssertEqual(a.0, b.0, "\(name): page count")
            XCTAssertEqual(a.1, b.1, accuracy: 0.001, "\(name): height")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 20)
    }

    /// The shape groups of the Office suite post (its "stack at a glance" diagram sits in a later part) are drawn with
    /// their fills and lines when the page arrives in parts: each part's drawings are registered as it arrives.
    func testShapeGroupsInLaterPartsAreRegisteredAsTheyArrive() throws {
        let path = "/data/s/amd-6/blog-demo/site-demo/pages/starling-office-suite-33-pages-written-by-its-agent.json"
        guard let json = FileManager.default.contents(atPath: path) else { throw XCTSkip("the site-demo post is not here") }
        let out = try temp()
        let page = try XCTUnwrap(SiteFiles.decodePage(try SitePageChunks.split(json, into: out, headBytes: 20_000, chunkBytes: 60_000, minRest: 1)))
        func groups(_ ps: [RichParagraph]) -> [ImageAttachment] {
            ps.compactMap { $0.image }.filter { ($0.sourceXML ?? "").contains("wpg:wgp") }
        }
        XCTAssertTrue(groups(page.document.paragraphs).allSatisfy { WriterGroups.has($0) })
        var later: [ImageAttachment] = []
        var parts: [[RichParagraph]] = []
        for c in page.chunks {
            let part = try RichDocumentEnvelope.decodeParagraphs(Data(contentsOf: URL(fileURLWithPath: out + "/pages/" + c.file)))
            later += groups(part); parts.append(part)
        }
        XCTAssertFalse(later.isEmpty, "the diagram is in a later part")
        XCTAssertTrue(later.allSatisfy { !WriterGroups.has($0) }, "the head's registration does not see a later part")
        for part in parts { DocxFormat.registerKeptObjects(in: page.document, only: part) }
        XCTAssertTrue(later.allSatisfy { WriterGroups.has($0) }, "every shape group of a later part is registered")
    }
}
