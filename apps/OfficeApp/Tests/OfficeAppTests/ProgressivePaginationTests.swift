// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// A long paged document opens a prefix at a time (R-WEB-5): its first pages are drawn, final, while the rest is still
/// being laid out. The finished layout is the one a single pass over the whole document makes: same page breaks, same
/// lines, same heights.
final class ProgressivePaginationTests: XCTestCase {
    /// The opening's frame budget runs on a clock that ticks 5 ms at every read, whatever the machine: how much of the
    /// document fits a frame, and so how many frames are drawn from a prefix, is then the same on every one (a fast
    /// machine used to finish before the first partial frame, a loaded one let the input quiet period run out).
    private var savedClock: (() -> UInt64)?
    private var fakeNow: UInt64 = 1_000_000_000
    override func setUp() {
        super.setUp()
        savedClock = RichEditableState.openingClock
        fakeNow = 1_000_000_000
        RichEditableState.openingClock = { [unowned self] in self.fakeNow += 5_000_000; return self.fakeNow }
    }
    override func tearDown() {
        if let c = savedClock { RichEditableState.openingClock = c }
        super.tearDown()
    }

    private func settle(_ ui: WidgetTester, _ until: () -> Bool = { false }) {
        for _ in 0 ..< 400 where !until() { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private func theme() -> RichTextTheme {
        let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
        theme.fontFamilyResolver = OfficeFonts.substitute
        theme.faceResolver = OfficeFonts.face
        theme.averageCharWidth = OfficeFonts.averageCharWidth
        theme.wordRules = true
        return theme
    }

    /// Headings kept with the next paragraph, a page break, a table in the middle, body text of many lengths.
    static func document(paragraphs n: Int = 600) -> RichDocument {
        var doc = RichDocument()
        var ps: [RichParagraph] = []
        for i in 0 ..< n {
            if i % 37 == 0 {
                var h = RichParagraph(text: "Heading \(i)")
                h.style.keepNext = true
                ps.append(h)
            } else if i == 300 {
                for r in 0 ..< 30 {
                    for c in 0 ..< 3 {
                        var cell = RichParagraph(text: "Cell \(r).\(c) " + String(repeating: "x ", count: (r * 7 + c * 3) % 23))
                        cell.cell = CellRef(table: "t1", row: r, column: c)
                        ps.append(cell)
                    }
                }
                doc.tableColumns["t1"] = [150, 150, 150]
            } else if i == 450 {
                var b = RichParagraph(text: "A paragraph that starts a page.")
                b.style.pageBreakBefore = true
                ps.append(b)
            } else {
                ps.append(RichParagraph(text: "Paragraph \(i): " + String(repeating: "words in a line ", count: 5 + (i * 13) % 60)))
            }
        }
        doc.paragraphs = ps
        return doc
    }

    private func whole(_ doc: RichDocument, _ setup: PageSetup = .letter, _ theme: RichTextTheme? = nil) -> RichLayout {
        let l = RichLayout(theme: theme ?? self.theme(), paragraphCount: doc.paragraphs.count)
        l.width = setup.columnWidth * l.theme.pixelsPerPoint
        l.pageSetup = setup
        l.ensureLaidOut(doc)
        return l
    }

    /// The finished layout the editor hands over, and how many frames were drawn from a prefix on the way.
    private func opened(_ doc: RichDocument, _ setup: PageSetup = .letter, _ theme: RichTextTheme? = nil) -> (dump: String, partial: Int) {
        let c = RichDocumentController(document: doc)
        c.readOnly = true
        var dump: String?
        let before = richEditablePartialFrames
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(
                                            controller: c, theme: theme ?? self.theme(), autofocus: false, pageSetup: setup,
                                            onLaidOut: { layout in dump = layout.lineDump(c.document) })),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui) { dump != nil }
        return (dump ?? "", richEditablePartialFrames - before)
    }

    /// The pieces of page `p`, as text: what drawing it would show.
    private func signature(_ layout: RichLayout, _ p: Int) -> String {
        guard p < layout.pieces.count else { return "" }
        return layout.pieces[p].map { "\($0.paragraph):\($0.part):\($0.flowTop):\($0.flowBottom):\($0.pageY)" }.joined(separator: ";")
    }

