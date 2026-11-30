// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
@testable import OfficeText
@testable import OfficeApp

/// A percentage-wide table's autofit asks each cell's narrowest under the content-fit parting at every layout, and typing
/// lays out at every key: it was measured afresh each time (12% of the corpus's typing, W-PERF-15). It is kept now, like
/// the plain narrowest, until the cell's paragraph changes.
final class ContentFitCacheTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    func testAContentFitNarrowestIsKeptUntilItsParagraphChanges() {
        let was = RichTextTheme.wordWindowsPages
        RichTextTheme.wordWindowsPages = true
        defer { RichTextTheme.wordWindowsPages = was }
        var p = RichParagraph(text: "Quarterly totals by region")
        p.cell = CellRef(table: "t", row: 0, column: 0)
        var doc = RichDocument(paragraphs: [p, RichParagraph(text: "")])
        var ts = TableStyle()
        ts.widthPercent = 100
        doc.tableStyles = ["t": ts]
        doc.tableColumns = ["t": [200]]
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        theme.wordRules = true
        let l = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
        l.width = 450 * theme.pixelsPerPoint
        l.apply([.all], paragraphCount: doc.paragraphs.count)
        let m = l._minContent(0, doc.paragraphs[0], doc, contentFit: true)
        XCTAssertEqual(l._cellFitMins[0], m, "kept")
        XCTAssertEqual(l._minContent(0, doc.paragraphs[0], doc, contentFit: true), m)
        l.apply([.changed(0)], paragraphCount: doc.paragraphs.count)
        XCTAssertNil(l._cellFitMins[0], "the paragraph changed: measured again")
    }
}
