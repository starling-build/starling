// W-ST-1: real style inheritance. A style's look is held resolved down its Based on chain (every consumer
// reads it as is); `own` says which of those properties the style states itself. Its look is always its
// base's with its own properties laid over it, so a base change reaches what it inherits and leaves what it
// says, even where the two happen to match; and the writer says only what the style says, as Word does.

/// A property a paragraph style can state itself (one per `w:pPr`/`w:rPr` element or attribute Word writes).
public enum StyleProp: String, Codable, CaseIterable, Hashable, Sendable {
    case font, size, bold, italic, underline, strike, caps, smallCaps, color, script
    case align, indentLeft, indentRight, firstLine, before, after, line, keepNext, keepLines, bidi

    /// Whether `a` and `b` agree on this property.
    public func same(_ a: RichNamedStyle, _ b: RichNamedStyle) -> Bool {
        let x = a.char, y = b.char, p = a.paragraph, q = b.paragraph
        switch self {
        case .font: return x.fontFamily == y.fontFamily && x.eastAsiaFontFamily == y.eastAsiaFontFamily
            && x.complexFontFamily == y.complexFontFamily && x.hAnsiFontFamily == y.hAnsiFontFamily
        case .size: return x.fontSize == y.fontSize && x.complexFontSize == y.complexFontSize
        case .bold: return x.bold == y.bold
        case .italic: return x.italic == y.italic
        case .underline: return x.underline == y.underline && x.underlineKind == y.underlineKind && x.underlineColor == y.underlineColor
        case .strike: return x.strikethrough == y.strikethrough && x.doubleStrike == y.doubleStrike
        case .caps: return x.caps == y.caps
        case .smallCaps: return x.smallCaps == y.smallCaps
        case .color: return x.color == y.color && x.colorTheme == y.colorTheme
        case .script: return x.script == y.script
        case .align: return p.alignment == q.alignment
        case .indentLeft: return p.indentLeft == q.indentLeft
        case .indentRight: return p.indentRight == q.indentRight
        case .firstLine: return p.firstLineIndent == q.firstLineIndent
        case .before: return p.spaceBefore == q.spaceBefore && p.spaceBeforeAuto == q.spaceBeforeAuto
        case .after: return p.spaceAfter == q.spaceAfter && p.spaceAfterAuto == q.spaceAfterAuto
        case .line: return p.lineSpacing == q.lineSpacing && p.lineHeightPoints == q.lineHeightPoints
            && p.lineHeightIsMinimum == q.lineHeightIsMinimum && p.lineCollapsed == q.lineCollapsed
        case .keepNext: return p.keepNext == q.keepNext
        case .keepLines: return p.keepLines == q.keepLines
        case .bidi: return p.rightToLeft == q.rightToLeft
        }
    }

    /// `into` takes `from`'s value of this property.
    public func copy(from s: RichNamedStyle, into t: inout CharStyle, _ u: inout RichParagraphStyle) {
        let x = s.char, p = s.paragraph
        switch self {
        case .font: t.fontFamily = x.fontFamily; t.eastAsiaFontFamily = x.eastAsiaFontFamily
            t.complexFontFamily = x.complexFontFamily; t.hAnsiFontFamily = x.hAnsiFontFamily
        case .size: t.fontSize = x.fontSize; t.complexFontSize = x.complexFontSize
        case .bold: t.bold = x.bold
        case .italic: t.italic = x.italic
        case .underline: t.underline = x.underline; t.underlineKind = x.underlineKind; t.underlineColor = x.underlineColor
        case .strike: t.strikethrough = x.strikethrough; t.doubleStrike = x.doubleStrike
        case .caps: t.caps = x.caps
        case .smallCaps: t.smallCaps = x.smallCaps
        case .color: t.color = x.color; t.colorTheme = x.colorTheme
        case .script: t.script = x.script
        case .align: u.alignment = p.alignment
        case .indentLeft: u.indentLeft = p.indentLeft
        case .indentRight: u.indentRight = p.indentRight
        case .firstLine: u.firstLineIndent = p.firstLineIndent
        case .before: u.spaceBefore = p.spaceBefore; u.spaceBeforeAuto = p.spaceBeforeAuto
        case .after: u.spaceAfter = p.spaceAfter; u.spaceAfterAuto = p.spaceAfterAuto
        case .line: u.lineSpacing = p.lineSpacing; u.lineHeightPoints = p.lineHeightPoints
            u.lineHeightIsMinimum = p.lineHeightIsMinimum; u.lineCollapsed = p.lineCollapsed
        case .keepNext: u.keepNext = p.keepNext
        case .keepLines: u.keepLines = p.keepLines
        case .bidi: u.rightToLeft = p.rightToLeft
        }
    }
}

extension RichNamedStyle {
    /// What this style states itself, against its base `base`: the stored set where known, else (a built-in
    /// sheet, a style from before the set was kept) whatever differs from the base.
    public func ownProps(over base: RichNamedStyle?) -> Set<StyleProp> {
        if let own { return own }
        guard let base else { return Set(StyleProp.allCases) }
        return Set(StyleProp.allCases.filter { !$0.same(self, base) })
    }

    /// This style's look over `base`: the base's value of every property it does not state, its own of the rest.
    public func overlaid(on base: RichNamedStyle) -> RichNamedStyle {
        let mine = ownProps(over: base)
        var c = char, p = paragraph
        for k in StyleProp.allCases where !mine.contains(k) && !k.same(self, base) { k.copy(from: base, into: &c, &p) }
        var out = self
        if c != char { out.char = c }
        if p != paragraph { out.paragraph = p }
        if own == nil { out.own = mine }
        return out
    }

    /// The edit `old` -> `self` (Modify Style): every property whose value changed is now the style's own,
    /// added to what `self` says it owns (else what `old` did).
    public func owning(changesFrom old: RichNamedStyle, base: RichNamedStyle?) -> RichNamedStyle {
        var out = self
        var mine = own ?? old.ownProps(over: base)
        for k in StyleProp.allCases where !k.same(self, old) { mine.insert(k) }
        out.own = mine
        return out
    }
}
