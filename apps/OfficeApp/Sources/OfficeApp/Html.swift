// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// HTML, the clipboard's lingua franca: what a browser, Pages or Mail puts
// on the pasteboard, and what other apps read from ours. The reader takes
// the subset a document model can hold — p, h1–h6, b/strong, i/em, u, s,
// a, ul/ol/li, blockquote, pre/code, table/tr/td/th, br, img (data URLs) —
// and the writer emits the same subset, one element per paragraph.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

enum HtmlFormat {
    // MARK: Reading

    /// Paragraphs from an HTML fragment or document; nil when nothing in it
    /// is text.
    static func parse(_ html: String, sheet: RichStyleSheet = OfficeStyles.sheet) -> [RichParagraph]? {
        let tokens = _tokenize(html)
        var out: [RichParagraph] = []
        var text = ""
        var runs: [Run] = []
        var style = RichParagraphStyle.body
        var char = CharStyle()
        var charStack: [CharStyle] = []
        var listStack: [ListKind] = []
        var pre = 0
        var table: (id: String, row: Int, col: Int)? = nil
        var cellSpan = 1
        var tableCount = 0
        var open = false          // a block has content pending
        var inHead = 0            // text inside <head> is not content
        // Word's clipboard HTML draws a list item's number or bullet as text in a span marked mso-list:Ignore,
        // and names the list in the paragraph's own style (mso-list:l0 level2 lfo1).
        var ignoreStack: [Bool] = []
        var marker = ""
        var msoLevel: Int? = nil

        func emit(_ piece: String) {
            guard !piece.isEmpty else { return }
            text += piece
            runs.append(Run(length: piece.utf16.count, style: char))
            open = true
        }
        func flush() {
            guard open || !text.isEmpty else { return }
            var p = RichParagraph(text: text, runs: runs.isEmpty ? nil : runs, style: style)
            p.normalize()
            if let t = table { p.cell = CellRef(table: t.id, row: t.row, column: t.col, span: cellSpan) }
            if let level = msoLevel {
                p.style.list = _markerIsNumber(marker) ? .numbered : .bullet
                p.style.listLevel = level
            }
            out.append(p)
            text = ""; runs = []; open = false
            marker = ""; msoLevel = nil
        }
        /// A block's own attributes: alignment (style text-align or align=), direction (dir=rtl), Word's list.
        func blockAttrs(_ attrs: [String: String]) {
            let css = _declarations(attrs["style"] ?? "")
            if (attrs["dir"]?.lowercased() ?? css["direction"]) == "rtl" { style.rightToLeft = true }
            // Left and right are the sides shown; start and end are stored as Word's w:jc stores them.
            let rtl = style.rightToLeft
            switch css["text-align"] ?? attrs["align"]?.lowercased() {
            case "center"?: style.alignment = .center
            case "justify"?: style.alignment = .justify
            case "left"?: style.alignment = RichDocumentController.alignment(shown: .left, rightToLeft: rtl)
            case "right"?: style.alignment = RichDocumentController.alignment(shown: .right, rightToLeft: rtl)
            case "start"?: style.alignment = .left
            case "end"?: style.alignment = .right
            default: break
            }
            if let list = css["mso-list"], list != "ignore", let r = list.rangeOfSubstring("level") {
                let digits = list[r.upperBound...].prefix { $0.isNumber }
                msoLevel = max(0, (Int(digits) ?? 1) - 1)
            }
        }
        func startBlock(_ s: RichParagraphStyle) {
            // An item or cell just opened with nothing in it yet takes the
            // inner block's style instead of leaving an empty paragraph
            // behind (Google Docs and GitHub copy lists as <li><p>…).
            if !(open && text.isEmpty && runs.isEmpty) { flush() }
            style = s
            if let kind = listStack.last { style.list = kind; style.listLevel = max(0, listStack.count - 1) }
        }

        for token in tokens {
            switch token {
            case .text(var t):
                if inHead > 0 { continue }
                if ignoreStack.contains(true) { marker += t; continue }
                if pre == 0 {
                    t = t.replacingAll("\r\n", with: " ").replacingAll("\n", with: " ")
                    t = t.replacingAll("\t", with: " ")
                    while t.containsSubstring("  ") { t = t.replacingAll("  ", with: " ") }
                    if text.isEmpty || text.hasSuffix(" ") { t = String(t.drop(while: { $0 == " " })) }
                    if t.isEmpty { continue }
                    emit(t)
                } else {
                    // Preformatted: each line its own Code paragraph.
                    let lines = t.replacingAll("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
                    for (i, line) in lines.enumerated() {
                        if i > 0 { flush(); var s = RichParagraphStyle.body; sheet.apply("Code", to: &s); style = s; open = true }
                        emit(String(line))
                        open = true
                    }
                }
            case .open(let name, let attrs):
                switch name {
                case "p", "div", "section", "article", "header", "footer", "main":
                    startBlock(.body)
                    blockAttrs(attrs)
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    startBlock(.body)
                    sheet.apply(RichNamedStyle.headingId(Int(String(name.last!))!), to: &style)
                    blockAttrs(attrs)
                case "blockquote":
                    startBlock(.body)
                    sheet.apply("Quote", to: &style)
                    blockAttrs(attrs)
                case "pre":
                    startBlock(.body)
                    sheet.apply("Code", to: &style)
                    pre += 1
                case "ul": flush(); listStack.append(.bullet)
                case "ol": flush(); listStack.append(.numbered)
                case "li":
                    startBlock(.body)
                    blockAttrs(attrs)
                    open = true
                case "br": emit("\n")
                case "b", "strong", "i", "em", "u", "s", "strike", "del", "sup", "sub", "code", "tt", "kbd", "a", "span", "font":
                    charStack.append(char)
                    switch name {
                    case "b", "strong": char.bold = true
                    case "i", "em": char.italic = true
                    case "u": char.underline = true
                    case "s", "strike", "del": char.strikethrough = true
                    case "sup": char.script = .superscript
                    case "sub": char.script = .subscript
                    case "code", "tt", "kbd": if pre == 0 { char.fontFamily = OfficeFonts.mono }
                    case "a": if let href = attrs["href"], !href.isEmpty { char.link = href }
                    case "font":
                        if let face = attrs["face"].flatMap(_family) { char.fontFamily = face }
                        if let c = attrs["color"].flatMap({ _color($0.lowercased()) }) { char.color = c }
                    default: break
                    }
                    // The tag's own style wins over what the tag means: Google Docs wraps a whole copy in
                    // <b style="font-weight:normal">, which is not bold.
                    let css = _declarations(attrs["style"] ?? "")
                    _applyInlineStyle(css, to: &char)
                    ignoreStack.append(css["mso-list"] == "ignore")
                case "table":
                    flush()
                    tableCount += 1
                    table = ("h\(tableCount)", -1, 0)
                case "tr":
                    flush()
                    if table != nil { table!.row += 1; table!.col = -1 }
                case "td", "th":
                    if table != nil {
                        if table!.row < 0 { table!.row = 0; table!.col = -1 }   // a cell with no <tr>
                        table!.col += 1
                    }
                    startBlock(.body)
                    if name == "th" { char.bold = true }
                    open = true
                    if let span = attrs["colspan"].flatMap(Int.init), span > 1, table != nil {
                        cellSpan = span
                    }
                case "img":
                    if let src = attrs["src"], src.hasPrefix("data:image/"),
                       let comma = src.firstIndex(of: ","),
                       let data = Data(base64Encoded: String(src[src.index(after: comma)...]).trimmingWhitespace()),
                       let px = ImageAttachment.pngPixelSize(data) {
                        flush()
                        var w = Double(attrs["width"].flatMap(Double.init) ?? Double(px.width) * 0.75)
                        var h = Double(attrs["height"].flatMap(Double.init) ?? Double(px.height) * 0.75)
                        if w > 468 { h *= 468 / w; w = 468 }
                        out.append(RichParagraph(image: ImageAttachment(data: data, width: w, height: h)))
                    }
                case "head": inHead += 1
                default: break
                }
            case .close(let name):
                switch name {
                case "head": inHead = max(0, inHead - 1)
                case "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "li", "section", "article", "td", "th":
                    flush()
                    if name == "th" { char.bold = false }
                    if name == "td" || name == "th" {
                        open = false
                        if table != nil { table!.col += cellSpan - 1 }
                        cellSpan = 1
                    }
                    style = .body
                case "pre": flush(); pre = max(0, pre - 1); style = .body
                case "ul", "ol": flush(); _ = listStack.popLast()
                case "table": flush(); table = nil
                case "b", "strong", "i", "em", "u", "s", "strike", "del", "sup", "sub", "code", "tt", "kbd", "a", "span", "font":
                    if let prev = charStack.popLast() { char = prev }
                    _ = ignoreStack.popLast()
                default: break
                }
            }
        }
        flush()
        return out.isEmpty ? nil : out
    }

    /// A style attribute's declarations, names and values lower-cased (a font name keeps its case), the last
    /// of a name winning. Word's quoted font names use &quot;, already unescaped here.
    private static func _declarations(_ css: String) -> [String: String] {
        var out: [String: String] = [:]
        for decl in css.split(separator: ";") {
            let parts = decl.split(separator: ":", maxSplits: 1).map { $0.trimmingWhitespace() }
            guard parts.count == 2, !parts[0].isEmpty else { continue }
            let name = parts[0].lowercased()
            let value = parts[1].replacingAll("!important", with: "").trimmingWhitespace()
            out[name] = name == "font-family" ? value : value.lowercased()
        }
        return out
    }

    /// The first font a CSS font-family list names, unquoted; a generic family (sans-serif...) names none.
    private static func _family(_ list: String) -> String? {
        for item in list.split(separator: ",") {
            var f = item.trimmingWhitespace()
            if f.count >= 2, let q = f.first, q == "\"" || q == "'", f.last == q { f = String(f.dropFirst().dropLast()) }
            if f.isEmpty { continue }
            switch f.lowercased() {
            case "serif", "sans-serif", "monospace", "cursive", "fantasy", "system-ui", "inherit", "initial", "unset",
                 "-apple-system", "blinkmacsystemfont", "-webkit-standard": continue
            default: return f
            }
        }
        return nil
    }

    private static func _applyInlineStyle(_ css: [String: String], to char: inout CharStyle) {
        for (name, value) in css {
            switch name {
            case "font-weight":
                if value == "bold" || value == "bolder" || (Int(value) ?? 0) >= 600 { char.bold = true }
                else if value == "normal" || value == "lighter" || (Int(value) ?? 1000) < 600 { char.bold = false }
            case "font-style":
                if value == "italic" || value == "oblique" { char.italic = true } else if value == "normal" { char.italic = false }
            case "text-decoration", "text-decoration-line":
                if value.containsSubstring("underline") { char.underline = true }
                if value.containsSubstring("line-through") { char.strikethrough = true }
                if value == "none" { char.underline = false; char.strikethrough = false }
            case "color": if let c = _color(value) { char.color = c }
            case "background-color", "background", "mso-highlight": if let c = _color(value) { char.highlight = c }
            case "font-size":
                if value.hasSuffix("pt"), let v = Double(value.dropLast(2)), v > 0 { char.fontSize = v }
                else if value.hasSuffix("px"), let v = Double(value.dropLast(2)), v > 0 { char.fontSize = v * 0.75 }
            case "font-family": if let f = _family(value) { char.fontFamily = f }
            case "vertical-align":
                if value == "super" { char.script = .superscript } else if value == "sub" { char.script = .subscript }
            default: break
            }
        }
    }

    /// Whether a Word list marker ("1.", "a)", "iv.") numbers its item; a bullet ("·", "o", "§") does not.
    private static func _markerIsNumber(_ marker: String) -> Bool {
        let m = marker.filter { !$0.isWhitespace && $0 != "\u{00A0}" }
        guard let last = m.last, last == "." || last == ")", m.count >= 2 else { return false }
        return m.dropLast().allSatisfy { $0.isNumber || $0.isLetter || $0 == "." || $0 == "(" }
    }

    private static func _color(_ s: String) -> Color? {
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            if hex.count == 6, let v = Int64(hex, radix: 16) { return Color(0xFF000000 | v) }
            if hex.count == 3, let v = Int64(hex, radix: 16) {
                let r = (v >> 8) & 0xF, g = (v >> 4) & 0xF, b = v & 0xF
                return Color(0xFF000000 | (r * 17) << 16 | (g * 17) << 8 | (b * 17))
            }
        }
        if s.hasPrefix("rgb(") {
            let nums = s.dropFirst(4).dropLast().split(separator: ",").compactMap { Int64($0.trimmingWhitespace(newlines: false)) }
            if nums.count == 3 { return Color(0xFF000000 | nums[0] << 16 | nums[1] << 8 | nums[2]) }
        }
        return nil
    }

