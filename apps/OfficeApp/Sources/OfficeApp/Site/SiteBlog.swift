// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The blog layout (docs/plans/site.md, "A blog"): with `details.layout` set to
// "blog", the home route is a plain HTML front page, no wasm, with one card per
// page: title, date, abstract, cover and a Read link. A card opens the page's
// own route, which shows the Word rendering. The rules for the abstract, the
// cover and the date live here so the build and the tests share them.

import OfficeText
import Foundation

#if !os(WASI)
enum SiteBlog {
    /// One card of the front page.
    struct Post: Equatable {
        var slug: String
        var title: String
        var date: String?       // "2026-12-02"
        var abstract: String
        var cover: String?      // route-relative file name, e.g. "cover.png"
    }

    // MARK: Abstract

    /// A page's own summary; else the document's description, then subject
    /// (core properties); else its first body paragraphs cut at a sentence
    /// near 40-60 words.
    static func abstract(node: SiteNode, doc: RichDocument) -> String {
        for candidate in [node.summary, doc.property("description"), doc.property("subject")] {
            if let c = candidate?.trimmingWhitespace().replacingAll("\n", with: " "), !c.isEmpty { return c }
        }
        return excerpt(doc)
    }

    /// The body text a reader sees first: not the title, headings, tables or pictures.
    static func bodyText(_ doc: RichDocument) -> String {
        var parts: [String] = []
        for p in doc.paragraphs where p.cell == nil && p.image == nil && p.style.named != "Title" && p.style.named != "Subtitle" && p.style.heading == nil {
            let t = p.text.replacingAll("\u{FFFC}", with: "").trimmingWhitespace()
            if !t.isEmpty { parts.append(t) }
            if parts.count >= 12 { break }
        }
        return parts.joined(separator: " ")
    }

    static func excerpt(_ doc: RichDocument, minWords: Double = 40, maxWords: Double = 60) -> String {
        cut(bodyText(doc), minWords: minWords, maxWords: maxWords)
    }

    private static func isCJK(_ s: Unicode.Scalar) -> Bool {
        (0x2E80 ... 0x9FFF).contains(s.value) || (0xAC00 ... 0xD7AF).contains(s.value) || (0xFF00 ... 0xFFEF).contains(s.value)
    }

    /// `text` ended at a sentence end after 40-60 words (a CJK character counts half a word). A text that is shorter
    /// is whole; one whose sentences are all too long is cut at a word near 50 and marked with an ellipsis.
    static func cut(_ text: String, minWords: Double, maxWords: Double) -> String {
        let chars = Array(text)
        var weight = 0.0
        var inWord = false
        var ends: [(index: Int, weight: Double)] = []
        var wordEnds: [(index: Int, weight: Double)] = []
        let enders: Set<Character> = [".", "!", "?", "。", "！", "？"]
        let closers: Set<Character> = ["\"", "'", ")", "”", "’", "」", "』", "）"]
        for (i, ch) in chars.enumerated() {
            let cjk = ch.unicodeScalars.first.map(isCJK) ?? false
            if ch == " " || ch == "\n" {
                if inWord { wordEnds.append((i, weight)) }
                inWord = false
            } else if cjk {
                weight += 0.5; inWord = false
                wordEnds.append((i + 1, weight))
            } else if !inWord { weight += 1; inWord = true }
            if enders.contains(ch) {
                var j = i
                while j + 1 < chars.count, closers.contains(chars[j + 1]) { j += 1 }
                let next = j + 1 < chars.count ? chars[j + 1] : " "
                if next == " " || next == "\n" || cjk || j + 1 == chars.count { ends.append((j + 1, weight)) }
            }
        }
        if weight <= maxWords { return text }
        if let e = ends.first(where: { $0.weight >= minWords && $0.weight <= maxWords }) { return String(chars[..<e.index]) }
        if let e = ends.last(where: { $0.weight < minWords && $0.weight >= 25 && $0.weight <= maxWords }) { return String(chars[..<e.index]) }
        let w = wordEnds.last(where: { $0.weight <= 50 }) ?? wordEnds.first
        let at = w?.index ?? min(chars.count, 200)
        return String(chars[..<at]).trimmingWhitespace() + "…"
    }

    // MARK: Date

    private static func twoDigits(_ s: Substring) -> Int? { s.count == 2 ? Int(s) : nil }

