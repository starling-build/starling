// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The iPad's software keyboard Return: UIKit's text-input plugin reports the newline action FIRST, then its own text
// with the "\n" in it. A Mac reports them the other way round. Taken in UIKit's order, the late "text\n" landed in the
// new, empty paragraph the action had just made and copied the old paragraph into it (iPad, 2026-11-29).

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

final class SoftKeyboardReturnTests: XCTestCase {
    private func settle(_ ui: WidgetTester) { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }

    private func play(_ method: String, _ payload: Any) {
        let body: [String: Any] = ["method": method, "args": [TextInputChannel.activeClient, payload]]
        let data = try! JSONSerialization.data(withJSONObject: body)
        MainActor.assumeIsolated { channelBuffers.push("flutter/textinput", data) { _ in } }
    }

    /// The plugin's own state after it put "\n" in at the caret of what it last heard.
    private func pluginNewline() -> [String: Any] {
        var st = TextInputChannel.lastEditingState ?? [:]
        let u = Array(((st["text"] as? String) ?? "").utf16)
        let at = min(u.count, max(0, st["selectionExtent"] as? Int ?? u.count))
        st["text"] = String(decoding: Array(u[..<at]) + [10] + Array(u[at...]), as: UTF16.self)
        st["selectionBase"] = at + 1; st["selectionExtent"] = at + 1
        return st
    }

    private func run(order uikit: Bool, caret: Int?) throws -> [String] {
        let wasEnabled = TextInputChannel.enabled, wasSender = PlatformDispatcher.instance.platformMessageSender
        TextInputChannel.enabled = true
        PlatformDispatcher.instance.platformMessageSender = { _, _, reply in reply?(nil) }
        defer { TextInputChannel.enabled = wasEnabled; PlatformDispatcher.instance.platformMessageSender = wasSender }
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "First"), RichParagraph(text: "Last line")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "T"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        c.moveTo(RichPosition(paragraph: 1, offset: caret ?? 9), extend: false)
        ui.pump()
        for _ in 0 ..< 3 {
            let st = pluginNewline()
            if uikit {
                play("TextInputClient.performAction", "TextInputAction.newline")
                play("TextInputClient.updateEditingState", st)
            } else {
                play("TextInputClient.updateEditingState", st)
                play("TextInputClient.performAction", "TextInputAction.newline")
            }
            ui.pump()
        }
        return c.document.paragraphs.map(\.text)
    }

    func testReturnsAtTheEndInUIKitOrderMakeEmptyParagraphs() throws {
        XCTAssertEqual(try run(order: true, caret: nil), ["First", "Last line", "", "", ""])
    }

    func testAReturnMidParagraphInUIKitOrderSplitsIt() throws {
        XCTAssertEqual(try run(order: true, caret: 4), ["First", "Last", "", "", " line"])
    }

    func testTheMacOrderStillWorks() throws {
        XCTAssertEqual(try run(order: false, caret: nil), ["First", "Last line", "", "", ""])
        XCTAssertEqual(try run(order: false, caret: 4), ["First", "Last", "", "", " line"])
    }
}
