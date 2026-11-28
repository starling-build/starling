// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Slicers (X-PV-1): a box of buttons, one per distinct value of a table
// column or a pivot field; the pressed buttons are what the table or pivot
// lets through. A slicer is two things in a file: its cache (the workbook's:
// which column or field, and for a pivot which items are picked) and the
// slicer itself (the sheet's: caption, style, columns, button height), drawn
// through a drawing anchor that names it.
//
// A table slicer keeps no picks of its own: they are the table's filter. A
// pivot slicer's picks are its cache's, and the pivot shows only them.

import Foundation

/// What a slicer filters.
enum SlicerSource: Equatable, Sendable {
    /// A table (its `id`) and one of its columns (the `tableColumn` id, not its position).
    case table(tableId: Int, columnId: Int)
    /// Pivot tables on one cache (the x14 `pivotCacheId`) and the field the cache calls `sourceName`.
    case pivot(cacheId: Int, pivots: [SlicerPivot])
}

/// A pivot table a slicer drives: its sheet (`sheetId`) and name.
struct SlicerPivot: Equatable, Sendable {
    var tabId: Int
    var name: String
}

/// One button of a pivot slicer as the file lists it: the cache's shared item `x`, its label, and
/// `nd` (no data: the item is in the cache but no source row has it).
struct SlicerItem: Equatable, Sendable {
    var x: Int
    var label: String
    var noData = false
}

/// A slicer cache: the workbook's record of what a slicer filters.
struct SlicerCache: Equatable, Sendable {
    /// Its defined name (`Slicer_Region`), which the sheet's slicers point at.
    var name: String
    /// The column header or cache field it filters.
    var sourceName: String
    var source: SlicerSource
    /// A pivot slicer's items, in the order it shows them.
    var items: [SlicerItem] = []
    /// A pivot slicer's picked labels; nil is all of them (no filter).
    var selected: Set<String>? = nil
    /// Z to A instead of A to Z.
    var descending = false
    /// Items no row has (behind the other filters) are left out rather than greyed.
    var hideNoData = false
    /// The part it came from, nil for one made here.
    var path: String? = nil
    var uid: String? = nil
    /// Its picks or its pivots changed here: the part is written again on save.
    var edited = false
    var isNew: Bool { path == nil }
}

/// A slicer on a sheet.
struct SheetSlicer: Equatable, Sendable {
    /// Its own name, which its drawing anchor names.
    var name: String
    /// The cache it shows (`SlicerCache.name`).
    var cache: String
    var caption: String
    var style = "SlicerStyleLight1"
    /// Buttons across.
    var columnCount = 1
    /// A button's height in points (the file writes EMU).
    var rowHeight = 19.2
    var showCaption = true
    var uid: String? = nil
    /// Its caption, style, columns or button height changed here.
    var edited = false
}

enum SlicersXML {
    static let ns = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/main"
    static let graphicURI = "http://schemas.microsoft.com/office/drawing/2010/slicer"

    /// The workbook's slicer caches, in part order.
    static func readCaches(_ parts: [String: Data]) -> [SlicerCache] {
        let pivotCaches = _pivotCaches(parts)
        return parts.keys.filter { $0.hasPrefix("xl/slicerCaches/") && $0.hasSuffix(".xml") }.sorted().compactMap { path in
            guard let root = parts[path].flatMap({ XNode.parse($0) }), let name = root["name"], let sourceName = root["sourceName"] else { return nil }
            var c: SlicerCache
            if let tab = root.child("data")?.child("tabular"), let id = Int(tab["pivotCacheId"] ?? "") {
                let pivots = root.child("pivotTables")?.kids("pivotTable").compactMap { p -> SlicerPivot? in
                    guard let t = Int(p["tabId"] ?? ""), let n = p["name"] else { return nil }
                    return SlicerPivot(tabId: t, name: n)
                } ?? []
                c = SlicerCache(name: name, sourceName: sourceName, source: .pivot(cacheId: id, pivots: pivots))
                let labels = pivotCaches[id].flatMap { _sharedLabels($0, field: sourceName) } ?? []
                var picked = Set<String>(), all = true
                for i in tab.child("items")?.kids("i") ?? [] {
                    guard let x = Int(i["x"] ?? ""), x >= 0, x < labels.count else { continue }
                    c.items.append(SlicerItem(x: x, label: labels[x], noData: i["nd"] == "1"))
                    if i["s"] == "1" { picked.insert(labels[x]) } else { all = false }
                }
                c.selected = all ? nil : picked
                c.descending = tab["sortOrder"] == "descending"
            } else if let t = root.descendants("x15:tableSlicerCache").first ?? _anyLocal(root, "tableSlicerCache"),
                      let tid = Int(t["tableId"] ?? ""), let col = Int(t["column"] ?? "") {
                c = SlicerCache(name: name, sourceName: sourceName, source: .table(tableId: tid, columnId: col))
                c.descending = t["sortOrder"] == "descending"
            } else { return nil }
            c.path = path
            c.uid = root["xr10:uid"]
            c.hideNoData = _anyLocal(root, "slicerCacheHideItemsWithNoData") != nil
            return c
        }
    }