    /// "2026-12-02" from a W3CDTF or ISO 8601 date or date-time, nil when it is not a real date.
    static func isoDay(_ raw: String?) -> String? {
        guard let t = raw?.trimmingWhitespace(), t.count >= 10 else { return nil }
        let d = Array(t.prefix(10))
        guard d[4] == "-", d[7] == "-" else { return nil }
        let y = String(d[0 ..< 4]), m = String(d[5 ..< 7]), day = String(d[8 ..< 10])
        guard let yy = Int(y), y.count == 4, let mm = twoDigits(Substring(m)), let dd = twoDigits(Substring(day)),
              yy >= 1900, (1 ... 12).contains(mm) else { return nil }
        let days = [31, (yy % 4 == 0 && (yy % 100 != 0 || yy % 400 == 0)) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1 ... days[mm - 1]).contains(dd) else { return nil }
        return String(d)
    }

    /// A page's set date; else the document's created date; else its first commit (`firstCommit`, an ISO date).
    static func date(node: SiteNode, doc: RichDocument, firstCommit: String?) -> String? {
        isoDay(node.date) ?? isoDay(doc.property("created")) ?? isoDay(firstCommit)
    }

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// "December 2, 2026" from "2026-12-02".
    static func display(_ day: String) -> String {
        guard let iso = isoDay(day), let m = Int(iso.dropFirst(5).prefix(2)), let d = Int(iso.suffix(2)) else { return day }
        return "\(months[m - 1]) \(d), \(iso.prefix(4))"
    }

    /// Newest first; pages with the same date, or none, keep the site's order.
    static func newestFirst(_ posts: [Post]) -> [Post] {
        posts.enumerated().sorted { a, b in
            let x = a.element.date ?? "", y = b.element.date ?? ""
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Cover

    /// The file extension of a web picture by its first bytes; nil for anything a browser may not draw.
    static func imageExtension(_ d: Data) -> String? {
        let b = [UInt8](d.prefix(12))
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return "jpg" }
        if b.count >= 6, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46, b[3] == 0x38 { return "gif" }
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46, b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return "webp" }
        return nil
    }

    static let largestAutoCover = 600_000
    static let largestChosenCover = 4_000_000

    /// The first picture in the document that is big enough to be a picture (not an icon or a rule) and small enough to send.
    static func firstPicture(_ doc: RichDocument) -> (data: Data, ext: String)? {
        for p in doc.paragraphs {
            for image in ([p.image].compactMap { $0 }) + p.inlineImages.inOrder {
                guard image.data.count <= largestAutoCover, let ext = imageExtension(image.data) else { continue }
                if let size = ImageAttachment.headerPixelSize(image.data) {
                    if size.width < 64 || size.height < 64 { continue }
                    // A banner strip or a tall sliver is a logo or a rule, not a picture for a card.
                    let ratio = Double(size.width) / Double(size.height)
                    if ratio > 3 || ratio < 0.6 { continue }
                }
                return (image.data, ext)
            }
        }
        return nil
    }

    /// The chosen cover (a file under pages/), else the document's first picture.
    static func cover(node: SiteNode, doc: RichDocument, files: [String: Data]) -> (data: Data, ext: String)? {
        if let path = node.cover?.trimmingWhitespace(), !path.isEmpty {
            guard path.hasPrefix(SiteFiles.pagesDir + "/"), !path.containsSubstring(".."), let data = files[path],
                  data.count <= largestChosenCover, let ext = imageExtension(data) else { return nil }
            return (data, ext)
        }
        return firstPicture(doc)
    }

    // MARK: Front page

