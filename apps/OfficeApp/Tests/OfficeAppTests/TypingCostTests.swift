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

    func testFontNamesArePassedAsCStrings() {
        let names = _FamilyNames("Calibri", ["微软雅黑", "", "Noto Sans"])
        XCTAssertEqual(names.count, 4)
        let got: [String] = names.withPointers { p in (0 ..< 4).map { String(cString: p![$0]!) } }
        XCTAssertEqual(got, ["Calibri", "微软雅黑", "", "Noto Sans"])
        XCTAssertTrue(_FamilyNames(nil, nil).withPointers { $0 == nil }, "none: no array, as before")
        XCTAssertEqual(_FamilyNames(nil, ["A"]).withPointers { String(cString: $0![0]!) }, "A")
    }
}
