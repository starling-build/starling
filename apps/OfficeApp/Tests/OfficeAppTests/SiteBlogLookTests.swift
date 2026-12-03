// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import OfficeText
@testable import OfficeApp

/// The blog's look: reading time, the feed, the share tags and the front page with one post or several.
final class SiteBlogLookTests: XCTestCase {
    private let site = URL(string: "https://example.github.io/blog/")
    private func post(_ slug: String, _ title: String, day: String?, cover: String? = "cover.png", minutes: Int = 4) -> SiteBlog.Post {
        SiteBlog.Post(slug: slug, title: title, date: day, abstract: "About \(title) & more.", cover: cover, minutes: minutes, author: "Ada")
    }

    /// A phone reader scrolled into a post gets a slim bar: the masthead leaves the screen but not the page.
    func testScrolledPhoneHidesMastheadFromViewOnly() {
        let rule = SiteBlog.css.components(separatedBy: "\n").first { $0.contains("blogpost.reading .masthead") } ?? ""
        XCTAssertTrue(rule.contains("blogpost.reading .colophon"))
        XCTAssertTrue(rule.hasPrefix("@media (max-width:640px)"))
        XCTAssertTrue(rule.contains("clip-path:inset(50%)"))
        XCTAssertFalse(rule.contains("display:none"))
        XCTAssertFalse(rule.contains("visibility:hidden"))
    }

    func testReaderFocusRingIsForTheKeyboardOnly() {
        XCTAssertTrue(SiteBlog.css.contains("body.blogpost canvas{outline:none}"))
        XCTAssertTrue(SiteBlog.css.contains("html.keyboard body.blogpost canvas:focus{outline:3px"))
        XCTAssertTrue(SiteBlog.focusScript.contains("e.key === 'Tab'"))
        XCTAssertTrue(SiteBlog.focusScript.contains("'pointerdown'"))
    }

    func testReadingTime() {
        XCTAssertEqual(SiteBlog.readingMinutes(""), 1)
        XCTAssertEqual(SiteBlog.readingMinutes("one two three"), 1)
        XCTAssertEqual(SiteBlog.readingMinutes(Array(repeating: "word", count: 230).joined(separator: " ")), 1)
        XCTAssertEqual(SiteBlog.readingMinutes(Array(repeating: "word", count: 231).joined(separator: " ")), 2)
        XCTAssertEqual(SiteBlog.readingMinutes(Array(repeating: "word", count: 2300).joined(separator: " ")), 10)
        XCTAssertEqual(SiteBlog.readingMinutes(String(repeating: "字", count: 800)), 2)
        XCTAssertEqual(SiteBlog.readingLabel(7), "7 min read")
    }

    func testNameDefaultsToStarlingBlog() {
        XCTAssertEqual(SiteBlog.name("  "), "Starling blog")
        XCTAssertEqual(SiteBlog.name("Field notes"), "Field notes")
    }

    func testFeedHasEachPostWithTitleSummaryDateAndLink() {
        let xml = SiteBlog.feed(base: "/blog/", title: "Starling blog", details: SitePublicationDetails(summary: "Notes"),
                                posts: [post("old", "Old", day: "2026-01-02"), post("new", "New <b>", day: "2026-03-04")], canonical: site)
        XCTAssertTrue(xml.hasPrefix("<?xml"))
        XCTAssertTrue(xml.contains("<feed xmlns=\"http://www.w3.org/2005/Atom\""))
        XCTAssertTrue(xml.contains("<title>Starling blog</title>"))
        XCTAssertTrue(xml.contains("<subtitle>Notes</subtitle>"))
        XCTAssertTrue(xml.contains("href=\"https://example.github.io/blog/feed.xml\""))
        XCTAssertTrue(xml.contains("<id>https://example.github.io/blog/new/</id>"))
        XCTAssertTrue(xml.contains("<title>New &lt;b&gt;</title>"))
        XCTAssertTrue(xml.contains("<summary>About Old &amp; more.</summary>"))
        XCTAssertTrue(xml.contains("<published>2026-03-04T00:00:00Z</published>"))
        XCTAssertTrue(xml.contains("<updated>2026-03-04T00:00:00Z</updated>"), "the feed is as new as its newest post")
        XCTAssertLessThan(xml.range(of: "<title>New")!.lowerBound, xml.range(of: "<title>Old")!.lowerBound, "newest first")
        XCTAssertEqual(xml.components(separatedBy: "<entry>").count - 1, 2)
    }

    func testFeedWithoutAnAddressStillLinksByPath() {
        let xml = SiteBlog.feed(base: "/blog/", title: "", details: nil, posts: [post("a", "A", day: nil)], canonical: nil)
        XCTAssertTrue(xml.contains("href=\"/blog/a/\""))
        XCTAssertTrue(xml.contains("<title>Starling blog</title>"))
    }

    func testFrontPageMetaTags() {
        let html = SiteBlog.frontPage(base: "/blog/", title: "Starling blog", details: SitePublicationDetails(summary: "Notes from the team"),
                                      posts: [post("a", "A", day: "2026-03-04")], canonical: site)
        for tag in ["<title>Starling blog</title>", "<link rel=\"canonical\" href=\"https://example.github.io/blog/\">",
                    "<meta property=\"og:image\" content=\"https://example.github.io/blog/a/cover.png\">",
                    "<meta name=\"twitter:card\" content=\"summary_large_image\">",
                    "<link rel=\"icon\" href=\"/blog/favicon.svg\"", "<link rel=\"alternate\" type=\"application/atom+xml\"",
                    "<meta name=\"description\" content=\"Notes from the team\">"] {
            XCTAssertTrue(html.contains(tag), tag)
        }
    }

