// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import OfficeText

/// A post read as flow (a phone: no pages) is the document with what only a page means taken out of the way.
/// R-WEB-8: a table of contents lists a page number per entry, "1. Goal ........ 4"; in flow there is no page 4.
enum SiteFlowView {
    /// A contents entry's page number (the PAGEREF field's result) and the tab before it, set hidden: they stay in the
    /// text, as Word keeps hidden text, and are not drawn. Anything else comes back as it was.
    static func hidingPageNumber(_ p: RichParagraph) -> RichParagraph {
        guard let k = p.runs.firstIndex(where: { $0.style.field?.hasPrefix("PAGEREF") == true }) else { return p }
        var q = p
        q.runs[k].style.hidden = true
        // The tab ahead of it (the last unit of the run before, or the whole of a run that is only the tab).
        if k > 0, q.runs[k - 1].length > 0 {
            let units = Array(q.text.utf16)
            let at = q.runs[..<k].reduce(0) { $0 + $1.length } - 1
            if units.indices.contains(at), units[at] == 0x09 {
                if q.runs[k - 1].length == 1 {
                    q.runs[k - 1].style.hidden = true
                } else {
                    q.runs[k - 1].length -= 1
                    var tab = q.runs[k - 1].style
                    tab.hidden = true
                    q.runs.insert(Run(length: 1, style: tab), at: k)
                }
            }
        }
        return q
    }

    static func hidingPageNumbers(_ paragraphs: [RichParagraph]) -> [RichParagraph] {
        paragraphs.map { $0.style.contentsStart != nil || $0.style.named?.hasPrefix("TOC") == true ? hidingPageNumber($0) : $0 }
    }

    static func hidingPageNumbers(_ doc: RichDocument) -> RichDocument {
        var d = doc
        d.paragraphs = hidingPageNumbers(doc.paragraphs)
        return d
    }
}
