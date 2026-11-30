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
    func testAnotherDocumentDropsEveryKeptStylingAtOnce() {
        var (l, doc) = layout("Quarterly totals")
        var second = RichParagraph(text: "By region")
        second.cell = CellRef(table: "t", row: 1, column: 0)
        doc.paragraphs[1] = second
        _ = l._span(for: doc.paragraphs[0], at: 0, doc, textWidth: 300)
        _ = l._span(for: doc.paragraphs[1], at: 1, doc, textWidth: 300)
        XCTAssertNotNil(l._spanCache[1])
        var typed = doc
        var x = RichParagraph(text: "Quarterly totalsx")
        x.cell = doc.paragraphs[0].cell
        typed.paragraphs[0] = x
        let again = l._span(for: typed.paragraphs[0], at: 0, typed, textWidth: 300)
        XCTAssertEqual(again.0.toPlainText(), "Quarterly totalsx")
        XCTAssertNil(l._spanCache[1], "a styling kept for the older document is dropped, not compared at each lookup")
        let kept = l._span(for: typed.paragraphs[1], at: 1, typed, textWidth: 300)
        XCTAssertTrue(kept.0 === l._span(for: typed.paragraphs[1], at: 1, typed, textWidth: 300).0, "the new document's stylings are kept")
    }

    func testAWidthIsReusedOnlyWhereEveryQuestionAnswersTheSame() {
        let log = _SpanWidthLog()
        let w = _SpanWidth(100_000, log)
        XCTAssertFalse(w < 50_000)
        XCTAssertTrue(w - 10 > 1)
        let set = w.derived { $0 < 50_000 ? 1 : 0 }
        XCTAssertEqual(set, 0)
        let entry = { (pinned: Bool) -> _SpanCacheEntry in
            if pinned { _ = w.pinned }
            return _SpanCacheEntry(p: RichParagraph(text: ""), lead: 0, adjust: [:], held: [],
                                   spread: [:], fitProbe: false, state: RichLayout(theme: RichTextTheme(fontFamily: "Arial"), paragraphCount: 1)._spanCacheState(0),
                                   width: 100_000, log: log, result: (TextSpan(text: ""), [], []), autoSpaces: [], yuEndKernAfter: nil)
        }
        let e = entry(false)
        XCTAssertTrue(e.holds(at: 60_000))
        XCTAssertFalse(e.holds(at: 3_000), "past a question's edge the styling is done again")
        XCTAssertFalse(e.holds(at: 5), "w - 10 > 1 answers otherwise")
        XCTAssertFalse(entry(true).holds(at: 60_000), "a width used as a number holds for itself only")
        XCTAssertTrue(e.holds(at: 100_000))
    }
}
