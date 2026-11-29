import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// Slides' shortcut list and Print dialog against the real shell.
final class SlidesHooksTests: XCTestCase {
    private func shell() -> (WidgetTester, SlidesShellState) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "T"),
                              size: Size(1280, 800))
        return (ui, ui.state(SlidesShellState.self)!)
    }

    private func key(_ k: UInt32) -> KeyData {
        KeyData(timeStamp: 0, type: .down, physical: 0, logical: Int64(k), character: nil, synthesized: false)
    }

    func testShellChordsMatchTheTable() {
        let (_, state) = shell()
        var exact = Set<String>(), listedKeys = Set<UInt32>()
        for e in ShortcutTable.slides { exact.insert("\(e.key)/\(e.modifiers.rawValue)"); listedKeys.insert(e.key) }
        var keys: [UInt32] = Array(0x61...0x7A) + Array(0x30...0x39)
        keys += "=-+[]/\\,.;'`*".unicodeScalars.map { $0.value }
        var handled = Set<String>(), handledKeys = Set<UInt32>()
        var before: () -> Void = {}
        func sweep() {
            for k in keys {
                before()
                for m in [[], [.shift], [.alt], [.shift, .alt]] as [KeyModifiers] {
                    let mods = m.union(.primary)
                    if state._shortcut(key(k), mods) { handled.insert("\(k)/\(mods.rawValue)"); handledKeys.insert(k) }
                    // Paste reads the system clipboard and lands on the main queue (S-ED-1 step 2).
                    if k == 0x76 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                }
            }
        }
        sweep()
        // Again with a shape selected and copied (Group and Paste need one).
        // (Each key gets its own, since an earlier chord (Cmd+N, Cmd+X) can take the selection away.)
        before = {
            let deck = state.session.deck!
            if deck.selection.isEmpty {
                _ = deck.addTextBox(at: Rect.fromLTWH(10, 10, 100, 40))
                deck.copyShapes()
            }
        }
        sweep()
        XCTAssertEqual(handledKeys.subtracting(listedKeys), [], "keys work that the list does not show")
        XCTAssertEqual(exact.subtracting(handled), [], "the list shows chords that do nothing")
    }

    func testEveryEntryIsUnique() {
        let ids = ShortcutTable.slides.map { "\($0.key)/\($0.modifiers.rawValue)" }
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func testShortcutListOpens() {
        let (ui, state) = shell()
        _ = state._shortcut(key(0x2F), .primary)
        ui.pump()
        XCTAssertTrue(ui.has(text: "Keyboard shortcuts"))
        XCTAssertTrue(ui.has(text: "New slide"))
        ui.tap(text: "Close")
        XCTAssertFalse(ui.has(text: "New slide"))
    }

    func testPrintDialogAsksWhatToPrint() {
        let (ui, state) = shell()
        _ = state._shortcut(key(0x70), .primary)
        ui.pump()
        XCTAssertTrue(ui.has(text: "Print"))
        XCTAssertTrue(ui.has(text: "Print what"))
    }

    /// Slides, notes pages and handouts each make a PDF with the right page count.
    func testPrintOutputsMakeTheirPages() async throws {
        let (_, state) = await MainActor.run { shell() }
        let deck = await MainActor.run { () -> DeckController in
            let d = state.session.deck!
            for _ in 0..<7 { d.addSlide() }     // eight slides
            return d
        }
        let cache = SlideTextCache()
        var made = 0
        func pages(_ out: SlidesPdf.Output, _ only: [Int]?, hidden: Bool = false) async -> Int {
            made += 1
            let path = NSTemporaryDirectory() + "slides-hooks-out\(made).pdf"
            let ok = await SlidesPdf.write(deck, cache: cache, to: path, title: "T", slides: only, output: out, hidden: hidden,
                                           notesTheme: RichTextTheme(fontFamily: "Calibri", fontSize: 12, headingColor: nil))
            XCTAssertTrue(ok)
            let text = String(decoding: FileManager.default.contents(atPath: path) ?? Data(), as: UTF8.self)
            return text.components(separatedBy: "/Type /Page\n").count - 1 + text.components(separatedBy: "/Type/Page/").count - 1
        }
        let slides = await pages(.slides, [1, 2, 3])
        let notes = await pages(.notes, [1, 2, 3])
        let handouts = await pages(.handouts(6, vertical: false), nil)
        XCTAssertEqual(slides, 3)
        XCTAssertEqual(notes, 3)
        XCTAssertEqual(handouts, 2)     // eight slides, six to a page
        for (n, want) in [(1, 8), (2, 4), (3, 3), (4, 2), (9, 1)] {
            let got = await pages(.handouts(n, vertical: n == 4), nil)
            XCTAssertEqual(got, want, "\(n) to a page")
        }
        let outline = await pages(.outline, nil)
        XCTAssertEqual(outline, 1)
        // A hidden slide prints only with Print Hidden Slides, in every layout.
        await MainActor.run { deck.toggleHidden(1) }
        let shown = await pages(.slides, nil), all = await pages(.slides, nil, hidden: true)
        let shownNotes = await pages(.notes, [1, 2, 3]), allNotes = await pages(.notes, [1, 2, 3], hidden: true)
        XCTAssertEqual([shown, all, shownNotes, allNotes], [7, 8, 2, 3])
    }

    /// The handout slots where PowerPoint prints them on a 7.5 x 10 in page for a 16:9 slide
    /// (test/lab/print1/word-win/h*.pdf, measured to 0.1 pt).
    func testHandoutSlotsAreWherePowerPointPrintsThem() {
        let page = Size(540, 720), slide = Size(960, 540)
        func slots(_ n: Int, _ v: Bool = false) -> [[Double]] {
            SlidesPdf.handoutSlots(n, vertical: v, page: page, slide: slide).map { [($0.left * 10).rounded() / 10, ($0.top * 10).rounded() / 10, ($0.width * 10).rounded() / 10] }
        }
        XCTAssertEqual(slots(1), [[30, 225, 480]])
        XCTAssertEqual(slots(2), [[30, 68.4, 480], [30, 381.6, 480]])
        XCTAssertEqual(slots(3), [[37.8, 89, 221.4], [37.8, 297.7, 221.4], [37.8, 506.5, 221.4]])
        XCTAssertEqual(slots(4), [[37.8, 141.2, 221.4], [280.8, 141.2, 221.4], [37.8, 454.3, 221.4], [280.8, 454.3, 221.4]])
        XCTAssertEqual(slots(4, true).map { $0[0] }, [37.8, 37.8, 280.8, 280.8])
        XCTAssertEqual(slots(9).prefix(4).map { [$0[0], $0[1]] }, [[37.8, 111.8], [199.8, 111.8], [361.8, 111.8], [37.8, 320.5]])
        XCTAssertEqual(slots(9, true).prefix(4).map { [$0[0], $0[1]] }, [[37.8, 111.8], [37.8, 320.5], [37.8, 529.3], [199.8, 111.8]])
        // Three to a page: seven rules across the right column, the first 17.76 pt below the slot's top.
        let lines = SlidesPdf.handoutLines(SlidesPdf.handoutSlots(3, vertical: false, page: page, slide: slide)[0], page: page)
        XCTAssertEqual(lines.count, 7)
        XCTAssertEqual(lines[0].0.dx, 280.8, accuracy: 0.15)
        XCTAssertEqual(lines[0].1.dx, 502.2, accuracy: 0.05)
        XCTAssertEqual(lines[0].0.dy, 106.7, accuracy: 0.1)
        XCTAssertEqual(lines[6].0.dy, 213.29, accuracy: 0.1)
        // PowerPoint's header date and its pictures' size (2933 x 1650 for a 13.333 in slide).
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 28; c.hour = 12
        XCTAssertEqual(SlidesPdf.headerDate(Calendar.current.date(from: c)!), "11/28/2026")
        XCTAssertEqual(SlidesPdf.pictureSize(slide).0, 2933)
        XCTAssertEqual(SlidesPdf.pictureSize(slide).1, 1650)
    }

    /// The lab deck (ten slides, the fourth hidden) prints as many pages in each layout as PowerPoint printed
    /// (test/lab/print1/word-win), and exports ten pictures, the hidden slide too.
    func testPrintLayoutsPageCountsMatchPowerPoint() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../test/lab/print1").standardized
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("print-deck.pptx")) else { throw XCTSkip("lab deck not restored") }
        let deck = try await MainActor.run { () throws -> DeckController in
            _ = OfficeFonts.register()
            let (state, theme, package) = try Pptx.read(data)
            let d = DeckController()
            d.load(state, theme: theme, package: package)
            return d
        }
        let cache = SlideTextCache()
        let scratch = NSTemporaryDirectory() + "slides-lab-print-\(ProcessInfo.processInfo.processIdentifier)"
        try? FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        var made = 0
        func pages(_ out: SlidesPdf.Output, _ only: [Int]? = nil) async -> Int {
            made += 1
            let path = scratch + "/\(made).pdf"
            _ = await SlidesPdf.write(deck, cache: cache, to: path, title: "T", slides: only, output: out,
                                      notesTheme: RichTextTheme(fontFamily: "Calibri", fontSize: 12, headingColor: nil))
            let text = String(decoding: FileManager.default.contents(atPath: path) ?? Data(), as: UTF8.self)
            return text.components(separatedBy: "/Type /Page\n").count - 1 + text.components(separatedBy: "/Type/Page/").count - 1
        }
        var got: [Int] = []
        for out: SlidesPdf.Output in [.slides, .notes, .outline, .handouts(1, vertical: false), .handouts(2, vertical: false),
                                      .handouts(3, vertical: false), .handouts(4, vertical: false), .handouts(6, vertical: false),
                                      .handouts(9, vertical: true)] {
            got.append(await pages(out))
        }
        XCTAssertEqual(got, [9, 9, 1, 9, 5, 3, 3, 2, 1])
        let range = await pages(.slides, [2, 3, 4, 5])
        XCTAssertEqual(range, 3)
        var names: [String] = []
        let n = await SlidesPdf.writePictures(deck, cache: cache, jpeg: false) { name, bytes in
            names.append(name)
            return bytes.starts(with: [0x89, 0x50, 0x4E, 0x47])
        }
        XCTAssertEqual(n, 10)
        XCTAssertEqual(names.first, "Slide1.PNG")
        XCTAssertEqual(names.last, "Slide10.PNG")
    }

    /// The page is the slide's own size, as PowerPoint writes it (8640763 by
    /// 5759450 EMU is 680.4 by 453.48 pt), not Skia's whole points. Done as
    /// the PDF is written (PdfDocument's rewrite), so a browser download gets
    /// it too: the web wrote 680 by 454 (oox-tdf125085 0.16% off native).
    func testExportedPageIsTheSlidesExactSize() async throws {
        let (_, state) = await MainActor.run { shell() }
        let deck = await MainActor.run { () -> DeckController in
            let d = state.session.deck!
            d.setSlideSize(Size(8640763 / 12700.0, 5759450 / 12700.0))
            return d
        }
        let path = NSTemporaryDirectory() + "slides-hooks-exact-size.pdf"
        let ok = await SlidesPdf.write(deck, cache: SlideTextCache(), to: path, title: "T", slides: nil, output: .slides,
                                       notesTheme: RichTextTheme(fontFamily: "Calibri", fontSize: 12, headingColor: nil))
        XCTAssertTrue(ok)
        let text = String(decoding: FileManager.default.contents(atPath: path) ?? Data(), as: UTF8.self)
        XCTAssertTrue(text.contains("/MediaBox [0 0.52 680.4 454]"), "page box as written: \(text.components(separatedBy: "/MediaBox").dropFirst().first?.prefix(30) ?? "none")")
    }

    /// A host that draws PDFs (iPadOS, where a picture's pixels cannot be read back under Impeller) gets each
    /// slide, hidden ones too, as a one-page PDF of the picture's size, and its pixels are what is saved.
    func testPicturesFromTheHostsPages() async throws {
        let (_, state) = await MainActor.run { shell() }
        let deck = await MainActor.run { () -> DeckController in
            let d = state.session.deck!
            d.addSlide(); d.addSlide()
            d.toggleHidden(1)
            return d
        }
        let (w, h) = SlidesPdf.pictureSize(deck.slideSize)
        var pdfs: [String] = []
        let rasterize: (Data, Int, Int) -> [UInt8]? = { pdf, pw, ph in
            XCTAssertEqual([pw, ph], [w, h])
            pdfs.append(String(decoding: pdf, as: UTF8.self))
            return [UInt8](repeating: 200, count: pw * ph * 4)
        }
        var names: [String] = []
        let n = await SlidesPdf.writePictures(deck, cache: SlideTextCache(), jpeg: true, rasterize: rasterize) { name, bytes in
            names.append(name)
            return bytes.starts(with: [0xFF, 0xD8])
        }
        XCTAssertEqual(n, 3)
        XCTAssertEqual(names, ["Slide1.JPG", "Slide2.JPG", "Slide3.JPG"])
        XCTAssertEqual(pdfs.map { $0.hasPrefix("%PDF") && $0.components(separatedBy: "/Type /Page\n").count == 2 }, [true, true, true])
        // A host that cannot draw the page: nothing written for it, not a blank picture.
        let none = await SlidesPdf.writePictures(deck, cache: SlideTextCache(), jpeg: false, rasterize: { _, _, _ in nil }) { _, _ in true }
        XCTAssertEqual(none, 0)
    }

    /// Notes print in the document's text colour, whatever the UI's theme: a dark UI draws the notes pane's
    /// text near-white, which on paper could not be read.
    func testNotesPrintInTheDocumentsColour() {
        let ui = RichTextTheme(fontFamily: "Calibri", fontSize: 12, textColor: Color(0xFFF0F0F0), headingColor: nil)
        ui.fontFamilyResolver = { $0 + "!" }
        var theme = DeckTheme()
        theme.text = Color(0xFF203040)
        let paper = SlidesPdf.paperTheme(ui, theme)
        XCTAssertEqual(paper.textColor, Color(0xFF203040))
        XCTAssertEqual(paper.fontFamily, "Calibri")
        XCTAssertEqual(paper.fontSize, 12)
        XCTAssertEqual(paper.fontFamilyResolver?("A"), "A!")
        XCTAssertEqual(ui.textColor, Color(0xFFF0F0F0))     // the pane's own theme left as it was
    }
}
