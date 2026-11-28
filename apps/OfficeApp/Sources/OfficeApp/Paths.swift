// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Path arithmetic in plain Swift. NSString's `lastPathComponent` and friends
// are the legacy Foundation layer, which the web build does not link (it
// brings ICU, docs/plans/wasm-size.md); these do the same for the paths
// Office handles, everywhere.

import Foundation

extension String {
    /// `NSString.lastPathComponent`: "a/b/c.txt" → "c.txt", "a/b/" → "b".
    var lastPathComponent: String {
        let trimmed = self.count > 1 && hasSuffix("/") ? String(dropLast()) : self
        return trimmed.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
    }

    /// `NSString.deletingLastPathComponent`: "a/b/c.txt" → "a/b", "/c" → "/".
    var deletingLastPathComponent: String {
        let trimmed = self.count > 1 && hasSuffix("/") ? String(dropLast()) : self
        guard let slash = trimmed.lastIndex(of: "/") else { return "" }
        return slash == trimmed.startIndex ? "/" : String(trimmed[..<slash])
    }

    /// `NSString.pathExtension`: "a/b.tar.gz" → "gz", ".hidden" → "".
    var pathExtension: String {
        let name = lastPathComponent
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        return String(name[name.index(after: dot)...])
    }

    /// `NSString.deletingPathExtension`: "a/b.txt" → "a/b".
    var deletingPathExtension: String {
        let ext = pathExtension
        return ext.isEmpty ? self : String(dropLast(ext.count + 1))
    }

    /// `NSString.appendingPathComponent`: joins with exactly one slash.
    func appendingPathComponent(_ component: String) -> String {
        if isEmpty { return component }
        if hasSuffix("/") { return self + component }
        return self + "/" + component
    }
}

extension String {
    /// A path as this file's arithmetic takes it: forward slashes only. On
    /// Windows a path arrives with backslashes (the home directory, a
    /// command-line argument, what a user types), which the functions
    /// above would read as one long name; Windows itself takes either.
    var portablePath: String {
        #if os(Windows)
        return String(map { $0 == "\\" ? "/" : $0 })
        #else
        return self
        #endif
    }

    /// A path as the platform writes it, for showing: backslashes on Windows.
    var displayPath: String {
        #if os(Windows)
        return String(map { $0 == "/" ? "\\" : $0 })
        #else
        return self
        #endif
    }

    /// Whether this names a place by itself — "/a/b", or "C:/a" on Windows
    /// — rather than something inside the current directory.
    var isAbsolutePath: Bool {
        if hasPrefix("/") { return true }
        #if os(Windows)
        let u = Array(unicodeScalars.prefix(3))
        return u.count == 3 && u[1] == ":" && u[2] == "/" && u[0].properties.isAlphabetic
        #else
        return false
        #endif
    }
}

/// `NSHomeDirectory()`. A tab has no home; "/" keeps the paths well-formed.
func homeDirectory() -> String {
    #if os(WASI)
    return "/"
    #else
    return NSHomeDirectory().portablePath
    #endif
}

/// Where settings, the recent lists and recovery copies go instead of ~/.config/starling, or nil for there:
/// `OFFICE_RECOVERY_DIR` when a script or driver sets it, else, inside a unit-test process (any runner: the binary is
/// `*.xctest` on Linux and Windows, `xctest` on macOS), a fresh folder of its own. Unit tests that press Design >
/// Set as Default wrote the user's real settings file, and its line then failed other tests (amd-8, 2026-11-28).
func officeStateDirectory() -> String? {
    if let d = ProcessInfo.processInfo.environment["OFFICE_RECOVERY_DIR"], !d.isEmpty { return d }
    return testProcessStateDirectory
}

private let testProcessStateDirectory: String? = {
    #if os(WASI)
    return nil
    #else
    let exe = (CommandLine.arguments.first ?? "").portablePath
    let name = exe.split(separator: "/").last.map(String.init) ?? ""
    guard name.hasSuffix(".xctest") || name == "xctest" || name == "xctest.exe" else { return nil }
    let dir = NSTemporaryDirectory().portablePath + "/office-unit-state-\(ProcessInfo.processInfo.processIdentifier)"
    try? FileManager.default.removeItem(atPath: dir)
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
    #endif
}()

/// Why a file could not be written, as a person would say it. Foundation's
/// own description of the error is a dump of its userInfo.
func plainFailure(_ error: Error) -> String {
    #if !os(WASI)
    if let cocoa = error as? CocoaError {
        if let posix = cocoa.underlying as? POSIXError {
            return String(cString: strerror(posix.code.rawValue))
        }
        return cocoa.localizedDescription
    }
    #endif
    return "\(error)"
}
