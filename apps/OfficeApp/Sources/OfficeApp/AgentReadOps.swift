#if !os(WASI)
import Foundation
import OfficeText

/// The read-back ops (W-AGENT-1 task 6, docs/plans/writer-agent-api.md section 3): the outline with page numbers,
/// a dump of the paragraphs, and pages painted to PNG, so an agent can check what it wrote.
extension AgentSession {
    static let readOps: [Op] = [
        Op(name: "outline", args: "", summary: "the headings: para id, level, text and the page each starts on") { s, _ in
            s.outline()
        },
        Op(name: "dump", args: "from+to?, full?",
           summary: "per paragraph: id, style, text (80 characters unless full), list, cell, pictures; then tables, bookmarks, floating objects. A range dumps only its paragraphs") { s, a in
            s.dump(full: a["full"] as? Bool == true, range: a["from"] != nil)
        },
        Op(name: "render", args: "dir, pages?, scale?",
           summary: "paint pages (1-based list, default all) to <dir>/page-N.png at scale (default 1.5 = 108 dpi)") { s, a in
            try s.render(a)
        },
    ]

    func outline() -> Reply {
        let doc = controller.document
        let layout = layout()
        let headings: [Reply] = controller.outlineHeadings().map { h in
            var out: Reply = ["para": Self.idString(doc.paragraphs[h.index].id), "level": h.level, "text": h.text]
            if let page = layout.pageNumber(ofParagraph: h.index) { out["page"] = page }
            return out
        }
        return ["headings": headings, "pageCount": layout.pageCount]
    }

    func dump(full: Bool, range: Bool) -> Reply {
        let doc = controller.document
        let indices = range ? doc.paragraphIndices(in: controller.selection) : Array(doc.paragraphs.indices)
        func picture(_ image: ImageAttachment, id: String?) -> Reply {
            var out: Reply = ["kind": "picture", "name": image.name, "width": image.width, "height": image.height]
            if let id { out["id"] = id }
            return out
        }
        var tables: [String: (rows: Int, columns: Int, first: Int)] = [:]
        let paragraphs: [Reply] = indices.map { i in
            let p = doc.paragraphs[i]
            var out: Reply = ["para": Self.idString(p.id), "style": doc.styles.id(of: p.style)]
            out["text"] = full || p.text.count <= 80 ? p.text : String(p.text.prefix(80)) + "…"
            if let list = p.style.list { out["list"] = ["kind": list == .bullet ? "bullet" : "numbered", "level": p.style.listLevel] }
            if let cell = p.cell { out["cell"] = ["table": cell.table, "row": cell.row, "col": cell.column] }
            var objects: [Reply] = []
            if let image = p.image { objects.append(picture(image, id: nil)) }
            for id in p.inlineImages.keys.sorted() { objects.append(picture(p.inlineImages[id]!, id: id)) }
            if !objects.isEmpty { out["objects"] = objects }
            return out
        }
        // Tables over the whole document (a range still says which tables exist), in document order.
        for (i, p) in doc.paragraphs.enumerated() {
            guard let cell = p.cell else { continue }
            let t = tables[cell.table] ?? (0, 0, i)
            tables[cell.table] = (max(t.rows, cell.row + 1), max(t.columns, cell.column + cell.span), t.first)
        }
        let tableList: [Reply] = tables.sorted { $0.value.first < $1.value.first }.map { key, t in
            ["table": key, "rows": t.rows, "columns": t.columns, "para": Self.idString(doc.paragraphs[t.first].id)]
        }
        let bookmarks: [Reply] = controller.bookmarkEntries().map { b in
            let at = doc.clamped(b.start)
            return ["name": b.name, "para": Self.idString(doc.paragraphs[at.paragraph].id), "offset": at.offset]
        }
        let floating: [Reply] = controller.floatingObjects.map { o in
            var out: Reply = ["name": o.name, "para": Self.idString(doc.paragraphs[min(o.index, doc.paragraphs.count - 1)].id)]
            if let id = o.id { out["id"] = id }
            return out
        }
        return ["paragraphs": paragraphs, "tables": tableList, "bookmarks": bookmarks, "floating": floating]
    }

    func render(_ a: Args) throws -> Reply {
        let dir = try a.string("dir")
        let scale = try a.optionalDouble("scale") ?? 1.5
        guard scale > 0, scale <= 8 else { throw Failure("scale is above 0 and at most 8") }
        let painter = PagePainter(document: controller.document, setup: pageSetup, theme: theme)
        var pages = Array(1 ... max(1, painter.pageCount))
        if let v = a["pages"] {
            guard let list = v as? [Int], !list.isEmpty else { throw Failure("pages is a list of page numbers from 1") }
            if let bad = list.first(where: { !(1 ... painter.pageCount).contains($0) }) {
                throw Failure("no page \(bad) (the document has \(painter.pageCount))")
            }
            pages = list
        }
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        } catch { throw Failure("cannot make \(dir): \(error.localizedDescription)") }
        var files: [String] = []
        for page in pages {
            guard let png = painter.png(page: page - 1, scale: scale) else { throw Failure("page \(page) did not paint") }
            let path = (dir as NSString).appendingPathComponent("page-\(page).png")
            do { try png.write(to: URL(fileURLWithPath: path)) } catch { throw Failure("cannot write \(path)") }
            files.append(path)
        }
        return ["pageCount": painter.pageCount, "files": files]
    }
}
#endif
