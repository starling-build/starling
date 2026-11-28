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

    private func word(_ name: String, _ rel: String) throws {
        let path = try doc(rel)
        var ui: WidgetTester!
        let open = ms { ui = app(OfficeShell(initialPath: path)); ui.pump() }
        report(name, "open", [open])
        let c = ui.state(OfficeShellState.self)!.session.controller
        XCTAssertGreaterThan(c.document.paragraphs.count, 100)
        let centre = Offset(720, 500)
        // Type in the middle of the document: put the caret there and scroll it into view, then type letters.
        c.moveTo(RichPosition(paragraph: c.document.paragraphs.count / 2, offset: 0), extend: false)
        ui.pump()
        ui.tap(at: centre); ui.pump()
        var typing: [Double] = []
        for i in 0..<40 { typing.append(ms { ui.type(i % 6 == 5 ? " " : "x") }) }
        report(name, "typing", typing)
        var scroll: [Double] = []
        for i in 0..<60 { scroll.append(ms { ui.scroll(at: centre, delta: Offset(0, i < 30 ? 120 : -120)); ui.pump() }) }
        report(name, "scroll", scroll)
        ui.dispose()
    }

    func testWordLongChinese() throws { try word("word-zh-322p", "docx/docs/zh-0978dee9c142818cce8010cdab832a86b8bd9411d76754fee51226ff61db7279.docx") }
    func testWordLongEnglish() throws { try word("word-en-177p", "docx/docs/bug65649.docx") }
}
