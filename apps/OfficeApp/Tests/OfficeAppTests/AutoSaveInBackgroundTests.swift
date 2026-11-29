import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// AutoSave's timed write runs off the main thread (a long document's save froze the window after every pause in
/// typing). It writes the document as it was when the timer fired: typing on while it writes must neither wait for
/// it nor reach the file, and the document stays unsaved until a write that holds the newer text.
final class AutoSaveInBackgroundTests: XCTestCase {
    private func text(_ path: String) -> String {
        guard let opened = try? OfficeFormats.read(path) else { return "" }
        return opened.document.paragraphs.map(\.text).joined(separator: "\n")
    }

    func testTypingDuringATimedSaveNeitherWaitsNorReachesTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("autosave-bg-\(getpid())").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/doc.docx"
        try OfficeFormats.write(RichDocument(paragraphs: [RichParagraph(text: "Start")]), to: path)

        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: path),
                                        title: "Test"), size: Size(1280, 800))
        ui.pump()
        let state = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = state.session.controller
        state.session.autoSave = true
        c.moveTo(RichPosition(paragraph: 0, offset: 5), extend: false)
        c.insertText(" one")
        ui.pump()
        XCTAssertTrue(state.session.dirty)

        // Hold the queue, so the write is still waiting while the typing goes on.
        let hold = DispatchSemaphore(value: 0)
        OfficeShellState.saveQueue.async { hold.wait() }
        state._autosaveNow(inBackground: true)   // returns at once: the write is queued behind the hold
        c.insertText(" two")
        ui.pump()
        hold.signal()
        OfficeShellState.saveQueue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.1)); ui.pump()

        XCTAssertEqual(text(path), "Start one", "the timed save wrote something other than the document as it was")
        XCTAssertTrue(state.session.dirty, "typed after the save began, yet marked saved")

        // The window closing writes at once, with everything typed.
        state._autosaveNow()
        XCTAssertEqual(text(path), "Start one two")
        XCTAssertFalse(state.session.dirty)
        ui.dispose()
    }
}
