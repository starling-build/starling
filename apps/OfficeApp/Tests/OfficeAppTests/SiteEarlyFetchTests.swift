// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeText
@testable import OfficeApp

/// R-WEB-7: a shell page names what the app asks for first (the manifest, the page's head, the faces its first paragraphs
/// use) so the browser fetches them beside the app, not once the app has run far enough to ask.
final class SiteEarlyFetchTests: XCTestCase {
    func testTheShellPagePreloadsTheManifestAndTheHeadAndNamesTheFonts() {
        let html = SiteShellPage.render(template: "<html><head><title>Reader</title></head><body></body></html>",
                                        base: "/blog/", route: "/blog/post/", title: "Post", siteTitle: "Blog",
                                        description: "", text: "",
                                        preload: ["manifest.json", "pages/post.json"], fontFamilies: ["Calibri", "Carlito"])
        XCTAssertTrue(html.contains(#"<link rel="preload" as="fetch" crossorigin="anonymous" href="manifest.json">"#))
        XCTAssertTrue(html.contains(#"<link rel="preload" as="fetch" crossorigin="anonymous" href="pages/post.json">"#))
        XCTAssertTrue(html.contains(#"<meta name="starling-fonts" content="Calibri,Carlito">"#))
        // After the base, so the hrefs resolve against the site's folder.
        let base = html.range(of: #"<base href="/blog/">"#)!.lowerBound, link = html.range(of: "rel=\"preload\"")!.lowerBound
        XCTAssertLessThan(base, link)
    }

    func testAPageWithNoEarlyFetchesHasNone() {
        let html = SiteShellPage.render(template: "<html><head><title>Reader</title></head><body></body></html>",
                                        base: "/", route: "/", title: "Post", siteTitle: "Blog", description: "", text: "")
        XCTAssertFalse(html.contains("preload"))
        XCTAssertFalse(html.contains("starling-fonts"))
    }

    func testTheHeadsFontsAreTheFirstParagraphsFamiliesUnderBothSpellings() {
        var doc = RichDocument()
        var a = RichParagraph(text: "Title")
        a.runs[0].style.fontFamily = "Calibri"
        var late = RichParagraph(text: "Much later")
        late.runs[0].style.fontFamily = "Wingdings 7"
        doc.paragraphs = [a] + Array(repeating: RichParagraph(text: "body"), count: 60) + [late]
        let families = SiteBuilder.headFontFamilies(doc)
        XCTAssertTrue(families.contains("Calibri"))
        XCTAssertTrue(families.contains(OfficeFonts.substitute("Calibri")))
        XCTAssertTrue(families.contains(OfficeFonts.defaultFamily), "text that names no face takes the document's")
        XCTAssertFalse(families.contains("Wingdings 7"), "a face only the page's tail names is not part of the head")
    }
}