    /// The front page: plain HTML and CSS, no script, light and dark.
    static func frontPage(base: String, title: String, details: SitePublicationDetails?,
                          posts: [Post], canonical: URL?) -> String {
        let esc = SiteShellPage.escape
        let intro = details?.summary ?? ""
        var cards = ""
        for post in newestFirst(posts) {
            let href = esc(base + post.slug + "/")
            cards += "<article class=\"post\">\n"
            if let cover = post.cover {
                cards += "<a class=\"cover\" href=\"\(href)\" tabindex=\"-1\" aria-hidden=\"true\"><img src=\"\(esc(base + post.slug + "/" + cover))\" alt=\"\" loading=\"lazy\" decoding=\"async\"></a>\n"
            }
            cards += "<div class=\"body\">\n"
            if let day = post.date { cards += "<time datetime=\"\(esc(day))\">\(esc(display(day)))</time>\n" }
            cards += "<h2><a href=\"\(href)\">\(esc(post.title))</a></h2>\n"
            if !post.abstract.isEmpty { cards += "<p class=\"abstract\">\(esc(post.abstract))</p>\n" }
            cards += "<a class=\"read\" href=\"\(href)\" aria-label=\"Read \(esc(post.title))\">Read <span aria-hidden=\"true\">→</span></a>\n</div>\n</article>\n"
        }
        let address = canonical.map { esc($0.absoluteString) }
        let desc = esc(String((intro.isEmpty ? title : intro).prefix(300)))
        let lang = esc(details?.language ?? "en")
        var head = "<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<meta name=\"color-scheme\" content=\"light dark\">\n"
        head += "<base href=\"\(esc(base))\">\n<title>\(esc(title))</title>\n<meta name=\"description\" content=\"\(desc)\">\n"
        head += "<meta property=\"og:type\" content=\"website\">\n<meta property=\"og:site_name\" content=\"\(esc(title))\">\n<meta property=\"og:title\" content=\"\(esc(title))\">\n<meta property=\"og:description\" content=\"\(desc)\">\n"
        if let address { head += "<link rel=\"canonical\" href=\"\(address)\">\n<meta property=\"og:url\" content=\"\(address)\">\n" }
        if let by = details?.byline { head += "<meta name=\"author\" content=\"\(esc(by))\">\n" }
        var foot = ""
        if let by = details?.byline { foot += "<p>\(esc(by))</p>\n" }
        if let r = details?.rights { foot += "<p>\(esc(r))</p>\n" }
        return """
        <!doctype html>
        <html lang="\(lang)">
        <head>
        \(head)<style>\(css)</style>
        </head>
        <body class="blog">
        <header class="masthead">
        <h1>\(esc(title))</h1>
        \(intro.isEmpty ? "" : "<p class=\"intro\">\(esc(intro))</p>")
        </header>
        <main class="posts" aria-label="Posts">
        \(cards)</main>
        <footer class="colophon">
        \(foot)</footer>
        </body>
        </html>

        """
    }

    static let css = """
    :root{--bg:#f7f6f2;--card:#fff;--ink:#1c2024;--muted:#5d6670;--line:#e3e1da;--accent:#1f4fd8;--shadow:0 1px 2px rgba(20,24,30,.05),0 6px 20px rgba(20,24,30,.05)}
    @media (prefers-color-scheme:dark){:root{--bg:#12151a;--card:#1a1e25;--ink:#e8eaee;--muted:#a1a9b4;--line:#2a303a;--accent:#8fa9ff;--shadow:none}}
    *{box-sizing:border-box}
    html{-webkit-text-size-adjust:100%}
    body.blog{margin:0;background:var(--bg);color:var(--ink);font:17px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"Helvetica Neue",Arial,sans-serif}
    .masthead,.posts,.colophon{max-width:720px;margin:0 auto;padding-left:16px;padding-right:16px}
    .masthead{padding-top:48px;padding-bottom:12px}
    .masthead h1{margin:0;font-size:clamp(30px,6vw,44px);line-height:1.15;letter-spacing:-.02em}
    .intro{margin:14px 0 0;color:var(--muted);font-size:18px;max-width:34em}
    .posts{display:grid;gap:20px;padding-top:28px;padding-bottom:32px}
    .post{background:var(--card);border:1px solid var(--line);border-radius:14px;overflow:hidden;box-shadow:var(--shadow)}
    .post .cover{display:block;aspect-ratio:16/9;background:var(--line)}
    .post .cover img{display:block;width:100%;height:100%;object-fit:cover}
    .post .body{padding:18px 18px 20px}
    .post time{display:block;color:var(--muted);font-size:14px;letter-spacing:.02em}
    .post h2{margin:4px 0 8px;font-size:clamp(21px,4.4vw,26px);line-height:1.25;letter-spacing:-.01em}
    .post h2 a{color:inherit;text-decoration:none}
    .post h2 a:hover{text-decoration:underline}
    .abstract{margin:0 0 14px;color:var(--muted);overflow-wrap:anywhere}
    .read{display:inline-block;color:var(--accent);font-weight:600;text-decoration:none;padding:4px 0}
    .read:hover{text-decoration:underline}
    a:focus-visible{outline:3px solid var(--accent);outline-offset:3px;border-radius:4px}
    .colophon{padding-top:8px;padding-bottom:56px;color:var(--muted);font-size:14px}
    .colophon p{margin:4px 0}
    @media (min-width:700px){.masthead{padding-top:72px;padding-left:24px;padding-right:24px}.posts{padding-left:24px;padding-right:24px;gap:24px}.colophon{padding-left:24px;padding-right:24px}.post .body{padding:22px 26px 24px}}
    """
}
#endif
