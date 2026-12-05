// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Named time marks along the way a page opens (R-WEB-5, R-WEB-7): each is a console line, so the browser's log carries it
/// with its own clock. Off unless the page was started with `--timing` (a site's shell page passes its own arguments).
public enum SiteTiming {
    nonisolated(unsafe) public static var enabled = CommandLine.arguments.contains("--timing")
    public static func mark(_ name: @autoclosure () -> String) {
        if enabled { print("[SiteTiming] \(name())") }
    }
}
