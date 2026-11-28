import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// Slide Size: Maximize and Ensure Fit, and the dialog that asks for them.
final class SlideSizeDialogTests: XCTestCase {
    private func settle(_ ui: WidgetTester) {
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        ui.pump()
    }

    func testEnsureFitKeepsProportionsAndCentre() {
        let deck = DeckController()
        let s = deck.currentSlide.shapes[0]
        let b = s.frame
        let old = deck.slideSize
        deck.setSlideSize(Size(720, 540), scaling: .ensureFit)
        let k = min(720 / old.width, 540 / old.height)
        XCTAssertEqual(s.frame.width, b.width * k, accuracy: 0.001)
        XCTAssertEqual(s.frame.height, b.height * k, accuracy: 0.001)
        XCTAssertEqual(s.frame.left + s.frame.width / 2, (b.left + b.width / 2) * 720 / old.width, accuracy: 0.001)
        XCTAssertEqual(s.frame.top + s.frame.height / 2, (b.top + b.height / 2) * 540 / old.height, accuracy: 0.001)
    }

    func testMaximizeScalesByTheLargerRatio() {
        let deck = DeckController()
        let s = deck.currentSlide.shapes[0]
        let b = s.frame
        let old = deck.slideSize
        deck.setSlideSize(Size(720, 540), scaling: .maximize)
        let k = max(720 / old.width, 540 / old.height)
        XCTAssertEqual(s.frame.width, b.width * k, accuracy: 0.001)
    }

    func testTableColumnsScaleWithTheFrame() throws {
        let deck = DeckController()
        let t = deck.addTable(rows: 2, columns: 3)
        var doc = t.text!.document
        let id = try XCTUnwrap(doc.paragraphs.first?.cell?.table)
        doc.tableColumns[id] = [400, 300, 200]
        t.text!.load(doc)
        t.frame = Rect.fromLTWH(30, 40, 900, 100)
        deck.setSlideSize(Size(720, 540))   // 16:9 (960) to 4:3, fit: k = 0.75
        let cols = try XCTUnwrap(t.text!.document.tableColumns[id])
        XCTAssertEqual(cols, [300, 225, 150])
        let pkg = PptxPackage(try Zip.read(try Pptx.write(deck)))
        let slide = String(data: pkg.parts["ppt/slides/slide1.xml"]!, encoding: .utf8)!
        XCTAssertTrue(slide.contains("<a:gridCol w=\"3810000\"/>"), String(slide.suffix(1500)))
        deck.undo()
        XCTAssertEqual(t.text!.document.tableColumns[id], [400, 300, 200])
    }

    func testTextScalesWithTheShape() {
        let deck = DeckController()
        let s = deck.currentSlide.shapes[0]
        s.text!.insertText("Hello")
        var doc = s.text!.document
        doc.paragraphs[0].runs = [Run(length: 5, style: { var c = CharStyle(); c.fontSize = 40; return c }())]
        doc.paragraphs[0].style.spaceAfter = 10
        doc.paragraphs[0].style.indentLeft = 20
        s.text!.load(doc)
        let size = s.textTheme!.fontSize
        deck.setSlideSize(Size(720, 540), scaling: .ensureFit)
        let p = s.text!.document.paragraphs[0]
        XCTAssertEqual(p.runs[0].style.fontSize ?? 0, 30, accuracy: 0.001)
        XCTAssertEqual(p.style.spaceAfter, 7.5, accuracy: 0.001)
        XCTAssertEqual(p.style.indentLeft, 15, accuracy: 0.001)
        XCTAssertEqual(s.textTheme!.fontSize, size * 0.75, accuracy: 0.001)
        deck.undo()
        XCTAssertEqual(deck.slideSize, Size(960, 540))
        XCTAssertEqual(s.text!.document.paragraphs[0].runs[0].style.fontSize ?? 0, 40, accuracy: 0.001)
    }