    /// A sheet's slicers (from the slicers part its relationships name) and that part's path.
    static func readSheet(sheetPath: String, parts: [String: Data]) -> ([SheetSlicer], String?) {
        var out: [SheetSlicer] = [], part: String? = nil
        for r in Xlsx._relList(Xlsx._part(parts, Xlsx._relsPath(sheetPath))) where r.type.hasSuffix("/slicer") {
            let dir = sheetPath.deletingLastPathComponent
            let path = Xlsx._resolve(r.target, base: dir.isEmpty ? "" : dir + "/")
            guard let root = parts[path].flatMap({ XNode.parse($0) }) else { continue }
            part = part ?? path
            for s in root.kids("slicer") {
                guard let name = s["name"], let cache = s["cache"] else { continue }
                var sl = SheetSlicer(name: name, cache: cache, caption: s["caption"] ?? name)
                if let st = s["style"] { sl.style = st }
                if let n = Int(s["columnCount"] ?? ""), n >= 1 { sl.columnCount = n }
                if let h = Double(s["rowHeight"] ?? ""), h > 0 { sl.rowHeight = h / 12700 }
                sl.showCaption = s["showCaption"] != "0"
                sl.uid = s["xr10:uid"]
                out.append(sl)
            }
        }
        return (out, part)
    }

    /// Pivot cache definitions by their x14 `pivotCacheId`.
    static func _pivotCaches(_ parts: [String: Data]) -> [Int: XNode] {
        var out: [Int: XNode] = [:]
        for k in parts.keys.sorted() where k.hasPrefix("xl/pivotCache/pivotCacheDefinition") && k.hasSuffix(".xml") {
            guard let root = parts[k].flatMap({ XNode.parse($0) }),
                  let id = _anyLocal(root, "pivotCacheDefinition").flatMap({ Int($0["pivotCacheId"] ?? "") }) else { continue }
            out[id] = root
        }
        return out
    }

    /// A cache field's shared items as a pivot shows them.
    static func _sharedLabels(_ cache: XNode, field: String) -> [String]? {
        guard let cf = cache.child("cacheFields")?.kids("cacheField").first(where: { $0["name"] == field }) else { return nil }
        if let g = cf.child("fieldGroup")?.child("groupItems") { return g.children.map(_label) }
        return cf.child("sharedItems")?.children.map(_label)
    }

    static func _label(_ n: XNode) -> String {
        let local = n.name.split(separator: ":").last.map(String.init) ?? n.name
        let v = n["v"] ?? ""
        switch local {
        case "m": return PivotItem(.empty).shown
        case "n": return PivotItem(.number(Double(v) ?? 0)).shown
        case "b": return PivotItem(.bool(v == "1" || v == "true")).shown
        case "d": return String(v.prefix(10))
        default: return v
        }
    }

    /// The first element anywhere below `n` whose local name is `local`.
    static func _anyLocal(_ n: XNode, _ local: String) -> XNode? {
        for c in n.children {
            if c.name == local || c.name.hasSuffix(":" + local) { return c }
            if let d = _anyLocal(c, local) { return d }
        }
        return nil
    }
}

extension SlicerCache {
    var isTableSlicer: Bool { if case .table = source { return true } else { return false } }
}

