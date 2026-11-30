// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp

/// Each editor's window id must equal its .desktop entry's name (deb) or
/// exported id (Flatpak), or the dock shows one icon for all three.
final class OfficeAppIdTests: XCTestCase {
    func testDebIdsAreTheEntryNames() {
        XCTAssertEqual(OfficeAppId.of(.document, flatpakId: nil), "starling-writer")
        XCTAssertEqual(OfficeAppId.of(.workbook, flatpakId: nil), "starling-sheets")
        XCTAssertEqual(OfficeAppId.of(.presentation, flatpakId: ""), "starling-slides")
    }

    func testFlatpakIdsAreTheExportedIds() {
        let id = "build.starling.Office"
        XCTAssertEqual(OfficeAppId.of(.document, flatpakId: id), id)
        XCTAssertEqual(OfficeAppId.of(.workbook, flatpakId: id), id + ".Sheets")
        XCTAssertEqual(OfficeAppId.of(.presentation, flatpakId: id), id + ".Slides")
    }

    /// The shipped entries declare the same ids (build/office-gtk).
    func testDesktopEntriesDeclareTheIds() throws {
        var dir = URL(fileURLWithPath: #filePath)
        while dir.path != "/" && !FileManager.default.fileExists(atPath: dir.appendingPathComponent("build/office-gtk").path) {
            dir.deleteLastPathComponent()
        }
        for (kind, name) in [(DocumentKind.document, "writer"), (.workbook, "sheets"), (.presentation, "slides")] {
            let f = dir.appendingPathComponent("build/office-gtk/starling-\(name).desktop")
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertTrue(text.split(separator: "\n").contains("StartupWMClass=\(OfficeAppId.of(kind, flatpakId: nil))"), name)
        }
    }
}
