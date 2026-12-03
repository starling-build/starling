// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// R-WEB-8: a post read as flow (a phone) has no page, so a title page's space above and a contents list's page numbers
/// mean nothing there.
final class SiteFlowViewTests: XCTestCase {
    private func contentsEntry() -> RichParagraph {
        var p = RichParagraph(text: "1. Goal\t4")
        var link = CharStyle.plain
        link.link = "#_Toc1"
        var number = link
        number.field = "PAGEREF _Toc1 \\h"
        p.runs = [Run(length: 8, style: link), Run(length: 1, style: number)]
        p.style.named = "TOC1"
        p.style.contentsStart = "TOC \\o \"1-2\" \\h"
        return p
    }

    func testAContentsEntrysPageNumberAndTheTabBeforeItAreHiddenAndTheTextStays() {
        let q = SiteFlowView.hidingPageNumber(contentsEntry())
        XCTAssertEqual(q.text, "1. Goal\t4", "hidden text stays in the document")
        XCTAssertEqual(q.runs.map(\.length), [7, 1, 1])
        XCTAssertEqual(q.runs.map(\.style.hidden), [false, true, true], "the title shows; the tab and the number do not")
        XCTAssertEqual(q.runs.map(\.length).reduce(0, +), q.text.utf16.count)
        XCTAssertEqual(q.runs[0].style.link, "#_Toc1", "the entry still follows its link")
    }

    func testOnlyAContentsEntryIsChanged() {
        var body = RichParagraph(text: "Page 4 is where it ends.")
        body.runs[0].style.field = "PAGEREF x"   // (a PAGEREF in running text is not a contents entry)
        let out = SiteFlowView.hidingPageNumbers([body, contentsEntry()])
        XCTAssertEqual(out[0], body)
        XCTAssertNotEqual(out[1], contentsEntry())
    }

    func testFlowDropsTheSpaceAboveTheFirstParagraphOnly() {
        var doc = RichDocument()
        var title = RichParagraph(text: "Title")
        title.style.spaceBefore = 160
        var second = RichParagraph(text: "Second")
        second.style.spaceBefore = 20
        doc.paragraphs = [title, second]
        func heightOf(dropping: Bool) -> Double {
            let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
            theme.fontFamilyResolver = OfficeFonts.substitute
            theme.faceResolver = OfficeFonts.face
            theme.flowDropsLeadingSpace = dropping
            let layout = RichLayout(theme: theme, paragraphCount: doc.paragraphs.count)
            layout.width = 360
            layout.ensureLaidOut(doc)
            return layout.totalHeight
        }
        let kept = heightOf(dropping: false), dropped = heightOf(dropping: true)
        XCTAssertEqual(kept - dropped, 160 * RichTextTheme(fontFamily: "x").pixelsPerPoint, accuracy: 1.5,
                       "the 160pt above the title is gone, the 20pt above the second paragraph stays")
    }

    func testTheReaderLeavesRoomForThePagesMastheadAndFooterOverTheCanvas() {
        let saved = hostPageInset
        defer { hostPageInset = saved }
        hostPageInset = { $0 == 0 ? 140 : 48 }
        XCTAssertEqual(SiteShellState.pageInsets().top, 140)
        XCTAssertEqual(SiteShellState.pageInsets().bottom, 48)
        hostPageInset = nil
        XCTAssertEqual(SiteShellState.pageInsets().top, 0, "a host with no page around the app leaves none")
    }

