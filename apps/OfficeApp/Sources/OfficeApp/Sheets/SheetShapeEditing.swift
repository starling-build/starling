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
    /// The caret's box in the editor's own coordinates, as last painted (nil before the editor's first paint).
    var caret: Rect? = nil
    /// The editor's text height (padding included), as last painted: a shape whose text overflows shows the lines
    /// past its bottom below it, as Excel does.
    var textHeight = 0.0
    let key = GlobalKey<State<StatefulWidget>>()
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

    /// Scroll so the line being typed in is in sight (the caret's line once the editor has drawn it, the shape until
    /// then, or the whole shape when it fits): the iPad's on-screen keyboard shortens the grid, and with the ribbon open only a few rows are left, so
    /// the caret, not the shape's bottom, must be the part kept clear of the keyboard.
    func revealShapeEdit() {
        let c = controller
        guard let e = _shapeEdit, c.activeSheet == e.sheet, c.sheet.drawings.indices.contains(e.index),
              case .shape(let shape) = c.sheet.drawings[e.index].kind else { return }
        let box = shape.unturned(drawingRect(c.sheet.drawings[e.index].anchor))
        let top = headerHeight, bottom = size.height, left = rtl ? 0 : headerWidth, right = rtl ? size.width - headerWidth : size.width
        guard bottom > top, right > left else { return }
        var r = box
        // (The whole shape when it fits above the keyboard; the caret's line when it does not, or when it is typed past
        // the shape's bottom.)
        if let k = e.caret, box.height > bottom - top || k.bottom > box.height {
            let margin = 4.0
            // (The editor sits at the box; in a right-to-left sheet the box is drawn mirrored.)
            let x = rtl ? box.right - k.right : box.left + k.left
            r = Rect.fromLTRB(x - margin, box.top + k.top - margin, x + k.width + margin, box.top + k.bottom + margin)
            // (In a shape that cuts its text off, lines past its bottom are not drawn: its bottom is as far as it goes.)
            if shape.clipsText, r.bottom > box.bottom { r = r.shift(Offset(0, box.bottom - r.bottom)) }
        }
        var dy = 0.0, dx = 0.0
        if r.bottom > bottom { dy = r.bottom - bottom } else if r.top < top { dy = r.top - top }
        if r.height > bottom - top, r.bottom > bottom { dy = r.bottom - bottom }
        if r.right > right { dx = min(r.right - right, r.left - left) } else if r.left < left { dx = r.left - left }
        if rtl { dx = -dx }
        guard abs(dx) > 0.5 || abs(dy) > 0.5 else { return }
        scrollX = max(0, scrollX + dx)
        scrollY = max(0, scrollY + dy)
        _repaint.notifyListeners()
    }

    /// The editor painted its caret at `r`: kept for the next reveal, and the sheet scrolled to it when it left the
    /// view (typing onto a new line below the keyboard's edge).
    func shapeCaretMoved(_ r: Rect?) {
        guard let e = _shapeEdit, let r else { return }
        let tall = (e.key.currentState as? RichEditableState)?.contentHeight ?? e.textHeight
        guard e.caret != r || tall != e.textHeight else { return }
        let grew = tall != e.textHeight
        e.caret = r
        e.textHeight = tall
        // (Called from the editor's paint: the scroll is the next frame's.)
        DispatchQueue.main.async { [weak self] in
            guard let self, self._shapeEdit === e else { return }
            if grew { self._repaint.notifyListeners() }
            self.revealShapeEdit()
        }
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
        // A shape whose text overflows (not set to clip) shows the lines past its bottom below it.
        let high = shape.clipsText ? r.height : max(r.height, e.textHeight)
        let pad = EdgeInsets(left: shape.insets.left * k, top: shape.insets.top * k, right: shape.insets.right * k, bottom: shape.insets.bottom * k)
        return Positioned(left: left, top: hh, right: rtl ? hw : 0, bottom: 0, child: ClipRect(child: Stack(children: [
            Positioned(left: r.left - left, top: r.top - hh, width: max(1, r.width), height: max(1, high), child: RichEditable(
                key: e.key,
                controller: e.text, theme: e.theme, padding: pad,
                focusNode: e.focus, autofocus: true,
                backgroundColor: nil, zoom: k / e.theme.pixelsPerPoint,
                onCaretRect: { [weak self] r in self?.shapeCaretMoved(r) },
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
