// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Foundation
@testable import OfficeApp

/// Unit tests never read or write the user's own settings (~/.config/starling/office-settings.txt): a test process,
/// however it is started, keeps settings, recent lists and recovery copies in a folder of its own. Tests pressing
/// Design > Set as Default wrote a word.design.default line there, which then failed other sessions' tests
/// (amd-2 #3499, amd-5; 2026-11-28).
final class SettingsIsolationTests: XCTestCase {
    func testTheUsersOwnSettingsFileDoesNotReachTheTests() {
        let config = homeDirectory() + "/.config/"
        XCTAssertFalse(OfficeSettings.settingsFile.hasPrefix(config), OfficeSettings.settingsFile)
        XCTAssertFalse(OfficeRecovery.untitled("docx").hasPrefix(config), OfficeRecovery.untitled("docx"))
        XCTAssertFalse(SiteRecent().directory.hasPrefix(config), SiteRecent().directory)
    }

    func testASettingSavedInATestStaysInTheTestsFolder() {
        let key = "unit.isolation.probe"
        OfficeSettings.setString(key, "1")
        let saved = (try? String(contentsOfFile: OfficeSettings.settingsFile, encoding: .utf8)) ?? ""
        XCTAssertTrue(saved.split(separator: "\n").contains { $0.hasPrefix(key + "=") })
        let real = (try? String(contentsOfFile: homeDirectory() + "/.config/starling/office-settings.txt", encoding: .utf8)) ?? ""
        XCTAssertFalse(real.split(separator: "\n").contains { $0.hasPrefix(key + "=") })
    }
}
