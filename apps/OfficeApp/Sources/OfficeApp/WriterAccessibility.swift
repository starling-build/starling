// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import OfficeText

/// What a screen reader sees of the Writer page: one text field holding the body paragraphs (one per
/// line) with the caret and selection in it, so the platform bridges (AT-SPI, VoiceOver) can read the
/// text, follow the caret and say what is selected. Table cells and text boxes are not in it yet.
enum WriterAccessibility {
    /// The last reading built, kept so a key typed in a long document rebuilds the text only when a paragraph's
    /// text or row changed (walking and joining every paragraph on each key and caret move was a sizeable part of a
    /// keystroke in a 177-page document).
    private final class Reading {
        var texts: [String] = []
        var seps: [UInt8] = []
        var starts: [Int] = []
        var body = ""
        var end = 0
    }
    nonisolated(unsafe) private static var _last = Reading()

    /// The body as a screen reader reads it, and the selection in UTF-16 units of that text.
    static func reading(of controller: RichDocumentController) -> (text: String, selection: TextSelection) {
        let paragraphs = controller.document.paragraphs
        let n = paragraphs.count, last = _last
        // Cells of one table row read as a tab-separated line, as Word's own text does (1 is a tab, 0 a line).
        func sep(_ i: Int) -> UInt8 {
            guard i < n - 1, let c = paragraphs[i].cell, let d = paragraphs[i + 1].cell else { return 0 }
            return c.table == d.table && c.row == d.row && c.column != d.column ? 1 : 0
        }
        var same = last.texts.count == n
        if same {
            for i in 0 ..< n where paragraphs[i].text != last.texts[i] || sep(i) != last.seps[i] { same = false; break }
        }
        if !same {
            var texts: [String] = [], seps: [UInt8] = [], starts: [Int] = []
            texts.reserveCapacity(n); seps.reserveCapacity(n); starts.reserveCapacity(n)
            var text = "", at = 0
            for i in 0 ..< n {
                let t = paragraphs[i].text, s = sep(i)
                texts.append(t); seps.append(s); starts.append(at)
                text += t
                at += t.utf16.count
                guard i < n - 1 else { break }
                text += s == 1 ? "\t" : "\n"; at += 1
            }
            last.texts = texts; last.seps = seps; last.starts = starts; last.body = text; last.end = at
        }
        // Text boxes hold their own paragraphs: they follow the body, one per line, after the caret's range.
        var text = last.body
        for i in 0 ..< n where paragraphs[i].image != nil || !paragraphs[i].inlineImages.isEmpty {
            let p = paragraphs[i]
            for box in ([p.image].compactMap { $0 } + p.inlineImages.inOrder).compactMap({ $0.textBox }) {
                for q in box.paragraphs where !q.text.isEmpty { text += "\n" + q.text }
            }
        }
        let starts = last.starts, end = last.end
        func flat(_ pos: RichPosition) -> Int {
            guard !starts.isEmpty else { return 0 }
            let i = min(max(pos.paragraph, 0), starts.count - 1)
            return min(starts[i] + max(pos.offset, 0), end)
        }
        let s = controller.selection
        return (text, TextSelection(baseOffset: flat(s.anchor), extentOffset: flat(s.focus)))
    }

    /// The document position a flat offset of `reading(of:)`'s body text stands for.
    static func position(atFlat flat: Int, in controller: RichDocumentController) -> RichPosition? {
        let paragraphs = controller.document.paragraphs
        var at = 0
        for (i, p) in paragraphs.enumerated() {
            let n = p.text.utf16.count
            if flat <= at + n { return RichPosition(paragraph: i, offset: max(0, flat - at)) }
            at += n + 1
        }
        return nil   // past the body (in the text boxes' lines)
    }

    /// A screen reader typing: replace the flat range `start..<end` with `text`, as one undo step per call.
    static func replace(_ start: Int, _ end: Int, _ text: String, in controller: RichDocumentController) {
        guard let a = position(atFlat: start, in: controller), let b = position(atFlat: end, in: controller) else { return }
        controller.selection = RichSelection(anchor: a, focus: b)
        if text.isEmpty {
            if a != b { controller.deleteBackward() }
            return
        }
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { controller.insertParagraphBreak() }
            controller.insertText(String(line))
        }
    }

    /// A screen reader moving the caret or selecting.
    static func select(_ sel: TextSelection, in controller: RichDocumentController) {
        guard let a = position(atFlat: Int(sel.baseOffset), in: controller),
              let b = position(atFlat: Int(sel.extentOffset), in: controller) else { return }
        controller.selection = RichSelection(anchor: a, focus: b)
    }

    /// `page` wrapped so its text and caret are announced and a screen reader can type into it; rebuilt
    /// whenever the document or caret changes.
    static func wrap(_ page: Widget, controller: RichDocumentController, focused: Bool) -> Widget {
        AnimatedBuilder(animation: controller, builder: { _, child in
            let r = reading(of: controller)
            return Semantics(label: "Document", value: r.text, textField: true, focused: focused,
                             textSelection: r.selection,
                             onSetSelection: { select($0, in: controller) },
                             onReplaceRange: { replace($0, $1, $2, in: controller) }, child: child)
        }, child: page)
    }
}