extension Workbook {
    /// The cache behind the slicer named `name` on `ws`.
    func slicerCache(forSlicer name: String, on ws: Worksheet) -> SlicerCache? {
        guard let s = ws.slicers.first(where: { $0.name == name }) else { return nil }
        return slicerCaches.first { $0.name == s.cache }
    }
}

extension SlicerCache {
    /// Whether it drives the pivot `name` on the sheet with `sheetId`.
    func drives(sheetId: Int?, pivot name: String) -> Bool {
        guard case .pivot(_, let ps) = source, let sheetId else { return false }
        return ps.contains { $0.tabId == sheetId && $0.name == name }
    }
}

extension SlicersXML {
    /// A pivot slicer cache's part with its items put back over the pivot cache written here: `pivotCacheId`, and one `<i>` per
    /// shared item of the field (`x` its index there), picked or not.
    static func rewritePivotCache(_ original: Data, _ c: SlicerCache, cacheId: Int, labels: [String]) -> Data {
        var xml = String(decoding: original, as: UTF8.self)
        guard let t = xml.findRange(of: "<tabular"), let gt = xml.findRange(of: ">", in: t.upperBound ..< xml.endIndex) else { return original }
        var order = Array(labels.indices)
        if c.descending { order.reverse() }
        let items = "<items count=\"\(order.count)\">" + order.map { x in
            (c.selected?.contains(labels[x]) ?? true) ? "<i x=\"\(x)\" s=\"1\"/>" : "<i x=\"\(x)\"/>"
        }.joined() + "</items>"
        var open = String(xml[t.lowerBound ..< gt.upperBound])
        let selfClosed = open.hasSuffix("/>")
        if selfClosed { open = String(open.dropLast(2)) + ">" }
        open = TablesXML._setAttr(open, "pivotCacheId", "\(cacheId)")
        if selfClosed {
            xml.replaceSubrange(t.lowerBound ..< gt.upperBound, with: open + items + "</tabular>")
        } else if let end = xml.findRange(of: "</tabular>", in: gt.upperBound ..< xml.endIndex) {
            var body = String(xml[gt.upperBound ..< end.lowerBound])
            if let a = body.findRange(of: "<items"), let b = body.findRange(of: "</items>", in: a.upperBound ..< body.endIndex) {
                body.replaceSubrange(a.lowerBound ..< b.upperBound, with: items)
            } else if let a = body.findRange(of: "<items"), let b = body.findRange(of: "/>", in: a.upperBound ..< body.endIndex) {
                body.replaceSubrange(a.lowerBound ..< b.upperBound, with: items)
            } else {
                body = items + body
            }
            xml.replaceSubrange(t.lowerBound ..< end.upperBound, with: open + body + "</tabular>")
        }
        return Data(xml.utf8)
    }
}

// Writing. A slicer made, edited or deleted here rewrites its sheet's slicers part; the rest stay byte for byte. Pivot
// slicers and table slicers keep separate parts, as Excel writes them: each kind is listed by its own extLst entry.
extension SlicersXML {
    static let x15 = "http://schemas.microsoft.com/office/spreadsheetml/2010/11/main"
    static let cacheType = "application/vnd.ms-excel.slicerCache+xml"
    static let slicersType = "application/vnd.ms-excel.slicer+xml"
    static let cacheRel = "http://schemas.microsoft.com/office/2007/relationships/slicerCache"
    static let slicersRel = "http://schemas.microsoft.com/office/2007/relationships/slicer"
    /// extLst entries: a sheet's pivot slicers, its table slicers; the workbook's pivot and table slicer caches.
    static let sheetPivotExt = "{A8765BA9-456A-4dab-B4F3-ACF838C121DE}", sheetTableExt = "{3A4CF648-6AED-40f4-86FF-DC5316D8AED3}"
    static let bookPivotExt = "{BBE1A952-AA13-448e-AADC-164F8A28A991}", bookTableExt = "{46BE6895-7355-4a93-B00E-2C351335B9C9}"
    static let root = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

    struct SheetOut {
        var parts: [String: Data] = [:]
        var overrides: [(String, String)] = []
        var dropped: Set<String> = []
        /// The sheet's extLst when it changed ("" for none left).
        var extLst: String? = nil
    }