    /// The layout the editor builds while opening, in steps (the same appends), and the pages that changed after they
    /// were final (`provisionalPage`): none may.
    private func progressive(_ doc: RichDocument, _ setup: PageSetup, _ theme: RichTextTheme, step: Int = 60) -> (layout: RichLayout, changedAfterFinal: [String]) {
        var limit = RichEditableState._openCut(doc, 40)
        var prefix = doc
        prefix.paragraphs = Array(doc.paragraphs[..<limit])
        let l = RichLayout(theme: theme, paragraphCount: limit)
        l.width = setup.columnWidth * l.theme.pixelsPerPoint
        l.pageSetup = setup
        l.sectionDocument = doc
        l.ensureLaidOut(prefix)
        var final: [Int: String] = [:]
        var changed: [String] = []
        while true {
            // The pages that were final before this append are as they were.
            for (p, sig) in final where signature(l, p) != sig { changed.append("page \(p + 1) after \(limit) paragraphs") }
            for p in 0 ..< l.provisionalPage where final[p] == nil { final[p] = signature(l, p) }
            if limit >= doc.paragraphs.count { break }
            let next = RichEditableState._openCut(doc, limit + step)
            prefix.paragraphs = Array(doc.paragraphs[..<next])
            l.apply([.inserted(at: limit, count: next - limit), .changed(limit - 1)], paragraphCount: next)
            l.ensureLaidOut(prefix)
            limit = next
        }
        return (l, changed)
    }

    func testTheFinishedLayoutIsTheWholeDocumentsAndItWasDrawnAPrefixAtATime() throws {
        let doc = Self.document()
        let result = opened(doc)
        XCTAssertGreaterThan(result.partial, 0, "pages were drawn before the layout was complete")
        let expected = whole(doc).lineDump(doc)
        XCTAssertFalse(result.dump.isEmpty)
        XCTAssertEqual(result.dump, expected)
    }

    /// A page drawn while the document is still opening never changes afterwards: only the pages an append could
    /// still change (`provisionalPage`) are left blank.
    func testAPageThatWasFinalNeverChangesWhenMoreIsAppended() {
        let doc = Self.document()
        for step in [17, 60, 200] {
            let r = progressive(doc, .letter, theme(), step: step)
            XCTAssertEqual(r.changedAfterFinal, [], "step \(step)")
            XCTAssertEqual(r.layout.lineDump(doc), whole(doc).lineDump(doc), "step \(step)")
        }
    }

