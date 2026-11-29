import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// U-PERF-1: typing latency and scroll frame time in large documents, through the real key and wheel paths
/// (event, then build, layout and paint of the frame it causes; raster is the GPU's and is not in here).
/// Off by default: PERF_BENCH=1 runs it and prints one line per document. Documents come from the corpus cache.
final class PerfBenchTests: XCTestCase {
    private static let corpus = "/data/corpus-cache/test/corpus/"

    private func doc(_ rel: String) throws -> String {
        guard ProcessInfo.processInfo.environment["PERF_BENCH"] == "1" else { throw XCTSkip("PERF_BENCH=1 runs the benchmark") }
        let path = Self.corpus + rel
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("\(rel) not in the corpus cache") }
        return path
    }

    private func ms(_ f: () -> Void) -> Double {
        let t = DispatchTime.now().uptimeNanoseconds
        f()
        return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
    }

    private func report(_ name: String, _ what: String, _ samples: [Double]) {
        let s = samples.sorted()
        guard !s.isEmpty else { return }
        let med = s[s.count / 2], p95 = s[min(s.count - 1, Int(Double(s.count) * 0.95))]
        let line = "PERF \(name) \(what): median \(String(format: "%.1f", med)) ms, p95 \(String(format: "%.1f", p95)) ms, max \(String(format: "%.1f", s.last!)) ms (n=\(s.count))\n"
        FileHandle.standardError.write(line.data(using: .utf8)!)
    }

    private func app(_ home: Widget) -> WidgetTester {
        WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: home, title: "Perf"), size: Size(1440, 932))
    }

    /// How long the main thread is held past `seconds` of idle: what runs once typing stops (AutoSave's write two
    /// seconds after the last edit, deferred spelling) shows here as time past the wait.
    private func idle(_ seconds: Double) -> Double {
        let t = DispatchTime.now().uptimeNanoseconds
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        return max(0, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6 - seconds * 1000)
    }

    private func word(_ name: String, _ rel: String) throws {
        // (A copy in a folder of its own: AutoSave writes its recovery copy beside the file.)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-bench-\(getpid())").path
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/" + (rel as NSString).lastPathComponent
        try FileManager.default.copyItem(atPath: try doc(rel), toPath: path)
        var ui: WidgetTester!
        let open = ms { ui = app(OfficeShell(initialPath: path)); ui.pump() }
        report(name, "open", [open])
        let c = ui.state(OfficeShellState.self)!.session.controller
        XCTAssertGreaterThan(c.document.paragraphs.count, 100)
        let centre = Offset(720, 500)
        if name == "word-en-177p" { firstPageCell(ui, c) }
        // Type in the middle of the document: put the caret there and scroll it into view, then type letters.
        c.moveTo(RichPosition(paragraph: c.document.paragraphs.count / 2, offset: 0), extend: false)
        ui.pump()
        ui.tap(at: centre); ui.pump()
        var typing: [Double] = []
        for i in 0..<40 { typing.append(ms { ui.type(i % 6 == 5 ? " " : "x") }) }
        report(name, "typing", typing)
        report(name, "idle after typing", [idle(4)])
        var save: [Double] = []
        save.append(ms { _ = try? DocxFormat.write(c.document, pageSetup: ui.state(OfficeShellState.self)!.session.pageSetup) })
        report(name, "docx write", save)
        // Then in a table cell, about the middle of the document's tables.
        let cells = c.document.paragraphs.indices.filter { c.document.paragraphs[$0].cell != nil }
        if !cells.isEmpty {
            c.moveTo(RichPosition(paragraph: cells[cells.count / 2], offset: 0), extend: false)
            ui.pump()
            var cell: [Double] = []
            for i in 0..<10 { cell.append(ms { ui.type(i % 6 == 5 ? " " : "x") }) }
            report(name, "typing in a cell", cell)
            report(name, "idle after a cell", [idle(4)])
            report(name, "docx write after a cell", [ms { _ = try? DocxFormat.write(c.document, pageSetup: ui.state(OfficeShellState.self)!.session.pageSetup) }])
            // The middle row of the document's longest table.
            var rows: [String: Int] = [:]
            for p in c.document.paragraphs { if let r = p.cell { rows[r.table] = max(rows[r.table] ?? 0, r.row) } }
            if let big = rows.max(by: { $0.value < $1.value }),
               let i = c.document.paragraphs.firstIndex(where: { $0.cell?.table == big.key && $0.cell?.row == big.value / 2 }) {
                c.moveTo(RichPosition(paragraph: i, offset: 0), extend: false)
                ui.pump()
                var cell: [Double] = []
                for k in 0..<10 { cell.append(ms { ui.type(k % 6 == 5 ? " " : "x") }) }
                report(name, "typing in the longest table (\(big.value + 1) rows)", cell)
            }
        }
        var scroll: [Double] = []
        for i in 0..<60 { scroll.append(ms { ui.scroll(at: centre, delta: Offset(0, i < 30 ? 120 : -120)); ui.pump() }) }
        report(name, "scroll", scroll)
        ui.dispose()
    }

    /// bug65649's first table, as the Mac timing does it: click the cell "39 921 700,00 руб." (row "Сумма контракта")
    /// at (691, 494) with the page at the top, then type after "39 921 7". (Here the cell is found by its text: the
    /// window's chrome differs from the Mac's, so that point lands elsewhere.)
    private func firstPageCell(_ ui: WidgetTester, _ c: RichDocumentController) {
        guard let p = c.document.paragraphs.firstIndex(where: { $0.cell != nil && $0.text.contains("39\u{A0}921\u{A0}7") }) else {
            return XCTFail("no cell holds 39 921 7 (with no-break spaces)")
        }
        let text = c.document.paragraphs[p].text
        let r = text.range(of: "39\u{A0}921\u{A0}7")!
        let off = text.utf16.distance(from: text.startIndex, to: r.upperBound)
        ui.tap(at: Offset(720, 500)); ui.pump()   // focus the editor
        c.moveTo(RichPosition(paragraph: p, offset: off), extend: false)
        ui.pump()
        var keys: [Double] = []
        for k in 0..<10 { keys.append(ms { ui.type(k % 6 == 5 ? " " : "1") }) }
        XCTAssertTrue(c.document.paragraphs[p].text.contains("39\u{A0}921\u{A0}711111 1111"), c.document.paragraphs[p].text)
        report("word-en-177p", "typing in the first-page cell", keys)
    }

    func testWordLongChinese() throws { try word("word-zh-322p", "docx/docs/zh-0978dee9c142818cce8010cdab832a86b8bd9411d76754fee51226ff61db7279.docx") }
    func testWordLongEnglish() throws { try word("word-en-177p", "docx/docs/bug65649.docx") }
}
