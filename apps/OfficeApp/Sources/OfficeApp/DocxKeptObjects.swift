// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import OfficeText

extension DocxFormat {
    /// Fill the painters' registries for every drawing, chart, metafile and
    /// equation a document keeps, from the markup and parts it stores.
    ///
    /// The .docx reader fills them as it reads. A document decoded from its
    /// stored form (a site page's JSON, a wiki page) was never read, so
    /// without this its drawing groups printed as their text alone, with no
    /// boxes, connectors or fills, and its charts as grey boxes (R-SITE-2).
    /// Registration is keyed by attachment id, so calling it again only
    /// redoes the same work. Not restored: the WordArt inside a group, which
    /// the reader builds from the document's styles.
    static func registerKeptObjects(in doc: RichDocument) {
        let parts = doc.keptParts
        func visit(_ paragraphs: [RichParagraph]) {
            for p in paragraphs {
                if let att = p.image { register(att) }
                for key in p.inlineImages.keys.sorted() { if let att = p.inlineImages[key] { register(att) } }
            }
        }
        func register(_ att: ImageAttachment) {
            if let box = att.textBox { visit(box.paragraphs) }
            if !att.data.isEmpty, Metafile.isMetafile(att.data) { _ = WriterMetafiles.register(att.data, for: att.id) }
            guard let xml = att.sourceXML, let node = XNode.parse(Data(xml.utf8)) else { return }
            if node.name == "m:oMath" || node.name == "m:oMathPara" {
                _ = WriterMath.register(node, for: att.id, size: att.mathSize > 0 ? att.mathSize : 11)
                return
            }
            var rels: [String: KeptRel] = [:]
            for rel in att.sourceRels { rels[rel.id] = rel }
            let notes = _Shared(kept: parts, rels: rels, rootNS: [:], part: { parts[$0] }, contentType: { _ in nil })
            notes.shapeTypes = node.descendants("v:shapetype")
            var copy = att
            _registerDrawing(node, &copy, notes, wordArt: [:])
        }
        visit(doc.paragraphs)
        for hf in doc.headerFooters { visit(hf.paragraphs) }
        for key in doc.footnotes.keys.sorted() { visit(doc.footnotes[key] ?? []) }
        for key in doc.endnotes.keys.sorted() { visit(doc.endnotes[key] ?? []) }
        visit(doc.footnoteSeparator)
        visit(doc.endnoteSeparator)
        visit(doc.endnoteContinuation)
    }
}
