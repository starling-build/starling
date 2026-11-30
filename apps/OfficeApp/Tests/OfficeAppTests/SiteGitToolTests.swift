// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import XCTest
@testable import OfficeApp

/// Windows has no /usr/bin/env, so Sites look for git.exe themselves: on
/// PATH, then where Git for Windows installs. The search and the Process
/// runner the Windows upload uses are compiled into debug builds everywhere,
/// so they are tested here on Linux too.
final class SiteGitToolTests: XCTestCase {
    func testCandidatesPathFirstThenInstallFolders() {
        let env = [
            "Path": "C:\\Tools; \"C:\\Program Files\\Git\\cmd\\\";;C:\\bin\\",
            "ProgramFiles": "C:\\Program Files",
            "ProgramFiles(x86)": "C:\\Program Files (x86)",
            "LOCALAPPDATA": "C:\\Users\\a\\AppData\\Local",
        ]
        XCTAssertEqual(SiteGitTool.windowsCandidates(environment: env), [
            "C:\\Tools\\git.exe",
            "C:\\Program Files\\Git\\cmd\\git.exe",
            "C:\\bin\\git.exe",
            "C:\\Program Files\\Git\\bin\\git.exe",
            "C:\\Program Files (x86)\\Git\\cmd\\git.exe",
            "C:\\Program Files (x86)\\Git\\bin\\git.exe",
            "C:\\Users\\a\\AppData\\Local\\Programs\\Git\\cmd\\git.exe",
            "C:\\Users\\a\\AppData\\Local\\Programs\\Git\\bin\\git.exe",
        ])
    }

    func testCandidatesWithNoEnvironmentStillTryTheDefaultFolder() {
        XCTAssertEqual(SiteGitTool.windowsCandidates(environment: [:]), ["C:\\Program Files\\Git\\cmd\\git.exe"])
    }

    func testFindPrefersPathAndFallsBackToTheInstaller() {
        let env = ["PATH": "C:\\Python;D:\\PortableGit\\cmd", "ProgramFiles": "C:\\Program Files"]
        let both: Set = ["D:\\PortableGit\\cmd\\git.exe", "C:\\Program Files\\Git\\cmd\\git.exe"]
        XCTAssertEqual(SiteGitTool.findOnWindows(environment: env) { both.contains($0) }, "D:\\PortableGit\\cmd\\git.exe")
        XCTAssertEqual(SiteGitTool.findOnWindows(environment: env) { $0 == "C:\\Program Files\\Git\\cmd\\git.exe" },
                       "C:\\Program Files\\Git\\cmd\\git.exe")
        XCTAssertNil(SiteGitTool.findOnWindows(environment: env) { _ in false })
    }

    func testMissingMessageNamesGitForWindows() {
        XCTAssertTrue(SiteGitTool.missingOnWindows.hasPrefix("Git was not found. Install Git for Windows"))
        XCTAssertTrue(SiteGitTool.missingOnWindows.hasSuffix("."))
    }

    func testProcessRunnerReturnsStatusAndBothStreams() {
        let r = SiteGitUpload.runWithProcess(arguments: ["/bin/sh", "-c", "echo out; echo err >&2; exit 3"],
                                             environment: ProcessInfo.processInfo.environment, timeout: 10,
                                             control: SitePublishControl())
        XCTAssertEqual(r.status, 3)
        XCTAssertNil(r.stopped)
        XCTAssertTrue(r.output.contains("out"))
        XCTAssertTrue(r.output.contains("err"))
    }

    func testProcessRunnerStopsAtTheDeadlineAndOnCancel() {
        let start = Date()
        let late = SiteGitUpload.runWithProcess(arguments: ["/bin/sleep", "20"], environment: [:], timeout: 0.3,
                                                control: SitePublishControl())
        XCTAssertEqual(late.stopped, .timedOut)
        let control = SitePublishControl()
        control.cancel()
        let cancelled = SiteGitUpload.runWithProcess(arguments: ["/bin/sleep", "20"], environment: [:], timeout: 10,
                                                     control: control)
        XCTAssertEqual(cancelled.stopped, .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testProcessRunnerReportsAProgramThatCannotStart() {
        let r = SiteGitUpload.runWithProcess(arguments: ["/nonexistent/git.exe"], environment: [:], timeout: 1,
                                             control: SitePublishControl())
        XCTAssertEqual(r.status, 127)
    }
}