    /// The sheet's slicers parts, relationships and extLst entries for what `ws.slicers` holds now.
    static func writeSheet(_ ws: Worksheet, book: Workbook, sheetPath: String, original: [String: Data], fresh: () -> String,
                           rels: inout [(id: String, type: String, target: String)], relsChanged: inout Bool) -> SheetOut {
        var out = SheetOut()
        let dir = sheetPath.deletingLastPathComponent
        let base = dir.isEmpty ? "" : dir + "/"
        let keptExt = ws.keptElements.first { $0.name == "extLst" }.flatMap { Sparklines.withoutEmptySparklineExt($0.text) } ?? ""
        var ext = keptExt
        let tableIds = Set(_relIds(in: _extBody(keptExt, uri: sheetTableExt) ?? ""))
        // The parts the file had, by kind.
        var had: [Bool: (path: String, id: String, names: [String])] = [:]
        for r in rels where r.type == slicersRel || r.type.hasSuffix("/slicer") {
            let path = Xlsx._resolve(r.target, base: base)
            let names = original[path].flatMap { XNode.parse($0) }?.kids("slicer").compactMap { $0["name"] } ?? []
            let table = tableIds.contains(r.id)
            if had[table] == nil { had[table] = (path, r.id, names) }
        }
        let isTable: (SheetSlicer) -> Bool = { s in book.slicerCaches.first { $0.name == s.cache }?.isTableSlicer ?? false }
        for table in [false, true] {
            let group = ws.slicers.filter { isTable($0) == table }
            let uri = table ? sheetTableExt : sheetPivotExt
            if let h = had[table] {
                if group.isEmpty {
                    out.dropped.insert(h.path)
                    rels.removeAll { $0.id == h.id }; relsChanged = true
                    ext = _removeRef(ext, uri: uri, id: h.id, tag: "x14:slicer")
                } else if group.map(\.name) != h.names || group.contains(where: \.edited) {
                    out.parts[h.path] = Data(slicersPart(group, original: original[h.path]).utf8)
                }
            } else if !group.isEmpty {
                let path = fresh()
                let id = Xlsx._freshId(rels)
                rels.append((id, slicersRel, "../slicers/" + path.lastPathComponent)); relsChanged = true
                out.parts[path] = Data(slicersPart(group, original: nil).utf8)
                out.overrides.append(("/" + path, slicersType))
                let ref = "<x14:slicer r:id=\"\(id)\"/>"
                ext = table
                    ? _addRef(ext, uri: uri, ref: ref, close: "</x14:slicerList>",
                              open: "<ext uri=\"\(uri)\" xmlns:x15=\"\(x15)\"><x14:slicerList xmlns:x14=\"\(ns)\">")
                    : _addRef(ext, uri: uri, ref: ref, close: "</x14:slicerList>",
                              open: "<ext uri=\"\(uri)\" xmlns:x14=\"\(ns)\"><x14:slicerList>")
            }
        }
        if ext != keptExt { out.extLst = ext == "<extLst></extLst>" ? "" : ext }
        return out
    }

    /// A slicers part for `group`: a slicer the file had keeps its element (its unmodelled attributes too), with what
    /// changed here set over it.
    static func slicersPart(_ group: [SheetSlicer], original: Data?) -> String {
        let text = original.map { String(decoding: $0, as: UTF8.self) } ?? ""
        var head = root + "<slicers xmlns=\"\(ns)\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" mc:Ignorable=\"x\" xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        var olds: [String: String] = [:]
        if let a = text.findRange(of: "<slicers"), let gt = text.findRange(of: ">", in: a.upperBound ..< text.endIndex) {
            head = String(text[text.startIndex ..< gt.upperBound])
            var from = gt.upperBound
            while let s = text.findRange(of: "<slicer ", in: from ..< text.endIndex) {
                // A slicer element is empty or holds an extLst.
                guard let gt2 = text.findRange(of: ">", in: s.upperBound ..< text.endIndex) else { break }
                var e = gt2.upperBound
                if text[text.index(before: gt2.lowerBound)] != "/", let c = text.findRange(of: "</slicer>", in: gt2.upperBound ..< text.endIndex) { e = c.upperBound }
                let el = String(text[s.lowerBound ..< e])
                if let n = XNode.parse(Data(el.utf8))?["name"] { olds[n] = el }
                from = e
            }
        }
        var body = ""
        for s in group {
            var el = olds[s.name] ?? "<slicer name=\"\(Xlsx._esc(s.name))\" cache=\"\(Xlsx._esc(s.cache))\"/>"
            if olds[s.name] == nil || s.edited {
                el = _setOn(el, "caption", Xlsx._esc(s.caption))
                el = s.columnCount == 1 ? _removeOn(el, "columnCount") : _setOn(el, "columnCount", "\(s.columnCount)")
                el = s.showCaption ? _removeOn(el, "showCaption") : _setOn(el, "showCaption", "0")
                el = _setOn(el, "style", Xlsx._esc(s.style))
                el = _setOn(el, "rowHeight", "\(Int((s.rowHeight * 12700).rounded()))")
            }
            body += el
        }
        return head + body + "</slicers>"
    }

