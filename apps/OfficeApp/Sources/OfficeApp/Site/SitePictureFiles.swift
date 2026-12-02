import Foundation

#if !os(WASI)
/// The built page's pictures as files (R-WEB-6). A stored page holds every picture twice as base64 (the
/// paragraph's attachment and the kept copy of its media part), which is most of a picture-heavy page's bytes
/// and all of them before the first line can be laid out. The build writes each picture once, as
/// `pages/media/<content hash>.<ext>`, empties the attachment's `data` and names the file in `dataFile`; the reader
/// fetches a picture when it is about to be drawn. A page without pictures is returned unchanged.
enum SitePictureFiles {
    static let directory = "media"

    /// A 128-bit content name (two FNV-1a runs): the same picture on two pages is one file.
    static func contentName(_ bytes: Data) -> String {
        var a: UInt64 = 0xcbf29ce484222325, b: UInt64 = 0x84222325cbf29ce4
        for byte in bytes {
            a = (a ^ UInt64(byte)) &* 0x100000001b3
            b = (b ^ UInt64(byte) ^ 0x5a) &* 0x1000193b1
        }
        func hex(_ v: UInt64) -> String { let s = String(v, radix: 16); return String(repeating: "0", count: 16 - s.count) + s }
        return hex(a) + hex(b)
    }

    static func fileExtension(_ bytes: Data) -> String {
        let h = [UInt8](bytes.prefix(12))
        if h.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if h.starts(with: [0xFF, 0xD8]) { return "jpg" }
        if h.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if h.count >= 12, h[0...3] == [0x52, 0x49, 0x46, 0x46], h[8...11] == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        if h.starts(with: [0x42, 0x4D]) { return "bmp" }
        return "bin"
    }

    /// `pageJSON` with its pictures taken out into `<out>/pages/media/`; the page's JSON as it is to be written.
    static func externalize(_ pageJSON: Data, into out: String) throws -> Data {
        guard let root = try JSONSerialization.jsonObject(with: pageJSON) as? [String: Any] else { return pageJSON }
        var moved = Set<String>()   // names written for this page
        var changed = false
        func walk(_ node: Any) -> Any {
            if var dict = node as? [String: Any] {
                if let text = dict["data"] as? String, !text.isEmpty, dict["seq"] != nil, dict["width"] != nil, dict["name"] != nil,
                   dict["id"] != nil, let bytes = Data(base64Encoded: text) {
                    let name = contentName(bytes) + "." + fileExtension(bytes)
                    if !moved.contains(name) {
                        try? FileManager.default.createDirectory(atPath: out + "/pages/" + directory, withIntermediateDirectories: true)
                        try? bytes.write(to: URL(fileURLWithPath: out + "/pages/" + directory + "/" + name), options: .atomic)
                        moved.insert(name)
                    }
                    dict["data"] = ""
                    dict["dataFile"] = directory + "/" + name
                    changed = true
                    return dict
                }
                for (k, v) in dict { dict[k] = walk(v) }
                return dict
            }
            if let list = node as? [Any] { return list.map(walk) }
            return node
        }
        var doc = walk(root) as! [String: Any]
        guard changed else { return pageJSON }
        // The kept copy of a picture's media part is the same bytes again: dropped when an attachment carries them.
        if var document = doc["document"] as? [String: Any], var parts = document["keptParts"] as? [String: Any] {
            for (key, value) in parts where key.hasPrefix("word/media/") {
                if let text = value as? String, let bytes = Data(base64Encoded: text),
                   moved.contains(contentName(bytes) + "." + fileExtension(bytes)) { parts[key] = nil }
            }
            document["keptParts"] = parts
            doc["document"] = document
        }
        return try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
#endif
