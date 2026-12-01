import XCTest
@testable import OfficeText
@testable import OfficeApp
import Flutter

/// Typing in a long document re-lays out only from the change down, and skips the section walk when the sections are as
/// they were; row placement finds the cells merged down from above through an index instead of walking back over every
/// paragraph of the table. Whatever the shortcut, an edit must leave every paragraph where a fresh layout puts it.
final class IncrementalTableLayoutTests: XCTestCase {
    private func theme() -> RichTextTheme {
        let t = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        t.fontFamilyResolver = OfficeFonts.substitute
        t.faceResolver = OfficeFonts.face
        t.averageCharWidth = OfficeFonts.averageCharWidth
        t.wordRules = true
        return t
    }

    /// Body text, a table whose first column is merged down three rows at a time, more body, a second such table, more body.
    private func document(foot: Bool = true) -> RichDocument {
        var doc = RichDocument()
        var ps: [RichParagraph] = []
        func body(_ n: Int) { for k in 0 ..< n { ps.append(RichParagraph(text: "Body paragraph \(k) with a few words to fill the line out a little.")) } }
        func table(_ name: String, rows: Int) {
            for r in 0 ..< rows {
                if r % 3 == 0 {
                    // (Shorter than the three rows it covers, so the lines its continuations state set those rows' height.)
                    var m = RichParagraph(text: "Merged \(name) \(r)")
                    m.cell = CellRef(table: name, row: r, column: 0)
                    m.cell?.rowSpan = min(3, rows - r)
                    // (Each row it covers states a thick double line on top, which takes room in that row as Word's do.
                    // Placement finds it through the index of merged cells above the row.)
                    if foot { m.cell?.continuationBordersXML = Array(repeating: "<w:top w:val=\"double\" w:sz=\"24\"/>", count: 2) }
                    ps.append(m)
                }
                var c = RichParagraph(text: "Cell \(name) row \(r)")
                c.cell = CellRef(table: name, row: r, column: 1)
                ps.append(c)
            }
            doc.tableColumns[name] = [120, 300]
        }
        body(60); table("t1", rows: 90); body(40); table("t2", rows: 30); body(40)
        doc.paragraphs = ps
        return doc
    }

    private func layout(_ doc: RichDocument) -> RichLayout {
        let l = RichLayout(theme: theme(), paragraphCount: doc.paragraphs.count)
        l.width = 450 * l.theme.pixelsPerPoint
        l.pageSetup = .letter
        l.ensureLaidOut(doc)
        return l
    }

    private func assertSamePlaces(_ a: RichLayout, _ b: RichLayout, _ doc: RichDocument, _ what: String) {
        XCTAssertEqual(a.pageCount, b.pageCount, what)
        // A merged cell's text ends above the row after the rows it covers (on the same page).
        for (k, m) in doc.paragraphs.enumerated() {
            guard let c = m.cell, c.rowSpan > 1,
                  let next = doc.paragraphs.indices.first(where: { $0 > k && (doc.paragraphs[$0].cell.map { $0.table != c.table || $0.row >= c.row + c.rowSpan } ?? true) })
            else { continue }
            let end = a.caretRect(RichPosition(paragraph: k, offset: m.text.count), doc), below = a.caretRect(RichPosition(paragraph: next, offset: 0), doc)
            if below.top > end.top { XCTAssertGreaterThanOrEqual(below.top, end.bottom, "\(what): merged cell \(k) runs into paragraph \(next)") }
        }
        for i in doc.paragraphs.indices {
            let p = RichPosition(paragraph: i, offset: 0)
            let ra = a.caretRect(p, doc), rb = b.caretRect(p, doc)
            if ra != rb { return XCTFail("\(what): paragraph \(i) at \(ra) after the edit, \(rb) laid out afresh") }
        }
    }

