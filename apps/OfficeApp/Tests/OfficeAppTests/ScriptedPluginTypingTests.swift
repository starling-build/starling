import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// The scripted typist plays the text-input plugin: each key is the plugin's editing state with the letter typed in.
/// The editor takes that state without sending it back, so the typist must start each key from the state it pushed
/// last, not from the last one the editor sent: from the stale one, ten keys left only the tenth letter (bug65649 on
/// the Mac, where a long relayout kept the editor from sending a fresh state between keys).
final class ScriptedPluginTypingTests: XCTestCase {
    func testTenKeysThroughThePluginKeepAllTenLetters() throws {
        let wasEnabled = TextInputChannel.enabled, wasSender = PlatformDispatcher.instance.platformMessageSender
        TextInputChannel.enabled = true
        PlatformDispatcher.instance.platformMessageSender = { _, _, reply in reply?(nil) }
        defer { TextInputChannel.enabled = wasEnabled; PlatformDispatcher.instance.platformMessageSender = wasSender }
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Start ")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        c.moveTo(RichPosition(paragraph: 0, offset: 6), extend: false)
        ui.pump()
        XCTAssertGreaterThanOrEqual(TextInputChannel.activeClient, 0, "the editor is attached to the plugin")
        for ch in "abcdefghij" {
            XCTAssertTrue(TextInputChannel.playTyping(String(ch)))
            ui.pump()
        }
        XCTAssertEqual(c.document.paragraphs[0].text, "Start abcdefghij")
    }
}
