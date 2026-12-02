import Foundation
import XCTest

/// A hard time limit for the UI sweep tests: a sweep that stops finishing must fail the run, not hang it.
/// `arm` in setUp, `disarm` in tearDown. When the limit passes the run prints which test overran and exits
/// non-zero (a test thread stuck in a loop cannot be interrupted any gentler).
enum SweepWatchdog {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var generation = 0

    static func arm(_ test: XCTestCase, seconds: Double = 600) {
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        let name = test.name
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            lock.lock(); let current = generation; lock.unlock()
            guard current == mine else { return }
            FileHandle.standardError.write(Data("SWEEP TIMEOUT: \(name) did not finish in \(Int(seconds)) s\n".utf8))
            exit(70)
        }
    }

    static func disarm() { lock.lock(); generation += 1; lock.unlock() }
}
