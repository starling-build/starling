// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp

/// A Sheets header's &D and &T read the pinned clock (OFFICE_NOW), like NOW() does, so two renders of one book give the same PDF.
/// Before, they read the machine's clock: 9 books' PDFs differed byte for byte between two runs of one binary (amd-8, 2026-11-28).
final class SheetsPrintClockTests: XCTestCase {
    func testHeaderDateAndTimeFollowThePinnedClock() {
        let old = getenv("OFFICE_NOW").map { String(cString: $0) }
        defer { if let old { setenv("OFFICE_NOW", old, 1) } else { unsetenv("OFFICE_NOW") } }
        setenv("OFFICE_NOW", "2024-03-05T14:07:09", 1)
        let s = HeaderFooterText.parse("&C&D &T")
        let text = HeaderFooterText.runs(s.center, fields: .init()).map(\.text).joined()
        XCTAssertEqual(text, "3/5/2024 2:07 PM")
        setenv("OFFICE_NOW", "2024-03-05T09:41:00", 1)
        XCTAssertEqual(HeaderFooterText.runs(s.center, fields: .init()).map(\.text).joined(), "3/5/2024 9:41 AM")
    }
}