    func testTheFilesMasterAndLayoutsScaleToo() {
        let xml = "<p:sp><p:spPr><a:xfrm><a:off x=\"1000\" y=\"2000\"/><a:ext cx=\"4000\" cy=\"600\"/></a:xfrm></p:spPr><p:txBody><a:lstStyle><a:lvl1pPr marL=\"400\" indent=\"-200\"><a:spcBef><a:spcPts val=\"1000\"/></a:spcBef><a:defRPr sz=\"2400\"/></a:lvl1pPr></a:lstStyle></p:txBody></p:sp>"
        let out = PptxWriter._scaledShapes(xml, sx: 0.5, sy: 1, k: 0.5)
        XCTAssertTrue(out.contains("<a:off x=\"500\" y=\"2150\"/>"), out)
        XCTAssertTrue(out.contains("<a:ext cx=\"2000\" cy=\"300\"/>"), out)
        XCTAssertTrue(out.contains("marL=\"200\" indent=\"-100\""), out)
        XCTAssertTrue(out.contains("<a:spcPts val=\"500\"/>"), out)
        XCTAssertTrue(out.contains("sz=\"1200\""), out)
    }

    func testDialogAppliesTypedSizeAndChoice() {
        var got: SlideSizeChoice?
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SlideSizeDialog(size: Size(960, 540), onApply: { got = $0 }, onCancel: {}), title: "T"),
            size: Size(1280, 800))
        settle(ui)
        ui.tap(id: "size.height")
        for _ in 0 ..< 10 { ui.press(.backspace) }
        ui.type("7.5"); settle(ui)
        ui.tap(id: "size.width")
        for _ in 0 ..< 10 { ui.press(.backspace) }
        ui.type("10"); settle(ui)
        ui.tap(id: "size.maximize"); settle(ui)
        ui.tap(id: "size.ok"); settle(ui)
        // 10 x 7.5 in is the first size of that shape in PowerPoint's list: On-screen Show (4:3).
        XCTAssertEqual(got, SlideSizeChoice(size: Size(720, 540), scaling: .maximize, kind: "screen4x3", firstSlideNum: 1))
    }

    func testDialogRefusesASizeOutOfRange() {
        var applied = false
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SlideSizeDialog(size: Size(960, 540), onApply: { _ in applied = true }, onCancel: {}), title: "T"),
            size: Size(1280, 800))
        settle(ui)
        ui.tap(id: "size.width")
        for _ in 0 ..< 10 { ui.press(.backspace) }
        ui.type("100"); settle(ui)
        ui.tap(id: "size.ok"); settle(ui)
        XCTAssertFalse(applied)
    }
}

/// Slide Size's list, orientation and Number slides from, and what a save writes for them.
final class SlideSizeKindTests: XCTestCase {
    private func settle(_ ui: WidgetTester) {
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        ui.pump()
    }

    private func presentation(_ deck: DeckController) throws -> String {
        let out = PptxPackage(try Zip.read(try Pptx.write(deck)))
        return String(decoding: out.parts["ppt/presentation.xml"]!, as: UTF8.self)
    }

    /// The list opens on the size the deck has, naming the file's kind where two sizes agree (Letter is 10 x 7.5 too).
    func testTheListShowsTheDecksSize() {
        typealias D = SlideSizeDialogState
        XCTAssertEqual(D.presets[D.preset(for: Size(960, 540), kind: nil)].name, "Widescreen")
        XCTAssertEqual(D.presets[D.preset(for: Size(720, 540), kind: nil)].name, "On-screen Show (4:3)")
        XCTAssertEqual(D.presets[D.preset(for: Size(720, 540), kind: "letter")].name, "Letter Paper (8.5x11 in)")
        XCTAssertEqual(D.presets[D.preset(for: Size(540, 780), kind: "A4")].name, "A4 Paper (210x297 mm)")   // portrait
        XCTAssertEqual(D.preset(for: Size(700, 500), kind: nil), D.custom)
        XCTAssertEqual(D.preset(for: Size(720, 540), kind: ""), D.custom)   // a 4:3 the file calls nothing
    }

