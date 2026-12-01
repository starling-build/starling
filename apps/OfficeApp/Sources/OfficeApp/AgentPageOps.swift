#if !os(WASI)
import Foundation
import OfficeText

/// The page and reference ops (W-AGENT-1 task 9): Layout > Size, Orientation and Margins; the header and footer;
/// References > Table of Contents (insert and update); Insert > Bookmark. Each is the call the ribbon makes.
extension AgentSession {
    static let pageOps: [Op] = [
        Op(name: "pageSetup", args: "size?, width?, height?, orientation?, marginTop?, marginBottom?, marginLeft?, marginRight?",
           summary: "the page of the cursor's section: size letter|a4|legal (or width and height in points), orientation portrait|landscape, margins in points",
           edits: true) { s, a in try s.pageSetupOp(a) },
        Op(name: "headerFooter", args: "header?, footer?",
           summary: "the header and footer text; {PAGE} and {NUMPAGES} are the page number and page count fields; \"\" clears",
           edits: true) { s, a in try s.headerFooter(a) },
        Op(name: "toc", args: "levels?, pageNumbers?, hyperlinks?",
           summary: "insert a table of contents of headings 1-levels (default 3) after the cursor's paragraph (in its place when empty), with page numbers",
           edits: true) { s, a in try s.toc(a) },
        Op(name: "updateToc", args: "pagesOnly?",
           summary: "bring the table of contents up to date: new and renamed headings, or the page numbers only", edits: true) { s, a in
            try s.updateToc(a)
        },
        Op(name: "bookmark", args: "name, delete?",
           summary: "bookmark the selection (or the cursor) as name (a letter, then letters, digits, _; at most 40), or delete it",
           edits: true) { s, a in try s.bookmark(a) },
    ]

    /// The page the session lays out, saves and prints with follows the document's last section (undo changes it).
    func syncPageSetup() {
        if let last = controller.document.lastSectionPage, last != pageSetup { pageSetup = last }
    }

    func pageSetupOp(_ a: Args) throws -> Reply {
        let c = controller
        let mark = c.sectionMark(containing: c.selection.focus.paragraph)
        var p = (mark < 0 ? pageSetup : (c.document.paragraphs[mark].style.sectionPage ?? pageSetup)).physical
        var any = false
        let landscape = p.isLandscape
        if let size = try a.optionalString("size") {
            let sizes: [String: PageSetup] = ["letter": .letter, "a4": .a4, "legal": PageSetup(width: 612, height: 1008)]
            guard let base = sizes[size.lowercased()] else { throw Failure("size is letter, a4 or legal (or give width and height)") }
            p.width = landscape ? base.height : base.width; p.height = landscape ? base.width : base.height
            any = true
        }
        let w = try a.optionalDouble("width"), h = try a.optionalDouble("height")
        for v in [w, h].compactMap({ $0 }) where !(v >= 72 && v <= 1584) { throw Failure("width and height are 72...1584 points") }
        if let w { p.width = w; any = true }
        if let h { p.height = h; any = true }
        if let o = try a.optionalString("orientation") {
            guard o == "portrait" || o == "landscape" else { throw Failure("orientation is portrait or landscape") }
            if (o == "landscape") != p.isLandscape { p = p.rotated() }
            any = true
        }
        let margins: [(String, WritableKeyPath<PageSetup, Double>)] = [
            ("marginTop", \.marginTop), ("marginBottom", \.marginBottom), ("marginLeft", \.marginLeft), ("marginRight", \.marginRight),
        ]
        for (key, path) in margins {
            guard let v = try a.optionalDouble(key) else { continue }
            guard v >= 0, v <= 1584 else { throw Failure("\(key) is 0...1584 points") }
            p[keyPath: path] = v; any = true
        }
        guard any else { throw Failure("pageSetup needs size, width, height, orientation or a margin") }
        guard p.width - p.marginLeft - p.marginRight >= 36, p.height - p.marginTop - p.marginBottom >= 36 else {
            throw Failure("the margins leave less than half an inch of text")
        }
        c.setPageSetup(p, lastSetup: pageSetup)
        syncPageSetup()
        return ["width": p.width, "height": p.height]
    }

    func headerFooter(_ a: Args) throws -> Reply {
        let header = try a.optionalString("header"), footer = try a.optionalString("footer")
        guard header != nil || footer != nil else { throw Failure("headerFooter needs \"header\" or \"footer\"") }
        let kept = controller.setHeaderFooter(header: header, footer: footer)
        guard kept.isEmpty else {
            throw Failure("the document's \(kept.map { $0 == .header ? "header" : "footer" }.joined(separator: " and ")) holds more than text (pictures, tables): left as it is")
        }
        return [:]
    }

    /// The page each paragraph starts on, as the document lays out now: the table of contents' page numbers.
    private func pageLabels() -> (RichDocument) -> (Int) -> String? {
        let setup = pageSetup, theme = theme
        return { PdfExport.pageLabels($0, pageSetup: setup, theme: theme) }
    }

    func toc(_ a: Args) throws -> Reply {
        var o = ContentsOptions()
        if let levels = try a.optionalInt("levels") {
            guard (1 ... 9).contains(levels) else { throw Failure("levels is 1...9") }
            o.levels = levels
        }
        if let v = try a.optionalBool("pageNumbers") { o.showPageNumbers = v }
        if let v = try a.optionalBool("hyperlinks") { o.hyperlinks = v }
        let labels = pageLabels()
        guard controller.insertTableOfContents(o, width: pageSetup.columnWidth, pageOf: labels(controller.document), layout: labels) else {
            throw Failure("no headings to list (style paragraphs Heading1...)")
        }
        controller.assignParagraphIDs()
        return ["para": Self.idString(controller.document.paragraphs[controller.document.clamped(controller.selection.focus).paragraph].id)]
    }

    func updateToc(_ a: Args) throws -> Reply {
        let labels = pageLabels()
        guard controller.updateTableOfContents(pagesOnly: try a.optionalBool("pagesOnly") ?? false, width: pageSetup.columnWidth,
                                               pageOf: labels(controller.document), layout: labels) else {
            throw Failure("the document has no table of contents")
        }
        return [:]
    }

    func bookmark(_ a: Args) throws -> Reply {
        let name = try a.string("name")
        if try a.optionalBool("delete") == true {
            guard controller.bookmarkEntries().contains(where: { $0.name == name }) else { throw Failure("no bookmark \"\(name)\"") }
            controller.deleteBookmark(name)
            return [:]
        }
        guard controller.addBookmark(name) else {
            throw Failure("\"\(name)\" is not a bookmark name Word takes (a letter, then letters, digits, _; at most 40)")
        }
        return ["name": name]
    }
}
#endif
