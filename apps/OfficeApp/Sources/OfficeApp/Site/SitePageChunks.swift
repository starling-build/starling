import Foundation

#if !os(WASI)
/// Splits a built page into a small head and further parts (R-WEB-6), so the reader can show the first page
/// while the rest arrives. The head is the stored page with only its first paragraphs, plus `chunks` naming the
/// part files; each part (`pages/chunks/<name>.json`) is a JSON array of the next paragraphs. A page that is
/// small, or has no paragraph list, is returned unchanged (a whole document).
enum SitePageChunks {
    static let headBytes = 48_000
    static let headMinParagraphs = 20
    static let chunkBytes = 96_000
    /// Under this much paragraph JSON beyond the head, a page stays whole: the extra requests cost more than they save.
    static let minRest = 100_000

    static func split(_ pageJSON: Data, into out: String, headBytes: Int = headBytes, chunkBytes: Int = chunkBytes, minRest: Int = minRest) throws -> Data {
        guard var root = try JSONSerialization.jsonObject(with: pageJSON) as? [String: Any],
              var document = root["document"] as? [String: Any],
              let paragraphs = document["paragraphs"] as? [Any], paragraphs.count > headMinParagraphs else { return pageJSON }
        let sizes = try paragraphs.map { try JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed]).count + 1 }
        var head = 0, acc = 0
        while head < paragraphs.count, head < headMinParagraphs || acc < headBytes { acc += sizes[head]; head += 1 }
        guard sizes[head...].reduce(0, +) >= minRest else { return pageJSON }
        let dir = out + "/" + SiteFiles.pagesDir + "/chunks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var stored: [[String: Any]] = []
        var i = head
        while i < paragraphs.count {
            var j = i, bytes = 0
            while j < paragraphs.count, j == i || bytes < chunkBytes { bytes += sizes[j]; j += 1 }
            let data = try JSONSerialization.data(withJSONObject: Array(paragraphs[i..<j]), options: [.sortedKeys])
            let name = "chunks/" + SitePictureFiles.contentName(data) + ".json"
            try data.write(to: URL(fileURLWithPath: out + "/" + SiteFiles.pagesDir + "/" + name), options: .atomic)
            stored.append(["file": name, "count": j - i])
            i = j
        }
        // Every section of the whole page, so the reader knows them all before the parts that hold their ends arrive.
        var sections: [[String: Any]] = []
        for (i, p) in paragraphs.enumerated() {
            guard let paragraph = p as? [String: Any], let d = paragraph["style"] as? [String: Any] else { continue }
            guard d["sectionXML"] != nil || d["sectionPage"] != nil else { continue }
            var entry: [String: Any] = ["endsAtParagraph": i,
                                        "breaksPage": (d["sectionBreaksPage"] as? Bool) ?? false,
                                        "endsInTableCell": d["cell"] != nil]
            if let v = d["sectionPage"] { entry["setup"] = v }
            if let v = d["sectionXML"] { entry["sectionXML"] = v }
            if let rels = d["sectionRels"] as? [Any], !rels.isEmpty { entry["sectionRels"] = rels }
            sections.append(entry)
        }
        // The last entry is the document's final page setup (the page's own), which ends at its last paragraph.
        var lastEntry: [String: Any] = ["endsAtParagraph": paragraphs.count - 1, "breaksPage": false,
                                        "endsInTableCell": ((paragraphs.last as? [String: Any])?["style"] as? [String: Any])?["cell"] != nil]
        if let setup = root["pageSetup"] { lastEntry["setup"] = setup }
        if (sections.last?["endsAtParagraph"] as? Int) != paragraphs.count - 1 { sections.append(lastEntry) }
        document["paragraphs"] = Array(paragraphs[0..<head])
        root["document"] = document
        root["chunks"] = stored
        if !sections.isEmpty { root["sections"] = sections }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }
}
#endif
