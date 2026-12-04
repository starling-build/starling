// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp

/// R-WEB-9: a site's trimmed Libre Franklin shapes what the whole face shapes. Cuts the repo's four faces as a site
/// build does and compares them with `test/site-subset-shape.py`. Needs a Python with fontTools and uharfbuzz
/// (`STARLING_FONTTOOLS_PYTHON`, else `python3`); skipped without one.
final class SiteSubsetShapeTests: XCTestCase {
    private static let python = ProcessInfo.processInfo.environment["STARLING_FONTTOOLS_PYTHON"] ?? "python3"

    private func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [Self.python, "-I"] + arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func testTheCutFacesShapeAsTheWholeOnes() throws {
        guard try run(["-c", "import fontTools.subset, uharfbuzz"]).status == 0 else {
            throw XCTSkip("no Python with fontTools and uharfbuzz")
        }
        var repo = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { repo.deleteLastPathComponent() }
        let fonts = repo.appendingPathComponent("apps/OfficeApp/Sources/OfficeApp/Resources/fonts").path
        let fm = FileManager.default
        let out = fm.temporaryDirectory.appendingPathComponent("subset-shape-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: out + "/fonts", withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: out) }
        var entries: [[String: Any]] = []
        for file in SiteSubset.files {
            try fm.copyItem(atPath: "\(fonts)/\(file).ttf", toPath: "\(out)/fonts/\(file).ttf")
            entries.append(["url": "fonts/\(file).ttf", "families": ["Libre Franklin"]])
        }
        try JSONSerialization.data(withJSONObject: entries).write(to: URL(fileURLWithPath: out + "/fonts/manifest.json"))
        // Kerning pairs, ligatures, figures, punctuation, accents outside Latin-1 and a combining mark.
        let page = """
        <p>AVATAR To. Wa, Yo; LT P. r. "quoted" 'single' (round) [square]</p>
        <p>office affluent fjord shuffle — fi fl ff ffi ffl</p>
        <p>0123456789 1/2 3:45 -7 +8 100% $9 €10 №</p>
        <p>Łódź Čeština Őrség Ğ ş ı İ œ Œ e\u{0301} “smart” ‘quotes’ … – •</p>
        <p>The quick brown fox jumps over the lazy dog. THE QUICK BROWN FOX!</p>
        """
        try page.write(toFile: out + "/index.html", atomically: false, encoding: .utf8)

        try SiteSubset.apply(out: out)

        let names = try fm.contentsOfDirectory(atPath: out + "/fonts")
        for file in SiteSubset.files {
            let cut = try XCTUnwrap(names.first { $0.hasPrefix(file + ".") && $0 != file + ".ttf" && $0.hasSuffix(".ttf") },
                                    "\(file) was not cut")
            let result = try run([repo.appendingPathComponent("test/site-subset-shape.py").path,
                                  "\(fonts)/\(file).ttf", "\(out)/fonts/\(cut)", out + "/index.html"])
            XCTAssertEqual(result.status, 0, "\(file): \(result.output)")
        }
    }
}