    func testOnePostIsAFeatureAlone() {
        let html = SiteBlog.frontPage(base: "/blog/", title: "Starling blog", details: nil, posts: [post("a", "Only post", day: "2026-03-04")], canonical: site)
        XCTAssertTrue(html.contains("class=\"feature\""))
        XCTAssertTrue(html.contains("Only post"))
        XCTAssertTrue(html.contains("4 min read"))
        XCTAssertTrue(html.contains("March 4, 2026"))
        XCTAssertFalse(html.contains("Earlier posts"), "no list under a lone feature")
        XCTAssertTrue(html.contains("Made with Starling Office"))
        XCTAssertTrue(html.contains("© 2026"))
        XCTAssertTrue(html.contains("href=\"/blog/feed.xml\""))
    }

    func testOnePostWithoutACoverStillHasAFeature() {
        let html = SiteBlog.frontPage(base: "/blog/", title: "T", details: nil, posts: [post("a", "No cover", day: nil, cover: nil)], canonical: nil)
        XCTAssertTrue(html.contains("class=\"feature\""))
        XCTAssertFalse(html.contains("class=\"cover\""))
        XCTAssertFalse(html.contains("og:image"))
        XCTAssertTrue(html.contains("name=\"twitter:card\" content=\"summary\""))
    }

    func testSeveralPostsFeatureTheNewestAndListTheRest() {
        let html = SiteBlog.frontPage(base: "/blog/", title: "T", details: nil,
                                      posts: [post("old", "Older one", day: "2026-01-01"), post("new", "Newest one", day: "2026-06-01")], canonical: site)
        let feature = html.range(of: "class=\"feature\"")!.lowerBound
        XCTAssertLessThan(feature, html.range(of: "Newest one")!.lowerBound)
        XCTAssertTrue(html.contains("Earlier posts"))
        XCTAssertGreaterThan(html.range(of: "Older one")!.lowerBound, html.range(of: "Earlier posts")!.lowerBound)
    }

    func testAuthorIsTheBylineThenARealLookingName() {
        XCTAssertEqual(SiteBlog.authorName(creator: "starling", byline: nil, blog: "Starling blog"), "Starling blog")
        XCTAssertEqual(SiteBlog.authorName(creator: "Ada Lovelace", byline: nil, blog: "Starling blog"), "Ada Lovelace")
        XCTAssertEqual(SiteBlog.authorName(creator: "ada@example.org", byline: nil, blog: "B"), "B")
        XCTAssertEqual(SiteBlog.authorName(creator: "Ada Lovelace", byline: "The Starling team", blog: "B"), "The Starling team")
        XCTAssertEqual(SiteBlog.authorName(creator: "Office 365", byline: "  ", blog: "B"), "B")
    }

    func testPostPageHasTheFrontPagesMastheadAndFooterAndDarkFlag() {
        let p = post("a", "A post", day: "2026-03-04")
        var head = SiteBlog.PostHead(name: "Starling blog", post: p, image: nil)
        head.tagline = "Notes from the team"
        head.year = 2026
        let page = SiteShellPage.render(template: "<html><head><title>x</title></head><body><canvas id=\"starling\"></canvas>\nargs: [],</body></html>", base: "/blog/", route: "/blog/a/",
                                        title: "A post", siteTitle: "Starling blog", description: "d", text: "t", blog: head)
        XCTAssertTrue(page.contains("<p class=\"name\"><a href=\"/blog/\">Starling blog</a></p>"))
        XCTAssertTrue(page.contains("<p class=\"tagline\">Notes from the team</p>"))
        XCTAssertTrue(page.contains("<footer class=\"colophon\">"))
        XCTAssertTrue(page.contains("Libre Franklin"))
        XCTAssertTrue(page.contains("prefers-color-scheme: dark"))
        XCTAssertTrue(page.contains("class=\"starling-publication blog blogpost\""))
        XCTAssertFalse(page.contains("<h1 class=\"name\">"))
    }

    func testPostPageHeadCarriesTitleImageAndFeed() {
        let p = post("a", "A post", day: "2026-03-04")
        let head = SiteBlog.PostHead(name: "Starling blog", post: p, image: "https://example.github.io/blog/a/cover.png")
        let page = SiteShellPage.render(template: "<html><head><title>x</title></head><body>b</body></html>", base: "/blog/", route: "/blog/a/",
                                        title: "A post", siteTitle: "Starling blog", description: "d", text: "t", canonical: URL(string: "https://example.github.io/blog/a/"),
                                        blog: head)
        XCTAssertTrue(page.contains("<title>A post — Starling blog</title>"))
        XCTAssertTrue(page.contains("<meta name=\"twitter:image\" content=\"https://example.github.io/blog/a/cover.png\">"))
        XCTAssertTrue(page.contains("<meta property=\"article:published_time\" content=\"2026-03-04\">"))
        XCTAssertTrue(page.contains("rel=\"canonical\" href=\"https://example.github.io/blog/a/\""))
        XCTAssertTrue(page.contains("favicon.svg"))
    }

    func testManifestCarriesAuthorMinutesAndSummary() {
        let m = SiteManifest(title: "T", base: "/blog/", home: "a", pages: [SiteNode(slug: "a", title: "A")])
            .withDates(["a": "2026-03-04"], authors: ["a": "Ada"], minutes: ["a": 5], summaries: ["a": "Dek"])
        XCTAssertEqual(m.pages[0].author, "Ada")
        XCTAssertEqual(m.pages[0].minutes, 5)
        XCTAssertEqual(m.pages[0].summary, "Dek")
    }
}
