// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A post's date as the blog shows it, in the build (front page) and in the
// reader (post header), so both say the same thing.

enum SiteDay {
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// "December 2, 2026" from "2026-12-02"; anything else is returned as it is.
    static func display(_ day: String) -> String {
        let p = day.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]), (1 ... 12).contains(m), (1 ... 31).contains(d) else { return day }
        return "\(months[m - 1]) \(d), \(y)"
    }
}
