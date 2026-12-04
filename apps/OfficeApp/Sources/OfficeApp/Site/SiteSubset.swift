// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Libre Franklin, the face a blog's own text is set in, cut at site build to the characters the site has.
///
/// Only a face whose licence reserves no name may be cut (Libre Franklin, SIL OFL with no Reserved Font Name); Carlito,
/// Liberation, Selawik and DejaVu are never touched. The cut file is named by its content and the pages' CSS and the
/// app's manifest give the same address, so a browser fetches it once. The whole face stays in the build for a
/// character the cut lacks. Cutting needs Python with fontTools where the site is built
/// (`STARLING_FONTTOOLS_PYTHON`, else `python3`); without it the whole faces are served, still at one address each.
enum SiteSubset {
    static let files = ["LibreFranklin-Regular", "LibreFranklin-Italic", "LibreFranklin-Medium", "LibreFranklin-Bold"]
    /// The family the whole faces take beside a cut one (a glyph fallback behind it).
    static let wholeFamily = "Libre Franklin Full"

    /// Every character a cut face keeps: the site's own, basic Latin, Latin-1 and general punctuation.
    static func characters(of texts: [String]) -> [UInt32] {
        var set = Set<UInt32>(0x20 ... 0x7E)
        set.formUnion(0xA0 ... 0xFF)
        set.formUnion(0x2010 ... 0x205E)
        set.formUnion([0x20AC, 0x2122, 0x2212])
        for text in texts { for s in text.unicodeScalars where s.value >= 0x100 { set.insert(s.value) } }
        return set.sorted()
    }

    static func contentName(_ data: Data) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        let hex = String(h, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// The manifest with `cut` (file name → the cut file's name) in place: the cut face takes the family, the whole one
    /// waits behind it. A face that was not cut loses its compressed copies, so the app asks for the address the CSS has.
    static func rewrite(_ entries: [[String: Any]], cut: [String: String]) -> [[String: Any]] {
        entries.flatMap { entry -> [[String: Any]] in
            guard let url = entry["url"] as? String,
                  let file = files.first(where: { url == "fonts/\($0).ttf" }) else { return [entry] }
            var plain = entry
            guard let name = cut[file] else {
                plain["brotli"] = nil
                plain["gzipped"] = nil
                return [plain]
            }
            plain["brotli"] = nil
            plain["gzipped"] = nil
            plain["url"] = "fonts/\(name).ttf"
            plain["subset"] = true
            var whole = entry
            whole["families"] = [wholeFamily]
            whole["scripts"] = ["subset"]
            whole["weight"] = file.hasSuffix("-Bold") ? 700 : 400
            whole["fallback"] = true
            whole["order"] = 1
            whole["lazy"] = true
            return [plain, whole]
        }
    }

    /// A page's HTML with the cut files' names where it named the whole ones (the CSS and `starling-faces`).
    static func rename(html: String, cut: [String: String]) -> String {
        var out = html
        for (file, name) in cut.sorted(by: { $0.key < $1.key }) {
            out = out.replacingAll("fonts/\(file).ttf", with: "fonts/\(name).ttf")
            out = out.replacingAll("\(file),", with: "\(name),").replacingAll("\(file)\">", with: "\(name)\">")
        }
        return out
    }

    /// Cut the faces of a finished site build in `out`.
    static func apply(out: String) throws {
        let fm = FileManager.default
        let manifestPath = out + "/fonts/manifest.json"
        guard let data = fm.contents(atPath: manifestPath),
              let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        var pages: [String] = [], texts: [String] = []
        if let walk = fm.enumerator(atPath: out) {
            for case let rel as String in walk where !rel.hasPrefix("fonts/") && (rel.hasSuffix(".html") || rel.hasSuffix(".json")) {
                guard let text = try? String(contentsOfFile: out + "/" + rel, encoding: .utf8) else { continue }
                texts.append(text)
                if rel.hasSuffix(".html") { pages.append(rel) }
            }
        }
        var cut: [String: String] = [:]
        let wanted = characters(of: texts)
        for file in files where fm.fileExists(atPath: out + "/fonts/\(file).ttf") {
            let temporary = out + "/fonts/\(file).cut.tmp"
            defer { try? fm.removeItem(atPath: temporary) }
            guard subset(out + "/fonts/\(file).ttf", to: temporary, characters: wanted),
                  let bytes = fm.contents(atPath: temporary) else { continue }
            let name = "\(file).\(contentName(bytes))"
            try bytes.write(to: URL(fileURLWithPath: out + "/fonts/\(name).ttf"))
            cut[file] = name
        }
        if cut.count < files.count { print("site build: Libre Franklin not cut (no Python with fontTools); the whole faces are served") }
        try JSONSerialization.data(withJSONObject: rewrite(entries, cut: cut), options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: manifestPath))
        for page in pages where !cut.isEmpty {
            let html = try String(contentsOfFile: out + "/" + page, encoding: .utf8)
            try rename(html: html, cut: cut).write(toFile: out + "/" + page, atomically: false, encoding: .utf8)
        }
    }

    /// fontTools' subsetter, keeping every layout feature and name, so what it keeps is shaped as before.
    private static func subset(_ source: String, to destination: String, characters: [UInt32]) -> Bool {
        #if os(Linux) || os(macOS)
        let python = ProcessInfo.processInfo.environment["STARLING_FONTTOOLS_PYTHON"] ?? "python3"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [python, "-I", "-m", "fontTools.subset", source,
                             "--unicodes=" + characters.map { String($0, radix: 16) }.joined(separator: ","),
                             "--layout-features=*", "--name-IDs=*", "--name-languages=*", "--notdef-outline",
                             "--no-recalc-timestamp", "--output-file=" + destination]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
        #else
        return false
        #endif
    }
}
