// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import OfficeText

/// The font files a post's page draws before its reader can ask: the faces (family, bold, italic) its first paragraphs
/// name after substitution, and a blog post's header. The page names them (`<meta name="starling-faces">`), the web
/// loader fetches them first and leaves every other face until text asks for it. A face missed here is only fetched
/// later, never lost.
enum SiteFaces {
    /// A plain face of the web stage's fonts/manifest.json.
    struct Face {
        var name: String          // the file's name without its extension
        var families: [String]    // lower case
        var style: Int            // 1 bold, 2 italic (web/host/font-loader.js `styleOf` reads the same from the name)
    }

    static func faces(manifest: Data) -> [Face] {
        guard let entries = (try? JSONSerialization.jsonObject(with: manifest)) as? [[String: Any]] else { return [] }
        return entries.compactMap { e -> Face? in
            guard e["scripts"] == nil, e["faces"] == nil, e["firstPaint"] == nil,
                  let url = e["url"] as? String, let families = e["families"] as? [String], !families.isEmpty,
                  let file = url.split(separator: "/").last else { return nil }
            var parts = file.split(separator: ".")
            if parts.count > 1 { parts.removeLast() }
            let name = parts.joined(separator: ".")
            let suffix = (name.split(separator: "-", maxSplits: 1).last.map(String.init) ?? name).lowercased()
            let bold = suffix.containsSubstring("bold"), italic = suffix.containsSubstring("italic") || suffix.containsSubstring("oblique")
            return Face(name: name, families: families.map { $0.lowercased() }, style: (bold ? 1 : 0) | (italic ? 2 : 0))
        }
    }

    /// The files the rest of the post draws and its first page does not: fetched once the app is down, so they are in
    /// before the layout reaches their text (a face arriving mid-way sets the pages again).
    static func laterFaces(_ doc: RichDocument, head: RichDocument, faces: [Face]) -> [String] {
        let first = Set(postFaces(head, faces: faces, header: false))
        return postFaces(doc, faces: faces, header: false).filter { !first.contains($0) }
    }

    /// The files to fetch first, the document's default face leading (the app's default family is the first one in).
    static func postFaces(_ head: RichDocument, faces: [Face], header: Bool) -> [String] {
        var out: [String] = []
        func want(_ family: String, _ style: Int) {
            for name in [OfficeFonts.substitute(family), family] {
                let have = faces.filter { $0.families.contains(name.lowercased()) }
                if have.isEmpty { continue }
                // The nearest style the family has, as the loader chooses it.
                for s in [style, style & 1, 0] {
                    if let face = have.first(where: { $0.style == s }) {
                        if !out.contains(face.name) { out.append(face.name) }
                        return
                    }
                }
                return
            }
        }
        want(OfficeFonts.defaultFamily, 0)
        // The post's title, date and summary above the document (`SiteShell._postHeader`).
        if header { want("Libre Franklin", 0); want("Libre Franklin", 1) }
        let normal = head.styles[RichNamedStyle.normalId]?.char
        for p in head.paragraphs {
            // The paragraph's named style says what its runs leave unsaid: a Quote's or a Caption's italic.
            let named = head.styles.resolve(p.style)?.char
            for r in p.runs where r.length > 0 {
                let bold = r.style.bold || ((named?.bold ?? false) && !r.style.off.contains(.bold))
                let italic = r.style.italic || ((named?.italic ?? false) && !r.style.off.contains(.italic))
                want(r.style.fontFamily ?? named?.fontFamily ?? normal?.fontFamily ?? OfficeFonts.defaultFamily,
                     (bold ? 1 : 0) | (italic ? 2 : 0))
            }
        }
        return out
    }
}
