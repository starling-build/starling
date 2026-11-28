// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// W-ED-5: View > Navigation Pane opens Word's pane, its three tabs build, and its search finds text.
final class NavigationPaneHarnessTests: XCTestCase {
    func testPaneTabsAndSearch() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1440, 932))
        defer { ui.dispose() }
        ui.pump()
        ui.type("Alpha beta")
        ui.pump()
        XCTAssertTrue(ui.tap(text: "Heading 1"), "Heading 1 in the styles gallery"); ui.pump()
        XCTAssertTrue(ui.tap(text: "View")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Navigation Pane")); ui.pump()
        XCTAssertTrue(ui.has(text: "Navigation"))
        XCTAssertTrue(ui.texts().contains("Alpha beta"), "the heading listed: \(ui.texts().suffix(20))")
        XCTAssertTrue(ui.tap(text: "Pages")); ui.pump()
        XCTAssertTrue(ui.has(text: "1"))
        XCTAssertTrue(ui.tap(text: "Results")); ui.pump()
        XCTAssertTrue(ui.has(text: "Search for text in your document."))
        XCTAssertEqual(ui.overflowingFlexes(), 0)
    }

    /// The points test/scripts/writer-navpane.txt clicks, at the Mac window size (NAV_MARKS=file writes them).
    func testScriptPoints() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1440, 932))
        defer { ui.dispose() }
        ui.pump()
        for (text, style) in [("Alpha", "Heading 1"), ("Beta", "Heading 2"), ("Gamma", "Heading 1")] {
            ui.type(text); ui.pump()
            XCTAssertTrue(ui.tap(text: style)); ui.pump()
            ui.press(.enter); ui.pump()
            ui.type("Body text about \(text.lowercased()) and more."); ui.pump()
            ui.press(.enter); ui.pump()
        }
        XCTAssertTrue(ui.tap(text: "View")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Navigation Pane")); ui.pump()
        XCTAssertTrue(ui.has(text: "Gamma"))
        XCTAssertTrue(ui.has(tip: "Collapse"))
        var out = ""
        func record(_ head: String) {
            out += "# \(head)\n"
            for t in ["View", "Navigation Pane", "Alpha", "Beta", "Gamma", "Headings", "Pages", "Results", "Search document"] {
                if let c = ui.centre(ofText: t) { out += "\(t) \(c.dx),\(c.dy)\n" } else { out += "\(t) -\n" }
            }
            for t in ["Collapse", "Next result", "Previous result", "Close"] {
                if let c = ui.elements().first(where: { ($0.widget as? Tooltip)?.message == t }).flatMap({ $0.findRenderObject() as? RenderBox }) {
                    let o = c.localToGlobal(Offset(c.size.width / 2, c.size.height / 2)); out += "tip \(t) \(o.dx),\(o.dy)\n"
                } else { out += "tip \(t) -\n" }
            }
        }
        record("pane open")
        ui.tap(at: try XCTUnwrap(ui.centre(ofText: "Search document"))); ui.pump()
        ui.type("body"); ui.pump()
        XCTAssertTrue(ui.has(text: "Result 1 of 3") || ui.texts().contains { $0.hasSuffix("of 3") || $0 == "3 results" }, "\(ui.texts().suffix(12))")
        record("searching body")
        if let path = ProcessInfo.processInfo.environment["NAV_MARKS"], !path.isEmpty {
            FileManager.default.createFile(atPath: path, contents: Data(out.utf8))
        }
        // Clear the search, then drag Gamma onto Alpha: Gamma's section moves above Alpha's.
        XCTAssertTrue(ui.tap(tip: "Clear search")); ui.pump()
        let gamma = try XCTUnwrap(ui.centre(ofText: "Gamma")), alpha = try XCTUnwrap(ui.centre(ofText: "Alpha"))
        ui.drag(from: gamma, to: Offset(alpha.dx, alpha.dy - 4)); ui.pump()
        let g2 = try XCTUnwrap(ui.centre(ofText: "Gamma")), a2 = try XCTUnwrap(ui.centre(ofText: "Alpha"))
        XCTAssertLessThan(g2.dy, a2.dy, "Gamma dragged above Alpha")
    }

    /// Mac job 124: after a heading click or a drag in the pane, the document
    /// has the keyboard again, so Cmd+Z undoes in the document, not the empty search box.
    func testHeadingClickAndDropGiveTheDocumentFocus() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1440, 932))
        defer { ui.dispose() }
        ui.pump()
        for text in ["Alpha", "Beta"] {
            ui.type(text); ui.pump()
            XCTAssertTrue(ui.tap(text: "Heading 1")); ui.pump()
            ui.press(.enter); ui.pump()
            ui.type("Body \(text)."); ui.pump()
            ui.press(.enter); ui.pump()
        }
        XCTAssertTrue(ui.tap(text: "View")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Navigation Pane")); ui.pump()
        func label() -> String? { FocusManager.instance.focusedNode?.debugLabel }
        ui.tap(at: try XCTUnwrap(ui.centre(ofText: "Search document"))); ui.pump()
        XCTAssertNotEqual(label(), "Writer document", "the search box has the keyboard")
        ui.tap(at: try XCTUnwrap(ui.centre(ofText: "Beta"))); ui.pump()
        XCTAssertEqual(label(), "Writer document")
        // Drag Beta above Alpha: the section moves and the document has the keyboard.
        ui.tap(at: try XCTUnwrap(ui.centre(ofText: "Search document"))); ui.pump()
        let from = try XCTUnwrap(ui.centre(ofText: "Beta")), to = try XCTUnwrap(ui.centre(ofText: "Alpha"))
        ui.drag(from: from, to: Offset(to.dx, to.dy - 6)); ui.pump()
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        XCTAssertEqual(session.controller.document.paragraphs.first?.text, "Beta")
        XCTAssertEqual(label(), "Writer document")
    }
}
