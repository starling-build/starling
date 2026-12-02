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

    func testTheFinishedLayoutIsTheWholeDocumentsAndItWasDrawnAPrefixAtATime() throws {
        let doc = Self.document()
        let result = opened(doc)
        XCTAssertGreaterThan(result.partial, 0, "pages were drawn before the layout was complete")
        let expected = whole(doc).lineDump(doc)
        XCTAssertFalse(result.dump.isEmpty)
        XCTAssertEqual(result.dump, expected)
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
        let limit = Int(env["PROGRESSIVE_DOCS"] ?? "") ?? 12
        var checked = 0, partialFiles = 0, differing: [String] = []
        for name in names where checked < limit {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)), data.count > 60_000,
                  let parsed = try? DocxFormat.read(data), parsed.document.paragraphs.count >= RichEditableState.progressiveMinimum else { continue }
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
            let expected = whole(parsed.document, setup, theme).lineDump(parsed.document)
            FileHandle.standardError.write(Data("progressive: \(name) \(parsed.document.paragraphs.count) paragraphs, \(result.partial) partial frames, \(result.dump == expected ? "same" : "DIFFERENT")\n".utf8))
            if result.dump != expected { differing.append("\(name) (\(parsed.document.paragraphs.count) paragraphs, \(result.partial) partial frames)") }
        }
        if checked == 0 { throw XCTSkip("no large file in the corpus folder") }
        XCTAssertEqual(differing, [], "\(checked) files opened progressively")
        XCTAssertGreaterThan(partialFiles, 0, "some of them were drawn before they were laid out")
    }
}