    // MARK: Tokenizer

    private enum Token { case text(String), open(String, [String: String]), close(String) }

    private static func _tokenize(_ html: String) -> [Token] {
        var out: [Token] = []
        let chars = Array(html)
        var i = 0
        var text = ""
        func flushText() { if !text.isEmpty { out.append(.text(_unescape(text))); text = "" } }
        while i < chars.count {
            let c = chars[i]
            if c == "<" {
                if i + 3 < chars.count, chars[i + 1] == "!", chars[i + 2] == "-", chars[i + 3] == "-" {
                    // A comment.
                    if let end = _find("-->", chars, from: i + 4) { i = end + 3 } else { i = chars.count }
                    continue
                }
                guard let end = _find(">", chars, from: i + 1) else { break }
                let inner = String(chars[(i + 1) ..< end]).trimmingWhitespace()
                i = end + 1
                if inner.hasPrefix("!") || inner.hasPrefix("?") { continue }
                flushText()
                if inner.hasPrefix("/") {
                    out.append(.close(String(inner.dropFirst()).trimmingWhitespace(newlines: false).lowercased()))
                    continue
                }
                var body = Substring(inner)
                let selfClosing = body.hasSuffix("/")
                if selfClosing { body = body.dropLast() }
                let nameEnd = body.firstIndex(where: { $0 == " " || $0 == "\n" || $0 == "\t" }) ?? body.endIndex
                let name = String(body[..<nameEnd]).lowercased()
                let attrs = _attributes(String(body[nameEnd...]))
                out.append(.open(name, attrs))
                if selfClosing || name == "br" || name == "img" || name == "hr" { if name != "br" && name != "img" { out.append(.close(name)) } }
                if name == "script" || name == "style" || name == "title" {
                    // Skip to the closing tag.
                    let closeTag = "</" + name
                    if let e = _find(closeTag, chars, from: i), let gt = _find(">", chars, from: e) { i = gt + 1 } else { i = chars.count }
                    out.append(.close(name))
                }
            } else {
                text.append(c)
                i += 1
            }
        }
        flushText()
        return out
    }

