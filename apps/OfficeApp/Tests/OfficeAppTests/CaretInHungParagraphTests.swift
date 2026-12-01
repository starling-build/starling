// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// Drawn with the faces this app ships and no others (OFFICE_FONT_SOURCE=bundled, which every harness pins), a paragraph
/// whose text span has no style of its own (a document's first paragraph with a hanging indent is one) used to stop the
/// app on `getFullHeightForCaret`: it read the first box of a one-space template paragraph, and that template, drawn
/// with a default face nothing ships, had none. Opened in Writer under the bundled faces, such a docx died at its first paint.
final class CaretInHungParagraphTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
    }

    func testACaretHeightComesFromTheTemplateThenTheStrutThenZero() {
        let strut = Flutter.StrutStyle(fontFamily: "Carlito", fontSize: 16, height: 1.4, forceStrutHeight: true)
        XCTAssertEqual(TextPainter.caretHeight(templateBox: Rect.fromLTWH(0, 0, 5, 19), strut: strut), 19)
        // No box: the template shaped nothing, and the app used to stop on its force-unwrap.
        XCTAssertEqual(TextPainter.caretHeight(templateBox: nil, strut: strut), 16 * 1.4, accuracy: 1e-9)
        XCTAssertEqual(TextPainter.caretHeight(templateBox: nil, strut: nil), 0)
    }

    /// A root span with no style of its own, its text in a styled child (how Slides' and Writer's paragraphs reach the
    /// painter): the one-space template was drawn with a default face nothing ships, shaped no line, and the caret at
    /// the end of the text read its baseline (a debug assert in `_computeCaretMetrics`, a force-unwrap in release). The
    /// first styled child's style now draws the template, so the caret ends the text at the text's own height.
    func testACaretAtTheEndOfTextInAStyleLessRootSpanStandsAtTheTextsHeight() {
        let style = Flutter.TextStyle(fontSize: 20, fontFamily: OfficeFonts.serif)
        let painter = TextPainter(text: TextSpan(children: [TextSpan(text: "Hi", style: style)]), textDirection: .ltr)
        painter.layout(minWidth: 0, maxWidth: 300)
        XCTAssertGreaterThan(painter.preferredLineHeight, 0, "the template shaped a line")
        let end = painter.getOffsetForCaret(TextPosition(offset: 2), Rect.fromLTWH(0, 0, 2, painter.preferredLineHeight))
        let start = painter.getOffsetForCaret(TextPosition(offset: 0), Rect.fromLTWH(0, 0, 2, painter.preferredLineHeight))
        XCTAssertEqual(end.dx, painter.width, accuracy: 0.6, "the caret ends the text")
        XCTAssertEqual(end.dy, start.dy, accuracy: 0.01, "on the same line as its start")
        let h = painter.getFullHeightForCaret(TextPosition(offset: 2), Rect.fromLTWH(0, 0, 2, painter.preferredLineHeight))
        XCTAssertEqual(h, painter.height, accuracy: 0.6, "the caret is as tall as the line")
    }
}
