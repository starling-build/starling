// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// A site's contents take their page numbers from the page view's own finished layout (RichEditable.onLaidOut), not
/// from a second layout of the whole document made before the first page shows (R-WEB-5: 1.3 s of a 2.2 s open).
final class RichEditableLaidOutTests: XCTestCase {
    private func settle(_ ui: WidgetTester) {
        for _ in 0 ..< 40 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func theme() -> RichTextTheme {
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        theme.wordRules = true
        return theme
    }

    private func longDocument() -> RichDocument {
        var paragraphs: [RichParagraph] = []
        for i in 0 ..< 60 { paragraphs.append(RichParagraph(text: "Paragraph \(i): " + String(repeating: "words in a line ", count: 40))) }
        return RichDocument(paragraphs: paragraphs)
    }

    func testThePageViewHandsOverItsFinishedLayoutOnceWithTheHeadingsPages() throws {
        let c = RichDocumentController(document: longDocument())
        c.readOnly = true
        var calls: [(paged: Bool, first: Int?, last: Int?)] = []
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(
                                            controller: c, theme: theme(), autofocus: false, pageSetup: PageSetup.letter,
                                            onLaidOut: { layout in calls.append((layout.isPaged, layout.pageNumber(ofParagraph: 0), layout.pageNumber(ofParagraph: 59))) })),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        XCTAssertEqual(calls.count, 1, "once, not on every frame")
        let call = try XCTUnwrap(calls.first)
        XCTAssertTrue(call.paged)
        XCTAssertEqual(call.first, 1)
        XCTAssertGreaterThan(try XCTUnwrap(call.last), 1, "a late paragraph is on a later page")
    }

    func testALoadHandsOverTheLayoutAgain() {
        let c = RichDocumentController(document: longDocument())
        c.readOnly = true
        var calls = 0
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(
                                            controller: c, theme: theme(), autofocus: false, pageSetup: PageSetup.letter, onLaidOut: { _ in calls += 1 })),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        c.load(longDocument())
        settle(ui)
        XCTAssertEqual(calls, 2, "the next page's layout is handed over too")
    }
}
