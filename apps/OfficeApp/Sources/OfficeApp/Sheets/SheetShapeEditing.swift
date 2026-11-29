// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-OB-1 part 2: typing in a shape or text box on the sheet. A double click (or a double tap) on a shape, or
// typing while one is selected, opens the shared rich text editor over the shape's text box; a press
// anywhere else, Escape, or another sheet saves the text into the shape (one undo step).
//
// Shared code (also built for the web).

import Flutter
import FlutterSwiftBridge
import Foundation
import OfficeText

/// A shape being typed in: its drawing, the text it had, and the editor.
final class SheetShapeEdit {
    let index: Int
    let old: RichDocument
    let text: RichDocumentController
    let theme: RichTextTheme
    let focus = FocusNode(debugLabel: "sheet shape text")
    let sheet: Int
    init(index: Int, old: RichDocument, text: RichDocumentController, theme: RichTextTheme, sheet: Int) {
        self.index = index; self.old = old; self.text = text; self.theme = theme; self.sheet = sheet
    }
}

extension SheetGridState {
    /// Typing in drawing `i` begins (its text as it is, the caret at its end, and `typing` typed there).
    @discardableResult
    func beginShapeEdit(_ i: Int, typing: String? = nil) -> Bool {
        commitShapeEdit()
        let c = controller
        guard let doc = c.shapeText(i), case .shape(let shape) = c.sheet.drawings[i].kind else { return false }
        _ = commitEdit()
        let text = RichDocumentController()
        text.clipboardCodec = OfficeClipboardCodec()
        text.load(doc)
        let last = doc.paragraphs.count - 1
        text.selection = RichSelection(caret: RichPosition(paragraph: last, offset: doc.paragraphs[last].text.utf16.count))
        let font = c.book.chartTheme.bodyFont
        let size = shape.paragraphs.first?.runs.first?.size ?? shape.paragraphs.first?.endSize ?? 11
        let color = shape.textColor ?? Color(0xFF00_0000)
        let theme = RichTextTheme(fontFamily: OfficeFonts.drawn(font), fontSize: size, textColor: color, caretColor: color,
                                  headingColor: nil, listIndent: 18)
        let edit = SheetShapeEdit(index: i, old: doc, text: text, theme: theme, sheet: c.activeSheet)
        _shapeEdit = edit
        c.selectDrawing(i, keepingGroup: false)
        if let typing { text.insertText(typing) }
        revealShapeEdit()
        // (The editor takes the keyboard when it is built, autofocus; until then the grid hands it the keys.)
        _repaint.notifyListeners()
        return true
    }

    /// Scroll so the shape being typed in is in sight (its bottom, where the caret starts, when it is taller than the
    /// view): the iPad's on-screen keyboard shortens the grid, and the shape must not stay hidden behind it.
    func revealShapeEdit() {
        let c = controller
        guard let e = _shapeEdit, c.activeSheet == e.sheet, c.sheet.drawings.indices.contains(e.index) else { return }
        let r = drawingRect(c.sheet.drawings[e.index].anchor)
        let top = headerHeight, bottom = size.height, left = rtl ? 0 : headerWidth, right = rtl ? size.width - headerWidth : size.width
        guard bottom > top, right > left else { return }
        var dy = 0.0, dx = 0.0
        if r.bottom > bottom { dy = r.bottom - bottom } else if r.top < top { dy = r.top - top }
        if r.height > bottom - top, r.bottom > bottom { dy = r.bottom - bottom }
        if r.right > right { dx = min(r.right - right, r.left - left) } else if r.left < left { dx = r.left - left }
        if rtl { dx = -dx }
        guard dx != 0 || dy != 0 else { return }
        scrollX = max(0, scrollX + dx)
        scrollY = max(0, scrollY + dy)
        _repaint.notifyListeners()
    }

    /// Typing in a shape ends: what was typed is saved in it.
    func commitShapeEdit() {
        guard let e = _shapeEdit else { return }
        _shapeEdit = nil
        let c = controller
        if c.activeSheet == e.sheet { c.setShapeText(e.index, old: e.old, new: e.text.document) }
        if mounted { focus.requestFocus() }
        _repaint.notifyListeners()
    }

    /// The editor over the shape being typed in, at its text box on the screen (clipped to the cells).
    func shapeEditor() -> Widget {
        let c = controller
        guard let e = _shapeEdit, c.activeSheet == e.sheet, c.sheet.drawings.indices.contains(e.index),
              case .shape(let shape) = c.sheet.drawings[e.index].kind else { return SizedBox(width: 0, height: 0, child: nil) }
        let k = scale
        var r = shape.unturned(drawingRect(c.sheet.drawings[e.index].anchor))
        if rtl { r = Rect.fromLTRB(size.width - r.right, r.top, size.width - r.left, r.bottom) }
        let hw = headerWidth, hh = headerHeight
        let left = rtl ? 0 : hw
        let pad = EdgeInsets(left: shape.insets.left * k, top: shape.insets.top * k, right: shape.insets.right * k, bottom: shape.insets.bottom * k)
        return Positioned(left: left, top: hh, right: rtl ? hw : 0, bottom: 0, child: ClipRect(child: Stack(children: [
            Positioned(left: r.left - left, top: r.top - hh, width: max(1, r.width), height: max(1, r.height), child: RichEditable(
                key: ValueKey("\(e.sheet):\(e.index)"),
                controller: e.text, theme: e.theme, padding: pad,
                focusNode: e.focus, autofocus: true,
                backgroundColor: nil, zoom: k / e.theme.pixelsPerPoint,
                onShortcut: { [weak self] key, _ in
                    // Escape leaves the text, the shape still selected (as Excel).
                    guard key.type != .up, KeyChordTracker.named(key.logical) == .escape, let self else { return false }
                    self.commitShapeEdit()
                    return true
                },
                scrolls: false)),
        ])))
    }

    /// Whether drawing `index`'s own text is drawn by the editor just now (the sheet leaves it out).
    func typingIn(_ d: SheetDrawing) -> Bool {
        guard let e = _shapeEdit, controller.activeSheet == e.sheet, controller.sheet.drawings.indices.contains(e.index) else { return false }
        return controller.sheet.drawings[e.index].raw == d.raw && controller.sheet.drawings[e.index].name == d.name
    }
}
