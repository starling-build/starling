// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// Tab stops in Slides: a paragraph's stops, set from the Paragraph dialog's Tabs page, reach the file as `a:tabLst`
/// (centre, right, decimal and left kinds, in EMU from the text's left edge) and read back.
final class SlideTabStopsTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func shell() -> (WidgetTester, DeckController) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        let deck = ui.state(SlidesShellState.self)!.session.deck!
        deck.slides[deck.current].shapes.removeAll()
        return (ui, deck)
    }

    private func slideXML(_ data: Data) throws -> String {
        String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
    }

    func testTabStopsOfANewBoxAreSaved() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 400, 100))
        let c = try XCTUnwrap(b.text)
        c.load(RichDocument(paragraphs: [RichParagraph(text: "a\tb\tc")]))
        c.selectAll()
        c.setParagraphFormat(RichDocumentController.ParagraphFormat(tabStops: [
            TabStop(position: 72, alignment: .left), TabStop(position: 144, alignment: .center),
            TabStop(position: 216, alignment: .right), TabStop(position: 288, alignment: .decimal)]))
        let xml = try slideXML(try Pptx.write(deck))
        XCTAssertTrue(xml.containsSubstring("<a:tabLst><a:tab pos=\"914400\" algn=\"l\"/><a:tab pos=\"1828800\" algn=\"ctr\"/>"
                                            + "<a:tab pos=\"2743200\" algn=\"r\"/><a:tab pos=\"3657600\" algn=\"dec\"/></a:tabLst>"), xml)
    }

    func testTabStopsSurviveASaveAndReload() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let b = deck.addTextBox(at: Rect.fromLTWH(50, 50, 400, 100))
        let c = try XCTUnwrap(b.text)
        c.load(RichDocument(paragraphs: [RichParagraph(text: "a\tb")]))
        c.selectAll()
        c.setParagraphFormat(RichDocumentController.ParagraphFormat(tabStops: [TabStop(position: 100, alignment: .right)]))
        let data = try Pptx.write(deck)
        let (state, theme, pkg) = try Pptx.read(data)
        let back = DeckController(); back.load(state, theme: theme, package: pkg)
        let shape = try XCTUnwrap(back.slides[0].shapes.first)
        let stops = shape.text?.document.paragraphs.first?.style.tabStops
        XCTAssertEqual(stops?.map(\.position), [100])
        XCTAssertEqual(stops?.map(\.alignment), [.right])
        // And a second save of the reloaded deck keeps them.
        let again = try slideXML(try Pptx.write(back)); XCTAssertTrue(again.containsSubstring("pos=\"1270000\"") && again.containsSubstring("<a:tabLst>"), again)
    }
}
