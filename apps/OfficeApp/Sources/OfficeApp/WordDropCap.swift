// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import OfficeText

extension DocxFormat {
    /// The reader's own attribute on a folded drop cap's `wp:docPr`: the drop cap's paragraph as the file wrote it.
    static let _dropCapAttr = "starlingDropCapXML"
}

/// W-PA-7: Insert > Drop Cap. Word writes a drop cap as a paragraph of its own before the one it drops into
/// (`w:framePr w:dropCap="drop|margin" w:lines`, an exact line as deep as the lines, the letter at its size); the
/// reader folds that into a text box at the start of the next paragraph (`DocxPrepare._foldDropCaps`), and the save
/// writes the paragraph back (`ImageAttachment.dropCapXML`). A drop cap made here is that paragraph, read the same way.
public enum WordDropCap {
    public enum Position: String, Sendable { case none, drop, margin }

    public struct Options: Equatable, Sendable {
        public var position: Position
        /// The face of the letter; nil keeps the text's own.
        public var font: String?
        /// Lines to drop (Word: 1 to 10).
        public var lines: Int
        /// Distance from the text, in points.
        public var distance: Double
        public init(position: Position, font: String? = nil, lines: Int = 3, distance: Double = 0) {
            self.position = position; self.font = font; self.lines = lines; self.distance = distance
        }
    }

    /// The drop cap at the start of a paragraph: its attachment's id and its options.
    public static func current(_ p: RichParagraph) -> (id: String, options: Options)? {
        guard let first = p.runs.first(where: { $0.length > 0 }), let id = first.style.inlineImage,
              let image = p.inlineImages[id], image.isDropCap else { return nil }
        guard let xml = image.dropCapXML else { return (id, Options(position: .drop)) }
        func attr(_ name: String) -> String? {
            guard let r = xml.rangeOfSubstring(" \(name)=\"") else { return nil }
            let rest = xml[r.upperBound...]
            return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
        }
        return (id, Options(position: attr("w:dropCap") == "margin" ? .margin : .drop, font: attr("w:ascii"),
                            lines: attr("w:lines").flatMap { Int($0) } ?? 3,
                            distance: (attr("w:hSpace").flatMap { Double($0) } ?? 0) / 20))
    }

    /// The paragraph with its drop cap set as `options` says (`.none` takes it away, its letters back in the text).
    /// nil when the paragraph has no letter to drop or the cap could not be made.
    public static func applying(_ options: Options, to p: RichParagraph, styles: RichStyleSheet) -> RichParagraph? {
        var p = p
        // Any drop cap there now goes first: its letters back at the start, in the text's look.
        if let (id, _) = current(p) {
            let image = p.inlineImages[id]
            let letters = image?.textBox?.paragraphs.map(\.text).joined() ?? ""
            var style = p.runs.first(where: { $0.length > 0 && $0.style.inlineImage == nil })?.style ?? CharStyle()
            style.inlineImage = nil
            _ = p.delete(0 ..< 1)
            p.inlineImages[id] = nil
            if !letters.isEmpty { p.insert(letters, at: 0, runs: [Run(length: letters.utf16.count, style: style)]) }
        }
        guard options.position != .none else { return p }
        guard let letter = p.text.first, !letter.isWhitespace, letter != "\u{FFFC}" else { return nil }
        let units = String(letter).utf16.count
        var capStyle = p.runs.first(where: { $0.length > 0 })?.style ?? CharStyle()
        let textSize = capStyle.fontSize ?? 11
        let lines = max(2, min(10, options.lines))   // (one line is not a drop: the reader keeps it a frame)
        // Lab dcap (Word, 12 pt Aptos body, 2 to 10 lines, single to double, exact 18): the letter's capital height
        // (0.675 of its size) runs from the top of the first line's capitals (0.724 of the text's size above its
        // baseline) to the last dropped line's baseline; the frame is the lines' depth as one exact line.
        let pitch = linePitch(p.style, size: textSize)
        let depth = (Double(lines) * pitch * 20).rounded(.down) / 20   // (Word's exact line drops the part twip)
        let size = (Double(lines - 1) * depth / Double(lines) + textTop * textSize) / capHeight
        capStyle.fontSize = (size * 2).rounded() / 2
        // Word lowers the letter from where an exact line puts it (0.8 of the line down) to that top.
        // (Fitted on its own, lab dcap's lowering takes 0.665 for the letter and 0.716 for the text's top: all 8 within
        // a third of a half point; the size's pair gives up to 2.5 half points off.)
        let firstBaseline = p.style.lineHeightPoints.flatMap { p.style.lineHeightIsMinimum ? nil : 0.8 * $0 } ?? textAscent * textSize
        let raise = 0.8 * depth - 0.665 * capStyle.fontSize! - (firstBaseline - 0.716 * textSize)
        if let font = options.font { capStyle.fontFamily = font; capStyle.fontTheme = nil }
        capStyle.inlineImage = nil
        var capPara = RichParagraph(text: String(letter))
        capPara.runs = [Run(length: units, style: capStyle)]
        guard let image = make(capPara, options: options, lines: lines, depth: depth, raise: raise, styles: styles) else { return nil }
        _ = p.delete(0 ..< units)
        var mark = capStyle
        mark.inlineImage = image.id
        p.insert("\u{FFFC}", at: 0, runs: [Run(length: 1, style: mark)])
        p.inlineImages[image.id] = image
        return p
    }

