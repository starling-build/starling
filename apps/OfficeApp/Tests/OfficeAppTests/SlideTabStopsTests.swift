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

    /// A deck for PowerPoint to print against ours (TABS_SAMPLE=<path>): a line of each kind of stop, and a bullet paragraph.
    func testTabStopsSample() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        let kinds: [(String, TabStop.Alignment)] = [("Left", .left), ("Center", .center), ("Right", .right), ("Decimal", .decimal)]
        for (i, (name, align)) in kinds.enumerated() {
            let b = deck.addTextBox(at: Rect.fromLTWH(40, 30 + Double(i) * 100, 880, 80))
            let c = try XCTUnwrap(b.text)
            c.load(RichDocument(paragraphs: [RichParagraph(text: "\(name)\t12.5\t1234.56\tend"), RichParagraph(text: "x\t3.14159\t42.0\ty")]))
            b.frame = Rect.fromLTWH(40, 30 + Double(i) * 100, 880, 80)
            b.outline = Color(0xFF7F7F7F); b.outlineWidth = 0.75
            c.selectAll()
            c.setParagraphFormat(RichDocumentController.ParagraphFormat(tabStops: [
                TabStop(position: 150, alignment: align), TabStop(position: 400, alignment: align), TabStop(position: 650, alignment: .left)]))
        }
        if let path = ProcessInfo.processInfo.environment["TABS_SAMPLE"] { try Pptx.write(deck).write(to: URL(fileURLWithPath: path)) }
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

    /// View > Ruler with a text box in edit: the ruler's top band is that box's text ruler; a click on it adds a tab stop.
    func testTheRulerTakesTabStopsWhileATextBoxIsEdited() throws {
        let (ui, deck) = shell()
        defer { ui.dispose() }
        deck.setShowRuler(true)
        let b = deck.addTextBox(at: Rect.fromLTWH(0, 0, deck.slideSize.width, deck.slideSize.height))
        let c = try XCTUnwrap(b.text)
        c.load(RichDocument(paragraphs: [RichParagraph(text: "a\tb")]))
        b.frame = Rect.fromLTWH(0, 0, deck.slideSize.width, deck.slideSize.height)
        deck.selectShapes([])
        ui.pump()
        XCTAssertFalse(ui.has(id: "ruler"), "no text ruler until a box is edited")
        deck.selectShapes([b])
        ui.pump()
        ui.tap(at: try XCTUnwrap(ui.centre(id: "shape \(b.id)")))
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(ui.has(id: "ruler"), "the box's text ruler is up")
        let at = try XCTUnwrap(ui.centre(id: "ruler"))
        ui.tap(at: at)
        ui.pump()
        XCTAssertEqual(c.currentParagraphStyle.tabStops.count, 1)
        XCTAssertEqual(c.currentParagraphStyle.tabStops.first?.alignment, .left)
    }
}
