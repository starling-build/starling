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
