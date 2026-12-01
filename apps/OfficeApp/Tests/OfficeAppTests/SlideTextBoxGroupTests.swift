import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// S-TX-2: the Home tab's Text Direction, Align Text and Columns menus act on the selected shape's text, one undo step each,
/// and the file says what PowerPoint says (`anchor`, `vert`, `numCol`, `spcCol`).
final class SlideTextBoxGroupTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func slides() throws -> (WidgetTester, DeckController, SlideShape) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        let box = try XCTUnwrap(deck.currentSlide.shapes.first { $0.text != nil && $0.picture == nil })
        deck.selectShapes([box])
        ui.tap(text: "Home"); ui.pump()
        return (ui, deck, box)
    }

    private func bodyPr(_ deck: DeckController) throws -> String {
        let data = try Pptx.write(deck)
        let slide = try XCTUnwrap(Zip.read(data).first { $0.name == "ppt/slides/slide1.xml" })
        let xml = String(decoding: slide.data, as: UTF8.self)
        let at = try XCTUnwrap(xml.rangeOfSubstring("<a:bodyPr"))
        let end = try XCTUnwrap(xml[at.lowerBound...].firstIndex(of: ">"))
        return String(xml[at.lowerBound ... end])
    }

    private func menu(_ ui: WidgetTester, _ tip: String, _ id: String) {
        XCTAssertTrue(ui.tap(tip: tip), tip); ui.pump()
        XCTAssertTrue(ui.tap(id: id), id); ui.pump()
    }

    func testAlignTextSetsTheAnchorAndOneUndoPutsItBack() throws {
        let (ui, deck, _) = try slides()
        defer { ui.dispose() }
        let was = try XCTUnwrap(deck.selectedTextOptions).anchor
        menu(ui, "Top, middle or bottom of the shape", "slides.textalign.bottom")
        XCTAssertEqual(deck.selectedTextOptions?.anchor, .bottom)
        var pr = try bodyPr(deck)
        XCTAssertTrue(pr.containsSubstring("anchor=\"b\""), pr)
        menu(ui, "Top, middle or bottom of the shape", "slides.textalign.middle")
        pr = try bodyPr(deck)
        XCTAssertTrue(pr.containsSubstring("anchor=\"ctr\""), pr)
        deck.undo(); deck.undo()
        deck.selectShapes([deck.currentSlide.shapes.first { $0.text != nil && $0.picture == nil }!])
        XCTAssertEqual(deck.selectedTextOptions?.anchor, was, "each choice is one undo step")
    }

    func testTextDirectionSavesPowerPointsVertValues() throws {
        let (ui, deck, _) = try slides()
        defer { ui.dispose() }
        for (id, dir, vert) in [("rotate90", DeckController.TextOptions.Direction.rotate90, "vert"), ("rotate270", .rotate270, "vert270"),
                                ("stacked", .stacked, "wordArtVert"), ("horizontal", .horizontal, "horz")] {
            menu(ui, "Direction of the text in the shape", "slides.textdir.\(id)")
            XCTAssertEqual(deck.selectedTextOptions?.direction, dir, id)
            let pr = try bodyPr(deck)
            XCTAssertTrue(pr.containsSubstring("vert=\"\(vert)\""), "\(id): \(pr)")
        }
    }

    /// PowerPoint's own text box with two columns: `numCol="2"` and no `spcCol` (its spacing is 0); a spacing the user sets is written.
    func testColumnsSaveNumColAndASpacingOnlyWhenSet() throws {
        let (ui, deck, _) = try slides()
        defer { ui.dispose() }
        menu(ui, "Columns in the shape", "slides.textcols.2")
        XCTAssertEqual(deck.selectedTextOptions?.columns, 2)
        var pr = try bodyPr(deck)
        XCTAssertTrue(pr.containsSubstring("numCol=\"2\""), pr)
        XCTAssertFalse(pr.containsSubstring("spcCol"), pr)
        var o = try XCTUnwrap(deck.selectedTextOptions)
        o.columnGap = 18
        deck.setTextOptions(o)
        pr = try bodyPr(deck)
        XCTAssertTrue(pr.containsSubstring("spcCol=\"228600\""), pr)
        menu(ui, "Columns in the shape", "slides.textcols.3")
        XCTAssertEqual(deck.selectedTextOptions?.columnGap, 18, "a spacing the box has stays")
        menu(ui, "Columns in the shape", "slides.textcols.1")
        pr = try bodyPr(deck)
        XCTAssertFalse(pr.containsSubstring("numCol"), pr)
    }

    func testTheMenusAreGreyWithNothingToActOn() throws {
        let (ui, deck, _) = try slides()
        defer { ui.dispose() }
        deck.selectShapes([]); ui.pump()
        XCTAssertNil(deck.selectedTextOptions)
        XCTAssertFalse(ui.has(id: "slides.textalign.top") && ui.tap(tip: "Top, middle or bottom of the shape"), "a greyed menu opens nothing")
        XCTAssertEqual(ui.overflowingFlexes(), 0)
    }
}

