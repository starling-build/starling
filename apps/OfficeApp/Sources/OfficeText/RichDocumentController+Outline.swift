// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Word's Navigation pane, the document side (W-ED-5): the headings it lists, a heading's section (the heading
// and everything under it up to the next heading of its level or higher), and what the pane's Headings tab does
// with one: move it by drag, promote, demote, add a heading before, after or under it, delete it, select it.
// The Results tab's hits come from the same search as Find (`_hits`).

import Foundation

public enum NewHeadingPlace: Sendable { case before, after, subheading }

extension RichDocumentController {
    /// Every heading the Navigation pane lists, in order: paragraphs with an outline level 1–9. A blank heading is
    /// left out, as Word leaves it out, unless it is `keeping` (the paragraph being typed into).
    public func outlineHeadings(keeping: Int? = nil) -> [(index: Int, level: Int, text: String)] {
        var out: [(Int, Int, String)] = []
        for (i, p) in document.paragraphs.enumerated() {
            guard let level = p.style.heading, (1 ... 9).contains(level) else { continue }
            let text = p.text.trimmingWhitespace()
            guard !text.isEmpty || i == keeping else { continue }
            out.append((i, level, text))
        }
        return out
    }

    /// The heading at `index` and what belongs to it: up to the next heading of its level or higher.
    public func headingSection(_ index: Int) -> Range<Int> {
        let paras = document.paragraphs
        guard index >= 0, index < paras.count, let level = paras[index].style.heading else { return index ..< index }
        var end = index + 1
        while end < paras.count {
            if let l = paras[end].style.heading, l <= level { break }
            end += 1
        }
        return index ..< end
    }

    /// A paragraph boundary (before paragraph `b`) that does not cut through a table.
    private func _cleanBoundary(_ b: Int) -> Bool {
        let paras = document.paragraphs
        guard b > 0, b < paras.count, let above = paras[b - 1].cell, let below = paras[b].cell else { return true }
        return above.table != below.table
    }

    /// Whether the section of the heading at `index` can move to just before paragraph `target` (the paragraph
    /// count for the end): not into itself, not where it already is, and not cutting a table.
    public func canMoveHeadingSection(_ index: Int, before target: Int) -> Bool {
        let range = headingSection(index)
        guard !range.isEmpty, target >= 0, target <= document.paragraphs.count else { return false }
        guard target < range.lowerBound || target > range.upperBound else { return false }
        return _cleanBoundary(range.lowerBound) && _cleanBoundary(range.upperBound) && _cleanBoundary(target)
    }

    /// Word's drag in the Headings tab: the heading and its section move to just before paragraph `target`, as one
    /// step to undo. The caret goes to the moved heading. False when the move cannot be made.
    @discardableResult
    public func moveHeadingSection(_ index: Int, before target: Int) -> Bool {
        guard canMoveHeadingSection(index, before: target) else { return false }
        let range = headingSection(index)
        let block = Array(document.paragraphs[range])
        var landed = 0
        edit {
            if target < range.lowerBound {
                perform(.removeParagraphs(at: range.lowerBound, block))
                perform(.insertParagraphs(at: target, block))
                landed = target
            } else {
                perform(.insertParagraphs(at: target, block))
                perform(.removeParagraphs(at: range.lowerBound, block))
                landed = target - block.count
            }
            let at = RichPosition(paragraph: landed, offset: 0)
            selection = RichSelection(anchor: at, focus: at)
        }
        return true
    }

    /// Promote (`by` -1) or demote (+1) one heading, Heading 1 to 9, keeping the selection.
    public func shiftHeadingLevel(_ index: Int, by delta: Int) {
        guard index < document.paragraphs.count, let level = document.paragraphs[index].style.heading else { return }
        let next = min(9, max(1, level + delta))
        guard next != level else { return }
        let keep = selection
        let at = RichPosition(paragraph: index, offset: 0)
        edit {
            selection = RichSelection(anchor: at, focus: at)
            setHeading(next)
            selection = keep
        }
    }

    /// New Heading Before / After and New Subheading: an empty heading paragraph before the heading (its level),
    /// after its section (its level) or at the end of its section one level down; the caret goes into it.
    public func insertHeading(_ place: NewHeadingPlace, relativeTo index: Int) {
        guard index < document.paragraphs.count, let level = document.paragraphs[index].style.heading else { return }
        let range = headingSection(index)
        let at = place == .before ? range.lowerBound : range.upperBound
        guard _cleanBoundary(at) else { return }
        let newLevel = place == .subheading ? min(9, level + 1) : level
        edit {
            var p = RichParagraph()
            p.style = document.paragraphs[index].style
            p.style.pageBreakBefore = false
            p.style.collapsed = false
            perform(.insertParagraphs(at: at, [p]))
            let pos = RichPosition(paragraph: at, offset: 0)
            selection = RichSelection(anchor: pos, focus: pos)
            if newLevel != level { setHeading(newLevel) }
        }
    }

    /// Delete: the heading and its section, as one step. The document keeps one paragraph at least.
    public func deleteHeadingSection(_ index: Int) {
        let range = headingSection(index)
        guard !range.isEmpty, _cleanBoundary(range.lowerBound), _cleanBoundary(range.upperBound) else { return }
        let block = Array(document.paragraphs[range])
        edit {
            if block.count == document.paragraphs.count { perform(.insertParagraphs(at: document.paragraphs.count, [RichParagraph()])) }
            perform(.removeParagraphs(at: range.lowerBound, block))
            let pos = document.clamped(RichPosition(paragraph: range.lowerBound, offset: 0))
            selection = RichSelection(anchor: pos, focus: pos)
        }
    }

    /// Select Heading and Content.
    public func selectHeadingSection(_ index: Int) {
        let range = headingSection(index)
        guard !range.isEmpty else { return }
        let last = range.upperBound - 1
        selection = RichSelection(anchor: RichPosition(paragraph: range.lowerBound, offset: 0),
                                  focus: RichPosition(paragraph: last, offset: document.paragraphs[last].length))
    }

    /// Every match of `pattern`, in document order (the Navigation pane's Results).
    public func findAll(_ pattern: TextPattern, format: FindFormat = FindFormat()) -> [RichSelection] {
        _hits(pattern, format).map(\.range)
    }

    /// The matches of `highlightPattern`, cached until the next edit (what the document washes yellow).
    public var highlightedHits: [RichSelection] {
        guard let pattern = highlightPattern else { return [] }
        if let c = _highlightCache, c.revision == revision { return c.hits }
        let hits = findAll(pattern)
        _highlightCache = (revision, hits)
        return hits
    }
}