    func testAPinchKeepsThePointUnderTheFingersAndNeverLeavesTheScreen() {
        let screen = Size(400, 800), pixels = Size(1600, 800)   // a wide picture: fits 400 x 200
        let start = SitePictureView()
        XCTAssertEqual(start.rect(pixels: pixels, screen: screen), Rect.fromLTWH(0, 300, 400, 200))
        let focal = Offset(300, 400)
        // The picture point under the fingers before: (300, 400) is 3/4 along, half down.
        let zoomed = start.pinched(from: start, factor: 4, focal: focal, drag: Offset(0, 0), pixels: pixels, screen: screen)
        XCTAssertEqual(zoomed.scale, 4)
        let r = zoomed.rect(pixels: pixels, screen: screen)
        XCTAssertEqual(r.left + r.width * 0.75, 300, accuracy: 0.5, "the point under the fingers stays under them")
        XCTAssertEqual(r.top + r.height * 0.5, 400, accuracy: 0.5)
        // Dragged far off: stopped at the edge, the picture still covers the screen across.
        let flung = zoomed.pinched(from: zoomed, factor: 1, focal: focal, drag: Offset(9000, 9000), pixels: pixels, screen: screen)
        let f = flung.rect(pixels: pixels, screen: screen)
        XCTAssertEqual(f.left, 0, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(f.right, 400)
        XCTAssertEqual(f.top + f.height / 2, 400, accuracy: 0.5, "a picture shorter than the screen stays centred up and down")
        // Pinched back in, it is the fit again, in the middle.
        let back = zoomed.pinched(from: zoomed, factor: 0.01, focal: focal, drag: Offset(50, 50), pixels: pixels, screen: screen)
        XCTAssertEqual(back.scale, 1)
        XCTAssertEqual(back.rect(pixels: pixels, screen: screen), start.rect(pixels: pixels, screen: screen))
    }

    func testAPhoneHeldSidewaysIsSlimFromTheStartAndAWideShortScreenIsNotAPhoneUpright() {
        XCTAssertFalse(SiteShellState.isSlim(scrolledIn: false, width: 402, height: 714), "upright: the header until it is scrolled in")
        XCTAssertTrue(SiteShellState.isSlim(scrolledIn: true, width: 402, height: 714))
        XCTAssertTrue(SiteShellState.isSlim(scrolledIn: false, width: 750, height: 338), "sideways: 338 points high, slim at once")
        XCTAssertFalse(SiteShellState.isSlim(scrolledIn: true, width: 1180, height: 820), "an iPad is not a phone")
        XCTAssertFalse(SiteShellState.isPhone(width: 1280, height: 720))
    }

    func testTheViewerLaysAnObjectWithNoBytesOutAtItsOwnSizeAndClosesOnATapAtTheFit() throws {
        // A drawing, as a published page has it: markup only, no picture bytes (the layout draws it).
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        var image = ImageAttachment(data: Data(), width: 300, height: 200, name: "w:drawing")
        image.sourceXML = "<w:drawing xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>"
        var closed = 0
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SitePictureViewer(image: image, theme: theme, onClose: { closed += 1 }), title: "Test"),
                              size: Size(360, 640))
        defer { ui.dispose() }
        ui.pump()
        let element = try XCTUnwrap(ui.elements().first { $0.widget is SitePictureViewer })
        let state = try XCTUnwrap((element as? StatefulElement)?.state as? SitePictureViewerState)
        XCTAssertEqual(state.contentSize.width, 300 * theme.pixelsPerPoint, accuracy: 0.5)
        XCTAssertGreaterThan(state.contentSize.height, 100, "the drawing's own height, not an empty box")
        ui.tap(at: Offset(180, 320))
        XCTAssertEqual(closed, 1, "a tap with the picture at its fit leaves the viewer")
    }

    func testADrawingThatCarriesTextIsAPictureTheReaderOpens() throws {
        // A published diagram is a w:drawing with markup and its own text (a text box), and no bytes.
        var image = ImageAttachment(data: Data(), width: 300, height: 200, name: "w:drawing")
        image.sourceXML = "<w:drawing xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><wp:inline xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\"/></w:drawing>"
        image.textBox = RichTextBox(paragraphs: [RichParagraph(text: "A box")])
        var doc = RichDocument()
        var p = RichParagraph(text: "")
        p.image = image
        doc.paragraphs = [RichParagraph(text: "Before"), p, RichParagraph(text: "After")]
        let c = RichDocumentController(document: doc)
        c.readOnly = true
        var opened: ImageAttachment?
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 360, height: 600, child: RichEditable(
                                            controller: c, theme: theme, autofocus: false, onPictureActivate: { opened = $0 })),
                                        title: "Test"), size: Size(360, 640))
        defer { ui.dispose() }
        for _ in 0 ..< 60 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.003)) }
        let element = try XCTUnwrap(ui.elements().first { ($0.widget as? RichEditable)?.controller === c })
        let state = try XCTUnwrap((element as? StatefulElement)?.state as? RichEditableState)
        // Somewhere down the column the drawing stands: some point of a coarse grid hits it, and the first line (text) does not.
        var found = false
        for y in stride(from: 20.0, to: 600.0, by: 10.0) where state._picture(at: Offset(180, y)) != nil { found = true }
        XCTAssertTrue(found, "the drawing with text is a picture to open")
        XCTAssertNil(state._picture(at: Offset(30, 8)), "text is not")
        _ = opened
    }
}