/// S-TX-2: AutoFit Options, the button at the lower left of a box whose text is taller than it.
final class SlideAutoFitOptionsTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func open() throws -> (WidgetTester, DeckController, SlideShape) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        deck.slides[deck.current].shapes.removeAll()
        let box = deck.addTextBox(at: Rect.fromLTWH(100, 100, 150, 40))
        var o = deck.textOptions(of: box)
        o.fit = .none
        deck.setTextOptions(o, on: [box])
        return (ui, deck, box)
    }

    func testABoxWithMoreTextThanItHoldsOffersAutoFitOptionsAndAFittingOneDoesNot() throws {
        let (ui, deck, box) = try open()
        defer { ui.dispose() }
        deck.selectShapes([box]); ui.pump()
        XCTAssertFalse(deck.textOverflows(box), "an empty box fits")
        XCTAssertFalse(ui.has(tip: "AutoFit Options"))
        let text = (0 ..< 12).map { _ in "A line of text that wraps in a narrow box" }.joined(separator: "\n")
        box.text?.load(RichDocument(paragraphs: text.split(separator: "\n").map { RichParagraph(text: String($0)) }))
        deck.setTextOptions({ var o = deck.textOptions(of: box); o.fit = .none; return o }(), on: [box])
        deck.selectShapes([]); deck.selectShapes([box]); ui.pump()
        XCTAssertTrue(deck.textOverflows(box), "twelve lines do not fit a 40 pt box with no autofit")
        XCTAssertTrue(ui.has(tip: "AutoFit Options"))
    }

    func testTheWaysToFitAreOneUndoStepEachAndSaveWhatPowerPointWrites() throws {
        let (ui, deck, box) = try open()
        defer { ui.dispose() }
        let text = (0 ..< 12).map { _ in "A line of text that wraps in a narrow box" }
        box.text?.load(RichDocument(paragraphs: text.map { RichParagraph(text: $0) }))
        deck.selectShapes([box]); ui.pump()
        deck.setTextOptions({ var o = deck.textOptions(of: box); o.fit = .shrink; return o }(), on: [box])
        XCTAssertEqual(deck.textOptions(of: box).fit, .shrink)
        deck.setTextOptions({ var o = deck.textOptions(of: box); o.fit = .resize; return o }(), on: [box])
        XCTAssertFalse(deck.textOverflows(box), "a box that grows to its text never overflows")
        deck.undo()
        XCTAssertEqual(deck.textOptions(of: box).fit, .shrink, "one undo")
        let data = try Pptx.write(deck)
        let xml = String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "ppt/slides/slide1.xml" }).data, as: UTF8.self)
        XCTAssertTrue(xml.containsSubstring("<a:normAutofit"), xml)
    }
}

