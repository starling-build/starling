// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
@testable import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// W-PERF-22: a key that changes a block's height moves the blocks below by the change instead of placing and
/// paginating them again, and the pages come out exactly as a fresh layout sets them. Floats, footnotes, keep with
/// next, widow and orphan control and section breaks either fall back to placing (and paginating) again or keep the
/// pages exact; each is checked against a fresh layout here.
final class TailShiftTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    private var was = false
    override func setUp() {
        super.setUp()
        was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
    }
    override func tearDown() {
        RichTextTheme.wordWindowsPages = was
        super.tearDown()
    }

    private static let words = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore "

    /// A document read from `body` (the XML inside `<w:body>`), with footnote 1 to `notes` when given.
    private func document(_ body: String, notes: Int = 0, note: (Int) -> String = { _ in words }) throws -> RichDocument {
        var entries = try Zip.read(try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "a")]), pageSetup: .letter))
        if notes > 0 {
            let each = (1 ... notes).map { "<w:footnote w:id=\"\($0)\"><w:p><w:r><w:t>Note \($0) \(note($0))</w:t></w:r></w:p></w:footnote>" }.joined()
            let xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:footnotes xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>\(each)</w:footnotes>
            """
            entries.append(ZipEntry(name: "word/footnotes.xml", data: Data(xml.utf8)))
        }
        let di = entries.firstIndex { $0.name == "word/document.xml" }!
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        let open = try XCTUnwrap(xml.range(of: "<w:body>")), sect = try XCTUnwrap(xml.range(of: "<w:sectPr"))
        xml.replaceSubrange(open.upperBound ..< sect.lowerBound, with: body)
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        var doc = try DocxFormat.read(try Zip.write(entries)).document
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

    private func layout(_ doc: RichDocument, _ theme: RichTextTheme) -> RichLayout {
        let l = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        l.pageSetup = PageSetup.letter
        l.width = PageSetup.letter.contentWidth * theme.pixelsPerPoint
        l.ensureLaidOut(doc)
        return l
    }

    private static func p(_ text: String, _ pPr: String = "") -> String {
        "<w:p><w:pPr>\(pPr)<w:spacing w:after=\"0\"/></w:pPr><w:r><w:t xml:space=\"preserve\">\(text)</w:t></w:r></w:p>"
    }

    private static func row(_ n: Int) -> String {
        "<w:tr><w:tc><w:tcPr><w:tcW w:w=\"1500\" w:type=\"dxa\"/></w:tcPr>\(p("Item \(n)"))</w:tc><w:tc><w:tcPr><w:tcW w:w=\"7000\" w:type=\"dxa\"/></w:tcPr>\(p("\(n) " + words))</w:tc></w:tr>"
    }

    private static func table(_ rows: Range<Int>, _ tblPr: String = "") -> String {
        "<w:tbl><w:tblPr><w:tblW w:w=\"8500\" w:type=\"dxa\"/><w:tblLayout w:type=\"fixed\"/>\(tblPr)<w:tblBorders><w:insideH w:val=\"single\" w:sz=\"4\"/></w:tblBorders></w:tblPr><w:tblGrid><w:gridCol w:w=\"1500\"/><w:gridCol w:w=\"7000\"/></w:tblGrid>"
            + rows.map(row).joined() + "</w:tbl>"
    }

    /// Edits paragraph `i` (text put in at its start, or taken from it), then checks the pages against a fresh layout;
    /// gives the counts of tails moved rather than placed, and of paginations that took the old pages back moved.
    @discardableResult
    private func edit(_ doc: RichDocument, _ i: Int, insert: String? = nil, remove: Int = 0, _ what: String,
                      line: UInt = #line) -> (placed: Int, paginated: Int) {
        let theme = theme()
        let c = RichDocumentController(document: doc)
        let l = layout(c.document, theme)
        l._shiftCounts = (0, 0)
        let hBefore = l._flowHeight
        if let insert {
            c.moveTo(RichPosition(paragraph: i, offset: 0), extend: false)
            c.insertText(insert)
        } else {
            c.moveTo(RichPosition(paragraph: i, offset: 0), extend: false)
            c.moveTo(RichPosition(paragraph: i, offset: remove), extend: true)
            c.deleteSelection()
        }
        l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
        l.ensureLaidOut(c.document)
        XCTAssertNotEqual(l._flowHeight, hBefore, "\(what): the edit changed the height (else nothing is proven)", line: line)
        let fresh = layout(c.document, theme)
        XCTAssertEqual(l.pageCount, fresh.pageCount, "\(what): pages", line: line)
        XCTAssertEqual(l.totalHeight, fresh.totalHeight, "\(what): height", line: line)
        XCTAssertTrue(l._tops == fresh._tops, "\(what): every block where a fresh layout places it", line: line)
        XCTAssertTrue(l.pieces == fresh.pieces, "\(what): the pages a fresh layout sets", line: line)
        XCTAssertTrue(l._pages == fresh._pages, "\(what): page by page", line: line)
        XCTAssertEqual(l._pageNotes, fresh._pageNotes, "\(what): the notes on each page", line: line)
        return l._shiftCounts
    }

    private static let grow = String(repeating: "grown ", count: 30)
    private static let breakBefore = "<w:pageBreakBefore/>"

    /// Rows in tables of 12, a paragraph starting a page between them: what a key moves comes back to the page breaks.
    private static func tables() -> String {
        p("Before") + stride(from: 0, to: 300, by: 12).map { table($0 ..< $0 + 12) + p("Page \($0)", breakBefore) }.joined() + p("After")
    }

    /// bug65649's key: a cell wraps a line more, and the 300 rows below move down by it, neither placed nor paginated again.
    func testATallerCellMovesTheRowsBelowWithoutPlacingThemAgain() throws {
        let doc = try document(Self.tables())
        let n = edit(doc, 79, insert: Self.grow, "a cell grown")
        XCTAssertEqual(n.placed, 1, "the rows below moved, not placed again")
        XCTAssertEqual(n.paginated, 1, "and their old pages taken back moved")
    }

    func testAShorterCellMovesTheRowsBelowUp() throws {
        let doc = try document(Self.tables())
        let n = edit(doc, 81, remove: 60, "a cell shortened")
        XCTAssertEqual(n.placed, 1)
        XCTAssertEqual(n.paginated, 1)
    }

    func testATallerBodyParagraphMovesTheParagraphsBelow() throws {
        let doc = try document((0 ..< 400).map { Self.p("Line \($0) " + ($0 % 5 == 0 ? Self.words : ""), $0 % 20 == 0 ? Self.breakBefore : "") }.joined())
        let n = edit(doc, 63, insert: Self.grow, "a body paragraph grown")
        XCTAssertEqual(n.placed, 1)
        XCTAssertEqual(n.paginated, 1)
    }

    /// Keep with next: a paragraph kept with the next one is set where pagination puts it, never moved over a break.
    func testKeepWithNextBelowTheEditKeepsThePagesExact() throws {
        let doc = try document((0 ..< 400).map { Self.p("Line \($0) " + ($0 % 3 == 0 ? Self.words : ""), $0 % 4 == 0 ? "<w:keepNext/>" : "") }.joined())
        edit(doc, 202, insert: Self.grow, "keep with next")
        edit(doc, 201, remove: 60, "keep with next, shorter")
    }

    func testWidowAndOrphanControlBelowTheEditKeepsThePagesExact() throws {
        let long = String(repeating: Self.words, count: 4)
        let doc = try document((0 ..< 200).map { Self.p("Line \($0) " + ($0 % 2 == 0 ? long : ""), "<w:widowControl/><w:keepLines w:val=\"\($0 % 7 == 0 ? 1 : 0)\"/>") }.joined())
        edit(doc, 101, insert: Self.grow, "widow and orphan control")
        edit(doc, 100, remove: 200, "widow and orphan control, shorter")
    }

    /// Footnotes: what a page holds of them is set by its notes, so they carry over with the pages taken back.
    func testFootnotesBelowTheEditKeepThePagesExact() throws {
        let body = (0 ..< 300).map { n -> String in
            let ref = n % 15 == 7 ? "<w:r><w:footnoteReference w:id=\"\(n / 15 + 1)\"/></w:r>" : ""
            return "<w:p><w:pPr><w:spacing w:after=\"0\"/></w:pPr><w:r><w:t xml:space=\"preserve\">Line \(n) \(n % 4 == 0 ? Self.words : "")</w:t></w:r>\(ref)</w:p>"
        }.joined()
        let doc = try document(body, notes: 20)
        edit(doc, 150, insert: Self.grow, "footnotes")
        edit(doc, 152, remove: 60, "footnotes, shorter")
    }

    /// A note too long for its page runs over onto the next, cut where the room above it ends: a key above moves the cut,
    /// so the next page's notes are set again, never taken back (zh-72da925e: footnote 7 ran over onto page 18).
    func testANoteRunningOverOntoTheNextPageIsSetAgain() throws {
        // (The note referenced lower down the page each time: one of them fits before the key and runs over after it.)
        for r in stride(from: 50, to: 80, by: 2) {
            let body = (0 ..< 160).map { n -> String in
                let ref = n == r ? "<w:r><w:footnoteReference w:id=\"1\"/></w:r>" : ""
                let pPr = "<w:pPr>\(n % 40 == 0 ? Self.breakBefore : "")<w:spacing w:after=\"0\"/></w:pPr>"
                return "<w:p>\(pPr)<w:r><w:t xml:space=\"preserve\">Line \(n) </w:t></w:r>\(ref)</w:p>"
            }.joined()
            let doc = try document(body, notes: 1) { _ in String(repeating: Self.words, count: 5) }
            edit(doc, 45, insert: Self.grow, "a note at \(r) running over")
        }
    }

    /// A row split over pages, its centred cell set whole in the row's part on the page, below the edit: the pages taken
    /// back hold its lines where a fresh layout sets them.
    func testARowSplitOverPagesBelowTheEditKeepsThePagesExact() throws {
        let split = (0 ..< 8).map { k -> String in
            let mid = "<w:tc><w:tcPr><w:tcW w:w=\"1500\" w:type=\"dxa\"/><w:vAlign w:val=\"center\"/></w:tcPr>\(Self.p("Mid \(k)"))\(Self.p("dle"))</w:tc>"
            let long = "<w:tc><w:tcPr><w:tcW w:w=\"7000\" w:type=\"dxa\"/></w:tcPr>" + (0 ..< 60).map { Self.p("Part \(k).\($0)") }.joined() + "</w:tc>"
            let rows = Self.table(0 ..< 0).replacingOccurrences(of: "</w:tbl>", with: "<w:tr>\(mid)\(long)</w:tr></w:tbl>")
            return Self.p("Split \(k)", Self.breakBefore) + (0 ..< 30).map { Self.p("Lead \(k).\($0)") }.joined() + rows
        }.joined()
        let doc = try document(Self.tables() + split)
        edit(doc, 79, insert: Self.grow, "a split row below")
        edit(doc, 81, remove: 60, "a split row below, shorter")
        edit(doc, 79, insert: Self.grow + Self.grow + Self.grow, "a split row below, more")
    }

    /// Forty keys in the middle of a corpus document, as the doc bench types them, then the pages against a fresh layout
    /// (a page taken back wrong stays wrong: what the later keys set again is past it).
    private func replay(_ id: String, windowsFonts: Bool = false, line: UInt = #line) throws {
        if windowsFonts {
            try XCTSkipUnless(ProcessInfo.processInfo.environment["OFFICE_WORD_FONTS"] == "windows"
                              && ProcessInfo.processInfo.environment["OFFICE_FONT_SOURCE"] == "bundled", "needs the pair env (Windows fonts)")
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
        let file = root.appendingPathComponent("test/corpus/docx/docs/\(id).docx")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("the corpus is not restored") }
        let wasWin = DocxFormat.wordOnWindows
        DocxFormat.wordOnWindows = true
        defer { DocxFormat.wordOnWindows = wasWin }
        let opened = try OfficeFormats.read(file.path)
        let theme = theme()
        theme.fontFamilyResolver = OfficeFonts.drawn
        theme.complexFaceResolver = OfficeFonts.complexFace
        theme.complexFaceKeepsDigits = OfficeFonts.complexFaceKeepsDigits
        theme.winLineBox = OfficeFonts.standInWinBox
        theme.capOverWinAscent = OfficeFonts.standInCapOverWinAscent
        theme.winDescent = { name in name.flatMap { n in SheetPrintMetrics.descent(family: n).flatMap { d in SheetPrintMetrics.ascent(family: n).map { d / ($0 + d) } } } }
        theme.winAscent = { name in name.flatMap { SheetPrintMetrics.ascent(family: $0) } }
        theme.symbolGlyphs = { face, text in face.map { Metafile.symbols(text, face: $0) } ?? text }
        theme.isSymbolFace = { Metafile.isSymbolFace($0) }
        theme.symbolAdvance = Metafile.symbolAdvance
        theme.disablesLigatures = true
        let setup = opened.pageSetup ?? .letter
        let c = RichDocumentController()
        c.load(opened.document)
        func fresh() -> RichLayout {
            let l = RichLayout(theme: theme, paragraphCount: c.document.paragraphs.count)
            l.pageSetup = setup
            l.width = setup.columnWidth * theme.pixelsPerPoint
            l.ensureLaidOut(c.document)
            return l
        }
        let l = fresh()
        _ = c.drainChanges()
        let n = c.document.paragraphs.count
        var target = n / 2
        while target < n - 1 && c.document.paragraphs[target].text.count < 2 { target += 1 }
        c.moveTo(RichPosition(paragraph: target, offset: min(1, c.document.paragraphs[target].text.count)), extend: false)
        for k in 0 ..< 40 {
            let dp = l.page(atCanvasY: l.canvasCaretRect(c.caret, c.document).top) + 1
            c.insertText(k % 7 == 6 ? " " : "x")
            l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
            l.deferPastPage = dp
            l.ensureLaidOut(c.document)
        }
        l.settle(c.document)
        let f = fresh()
        XCTAssertTrue(l.pieces == f.pieces, "\(id): the pages a fresh layout sets", line: line)
        XCTAssertEqual(l._pageNotes, f._pageNotes, "\(id): the notes on each page", line: line)
    }

    /// A key ran footnote 7 over onto the next page, which the old page did not hold (fixed: `_pg_notesAgree`).
    func testACorpusNoteRunningOverKeepsThePagesExact() throws { try replay("zh-72da925ea525dc726ff189b75a9b27863927fb60a82d80fd37fdaed3c911fb92") }

    /// A row split over pages set its blocks through flow 0, which rounds differently once the row moved (fixed: set
    /// from the column's first block). Laid out in Word for Windows' fonts only: the bundled stand-ins set the row whole.
    func testACorpusSplitRowKeepsThePagesExact() throws {
        try replay("zh-147bdae0edc29c8c1bc2d9577674bd84bf79c0b30053eba2ac096541cea621a0", windowsFonts: true)
    }

    /// A table floating over the text below the edit, set against the page: the rows are placed again, never moved.
    func testAPageAnchoredTableBelowTheEditIsPlacedAgain() throws {
        let float = "<w:tblpPr w:leftFromText=\"180\" w:rightFromText=\"180\" w:vertAnchor=\"page\" w:horzAnchor=\"margin\" w:tblpY=\"3000\"/>"
        let doc = try document(Self.tables() + Self.table(300 ..< 306, float) + (0 ..< 60).map { Self.p("Line \($0) " + Self.words) }.joined())
        let n = edit(doc, 79, insert: Self.grow, "a page-anchored table below")
        XCTAssertEqual(n.placed, 0, "a float set against the page below: placed again, never moved")
    }

    /// A table floating with the text below the edit moves with it, as a fresh layout sets it.
    func testATextAnchoredTableBelowTheEditKeepsThePagesExact() throws {
        let float = "<w:tblpPr w:leftFromText=\"180\" w:rightFromText=\"180\" w:vertAnchor=\"text\" w:tblpY=\"200\"/>"
        let doc = try document(Self.tables() + Self.table(300 ..< 306, float) + (0 ..< 60).map { Self.p("Line \($0) " + Self.words) }.joined())
        edit(doc, 79, insert: Self.grow, "a text-anchored table below")
        edit(doc, 81, remove: 60, "a text-anchored table below, shorter")
    }

    func testSectionBreaksBelowTheEditKeepThePagesExact() throws {
        let landscape = "<w:sectPr><w:type w:val=\"nextPage\"/><w:pgSz w:w=\"15840\" w:h=\"12240\" w:orient=\"landscape\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>"
        let body = (0 ..< 300).map { Self.p("Line \($0) " + ($0 % 3 == 0 ? Self.words : ""), $0 == 120 || $0 == 200 ? landscape : "") }.joined()
        let doc = try document(body)
        edit(doc, 2, insert: Self.grow, "section breaks")
        edit(doc, 150, insert: Self.grow, "between section breaks")
    }

    /// The flow grid: values on it sum exactly, so a tail moved by a change is the tail a full pass sums.
    func testTheFlowGridSumsExactly() {
        let xs = [0.1, 16.397066753357, 18.398399353027344 / 3, 1.0 / 3, 99278.27642005558]
        let q = xs.map(RichLayout._q)
        for v in q { XCTAssertTrue(RichLayout._onGrid(v)) }
        XCTAssertFalse(RichLayout._onGrid(0.1), "0.1 is not on the grid")
        XCTAssertFalse(RichLayout._onGrid(0x1p25), "and nothing past 2^24 px")
        var a = 0.0, b = q[1]
        for v in q { a += v; b += v }
        XCTAssertEqual(b - q[1], a, "a sum moved by a value is the sum and the value, exactly")
        XCTAssertEqual((q[0] + q[1]) + q[2], q[0] + (q[1] + q[2]), "in any order")
    }
}
