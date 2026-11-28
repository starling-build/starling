// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-ST-2: the character styles made or changed in the Styles pane, as the
// styles part writes them. A style the file brought and nobody changed goes
// back as the file wrote it (`keptCharacterStyles`).

import Foundation
import OfficeText

extension DocxFormat {
    /// Word's hidden base of every character style.
    static let _defaultParagraphFontXML = "<w:style w:type=\"character\" w:default=\"1\" w:styleId=\"DefaultParagraphFont\"><w:name w:val=\"Default Paragraph Font\"/><w:uiPriority w:val=\"1\"/><w:semiHidden/><w:unhideWhenUsed/></w:style>"

    /// The style's run properties as `w:rPr` children.
    static func _characterStyleRPr(_ s: RichCharacterStyle, fileFonts: Set<String>) -> String {
        var look = RichCharacterStyle.held(s.look)
        look.styleId = nil
        return _rPrXML(look, fileFonts: fileFonts)
    }

    /// The document's character style definitions for the save, by id, with
    /// their ids by lower-cased name: the file's kept ones, with each style
    /// made or changed here written from its look.
    static func _characterStylesForSave(_ doc: RichDocument) -> (styles: [String: String], ids: [String: String]) {
        var styles = doc.keptCharacterStyles, ids = doc.keptCharacterStyleIds
        var made = false
        for s in doc.characterStyles where !s.fromFile {
            let rPr = _characterStyleRPr(s, fileFonts: doc.fileFonts)
            if let kept = doc.keptCharacterStyles[s.id] {
                styles[s.id] = _replacingRPr(kept, rPr)
            } else {
                styles[s.id] = "<w:style w:type=\"character\" w:customStyle=\"1\" w:styleId=\"\(_esc(s.id))\"><w:name w:val=\"\(_esc(s.name))\"/>"
                    + "<w:basedOn w:val=\"\(_esc(doc.keptCharacterStyleIds["default paragraph font"] ?? "DefaultParagraphFont"))\"/><w:uiPriority w:val=\"1\"/><w:qFormat/>"
                    + (rPr.isEmpty ? "" : "<w:rPr>\(rPr)</w:rPr>") + "</w:style>"
                made = true
            }
            ids[s.name.lowercased()] = s.id
        }
        if made, styles["DefaultParagraphFont"] == nil, ids["default paragraph font"] == nil {
            styles["DefaultParagraphFont"] = _defaultParagraphFontXML
            ids["default paragraph font"] = "DefaultParagraphFont"
        }
        return (styles, ids)
    }

    /// `style` (one `w:style` element) with its `w:rPr` replaced by `rPr`.
    static func _replacingRPr(_ style: String, _ rPr: String) -> String {
        var out = style
        if let a = out.rangeOfSubstring("<w:rPr>"), let b = out.rangeOfSubstring("</w:rPr>"), a.lowerBound < b.lowerBound {
            out.removeSubrange(a.lowerBound ..< b.upperBound)
        } else if let a = out.rangeOfSubstring("<w:rPr/>") {
            out.removeSubrange(a)
        }
        guard !rPr.isEmpty, let end = out.rangeOfSubstring("</w:style>") else { return out }
        out.insert(contentsOf: "<w:rPr>\(rPr)</w:rPr>", at: end.lowerBound)
        return out
    }

    /// A run's properties for the save when it names one of the document's
    /// character styles: what the style gives it is left to the style.
    static func _runLook(_ s: CharStyle, _ doc: RichDocument) -> CharStyle {
        guard let id = s.styleId, s.originalRPr == nil, let style = doc.characterStyles.first(where: { $0.id == id }) else { return s }
        return style.direct(s)
    }
}