    /// Large Word files (a folder of .docx, PROGRESSIVE_CORPUS or ~/starling-word-check/in; skipped when there is none):
    /// opened a prefix at a time, each finishes as the whole document's layout does.
    func testLargeDocxFilesFinishAsTheWholeDocumentDoes() throws {
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["PROGRESSIVE_CORPUS"] ?? NSHomeDirectory() + "/starling-word-check/in")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".docx") }.sorted()
        guard !names.isEmpty else { throw XCTSkip("no corpus folder") }
        let limit = Int(env["PROGRESSIVE_DOCS"] ?? "") ?? 40
        // (A document of fourteen thousand paragraphs takes a quarter of an hour to set twice: opt in.)
        let maxParagraphs = Int(env["PROGRESSIVE_MAX_PARAGRAPHS"] ?? "") ?? 2500
        var checked = 0, partialFiles = 0, differing: [String] = []
        for name in names where checked < limit {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), let parsed = try? DocxFormat.read(data),
                  (RichEditableState.progressiveMinimum ... maxParagraphs).contains(parsed.document.paragraphs.count) else { continue }
            let setup = parsed.pageSetup ?? .letter
            let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
            theme.fontFamilyResolver = OfficeFonts.drawn
            theme.faceResolver = OfficeFonts.face
            theme.complexFaceResolver = OfficeFonts.complexFace
            theme.averageCharWidth = OfficeFonts.averageCharWidth
            theme.wordRules = true
            checked += 1
            let result = opened(parsed.document, setup, theme)
            if result.partial > 0 { partialFiles += 1 }
            let steps = progressive(parsed.document, setup, theme)
            if !steps.changedAfterFinal.isEmpty { differing.append("\(name): \(steps.changedAfterFinal.prefix(3))") }
            let expected = whole(parsed.document, setup, theme).lineDump(parsed.document)
            FileHandle.standardError.write(Data("progressive: \(name) \(parsed.document.paragraphs.count) paragraphs, \(result.partial) partial frames, \(result.dump == expected ? "same" : "DIFFERENT")\n".utf8))
            if result.dump != expected { differing.append("\(name) (\(parsed.document.paragraphs.count) paragraphs, \(result.partial) partial frames)") }
        }
        if checked == 0 { throw XCTSkip("no large file in the corpus folder") }
        XCTAssertEqual(differing, [], "\(checked) files opened progressively")
        XCTAssertGreaterThan(partialFiles, 0, "some of them were drawn before they were laid out")
    }

    /// Time to the first page drawn, progressively and the ordinary way (a measurement, not a gate: set
    /// PROGRESSIVE_TIMES=1; debug build, so only the ratio means anything).
    func testOpenTimesOfLargeDocx() throws {
        guard ProcessInfo.processInfo.environment["PROGRESSIVE_TIMES"] != nil else { throw XCTSkip("a measurement: PROGRESSIVE_TIMES=1") }
        if let c = savedClock { RichEditableState.openingClock = c }
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["PROGRESSIVE_CORPUS"] ?? NSHomeDirectory() + "/starling-word-check/in")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".docx") }.sorted()
        func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
        for name in names {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), let parsed = try? DocxFormat.read(data),
                  parsed.document.paragraphs.count >= RichEditableState.progressiveMinimum else { continue }
            let setup = parsed.pageSetup ?? .letter
            func run(progressive: Bool) -> (first: Double, done: Double) {
                let saved = RichEditableState.progressiveMinimum
                RichEditableState.progressiveMinimum = progressive ? saved : Int.max
                defer { RichEditableState.progressiveMinimum = saved }
                let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
                theme.fontFamilyResolver = OfficeFonts.drawn
                theme.faceResolver = OfficeFonts.face
                theme.complexFaceResolver = OfficeFonts.complexFace
                theme.averageCharWidth = OfficeFonts.averageCharWidth
                theme.wordRules = true
                let c = RichDocumentController(document: parsed.document)
                c.readOnly = true
                var done: Double?
                var first: Double?
                let before = richEditablePartialFrames
                let t0 = now()
                let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                                home: SizedBox(width: 800, height: 600, child: RichEditable(
                                                    controller: c, theme: theme, autofocus: false, pageSetup: setup,
                                                    onLaidOut: { _ in done = now() - t0 })),
                                                title: "Test"), size: Size(1280, 800))
                defer { ui.dispose() }
                for _ in 0 ..< 4000 where done == nil {
                    ui.pump()
                    if first == nil, richEditablePartialFrames > before { first = now() - t0 }
                    RunLoop.main.run(until: Date().addingTimeInterval(0.001))
                }
                return (first ?? done ?? -1, done ?? -1)
            }
            let a = run(progressive: false), b = run(progressive: true)
            FileHandle.standardError.write(Data(String(format: "opentimes: %@ %d paragraphs: whole %.2f s to the first page; progressive %.2f s to the first page, %.2f s to the end\n", name, parsed.document.paragraphs.count, a.done, b.first, b.done).utf8))
        }
    }

    /// Which documents have a page change after it was final, and what they have in common (a diagnosis: PROGRESSIVE_WHY=1).
    func testWhichFilesChangeFinalPages() throws {
        guard ProcessInfo.processInfo.environment["PROGRESSIVE_WHY"] != nil else { throw XCTSkip("a diagnosis: PROGRESSIVE_WHY=1") }
        _ = TestText.icuLoaded
        _ = OfficeFonts.register()
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["PROGRESSIVE_CORPUS"] ?? NSHomeDirectory() + "/starling-word-check/in")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".docx") }.sorted()
        for name in names {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), let parsed = try? DocxFormat.read(data),
                  (RichEditableState.progressiveMinimum ... 2500).contains(parsed.document.paragraphs.count) else { continue }
            let setup = parsed.pageSetup ?? .letter
            let theme = RichTextTheme(fontFamily: OfficeFonts.defaultFamily)
            theme.fontFamilyResolver = OfficeFonts.drawn
            theme.faceResolver = OfficeFonts.face
            theme.complexFaceResolver = OfficeFonts.complexFace
            theme.averageCharWidth = OfficeFonts.averageCharWidth
            theme.wordRules = true
            let r = progressive(parsed.document, setup, theme)
            let ps = parsed.document.paragraphs
            let sections = ps.filter { $0.style.sectionPage != nil }.count
            let cols = Set(ps.compactMap { $0.style.sectionPage?.columns }).sorted()
            let notes = parsed.document.footnotes.count + parsed.document.endnotes.count
            let floats = ps.filter { $0.image?.float != nil }.count
            let frames = ps.filter { $0.style.frame != nil }.count
            let tables = Set(ps.compactMap { $0.cell?.table }).count
            FileHandle.standardError.write(Data("why: \(name.prefix(8)) \(ps.count)p violations=\(r.changedAfterFinal.count) sections=\(sections) cols=\(cols) notes=\(notes) floats=\(floats) frames=\(frames) tables=\(tables) first=\(r.changedAfterFinal.first ?? "-")\n".utf8))
        }
    }

    // MARK: Flow (a site post, a web layout): no pages, only the prefix's last paragraph can still change

    /// The width the editor sets a flow's text in: its 360 pt box less the editor's 24 pt padding on each side (the test
    /// once said 320, which broke the same lines only where the font's advances happened to leave them alone).
    static let flowWidth = 360.0 - 2 * 24

    private func flowTheme() -> RichTextTheme {
        let t = theme()
        t.wordRules = false
        return t
    }

    func testAFlowOpensAPrefixAtATimeAndFinishesAsTheWholeDoes() throws {
        let doc = Self.document(paragraphs: 700)
        func flowWhole() -> RichLayout {
            let l = RichLayout(theme: flowTheme(), paragraphCount: doc.paragraphs.count)
            l.width = Self.flowWidth
            l.ensureLaidOut(doc)
            return l
        }
        // The editor: frames drawn from a prefix, and the finished layout.
        let c = RichDocumentController(document: doc)
        c.readOnly = true
        var dump: String?
        var usedWidth = 0.0
        let before = richEditablePartialFrames
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 360, height: 600, child: RichEditable(
                                            controller: c, theme: flowTheme(), autofocus: false,
                                            onLaidOut: { layout in dump = layout.lineDump(c.document); usedWidth = layout.width })),
                                        title: "Test"), size: Size(360, 640))
        defer { ui.dispose() }
        settle(ui) { dump != nil }
        XCTAssertGreaterThan(richEditablePartialFrames - before, 0, "the flow was drawn before it was complete")
        XCTAssertEqual(usedWidth, Self.flowWidth, "the editor set the text in the width the reference uses")
        let whole = flowWhole()
        XCTAssertEqual(dump, whole.lineDump(doc))
        // The layer: paragraphs before the prefix's last never move or change height as more is appended.
        for step in [17, 60, 200] {
            var limit = RichEditableState._openCut(doc, 40)
            var prefix = doc
            prefix.paragraphs = Array(doc.paragraphs[..<limit])
            let l = RichLayout(theme: flowTheme(), paragraphCount: limit)
            l.width = Self.flowWidth
            l.ensureLaidOut(prefix)
            var seen: [Int: String] = [:]
            while true {
                for (i, g) in seen where "\(l.geometry(i).top):\(l.geometry(i).height)" != g { XCTFail("paragraph \(i) changed after \(limit) were laid out (step \(step))") }
                for i in 0 ..< max(0, limit - 1) where seen[i] == nil { seen[i] = "\(l.geometry(i).top):\(l.geometry(i).height)" }
                if limit >= doc.paragraphs.count { break }
                let next = RichEditableState._openCut(doc, limit + step)
                prefix.paragraphs = Array(doc.paragraphs[..<next])
                l.apply([.inserted(at: limit, count: next - limit), .changed(limit - 1)], paragraphCount: next)
                l.ensureLaidOut(prefix)
                limit = next
            }
            XCTAssertEqual(l.lineDump(doc), flowWhole().lineDump(doc), "step \(step)")
        }
    }

    /// After the first screen is drawn the opening spends long frames while nobody touches the page, and short ones
    /// from the moment someone scrolls (and for a while after): the page stays under the finger.
    func testTheOpeningGivesFramesBackWhileTheUserScrolls() throws {
        let before = richEditablePartialFrames
        let doc = Self.document(paragraphs: 700)
        let c = RichDocumentController(document: doc)
        c.readOnly = true
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 360, height: 600, child: RichEditable(
                                            controller: c, theme: flowTheme(), autofocus: false)),
                                        title: "Test"), size: Size(360, 640))
        defer { ui.dispose() }
        let editor = try XCTUnwrap(ui.elements().first { ($0.widget as? RichEditable)?.controller === c })
        let st = try XCTUnwrap((editor as? StatefulElement)?.state as? RichEditableState)
        for _ in 0 ..< 400 where richEditablePartialFrames == before { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
        XCTAssertGreaterThan(richEditablePartialFrames, before, "the first screen was drawn")
        XCTAssertTrue(st.opening, "still opening")

        XCTAssertEqual(st._openInputAt, 0, "nobody has touched the page")
        XCTAssertEqual(st._openingBudget(now: RichEditableState.openingNow()), RichEditableState.openingFrameIdle, "long frames while nobody touches the page")
        ui.scroll(at: Offset(100, 200), delta: Offset(0, 40))
        let touched = st._openInputAt
        XCTAssertNotEqual(touched, 0, "the scroll was noted")
        XCTAssertEqual(st._openingBudget(now: touched), RichEditableState.openingFrame, "short frames the moment the user scrolls")
        XCTAssertEqual(st._openingBudget(now: touched + RichEditableState.openingInputQuiet / 2), RichEditableState.openingFrame)
        XCTAssertEqual(st._openingBudget(now: touched + RichEditableState.openingInputQuiet + 1_000_000), RichEditableState.openingFrameIdle, "long again once the page is left alone")
    }
}