    /// Opening lays a document out in slices, a frame each (the window answers between them); the slices together make
    /// the layout one pass makes. A deadline already past lays out one paragraph a call, the most slices there can be.
    func testALayoutInSlicesIsTheLayoutInOnePass() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let doc = document()
        let whole = layout(doc)
        let sliced = RichLayout(theme: theme(), paragraphCount: doc.paragraphs.count)
        sliced.width = 450 * sliced.theme.pixelsPerPoint
        sliced.pageSetup = .letter
        var calls = 0
        while !sliced.ensureLaidOut(doc, until: 0) {
            calls += 1
            XCTAssertLessThan(sliced.laidOutFraction, 1)
            if calls > doc.paragraphs.count { return XCTFail("the slices never finish") }
        }
        XCTAssertEqual(calls, doc.paragraphs.count - 1, "one paragraph a call")
        XCTAssertEqual(sliced.laidOutFraction, 1)
        XCTAssertEqual(sliced.lineDump(doc), whole.lineDump(doc))
        assertSamePlaces(sliced, whole, doc, "sliced")
        // A change between slices is taken by the next one.
        var edited = doc
        let again = RichLayout(theme: theme(), paragraphCount: doc.paragraphs.count)
        again.width = 450 * again.theme.pixelsPerPoint
        again.pageSetup = .letter
        XCTAssertFalse(again.ensureLaidOut(edited, until: 0))
        edited.paragraphs[0].insert("Typed while opening. ", at: 0)
        edited.paragraphs[150].insert("Typed further down, in a cell or the body. ", at: 0)
        again.apply([.changed(0), .changed(150)], paragraphCount: edited.paragraphs.count)
        while !again.ensureLaidOut(edited, until: DispatchTime.now().uptimeNanoseconds + 1_000_000) {}
        XCTAssertEqual(again.lineDump(edited), layout(edited).lineDump(edited))
    }

    func testEditingACellUnderMergedCellsPlacesEverythingAsAFreshLayout() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        var doc = document()
        // The continuation lines are found: each of t1's 30 spans pushes what follows down.
        let plain = document(foot: false), t2 = doc.paragraphs.firstIndex(where: { $0.cell?.table == "t2" })!
        let withFeet = layout(doc).caretRect(RichPosition(paragraph: t2, offset: 0), doc)
        let without = layout(plain).caretRect(RichPosition(paragraph: t2, offset: 0), plain)
        XCTAssertTrue(withFeet.top > without.top + 20 || withFeet.top < without.top - 100, "the continuation lines take room: \(withFeet.top) against \(without.top)")
        let l = layout(doc)
        // A cell in a row covered by the merged cell above it (row 4 of t1: merged from row 3) grows to three lines.
        guard let i = doc.paragraphs.firstIndex(where: { $0.cell?.table == "t1" && $0.cell?.row == 4 && $0.cell?.column == 1 }) else { return XCTFail() }
        var grown = RichParagraph(text: String(repeating: "longer text in the cell ", count: 12))
        grown.cell = doc.paragraphs[i].cell
        doc.paragraphs[i] = grown
        l.apply([.changed(i)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        assertSamePlaces(l, layout(doc), doc, "a grown cell")
        // Then a body paragraph between the tables, which changes neither table nor the sections.
        let j = doc.paragraphs.firstIndex(where: { $0.cell?.table == "t2" })! - 5
        doc.paragraphs[j] = RichParagraph(text: String(repeating: "more body words ", count: 20))
        l.apply([.changed(j)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        assertSamePlaces(l, layout(doc), doc, "a grown body paragraph")
    }

    /// A key in a row of a long table places that table again from the row it is in, not from the table's first row,
    /// and stops at the first row below that comes out where it was (bug65649 placed the 4,858 paragraphs of its table
    /// again at every key). A merged cell the key makes taller than its rows pushes the rows below, which the stop must
    /// not hide: everything still lands where a fresh layout puts it.
    func testAKeyInATablePlacesOnlyTheRowsItMoves() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        var doc = document(foot: false)
        let l = layout(doc)
        // A key in row 46 of t1 (its merged cell covers rows 45-47), at the end of a cell that stays one line.
        guard let i = doc.paragraphs.firstIndex(where: { $0.cell?.table == "t1" && $0.cell?.row == 46 && $0.cell?.column == 1 }) else { return XCTFail() }
        doc.paragraphs[i].insert("x", at: doc.paragraphs[i].text.count)
        l.apply([.changed(i)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        XCTAssertLessThan(l._placedCells, 12, "a key re-placed \(l._placedCells) of t1's 120 cells")
        assertSamePlaces(l, layout(doc), doc, "a key in a cell")
        // The merged cell over rows 45-47 grows past the three rows: the rows below it move down.
        guard let m = doc.paragraphs.firstIndex(where: { $0.cell?.table == "t1" && $0.cell?.row == 45 && $0.cell?.column == 0 }) else { return XCTFail() }
        doc.paragraphs[m].insert(String(repeating: "a merged cell grown taller than its rows ", count: 8), at: 0)
        l.apply([.changed(m)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        assertSamePlaces(l, layout(doc), doc, "a merged cell grown")
    }

    /// The section walk is skipped while the edited paragraphs neither carry a section break nor did; a break put on
    /// or taken off a paragraph, or the paragraphs it ends, must still move what follows as a fresh layout does.
    func testSectionBreaksPutOnAndTakenOffPlaceEverythingAsAFreshLayout() {
        var doc = document()
        var short = PageSetup.letter
        short.height = 400
        func breakAt(_ i: Int) { doc.paragraphs[i].style.sectionPage = short; doc.paragraphs[i].style.sectionBreaksPage = true }
        breakAt(20)
        let l = layout(doc)
        assertSamePlaces(l, layout(doc), doc, "the first layout")
        doc.paragraphs[10] = RichParagraph(text: String(repeating: "body words ", count: 30))
        l.apply([.changed(10)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        assertSamePlaces(l, layout(doc), doc, "a body edit above the break")
        breakAt(45)
        l.apply([.changed(45)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        assertSamePlaces(l, layout(doc), doc, "a break put on")
        doc.paragraphs[20].style.sectionPage = nil
        doc.paragraphs[20].style.sectionBreaksPage = false
        l.apply([.changed(20)], paragraphCount: doc.paragraphs.count)
        l.ensureLaidOut(doc)
        assertSamePlaces(l, layout(doc), doc, "a break taken off")
    }

    /// The status bar's counts, kept per paragraph, are the document's own after every kind of edit.
    func testKeptCountsAreTheDocumentsAfterEdits() {
        var doc = document()
        let counts = RichTextCounts()
        func check(_ what: String) {
            let c = counts.counts(doc)
            XCTAssertEqual(c.words, doc.wordCount, what)
            XCTAssertEqual(c.characters, doc.characterCount, what)
        }
        check("first")
        doc.paragraphs[3].text += " two more"
        check("typed")
        doc.paragraphs.insert(RichParagraph(text: "一二三 and four"), at: 7)
        check("inserted")
        doc.paragraphs.remove(at: 2)
        check("removed")
        doc.paragraphs[5].text = ""
        check("emptied")
    }

    /// The byte search finds what `firstRange(of:)` finds, in a substring too, past non-ASCII text.
    func testTheByteSearchIsFirstRange() {
        let xml = "<w:tcBorders>é<w:top w:val=\"single\" w:sz=\"4\"/><w:bottom w:val=\"nil\"/></w:tcBorders>"
        for pattern in ["<w:top ", "<w:bottom ", "w:sz=\"", "\"", "<w:left ", "é<"] {
            XCTAssertEqual(RichLayout._bytesFind(xml[...], pattern), xml.firstRange(of: pattern), pattern)
        }
        let tail = xml[xml.firstRange(of: "/>")!.upperBound...]
        XCTAssertEqual(RichLayout._bytesFind(tail, "w:val=\""), tail.firstRange(of: "w:val=\""))
        XCTAssertEqual(RichLayout._cellSide(xml, "top")?.style, "single")
        XCTAssertEqual(RichLayout._cellSideZero("<w:tcBorders><w:top w:val=\"single\" w:sz=\"0\"/></w:tcBorders>", "top"), true)
        XCTAssertEqual(RichLayout._cellSideZero(xml, "top"), false)
        XCTAssertNil(RichLayout._cellSideZero(xml, "left"))
    }

    /// A list level's number faces, read from its `w:rPr` by the byte search: the Latin face (ASCII, else high ANSI),
    /// the East Asian one, none where the level names none, and a non-ASCII face name whole.
    func testAListLevelsNumberFacesAreReadFromItsRunProperties() {
        func faces(_ rPr: String?) -> (latin: String?, eastAsian: String?) {
            var p = RichParagraph(text: "item")
            p.style.list = .bullet; p.style.listId = "3"; p.style.listLevel = 0
            var doc = RichDocument(paragraphs: [p])
            var level = ListLevelFormat(text: "\u{25CF}", format: .bullet)
            level.numberRPrXML = rPr
            doc.listFormats["3"] = [0: level]
            return RichLayout(theme: RichTextTheme(fontFamily: OfficeFonts.serif, fontSize: 12), paragraphCount: 1)._levelNumberFonts(doc.paragraphs[0], doc)
        }
        let both = faces("<w:rPr><w:rFonts w:ascii=\"Symbol\" w:hAnsi=\"Arial\" w:eastAsia=\"宋体\"/></w:rPr>")
        XCTAssertEqual(both.latin, "Symbol"); XCTAssertEqual(both.eastAsian, "宋体")
        let hAnsi = faces("<w:rPr><w:rFonts w:hAnsi=\"Wingdings\"/></w:rPr>")
        XCTAssertEqual(hAnsi.latin, "Wingdings"); XCTAssertNil(hAnsi.eastAsian)
        let none = faces("<w:rPr><w:b/></w:rPr>")
        XCTAssertNil(none.latin); XCTAssertNil(none.eastAsian)
        XCTAssertNil(faces(nil).latin)
    }
}
