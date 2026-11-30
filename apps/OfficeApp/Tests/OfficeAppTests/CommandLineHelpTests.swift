// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp

final class CommandLineHelpTests: XCTestCase {
    func testHelpListsThePublicHeadlessModesOnly() throws {
        for flag in ["--help", "-h"] {
            let text = try XCTUnwrap(CommandLineHelp.response(for: ["/usr/bin/starling-office", flag], version: "0.6.0"))
            XCTAssertTrue(text.hasPrefix("Starling Office"))
            for mode in ["--convert", "--sheet-pdf", "--deck-pdf", "--site-build", "--site-publish", "--version", "--help"] {
                XCTAssertTrue(text.contains(mode), "\(flag): usage lacks \(mode)")
            }
            for lab in ["--bench", "--layout", "--trace-rules", "--xls-dump", "--doc-parts", "--paint-pages", "--read-bench"] {
                XCTAssertFalse(text.contains(lab + " "), "\(flag): usage shows lab flag \(lab)")
            }
            XCTAssertTrue(text.contains("starling-office [file]"))
        }
    }

    func testVersion() {
        XCTAssertEqual(CommandLineHelp.response(for: ["/usr/lib/starling-office/starling-office", "--version"], version: "0.6.0"),
                       "starling-office 0.6.0\n")
        XCTAssertEqual(CommandLineHelp.response(for: ["C:\\Office\\OfficeApp.exe", "--version"], version: nil),
                       "OfficeApp development build (no version stamp)\n")
    }

    func testOnlyTheFirstArgumentCounts() {
        XCTAssertNil(CommandLineHelp.response(for: ["starling-office"], version: "0.6.0"))
        XCTAssertNil(CommandLineHelp.response(for: ["starling-office", "report.docx"], version: "0.6.0"))
        // A value of another mode is not a request for help.
        XCTAssertNil(CommandLineHelp.response(for: ["starling-office", "--site-publish", "repo", "-m", "-h"], version: "0.6.0"))
    }
}
