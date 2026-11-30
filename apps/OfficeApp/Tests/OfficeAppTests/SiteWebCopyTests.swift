// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

#if os(Linux)
import Glibc
import XCTest
@testable import OfficeApp

/// The installed web build is root's; a desktop user's site build copies it
/// without trying to keep root as the owner (R-LINUX-2: Foundation's
/// copyItem chowned the copy and failed with EPERM for every non-root user).
final class SiteWebCopyTests: XCTestCase {
    private func scratch() throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: false)
        return dir
    }

    private func owner(_ path: String) -> uid_t {
        var st = stat()
        XCTAssertEqual(lstat(path, &st), 0, path)
        return st.st_uid
    }

    func testCopiesAFolderOwnedBySomeoneElse() throws {
        guard getuid() != 0 else { throw XCTSkip("needs a non-root user") }
        let fm = FileManager.default
        // A small folder that root owns on any Linux box.
        guard let src = ["/etc/skel", "/usr/share/zoneinfo/Etc"].first(where: { fm.fileExists(atPath: $0) && owner($0) != getuid() }) else {
            throw XCTSkip("no folder owned by another user")
        }
        let dir = try scratch()
        defer { try? fm.removeItem(atPath: dir) }
        let dst = dir + "/copy"
        try SiteBuilder.copyWebItem(from: src, to: dst)
        XCTAssertEqual(owner(dst), getuid())
        for name in try fm.contentsOfDirectory(atPath: src) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: src + "/" + name, isDirectory: &isDir), !isDir.boolValue else { continue }
            XCTAssertEqual(fm.contents(atPath: dst + "/" + name), fm.contents(atPath: src + "/" + name), name)
            XCTAssertEqual(owner(dst + "/" + name), getuid(), name)
        }
    }

    func testKeepsDataAndModesAndLeavesTheCopyWritable() throws {
        let fm = FileManager.default
        let dir = try scratch()
        defer {
            _ = chmod(dir + "/web/fonts", 0o755)
            try? fm.removeItem(atPath: dir)
        }
        try fm.createDirectory(atPath: dir + "/web/fonts", withIntermediateDirectories: true)
        fm.createFile(atPath: dir + "/web/fonts/a.ttf", contents: Data([1, 2, 3]))
        fm.createFile(atPath: dir + "/web/run.sh", contents: Data("#!/bin/sh\n".utf8))
        XCTAssertEqual(chmod(dir + "/web/fonts/a.ttf", 0o444), 0)
        XCTAssertEqual(chmod(dir + "/web/run.sh", 0o755), 0)
        XCTAssertEqual(chmod(dir + "/web/fonts", 0o555), 0)

        try SiteBuilder.copyWebItem(from: dir + "/web", to: dir + "/out")
        XCTAssertEqual(fm.contents(atPath: dir + "/out/fonts/a.ttf"), Data([1, 2, 3]))
        func mode(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p)[.posixPermissions] as? NSNumber)?.intValue ?? -1) & 0o777 }
        XCTAssertEqual(mode(dir + "/out/run.sh"), 0o755)
        XCTAssertEqual(mode(dir + "/out/fonts/a.ttf"), 0o644)  // owner-writable, so the next build can replace it
        XCTAssertEqual(mode(dir + "/out/fonts"), 0o755)
        // The next build removes the old copy first; that must work.
        try fm.removeItem(atPath: dir + "/out")
    }
}
#endif
