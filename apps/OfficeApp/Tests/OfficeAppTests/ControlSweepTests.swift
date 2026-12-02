import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// Taps every icon button of each shell's ribbon, tab by tab, each on a fresh shell (a dialog left open by one
/// tap would otherwise swallow the next), and lists the ones that change neither the model, the view state nor
/// what is on screen. Such a button is dead: wire it or hide it.
final class ControlSweepTests: XCTestCase {
    override func setUp() { SweepWatchdog.arm(self) }
    override func tearDown() { SweepWatchdog.disarm() }
    private func app(_ home: Widget) -> WidgetTester {
        // 1500 wide: the Writer Home ribbon is 1377 pt on macOS (the UI font there is wider than on Linux), over the 1240 the
        // ribbon's viewport has at 1280, so its last control ("All styles") sat outside the viewport and a tap on it hit the page.
        WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: home, title: "Test"), size: Size(1500, 800))
    }

    private static let tabs = ["Home", "Insert", "Design", "Layout", "Transitions", "Review", "View", "Data", "Formulas", "Page Layout", "Draw", "References", "Animations", "Slide Show", "Mailings"]

    /// `make` builds a shell and returns it with a closure reading its model and view state.
    private func sweep(_ name: String, only: Set<String>? = nil, _ make: () -> (WidgetTester, () -> String)) -> [String] {
        var dead: [String] = []
        let (probe, _) = make()
        let tabs = Self.tabs.filter { probe.has(text: $0) }
        for tab in tabs {
            probe.tap(text: tab)
            // The shell is reused while taps change nothing (a dead control leaves it as it was); a tap that changed
            // something gets a fresh shell for the next control.
            var live: (WidgetTester, () -> String)?
            for tip in Array(Set(probe.tips())).sorted() {
                if let only, !only.contains(tip) { continue }
                if live == nil { let l = make(); l.0.tap(text: tab); live = l }
                let (ui, state) = live!
                let before = (state(), ui.texts().sorted(), ui.tips().sorted())
                guard ui.tap(tip: tip) else { continue }
                let after = (state(), ui.texts().sorted(), ui.tips().sorted())
                if before == after { dead.append("\(name)/\(tab)/\(tip)") } else {
                    // A menu or dialog it opened closes on Escape; if that leaves the shell as it was, the shell is reusable.
                    for _ in 0..<3 where (state(), ui.texts().sorted(), ui.tips().sorted()) != before { ui.press(.escape); ui.pump() }
                    if (state(), ui.texts().sorted(), ui.tips().sorted()) != before { live = nil }
                }
            }
        }
        return dead
    }

    /// Controls that rightly do nothing on a fresh shell: they act on an edit history, an open edit, a
    /// selection or a state they are already in. Anything else dead is a bug.
    /// (Written the Mac way, run through `.keys`: a tip spells its chord for the platform, "⌘Z" here and "Ctrl+Z" on Linux.)
    private static let idle: Set<String> = Set([
        "Redo (⇧⌘Z)", "Undo (⌘Z)", "Decrease", "Cancel", "Enter", "Double-click to rename",
        "Direction and sequence", "Normal", "Print Layout",
        // Greyed, as PowerPoint's: they act on the selected shape or its animation, and a blank slide has neither.
        "Direction, amount and sequence", "Entrance, emphasis, exit and motion path effects",
        "Another effect on the selected shape, after its others", "Start the animation when a shape is clicked",
        // Greyed, as PowerPoint's: a blank slide has no transition, so there are no effect options.
        "Effect Options",
        // Greyed or inert as PowerPoint's: they act on the selected shape's text, and a blank slide has none selected.
        "Direction of the text in the shape", "Top, middle or bottom of the shape", "Columns in the shape", "Text Options",
        // Nothing to select on a fresh blank slide (an icon-only button of the Editing group once that group gives way).
        "Select All",
        // Already the paragraph's state in the fixture (left, no indent, no formatting): idempotent.
        "Align Left", "Decrease Indent", "Clear All Formatting", "Left-to-Right Text Direction",
    ].map(\.keys))
    /// Slides has no selection fixture here yet, so its formatting controls cannot be told from dead ones.
    private static let slidesFormatting: Set<String> = Set([
        "Align Left", "Align Right", "Center", "Justify", "Bold (⌘B)", "Italic (⌘I)", "Underline (⌘U)",
        "Strikethrough", "Subscript", "Superscript", "Bullets", "Numbering", "Increase Indent", "Decrease Indent",
        "Clear All Formatting",
    ].map(\.keys))

    private func names(_ l: [String]) -> Set<String> { Set(l.map { String($0.split(separator: "/", maxSplits: 2)[2]) }) }

    func testNoControlIsDead() {
        func writer(selected: Bool) -> () -> (WidgetTester, () -> String) {
            {
                let ui = self.app(OfficeShell(initialPath: nil, startBlank: true))
                let s = ui.state(OfficeShellState.self)!
                if selected { s.session.controller.insertText("Some text to format"); s.session.controller.selectAll() }
                return (ui, { "\(s.session.controller.revision) \(s.session.zoom) \(s.session.viewMode) \(s.session.showMarks) \(String(describing: s.session.controller.inkTool)) \(s.session.controller.inkColor.toARGB32())" })
            }
        }
        // Dead on an empty page and still dead with text selected.
        // (Only what is dead on the empty page can be dead in both, so the second pass tries just those.)
        let deadEmpty = names(sweep("Writer", writer(selected: false)))
        let w = deadEmpty.intersection(names(sweep("Writer", only: deadEmpty, writer(selected: true))))
        let p = names(sweep("Slides") {
            let ui = self.app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
            let s = ui.state(SlidesShellState.self)!
            // Zoomed in, so "Fit slide to window" has something to change.
            s.session.deck!.setViewZoom(percent: 150)
            // The Draw tab's tool and colour are deck state too: a colour button picks the pen, which changes neither text nor tip.
            return (ui, { "\(s.session.deck!.revision) \(s.session.slidesSorter) \(s.session.deck!.viewPercent) \(String(describing: s.session.deck!.drawTool)) \(s.session.deck!.drawColor.toARGB32())" })
        })
        let x = names(sweep("Sheets") {
            let ui = self.app(SheetsShell(initialPath: nil, onSwitch: { _, _ in }))
            let s = ui.state(SheetsShellState.self)!
            return (ui, { "\(s.session.workbook!.revision)" })
        })
        XCTAssertEqual(w.subtracting(Self.idle).sorted(), [], "Writer controls that do nothing: wire or hide them")
        XCTAssertEqual(p.subtracting(Self.idle).subtracting(Self.slidesFormatting).sorted(), [], "Slides controls that do nothing")
        XCTAssertEqual(x.subtracting(Self.idle).sorted(), [], "Sheets controls that do nothing")
    }
}