    /// Portrait swaps the boxes; a picked preset keeps PowerPoint's exact size; Number slides from comes back.
    func testDialogPortraitAndNumberSlidesFrom() {
        var got: SlideSizeChoice?
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SlideSizeDialog(size: Size(9906000 / 12700.0, 540), kind: "A4", onApply: { got = $0 }, onCancel: {}), title: "T"),
            size: Size(1280, 900))
        settle(ui)
        ui.tap(id: "size.portrait"); settle(ui)
        ui.tap(id: "size.first")
        for _ in 0 ..< 4 { ui.press(.backspace) }
        ui.type("0"); settle(ui)
        ui.tap(id: "size.ok"); settle(ui)
        XCTAssertEqual(got, SlideSizeChoice(size: Size(540, 9906000 / 12700.0), scaling: .ensureFit, kind: "A4", firstSlideNum: 0))
    }

    /// After a resize, footer, date and number placeholders a slide adds land on the new page, and table cell margins
    /// shrink with their columns (PowerPoint's Banner print had Feat|ure in 0.1 in margins).
    func testFootersAndCellMarginsFollowTheResize() throws {
        let (state, theme, pkg) = try Pptx.read(try Pptx.write(SlidesSample.make()))
        let deck = DeckController()
        deck.load(state, theme: theme, package: pkg)
        XCTAssertFalse(deck.slides.allSatisfy { $0.footerFrames.isEmpty }, "the sample's slides know their footer places")
        func margins() -> [EdgeInsets] {
            deck.slides.flatMap { $0.shapes.compactMap { $0.text?.document.paragraphs.compactMap { $0.cell?.padding } }.joined() }
        }
        let before = margins()
        XCTAssertFalse(before.isEmpty, "the sample has a table")
        deck.setSlideSize(SlideSizeChoice(size: Size(576, 72), scaling: .ensureFit, kind: "banner", firstSlideNum: 1))
        let k = 72.0 / 540
        XCTAssertEqual(margins().first?.left ?? 0, (before.first?.left ?? 0) * k, accuracy: 1e-6)
        deck.applyHeaderFooter(DeckController.HeaderFooter(date: true, slideNumber: true, footer: "f"), toAll: true)
        for slide in deck.slides {
            for shape in slide.shapes where ["dt", "ftr", "sldNum"].contains(shape.phType ?? "") {
                XCTAssertLessThanOrEqual(shape.frame.right, 576 + 1e-6, "\(shape.phType ?? "") \(shape.frame)")
                XCTAssertLessThanOrEqual(shape.frame.bottom, 72 + 1e-6, "\(shape.phType ?? "") \(shape.frame)")
                // Their text shrinks as the saved master's footers do (12 pt there becomes 1.6 pt).
                XCTAssertEqual(shape.textTheme?.fontSize ?? 0, 12 * k, accuracy: 1e-6, shape.phType ?? "")
            }
        }
        let x = String(decoding: PptxPackage(try Zip.read(try Pptx.write(deck))).parts["ppt/slides/slide1.xml"]!, as: UTF8.self)
        XCTAssertNil(x.range(of: "sz=\"1200\""), "no footer keeps 12 pt on a banner")
    }

    /// A typed size no preset has is Custom: no kind.
    func testDialogTypedSizeIsCustom() {
        var got: SlideSizeChoice?
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: SlideSizeDialog(size: Size(960, 540), onApply: { got = $0 }, onCancel: {}), title: "T"),
            size: Size(1280, 900))
        settle(ui)
        ui.tap(id: "size.width")
        for _ in 0 ..< 10 { ui.press(.backspace) }
        ui.type("9"); settle(ui)
        ui.tap(id: "size.ok"); settle(ui)
        XCTAssertEqual(got?.size, Size(648, 540))
        XCTAssertEqual(got?.kind, "")
    }

    /// A new deck and a file's deck both save the chosen kind, the exact size and firstSlideNum; read back, the numbers
    /// count from it; one undo takes it all back.
    func testSaveWritesKindSizeAndFirstNumber() throws {
        let fresh = DeckController()
        fresh.setSlideSize(SlideSizeChoice(size: Size(6858000 / 12700.0, 9906000 / 12700.0), scaling: .ensureFit, kind: "A4", firstSlideNum: 0))
        var pres = try presentation(fresh)
        XCTAssertTrue(pres.contains("<p:sldSz cx=\"6858000\" cy=\"9906000\" type=\"A4\"/>"), pres)
        XCTAssertTrue(pres.contains(" firstSlideNum=\"0\""), pres)

        let (state, theme, pkg) = try Pptx.read(try Pptx.write(SlidesSample.make()))
        let deck = DeckController()
        deck.load(state, theme: theme, package: pkg)
        deck.setSlideSize(SlideSizeChoice(size: Size(720, 540), scaling: .ensureFit, kind: "letter", firstSlideNum: 5))
        pres = try presentation(deck)
        XCTAssertTrue(pres.contains("<p:sldSz cx=\"9144000\" cy=\"6858000\" type=\"letter\"/>"), pres)
        XCTAssertTrue(pres.contains(" firstSlideNum=\"5\""), pres)
        XCTAssertEqual(pres.components(separatedBy: "firstSlideNum").count, 2, pres)
        let (back, _, _) = try Pptx.read(try Pptx.write(deck))
        XCTAssertEqual(back.firstSlideNum, 5)
        XCTAssertEqual(deck.shownSlideSizeKind, "letter")

        deck.undo()
        XCTAssertEqual(deck.slideSize, Size(960, 540))
        XCTAssertEqual(deck.firstSlideNum, 1)
        XCTAssertNil(deck.slideSizeKind)
        pres = try presentation(deck)
        XCTAssertFalse(pres.contains("firstSlideNum"), pres)
        XCTAssertTrue(pres.contains("<p:sldSz cx=\"12192000\" cy=\"6858000\"/>"), pres)

        // The same size under another name is still a change: Letter to Overhead.
        deck.setSlideSize(SlideSizeChoice(size: Size(720, 540), scaling: .ensureFit, kind: "letter", firstSlideNum: 1))
        deck.setSlideSize(SlideSizeChoice(size: Size(720, 540), scaling: .ensureFit, kind: "overhead", firstSlideNum: 1))
        XCTAssertTrue(try presentation(deck).contains("type=\"overhead\""))
        deck.undo()
        XCTAssertEqual(deck.slideSizeKind, "letter")
    }
}

