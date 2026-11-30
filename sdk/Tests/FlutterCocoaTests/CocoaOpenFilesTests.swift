// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)
import XCTest
@testable import FlutterCocoa

/// Files the system asks the app to open at launch arrive before the app has a handler: they are kept, in order,
/// and delivered the moment it has one (a Finder double-click must open the file, not the welcome page).
final class CocoaOpenFilesTests: XCTestCase {
    func testPathsReceivedBeforeAHandlerAreDeliveredOnceItIsSet() {
        let inbox = OpenFilesInbox()
        inbox.receive(["/tmp/a.docx"])
        inbox.receive(["/tmp/b.xlsx", "/tmp/c.pptx"])
        XCTAssertEqual(inbox.waiting, ["/tmp/a.docx", "/tmp/b.xlsx", "/tmp/c.pptx"])

        var got: [[String]] = []
        inbox.setHandler { got.append($0) }

        XCTAssertEqual(got, [["/tmp/a.docx", "/tmp/b.xlsx", "/tmp/c.pptx"]])
        XCTAssertEqual(inbox.waiting, [])
    }

    func testPathsReceivedWithAHandlerGoStraightToIt() {
        let inbox = OpenFilesInbox()
        var got: [[String]] = []
        inbox.setHandler { got.append($0) }
        inbox.receive(["/tmp/a.docx"])
        inbox.receive(["/tmp/b.xlsx"])
        XCTAssertEqual(got, [["/tmp/a.docx"], ["/tmp/b.xlsx"]])
        XCTAssertEqual(inbox.waiting, [])
    }

    func testAnEmptyRequestDeliversNothing() {
        let inbox = OpenFilesInbox()
        var calls = 0
        inbox.setHandler { _ in calls += 1 }
        inbox.receive([])
        XCTAssertEqual(calls, 0)
    }

    func testNothingIsDeliveredTwice() {
        let inbox = OpenFilesInbox()
        inbox.receive(["/tmp/a.docx"])
        var got: [[String]] = []
        inbox.setHandler { got.append($0) }
        inbox.setHandler { got.append($0) }
        XCTAssertEqual(got, [["/tmp/a.docx"]])
    }
}
#endif
