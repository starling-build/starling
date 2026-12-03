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
        var minutes: Int = 1    // reading time
        var author: String?     // the document's author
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
        var texts: [String] = []
        for p in doc.paragraphs where p.cell == nil && p.image == nil && p.style.named != "Title" && p.style.named != "Subtitle" && p.style.heading == nil {
            let t = p.text.replacingAll("\u{FFFC}", with: "").trimmingWhitespace()
            if !t.isEmpty { texts.append(t) }
            if texts.count >= 13 { break }
        }
        // A short opening line that only stamps the document (a date, a
        // version, a commit) is not its abstract when real prose follows.
        var start = 0
        while start < texts.count - 1, isStamp(texts[start]), wordCount(texts[start + 1]) >= 12 || isStamp(texts[start + 1]) { start += 1 }
        return texts[start...].prefix(12).joined(separator: " ")
    }

    private static func wordCount(_ t: String) -> Int { t.split(separator: " ").count }

    /// A line of at most 20 words that carries an ISO date, a commit-like hex
    /// token, or opens with Version / Revision / Draft / Date / Updated / Published.
    static func isStamp(_ line: String) -> Bool {
        let words = line.split(separator: " ").map(String.init)
        guard !words.isEmpty, words.count <= 20 else { return false }
        let lead = words[0].lowercased().filter { $0.isLetter }
        if ["version", "revision", "draft", "date", "updated", "published", "released"].contains(lead) { return true }
        for w in words {
            let token = w.filter { $0.isLetter || $0.isNumber || $0 == "-" }
            let chars = Array(token)
            if chars.count == 10, chars[4] == "-", chars[7] == "-",
               chars.enumerated().allSatisfy({ [4, 7].contains($0.offset) || $0.element.isNumber }) { return true }
            if chars.count >= 7, chars.count <= 40, chars.allSatisfy({ $0.isHexDigit }), chars.contains(where: { $0.isNumber }), chars.contains(where: { $0.isLetter }) { return true }
        }
        return false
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

    /// "December 2, 2026" from "2026-12-02".
    static func display(_ day: String) -> String { SiteDay.display(day) }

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

    static let largestChosenCover = 20_000_000
    static let largestUnreadableCover = 600_000
    static let coverMaxWidth = 1200
    static let coverMaxBytes = 150_000

    /// A cover as a card wants it: at most 1200 px wide and about 150 KB, as a JPEG. A picture that is already
    /// small stays as it is; one this build cannot read stays only if it is not big.
    static func shrunk(_ data: Data, ext: String) -> (data: Data, ext: String)? {
        guard let px = SiteImage.decode(data) else {
            return data.count <= largestUnreadableCover ? (data, ext) : nil
        }
        if px.width <= coverMaxWidth, data.count <= coverMaxBytes { return (data, ext) }
        // The card crops to a fixed shape, so only the size matters. Transparent areas go to white.
        var rgba = px.rgba
        for i in stride(from: 0, to: rgba.count, by: 4) where rgba[i + 3] < 255 {
            let a = Int(rgba[i + 3])
            for c in 0 ..< 3 { rgba[i + c] = UInt8((Int(rgba[i + c]) * a + 255 * (255 - a)) / 255) }
        }
        var width = min(px.width, coverMaxWidth)
        var best: Data?
        for _ in 0 ..< 6 {
            let height = max(1, px.height * width / px.width)
            let plan = PictureCompress.Plan(source: (0, 0, px.width, px.height), width: width, height: height, crop: nil)
            let small = width == px.width ? rgba : PictureCompress.resample(rgba, width: px.width, plan: plan)
            for quality in [80, 65, 50] {
                let out = JpegEncoder.encode(small, width: width, height: height, quality: quality)
                if best == nil || out.count < best!.count { best = out }
                if out.count <= coverMaxBytes { return (out, "jpg") }
            }
            width = max(200, width * 3 / 4)
        }
        return best.map { ($0, "jpg") }
    }

    /// The first picture in the document that is big enough to be a picture (not an icon).
    static func firstPicture(_ doc: RichDocument) -> (data: Data, ext: String)? {
        for p in doc.paragraphs {
            for image in ([p.image].compactMap { $0 }) + p.inlineImages.inOrder {
                guard let ext = imageExtension(image.data) else { continue }
                if let size = ImageAttachment.headerPixelSize(image.data), size.width < 64 || size.height < 64 { continue }
                if let r = shrunk(image.data, ext: ext) { return r }
            }
        }
        return nil
    }

    /// The chosen cover (a file under pages/), else the document's first picture.
    static func cover(node: SiteNode, doc: RichDocument, files: [String: Data]) -> (data: Data, ext: String)? {
        if let path = node.cover?.trimmingWhitespace(), !path.isEmpty {
            guard path.hasPrefix(SiteFiles.pagesDir + "/"), !path.containsSubstring(".."), let data = files[path],
                  data.count <= largestChosenCover, let ext = imageExtension(data) else { return nil }
            return shrunk(data, ext: ext)
        }
        return firstPicture(doc)
    }

    // MARK: Reading time

    /// Whole minutes to read `text`: about 230 words a minute, and 400
    /// characters a minute for Chinese, Japanese and Korean text; at least 1.
    /// The byline: the publication's own author setting, else the document's author when it looks like a
    /// person's name (two or more capitalised words, no digits or "@"), else the blog name.
    static func authorName(creator: String, byline: String?, blog: String) -> String {
        let b = (byline ?? "").trimmingWhitespace()
        if !b.isEmpty { return b }
        let c = creator.trimmingWhitespace()
        let words = c.split(separator: " ").map(String.init)
        let looksReal = words.count >= 2 && words.allSatisfy { w in
            guard let f = w.unicodeScalars.first else { return false }
            return f.properties.isUppercase && !w.unicodeScalars.contains(where: { $0.value >= 0x30 && $0.value <= 0x39 || $0 == "@" })
        }
        return looksReal ? c : blog
    }

    static func readingMinutes(_ text: String) -> Int {
        var cjk = 0, words = 0, inWord = false
        for u in text.unicodeScalars {
            if isCJK(u) { cjk += 1; inWord = false }
            else if u.properties.isWhitespace { inWord = false }
            else if !inWord { inWord = true; words += 1 }
        }
        let minutes = Double(words) / 230 + Double(cjk) / 400
        return max(1, Int(minutes.rounded(.up)))
    }

    static func readingLabel(_ minutes: Int) -> String { "\(minutes) min read" }

    // MARK: Names and addresses

    /// The blog's name: the publication's title, "Starling blog" when it has none.
    static func name(_ title: String) -> String {
        let t = title.trimmingWhitespace()
        return t.isEmpty ? "Starling blog" : t
    }

    static let projectURL = "https://github.com/starling-build/starling"

    /// The year the footer's copyright names: the newest post's, else `fallback`.
    static func copyrightYear(posts: [Post], fallback: Int) -> Int {
        posts.compactMap { $0.date.flatMap { Int($0.prefix(4)) } }.max() ?? fallback
    }

    /// An absolute address for a file under the blog's folder; `canonical` is the front page's address
    /// ("https://host/blog/"). nil when the site has no address.
    static func absolute(_ canonical: URL?, base: String, path: String) -> String? {
        guard let canonical else { return nil }
        let root = canonical.absoluteString
        return (root.hasSuffix("/") ? root : root + "/") + path
    }

    // MARK: Shared page parts

    /// The favicon, served as `favicon.svg`: a white page on the accent colour.
    static let favicon = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#2449df"/><path d="M20 14h17l9 9v27a2 2 0 0 1-2 2H20a2 2 0 0 1-2-2V16a2 2 0 0 1 2-2z" fill="#fff"/><path d="M37 14v9h9z" fill="#b9c6f5"/><path d="M24 31h16M24 37h16M24 43h10" stroke="#2449df" stroke-width="3" stroke-linecap="round"/></svg>

    """

    /// The `<head>` lines every blog page shares: icon and feed.
    static func headLinks(base: String) -> String {
        let esc = SiteShellPage.escape
        return "<link rel=\"icon\" href=\"\(esc(base))favicon.svg\" type=\"image/svg+xml\">\n"
            + "<link rel=\"alternate\" type=\"application/atom+xml\" title=\"Feed\" href=\"\(esc(base))feed.xml\">\n"
    }

    /// The card tags for sharing: Open Graph's image and Twitter's card.
    static func shareTags(title: String, description: String, image: String?) -> String {
        let esc = SiteShellPage.escape
        var out = "<meta name=\"twitter:card\" content=\"\(image == nil ? "summary" : "summary_large_image")\">\n"
        out += "<meta name=\"twitter:title\" content=\"\(esc(title))\">\n<meta name=\"twitter:description\" content=\"\(esc(description))\">\n"
        if let image {
            out += "<meta property=\"og:image\" content=\"\(esc(image))\">\n<meta name=\"twitter:image\" content=\"\(esc(image))\">\n"
        }
        return out
    }

    /// The footer: the blog's name and year, what made it, and the feed.
    /// `html.keyboard` while the keyboard is in use: Tab sets it, a mouse button or a finger clears it.
    static let focusScript = """
        <script>
        addEventListener('keydown', e => { if (e.key === 'Tab') document.documentElement.classList.add('keyboard'); }, true);
        addEventListener('pointerdown', () => document.documentElement.classList.remove('keyboard'), true);
        </script>

        """

    static func footer(name: String, base: String, year: Int, rights: String?, byline: String?) -> String {
        let esc = SiteShellPage.escape
        var extra = ""
        if let byline, !byline.isEmpty { extra += "<p>\(esc(byline))</p>\n" }
        if let rights, !rights.isEmpty { extra += "<p>\(esc(rights))</p>\n" }
        return """
        <footer class="colophon"><div class="wrap">
        <p class="legal"><strong>\(esc(name))</strong> <span>© \(year)</span></p>
        \(extra)<p class="links"><a href="\(esc(projectURL))">Made with Starling Office</a><a href="\(esc(base))feed.xml">Feed</a></p>
        </div></footer>

        """
    }

    /// The masthead, the same on the front page and on a post's page: the name (a link home), an optional
    /// tagline, and plain text links.
    static func masthead(name: String, tagline: String, base: String, current: Bool) -> String {
        let esc = SiteShellPage.escape
        // (The front page's heading is the blog's name; on a post's page the heading is the post's title.)
        let tag = current ? "h1" : "p"
        return """
        <header class="masthead"><div class="wrap">
        <div class="brand"><\(tag) class="name"><a href="\(esc(base))">\(esc(name))</a></\(tag)>\(tagline.isEmpty ? "" : "\n<p class=\"tagline\">\(esc(tagline))</p>")</div>
        <nav aria-label="Blog"><a href="\(esc(base))"\(current ? " aria-current=\"page\"" : "")>Home</a><a href="\(esc(base))feed.xml">Feed</a></nav>
        </div></header>
        """
    }

    // MARK: A post's page

    /// What a post's own page says about itself in its `<head>`.
    struct PostHead {
        var name: String
        var post: Post
        var image: String?      // absolute address of the cover
        var tagline = ""
        var year = 2026
        var rights: String?
        var byline: String?

        /// The page's own masthead, above the reader: the same one the front page has.
        func top(base: String) -> String { SiteBlog.masthead(name: name, tagline: tagline, base: base, current: false) }
        /// The footer under the reader: the same one the front page has.
        func bottom(base: String) -> String { SiteBlog.footer(name: name, base: base, year: year, rights: rights, byline: byline) + SiteBlog.focusScript }
        /// The type, the colours (light and dark) and the layout of the two.
        func style(base: String) -> String { SiteBlog.fontFaces(base: base) + "<style>" + SiteBlog.css + "</style>\n" }

        func headTags(base: String, title: String, description: String) -> String {
            let esc = SiteShellPage.escape
            var out = SiteBlog.headLinks(base: base)
            out += SiteBlog.shareTags(title: title, description: description, image: image)
            if let d = post.date { out += "<meta property=\"article:published_time\" content=\"\(esc(d))\">\n" }
            if let a = post.author, !a.isEmpty { out += "<meta property=\"article:author\" content=\"\(esc(a))\">\n" }
            return out
        }
    }

    // MARK: Front page

    /// The front page: plain HTML and CSS, no script, light and dark. The
    /// newest post is the feature; the others are a list under it.
    static func frontPage(base: String, title: String, details: SitePublicationDetails?,
                          posts: [Post], canonical: URL?, year: Int = 2026) -> String {
        let esc = SiteShellPage.escape
        let name = Self.name(title)
        let tagline = details?.summary ?? ""
        let sorted = newestFirst(posts)
        func href(_ p: Post) -> String { esc(base + p.slug + "/") }
        func meta(_ p: Post) -> String {
            var parts: [String] = []
            if let day = p.date { parts.append("<time datetime=\"\(esc(day))\">\(esc(display(day)))</time>") }
            parts.append("<span>\(esc(readingLabel(p.minutes)))</span>")
            return "<p class=\"meta\">" + parts.joined(separator: "<span class=\"dot\" aria-hidden=\"true\">·</span>") + "</p>"
        }
        var main = ""
        if let first = sorted.first {
            main += "<article class=\"feature\">\n"
            if let cover = first.cover {
                main += "<a class=\"cover\" href=\"\(href(first))\" tabindex=\"-1\" aria-hidden=\"true\"><img src=\"\(esc(base + first.slug + "/" + cover))\" alt=\"\" decoding=\"async\" fetchpriority=\"high\"></a>\n"
            }
            main += "<div class=\"text\">\n<p class=\"kicker\">Latest</p>\n\(meta(first))\n<h2><a href=\"\(href(first))\">\(esc(first.title))</a></h2>\n"
            if !first.abstract.isEmpty { main += "<p class=\"dek\">\(esc(first.abstract))</p>\n" }
            main += "<a class=\"read\" href=\"\(href(first))\" aria-label=\"Read \(esc(first.title))\">Read the post <span aria-hidden=\"true\">→</span></a>\n</div>\n</article>\n"
        }
        if sorted.count > 1 {
            main += "<section class=\"older\" aria-labelledby=\"earlier\">\n<h2 id=\"earlier\" class=\"label\">Earlier posts</h2>\n"
            for p in sorted.dropFirst() {
                main += "<article class=\"item\">\n<div class=\"text\">\n\(meta(p))\n<h3><a href=\"\(href(p))\">\(esc(p.title))</a></h3>\n"
                if !p.abstract.isEmpty { main += "<p class=\"abstract\">\(esc(p.abstract))</p>\n" }
                main += "</div>\n"
                if let cover = p.cover {
                    main += "<a class=\"thumb\" href=\"\(href(p))\" tabindex=\"-1\" aria-hidden=\"true\"><img src=\"\(esc(base + p.slug + "/" + cover))\" alt=\"\" loading=\"lazy\" decoding=\"async\"></a>\n"
                }
                main += "</article>\n"
            }
            main += "</section>\n"
        }
        let address = canonical.map { esc($0.absoluteString) }
        let desc = esc(String((tagline.isEmpty ? name : tagline).prefix(300)))
        let lang = esc(details?.language ?? "en")
        let image = sorted.first.flatMap { p in p.cover.flatMap { absolute(canonical, base: base, path: p.slug + "/" + $0) } }
        var head = "<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<meta name=\"color-scheme\" content=\"light dark\">\n"
        head += "<base href=\"\(esc(base))\">\n<title>\(esc(name))</title>\n<meta name=\"description\" content=\"\(desc)\">\n"
        head += "<meta property=\"og:type\" content=\"website\">\n<meta property=\"og:site_name\" content=\"\(esc(name))\">\n<meta property=\"og:title\" content=\"\(esc(name))\">\n<meta property=\"og:description\" content=\"\(desc)\">\n"
        head += shareTags(title: name, description: String((tagline.isEmpty ? name : tagline).prefix(300)), image: image)
        if let address { head += "<link rel=\"canonical\" href=\"\(address)\">\n<meta property=\"og:url\" content=\"\(address)\">\n" }
        if let by = details?.byline { head += "<meta name=\"author\" content=\"\(esc(by))\">\n" }
        head += headLinks(base: base)
        head += fontFaces(base: base)
        return """
        <!doctype html>
        <html lang="\(lang)">
        <head>
        \(head)<style>\(css)</style>
        </head>
        <body class="blog">
        \(masthead(name: name, tagline: tagline, base: base, current: true))
        <main class="wrap" id="posts" aria-label="Posts">
        \(main)</main>
        \(footer(name: name, base: base, year: year, rights: details?.rights, byline: details?.byline))</body>
        </html>

        """
    }

    /// The text face: Libre Franklin (SIL OFL), served from the site's own fonts folder.
    static func fontFaces(base: String) -> String {
        let esc = SiteShellPage.escape
        func face(_ file: String, weight: Int, style: String) -> String {
            "@font-face{font-family:\"Libre Franklin\";font-style:\(style);font-weight:\(weight);font-display:swap;src:url(\"\(esc(base))fonts/LibreFranklin-\(file).ttf\") format(\"truetype\")}"
        }
        let faces = [face("Regular", weight: 400, style: "normal"), face("Italic", weight: 400, style: "italic"),
                     face("Medium", weight: 500, style: "normal"), face("Bold", weight: 700, style: "normal")]
        return "<style>" + faces.joined() + "</style>\n"
    }

    static let css = """
    :root{--bg:#fbfaf7;--surface:#fff;--ink:#16191d;--text:#2a2f36;--muted:#666e79;--line:#e6e3dc;--accent:#2449df;--accent-ink:#fff;--tint:#f1efe9}
    @media (prefers-color-scheme:dark){:root{--bg:#101318;--surface:#171b21;--ink:#f1f3f6;--text:#cfd4db;--muted:#97a0ab;--line:#262c35;--accent:#8fa9ff;--accent-ink:#101318;--tint:#171b21}}
    *{box-sizing:border-box}
    html{-webkit-text-size-adjust:100%;text-size-adjust:100%}
    body.blog{margin:0;background:var(--bg);color:var(--text);font:400 18px/1.65 "Libre Franklin",-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,"Helvetica Neue",Arial,sans-serif;-webkit-font-smoothing:antialiased;text-rendering:optimizeLegibility;overflow-wrap:break-word}
    .wrap{max-width:1080px;margin:0 auto;padding-left:20px;padding-right:20px}
    a{color:inherit}
    a:focus-visible{outline:3px solid var(--accent);outline-offset:3px;border-radius:4px}
    .masthead{border-bottom:1px solid var(--line)}
    .masthead .wrap{display:flex;align-items:center;justify-content:space-between;gap:16px;padding-top:18px;padding-bottom:18px}
    .brand .name{margin:0;font-size:22px;line-height:1.2;font-weight:700;letter-spacing:-.015em;color:var(--ink)}
    .brand .name a{text-decoration:none}
    .tagline{margin:3px 0 0;font-size:14px;line-height:1.4;color:var(--muted)}
    .masthead nav{display:flex;gap:4px;flex:none}
    .masthead nav a{font-size:15px;font-weight:500;color:var(--muted);text-decoration:none;padding:8px 12px;border-radius:8px}
    .masthead nav a:hover{color:var(--ink);background:var(--tint)}
    .masthead nav a[aria-current]{color:var(--ink)}
    main.wrap{padding-top:32px;padding-bottom:24px}
    .meta{margin:0;display:flex;flex-wrap:wrap;gap:0 8px;align-items:center;font-size:14px;line-height:1.5;color:var(--muted);letter-spacing:.01em}
    .meta .dot{opacity:.7}
    .feature .cover{display:block;aspect-ratio:16/9;background:var(--tint);border-radius:14px;overflow:hidden;border:1px solid var(--line)}
    .feature .cover img{display:block;width:100%;height:100%;object-fit:cover;object-position:top}
    .feature .text{max-width:760px;padding:26px 0 8px}
    .kicker{margin:0 0 10px;font-size:13px;font-weight:700;letter-spacing:.09em;text-transform:uppercase;color:var(--accent)}
    .feature h2{margin:8px 0 14px;font-size:clamp(30px,6.4vw,50px);line-height:1.1;font-weight:700;letter-spacing:-.028em;color:var(--ink)}
    .feature h2 a{text-decoration:none}
    .feature h2 a:hover{text-decoration:underline;text-decoration-thickness:2px;text-underline-offset:5px}
    .dek{margin:0 0 22px;font-size:clamp(18px,3.4vw,21px);line-height:1.55;color:var(--text);max-width:42em;display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:6;overflow:hidden}
    .read{display:inline-block;font-weight:700;font-size:16px;color:var(--accent-ink);background:var(--accent);text-decoration:none;padding:11px 20px;border-radius:999px}
    .read:hover{filter:brightness(1.08)}
    .older{margin-top:48px;border-top:1px solid var(--line);padding-top:28px}
    .label{margin:0 0 6px;font-size:13px;font-weight:700;letter-spacing:.09em;text-transform:uppercase;color:var(--muted)}
    .item{display:flex;gap:20px;justify-content:space-between;align-items:flex-start;padding:22px 0;border-bottom:1px solid var(--line)}
    .item:last-child{border-bottom:0}
    .item .text{min-width:0;max-width:680px}
    .item h3{margin:4px 0 6px;font-size:clamp(20px,4.6vw,24px);line-height:1.25;font-weight:700;letter-spacing:-.015em;color:var(--ink)}
    .item h3 a{text-decoration:none}
    .item h3 a:hover{text-decoration:underline;text-underline-offset:4px}
    .abstract{margin:0;font-size:16px;line-height:1.6;color:var(--muted);display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden}
    .thumb{flex:none;width:176px;aspect-ratio:3/2;border-radius:10px;overflow:hidden;background:var(--tint);border:1px solid var(--line)}
    .thumb img{display:block;width:100%;height:100%;object-fit:cover;object-position:top}
    .colophon{margin-top:40px;border-top:1px solid var(--line);font-size:14px;line-height:1.6;color:var(--muted)}
    .colophon .wrap{padding-top:28px;padding-bottom:48px;display:flex;flex-wrap:wrap;gap:6px 24px;align-items:baseline;justify-content:space-between}
    .colophon p{margin:0}
    .colophon strong{color:var(--ink);font-weight:700}
    .colophon .links{display:flex;gap:18px}
    .colophon a{color:var(--muted);text-decoration:underline;text-underline-offset:3px}
    .colophon a:hover{color:var(--ink)}
    @media (max-width:640px){.masthead .wrap{flex-direction:column;align-items:flex-start;gap:4px}.masthead nav{margin-left:-12px}.thumb{width:92px}.feature .cover{border-radius:10px}.masthead .wrap{padding-top:14px;padding-bottom:14px}main.wrap{padding-top:20px}.item{gap:14px}.abstract{-webkit-line-clamp:2}}
    body.starling-publication.blogpost{display:flex;flex-direction:column;height:100vh;height:100dvh;min-height:0;overflow:hidden;background:var(--bg);color:var(--text)}
    body.blogpost .masthead a,body.blogpost .colophon a{color:inherit}
    body.blogpost .masthead nav a{color:var(--muted)}
    body.blogpost .colophon a{color:var(--muted)}
    body.blogpost canvas{flex:1 1 0;min-height:0;width:100%;height:auto}
    body.blogpost .colophon{margin-top:0;flex:none}
    body.blogpost .colophon .wrap{padding-top:10px;padding-bottom:10px;font-size:13px}
    body.blogpost .masthead{flex:none}
    /* The reader's focus ring is for the keyboard only. The page script focuses the canvas itself, which the browser
       counts as focus-visible even after a click or a touch, so the page notes which was used last. */
    body.blogpost canvas{outline:none}
    html.keyboard body.blogpost canvas:focus{outline:3px solid var(--accent);outline-offset:-3px}
    /* A phone reader scrolled into the post: the reader draws a slim bar; the masthead and footer stay for crawlers and screen readers only. */
    /* A phone keeps the canvas the size of the window, always: it never resizes when the slim bar comes and goes (a resize
       redraws the whole document, and a slow phone shows that as a jump and a blank flash). The masthead and the footer lie
       over it, and the reader leaves their room (starling_host_page_inset). */
    @media (max-width:640px),(max-height:500px){body.blogpost canvas{position:fixed;left:0;top:0;width:100%;height:100vh;height:100dvh;flex:none}body.blogpost .masthead,body.blogpost .colophon{position:fixed;left:0;right:0;z-index:1;background:var(--bg)}body.blogpost .masthead{top:0}body.blogpost .colophon{bottom:0}}
    @media (max-width:640px),(max-height:500px){body.blogpost.reading .masthead,body.blogpost.reading .colophon{position:absolute;width:1px;height:1px;margin:0;overflow:hidden;clip-path:inset(50%);border:0}}
    @media (min-width:900px){.wrap{padding-left:32px;padding-right:32px}.masthead .wrap{padding-top:22px;padding-bottom:22px}main.wrap{padding-top:44px}.feature .text{padding-top:32px}}
    """

    // MARK: Atom feed

    /// The feed, `feed.xml`: each post's title, summary, date and link.
    static func feed(base: String, title: String, details: SitePublicationDetails?, posts: [Post], canonical: URL?) -> String {
        let esc = SiteShellPage.escape
        let name = Self.name(title)
        let sorted = newestFirst(posts)
        func iso(_ day: String?) -> String { (day ?? sorted.compactMap(\.date).first ?? "1970-01-01") + "T00:00:00Z" }
        let home = absolute(canonical, base: base, path: "") ?? base
        let selfLink = absolute(canonical, base: base, path: "feed.xml") ?? (base + "feed.xml")
        var out = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<feed xmlns=\"http://www.w3.org/2005/Atom\"\(details?.language.map { " xml:lang=\"\(esc($0))\"" } ?? "")>\n"
        out += "  <title>\(esc(name))</title>\n"
        if let sub = details?.summary, !sub.isEmpty { out += "  <subtitle>\(esc(sub))</subtitle>\n" }
        out += "  <link rel=\"self\" type=\"application/atom+xml\" href=\"\(esc(selfLink))\"/>\n  <link rel=\"alternate\" type=\"text/html\" href=\"\(esc(home))\"/>\n"
        out += "  <id>\(esc(home))</id>\n  <updated>\(iso(sorted.first?.date))</updated>\n"
        out += "  <author><name>\(esc(details?.byline ?? name))</name></author>\n  <generator uri=\"\(esc(projectURL))\">Starling Office</generator>\n"
        for p in sorted {
            let link = absolute(canonical, base: base, path: p.slug + "/") ?? (base + p.slug + "/")
            out += "  <entry>\n    <title>\(esc(p.title))</title>\n    <link rel=\"alternate\" type=\"text/html\" href=\"\(esc(link))\"/>\n    <id>\(esc(link))</id>\n"
            out += "    <updated>\(iso(p.date))</updated>\n"
            if let d = p.date { out += "    <published>\(d)T00:00:00Z</published>\n" }
            if let a = p.author, !a.isEmpty { out += "    <author><name>\(esc(a))</name></author>\n" }
            if !p.abstract.isEmpty { out += "    <summary>\(esc(p.abstract))</summary>\n" }
            out += "  </entry>\n"
        }
        return out + "</feed>\n"
    }
}
#endif

extension SiteManifest {
    /// The same manifest with each page's worked-out date written in, where
    /// the page has no date of its own, so the reader can list posts by date.
    func withDates(_ dates: [String: String], authors: [String: String] = [:], minutes: [String: Int] = [:],
                   summaries: [String: String] = [:]) -> SiteManifest {
        func fill(_ nodes: [SiteNode]) -> [SiteNode] {
            nodes.map { node in
                var n = node
                if n.date == nil { n.date = dates[n.slug] }
                if n.author == nil { n.author = authors[n.slug] }
                if n.minutes == nil { n.minutes = minutes[n.slug] }
                if n.summary == nil { n.summary = summaries[n.slug] }
                n.children = node.children.map(fill)
                return n
            }
        }
        var copy = self
        copy.pages = fill(pages)
        return copy
    }

    /// The posts the reader's left panel lists: every page, newest first;
    /// pages with the same date, or none, keep the site's order.
    func postsNewestFirst() -> [SiteNode] {
        let nodes = flattened().map(\.node)
        return nodes.enumerated().sorted { a, b in
            let x = a.element.date ?? "", y = b.element.date ?? ""
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }
}
