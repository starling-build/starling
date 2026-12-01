// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// W-PERF-20: a key that moves an autofit table's columns sets again only the cells up to two pages past the screen;
/// the rest keep their old lines until they settle between frames. Settled, the layout is the one a single pass makes,
/// and nothing on screen (nor the page count the status bar shows) is ever an interim one.
final class DeferredCellsTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    private static let filler = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do"

    /// A table of `rows` rows whose columns fit their content (Word's auto table), a short label and a long text a row,
    /// with a paragraph after it.
    private func document(rows: Int = 300) -> RichDocument {
        var paragraphs: [RichParagraph] = []
        for r in 0 ..< rows {
            var a = RichParagraph(text: "Item \(r)")
            a.cell = CellRef(table: "t", row: r, column: 0)
            var b = RichParagraph(text: "\(r) " + Self.filler)
            b.cell = CellRef(table: "t", row: r, column: 1)
            paragraphs += [a, b]
        }
        paragraphs.append(RichParagraph(text: "After"))
        var doc = RichDocument(paragraphs: paragraphs)
        var style = TableStyle()
        style.contentFit = true
        style.autoCellWidths = true
        doc.tableStyles = ["t": style]
        doc.tableColumns = ["t": [100, 368]]
        doc.compatibilityMode = 15
        return doc
    }

    private func theme() -> RichTextTheme {
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        theme.wordRules = true
        return theme
    }

    private func layout(_ doc: RichDocument) -> RichLayout {
        let theme = theme()
        let l = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        l.pageSetup = PageSetup.letter
        l.width = PageSetup.letter.contentWidth * theme.pixelsPerPoint
        l.ensureLaidOut(doc)
        return l
    }

    /// One key as the editor makes it: the change, the screen's last page, a pass.
    private func key(_ c: RichDocumentController, _ l: RichLayout, screen: Int?, _ edit: () -> Void) {
        edit()
        l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
        l.deferPastPage = screen
        l.ensureLaidOut(c.document)
    }

    private func assertSameAsFresh(_ l: RichLayout, _ doc: RichDocument, _ what: String, line: UInt = #line) {
        let fresh = RichLayout(theme: l.theme, paragraphCount: doc.paragraphs.count)
        fresh.pageSetup = l.pageSetup
        fresh.width = l.width
        fresh.ensureLaidOut(doc)
        XCTAssertEqual(l.pageCount, fresh.pageCount, what, line: line)
        XCTAssertTrue(l.pieces == fresh.pieces, what, line: line)
    }

    /// A long word in the first row's label widens its column, so every row's text wraps again: the rows past the
    /// screen are left, the pages before them are final, and settling gives the layout a single pass makes.
    func testTheCellsPastTheScreenSettleToTheLayoutOfOnePass() throws {
        let c = RichDocumentController(document: document())
        let l = layout(c.document)
        let before = l.pageCount
        XCTAssertGreaterThan(before, 8)
        c.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false)
        key(c, l, screen: 1) { c.insertText("Supercalifragilisticexpialidocious") }
        XCTAssertTrue(l.isDeferred, "the columns moved: the cells two pages past the screen are left")
        XCTAssertGreaterThanOrEqual(l.deferGuardPage, 3)
        let fresh = layout(c.document)
        for p in 0 ..< l.deferGuardPage {
            XCTAssertTrue(l.pieces[p] == fresh.pieces[p], "page \(p), before the cells left, is final")
        }
        XCTAssertEqual(l.settledPageCount, before, "the status bar shows the last settled count, not an interim one")
        while !l.settleStep(c.document, until: 0) {}
        XCTAssertFalse(l.isDeferred)
        XCTAssertEqual(l.settledPageCount, l.pageCount, "and the settled one as soon as the cells settle")
        XCTAssertNotEqual(l.pageCount, before, "the key changed the page count (else the lines above prove nothing)")
        assertSameAsFresh(l, c.document, "settled")
    }

    /// A second key while cells are still settling, and Enter in a cell (paragraphs inserted) while some are left.
    func testKeysWhileSettlingStillSettleToTheLayoutOfOnePass() throws {
        let c = RichDocumentController(document: document())
        let l = layout(c.document)
        c.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false)
        key(c, l, screen: 1) { c.insertText("Supercalifragilistic") }
        XCTAssertTrue(l.isDeferred)
        XCTAssertFalse(l.settleStep(c.document, until: 0), "one cell a step at the least, not all")
        key(c, l, screen: 1) { c.insertText("expialidocious") }
        XCTAssertTrue(l.isDeferred)
        _ = l.settleStep(c.document, until: 0)
        key(c, l, screen: 1) { c.insertParagraphBreak() }
        _ = l.settleStep(c.document, until: 0)
        key(c, l, screen: 1) { c.insertText("x") }
        l.settle(c.document)
        assertSameAsFresh(l, c.document, "after keys, Enter and steps")
    }

    /// A screen that reaches the cells left would show them stale: they are set in the same pass.
    func testNothingIsLeftOnOrNearTheScreen() throws {
        let c = RichDocumentController(document: document())
        let l = layout(c.document)
        c.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false)
        key(c, l, screen: l.pageCount) { c.insertText("Supercalifragilistic") }
        XCTAssertFalse(l.isDeferred, "the whole document on screen: nothing left")
        key(c, l, screen: nil) { c.insertText("expialidocious") }
        l.settle(c.document)
        assertSameAsFresh(l, c.document, "no screen given")
    }

    // MARK: The editor

    private func editor(_ c: RichDocumentController, pages: @escaping (Int, Int) -> Void) -> WidgetTester {
        WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                               home: SizedBox(width: 900, height: 700,
                                              child: RichEditable(controller: c, theme: theme(), autofocus: true, pageSetup: PageSetup.letter, onPageInfo: pages)),
                               title: "T"), size: Size(1280, 900))
    }

    /// The editor's layout once the document opened (a long one opens in slices, a frame each).
    private func opened(_ ui: WidgetTester, _ st: RichEditableState) -> RichLayout {
        for _ in 0 ..< 100 where st.opening || st._layoutForTests.pageCount < 2 {
            ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        ui.pump()
        XCTAssertFalse(st.opening)
        return st._layoutForTests
    }

    /// A scroll into the cells left, in the frame right after the key, shows them settled: never stale lines. The page
    /// count the status bar heard is only ever the settled one, and the settled count arrives once they settle.
    func testAScrollRightAfterAKeyShowsTheSettledCells() throws {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let c = RichDocumentController(document: document())
        var counts: [Int] = []
        let ui = editor(c) { _, n in counts.append(n) }
        defer { ui.dispose() }
        let st = try XCTUnwrap(ui.state(RichEditableState.self))
        let L = opened(ui, st)
        let before = L.pageCount
        c.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false)
        ui.pump()
        counts = []
        c.insertText("Supercalifragilisticexpialidocious")
        ui.pump()
        XCTAssertTrue(L.isDeferred, "the key left the cells past the screen")
        // (The settle steps run from the run loop; this frame comes first.)
        XCTAssertLessThan(L.deferGuardPage, L.pageCount - 2)
        st.scrollY = L.canvasSize.height - 1000
        XCTAssertGreaterThan(L.page(atCanvasY: st.scrollY), L.deferGuardPage, "the scroll reaches past the cells left")
        ui.pump()
        XCTAssertFalse(L.isDeferred, "the frame that shows them settles them first")
        assertSameAsFresh(L, c.document, "the frame scrolled into them")
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(counts.allSatisfy { $0 == before || $0 == L.pageCount }, "only settled counts: \(counts)")
        XCTAssertEqual(counts.last ?? before, L.pageCount, "the settled count reaches the status bar")
    }

    /// Without a scroll the cells settle in steps from the run loop, and the status bar hears the settled count.
    func testTheCellsLeftSettleOnTheirOwn() throws {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let c = RichDocumentController(document: document())
        var counts: [Int] = []
        let ui = editor(c) { _, n in counts.append(n) }
        defer { ui.dispose() }
        let L = opened(ui, try XCTUnwrap(ui.state(RichEditableState.self)))
        let before = L.pageCount
        c.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false)
        ui.pump()
        c.insertText("Supercalifragilisticexpialidocious")
        ui.pump()
        XCTAssertTrue(L.isDeferred)
        for _ in 0 ..< 1000 where L.isDeferred { RunLoop.main.run(until: Date().addingTimeInterval(0.01)); ui.pump() }
        XCTAssertFalse(L.isDeferred, "they settle between frames")
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertNotEqual(before, L.pageCount, "the key changed the page count (else the next lines prove nothing)")
        XCTAssertTrue(counts.allSatisfy { $0 == before || $0 == L.pageCount }, "only settled counts: \(counts), \(before) then \(L.pageCount)")
        XCTAssertEqual(counts.last, L.pageCount, "the settled count reaches the status bar")
        assertSameAsFresh(L, c.document, "settled on its own")
    }
}
