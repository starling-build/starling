// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
@testable import OfficeText
@testable import OfficeApp

/// A table cell's paragraph is styled at 100,000 px for the column's narrowest width, then at the cell's width for
/// its lines (W-PERF-12). The second styling is the first one's spans whenever nothing the styling asked of the width
/// answers differently, and a fresh styling when the paragraph changed or the width answers otherwise.
final class SpanCacheTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    private func layout(_ text: String) -> (RichLayout, RichDocument) {
        var p = RichParagraph(text: text)
        p.cell = CellRef(table: "t", row: 0, column: 0)
        var doc = RichDocument(paragraphs: [p, RichParagraph(text: "")])
        doc.tableStyles = ["t": TableStyle()]
        doc.tableColumns = ["t": [200]]
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        theme.wordRules = true
        let l = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        l.width = 450 * theme.pixelsPerPoint
        return (l, doc)
    }

    func testACellStyledForItsNarrowestIsNotStyledAgainAtItsOwnWidth() {
        let (l, doc) = layout("Quarterly totals by region, 2024")
        let p = doc.paragraphs[0]
        let probe = l._span(for: p, at: 0, doc, textWidth: 100_000)
        let cell = l._span(for: p, at: 0, doc, textWidth: 300)
        XCTAssertTrue(cell.0 === probe.0, "the cell width answers the styling's questions as the probe did: the same spans")
        let (fresh, _) = layout("Quarterly totals by region, 2024")
        XCTAssertTrue(RichLayout._sameSpan(cell.0, fresh._span(for: p, at: 0, doc, textWidth: 300).0), "and they are what a fresh styling gives")
    }

    func testAChangedParagraphIsStyledAfresh() {
        let (l, doc) = layout("Quarterly totals")
        let first = l._span(for: doc.paragraphs[0], at: 0, doc, textWidth: 300)
        var changed = doc
        var revised = RichParagraph(text: "Quarterly totals, revised")
        revised.cell = doc.paragraphs[0].cell
        changed.paragraphs[0] = revised
        let second = l._span(for: changed.paragraphs[0], at: 0, changed, textWidth: 300)
        XCTAssertFalse(second.0 === first.0)
        XCTAssertEqual(second.0.toPlainText(), "Quarterly totals, revised")
    }

    /// Typing gives the layout a new document at every keystroke. Each kept styling used to hold its own document and
    /// compare it whole at every lookup, so a keystroke in a long table walked the document once per paragraph (85% of a
    /// keystroke in zh-d5cc99a6, W-PERF-13). The cache now holds ONE document and drops every kept styling the first
    /// time it is asked about another one.
    /// The kept stylings trust the change log (every edit reaches the layout through `apply`) rather than comparing the
    /// whole document at each lookup; a document of another length with nothing reported still drops them all.
    func testADocumentOfAnotherLengthDropsEveryKeptStylingAtOnce() {
        var (l, doc) = layout("Quarterly totals")
        var second = RichParagraph(text: "By region")
        second.cell = CellRef(table: "t", row: 1, column: 0)
        doc.paragraphs[1] = second
        _ = l._span(for: doc.paragraphs[0], at: 0, doc, textWidth: 300)
        _ = l._span(for: doc.paragraphs[1], at: 1, doc, textWidth: 300)
        XCTAssertNotNil(l._spanCache[1])
        var longer = doc
        longer.paragraphs.append(RichParagraph(text: ""))
        _ = l._span(for: longer.paragraphs[2], at: 2, longer, textWidth: 300)
        XCTAssertNil(l._spanCache[1], "a styling kept for the older document is dropped")
        let kept = l._span(for: longer.paragraphs[1], at: 1, longer, textWidth: 300)
        XCTAssertTrue(kept.0 === l._span(for: longer.paragraphs[1], at: 1, longer, textWidth: 300).0, "the new document's stylings are kept")
    }

    /// The layout kept the whole document it styled in (the span cache's document, its width checks, the table scan), so it
    /// shared the controller's paragraph list and every keystroke copied all of it: 14% of a key in bug65649's 14,000
    /// paragraphs (W-PERF-19). After a layout and a keystroke the list is the editor's alone.
    func testALaidOutDocumentsParagraphsAreNotKeptByTheLayout() {
        var (l, doc) = layout("Quarterly totals")
        doc.paragraphs[1] = RichParagraph(text: "A body line after the table")
        l.apply([.all], paragraphCount: 2)
        l.ensureLaidOut(doc)
        doc.paragraphs[1].text += "x"
        doc.paragraphs[1].runs = [Run(length: doc.paragraphs[1].text.utf16.count)]
        l.apply([.changed(1)], paragraphCount: 2)
        l.ensureLaidOut(doc)
        let before = doc.paragraphs.withUnsafeBufferPointer { $0.baseAddress }
        doc.paragraphs[1].text += "y"
        XCTAssertEqual(before, doc.paragraphs.withUnsafeBufferPointer { $0.baseAddress }, "an edit changes the paragraphs in place, not a copy")
    }

    /// Four table rows, each styled once in `doc`; then the first row's text becomes `typed` in a new document.
    private func typedTable(_ typed: String, changes: (Int) -> [RichChange]) -> (RichLayout, RichDocument, [TextSpan]) {
        var (l, doc) = layout("Quarterly totals")
        doc.paragraphs = (0 ..< 4).map { r in
            var q = RichParagraph(text: ["Quarterly totals", "North", "South", "East"][r])
            q.cell = CellRef(table: "t", row: r, column: 0)
            return q
        }
        l.apply([.all], paragraphCount: 4)
        let before = (0 ..< 4).map { l._span(for: doc.paragraphs[$0], at: $0, doc, textWidth: 300).0 }
        var next = doc
        next.paragraphs[0].text = typed
        next.paragraphs[0].runs = [Run(length: typed.utf16.count)]
        l.apply(changes(0), paragraphCount: 4)
        XCTAssertEqual(l._span(for: next.paragraphs[0], at: 0, next, textWidth: 300).0.toPlainText(), typed)
        return (l, next, before)
    }

    /// A keystroke is reported as `.changed(i)`, and the layout keeps every other paragraph's painter on that word; the
    /// stylings were all dropped instead, so a keystroke in a long table styled every cell again (W-PERF-14: ~1,250 fresh
    /// stylings a key in zh-d5cc99a6). Now the others are kept; the edited paragraph and its neighbours are styled afresh.
    func testAKeystrokeKeepsTheOtherParagraphsStylings() {
        let (l, next, before) = typedTable("Quarterly totalsx") { [.changed($0)] }
        XCTAssertNil(l._spanCache[1], "a neighbour of the edited paragraph is styled afresh")
        XCTAssertTrue(l._span(for: next.paragraphs[2], at: 2, next, textWidth: 300).0 === before[2], "a paragraph two away keeps its styling")
        XCTAssertTrue(l._span(for: next.paragraphs[3], at: 3, next, textWidth: 300).0 === before[3])
    }

    /// Typing an Indic letter can change how other paragraphs are styled (a document-wide Devanagari check): all dropped.
    func testAnIndicKeystrokeDropsEveryStyling() {
        let (l, _, _) = typedTable("Quarterly totals\u{915}") { [.changed($0)] }
        XCTAssertNil(l._spanCache[3])
    }

    /// A change the log cannot place (lists) still drops every styling.
    func testAListChangeDropsEveryStyling() {
        let (l, _, _) = typedTable("Quarterly totalsx") { [.changed($0), .lists] }
        XCTAssertNil(l._spanCache[3])
    }

    /// East Asian line fitting styles a paragraph as a probe between the line layout's own stylings of it; one kept styling
    /// a paragraph made each evict the other (zh-12f87285: 10,000 of 45,000 stylings over 40 keys). Both are kept now.
    func testAProbeBetweenTwoStylingsDoesNotEvictTheFirst() {
        let (l, doc) = layout("Quarterly totals by region")
        let p = doc.paragraphs[0]
        let plain = l._span(for: p, at: 0, doc, textWidth: 300).0
        let probe = l._span(for: p, at: 0, doc, textWidth: 300, fitProbe: true).0
        let tabbed = l._span(for: p, at: 0, doc, textWidth: 300, adjust: [3: 1.5]).0
        XCTAssertTrue(l._span(for: p, at: 0, doc, textWidth: 300).0 === plain)
        XCTAssertTrue(l._span(for: p, at: 0, doc, textWidth: 300, fitProbe: true).0 === probe)
        XCTAssertTrue(l._span(for: p, at: 0, doc, textWidth: 300, adjust: [3: 1.5]).0 === tabbed)
    }

    /// A percentage-wide table's autofit asks each cell's narrowest under the content-fit parting at every layout, and
    /// typing lays out at every key: it was measured afresh each time (12% of the corpus's typing, W-PERF-15). It is kept
    /// now, like the plain narrowest, until the cell's paragraph changes.
    func testAContentFitNarrowestIsKeptUntilItsParagraphChanges() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        var (l, doc) = layout("Quarterly totals by region")
        var ts = TableStyle()
        ts.widthPercent = 100
        doc.tableStyles["t"] = ts
        l.apply([.all], paragraphCount: doc.paragraphs.count)
        let m = l._minContent(0, doc.paragraphs[0], doc, contentFit: true)
        XCTAssertEqual(l._cellFitMins[0], m, "kept")
        XCTAssertEqual(l._minContent(0, doc.paragraphs[0], doc, contentFit: true), m)
        l.apply([.changed(0)], paragraphCount: doc.paragraphs.count)
        XCTAssertNil(l._cellFitMins[0], "the paragraph changed: measured again")
    }

    /// A merged cell's continuation paragraphs were measured afresh at every layout, and typing lays out at every key (2% of
    /// the corpus's typing, W-PERF-16). A measure is kept across a keystroke elsewhere, and dropped with the span cache.
    func testAContinuationHeightIsKeptAcrossAKeystroke() {
        let (l, next, _) = typedTable("Quarterly totalsx") { [.changed($0)] }
        let cont = RichParagraph(text: "continued")
        let h = l._detachedHeight(cont, next)
        XCTAssertEqual(l._detachedMemo.count, 1)
        for k in Array(l._detachedMemo.keys) { l._detachedMemo[k] = 999 }
        var typed = next
        typed.paragraphs[0].text = "Quarterly totalsxy"
        typed.paragraphs[0].runs = [Run(length: 18)]
        l.apply([.changed(0)], paragraphCount: 4)
        XCTAssertEqual(l._detachedHeight(cont, typed), 999, "kept across a keystroke in another paragraph")
        var listed = typed
        listed.paragraphs[0].text = "Quarterly totalsxyz"
        listed.paragraphs[0].runs = [Run(length: 19)]
        l.apply([.changed(0), .lists], paragraphCount: 4)
        XCTAssertEqual(l._detachedHeight(cont, listed), h, "a change the log cannot place: measured again")
        for k in Array(l._detachedMemo.keys) { l._detachedMemo[k] = 999 }
        l.apply([.all], paragraphCount: 4)
        XCTAssertEqual(l._detachedHeight(cont, listed), h, "a full relayout: measured again")
    }

    /// Typing in a table re-ran the table update's scan of every paragraph at every key, reading each cell's border XML
    /// (25% of the table update while typing over the corpus, W-PERF-17). A keystroke that leaves every cell where it was
    /// keeps the scan; a cell that moved, a change the log cannot place, or a full relayout scans again.
    func testATableScanIsKeptAcrossAKeystrokeThatMovesNoCell() {
        let (l, next, _) = typedTable("Quarterly totalsx") { [.changed($0)] }
        l._updateTables(next)
        XCTAssertEqual(l._tableRows["t"], 3)
        l._tableRows["t"] = 99
        var typed = next
        typed.paragraphs[0].text = "Quarterly totalsxy"
        typed.paragraphs[0].runs = [Run(length: 18)]
        l.apply([.changed(0)], paragraphCount: 4)
        l._updateTables(typed)
        XCTAssertEqual(l._tableRows["t"], 99, "kept across a keystroke that moves no cell")
        var merged = typed
        merged.paragraphs[0].cell?.rowSpan = 6
        l.apply([.changed(0)], paragraphCount: 4)
        l._updateTables(merged)
        XCTAssertEqual(l._tableRows["t"], 5, "the edited paragraph's cell changed: scanned again")
        XCTAssertEqual(l._tableMerged["t"], [0])
        l._tableRows["t"] = 99
        l.apply([.changed(0), .lists], paragraphCount: 4)
        l._updateTables(merged)
        XCTAssertEqual(l._tableRows["t"], 5, "a change the log cannot place: scanned again")
        l._tableRows["t"] = 99
        l.apply([.all], paragraphCount: 4)
        l._updateTables(merged)
        XCTAssertEqual(l._tableRows["t"], 5, "a full relayout: scanned again")
    }

    /// When autofit widened one column at a keystroke, every cell of the table was laid out again, though the columns
    /// beside it kept their widths and only moved (W-PERF-18: 970 cell layouts a key in zh-12f87285). A cell whose column
    /// keeps its width keeps its lines and moves its text's left by the same sum; a cell whose width changed is laid out.
    func testACellWhoseColumnMovesButKeepsItsWidthKeepsItsLines() {
        var (l, doc) = layout("Quarterly totals")
        doc.paragraphs = (0 ..< 4).map { k in
            var q = RichParagraph(text: ["Region of the far north and the coast", "Total", "North", "1,200"][k])
            q.cell = CellRef(table: "t", row: k / 2, column: k % 2)
            return q
        } + [RichParagraph(text: "")]
        doc.tableColumns = ["t": [100, 200]]
        l.apply([.all], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        XCTAssertNotNil(l._painters[1])
        let left = l._textLeft[1], colLeft = l._cells[1]!.colLeft, was = l._columnWidths["t"]!
        var wider = doc
        wider.tableColumns = ["t": [120, 200]]
        l._updateTables(wider)
        let now = l._columnWidths["t"]!
        XCTAssertNotEqual(now[0], was[0]); XCTAssertEqual(now[1], was[1])
        XCTAssertNil(l._painters[0], "the widened column's cell of two lines is laid out again")
        XCTAssertNotNil(l._painters[1], "the moved column keeps its lines")
        XCTAssertNotNil(l._painters[3])
        XCTAssertEqual(l._cells[1]!.colLeft - colLeft, now[0] - was[0], accuracy: 1e-9)
        XCTAssertEqual(l._textLeft[1] - left, l._cells[1]!.colLeft - colLeft, accuracy: 1e-9)
    }

    /// When autofit widened a column at a keystroke, each of its cells was laid out again, though a one-line cell set
    /// from the left breaks nowhere new in a wider box (W-PERF-19: zh-12f87285, 776 cells a key, most empty or one
    /// line). Such a cell keeps its lines, its painter laid out in the new box; a cell of two lines is laid out again.
    func testAOneLineCellKeepsItsLinesWhenItsColumnWidens() {
        var (l, doc) = layout("Quarterly totals")
        doc.paragraphs = (0 ..< 4).map { k in
            var q = RichParagraph(text: ["Region", "", "North and the coast and the islands of the far north", "1,200"][k])
            q.cell = CellRef(table: "t", row: k / 2, column: k % 2)
            return q
        } + [RichParagraph(text: "")]
        doc.tableColumns = ["t": [100, 80]]
        l.apply([.all], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        XCTAssertGreaterThan(l._painters[2]!.computeLineMetrics().count, 1)
        let one = l._painters[0]!, empty = l._painters[1]!
        let lines = one.computeLineMetrics().map { [$0.left, $0.width, $0.baseline, $0.height] }
        var wider = doc
        wider.tableColumns = ["t": [130, 110]]
        l._updateTables(wider)
        XCTAssertTrue(l._painters[0] === one, "the one-line cell keeps its painter")
        XCTAssertTrue(l._painters[1] === empty, "the empty cell keeps its painter")
        XCTAssertNil(l._painters[2], "a cell of many lines is laid out again")
        XCTAssertEqual(one.computeLineMetrics().map { [$0.left, $0.width, $0.baseline, $0.height] }, lines)
        let kept = (0 ..< 2).map { (l._textLeft[$0], l._textWidth[$0], l._painters[$0]!.width, l._cells[$0]!.colWidth) }
        // A fresh layout at the new widths sets the same edges, widths and boxes.
        let (f, _) = layout("Quarterly totals")
        f.apply([.all], paragraphCount: wider.paragraphs.count)
        f.ensureLaidOut(wider)
        for k in 0 ..< 2 {
            XCTAssertEqual(kept[k].0, f._textLeft[k]); XCTAssertEqual(kept[k].1, f._textWidth[k])
            XCTAssertEqual(kept[k].2, f._painters[k]!.width); XCTAssertEqual(kept[k].3, f._cells[k]!.colWidth)
        }
    }

    func testAWidthIsReusedOnlyWhereEveryQuestionAnswersTheSame() {
        let log = _SpanWidthLog()
        let w = _SpanWidth(100_000, log)
        XCTAssertFalse(w < 50_000)
        XCTAssertTrue(w - 10 > 1)
        let doc = RichDocument(paragraphs: [])
        let set = w.derived(doc) { w, _ in w < 50_000 ? 1 : 0 }
        XCTAssertEqual(set, 0)
        let entry = { (pinned: Bool) -> _SpanCacheEntry in
            if pinned { _ = w.pinned }
            return _SpanCacheEntry(p: RichParagraph(text: ""), lead: 0, adjust: [:], held: [],
                                   spread: [:], fitProbe: false, state: RichLayout(theme: RichTextTheme(fontFamily: "Arial"), paragraphCount: 1)._spanCacheState(0),
                                   width: 100_000, log: log, result: (TextSpan(text: ""), [], []), autoSpaces: [], yuEndKernAfter: nil)
        }
        let e = entry(false)
        XCTAssertTrue(e.holds(at: 60_000, in: doc))
        XCTAssertFalse(e.holds(at: 3_000, in: doc), "past a question's edge the styling is done again")
        XCTAssertFalse(e.holds(at: 5, in: doc), "w - 10 > 1 answers otherwise")
        XCTAssertFalse(entry(true).holds(at: 60_000, in: doc), "a width used as a number holds for itself only")
        XCTAssertTrue(e.holds(at: 100_000, in: doc))
    }
}