    /// A slicer cache part for one made here. A pivot one's items are filled in when its pivot is written.
    static func newCachePart(_ c: SlicerCache) -> String {
        let open = "<slicerCacheDefinition xmlns=\"\(ns)\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\" mc:Ignorable=\"x\" xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" name=\"\(Xlsx._esc(c.name))\" sourceName=\"\(Xlsx._esc(c.sourceName))\">"
        let sort = c.descending ? " sortOrder=\"descending\"" : ""
        switch c.source {
        case .pivot(let id, let pivots):
            return root + open + "<pivotTables>" + pivots.map { "<pivotTable tabId=\"\($0.tabId)\" name=\"\(Xlsx._esc($0.name))\"/>" }.joined()
                + "</pivotTables><data><tabular pivotCacheId=\"\(id)\"\(sort)/></data></slicerCacheDefinition>"
        case .table(let t, let col):
            return root + open + "<extLst><x:ext uri=\"{2F2917AC-EB37-4324-AD4E-5DD8C200BD13}\" xmlns:x15=\"\(x15)\"><x15:tableSlicerCache tableId=\"\(t)\" column=\"\(col)\"\(sort)/></x:ext></extLst></slicerCacheDefinition>"
        }
    }

    struct BookOut {
        /// Parts of new caches by cache name (a pivot one gets its items after).
        var newParts: [String: (path: String, data: Data)] = [:]
        var overrides: [(String, String)] = []
        var dropped: Set<String> = []
        var addPivot: [String] = [], addTable: [String] = [], removed: Set<String> = []
    }

    /// The workbook's relationships for new and deleted slicer caches.
    static func writeBook(_ book: Workbook, original: [String: Data], fresh: () -> String,
                          rels: inout [(id: String, type: String, target: String)]) -> BookOut {
        var out = BookOut()
        let kept = Set(book.slicerCaches.compactMap(\.path))
        for r in rels where r.type == cacheRel || r.type.hasSuffix("/slicerCache") {
            let path = Xlsx._resolve(r.target, base: "xl/")
            guard !kept.contains(path) else { continue }
            out.dropped.insert(path); out.removed.insert(r.id)
        }
        rels.removeAll { out.removed.contains($0.id) }
        for c in book.slicerCaches where c.isNew {
            let path = fresh(), id = Xlsx._freshId(rels)
            rels.append((id, cacheRel, String(path.dropFirst("xl/".count))))
            out.newParts[c.name] = (path, Data(newCachePart(c).utf8))
            out.overrides.append(("/" + path, cacheType))
            if c.isTableSlicer { out.addTable.append(id) } else { out.addPivot.append(id) }
        }
        return out
    }

