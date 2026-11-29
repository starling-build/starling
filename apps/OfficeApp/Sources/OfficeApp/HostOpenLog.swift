// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import Foundation

/// The iPad's open path, step by step with the time, on stderr with OFFICE_HOST_LOG set (native only): when the ribbon's
/// buttons are built and drawn, when the read starts and ends, and each frame for a while after (a diagnostic for the
/// ribbon body the iPad shows empty for about 2 s after the editor slides in).
enum HostOpenLog {
    #if !os(WASI)
    nonisolated(unsafe) static let on = ProcessInfo.processInfo.environment["OFFICE_HOST_LOG"] != nil
    nonisolated(unsafe) private static var framesLeft = 0
    #else
    static let on = false
    #endif

    static func line(_ s: @autoclosure () -> String) {
        #if !os(WASI)
        guard on else { return }
        fputs("[open-trace] \(Date().timeIntervalSince1970) \(s())\n", stderr)
        #endif
    }

    /// Log the next `n` frames as each one is built (the post-frame callback: built and handed to the screen).
    static func frames(_ n: Int, _ why: String) {
        #if !os(WASI)
        guard on else { return }
        let start = framesLeft == 0
        framesLeft = max(framesLeft, n)
        guard start else { return }
        var k = 0
        func each(_: Duration) {
            k += 1
            line("frame \(k) built (\(why))")
            framesLeft -= 1
            if framesLeft > 0 { FrameCallbackScheduler.shared.addPostFrameCallback(each) }
        }
        FrameCallbackScheduler.shared.addPostFrameCallback(each)
        #endif
    }
}