/// A sample deck for PowerPoint's print: every box set through the Home tab's menus (TEXTBOX_SAMPLE=file writes it).
final class SlideTextBoxSampleTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    func testSampleDeckThroughTheHomeTabMenus() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        defer { ui.dispose() }
        let deck = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        ui.tap(text: "Home"); ui.pump()
        let lorem = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs."
        let short = "Pack my box with five dozen liquor jugs."
        // A text box grows to the text loaded into it, so each frame is put back once the menus have been used.
        func box(_ title: String, _ text: String, _ frame: Rect, _ steps: [(String, String)]) throws -> SlideShape {
            let b = deck.addTextBox(at: frame)
            b.text?.load(RichDocument(paragraphs: [RichParagraph(text: title), RichParagraph(text: text)]))
            var o = deck.textOptions(of: b); o.fit = .none; o.wrap = true
            deck.setTextOptions(o, on: [b])
            b.frame = frame
            b.outline = Color(0xFF7F7F7F); b.outlineWidth = 0.75
            deck.selectShapes([b]); ui.pump()
            for (tip, id) in steps { XCTAssertTrue(ui.tap(tip: tip), tip); ui.pump(); XCTAssertTrue(ui.tap(id: id), id); ui.pump() }
            return b
        }
        let align = "Top, middle or bottom of the shape", dir = "Direction of the text in the shape", cols = "Columns in the shape"
        // Slide 1: anchors and columns.
        deck.slides[deck.current].shapes.removeAll()
        _ = try box("Align Text: Top", short, Rect.fromLTWH(30, 30, 200, 150), [(align, "slides.textalign.top")])
        _ = try box("Align Text: Middle", short, Rect.fromLTWH(250, 30, 200, 150), [(align, "slides.textalign.middle")])
        _ = try box("Align Text: Bottom", short, Rect.fromLTWH(470, 30, 200, 150), [(align, "slides.textalign.bottom")])
        _ = try box("Two columns", lorem, Rect.fromLTWH(30, 250, 300, 150), [(cols, "slides.textcols.2")])
        _ = try box("Three columns", lorem, Rect.fromLTWH(350, 250, 320, 150), [(cols, "slides.textcols.3")])
        // Slide 2: directions.
        deck.addSlide(); deck.selectShapes([]); ui.pump()
        deck.slides[deck.current].shapes.removeAll()
        _ = try box("Rotate all text 90", short, Rect.fromLTWH(30, 30, 140, 300), [(dir, "slides.textdir.rotate90")])
        _ = try box("Rotate all text 270", short, Rect.fromLTWH(190, 30, 140, 300), [(dir, "slides.textdir.rotate270")])
        _ = try box("Stacked", "Pack my box", Rect.fromLTWH(350, 30, 140, 300), [(dir, "slides.textdir.stacked")])
        _ = try box("Rotate 90, middle", short, Rect.fromLTWH(510, 30, 140, 300), [(dir, "slides.textdir.rotate90"), (align, "slides.textalign.middle")])
        // Slide 3: ways to fit, each box with more text than fits.
        deck.addSlide(); deck.selectShapes([]); ui.pump()
        deck.slides[deck.current].shapes.removeAll()
        let long = (0 ..< 3).map { _ in lorem }.joined(separator: " ")
        // None; shrink as a file PowerPoint only opened has it (a bare normAutofit); shrink at the scale this app measures; resize.
        let ways: [(String, DeckController.TextOptions.Fit, Bool)] = [("No autofit", .none, false), ("Shrink, bare normAutofit", .shrink, false),
                                                                       ("Shrink, measured scale", .shrink, true), ("Resize shape to fit", .resize, false)]
        var shrunk: [(SlideShape, Bool)] = []
        for (i, (title, fit, measured)) in ways.enumerated() {
            let frame = Rect.fromLTWH(30 + Double(i) * 225, 30, 200, 150)
            let b = deck.addTextBox(at: frame)
            b.text?.load(RichDocument(paragraphs: [RichParagraph(text: title), RichParagraph(text: long)]))
            var o = deck.textOptions(of: b); o.fit = fit
            deck.setTextOptions(o, on: [b])
            // A box the text grew while it still resized is put back; one set to Resize keeps the height it grew to.
            if fit != .resize { b.frame = frame }
            // What the shell measures once the box is drawn and edited; a box as a file left it has no scale.
            if measured { deck.setFontScale(b, SlideTextCache.autofitScale(b)) }
            b.outline = Color(0xFF7F7F7F); b.outlineWidth = 0.75
            if fit == .shrink { shrunk.append((b, measured)) }
        }
        // The shell measured every shrink box as its frame was put back; the bare one is a file PowerPoint only opened, so it has no scale.
        for (b, measured) in shrunk where !measured { deck.setFontScale(b, 1) }
        let data = try Pptx.write(deck)
        if let path = ProcessInfo.processInfo.environment["TEXTBOX_SAMPLE"] { try data.write(to: URL(fileURLWithPath: path)) }
        let back = DeckController(); back.restore(try Pptx.read(data).0)
        XCTAssertEqual(back.slides.count, 3)
        // Plain open and save writes no fontScale: the bare normAutofit stays bare.
        let reread = try Pptx.write(back)
        let slide3 = String(decoding: try XCTUnwrap(Zip.read(reread).first { $0.name == "ppt/slides/slide3.xml" }).data, as: UTF8.self)
        XCTAssertEqual(slide3.components(separatedBy: "<a:normAutofit/>").count - 1, 1, "the bare one stays bare")
        XCTAssertEqual(slide3.components(separatedBy: "<a:normAutofit fontScale=").count - 1, 1, "the measured one keeps its scale")
        XCTAssertEqual(back.slides[1].shapes.compactMap { s in s.bodyVert }.sorted(), ["vert", "vert", "vert270", "wordArtVert"])
    }
}

