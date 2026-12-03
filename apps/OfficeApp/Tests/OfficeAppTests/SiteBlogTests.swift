// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import OfficeText
@testable import OfficeApp

final class SiteBlogTests: XCTestCase {
    private func words(_ n: Int, end: String = ".") -> String {
        (0 ..< n).map { "w\($0)" }.joined(separator: " ") + end
    }

    private func pngHeader(width: Int, height: Int) -> Data {
        func be(_ n: Int) -> [UInt8] { [UInt8((n >> 24) & 255), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)] }
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += be(13)
        bytes += [0x49, 0x48, 0x44, 0x52]
        bytes += be(width)
        bytes += be(height)
        bytes += [8, 6, 0, 0, 0, 0, 0, 0, 0]
        return Data(bytes)
    }

    // MARK: abstract

    func testAbstractPrefersThePagesOwnSummaryThenDescriptionThenSubject() {
        var doc = RichDocument(paragraphs: [RichParagraph(text: "Body text here.")])
        let node = SiteNode(slug: "a", title: "A")
        XCTAssertEqual(SiteBlog.abstract(node: node, doc: doc), "Body text here.")
        doc.setProperty("subject", "The subject")
        XCTAssertEqual(SiteBlog.abstract(node: node, doc: doc), "The subject")
        doc.setProperty("description", "The description")
        XCTAssertEqual(SiteBlog.abstract(node: node, doc: doc), "The description")
        var own = node
        own.summary = "  Written for the front page  "
        XCTAssertEqual(SiteBlog.abstract(node: own, doc: doc), "Written for the front page")
    }

    func testExcerptSkipsTitleHeadingsAndTablesAndStopsAtASentenceBetween40And60Words() {
        var title = RichParagraph(text: "Big title"); title.style.named = "Title"
        var heading = RichParagraph(text: "A heading"); heading.style.heading = 1
        var cell = RichParagraph(text: "cell text"); cell.cell = CellRef(table: "t", row: 0, column: 0)
        let a = words(30), b = words(15), c = words(30)   // 30, then 45 (a sentence end in range), then 75
        let doc = RichDocument(paragraphs: [title, heading, cell, RichParagraph(text: a + " " + b), RichParagraph(text: c)])
        let out = SiteBlog.excerpt(doc)
        XCTAssertEqual(out, a + " " + b)
        XCTAssertFalse(out.contains("Big title") || out.contains("heading") || out.contains("cell text"))
    }

    func testExcerptSkipsAnOpeningDateOrVersionLineWhenProseFollows() {
        let prose = "Starling Office is the documents suite of the project: Writer, Sheets and Slides, one program that runs natively and in a browser tab."
        let stamped = RichDocument(paragraphs: [RichParagraph(text: "Written 2026-12-01, the day 0.5.0 was published, at main 5de862884."), RichParagraph(text: prose)])
        XCTAssertEqual(SiteBlog.excerpt(stamped), prose)
        let versioned = RichDocument(paragraphs: [RichParagraph(text: "Version 1.6, April 9, 2026"), RichParagraph(text: prose)])
        XCTAssertEqual(SiteBlog.excerpt(versioned), prose)
        // Alone, or followed by nothing better, the line stays.
        XCTAssertEqual(SiteBlog.excerpt(RichDocument(paragraphs: [RichParagraph(text: "Version 2")])), "Version 2")
        // An ordinary short opening is not a stamp.
        XCTAssertFalse(SiteBlog.isStamp("Welcome to our garden, built together."))
    }

    func testExcerptWithOnlyLongSentencesIsCutAtAWordWithAnEllipsisAndShortTextIsWhole() {
        let long = words(120)
        let out = SiteBlog.excerpt(RichDocument(paragraphs: [RichParagraph(text: long)]))
        XCTAssertTrue(out.hasSuffix("…"))
        XCTAssertEqual(out.dropLast().split(separator: " ").count, 50)
        XCTAssertEqual(SiteBlog.excerpt(RichDocument(paragraphs: [RichParagraph(text: "Just this. And that.")])), "Just this. And that.")
        XCTAssertEqual(SiteBlog.excerpt(RichDocument()), "")
    }

    func testExcerptKeepsAnAbbreviationLikeSentenceTogetherWhenNoSpaceFollows() {
        let text = "Version 2.5 is here. " + words(44)
        XCTAssertEqual(SiteBlog.cut(text, minWords: 40, maxWords: 60), text)
    }

    // MARK: date

    func testDateIsThePagesThenTheCreatedDateThenTheFirstCommit() {
        var doc = RichDocument(paragraphs: [RichParagraph(text: "x")])
        var node = SiteNode(slug: "a", title: "A")
        XCTAssertEqual(SiteBlog.date(node: node, doc: doc, firstCommit: "2026-03-04T10:00:00+02:00"), "2026-03-04")
        doc.setProperty("created", "2025-11-30T23:59:00Z")
        XCTAssertEqual(SiteBlog.date(node: node, doc: doc, firstCommit: "2026-03-04T10:00:00+02:00"), "2025-11-30")
        node.date = "2026-12-02"
        XCTAssertEqual(SiteBlog.date(node: node, doc: doc, firstCommit: nil), "2026-12-02")
        node.date = "not a date"
        XCTAssertEqual(SiteBlog.date(node: node, doc: doc, firstCommit: nil), "2025-11-30")
        XCTAssertNil(SiteBlog.isoDay("2026-02-30"))
        XCTAssertEqual(SiteBlog.isoDay("2024-02-29"), "2024-02-29")
        XCTAssertEqual(SiteBlog.display("2026-12-02"), "December 2, 2026")
    }

    func testPostsAreNewestFirstAndEqualDatesKeepTheSitesOrder() {
        let posts = [("a", "2026-01-01"), ("b", "2026-05-01"), ("c", nil), ("d", "2026-05-01")].map {
            SiteBlog.Post(slug: $0.0, title: $0.0, date: $0.1, abstract: "", cover: nil)
        }
        XCTAssertEqual(SiteBlog.newestFirst(posts).map(\.slug), ["b", "d", "a", "c"])
    }

    // MARK: cover

    func testCoverIsTheChosenFileElseTheFirstRealPictureInTheDocument() throws {
        let tiny = ImageAttachment.inserted(data: pngHeader(width: 16, height: 16), name: "i.png", pixelWidth: 16, pixelHeight: 16, maxWidth: 100)
        let real = ImageAttachment.inserted(data: pngHeader(width: 400, height: 300), name: "p.png", pixelWidth: 400, pixelHeight: 300, maxWidth: 400)
        let banner = ImageAttachment.inserted(data: pngHeader(width: 1400, height: 260), name: "b.png", pixelWidth: 1400, pixelHeight: 260, maxWidth: 400)
        let doc = RichDocument(paragraphs: [RichParagraph(text: "t"), RichParagraph(image: tiny), RichParagraph(image: banner), RichParagraph(image: real)])
        let node = SiteNode(slug: "a", title: "A")
        // The tiny icon is skipped; a banner is fine, the card crops it.
        XCTAssertEqual(SiteBlog.cover(node: node, doc: doc, files: [:])?.data, banner.data)
        XCTAssertNotEqual(real.data, banner.data)
        XCTAssertNil(SiteBlog.cover(node: node, doc: RichDocument(paragraphs: [RichParagraph(text: "t")]), files: [:]))
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0])
        var chosen = node
        chosen.cover = "pages/covers/a.jpg"
        XCTAssertEqual(SiteBlog.cover(node: chosen, doc: doc, files: ["pages/covers/a.jpg": jpeg])?.ext, "jpg")
        // A chosen cover that is missing, not a picture or outside pages/ is no cover, not the document's picture.
        XCTAssertNil(SiteBlog.cover(node: chosen, doc: doc, files: [:]))
        chosen.cover = "pages/../site.json"
        XCTAssertNil(SiteBlog.cover(node: chosen, doc: doc, files: ["pages/../site.json": jpeg]))
        chosen.cover = "pages/notes.txt"
        XCTAssertNil(SiteBlog.cover(node: chosen, doc: doc, files: ["pages/notes.txt": Data("hello".utf8)]))
    }

    func testABigCoverIsShrunkToAJpegUnder150KBAndAPngRoundTripsThroughTheDecoder() throws {
        var px = [UInt8](repeating: 255, count: 2400 * 900 * 4)
        var seed: UInt32 = 7
        for i in 0 ..< 2400 * 900 {
            seed = seed &* 1664525 &+ 1013904223
            px[i * 4] = UInt8(truncatingIfNeeded: (i % 2400) / 10 + Int(seed >> 28))
            px[i * 4 + 1] = UInt8(truncatingIfNeeded: (i / 2400) / 4)
            px[i * 4 + 2] = UInt8(truncatingIfNeeded: seed >> 24)
        }
        let png = MediaPoster.encode(px, width: 2400, height: 900)
        let back = try XCTUnwrap(SiteImage.decode(png))
        XCTAssertEqual(back.width, 2400)
        XCTAssertEqual(back.rgba, px)
        let small = try XCTUnwrap(SiteBlog.shrunk(png, ext: "png"))
        XCTAssertEqual(small.ext, "jpg")
        XCTAssertLessThanOrEqual(small.data.count, SiteBlog.coverMaxBytes)
        let jpeg = try XCTUnwrap(SiteImage.decode(small.data))
        XCTAssertLessThanOrEqual(jpeg.width, 1200)
        XCTAssertEqual(jpeg.width * 900, jpeg.height * 2400, accuracy: jpeg.width + 2400)
        // A picture that is already small is not touched.
        let tiny = MediaPoster.encode([UInt8](repeating: 200, count: 100 * 80 * 4), width: 100, height: 80)
        XCTAssertEqual(SiteBlog.shrunk(tiny, ext: "png")?.data, tiny)
    }

    // MARK: the JSON option

    func testTheBlogOptionRoundTripsThroughSiteJsonAndIsValidated() throws {
        let data = Data(#"{"title":"T","pages":[{"slug":"a","title":"A","summary":"S","cover":"pages/c.png","date":"2026-01-02"}],"details":{"version":1,"layout":"blog"}}"#.utf8)
        let config = try SiteBuilder.decodeConfig(data)
        XCTAssertEqual(config.details?.layout, "blog")
        XCTAssertEqual(config.pages[0].summary, "S")
        XCTAssertEqual(config.pages[0].cover, "pages/c.png")
        XCTAssertEqual(config.pages[0].date, "2026-01-02")
        XCTAssertTrue(SiteBuilder.manifest(from: config).isBlog)
        XCTAssertEqual(SiteBuilder.manifest(from: config).route("a"), "/a/")
        XCTAssertThrowsError(try SitePublicationDetails(layout: "magazine").validated())
        XCTAssertNil(try SitePublicationDetails(layout: "").validated().layout)
        // Without the option a home page keeps the base route.
        var plain = config
        plain.details = nil
        XCTAssertEqual(SiteBuilder.manifest(from: plain).route("a"), "/")
    }

    // MARK: publishing

    func testPublishingABlogWritesAFrontPageOfCardsAndKeepsEveryPostsOwnRoute() throws {
        let finished = expectation(description: "build")
        var failure: Error?
        let worker = Thread {
            do {
                initializeHeadlessText()
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: root) }
                let repo = try SiteCreation.create(title: "Field Notes", parent: root.path)
                let web = root.appendingPathComponent("web")
                try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
                try Data("<html><head></head><body></body></html>".utf8).write(to: web.appendingPathComponent("index.html"))
                try SiteStageSupport.writeCompressed(Data([0, 97, 115, 109]), at: web.appendingPathComponent("app.wasm").path)
                // A second post with a picture and a date of its own.
                let picture = ImageAttachment.inserted(data: self.pngHeader(width: 320, height: 200), name: "p.png", pixelWidth: 320, pixelHeight: 200, maxWidth: 300)
                let doc = RichDocument(paragraphs: [RichParagraph(text: "Second post"), RichParagraph(image: picture),
                                                    RichParagraph(text: "It rained <all> day & we stayed in.")])
                try RichDocumentEnvelope.encode(doc).write(to: URL(fileURLWithPath: repo + "/pages/second.json"))
                var config = try SiteBuilder.readConfig(repo)
                config.pages.append(SiteNode(slug: "second", title: "Second <post>", date: "2099-01-01"))
                config.pages[0].summary = "The welcome abstract."
                config.pages[0].date = "2098-06-01"
                config.details = SitePublicationDetails(summary: "Short notes & photos.", layout: "blog")
                try SiteBuilder.writeConfig(config, to: repo)
                let out = root.appendingPathComponent("site").path
                _ = try SiteBuilder.build(repo: repo, out: out, web: web.path, base: "/notes/")
                let front = try String(contentsOfFile: out + "/index.html", encoding: .utf8)
                XCTAssertFalse(front.containsSubstring("app.wasm"))
                XCTAssertFalse(front.containsSubstring("<script"))
                XCTAssertTrue(front.containsSubstring("<h1 class=\"name\"><a href=\"/notes/\">Field Notes</a></h1>"))
                XCTAssertTrue(front.containsSubstring("Short notes &amp; photos."))
                XCTAssertTrue(front.containsSubstring("The welcome abstract."))
                XCTAssertTrue(front.containsSubstring("It rained &lt;all&gt; day &amp; we stayed in."))
                XCTAssertTrue(front.containsSubstring("Second &lt;post&gt;"))
                XCTAssertTrue(front.containsSubstring("January 1, 2099"))
                XCTAssertTrue(front.containsSubstring("href=\"/notes/second/\""))
                XCTAssertTrue(front.containsSubstring("href=\"/notes/welcome/\""))
                XCTAssertTrue(front.containsSubstring("/notes/second/cover.png"))
                // Newest first, and only the post with a picture has a cover.
                XCTAssertLessThan(try XCTUnwrap(front.rangeOfSubstring("Second &lt;post&gt;")).lowerBound,
                                  try XCTUnwrap(front.rangeOfSubstring("The welcome abstract.")).lowerBound)
                XCTAssertFalse(front.containsSubstring("/notes/welcome/cover"))
                XCTAssertTrue(FileManager.default.fileExists(atPath: out + "/second/cover.png"))
                // Every post keeps its route, the former home too, and says how to get back.
                for slug in ["welcome", "second"] {
                    let post = try String(contentsOfFile: out + "/\(slug)/index.html", encoding: .utf8)
                    XCTAssertTrue(post.containsSubstring("Back to all posts"), slug)
                    XCTAssertTrue(post.containsSubstring("<a href=\"/notes/\">"), slug)
                }
                let manifest = try String(contentsOfFile: out + "/manifest.json", encoding: .utf8)
                XCTAssertTrue(manifest.containsSubstring("\"layout\":\"blog\""))
                // Without the option the home route is still the reader.
                config.details = nil
                try SiteBuilder.writeConfig(config, to: repo)
                _ = try SiteBuilder.build(repo: repo, out: out, web: web.path, base: "/notes/")
                let plain = try String(contentsOfFile: out + "/index.html", encoding: .utf8)
                XCTAssertTrue(plain.containsSubstring("starling-publication"))
                XCTAssertFalse(plain.containsSubstring("class=\"blog\""))
            } catch { failure = error }
            finished.fulfill()
        }
        worker.stackSize = 8 * 1024 * 1024
        worker.start()
        wait(for: [finished], timeout: 120)
        if let failure { throw failure }
    }
}
