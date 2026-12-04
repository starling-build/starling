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

    /// A web stage's manifest as `build/web-app.sh` writes it, in the shape this reads.
    private static let manifest: [SiteFaces.Face] = {
        var entries: [String] = []
        func family(_ file: String, _ name: String, _ styles: [String]) {
            for s in styles { entries.append(#"{"url":"fonts/\#(file)-\#(s).ttf","families":["\#(name)"]}"#) }
        }
        let all = ["Regular", "Bold", "Italic", "BoldItalic"]
        family("Selawik", "Selawik", ["Regular", "Semibold"])
        family("Carlito", "Carlito", all)
        family("LiberationMono", "Liberation Mono", all)
        family("LibreFranklin", "Libre Franklin", all)
        entries.append(#"{"url":"fonts/DejaVuSans.ttf","families":["DejaVu Sans"],"fallback":true}"#)
        entries.append(#"{"url":"fonts/NotoSansSC.ttf","families":["Noto Sans SC"],"scripts":["cjk-sc"],"lazy":true}"#)
        return SiteFaces.faces(manifest: Data("[\(entries.joined(separator: ","))]".utf8))
    }()

    private func run(_ text: String, _ family: String?, bold: Bool = false, italic: Bool = false) -> RichParagraph {
        var p = RichParagraph(text: text)
        p.runs[0].style.fontFamily = family
        p.runs[0].style.bold = bold
        p.runs[0].style.italic = italic
        return p
    }

    func testAnEnglishCalibriAndConsolasPostListsCarlitoAndLiberationMonoOnly() {
        var doc = RichDocument()
        doc.paragraphs = [run("A post", "Calibri", bold: true), run("Its words.", nil),
                          run("let x = 1", "Consolas")]
        XCTAssertEqual(SiteFaces.postFaces(doc, faces: Self.manifest, header: false),
                       ["Carlito-Regular", "Carlito-Bold", "LiberationMono-Regular"])
    }

    func testABlogPostsHeaderAddsItsOwnFaceAndAStyleAFamilyLacksTakesTheNearest() {
        var doc = RichDocument()
        doc.paragraphs = [run("menu", "Selawik", bold: true, italic: true)]
        XCTAssertEqual(SiteFaces.postFaces(doc, faces: Self.manifest, header: true),
                       ["Carlito-Regular", "LibreFranklin-Regular", "LibreFranklin-Bold", "Selawik-Semibold"])
    }

    func testAFaceOnlyALaterPageDrawsIsNamedForAfterTheApp() {
        var doc = RichDocument()
        doc.paragraphs = (0..<60).map { run("line \($0)", "Calibri") } + [run("aside", "Calibri", italic: true)]
        var quote = run("said", "Calibri", bold: true)
        quote.style.named = "Quote"
        doc.paragraphs.append(quote)
        let head = SiteBuilder.head(of: doc)
        XCTAssertEqual(SiteFaces.postFaces(head, faces: Self.manifest, header: false), ["Carlito-Regular"])
        XCTAssertEqual(SiteFaces.laterFaces(doc, head: head, faces: Self.manifest), ["Carlito-Italic", "Carlito-BoldItalic"])
        let html = SiteShellPage.render(template: "<html><head><title>R</title></head><body></body></html>", base: "/",
                                        route: "/p/", title: "P", siteTitle: "B", description: "", text: "",
                                        laterFaces: ["Carlito-Italic"])
        XCTAssertTrue(html.contains(#"<meta name="starling-faces-later" content="Carlito-Italic">"#))
    }

    func testTheShellPageNamesThePostsFaces() {
        let html = SiteShellPage.render(template: "<html><head><title>Reader</title></head><body></body></html>",
                                        base: "/", route: "/p/", title: "Post", siteTitle: "Blog", description: "", text: "",
                                        faces: ["Carlito-Regular", "LiberationMono-Regular"])
        XCTAssertTrue(html.contains(#"<meta name="starling-faces" content="Carlito-Regular,LiberationMono-Regular">"#))
    }

    func testACutFaceTakesTheFamilyAndTheWholeOneWaitsBehindIt() {
        let entries: [[String: Any]] = [
            ["url": "fonts/LibreFranklin-Bold.ttf", "families": ["Libre Franklin"], "lazy": true, "brotli": "fonts/LibreFranklin-Bold.ttf.br"],
            ["url": "fonts/Carlito-Regular.ttf", "families": ["Carlito"], "brotli": "fonts/Carlito-Regular.ttf.br"],
        ]
        let out = SiteSubset.rewrite(entries, cut: ["LibreFranklin-Bold": "LibreFranklin-Bold.00ff"])
        XCTAssertEqual(out.compactMap { $0["url"] as? String },
                       ["fonts/LibreFranklin-Bold.00ff.ttf", "fonts/LibreFranklin-Bold.ttf", "fonts/Carlito-Regular.ttf"])
        XCTAssertNil(out[0]["brotli"], "the app asks for the address the CSS has")
        XCTAssertEqual(out[1]["families"] as? [String], [SiteSubset.wholeFamily])
        XCTAssertEqual(out[1]["scripts"] as? [String], ["subset"])
        XCTAssertEqual(out[1]["weight"] as? Int, 700)
        // A face whose licence reserves its name is not touched.
        XCTAssertEqual(out[2]["brotli"] as? String, "fonts/Carlito-Regular.ttf.br")
        XCTAssertFalse(SiteSubset.files.contains { !$0.hasPrefix("LibreFranklin-") })
        // Without fontTools the whole face stays, at one address.
        XCTAssertNil(SiteSubset.rewrite(entries, cut: [:])[0]["brotli"])
    }

    func testThePagesNameTheCutFilesAndTheCutKeepsTheSitesCharacters() {
        let html = #"src:url("/blog/fonts/LibreFranklin-Bold.ttf") <meta name="starling-faces" content="Carlito-Regular,LibreFranklin-Bold">"#
        let out = SiteSubset.rename(html: html, cut: ["LibreFranklin-Bold": "LibreFranklin-Bold.00ff"])
        XCTAssertEqual(out, #"src:url("/blog/fonts/LibreFranklin-Bold.00ff.ttf") <meta name="starling-faces" content="Carlito-Regular,LibreFranklin-Bold.00ff">"#)
        let kept = SiteSubset.characters(of: ["Łódź →"])
        for c: UInt32 in [0x41, 0x7E, 0xF3, 0x141, 0x17A, 0x2019, 0x2192] { XCTAssertTrue(kept.contains(c), "\(c)") }
        XCTAssertFalse(kept.contains(0x104))
    }
}