    /// The drop cap's paragraph as Word writes it, read back through the reader as a file's would be.
    static func make(_ cap: RichParagraph, options: Options, lines: Int, depth: Double, raise: Double = 0, styles: RichStyleSheet) -> ImageAttachment? {
        var doc = RichDocument(paragraphs: [cap, RichParagraph(text: "x")])
        doc.styles = styles
        guard let base = try? DocxFormat.write(doc, pageSetup: .letter), var entries = try? Zip.read(base),
              let di = entries.firstIndex(where: { $0.name == "word/document.xml" }) else { return nil }
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        // The cap paragraph's runs, as the writer wrote them; its paragraph properties are Word's drop cap's.
        guard let body = xml.rangeOfSubstring("<w:body>"), let pEnd = xml.rangeOfSubstring("</w:p>"),
              let r0 = xml[body.upperBound ..< pEnd.lowerBound].rangeOfSubstring("<w:r>") ?? xml[body.upperBound ..< pEnd.lowerBound].rangeOfSubstring("<w:r ")
        else { return nil }
        var runs = String(xml[r0.lowerBound ..< pEnd.lowerBound])
        let halfPoints = Int((raise * 2).rounded())
        if halfPoints != 0, let sz = runs.rangeOfSubstring("<w:sz ") {
            runs.insert(contentsOf: "<w:position w:val=\"\(halfPoints)\"/>", at: sz.lowerBound)
        }
        let hSpace = Int((options.distance * 20).rounded())
        let frame = "<w:framePr w:dropCap=\"\(options.position.rawValue)\" w:lines=\"\(lines)\"" + (hSpace > 0 ? " w:hSpace=\"\(hSpace)\"" : "")
            + " w:wrap=\"around\" w:vAnchor=\"text\" w:hAnchor=\"\(options.position == .margin ? "page" : "text")\"/>"
        let para = "<w:p><w:pPr><w:keepNext/>" + frame + "<w:spacing w:after=\"0\" w:line=\"\(Int((depth * 20).rounded()))\" w:lineRule=\"exact\"/>"
            + "<w:textAlignment w:val=\"baseline\"/></w:pPr>" + runs + "</w:p>"
        guard let pStart = xml[body.upperBound...].rangeOfSubstring("<w:p") else { return nil }
        xml.replaceSubrange(pStart.lowerBound ..< pEnd.upperBound, with: para)
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        guard let data = try? Zip.write(entries), let read = try? DocxFormat.read(data).document else { return nil }
        for p in read.paragraphs { if let image = p.inlineImages.values.first(where: { $0.isDropCap && $0.dropCapXML != nil }) { return image } }
        return nil
    }

    /// Lab dcap: Aptos, Word's default face, measured; used for every face until the cap's face is measured too
    /// (a Georgia cap over Aptos text is 58.5 pt in Word, 63 here).
    static let capHeight = 0.675, textTop = 0.724, textAscent = 0.947, textLineBox = 2500.0 / 2048

    /// The text's line pitch: an exact line, or the single line (the face's box) times the multiple, at least an at-least line.
    static func linePitch(_ s: RichParagraphStyle, size: Double) -> Double {
        let natural = size * textLineBox * s.lineSpacing
        guard let h = s.lineHeightPoints else { return natural }
        return s.lineHeightIsMinimum ? max(h, natural) : h
    }

    /// The paragraph at the caret with its drop cap set: one undo step. False when there is nothing to drop.
    @discardableResult
    public static func apply(_ options: Options, in c: RichDocumentController) -> Bool {
        let i = c.selection.focus.paragraph
        guard i < c.document.paragraphs.count else { return false }
        let old = c.document.paragraphs[i]
        guard let new = applying(options, to: old, styles: c.document.styles), new != old || current(old) != nil else { return false }
        c.edit {
            c.perform(.removeParagraphs(at: i, [old]))
            c.perform(.insertParagraphs(at: i, [new]))
        }
        c.selection = RichSelection(anchor: RichPosition(paragraph: i, offset: 0), focus: RichPosition(paragraph: i, offset: 0))
        return true
    }
}