/// numCol / spcCol as a file stated them: a deck saved again keeps them (a one-column box that states both, a spacing of 0),
/// and only what the Columns menu changes is written the PowerPoint way.
final class SlideColumnAttributesRoundTripTests: XCTestCase {
    override class func setUp() { super.setUp(); _ = TestText.icuLoaded }

    private func bodyPr(_ data: Data) throws -> String {
        let slide = try XCTUnwrap(Zip.read(data).first { $0.name == "ppt/slides/slide1.xml" })
        let xml = String(decoding: slide.data, as: UTF8.self)
        let at = try XCTUnwrap(xml.rangeOfSubstring("<a:bodyPr"))
        let end = try XCTUnwrap(xml[at.lowerBound...].firstIndex(of: ">"))
        return String(xml[at.lowerBound ... end])
    }

    /// A one-box deck whose bodyPr carries `attrs`, as a file wrote it.
    private func deck(_ attrs: String) throws -> (DeckController, Data) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1500, 800))
        defer { ui.dispose() }
        let first = try XCTUnwrap(ui.state(SlidesShellState.self)?.session.deck)
        first.slides[first.current].shapes.removeAll()
        _ = first.addTextBox(at: Rect.fromLTWH(50, 50, 300, 100))
        let written = try Pptx.write(first)
        var entries = try Zip.read(written)
        let i = try XCTUnwrap(entries.firstIndex { $0.name == "ppt/slides/slide1.xml" })
        let xml = String(decoding: entries[i].data, as: UTF8.self)
        let at = try XCTUnwrap(xml.rangeOfSubstring("<a:bodyPr"))
        let end = try XCTUnwrap(xml[at.lowerBound...].firstIndex(of: ">"))
        let patched = String(xml[..<at.lowerBound]) + "<a:bodyPr" + attrs + String(xml[end...])
        entries[i] = ZipEntry(name: entries[i].name, data: Data(patched.utf8))
        let data = try Zip.write(entries)
        let (state, theme, package) = try Pptx.read(data)
        let deck = DeckController()
        deck.load(state, theme: theme, package: package)
        return (deck, data)
    }

    func testStatedColumnAttributesSurviveASave() throws {
        for attrs in [" numCol=\"1\" spcCol=\"91440\"", " numCol=\"3\" spcCol=\"0\"", " numCol=\"2\"", " numCol=\"2\" spcCol=\"228600\""] {
            let (deck, _) = try deck(attrs)
            let pr = try bodyPr(try Pptx.write(deck))
            for word in attrs.split(separator: " ") { XCTAssertTrue(pr.containsSubstring(String(word)), "\(attrs) -> \(pr)") }
            XCTAssertEqual(pr.containsSubstring("spcCol"), attrs.containsSubstring("spcCol"), "\(attrs) -> \(pr)")
        }
    }

    func testAChangedCountIsWrittenAsTheMenuSetsIt() throws {
        let (deck, _) = try deck(" numCol=\"1\" spcCol=\"91440\"")
        let box = try XCTUnwrap(deck.currentSlide.shapes.first { $0.text != nil })
        deck.selectShapes([box])
        var o = try XCTUnwrap(deck.selectedTextOptions)
        o.columns = 2
        deck.setTextOptions(o)
        var pr = try bodyPr(try Pptx.write(deck))
        XCTAssertTrue(pr.containsSubstring("numCol=\"2\""), pr)
        XCTAssertTrue(pr.containsSubstring("spcCol=\"91440\""), "a spacing the file had stays: \(pr)")
        o.columns = 1
        deck.setTextOptions(o)
        pr = try bodyPr(try Pptx.write(deck))
        XCTAssertFalse(pr.containsSubstring("numCol"), pr)
    }
}
