// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Word's Navigation pane (View > Navigation Pane, Ctrl+F; ⌘F on the Mac, as Word for Mac): a search box over
// three tabs, as Word has them.
// - Headings: the document's outline (outline levels 1–9), nested by level, the heading the caret is under
//   selected. Click one to go there; drag one to move it with everything under it; the arrow beside a heading
//   with headings under it folds them in the pane (the document is not folded). Right-click for Word's menu:
//   Promote, Demote, New Heading Before / After, New Subheading, Delete, Select Heading and Content, Expand /
//   Collapse All, Show Heading Levels.
// - Pages: a thumbnail of every page, the caret's page selected; click one to go to it.
// - Results: every search hit in its sentence, the hit in bold; click one to select it.
// While the box holds a query every hit is washed yellow in the document, the Headings tab marks the headings
// whose sections hold hits and the Pages tab shows only the pages that do, as in Word.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// What the pane keeps between builds (one per window): its tab, the search, the folded headings, the thumbnails.
final class NavigationModel {
    enum Tab: Int { case headings, pages, results }
    var tab = Tab.headings
    let query = TextEditingController()
    /// Bumped to remount the search box with autofocus (⌘F with the pane already open).
    var focusGeneration = 0
    /// Headings folded in the pane, by paragraph index.
    var collapsed: Set<Int> = []
    /// Show Heading Levels: headings deeper than this are left out.
    var shownLevels = 9
    let menu = FlyoutController()
    /// The thumbnails' layout: a laying out of the document as it prints, redone when the document has changed
    /// and the Pages tab is shown.
    var thumbs: (layout: RichLayout, document: RichDocument, revision: Int, controller: ObjectIdentifier)?

    /// The search text as a pattern (Word's search box matches plain text, any case); nil when empty.
    func pattern() -> TextPattern? {
        let q = query.text
        guard !q.isEmpty else { return nil }
        return try? TextPattern(q, FindOptions())
    }
}

final class NavigationPane: StatelessWidget {
    static let width = 252.0

    let session: OfficeSession
    let onClose: () -> Void

    init(session: OfficeSession, onClose: @escaping () -> Void) {
        self.session = session
        self.onClose = onClose
        super.init()
    }

    /// (paragraph index, outline level 0–3, text) for every Title and Heading 1–3 (the site's table of contents).
    static func outline(_ doc: RichDocument) -> [(index: Int, level: Int, text: String)] {
        var out: [(Int, Int, String)] = []
        for (i, p) in doc.paragraphs.enumerated() {
            let level: Int
            if p.style.named == "Title" { level = 0 }
            else if let h = p.style.heading, h <= 3 { level = h }
            else { continue }
            let text = p.text.trimmingWhitespace()
            out.append((i, level, text.isEmpty ? "(empty heading)" : text))
        }
        return out
    }

    /// The headings the Headings tab shows: those at or above Show Heading Levels and not inside a folded one.
    /// `hasChildren` is whether the next heading is deeper (it gets the fold arrow).
    static func visibleHeadings(_ all: [(index: Int, level: Int, text: String)], collapsed: Set<Int>, maxLevel: Int)
        -> [(index: Int, level: Int, text: String, hasChildren: Bool)] {
        var out: [(Int, Int, String, Bool)] = []
        var foldedAt: Int? = nil   // the level of the folded heading we are under
        for (k, h) in all.enumerated() {
            if let f = foldedAt { if h.level > f { continue } else { foldedAt = nil } }
            guard h.level <= maxLevel else { continue }
            let hasChildren = k + 1 < all.count && all[k + 1].level > h.level && all[k + 1].level <= maxLevel
            out.append((h.index, h.level, h.text, hasChildren))
            if hasChildren, collapsed.contains(h.index) { foldedAt = h.level }
        }
        return out
    }

    /// "…the words before **hit** and after…": the hit's sentence, trimmed to about 40 characters before it.
    static func snippet(_ text: String, _ lo: Int, _ hi: Int) -> (before: String, hit: String, after: String) {
        let u = Array(text.utf16)
        let a = max(0, min(lo, u.count)), b = max(a, min(hi, u.count))
        var start = max(0, a - 40)
        // Start on a word: past the first space when cut.
        if start > 0, let sp = u[start ..< a].firstIndex(of: 32) { start = sp + 1 }
        let end = min(u.count, b + 80)
        func s(_ r: Range<Int>) -> String { String(decoding: u[r], as: UTF16.self) }
        return ((start > 0 ? "…" : "") + s(start ..< a), s(a ..< b), s(b ..< end) + (end < u.count ? "…" : ""))
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let model = session.navigation
        let c = session.controller
        let pattern = model.pattern()
        let hits = c.highlightedHits
        let sel = c.selection
        let currentHit = hits.firstIndex { $0.start == sel.start && $0.end == sel.end }
        let secondary = fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary)

