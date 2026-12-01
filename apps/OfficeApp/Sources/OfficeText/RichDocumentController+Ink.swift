// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The Draw tab in Writer: a stroke is a drawing laid on the page, anchored in the paragraph nearest where it was drawn
// and positioned from the page's corner (Word's own ink is the same: a `wp:anchor` whose content is InkML). The editor
// reads the pen; this puts the stroke into the document and takes it out again, each one undo step.
import Flutter
import FlutterSwiftBridge
import Foundation

extension RichDocumentController {
    /// Makes the object for one stroke: its points in points from the object's top left, the box it fills on the page
    /// (`x`, `y` from the page's top left, `width`, `height`), and its number among the ink. The app that knows the file
    /// format answers (`WriterInk`); nil where it cannot.
    public nonisolated(unsafe) static var inkMaker: ((_ stroke: DocInkStroke, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ number: Int) -> ImageAttachment?)? = nil

    /// A stroke through `points` (x, y pairs in points from the page's top left) as an object on the page, anchored in the
    /// paragraph at `position` (or the nearest one that is not a picture's own), one undo step. The selection stays where
    /// it was. False when there is nothing to draw, nothing may be changed there, or changes are tracked.
    @discardableResult
    public func addInk(page points: [Double], color: Color, width: Double, highlighter: Bool, at position: RichPosition) -> Bool {
        guard let make = Self.inkMaker, points.count >= 2, !readOnly, !_selectionLocked(), _insertionMark() == nil,
              !document.paragraphs.isEmpty else { return false }
        var home = document.clamped(position).paragraph
        if document.paragraphs[home].isImage {
            guard let near = (home ..< document.paragraphs.count).first(where: { !document.paragraphs[$0].isImage })
                    ?? (0 ..< home).reversed().first(where: { !document.paragraphs[$0].isImage }) else { return false }
            home = near
        }
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        var i = 0
        while i + 1 < points.count {
            minX = min(minX, points[i]); maxX = max(maxX, points[i]); minY = min(minY, points[i + 1]); maxY = max(maxY, points[i + 1])
            i += 2
        }
        // A box never has no size, and holds the nib at its edges.
        let pad = max(1, width / 2 + 1)
        let x = max(0, minX - pad), y = max(0, minY - pad)
        let w = maxX + pad - x, h = maxY + pad - y
        var relative = points
        i = 0
        while i + 1 < relative.count { relative[i] -= x; relative[i + 1] -= y; i += 2 }
        let number = document.paragraphs.reduce(0) { $0 + $1.inlineImages.values.filter { $0.ink != nil }.count } + 1
        guard let object = make(DocInkStroke(points: relative, color: color, width: width, highlighter: highlighter), x, y, w, h, number) else { return false }
        edit {
            var target = document.paragraphs[home]
            let end = target.length
            var char = target.style(at: end)
            char.inlineImage = object.id
            char.note = nil; char.link = nil; char.revision = nil
            target.insert(RichParagraph.inlineImageCharacter, at: end, runs: [Run(length: 1, style: char)])
            target.inlineImages[object.id] = object
            perform(.restoreParagraphs(home, count: 1, [target]))
        }
        return true
    }

    /// The ink objects of the document: where each is anchored, and the strokes it draws.
    public func inkObjects() -> [(paragraph: Int, id: String, image: ImageAttachment)] {
        var out: [(Int, String, ImageAttachment)] = []
        for (i, p) in document.paragraphs.enumerated() where !p.inlineImages.isEmpty {
            for hit in inlineImageOffsets(in: i) {
                if let image = p.inlineImages[hit.id], image.ink != nil { out.append((i, hit.id, image)) }
            }
        }
        return out
    }

    /// Takes the ink objects `items` out of the text (paragraph, id): each is its one character, deleted. One undo step.
    @discardableResult
    public func removeInk(_ items: [(paragraph: Int, id: String)]) -> Bool {
        guard !readOnly, !_selectionLocked(), _insertionMark() == nil, !items.isEmpty else { return false }
        var done = false
        edit {
            for (index, id) in items.sorted(by: { $0.paragraph > $1.paragraph }) where index < document.paragraphs.count {
                guard let hit = inlineImageOffsets(in: index).first(where: { $0.id == id }) else { continue }
                var target = document.paragraphs[index]
                _ = target.delete(hit.offset ..< hit.offset + 1)
                target.inlineImages[id] = nil
                perform(.restoreParagraphs(index, count: 1, [target]))
                done = true
            }
        }
        return done
    }

    /// Takes every stroke of the document away (Clear Ink); false when there was none.
    @discardableResult
    public func clearInk() -> Bool {
        removeInk(inkObjects().map { ($0.paragraph, $0.id) })
    }

    public var hasInk: Bool { document.paragraphs.contains { $0.inlineImages.values.contains { $0.ink != nil } } }
}