    private static func _attributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var name = ""
            while i < chars.count, !chars[i].isWhitespace, chars[i] != "=" { name.append(chars[i]); i += 1 }
            if name.isEmpty { break }
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var value = ""
            if i < chars.count, chars[i] == "=" {
                i += 1
                while i < chars.count, chars[i].isWhitespace { i += 1 }
                if i < chars.count, chars[i] == "\"" || chars[i] == "'" {
                    let q = chars[i]; i += 1
                    while i < chars.count, chars[i] != q { value.append(chars[i]); i += 1 }
                    i += 1
                } else {
                    while i < chars.count, !chars[i].isWhitespace { value.append(chars[i]); i += 1 }
                }
            }
            out[name.lowercased()] = _unescape(value)
        }
        return out
    }

    private static func _find(_ needle: String, _ chars: [Character], from: Int) -> Int? {
        let n = Array(needle)
        var i = from
        while i + n.count <= chars.count {
            if Array(chars[i ..< i + n.count]) == n { return i }
            i += 1
        }
        return nil
    }

    private static let _named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "copy": "\u{00A9}", "reg": "\u{00AE}", "trade": "\u{2122}", "hellip": "\u{2026}",
        "mdash": "\u{2014}", "ndash": "\u{2013}", "lsquo": "\u{2018}", "rsquo": "\u{2019}",
        "ldquo": "\u{201C}", "rdquo": "\u{201D}", "bull": "\u{2022}", "middot": "\u{00B7}",
    ]

    /// Entities, in one pass: a named or numeric one becomes its character,
    /// anything that does not decode stays as written. Never revisits text,
    /// so no input can loop it.
    private static func _unescape(_ s: String) -> String {
        guard s.containsSubstring("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            guard ch == "&" else { out.append(ch); i = s.index(after: i); continue }
            // Up to 10 characters of entity body, ended by ';'.
            var j = s.index(after: i)
            var body = ""
            var closed = false
            while j < s.endIndex, body.count < 10 {
                let c = s[j]
                if c == ";" { closed = true; break }
                if !(c.isLetter || c.isNumber || c == "#") { break }
                body.append(c)
                j = s.index(after: j)
            }
            var decoded: String? = nil
            if closed, !body.isEmpty {
                if body.hasPrefix("#") {
                    let digits = body.dropFirst()
                    let value = digits.hasPrefix("x") || digits.hasPrefix("X") ? Int(digits.dropFirst(), radix: 16) : Int(digits)
                    if let v = value, let scalar = UnicodeScalar(v) { decoded = String(Character(scalar)) }
                } else {
                    decoded = _named[body]
                }
            }
            if let decoded {
                out += decoded
                i = s.index(after: j)
            } else {
                out.append(ch)
                i = s.index(after: i)
            }
        }
        return out
    }

    // MARK: Writing

    /// A fragment or document as HTML, one element per paragraph, inline
    /// formatting as tags, pictures as data URLs, tables as tables.
    static func render(_ paragraphs: [RichParagraph], styles: RichStyleSheet = OfficeStyles.sheet) -> String {
        var out = "<html><body>"
        var i = 0
        var listOpen: ListKind? = nil
        func closeList() { if let k = listOpen { out += k == .bullet ? "</ul>" : "</ol>"; listOpen = nil } }
        while i < paragraphs.count {
            let p = paragraphs[i]
            if let cell = p.cell {
                closeList()
                var end = i
                while end < paragraphs.count, paragraphs[end].cell?.table == cell.table { end += 1 }
                let members = paragraphs[i ..< end]
                let rows = (members.compactMap { $0.cell?.row }.max() ?? 0) + 1
                let cols = (members.compactMap { $0.cell?.column }.max() ?? 0) + 1
                out += "<table border=\"1\" cellspacing=\"0\" cellpadding=\"4\">"
                for r in 0 ..< rows {
                    out += "<tr>"
                    var c = 0
                    while c < cols {
                        let cell = members.filter { $0.cell?.row == r && $0.cell?.column == c }
                        let span = min(cols - c, max(1, cell.first?.cell?.span ?? 1))
                        out += span > 1 ? "<td colspan=\"\(span)\">" : "<td>"
                        out += cell.map { _inline($0) }.joined(separator: "<br>")
                        out += "</td>"
                        c += span
                    }
                    out += "</tr>"
                }
                out += "</table>"
                i = end
                continue
            }
            if let image = p.image {
                closeList()
                let mime = image.isJPEG ? "image/jpeg" : image.isGIF ? "image/gif" : "image/png"
                out += "<p><img src=\"data:\(mime);base64,\(image.data.base64EncodedString())\" width=\"\(Int(image.width))\" height=\"\(Int(image.height))\"></p>"
                i += 1
                continue
            }
            if let kind = p.style.list {
                if listOpen != kind { closeList(); out += kind == .bullet ? "<ul>" : "<ol>"; listOpen = kind }
                out += "<li>\(_inline(p))</li>"
                i += 1
                continue
            }
            closeList()
            let named = styles.resolve(p.style)
            let tag: String
            if let h = p.style.heading { tag = "h\(min(6, max(1, h)))" }
            else if named?.id == "Quote" { tag = "blockquote" }
            else if named?.id == "Code" { tag = "pre" }
            else { tag = "p" }
            var attrs = ""
            switch p.style.alignment {
            case .left: break
            case .center: attrs = " style=\"text-align:center\""
            case .right: attrs = " style=\"text-align:right\""
            case .justify: attrs = " style=\"text-align:justify\""
            }
            out += "<\(tag)\(attrs)>\(_inline(p))</\(tag)>"
            i += 1
        }
        closeList()
        return out + "</body></html>"
    }

    private static func _inline(_ p: RichParagraph) -> String {
        var out = ""
        var pos = 0
        let utf16 = p.text.utf16
        for run in p.runs where run.length > 0 {
            let a = utf16.index(utf16.startIndex, offsetBy: pos)
            let b = utf16.index(a, offsetBy: run.length)
            var piece = _escape(String(utf16[a ..< b]) ?? "").replacingAll("\n", with: "<br>")
            pos += run.length
            let s = run.style
            var css: [String] = []
            if let c = s.color { css.append("color:#\(_hex(c))") }
            if let c = s.highlight { css.append("background-color:#\(_hex(c))") }
            if let size = s.fontSize { css.append("font-size:\(size)pt") }
            if let family = s.fontFamily, family != OfficeFonts.mono { css.append("font-family:'\(family)'") }
            if !css.isEmpty { piece = "<span style=\"\(css.joined(separator: ";"))\">\(piece)</span>" }
            if s.fontFamily == OfficeFonts.mono { piece = "<code>\(piece)</code>" }
            if s.bold { piece = "<b>\(piece)</b>" }
            if s.italic { piece = "<i>\(piece)</i>" }
            if s.underline { piece = "<u>\(piece)</u>" }
            if s.strikethrough { piece = "<s>\(piece)</s>" }
            if s.script == .superscript { piece = "<sup>\(piece)</sup>" }
            if s.script == .subscript { piece = "<sub>\(piece)</sub>" }
            if let link = s.link { piece = "<a href=\"\(_escape(link))\">\(piece)</a>" }
            out += piece
        }
        return out
    }

    private static func _escape(_ s: String) -> String {
        s.replacingAll("&", with: "&amp;").replacingAll("<", with: "&lt;")
            .replacingAll(">", with: "&gt;").replacingAll("\"", with: "&quot;")
    }

    private static func _hex(_ c: Color) -> String { String(printf: "%06X", UInt32(truncatingIfNeeded: c.value & 0xFFFFFF)) }
}

/// Writer's clipboard: RTF and HTML out, RTF or HTML in, through the
/// formats the app already speaks.
struct OfficeClipboardCodec: RichClipboardCodec {
    func encode(_ fragment: [RichParagraph], styles: RichStyleSheet, text: String) -> ClipboardData {
        var doc = RichDocument(paragraphs: fragment)
        doc.styles = styles
        return ClipboardData(text: text, rtf: RtfFormat.render(doc), html: HtmlFormat.render(fragment, styles: styles))
    }

    func decode(_ data: ClipboardData) -> [RichParagraph]? {
        if let rtf = data.rtf, let doc = RtfFormat.parse(rtf), !doc.paragraphs.isEmpty {
            return doc.paragraphs
        }
        if let html = data.html, let paragraphs = HtmlFormat.parse(html) {
            return paragraphs
        }
        return nil
    }
}