        let header = Padding(padding: EdgeInsets(left: 18, top: 14, right: 8, bottom: 8), child: Row(
            crossAxisAlignment: .center, children: [
                Expanded(child: Text("Navigation", style: fluent.typography.bodyStrong)),
                Chrome.icon(FluentSystemIcons.close, "Close", fluent, action: onClose),
            ]))

        let refresh: () -> Void = { [session] in session.onNavigationChanged?() }
        let search: (String) -> Void = { [session] _ in
            let m = session.navigation, ctl = session.controller
            ctl.highlightPattern = m.pattern()
            // The first hit at or after the caret is selected as the query is typed, as Word does.
            let all = ctl.highlightedHits
            if let first = all.first(where: { $0.start >= ctl.selection.start }) ?? all.first {
                ctl.moveTo(first.start, reveal: .visible)
                ctl.selection = first
            }
            session.onNavigationChanged?()
        }
        let step: (Bool) -> Void = { [session] back in
            let ctl = session.controller
            let all = ctl.highlightedHits
            guard !all.isEmpty else { return }
            let s = ctl.selection
            let next = back ? (all.last { $0.start < s.start } ?? all.last!) : (all.first { $0.start > s.start } ?? all.first!)
            ctl.moveTo(next.start, reveal: .visible)
            ctl.selection = next
            session.onNavigationChanged?()
        }
        let box = FluentTextBox(
            key: ValueKey("nav-search-\(model.focusGeneration)"),
            controller: model.query, placeholderText: "Search document",
            onChanged: search, onSubmitted: { _ in step(false) },
            suffix: model.query.text.isEmpty ? Icon(FluentSystemIcons.search, size: 14, color: fluent.resources.textFillColorSecondary)
                : Chrome.icon(FluentSystemIcons.chromeClose, "Clear search", fluent) { [session] in
                    session.navigation.query.text = ""
                    session.controller.highlightPattern = nil
                    session.onNavigationChanged?()
                },
            autofocus: model.focusGeneration > 0, tabGroup: "nav", tabOrder: 0)
        var top: [Widget] = [header, Padding(padding: EdgeInsets(left: 12, top: 0, right: 12, bottom: 6),
                                              child: SizedBox(width: nil, height: OfficeAppearance.rowHeight(30), child: box))]
        if pattern != nil {
            let status = hits.isEmpty ? "No results" : currentHit.map { "Result \($0 + 1) of \(hits.count)" } ?? "\(hits.count) result\(hits.count == 1 ? "" : "s")"
            top.append(Padding(padding: EdgeInsets(left: 16, top: 0, right: 8, bottom: 4), child: Row(crossAxisAlignment: .center, children: [
                Expanded(child: Text(status, style: secondary)),
                Chrome.icon(FluentSystemIcons.chevronUp, "Previous result", fluent, enabled: !hits.isEmpty) { step(true) },
                Chrome.icon(FluentSystemIcons.chevronDown, "Next result", fluent, enabled: !hits.isEmpty) { step(false) },
            ])))
        }
        top.append(Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 6), child: Row(children: [
            Chrome.textToggle("Headings", model.tab == .headings, fluent) { model.tab = .headings; refresh() },
            Chrome.textToggle("Pages", model.tab == .pages, fluent) { model.tab = .pages; refresh() },
            Chrome.textToggle("Results", model.tab == .results, fluent) { model.tab = .results; refresh() },
        ])))

        let body: Widget
        switch model.tab {
        case .headings: body = _headings(context, fluent, hits: pattern == nil ? nil : hits)
        case .pages: body = _pages(fluent, hits: pattern == nil ? nil : hits)
        case .results: body = _results(fluent, hits: hits, current: currentHit, searching: pattern != nil)
        }

        return SizedBox(width: Self.width, height: nil, child: DecoratedBox(
            decoration: BoxDecoration(
                color: OfficeAppearance.surface(fluent),
                border: Border(right: BorderSide(color: OfficeAppearance.border(fluent), width: 1))),
            child: Column(crossAxisAlignment: .stretch, children: top + [Expanded(child: body)])))
    }

    private func _hint(_ fluent: FluentThemeData, _ text: String) -> Widget {
        Padding(padding: EdgeInsets(left: 16, top: 8, right: 12, bottom: 8), child: Text(text,
            style: fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary)))
    }

    // MARK: Headings

    private func _headings(_ context: any BuildContext, _ fluent: FluentThemeData, hits: [RichSelection]?) -> Widget {
        let c = session.controller, model = session.navigation
        let all = c.outlineHeadings(keeping: c.caret.paragraph)
        guard !all.isEmpty else {
            return _hint(fluent, "Create an interactive outline of your document.\n\nIt's a great way to keep track of where you are or quickly move your content around.\n\nTo get started, go to the Home tab and apply Heading styles to the headings in your document.")
        }
        let items = Self.visibleHeadings(all, collapsed: model.collapsed, maxLevel: model.shownLevels)
        let caret = c.caret.paragraph
        let current = items.lastIndex { $0.index <= caret }
        // A heading holds a hit when one falls in its own text or the body under it (up to the next heading).
        var marked = Set<Int>()
        if let hits, !hits.isEmpty {
            for (k, h) in all.enumerated() {
                let end = k + 1 < all.count ? all[k + 1].index : c.document.paragraphs.count
                if hits.contains(where: { $0.start.paragraph >= h.index && $0.start.paragraph < end }) { marked.insert(h.index) }
            }
        }
        let wash = Color(0x80FFE45C)
        let session = self.session
        let count = c.document.paragraphs.count
        // Keyed by what the rows show: a lazy list's children do not rebuild on an ancestor rebuild.
        let key = "\(items.map { "\($0.index).\($0.level).\($0.text.hashValue)" }.joined(separator: ","))|\(current ?? -1)|\(marked.sorted())|\(model.collapsed.sorted())"
        return ListView(key: ValueKey(key), itemCount: items.count + 1) { context, i in
            // The last row: a drop target below every heading (the end of the document).
            guard i < items.count else {
                return DragTarget<Int>(builder: { _, over, _ in
                    Column(crossAxisAlignment: .stretch, children: [
                        Self._dropLine(fluent, on: !over.isEmpty), SizedBox(width: nil, height: 40, child: nil)])
                }, onWillAccept: { from in from.map { session.controller.canMoveHeadingSection($0, before: count) } ?? false },
                   onAccept: { from in session.controller.moveHeadingSection(from, before: count); session.onNavigationChanged?(); session.onFocusDocument?() })
            }
            let item = items[i]
            let fold: Widget = item.hasChildren
                ? FlatButton(child: Icon(model.collapsed.contains(item.index) ? FluentSystemIcons.chevronRight : FluentSystemIcons.chevronDown,
                                         size: 10, color: fluent.resources.textFillColorSecondary),
                             tip: model.collapsed.contains(item.index) ? "Expand" : "Collapse", width: 18, height: 18, action: {
                                 if model.collapsed.contains(item.index) { model.collapsed.remove(item.index) } else { model.collapsed.insert(item.index) }
                                 session.onNavigationChanged?()
                             })
                : SizedBox(width: 18, height: 18, child: nil)
            let label = Text(item.text.isEmpty ? " " : item.text,
                             style: i == current ? fluent.typography.bodyStrong : fluent.typography.body, softWrap: false)
            let tile = FlyoutListTile(
                onPressed: {
                    session.controller.moveTo(RichPosition(paragraph: item.index, offset: 0), reveal: .top)
                    session.onStatus?("Heading \(i + 1) of \(items.count)")
                    session.onNavigationChanged?()
                    session.onFocusDocument?()
                },
                text: marked.contains(item.index) ? DecoratedBox(decoration: BoxDecoration(color: wash), child: label) : label,
                margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 1),
                selected: i == current)
            let row = Row(crossAxisAlignment: .center, children: [
                SizedBox(width: Double(item.level - 1) * 12, height: 0, child: nil), fold, Expanded(child: tile)])
            let draggable = Draggable<Int>(
                data: item.index,
                child: Listener(onPointerDown: { e in
                    guard e.buttons & kSecondaryMouseButton != 0 else { return }
                    self._menu(context, at: e.position, heading: item.index, all: all)
                }, behavior: .translucent, child: row),
                feedback: DecoratedBox(
                    decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                              border: Border.all(color: fluent.accentColor.defaultBrushFor(fluent.brightness), width: 1)),
                    child: Padding(padding: EdgeInsets(left: 8, top: 4, right: 8, bottom: 4),
                                   child: Text(item.text, style: fluent.typography.body, softWrap: false))))
            return DragTarget<Int>(builder: { _, over, _ in
                Column(crossAxisAlignment: .stretch, children: [Self._dropLine(fluent, on: !over.isEmpty),
                    Padding(padding: EdgeInsets(left: 6, top: 0, right: 8, bottom: 0), child: draggable)])
            }, onWillAccept: { from in from.map { session.controller.canMoveHeadingSection($0, before: item.index) } ?? false },
               onAccept: { from in session.controller.moveHeadingSection(from, before: item.index); session.onNavigationChanged?(); session.onFocusDocument?() })
        }
    }

    /// The line a dragged heading lands on.
    private static func _dropLine(_ fluent: FluentThemeData, on: Bool) -> Widget {
        SizedBox(width: nil, height: 2, child: on ? ColoredBox(color: fluent.accentColor.defaultBrushFor(fluent.brightness)) : nil)
    }

    /// Word's right-click menu on a heading.
    private func _menu(_ context: any BuildContext, at point: Offset, heading index: Int, all: [(index: Int, level: Int, text: String)]) {
        let session = self.session, c = session.controller, model = session.navigation
        let menu = ContextMenuBuilder()
        let done: () -> Void = { session.onNavigationChanged?(); session.onFocusDocument?() }
        let level = all.first { $0.index == index }?.level ?? 1
        menu.item("Promote", enabled: level > 1) { c.shiftHeadingLevel(index, by: -1); done() }
        menu.item("Demote", enabled: level < 9) { c.shiftHeadingLevel(index, by: 1); done() }
        menu.separator()
        menu.item("New Heading Before") { c.insertHeading(.before, relativeTo: index); done() }
        menu.item("New Heading After") { c.insertHeading(.after, relativeTo: index); done() }
        menu.item("New Subheading") { c.insertHeading(.subheading, relativeTo: index); done() }
        menu.item("Delete") { c.deleteHeadingSection(index); done() }
        menu.separator()
        menu.item("Select Heading and Content") { c.selectHeadingSection(index); done() }
        menu.separator()
        menu.item("Expand All") { model.collapsed = []; done() }
        menu.item("Collapse All") {
            var parents = Set<Int>()
            for (k, h) in all.enumerated() where k + 1 < all.count && all[k + 1].level > h.level { parents.insert(h.index) }
            model.collapsed = parents
            done()
        }
        menu.separator()
        for n in 1 ... 9 {
            menu.item("Show Heading Levels: \(n == 9 ? "All" : "Heading \(n)")\(model.shownLevels == n ? " ✓" : "")") {
                model.shownLevels = n; done()
            }
        }
        menu.show(model.menu, in: context, at: point)
    }

    // MARK: Pages

    /// The document laid out as it prints, reused until it changes.
    private func _thumbLayout() -> (layout: RichLayout, document: RichDocument) {
        let model = session.navigation, c = session.controller
        if let t = model.thumbs, t.revision == c.revision, t.controller == ObjectIdentifier(c) { return (t.layout, t.document) }
        let doc = c.document, setup = session.pageSetup, theme = session.theme
        let layout = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        layout.pageSetup = setup
        layout.width = setup.columnWidth * theme.pixelsPerPoint
        BigStack.run { layout.ensureLaidOut(doc) }
        model.thumbs = (layout, doc, c.revision, ObjectIdentifier(c))
        return (layout, doc)
    }

    private func _pages(_ fluent: FluentThemeData, hits: [RichSelection]?) -> Widget {
        let (layout, doc) = _thumbLayout()
        var pages = Array(0 ..< layout.pageCount)
        if let hits {
            let withHits = Set(hits.map { layout.page(atCanvasY: layout.canvasCaretRect($0.start, doc).top) })
            pages = pages.filter(withHits.contains)
            if pages.isEmpty { return _hint(fluent, "No results") }
        }
        let current = session.pageInfo.page - 1
        let session = self.session
        let columns = 2, cellWidth = (Self.width - 24) / Double(columns)
        let rows = (pages.count + columns - 1) / columns
        let accent = fluent.accentColor.defaultBrushFor(fluent.brightness)
        return ListView(key: ValueKey("pages-\(session.controller.revision)-\(pages.count)-\(current)"), itemCount: rows) { _, r in
            var cells: [Widget] = []
            for k in 0 ..< columns {
                let n = r * columns + k
                guard n < pages.count else { cells.append(SizedBox(width: cellWidth, height: 0, child: nil)); continue }
                let p = pages[n]
                let rect = layout.pageRect(p)
                let thumbWidth = cellWidth - 20
                let thumbHeight = rect.width > 0 ? thumbWidth * rect.height / rect.width : thumbWidth * 1.3
                let thumb = CustomPaint(painter: _PageThumbPainter(layout: layout, document: doc, page: p),
                                        child: SizedBox(width: thumbWidth, height: thumbHeight, child: nil))
                cells.append(SizedBox(width: cellWidth, height: nil, child: FlatButton(
                    child: Padding(padding: EdgeInsets(left: 4, top: 6, right: 4, bottom: 4), child: Column(crossAxisAlignment: .center, children: [
                        DecoratedBox(decoration: BoxDecoration(border: Border.all(color: p == current ? accent : OfficeAppearance.border(fluent),
                                                                                  width: p == current ? 2 : 1)), child: thumb),
                        SizedBox(width: 0, height: 3, child: nil),
                        Text("\(p + 1)", style: fluent.typography.caption),
                    ])),
                    tip: "Page \(p + 1)", checked: p == current, width: cellWidth, height: thumbHeight + 30, action: {
                        // The page's first text: the position under its top-left margin corner.
                        let at = layout.canvasPosition(at: Offset(rect.left + rect.width / 2, rect.top + 1), doc)
                        session.controller.moveTo(session.controller.document.clamped(at), reveal: .top)
                        session.onStatus?("Page \(p + 1)")
                        session.onNavigationChanged?()
                        session.onFocusDocument?()
                    })))
            }
            return Padding(padding: EdgeInsets(left: 12, top: 0, right: 12, bottom: 0), child: Row(children: cells))
        }
    }

    // MARK: Results

    private func _results(_ fluent: FluentThemeData, hits: [RichSelection], current: Int?, searching: Bool) -> Widget {
        guard searching else { return _hint(fluent, "Search for text in your document.") }
        guard !hits.isEmpty else { return _hint(fluent, "No results") }
        let c = session.controller, session = self.session
        let doc = c.document
        let body = fluent.typography.body
        let bold = fluent.typography.bodyStrong
        return ListView(key: ValueKey("results-\(c.revision)-\(hits.count)-\(current ?? -1)"), itemCount: hits.count) { _, i in
            let h = hits[i]
            let p = doc.paragraphs[h.start.paragraph]
            let hi = h.end.paragraph == h.start.paragraph ? h.end.offset : p.length
            let s = Self.snippet(p.text, h.start.offset, hi)
            let rich = Text(rich: TextSpan(children: [
                TextSpan(text: s.before, style: body), TextSpan(text: s.hit, style: bold), TextSpan(text: s.after, style: body)]),
                overflow: .ellipsis, maxLines: 3)
            return Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 0), child: FlyoutListTile(
                onPressed: {
                    session.controller.moveTo(h.start, reveal: .visible)
                    session.controller.selection = h
                    session.onNavigationChanged?()
                    session.onFocusDocument?()
                },
                text: rich, margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 2), selected: i == current))
        }
    }
}

