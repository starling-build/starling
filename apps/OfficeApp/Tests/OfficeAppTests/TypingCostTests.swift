// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
@testable import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// W-PERF-21: what a key costs in an autofit table, without changing a pixel. A single-line cell set centred or to the
/// right keeps its painter when the columns move (it moves across with its box), its painter laid out again by the
/// engine rather than moved; the strut a styled span asks for is kept per span; a style's font names are passed to the
/// engine from one buffer while the next style names the same ones.
final class TypingCostTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    private static let filler = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor"

    /// An autofit table: a short label a row, a short figure set centred or to the right, and a long text.
    private func document(rows: Int = 40, _ alignment: ParagraphAlignment) -> RichDocument {
        var paragraphs: [RichParagraph] = []
        for r in 0 ..< rows {
            var a = RichParagraph(text: "Item \(r)")
            a.cell = CellRef(table: "t", row: r, column: 0)
            var b = RichParagraph(text: "\(r * 7)")
            b.style.alignment = alignment
            b.cell = CellRef(table: "t", row: r, column: 1)
            var c = RichParagraph(text: "\(r) " + Self.filler)
            c.cell = CellRef(table: "t", row: r, column: 2)
            paragraphs += [a, b, c]
        }
        paragraphs.append(RichParagraph(text: "After"))
        var doc = RichDocument(paragraphs: paragraphs)
        var style = TableStyle()
        style.contentFit = true
        style.autoCellWidths = true
        doc.tableStyles = ["t": style]
        doc.tableColumns = ["t": [60, 60, 348]]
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

    private func keepsCentredAndRightCells(_ alignment: ParagraphAlignment) {
        let theme = theme()
        let c = RichDocumentController(document: document(alignment))
        let l = layout(c.document, theme)
        let figures = stride(from: 4, to: c.document.paragraphs.count - 1, by: 3).map { $0 }
        let had = figures.map { l._painters[$0].map(ObjectIdentifier.init) }
        let colWas = l._cells[4]?.colWidth
        c.moveTo(RichPosition(paragraph: 1, offset: 1), extend: false)
        c.insertText("234567890")
        l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
        l.ensureLaidOut(c.document)
        XCTAssertNotEqual(l._cells[4]?.colWidth, colWas, "the key widened the figures' column (else nothing is proven)")
        let kept = zip(figures, had).filter { i, was in was != nil && l._painters[i].map(ObjectIdentifier.init) == was }
        XCTAssertEqual(kept.count, figures.count, "\(alignment): every one-line figure keeps its painter")
        let fresh = layout(c.document, theme)
        XCTAssertEqual(l.pageCount, fresh.pageCount)
        XCTAssertTrue(l.pieces == fresh.pieces, "\(alignment): and the pages are the ones a fresh layout sets")
        for i in figures {
            XCTAssertEqual(l._textLeft[i], fresh._textLeft[i], "paragraph \(i)")
            let a = l._painters[i]!.computeLineMetrics(), b = fresh._painters[i]!.computeLineMetrics()
            XCTAssertEqual(a.map(\.left), b.map(\.left), "paragraph \(i): set where a fresh layout sets it")
            XCTAssertEqual(a.map(\.width), b.map(\.width), "paragraph \(i)")
        }
    }

    func testCentredCellsKeepTheirPaintersWhenTheColumnsMove() { keepsCentredAndRightCells(.center) }

    func testRightSetCellsKeepTheirPaintersWhenTheColumnsMove() { keepsCentredAndRightCells(.right) }

    /// A painter's `layoutAfresh` at a new width sets its line exactly where a new painter does; `layout` moves the
    /// old line across instead, which may differ in the last float bit (zh-9ef811c8: 24.500666 against 24.500668).
    func testLayoutAfreshSetsTheLineAsANewPainterDoes() {
        let span = TextSpan(text: "中文 centred 123", style: TextStyle(fontSize: 10.5, fontFamily: OfficeFonts.defaultFamily))
        let p = TextPainter(text: span, textAlign: .center, textDirection: .ltr)
        p.layout(minWidth: 101.3, maxWidth: 101.3)
        for w in [137.77, 49.001, 210.333] {
            p.layoutAfresh(minWidth: w, maxWidth: w)
            let q = TextPainter(text: span, textAlign: .center, textDirection: .ltr)
            q.layout(minWidth: w, maxWidth: w)
            XCTAssertEqual(p.computeLineMetrics().map { $0.left }, q.computeLineMetrics().map { $0.left }, "width \(w)")
            XCTAssertEqual(p.width, q.width)
        }
    }

    func testAStrutIsAskedOnceASpan() {
        let theme = theme()
        let l = layout(document(rows: 2, .center), theme)
        let span = TextSpan(text: "x", style: TextStyle(fontSize: 12, height: 1.5, fontFamily: OfficeFonts.defaultFamily))
        l._strutMemo.removeAll()
        let a = l._strut(span), b = l._strut(span, tallest: true)
        XCTAssertNotNil(l._strutMemo[ObjectIdentifier(span)], "the answer is kept for the span")
        XCTAssertEqual(l._strutMemo[ObjectIdentifier(span)]?.answers.count, 2, "one per flag set")
        XCTAssertEqual(a, l._strutFresh(span))
        XCTAssertEqual(b, l._strutFresh(span, tallest: true))
        XCTAssertEqual(l._strut(span), a, "and given back as asked afresh")
    }

    /// W-PERF-23: an autofit table whose third column holds paragraphs of several lines, each set by `edit`.
    private func multiLineDocument(rows: Int = 30, legacy: Bool = false, _ edit: (inout RichParagraph, Int) -> Void) -> RichDocument {
        var paragraphs: [RichParagraph] = []
        for r in 0 ..< rows {
            var a = RichParagraph(text: "Item \(r)")
            a.cell = CellRef(table: "t", row: r, column: 0)
            var b = RichParagraph(text: "\(r * 7)")
            b.cell = CellRef(table: "t", row: r, column: 1)
            var c = RichParagraph(text: "\(r) " + Self.filler + " " + Self.filler)
            c.cell = CellRef(table: "t", row: r, column: 2)
            edit(&c, r)
            paragraphs += [a, b, c]
        }
        paragraphs.append(RichParagraph(text: "After"))
        var doc = RichDocument(paragraphs: paragraphs)
        var style = TableStyle()
        style.contentFit = true
        style.autoCellWidths = true
        doc.tableStyles = ["t": style]
        doc.tableColumns = ["t": [60, 60, 348]]
        doc.compatibilityMode = legacy ? 14 : 15
        return doc
    }

    private func retext(_ p: inout RichParagraph, _ text: String) {
        var q = RichParagraph(text: text)
        q.cell = p.cell
        p = q
    }

    /// What a paragraph's lines are: where each starts, and each one's box.
    private func lineSig(_ l: RichLayout, _ i: Int, _ n: Int) -> String {
        guard let p = l._painters[i] else { return "none" }
        let m = p.computeLineMetrics().map { "\($0.left) \($0.width) \($0.baseline) \($0.height)" }
        return "\(l._lineStarts(p, l._map(i), count: n)) \(m) \(l._textLeft[i]) \(l._textWidth[i]) \(p.width)"
    }

    /// Types into the first column `keys` times; each key moves the columns. Returns how many of the third column's
    /// paragraphs of more than one line kept their painters over the keys, checking after every key that every
    /// paragraph's lines are the ones a fresh layout sets.
    @discardableResult
    private func typeAndCompare(_ doc: RichDocument, keys: Int = 6, file: StaticString = #filePath, line: UInt = #line) -> (kept: Int, multi: Int) {
        let theme = theme()
        let c = RichDocumentController(document: doc)
        let l = layout(c.document, theme)
        let texts = stride(from: 2, to: c.document.paragraphs.count - 1, by: 3).map { $0 }
        var kept = 0, multi = 0
        c.moveTo(RichPosition(paragraph: 0, offset: 1), extend: false)
        for k in 0 ..< keys {
            // (Held, so a painter disposed of cannot leave its address to the new one.)
            let had = texts.map { l._painters[$0] }
            let lines = texts.map { l._painters[$0]?.computeLineMetrics().count ?? 0 }
            let colWas = l._cells[2]?.colWidth
            c.insertText("W")
            l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
            l.ensureLaidOut(c.document)
            XCTAssertNotEqual(l._cells[2]?.colWidth, colWas, "key \(k) moved the third column (else nothing is proven)", file: file, line: line)
            for (j, i) in texts.enumerated() where lines[j] > 1 {
                multi += 1
                if let was = had[j], l._painters[i] === was, !l._deferred.contains(i) { kept += 1 }
            }
            l.settle(c.document)
            let fresh = layout(c.document, theme)
            XCTAssertTrue(l.pieces == fresh.pieces, "key \(k): the pages are the ones a fresh layout sets", file: file, line: line)
            for i in 0 ..< c.document.paragraphs.count {
                let n = c.document.paragraphs[i].text.utf16.count
                XCTAssertEqual(lineSig(l, i, n), lineSig(fresh, i, n), "key \(k) paragraph \(i)", file: file, line: line)
            }
        }
        return (kept, multi)
    }

    func testCellsOfSeveralLinesKeepTheirPaintersWhenTheirLinesHold() {
        let r = typeAndCompare(multiLineDocument { _, _ in })
        XCTAssertGreaterThan(r.multi, 0)
        XCTAssertGreaterThan(r.kept, 0, "cells whose lines hold the column's move keep their painters: \(r)")
    }

    func testChineseCellsOfSeveralLinesMatchAFreshLayout() {
        let text = "根据有关规定，现将本年度工作安排如下：一、加强组织领导（含2026年计划），二、完善制度建设；三、落实责任分工。"
        let r = typeAndCompare(multiLineDocument { p, k in retext(&p, "\(k)" + text + text) })
        XCTAssertGreaterThan(r.multi, 0)
    }

    func testCompressedMarksOfSeveralLinesMatchAFreshLayout() {
        // (Before 2013's layout every paragraph's line ends are fitted: a mark squeezed to take one more character may
        // do so at one width and not the next though the engine breaks the same: `_fitEastAsianLines` is asked again.)
        let text = "根据有关规定，现将本年度工作安排如下：一、加强组织领导，二、完善制度建设；三、落实责任分工。"
        var doc = multiLineDocument(legacy: true) { p, k in retext(&p, String(repeating: "，", count: k % 4) + text + text) }
        doc.characterSpacingControl = "compressPunctuation"
        doc.usesEastAsianLayout = true
        typeAndCompare(doc)
    }

    func testAFirstLineIndentIsLaidOutAgain() {
        let r = typeAndCompare(multiLineDocument { p, _ in p.style.firstLineIndent = 21 })
        XCTAssertEqual(r.kept, 0, "a first line set in by its indent is decided against the width")
    }

    func testUnderlinedSpacesAreLaidOutAgain() {
        var doc = multiLineDocument { p, _ in p.runs = p.runs.map { var r = $0; r.style.underline = true; return r } }
        doc.underlinesTrailingSpaces = true
        XCTAssertEqual(typeAndCompare(doc).kept, 0, "underlined spaces are held against the width")
    }

    func testKoreanCellsAreLaidOutAgain() {
        let r = typeAndCompare(multiLineDocument { p, k in retext(&p, "\(k) 한국어 문장을 여러 줄로 나누어 표시합니다 그리고 다시 한 번 더 이어서 씁니다 마지막 줄입니다") })
        XCTAssertEqual(r.kept, 0, "Korean word-wrap passes are decided against the width")
    }

    func testJustifiedCellsAreLaidOutAgain() {
        let r = typeAndCompare(multiLineDocument { p, _ in p.style.alignment = .justify })
        XCTAssertEqual(r.kept, 0)
    }

    /// W-PERF-24: body text, then a table whose first column is a turned cell merged down three rows at a time (a
    /// cell's text running down it, as zh-0cd7bbaf's and zh-b4d36718's), long enough to run over pages.
    private func turnedDocument(rows: Int = 60, span: Int = 3, fit: Bool = false) -> RichDocument {
        var ps = [RichParagraph(text: "Before the table.")]
        let text = "根据有关规定现将本年度工作安排如下加强组织领导完善制度建设落实责任分工"
        for r in 0 ..< rows {
            if r % span == 0 {
                var m = RichParagraph(text: "\(r)" + text)
                m.cell = CellRef(table: "t", row: r, column: 0)
                m.cell?.rowSpan = min(span, rows - r)
                m.cell?.textDirection = .down
                m.cell?.uprightIdeographs = true
                ps.append(m)
            }
            var p = RichParagraph(text: "Row \(r) " + Self.filler)
            p.cell = CellRef(table: "t", row: r, column: 1)
            ps.append(p)
        }
        ps.append(RichParagraph(text: "After the table."))
        var doc = RichDocument(paragraphs: ps)
        doc.tableColumns["t"] = [40, 200]
        if fit {
            var style = TableStyle()
            style.contentFit = true
            style.autoCellWidths = true
            doc.tableStyles = ["t": style]
        }
        doc.compatibilityMode = 15
        return doc
    }

    /// Types `text` at the end of paragraph `at`, `keys` times, and checks after every key, once the layout settles,
    /// that the pages and every paragraph's lines are the ones a fresh layout sets.
    private func typeAndCompareAll(_ doc: RichDocument, at: Int, _ text: String, keys: Int = 8, file: StaticString = #filePath, line: UInt = #line) {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        let theme = theme()
        let c = RichDocumentController(document: doc)
        let l = layout(c.document, theme)
        for k in 0 ..< keys {
            c.moveTo(RichPosition(paragraph: at, offset: c.document.paragraphs[at].text.utf16.count), extend: false)
            c.insertText(text)
            l.apply(c.drainChanges(), paragraphCount: c.document.paragraphs.count)
            l.ensureLaidOut(c.document)
            l.settle(c.document)
            let fresh = layout(c.document, theme)
            XCTAssertTrue(l.pieces == fresh.pieces, "key \(k): the pages are the ones a fresh layout sets", file: file, line: line)
            for i in 0 ..< c.document.paragraphs.count {
                let n = c.document.paragraphs[i].text.utf16.count
                XCTAssertEqual(lineSig(l, i, n), lineSig(fresh, i, n), "key \(k) paragraph \(i)", file: file, line: line)
            }
        }
    }

    func testATurnedMergedCellMatchesAFreshLayoutWhenItsRowsGrow() {
        // (Its rows grow under it: the length placement sets the turned text is the one pagination goes back to.)
        typeAndCompareAll(turnedDocument(), at: 3, " grows the row by more words", keys: 6)
    }

    func testATurnedMergedCellMatchesAFreshLayoutWhenItsRowsMoveOverAPage() {
        // (An autofit table whose first row grows, so the rows a page parts move; a cell wrapped to the part of its
        // rows on one page is set back whole when its rows no longer part, though the table is not placed again.)
        for span in [4, 8] {
            typeAndCompareAll(turnedDocument(span: span, fit: true), at: 2, " more words in the row, line after line of them " + Self.filler, keys: 12)
        }
    }

    func testFontNamesArePassedAsCStrings() {
        let names = _FamilyNames("Calibri", ["微软雅黑", "", "Noto Sans"])
        XCTAssertEqual(names.count, 4)
        let got: [String] = names.withPointers { p in (0 ..< 4).map { String(cString: p![$0]!) } }
        XCTAssertEqual(got, ["Calibri", "微软雅黑", "", "Noto Sans"])
        XCTAssertTrue(_FamilyNames(nil, nil).withPointers { $0 == nil }, "none: no array, as before")
        XCTAssertEqual(_FamilyNames(nil, ["A"]).withPointers { String(cString: $0![0]!) }, "A")
    }
}
