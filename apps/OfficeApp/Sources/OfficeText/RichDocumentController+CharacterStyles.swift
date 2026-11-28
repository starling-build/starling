// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-ST-2: character styles from the Styles pane — make one from the
// selection's formatting, apply one to the selection, change one (every run
// that names it follows), take one off. Each is one undo step.

import Foundation

extension RichDocumentController {
    /// The character style the caret's run names, if the document has it.
    public var currentCharacterStyleId: String? {
        guard let id = currentCharStyle.styleId, document.characterStyles.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// The id a new style named `name` gets: its letters and digits, made
    /// unique against every style id the document has.
    func _freshStyleId(_ name: String) -> String {
        var id = String(name.filter { $0.isLetter || $0.isNumber })
        if id.isEmpty { id = "Style" }
        func taken(_ s: String) -> Bool {
            document.styles[s] != nil || document.characterStyles.contains { $0.id == s }
                || document.keptCharacterStyles[s] != nil
        }
        var unique = id, n = 2
        while taken(unique) { unique = "\(id)\(n)"; n += 1 }
        return unique
    }

    /// Is `name` already a style's name (paragraph or character)?
    public func styleNameTaken(_ name: String) -> Bool {
        let n = name.lowercased()
        return document.styles.styles.contains { $0.name.lowercased() == n }
            || document.characterStyles.contains { $0.name.lowercased() == n }
            || document.keptCharacterStyleIds[n] != nil
    }

    /// Word's New Style with Style type Character: a style named `name`
    /// holding the selection's character formatting, applied to the
    /// selection. Returns its id, or nil for an empty or already-used name.
    @discardableResult
    public func createCharacterStyleFromSelection(name: String) -> String? {
        var name = name
        while name.first == " " { name.removeFirst() }
        while name.last == " " { name.removeLast() }
        guard !name.isEmpty, !styleNameTaken(name) else { return nil }
        let id = _freshStyleId(name)
        let style = RichCharacterStyle(id: id, name: name, look: RichCharacterStyle.held(currentCharStyle))
        edit {
            perform(.setCharacterStyles(old: document.characterStyles, new: document.characterStyles + [style]))
            _applyCharacterStyle(style)
        }
        return id
    }

    /// Apply the character style `id` to the selection (the typing style at
    /// a collapsed caret); nil takes the runs' character style off (Word's
    /// Default Paragraph Font). A run's own formatting the old style did not
    /// give it stays.
    public func applyCharacterStyle(_ id: String?) {
        if let id {
            guard let style = document.characterStyles.first(where: { $0.id == id }) else { return }
            edit { _applyCharacterStyle(style) }
        } else {
            let styles = document.characterStyles
            applyCharStyle { run in
                if let old = run.styleId, let s = styles.first(where: { $0.id == old }) { s.take(from: &run) }
                run.styleId = nil
            }
        }
    }

    func _applyCharacterStyle(_ style: RichCharacterStyle) {
        let styles = document.characterStyles
        applyCharStyle { run in
            if let old = run.styleId, let s = styles.first(where: { $0.id == old }) { s.take(from: &run) }
            style.put(on: &run)
        }
    }

    /// Replace the character style of `style.id` (Modify): every run that
    /// names it and still holds the old style's value for a property takes
    /// the new one. `coalescing` merges a strip's edits into one undo step.
    public func setCharacterStyle(_ style: RichCharacterStyle, coalescing: Bool = false) {
        guard let i = document.characterStyles.firstIndex(where: { $0.id == style.id }) else { return }
        let old = document.characterStyles[i]
        var new = style
        new.look = RichCharacterStyle.held(style.look)
        new.fromFile = false
        guard new != old else { return }
        var list = document.characterStyles
        list[i] = new
        edit(kind: coalescing ? .styleEdit : .other) {
            perform(.setCharacterStyles(old: document.characterStyles, new: list))
            for p in document.paragraphs.indices {
                var para = document.paragraphs[p]
                guard para.runs.contains(where: { $0.style.styleId == style.id }) else { continue }
                let before = para.runs
                for r in para.runs.indices where para.runs[r].style.styleId == style.id {
                    new.restyle(&para.runs[r].style, from: old)
                }
                if para.runs != before { perform(.setRuns(p, old: before, new: para.runs)) }
            }
        }
    }

    /// Delete the character style `id`: its runs lose what it gave them, as
    /// Word's Delete does.
    public func deleteCharacterStyle(_ id: String) {
        guard let style = document.characterStyles.first(where: { $0.id == id }) else { return }
        edit {
            for p in document.paragraphs.indices {
                var para = document.paragraphs[p]
                guard para.runs.contains(where: { $0.style.styleId == id }) else { continue }
                let before = para.runs
                for r in para.runs.indices where para.runs[r].style.styleId == id { style.take(from: &para.runs[r].style) }
                if para.runs != before { perform(.setRuns(p, old: before, new: para.runs)) }
            }
            perform(.setCharacterStyles(old: document.characterStyles, new: document.characterStyles.filter { $0.id != id }))
        }
    }
}
