// W-PA-5: right-to-left paragraphs and runs — Word's Left-to-Right / Right-to-Left Text Direction
// (Home > Paragraph, Ctrl+Left Shift / Ctrl+Right Shift), alignment buttons that mean the side they
// show, typed Hebrew and Arabic marked right to left (w:rtl), and arrow keys that move the caret the
// way they point on screen.

extension RichDocumentController {
    /// Word's Left-to-Right / Right-to-Left Text Direction: the selected paragraphs' `w:bidi`, one undo
    /// step. The stored alignment is the paragraph's start or end side (Word's `w:jc` "left" is the start
    /// of a right-to-left paragraph), so a paragraph set to its start moves to the other margin, as in Word.
    public func setParagraphDirection(rightToLeft: Bool) {
        applyParagraphStyle { $0.rightToLeft = rightToLeft }
    }

    /// Whether the caret's paragraph runs right to left (the ribbon's two direction buttons).
    public var caretParagraphIsRightToLeft: Bool {
        let i = selection.focus.paragraph
        return document.paragraphs.indices.contains(i) && document.paragraphs[i].style.rightToLeft
    }

    /// The stored alignment that shows on `side` in a paragraph of this direction: Align Right in a
    /// right-to-left paragraph is its start (`.left`), as Word's buttons and Ctrl+L / Ctrl+R are.
    public static func alignment(shown side: ParagraphAlignment, rightToLeft: Bool) -> ParagraphAlignment {
        guard rightToLeft else { return side }
        switch side {
        case .left: return .right
        case .right: return .left
        default: return side
        }
    }

    /// An alignment button or shortcut: every selected paragraph goes to the side the button shows, each
    /// by its own direction (a mixed selection of Hebrew and English all goes right with Align Right).
    public func setAlignmentShown(_ side: ParagraphAlignment) {
        applyParagraphStyle { $0.alignment = Self.alignment(shown: side, rightToLeft: $0.rightToLeft) }
    }

    /// Typed text takes its direction from its letters, as Word's run does from the keyboard it was typed
    /// with: Hebrew or Arabic letters make the run right to left (`w:rtl`), Latin letters left to right,
    /// and spaces, digits and punctuation keep the run's direction.
    func _directed(_ style: CharStyle, _ text: String) -> CharStyle {
        var rtl: Bool? = nil
        for u in text.unicodeScalars {
            if Self._strongRightToLeft(u) { rtl = true; break }
            if u.properties.isAlphabetic { rtl = false; break }
        }
        guard let rtl, rtl != style.rightToLeft else { return style }
        var out = style
        out.rightToLeft = rtl
        return out
    }

    /// Hebrew, Arabic, Syriac, Thaana, N'Ko and the other right-to-left blocks, with their presentation forms.
    static func _strongRightToLeft(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
        case 0x200F, 0x202B, 0x202E: return true  // RLM, RLE, RLO
        default: return false
        }
    }

    /// Whether the text at the caret reads right to left, by the character before it (the one just
    /// typed), or at a paragraph's start by the paragraph. Digits read left to right; spaces and
    /// punctuation read as the letters on both sides of them do, or as the paragraph where those differ.
    func _readsRightToLeft(at pos: RichPosition) -> Bool {
        let para = document.paragraphs[pos.paragraph]
        let scalars = Array(para.text.unicodeScalars)
        // UTF-16 offset to the index of the scalar ending there.
        var u16 = 0, index = 0
        while index < scalars.count, u16 + scalars[index].utf16.count <= pos.offset { u16 += scalars[index].utf16.count; index += 1 }
        let at = index - 1
        guard at >= 0 else { return para.style.rightToLeft }
        func strong(_ k: Int) -> Bool? {
            let u = scalars[k]
            if Self._strongRightToLeft(u) { return true }
            if u.properties.isAlphabetic || u.properties.numericType != nil { return false }
            return nil
        }
        if let s = strong(at) { return s }
        var before: Bool? = nil, after: Bool? = nil
        var k = at - 1
        while k >= 0, before == nil { before = strong(k); k -= 1 }
        k = at + 1
        while k < scalars.count, after == nil { after = strong(k); k += 1 }
        let side = before ?? after ?? para.style.rightToLeft
        return side == (after ?? side) ? side : para.style.rightToLeft
    }

    /// Left arrow (with Ctrl, by word): the caret goes left on screen — toward the start of left-to-right
    /// text, toward the end of right-to-left text. With a selection it lands on the selection's left side.
    public func moveLeftShown(extend: Bool, byWord: Bool = false) {
        let rtl = _readsRightToLeft(at: hasSelection && !extend ? selection.start : selection.focus)
        switch (rtl, byWord) {
        case (false, false): moveLeft(extend: extend)
        case (false, true): moveWordLeft(extend: extend)
        case (true, false): moveRight(extend: extend)
        case (true, true): moveWordRight(extend: extend)
        }
    }

    /// Right arrow (with Ctrl, by word): the mirror of `moveLeftShown`.
    public func moveRightShown(extend: Bool, byWord: Bool = false) {
        let rtl = _readsRightToLeft(at: hasSelection && !extend ? selection.start : selection.focus)
        switch (rtl, byWord) {
        case (false, false): moveRight(extend: extend)
        case (false, true): moveWordRight(extend: extend)
        case (true, false): moveLeft(extend: extend)
        case (true, true): moveWordLeft(extend: extend)
        }
    }
}