    /// The workbook part with its slicer cache lists brought up to date.
    static func patchWorkbook(_ xml: String, _ o: BookOut) -> String {
        guard !o.addPivot.isEmpty || !o.addTable.isEmpty || !o.removed.isEmpty else { return xml }
        var ext = ""
        var head = xml, tail = ""
        if let a = xml.findRange(of: "<extLst>"), let b = xml.findRange(of: "</extLst>", backwards: true) {
            head = String(xml[xml.startIndex ..< a.lowerBound]); ext = String(xml[a.lowerBound ..< b.upperBound]); tail = String(xml[b.upperBound...])
        } else if let b = xml.findRange(of: "</workbook>", backwards: true) {
            head = String(xml[xml.startIndex ..< b.lowerBound]); tail = String(xml[b.lowerBound...])
        }
        for id in o.removed.sorted() {
            ext = _removeRef(ext, uri: bookPivotExt, id: id, tag: "x14:slicerCache")
            ext = _removeRef(ext, uri: bookTableExt, id: id, tag: "x14:slicerCache")
        }
        for id in o.addPivot {
            ext = _addRef(ext, uri: bookPivotExt, ref: "<x14:slicerCache r:id=\"\(id)\"/>", close: "</x14:slicerCaches>",
                          open: "<ext uri=\"\(bookPivotExt)\" xmlns:x14=\"\(ns)\"><x14:slicerCaches>", first: true)
        }
        for id in o.addTable {
            ext = _addRef(ext, uri: bookTableExt, ref: "<x14:slicerCache r:id=\"\(id)\"/>", close: "</x15:slicerCaches>",
                          open: "<ext uri=\"\(bookTableExt)\" xmlns:x15=\"\(x15)\"><x15:slicerCaches xmlns:x14=\"\(ns)\">")
        }
        if ext == "<extLst></extLst>" { ext = "" }
        return head + ext + tail
    }

    // MARK: extLst text

    /// The `<ext uri=…>` element's range in `text`.
    static func _extRange(_ text: String, uri: String) -> Range<String.Index>? {
        guard let u = text.findRange(of: "uri=\"\(uri)\""),
              let a = text.findRange(of: "<", backwards: true, in: text.startIndex ..< u.lowerBound),
              let b = text.findRange(of: "ext>", in: u.upperBound ..< text.endIndex) else { return nil }
        return a.lowerBound ..< b.upperBound
    }

    static func _extBody(_ text: String, uri: String) -> String? { _extRange(text, uri: uri).map { String(text[$0]) } }

    /// The r:id values an ext lists.
    static func _relIds(in text: String) -> [String] {
        var out: [String] = [], from = text.startIndex
        while let a = text.findRange(of: "r:id=\"", in: from ..< text.endIndex), let b = text.findRange(of: "\"", in: a.upperBound ..< text.endIndex) {
            out.append(String(text[a.upperBound ..< b.lowerBound])); from = b.upperBound
        }
        return out
    }

    /// `ext` without the `<tag r:id="id"/>` in the entry `uri`, and without the entry once it lists nothing.
    static func _removeRef(_ ext: String, uri: String, id: String, tag: String) -> String {
        guard let r = _extRange(ext, uri: uri) else { return ext }
        var body = String(ext[r])
        body = body.replacingAll("<\(tag) r:id=\"\(id)\"/>", with: "")
        var t = ext
        t.replaceSubrange(r, with: body.containsSubstring("<\(tag) ") ? body : "")
        return t
    }

    /// `ext` with `ref` added to the entry `uri` (made with `open` when missing, first or last in the list).
    static func _addRef(_ ext: String, uri: String, ref: String, close: String, open: String, first: Bool = false) -> String {
        var t = ext.isEmpty ? "<extLst></extLst>" : ext
        if let r = _extRange(t, uri: uri), let c = t.findRange(of: close, in: r) {
            t.insert(contentsOf: ref, at: c.lowerBound)
            return t
        }
        let entry = open + ref + close + "</ext>"
        if first, let a = t.findRange(of: "<extLst>") { t.insert(contentsOf: entry, at: a.upperBound) }
        else if let b = t.findRange(of: "</extLst>", backwards: true) { t.insert(contentsOf: entry, at: b.lowerBound) }
        return t
    }

    static func _setOn(_ el: String, _ name: String, _ value: String) -> String { TablesXML._setAttr(el, name, value) }

    static func _removeOn(_ el: String, _ name: String) -> String {
        guard let a = el.findRange(of: " \(name)=\""), let q = el.findRange(of: "\"", in: a.upperBound ..< el.endIndex) else { return el }
        var t = el; t.removeSubrange(a.lowerBound ..< q.upperBound); return t
    }
}
