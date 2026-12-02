// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
@testable import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// W-BUG-2: common edits replayed on synthetic documents. After every edit, and after its undo and redo, the settled
/// incremental layout must set the pages, the notes and every paragraph's lines a fresh layout sets; undo must give
/// back the model as it was, byte for byte, and redo the model the edit made.
final class EditReplayTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    static let filler = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore"

    func theme() -> RichTextTheme {
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        theme.wordRules = true
        return theme
    }

    func layout(_ doc: RichDocument, _ theme: RichTextTheme) -> RichLayout {
        let l = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        l.pageSetup = PageSetup.letter
        l.width = PageSetup.letter.contentWidth * theme.pixelsPerPoint
        l.ensureLaidOut(doc)
        return l
    }

    /// What a paragraph's lines are: where each starts, and each one's box.
    func lineSig(_ l: RichLayout, _ i: Int, _ n: Int) -> String {
        guard let p = l._painters[i] else { return "none" }
        let m = p.computeLineMetrics().map { "\($0.left) \($0.width) \($0.baseline) \($0.height)" }
        return "\(l._lineStarts(p, l._map(i), count: n)) \(m) \(l._textLeft[i]) \(l._textWidth[i]) \(p.width)"
    }

    /// Whether `l` sets what a fresh layout of `doc` sets: pages, notes, every paragraph's lines.
    func matchesFresh(_ l: RichLayout, _ doc: RichDocument, _ theme: RichTextTheme, _ what: String,
                      file: StaticString, line: UInt) {
        let fresh = layout(doc, theme)
        XCTAssertTrue(l.pieces == fresh.pieces, "\(what): the pages are the ones a fresh layout sets", file: file, line: line)
        XCTAssertEqual(l.footnotesByPage() ?? [], fresh.footnotesByPage() ?? [], "\(what): the notes' pages", file: file, line: line)
        XCTAssertEqual(l.pageCount, fresh.pageCount, "\(what): page count", file: file, line: line)
        for i in 0 ..< doc.paragraphs.count {
            let n = doc.paragraphs[i].text.utf16.count
            XCTAssertEqual(lineSig(l, i, n), lineSig(fresh, i, n), "\(what): paragraph \(i)", file: file, line: line)
        }
    }

    /// Each step places the selection and edits; the layout is brought up to date the way the app does after an edit
    /// (the pages past the one showing deferred, then settled), and checked against a fresh one; then the edit is
    /// undone and redone and checked again.
    func replay(_ doc: RichDocument, _ steps: [(String, (RichDocumentController) -> Void, (RichDocumentController) -> Void)],
                file: StaticString = #filePath, line: UInt = #line) {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let theme = theme()
        let c = RichDocumentController(document: doc)
        let l = layout(c.document, theme)
        var shown = 0
        func update() {
            l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
            l.deferPastPage = shown + 1
            l.ensureLaidOut(c.document)
            l.settle(c.document)
        }
        for (name, place, edit) in steps {
            place(c)
            shown = l.page(atCanvasY: l.canvasCaretRect(c.caret, c.document).top)
            let before = c.document
            edit(c)
            update()
            matchesFresh(l, c.document, theme, name, file: file, line: line)
            let after = c.document
            c.undo()
            update()
            XCTAssertTrue(c.document == before, "\(name): undo gives back the model as it was", file: file, line: line)
            matchesFresh(l, c.document, theme, name + " undone", file: file, line: line)
            c.redo()
            update()
            XCTAssertTrue(c.document == after, "\(name): redo gives back the model the edit made", file: file, line: line)
            matchesFresh(l, c.document, theme, name + " redone", file: file, line: line)
        }
    }

    // MARK: Undo keeps the paragraphs' ids

    /// Paragraphs with ids, as a file's w14:paraId gives them.
    private func identified(_ texts: [String]) -> RichDocument {
        var doc = RichDocument(paragraphs: texts.enumerated().map { k, t in
            var p = RichParagraph(text: t)
            p.id = UInt32(1000 + k)
            return p
        })
        doc.compatibilityMode = 15
        return doc
    }

    func testUndoingAJoinGivesBackTheJoinedParagraphsId() {
        // (Backspace at a paragraph's start, Delete at one's end: the undo used to split the paragraph again and give
        // the tail a fresh id, so a comment or merge hanging off the old one lost it.)
        replay(identified(["One two three.", "Four five six.", "Seven eight nine."]), [
            ("backspace", { $0.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false) }, { $0.deleteBackward() }),
            ("delete", { $0.moveTo(RichPosition(paragraph: 0, offset: $0.document.paragraphs[0].length), extend: false) }, { $0.deleteForward() }),
        ])
    }

    func testRedoingASplitGivesBackTheNewParagraphsId() {
        // (Enter gives the tail a fresh id; redone, it used to get another.)
        replay(identified(["One two three.", "Four five six."]), [
            ("enter", { $0.moveTo(RichPosition(paragraph: 0, offset: 4), extend: false) }, { $0.insertParagraphBreak() }),
        ])
    }

    func testUndoingAPasteIntoAnEmptyParagraphGivesBackItsStyle() {
        // (Tracked: the paste is an insertion. Undone, the emptied paragraph's run of no length kept the pasted text's
        // style, the insertion's revision with it.)
        var doc = identified(["One two three.", "", "Four five six."])
        doc.trackRevisions = true
        var copied = ""
        replay(doc, [
            ("paste", { c in
                c.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false)
                c.moveTo(RichPosition(paragraph: 2, offset: 0), extend: true)
                copied = c.copySelection() ?? ""
                c.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false)
            }, { $0.paste(text: copied) }),
            ("type", { $0.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false) }, { $0.insertText("x") }),
        ])
    }

    // MARK: Footnotes of a paragraph that parts over a page (W-PERF-24 cause 4)

    /// Long paragraphs, each with a footnote near its start, so some paragraph parts over a page with its note's
    /// reference on the page above.
    private func notedDocument() -> RichDocument {
        let c = RichDocumentController(document: RichDocument(paragraphs: (0 ..< 24).map { k in
            RichParagraph(text: "\(k) " + Array(repeating: Self.filler, count: 7 + k % 4).joined(separator: " "))
        }))
        for k in 0 ..< 24 {
            c.moveTo(RichPosition(paragraph: k, offset: 4), extend: false)
            c.insertNote(.footnote)
            c.insertText("Note \(k) " + Self.filler)
        }
        var doc = c.document
        doc.compatibilityMode = 15
        return doc
    }

    func testAnEditAfterAParagraphPartedOverAPageSetsItsFootnotesOnce() {
        // (The edit is in the paragraph after one that parts over a page; pagination restarted at the page that
        // paragraph opens, at the parted one's second piece, and set its note, already at the page above's foot,
        // again at this page's.)
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let doc = notedDocument()
        let theme = theme()
        let l = layout(doc, theme)
        let parted = (1 ..< doc.paragraphs.count - 1).filter { j in
            let pages = Set(l.pieces.joined().filter { $0.paragraph == j }.map(\.page))
            return pages.count > 1 && l.pieces.joined().first { $0.paragraph == j + 1 }?.page == pages.max()
        }
        XCTAssertFalse(parted.isEmpty, "some paragraph parts over a page and the next opens on its second page")
        replay(doc, parted.prefix(3).map { j in
            ("type after \(j)", { $0.moveTo(RichPosition(paragraph: j + 1, offset: 2), extend: false) }, { $0.insertText("x") })
        })
    }

    // MARK: A page restarted on (W-BUG-2)

    /// Body paragraphs of filler, enough for some pages.
    private func bodyDocument(_ n: Int = 30) -> RichDocument {
        var doc = RichDocument(paragraphs: (0 ..< n).map { k in RichParagraph(text: "\(k) " + Array(repeating: Self.filler, count: 2 + k % 3).joined(separator: " ")) })
        doc.compatibilityMode = 15
        return doc
    }

    /// The paragraphs that open a page after the first: the first piece set on that page is all of one.
    private func pageOpeners(_ doc: RichDocument) -> [Int] {
        let l = layout(doc, theme())
        return l.pieces.dropFirst().compactMap { page in page.first(where: { !$0.repeated }).flatMap { $0.part == .all ? $0.paragraph : nil } }
    }

    func testAHeadingAtAPagesHeadUndoneSetsThePageAsBefore() {
        // (Pagination restarted on the page the paragraph opens, from where its piece began; that counted the
        // heading's space before, so undone the page was set 16 px low. IllustrativeCases.)
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let doc = bodyDocument()
        let openers = pageOpeners(doc)
        XCTAssertFalse(openers.isEmpty)
        replay(doc, openers.prefix(3).map { j in
            ("heading at \(j)", { $0.moveTo(RichPosition(paragraph: j, offset: 1), extend: false) }, { $0.setHeading(1) })
        })
    }

    /// Body text, then a table whose first column is a narrow cell merged down six rows at a time and centred, its text over
    /// several lines, and long enough to run over pages, so rows part at a page's foot.
    private func mergedDocument(rows: Int, span: Int = 6) -> RichDocument {
        var ps = (0 ..< 3).map { k in RichParagraph(text: "\(k) " + Self.filler + " " + Self.filler) }
        var style = TableStyle()
        // (Rows at least as tall as zh-160a5e81's: a merge's rows go over a page's foot.)
        let heights: [Double] = [35, 78, 37, 84, 23, 23]
        for r in 0 ..< rows {
            if r % span == 0 {
                var m = RichParagraph(text: "Merged \(r)")
                m.cell = CellRef(table: "t", row: r, column: 0)
                m.cell?.rowSpan = min(span, rows - r)
                m.cell?.verticalAlign = "center"
                ps.append(m)
            }
            var p = RichParagraph(text: "Row \(r) " + (r % 3 == 0 ? Self.filler : "one two"))
            p.cell = CellRef(table: "t", row: r, column: 1)
            ps.append(p)
            style.rowHeights[r] = heights[r % heights.count]
        }
        ps += (0 ..< 3).map { k in RichParagraph(text: "After \(k) " + Self.filler) }
        var doc = RichDocument(paragraphs: ps)
        doc.tableColumns["t"] = [36, 300]
        doc.tableStyles["t"] = style
        doc.compatibilityMode = 15
        return doc
    }

    func testAnEditUnderATableWhosePageOpensInAMergeSetsTheMergedCellWhereAFreshLayoutDoes() {
        // (An edit under the table restarted pagination on its page, at that page's first row; when a cell merged
        // down from a row on the page above spans that row, the merged cell was set again from there, so its text,
        // centred over rows parted at the page above's foot, went whole onto this page. zh-160a5e81.)
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        // (Tables of some lengths, so that the page under some table opens inside a merge.)
        var found = 0
        for rows in 20 ..< 60 where found < 3 {
            let doc = mergedDocument(rows: rows)
            let l = layout(doc, theme())
            let after = doc.paragraphs.count - 3
            guard let page = l.pieces.joined().first(where: { $0.paragraph == after })?.page, page > 0,
                  let head = l.pieces[page].first(where: { !$0.repeated }), head.part == .all,
                  let cell = doc.paragraphs[head.paragraph].cell, cell.row % 6 != 0,
                  let merged = doc.paragraphs.firstIndex(where: { $0.cell?.row == cell.row - cell.row % 6 && $0.cell?.column == 0 }),
                  let mergedPage = l.pieces.joined().first(where: { $0.paragraph == merged })?.page, mergedPage < page else { continue }
            found += 1
            replay(doc, [
                ("type under \(rows) rows", { $0.moveTo(RichPosition(paragraph: after, offset: 2), extend: false) }, { $0.insertText("x") }),
                ("heading under \(rows) rows", { $0.moveTo(RichPosition(paragraph: after, offset: 1), extend: false) }, { $0.setHeading(1) }),
            ])
        }
        XCTAssertGreaterThan(found, 0, "some table's last page opens inside a merge from the page above")
    }

    func testAHeadingMadeUnderASameStyleNeighbourSetsTheNeighboursSpaceAfterAsAFreshLayoutDoes() {
        // (A paragraph that drops its space after before a neighbour of its own style gets it back when that
        // neighbour becomes a heading; only the heading was set again, so the paragraph above kept its old height.)
        var doc = RichDocument(paragraphs: (0 ..< 6).map { RichParagraph(text: "Paragraph \($0) of a short list of lines.") })
        for k in 0 ..< doc.paragraphs.count {
            doc.paragraphs[k].style.contextualSpacing = true
            doc.paragraphs[k].style.spaceAfter = 12
        }
        doc.compatibilityMode = 15
        replay(doc, [
            ("heading after same style", { $0.moveTo(RichPosition(paragraph: 3, offset: 1), extend: false) }, { $0.setHeading(1) }),
        ])
    }

    func testAParagraphWithNoListPastedBetweenItemsOfOneListSetsThePlacesAroundItAsAFreshLayoutDoes() throws {
        // (delins: Word's auto spacing leaves no space between items of one list; a paragraph of no list pasted in
        // front of an item gives the item the gap a list's first item has and the item above its space after, and the
        // painters of both were kept.)
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test/corpus/docx/docs/delins.docx")
        guard let data = try? Data(contentsOf: file) else { throw XCTSkip("the corpus is not checked out") }
        let doc = try DocxFormat.read(data).document
        let k = 15
        guard let j = doc.paragraphs.indices.first(where: { doc.paragraphs[$0].style.list == nil && doc.paragraphs[$0].length > 4 && $0 + 1 < doc.paragraphs.count }),
              doc.paragraphs[k].style.list != nil, doc.paragraphs[k - 1].style.list != nil else { return XCTFail("no such paragraphs") }
        var text = ""
        replay(doc, [
            ("paste a paragraph of no list before an item", { c in
                c.moveTo(RichPosition(paragraph: j, offset: 0), extend: false)
                c.moveTo(RichPosition(paragraph: j + 1, offset: 0), extend: true)
                text = c.copySelection() ?? ""
                c.moveTo(RichPosition(paragraph: k, offset: 0), extend: false)
            }, { $0.paste(text: text) }),
        ])
    }

    func testAParagraphPutInOrTakenOutKeepsTheLinesOfTheOnesBelowAcrossSections() {
        // (Paragraphs put in or taken out moved the ones below them along the sections' list only by a full walk, which
        // found the list changed and set every paragraph again: bug65649, 14,000 paragraphs, 13 s an Enter.)
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        var ps = (0 ..< 80).map { RichParagraph(text: "\($0) " + Self.filler) }
        var short = PageSetup.letter
        short.height = 500
        for b in [20, 50] { ps[b].style.sectionPage = short; ps[b].style.sectionBreaksPage = true }
        var doc = RichDocument(paragraphs: ps)
        let t = theme()
        let l = layout(doc, t)
        let far = ObjectIdentifier(l._painters[70]!), near = ObjectIdentifier(l._painters[40]!)
        doc.paragraphs.insert(RichParagraph(text: "new"), at: 30)
        l.apply([.inserted(at: 30, count: 1)], paragraphCount: doc.paragraphs.count)
        XCTAssertNotNil(l._painters[71], "an inserted paragraph keeps the painters below it")
        l.ensureLaidOut(doc)
        XCTAssertEqual(l._painters[71].map(ObjectIdentifier.init), far, "paragraph 70 kept its lines past an insert in another section")
        XCTAssertEqual(l._painters[41].map(ObjectIdentifier.init), near)
        matchesFresh(l, doc, t, "a paragraph put in", file: #filePath, line: #line)
        doc.paragraphs.remove(at: 30)
        l.apply([.removed(at: 30, count: 1)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        XCTAssertEqual(l._painters[70].map(ObjectIdentifier.init), far, "and past a delete")
        matchesFresh(l, doc, t, "a paragraph taken out", file: #filePath, line: #line)
    }
}
