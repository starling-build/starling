// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The in-app open / save / folder panel lists a folder of hundreds of files: the list scrolls (wheel, trackpad, scrollbar,
/// keys) and a file past the first screenful can be reached and chosen.
final class FilePanelScrollTests: XCTestCase {
    private var dir = ""

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "filepanel-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for i in 0 ..< 300 {
            FileManager.default.createFile(atPath: dir + "/file-" + String(format: "%03d", i) + ".docx", contents: Data())
        }
        for i in 0 ..< 5 { try FileManager.default.createDirectory(atPath: dir + "/folder-\(i)", withIntermediateDirectories: false) }
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    private func panel(_ mode: FilePanelMode, _ done: @escaping (String?) -> Void) -> WidgetTester {
        let w = FluentFilePanel(mode: mode, initialDirectory: dir, suggestedName: "x.docx", extensions: ["docx"], onDone: done)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: Padding(padding: EdgeInsets(all: 24), child: w), title: "Test"), size: Size(1000, 700))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        return ui
    }

    func testTheFirstFilesShowAndTheLastIsOffScreen() {
        let ui = panel(.open) { _ in }
        XCTAssertTrue(ui.has(text: "file-000.docx"))
        XCTAssertFalse(ui.has(text: "file-299.docx"), "a lazy list builds only what is on screen")
    }

    func testTheWheelScrollsTheListToTheLastFile() {
        var chosen: String?
        let ui = panel(.open) { chosen = $0 }
        let at = Offset(600, 300)
        for _ in 0 ..< 200 { ui.scroll(at: at, delta: Offset(0, 400)) }
        XCTAssertTrue(ui.has(text: "file-299.docx"), "the wheel reaches the end of the folder")
        XCTAssertFalse(ui.has(text: "file-000.docx"))
        XCTAssertTrue(ui.tap(text: "file-299.docx"))
        XCTAssertTrue(ui.tap(text: "Open"))
        XCTAssertEqual(chosen?.lastPathComponent, "file-299.docx")
    }

    /// A list tile sets its own default text style (colour and size, no font), so a name with no style of its own had
    /// no font and drew nothing on the Mac: icons down the list, no names.
    func testEveryNameInThePanelHasAFont() {
        let ui = panel(.open) { _ in }
        let named = ui.elements().compactMap { $0.widget as? Text }
            .filter { $0.data == "file-000.docx" || $0.data == "Documents" || $0.data == "folder-0" }
        XCTAssertEqual(named.count, 3, "a file, a folder and a place are on screen")
        for t in named { XCTAssertNotNil(t.style?.fontFamily, "\(t.data ?? ""): drawn in no font") }
    }

    /// The report: a two-finger trackpad scroll did nothing (the wheel did), because the framework's Scrollable took
    /// only pointer drags and wheel signals, not a trackpad's pan/zoom.
    func testATrackpadScrollsTheListBothWays() {
        let ui = panel(.open) { _ in }
        let at = Offset(600, 300)
        for _ in 0 ..< 200 { ui.trackpadScroll(at: at, delta: Offset(0, -400)) }
        XCTAssertTrue(ui.has(text: "file-299.docx"), "fingers moving up take the list to its end")
        XCTAssertFalse(ui.has(text: "file-000.docx"))
        for _ in 0 ..< 200 { ui.trackpadScroll(at: at, delta: Offset(0, 400)) }
        XCTAssertTrue(ui.has(text: "file-000.docx"), "and back to the top")
    }

    // MARK: Keyboard

    func testTheArrowKeysChooseAndEnterOpens() {
        var chosen: String?
        let ui = panel(.open) { chosen = $0 }
        for _ in 0 ..< 6 { ui.press(.down) }       // five folders, then file-000
        XCTAssertTrue(ui.press(.enter))
        XCTAssertEqual(chosen?.lastPathComponent, "file-000.docx")
        ui.press(.up)                              // back to the last folder: nothing to open
    }

    func testEndPageDownAndHomeScrollTheSelectionIntoView() {
        var chosen: String?
        let ui = panel(.open) { chosen = $0 }
        ui.press(.end)
        XCTAssertTrue(ui.has(text: "file-299.docx"), "End shows the last file")
        XCTAssertFalse(ui.has(text: "folder-0"))
        ui.press(.home)
        XCTAssertTrue(ui.has(text: "folder-0"), "Home shows the first entry")
        for _ in 0 ..< 5 { ui.press(.pageDown) }
        XCTAssertFalse(ui.has(text: "folder-0"), "Page Down moves a screenful at a time")
        for _ in 0 ..< 100 { ui.press(.down) }
        XCTAssertTrue(ui.press(.enter))
        XCTAssertNotNil(chosen)
        // Whatever the keys chose is on screen.
        XCTAssertTrue(ui.has(text: chosen!.lastPathComponent), "the chosen row is scrolled into view")
    }

    func testTypingANameJumpsToIt() {
        var chosen: String?
        let ui = panel(.open) { chosen = $0 }
        ui.type("file-2")
        XCTAssertTrue(ui.press(.enter))
        XCTAssertEqual(chosen?.lastPathComponent, "file-200.docx")
    }

    /// The keys the list does not use are the shell's (Esc closes the page, the Ctrl chords work): the panel takes no
    /// focus of its own. (BrowserShortcutTests found it: Ctrl+O opened Open and every later chord was swallowed.)
    func testKeysTheListDoesNotUseGoOnToTheFocusedEditor() {
        let ui = panel(.open) { _ in }
        var seen: [Int64] = []
        let editor = FocusNode(debugLabel: "editor")
        editor.onKeyData = { seen.append($0.logical); return true }
        editor.requestFocus()
        defer { editor.dispose() }
        ui.press(.escape); ui.press(.tab)
        XCTAssertEqual(seen.count, 4, "Esc and Tab, down and up each, reached the editor")
        let main: Int64 = KeyModifiers.primary == .meta ? 0xFFE7 : 0xFFE3
        _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: .down, physical: 0, logical: main, character: nil, synthesized: false))
        ui.type("f")
        _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: .up, physical: 0, logical: main, character: nil, synthesized: false))
        XCTAssertTrue(seen.contains(Int64(("f" as Character).unicodeScalars.first!.value)), "a Ctrl chord is not the list's")
        let before = seen.count
        ui.press(.down)
        XCTAssertEqual(seen.count, before + 1, "but the arrows are: its key-down was taken, only the key-up went on")
    }

    /// Save As: the name box has the keys until a row is clicked, so typing and the arrows edit the name.
    func testSaveAsKeepsTheKeysInTheNameBoxUntilARowIsClicked() {
        let ui = panel(.save) { _ in }
        XCTAssertFalse(ui.press(.down), "no list keys before a row is clicked")
        ui.type("zz")
        XCTAssertTrue(ui.has(text: "file-000.docx"))
    }

    func testTheSaveListKeysWorkOnceARowIsClicked() {
        var chosen: String?
        let ui = panel(.save) { chosen = $0 }
        XCTAssertTrue(ui.tap(text: "file-000.docx"))
        ui.press(.down)
        XCTAssertTrue(ui.press(.enter))
        XCTAssertEqual(chosen?.lastPathComponent, "file-001.docx", "Down chose the next file and Enter saved over it")
    }

    // MARK: Scrollbar

    private func scrollbar(_ ui: WidgetTester) -> (origin: Offset, size: Size)? {
        guard let e = ui.elements().first(where: { $0.widget is PanelScrollbar }),
              let box = e.findRenderObject() as? RenderBox else { return nil }
        return (box.localToGlobal(Offset.zero), box.size)
    }

    func testTheThumbDragsAndTheTrackPages() {
        let ui = panel(.open) { _ in }
        guard let bar = scrollbar(ui) else { return XCTFail("a folder of 300 files has a scrollbar") }
        let x = bar.origin.dx + bar.size.width - 5
        ui.drag(from: Offset(x, bar.origin.dy + 10), to: Offset(x, bar.origin.dy + 110))
        XCTAssertFalse(ui.has(text: "folder-0"), "dragging the thumb moved the list")
        let before = ui.texts().first { $0.hasPrefix("file-") }
        ui.tap(at: Offset(x, bar.origin.dy + bar.size.height - 5))
        XCTAssertNotEqual(ui.texts().first { $0.hasPrefix("file-") }, before, "a click below the thumb pages down")
    }

    func testAShortFolderHasNoScrollbar() {
        let few = NSTemporaryDirectory() + "filepanel-few-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: few, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: few) }
        for i in 0 ..< 3 { FileManager.default.createFile(atPath: few + "/a\(i).docx", contents: Data()) }
        let w = FluentFilePanel(mode: .open, initialDirectory: few, extensions: ["docx"], onDone: { _ in })
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
            home: Padding(padding: EdgeInsets(all: 24), child: w), title: "Test"), size: Size(1000, 700))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        XCTAssertTrue(ui.has(text: "a0.docx"))
        XCTAssertNotNil(scrollbar(ui), "the track is there")
        XCTAssertFalse(ui.elements().contains { ($0.widget as? Positioned)?.height != nil && $0.widget is Positioned && ($0.widget as! Positioned).left == 2 },
                       "but it draws no thumb when everything fits")
    }

    /// A list inside a scrolling page: the fingers move the list under them, not the page too (the innermost scrollable
    /// of an axis takes a trackpad gesture, as a drag does in Flutter); a page with nothing under the fingers still moves.
    func testATrackpadMovesOnlyTheInnerListOfANest() {
        let page = ScrollController(), inner = ScrollController()
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SingleChildScrollView(controller: page, child:
            Column(children: [
                SizedBox(width: 400, height: 300, child: ListView(controller: inner, itemExtent: 25, itemCount: 100) { _, i in Text("row \(i)") }),
                SizedBox(width: 400, height: 2000, child: nil),
            ])), title: "Test"), size: Size(600, 500))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        ui.trackpadScroll(at: Offset(100, 100), delta: Offset(0, -200))
        XCTAssertEqual(inner.offset, 200, accuracy: 1, "the list under the fingers moved")
        XCTAssertEqual(page.offset, 0, accuracy: 0.5, "and the page did not")
        ui.trackpadScroll(at: Offset(100, 400), delta: Offset(0, -150))
        XCTAssertEqual(page.offset, 150, accuracy: 1, "fingers over the page itself move the page")
        XCTAssertEqual(inner.offset, 200, accuracy: 0.5)
    }

    func testTheSavePanelListScrollsToo() {
        let ui = panel(.save) { _ in }
        for _ in 0 ..< 200 { ui.scroll(at: Offset(600, 300), delta: Offset(0, 400)) }
        XCTAssertTrue(ui.has(text: "file-299.docx"))
    }

    // MARK: Inside the apps' File page

    /// The panel as a person meets it: File, then Open (or Save As) in each app, over a folder of 300 files.
    /// The panel as a person meets it: File, then Open (or Save As) in each app, over a folder of 300 files.
    private func fileTab(_ home: Widget, _ item: String, file: StaticString = #filePath, line: UInt = #line) -> WidgetTester {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: home, title: "Test"), size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        XCTAssertTrue(ui.tap(text: "File"), file: file, line: line); ui.pump()
        XCTAssertTrue(ui.tap(text: item), file: file, line: line); ui.pump()
        ui.state(FluentFilePanelState.self)?.show(folder: dir)
        ui.pump()
        return ui
    }

    private func scrollsToTheEnd(_ ui: WidgetTester, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(ui.state(FluentFilePanelState.self), "the panel is on screen", file: file, line: line)
        XCTAssertTrue(ui.has(text: "file-000.docx"), "the folder is listed", file: file, line: line)
        XCTAssertFalse(ui.has(text: "file-299.docx"), file: file, line: line)
        for _ in 0 ..< 200 { ui.scroll(at: Offset(800, 500), delta: Offset(0, 400)) }
        XCTAssertTrue(ui.has(text: "file-299.docx"), "the wheel reaches the end of the folder", file: file, line: line)
    }

    func testWriterOpenScrolls() { scrollsToTheEnd(fileTab(OfficeShell(initialPath: nil, startBlank: true), "Open")) }
    func testWriterSaveAsScrolls() { scrollsToTheEnd(fileTab(OfficeShell(initialPath: nil, startBlank: true), "Save As")) }
    func testSlidesOpenScrolls() { scrollsToTheEnd(fileTab(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), "Open")) }
    func testSheetsOpenScrolls() { scrollsToTheEnd(fileTab(SheetsShell(initialPath: nil, onSwitch: { _, _ in }), "Open")) }
}
