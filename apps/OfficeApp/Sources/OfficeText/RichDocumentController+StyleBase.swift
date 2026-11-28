// W-ST-1: Modify Style's "Based on". The sheet holds each style's look resolved down its chain, so what a
// style inherits is told apart from what it states itself by value: a property equal to its base's is
// inherited and follows the base; a different one is the style's own and stays.

extension RichNamedStyle {
    /// This style moved from base `old` to base `new` (or `old` itself changed into `new`): every look
    /// property it shares with `old` takes `new`'s value, and its own properties stay.
    public func rebased(from old: RichNamedStyle, to new: RichNamedStyle) -> RichNamedStyle {
        var out = self
        var c = char, p = paragraph
        func ch<T: Equatable>(_ k: WritableKeyPath<CharStyle, T>) {
            if c[keyPath: k] == old.char[keyPath: k] { c[keyPath: k] = new.char[keyPath: k] }
        }
        func pa<T: Equatable>(_ k: WritableKeyPath<RichParagraphStyle, T>) {
            if p[keyPath: k] == old.paragraph[keyPath: k] { p[keyPath: k] = new.paragraph[keyPath: k] }
        }
        ch(\.fontFamily); ch(\.fontSize); ch(\.bold); ch(\.italic)
        ch(\.underline); ch(\.underlineKind); ch(\.underlineColor)
        ch(\.strikethrough); ch(\.doubleStrike); ch(\.color); ch(\.caps); ch(\.smallCaps); ch(\.script)
        pa(\.alignment); pa(\.indentLeft); pa(\.indentRight); pa(\.firstLineIndent)
        pa(\.spaceBefore); pa(\.spaceAfter); pa(\.lineSpacing); pa(\.lineHeightPoints); pa(\.lineHeightIsMinimum)
        pa(\.keepNext); pa(\.keepLines); pa(\.rightToLeft)
        if c != char { out.char = c }
        if p != paragraph { out.paragraph = p }
        return out
    }
}

extension RichDocumentController {
    /// Whether style `id` is `base` or reaches it down its Based on chain.
    public func style(_ id: String, isBasedOn base: String) -> Bool {
        var cur: String? = id
        var seen = Set<String>()
        while let s = cur, !seen.contains(s) {
            if s == base { return true }
            seen.insert(s)
            guard s != RichNamedStyle.normalId else { return false }
            cur = document.styles[s]?.basedOn ?? RichNamedStyle.normalId
        }
        return false
    }

    /// The styles Modify Style offers as a base for `id`: every paragraph style but itself and those based
    /// on it (Word refuses a loop), Normal first.
    public func basedOnChoices(for id: String) -> [RichNamedStyle] {
        let all = document.styles.styles.filter { $0.id != id && $0.paragraph.list == nil && !style($0.id, isBasedOn: id) }
        return all.filter { $0.id == RichNamedStyle.normalId } + all.filter { $0.id != RichNamedStyle.normalId }.sorted { $0.name < $1.name }
    }

    /// Modify Style's Based on: style `id` now inherits from `base` (nil or Normal: Normal). What it shared
    /// with the old base comes from the new one; what it states itself stays. Joins the strip's undo step.
    public func setStyleBase(_ id: String, to base: String?, coalescing: Bool = true) {
        guard id != RichNamedStyle.normalId, let entry = document.styles[id] else { return }
        let newId = base ?? RichNamedStyle.normalId
        guard newId != id, !style(newId, isBasedOn: id), let newBase = document.styles[newId] else { return }
        let oldBase = document.styles[entry.basedOn ?? RichNamedStyle.normalId] ?? newBase
        var e = entry.rebased(from: oldBase, to: newBase)
        e.basedOn = newId == RichNamedStyle.normalId ? nil : newId
        setStyleEntry(e, coalescing: coalescing)
    }
}
