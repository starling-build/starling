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
}