/// One page, drawn small: the thumbnail layout painted into the cell, scaled to its width.
private final class _PageThumbPainter: CustomPainter {
    let layout: RichLayout
    let document: RichDocument
    let page: Int

    init(layout: RichLayout, document: RichDocument, page: Int) {
        self.layout = layout
        self.document = document
        self.page = page
        super.init()
    }

    override func paint(_ canvas: any Canvas, _ size: Size) {
        guard page < layout.pageCount else { return }
        let rect = layout.pageRect(page)
        guard rect.width > 0 else { return }
        let s = size.width / rect.width
        canvas.save()
        canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height))
        canvas.scale(s, s)
        canvas.translate(-rect.left, -rect.top)
        let layout = self.layout, document = self.document
        BigStack.runIfSmall {
            layout.paint(canvas, visible: rect, document: document, selection: nil, caret: nil, pageBackground: { _, r in
                let paper = Paint()
                paper.color = Color(0xFFFFFFFF)
                paper.style = .fill
                canvas.drawRect(r, paper)
            })
        }
        canvas.restore()
    }

    override func shouldRepaint(_ oldDelegate: CustomPainter) -> Bool {
        guard let old = oldDelegate as? _PageThumbPainter else { return true }
        return old.layout !== layout || old.page != page
    }
}
