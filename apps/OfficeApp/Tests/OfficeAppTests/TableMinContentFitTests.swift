// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
@testable import OfficeText
@testable import OfficeApp

/// The autofit asks each cell's narrowest twice, plainly and to fit its content (`contentFit`). The second ask
/// changes the answer only in a cell of a percentage-width table (no compat mode, Word for Windows); anywhere else
/// it takes the first ask's answer, and must be the width a fresh measure gives.
final class TableMinContentFitTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    private func layout(_ text: String, percent: Bool) -> (RichLayout, RichDocument) {
        var p = RichParagraph(text: text)
        p.cell = CellRef(table: "t", row: 0, column: 0)
        var doc = RichDocument(paragraphs: [p, RichParagraph(text: "")])
        var style = TableStyle()
        if percent { style.widthPercent = 100 }
        doc.tableStyles = ["t": style]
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

    func testTheFitAskOutsideAPercentageTableIsTheFreshMeasure() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        for text in ["alpha\u{2014}beta gamma", "one-two three", "整理数据整理数据"] {
            // Asked to fit first (nothing cached yet), then plainly: both are what a fresh plain measure gives.
            let (fresh, doc) = layout(text, percent: false)
            let plain = fresh._minContent(0, doc.paragraphs[0], doc)
            let (l, _) = layout(text, percent: false)
            XCTAssertEqual(l._minContent(0, doc.paragraphs[0], doc, contentFit: true), plain, text)
            XCTAssertEqual(l._minContent(0, doc.paragraphs[0], doc), plain, text)
        }
    }

    func testTheFitAskInAPercentageTableStillMeasuresAfresh() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        // Ideographs part between any two plainly; fitting a percentage table's content keeps the run whole.
        let (l, doc) = layout("整理数据整理数据", percent: true)
        let plain = l._minContent(0, doc.paragraphs[0], doc)
        let fit = l._minContent(0, doc.paragraphs[0], doc, contentFit: true)
        XCTAssertGreaterThan(fit, plain + 1, "the fit ask measured afresh, not the cached plain answer")
        XCTAssertEqual(l._minContent(0, doc.paragraphs[0], doc), plain, "the fit ask leaves the plain answer cached")
    }
}