/// Writes decks for the PowerPoint check: a 16:9 file taken to 4:3 both ways (STARLING_SLIDESIZE_IN, STARLING_SLIDESIZE_OUT_DIR).
final class SlideSizeCheckDeckTests: XCTestCase {
    func testSaveBothWays() throws {
        let env = ProcessInfo.processInfo.environment
        guard let input = env["STARLING_SLIDESIZE_IN"], let dir = env["STARLING_SLIDESIZE_OUT_DIR"] else { return }
        let data = try Data(contentsOf: URL(fileURLWithPath: input))
        for (name, mode) in [("fit", DeckController.SlideScaling.ensureFit), ("maximize", .maximize)] {
            let (state, theme, pkg) = try Pptx.read(data)
            let deck = DeckController()
            deck.load(state, theme: theme, package: pkg)
            deck.setSlideSize(Size(720, 540), scaling: mode)
            _ = deck.addSlide()   // a new slide: its placeholders must fit the new size
            try Pptx.write(deck).write(to: URL(fileURLWithPath: dir + "/slide-size-\(name).pptx"))
        }
    }

    /// Decks for the Slide Size lab (STARLING_SLIDESIZE_KIND_DIR): a new deck in A4 portrait numbered from 0, the
    /// sample (a written-through file) as Letter numbered from 5, as Banner, and as a Custom 9 x 6 in.
    func testWriteKindDecks() throws {
        guard let dir = ProcessInfo.processInfo.environment["STARLING_SLIDESIZE_KIND_DIR"] else { return }
        let numbers = DeckController.HeaderFooter(slideNumber: true, footer: "footer")
        let fresh = DeckController()
        _ = fresh.addSlide()
        fresh.setSlideSize(SlideSizeChoice(size: Size(6858000 / 12700.0, 9906000 / 12700.0), scaling: .ensureFit, kind: "A4", firstSlideNum: 0))
        fresh.applyHeaderFooter(numbers, toAll: true)
        try Pptx.write(fresh).write(to: URL(fileURLWithPath: dir + "/a4-portrait-from0.pptx"))
        let sample = try Pptx.write(SlidesSample.make())
        for (name, size, kind, first) in [("letter-from5", Size(720, 540), "letter", 5), ("banner", Size(576, 72), "banner", 1),
                                          ("custom-9x6", Size(648, 432), "", 1)] {
            let (state, theme, pkg) = try Pptx.read(sample)
            let deck = DeckController()
            deck.load(state, theme: theme, package: pkg)
            deck.setSlideSize(SlideSizeChoice(size: size, scaling: .ensureFit, kind: kind, firstSlideNum: first))
            deck.applyHeaderFooter(numbers, toAll: true)
            try Pptx.write(deck).write(to: URL(fileURLWithPath: dir + "/\(name).pptx"))
        }
    }
}
