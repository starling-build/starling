// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// What Word's Selection Pane (W-ED-4) lists: the body's floating objects, front first, each by the name the file gives it
// (`wp:docPr name`), which the pane renames.

import Foundation

/// A floating object of the document as the Selection Pane lists it.
public struct DocumentObject: Equatable, Sendable {
    /// The paragraph that holds it, and the inline picture's id when it is one set in that paragraph's text.
    public let index: Int
    public let id: String?
    /// Its name (`wp:docPr name`); empty when the file gives none.
    public let name: String
    /// The file hides it (`isHiddenObject`).
    public var hidden: Bool = false
    /// It is in the stack behind the text (`behindDoc="1"`), which Word lists under the ones in front.
    public let behindText: Bool
}

extension ImageAttachment {
    /// The file hides it (`wp:docPr hidden="1"`, the Selection Pane's eye): Word neither shows nor prints it, and a click
    /// on the page passes through it. It is kept, and written back.
    public var isHiddenObject: Bool {
        guard let xml = sourceXML, let tag = RichDocumentController._docPrTag(xml) else { return false }
        return xml.rangeOfSubstring(" hidden=\"1\"", in: tag) != nil || xml.rangeOfSubstring(" hidden=\"true\"", in: tag) != nil
    }
}

extension RichDocumentController {
    /// Every floating object of the body (one with its kept `wp:anchor` markup), front first as Word's Selection Pane lists
    /// them: the objects in front of the text from the top down, then those behind it. Within a layer the order is Bring
    /// Forward's (`stackLayer`).
    public var floatingObjects: [DocumentObject] {
        var seen = Set<String>()
        var front: [DocumentObject] = [], back: [DocumentObject] = []
        for (i, p) in document.paragraphs.enumerated() {
            let ids: [String?] = [nil] + p.inlineImages.sorted { $0.value.seq < $1.value.seq }.map { Optional($0.key) }
            for k in ids {
                guard let o = _floating(i, k), let xml = o.sourceXML, !seen.contains(o.id) else { continue }
                // The layer once, from the bottom up; reversed it is front first.
                let behind = xml.containsSubstring("behindDoc=\"1\"")
                for (li, lk) in stackLayer(at: i, inline: k).reversed() {
                    guard let lo = _floating(li, lk), seen.insert(lo.id).inserted else { continue }
                    let item = DocumentObject(index: li, id: lk, name: Self._docPrName(lo.sourceXML ?? ""), hidden: lo.isHiddenObject,
                                              behindText: behind)
                    if behind { back.append(item) } else { front.append(item) }
                }
            }
        }
        return front + back
    }

    /// The `name` of the first `wp:docPr` in `xml`, unescaped; empty without one.
    static func _docPrName(_ xml: String) -> String {
        guard let tag = _docPrTag(xml), let r = xml.rangeOfSubstring(" name=\"", in: tag),
              let end = xml.rangeOfSubstring("\"", in: r.upperBound ..< tag.upperBound) else { return "" }
        return _xmlUnescaped(String(xml[r.upperBound ..< end.lowerBound]))
    }

    /// The range of the first `<wp:docPr …>` start tag in `xml`.
    static func _docPrTag(_ xml: String) -> Range<String.Index>? {
        guard let open = xml.rangeOfSubstring("<wp:docPr "),
              let close = xml.rangeOfSubstring(">", in: open.upperBound ..< xml.endIndex) else { return nil }
        return open.lowerBound ..< close.upperBound
    }

    /// Rename the floating object at `index` (or its inline picture `id`), one undo step: its `wp:docPr name`, which Word's
    /// Selection Pane shows. Leading and trailing spaces are dropped. False when it does not float, the name is empty or
    /// unchanged, or its markup has no `wp:docPr`.
    @discardableResult
    public func renameObject(at index: Int, inline id: String? = nil, _ name: String) -> Bool {
        var name = name
        while name.first == " " { name.removeFirst() }
        while name.last == " " { name.removeLast() }
        guard !name.isEmpty, let old = _floating(index, id), let xml = old.sourceXML, let tag = Self._docPrTag(xml),
              Self._docPrName(xml) != name else { return false }
        let value = Self._xmlEscaped(name)
        var patched = xml
        if let r = xml.rangeOfSubstring(" name=\"", in: tag),
           let end = xml.rangeOfSubstring("\"", in: r.upperBound ..< tag.upperBound) {
            patched.replaceSubrange(r.upperBound ..< end.lowerBound, with: value)
        } else {
            patched.insert(contentsOf: " name=\"\(value)\"", at: xml.index(tag.lowerBound, offsetBy: "<wp:docPr".count))
        }
        var new = old
        new.sourceXML = patched
        _store(index, id, old: old, new: new)
        return true
    }

    /// Hide or show the floating object at `index` (or its inline picture `id`), one undo step: `wp:docPr hidden`, as the
    /// eye in Word's Selection Pane sets it (shown, the attribute is dropped). False when it does not float, is already so,
    /// or its markup has no `wp:docPr`.
    @discardableResult
    public func setObjectHidden(at index: Int, inline id: String? = nil, _ hidden: Bool) -> Bool {
        guard let old = _floating(index, id), let xml = old.sourceXML, let tag = Self._docPrTag(xml),
              old.isHiddenObject != hidden else { return false }
        var patched = xml
        if let r = xml.rangeOfSubstring(" hidden=\"", in: tag),
           let end = xml.rangeOfSubstring("\"", in: r.upperBound ..< tag.upperBound) {
            patched.removeSubrange(r.lowerBound ..< end.upperBound)
        }
        if hidden {
            let at = patched.index(tag.lowerBound, offsetBy: "<wp:docPr".count)
            patched.insert(contentsOf: " hidden=\"1\"", at: at)
        }
        var new = old
        new.sourceXML = patched
        // A hidden object cannot stay selected: the selection goes back to a caret.
        if hidden, pickedObjects.contains(where: { $0.index == index && $0.id == id }) {
            let rest = pickedObjects.filter { !($0.index == index && $0.id == id) }
            if !pickObjects(rest) { _caretOff(index, id) }
        }
        _store(index, id, old: old, new: new)
        return true
    }

    /// Show every floating object, or hide every one (the pane's Show All and Hide All), one undo step.
    @discardableResult
    public func setAllObjectsHidden(_ hidden: Bool) -> Bool {
        let list = floatingObjects.filter { $0.hidden != hidden }
        guard !list.isEmpty else { return false }
        var changed = false
        edit { for o in list { changed = setObjectHidden(at: o.index, inline: o.id, hidden) || changed } }
        return changed
    }

    /// The caret beside the object at `index` (or its inline picture `id`), which is then no longer selected: before the
    /// picture in its line, or at the start of the next paragraph (the end of the one before at the document's end).
    private func _caretOff(_ index: Int, _ id: String?) {
        if let id, let at = inlineImageOffsets(in: index).first(where: { $0.1 == id })?.0 {
            moveTo(RichPosition(paragraph: index, offset: at), extend: false)
        } else if index + 1 < document.paragraphs.count, !document.paragraphs[index + 1].isImage {
            moveTo(RichPosition(paragraph: index + 1, offset: 0), extend: false)
        } else if index > 0, !document.paragraphs[index - 1].isImage {
            moveTo(RichPosition(paragraph: index - 1, offset: document.paragraphs[index - 1].length), extend: false)
        }
        shapePicks = []
    }
}
