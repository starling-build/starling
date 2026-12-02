// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A web stage as the site builder wants it: the module with the compressed copies the loader asks for
/// (`SiteBuilder.validateWebStage` refuses a stage without them).
enum SiteStageSupport {
    static let brotli = ["/usr/bin/brotli", "/usr/local/bin/brotli", "/opt/homebrew/bin/brotli"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// `data` through a compressor CLI (`gzip -n -c`, `brotli -c`).
    static func compress(_ data: Data, with tool: String, _ args: [String]) throws -> Data {
        let dir = NSTemporaryDirectory() + "stage-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try data.write(to: URL(fileURLWithPath: dir + "/in"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args + [dir + "/in"]
        FileManager.default.createFile(atPath: dir + "/out", contents: nil)
        let out = try FileHandle(forWritingTo: URL(fileURLWithPath: dir + "/out"))
        p.standardOutput = out
        try p.run(); p.waitUntilExit(); try out.close()
        return try Data(contentsOf: URL(fileURLWithPath: dir + "/out"))
    }

    /// Writes `path` and its `.gz` (and `.br` when the brotli CLI exists).
    static func writeCompressed(_ data: Data, at path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: path))
        try compress(data, with: "/usr/bin/gzip", ["-n", "-c"]).write(to: URL(fileURLWithPath: path + ".gz"))
        if let brotli { try compress(data, with: brotli, ["-c"]).write(to: URL(fileURLWithPath: path + ".br")) }
    }
}
