// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Format Painter in Slides: pick up a shape's look (fill, outline, effects) and its text's look, or just the look of the
// text being edited, and give it to the next shape picked (or, for text, the next text selected). Pressed twice quickly it
// stays on until Esc. The look travels through the same fields the ribbon's own commands set, so it saves as they do.
import Flutter
import FlutterSwiftBridge
import OfficeText
import Foundation

/// What a shape's painter carries of the shape itself.
struct SlideShapeLook: Equatable {
    var fill: Color?, fillScheme: String?, fillStyle: SlideFill?
    var outline: Color?, outlineScheme: String?, outlineFill: SlideFill?
    var outlineWidth: Double, outlineDash: String?, outlineJoin: String?, outlineCap: String?, outlineCompound: String?
    var headEnd: LineEnd?, tailEnd: LineEnd?
    var shadow: CharShadow?, innerShadow: CharShadow?, reflection: Reflection?
    var glowRadius: Double?, glowColor: Color?, softEdge: Double?, bevel: ShapeBevel?
    var isLine: Bool
}

/// What is waiting to be painted: a shape's look with its text's look (a shape picked up), or a text's look alone.
struct SlideFormatSample {
    var shape: SlideShapeLook?
    var text: FormatSample?
    /// The shape it was picked up from: picking that one again paints nothing.
    var sourceId: Int?
}

extension DeckController {
    /// Whether the painter is loaded.
    var formatPainterOn: Bool { formatPainter != nil }

    /// Pick up the format of the selected shape (its look and its text's), or with `editing` text the format at its caret
    /// or selection alone.
    @discardableResult
    func copyFormat(editing: RichDocumentController?) -> Bool {
        if let editing {
            formatPainter = SlideFormatSample(shape: nil, text: editing.copyFormat(), sourceId: nil)
            formatPainterSticky = false
            notifyListeners()
            return true
        }
        guard let s = selection.first else { return false }
        var text: FormatSample?
        if let t = s.text {
            let work = RichDocumentController(document: t.document)
            work.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
            text = work.copyFormat()
        }
        formatPainter = SlideFormatSample(shape: Self.look(of: s), text: text, sourceId: s.id)
        formatPainterSticky = false
        notifyListeners()
        return true
    }

    func cancelFormatPainter() {
        guard formatPainter != nil else { return }
        formatPainter = nil
        formatPainterSticky = false
        notifyListeners()
    }

    static func look(of s: SlideShape) -> SlideShapeLook {
        SlideShapeLook(fill: s.fill, fillScheme: s.fillScheme, fillStyle: s.fillStyle,
                       outline: s.outline, outlineScheme: s.outlineScheme, outlineFill: s.outlineFill,
                       outlineWidth: s.outlineWidth, outlineDash: s.outlineDash, outlineJoin: s.outlineJoin, outlineCap: s.outlineCap,
                       outlineCompound: s.outlineCompound, headEnd: s.headEnd, tailEnd: s.tailEnd,
                       shadow: s.shadow, innerShadow: s.innerShadow, reflection: s.reflection,
                       glowRadius: s.glowRadius, glowColor: s.glowColor, softEdge: s.softEdge, bevel: s.bevel,
                       isLine: s.preset?.isLine == true)
    }

    /// Lay a shape's look on `s`: a line takes only a line's look, and a shape with a fill is not given a line's (no fill).
    func _give(_ l: SlideShapeLook, to s: SlideShape) {
        if !(s.preset?.isLine == true), !l.isLine {
            s.fill = l.fill; s.fillScheme = l.fillScheme; s.fillStyle = l.fillStyle
            s.keptLook?.fillReplaced = true
        }
        s.outline = l.outline; s.outlineScheme = l.outlineScheme; s.outlineFill = l.outlineFill
        s.outlineWidth = l.outlineWidth; s.outlineDash = l.outlineDash; s.outlineJoin = l.outlineJoin; s.outlineCap = l.outlineCap
        s.outlineCompound = l.outlineCompound
        s.headEnd = l.headEnd; s.tailEnd = l.tailEnd
        s.shadow = l.shadow; s.innerShadow = l.innerShadow; s.reflection = l.reflection
        s.glowRadius = l.glowRadius; s.glowColor = l.glowColor; s.softEdge = l.softEdge; s.bevel = l.bevel
        s.keptLook?.lineReplaced = true; s.keptLook?.dashEdited = true; s.keptLook?.endsEdited = true
        s.keptLook?.effectsEdited = true; s.keptLook?.bevelEdited = true
    }

    /// Paints the selected shapes (those but the one it came from) with the loaded sample, one undo step; the painter is
    /// dropped unless it is on for good.
    func _paintSelection() {
        guard let sample = formatPainter, !selection.isEmpty,
              !selection.contains(where: { $0.id == sample.sourceId }) else { return }
        // A text-only sample waits for text to be selected (`paintText`), not for a shape.
        guard sample.shape != nil else { return }
        if !formatPainterSticky { formatPainter = nil }
        _checkpoint()
        for s in selection {
            if let look = sample.shape { _give(look, to: s) }
            if let text = sample.text, let c = s.text {
                let work = RichDocumentController(document: c.document)
                work.selectAll()
                work.pasteFormat(text)
                if work.document != c.document { c.load(work.document) }
            }
        }
        _changed()
    }

    /// A text selection ended in the editor `c` while a text-only sample is loaded: lay it on that selection.
    @discardableResult
    func paintText(in c: RichDocumentController) -> Bool {
        guard let sample = formatPainter, sample.shape == nil, let text = sample.text else { return false }
        c.selectWordForPainting()
        guard c.hasSelection else { return false }
        if !formatPainterSticky { formatPainter = nil }
        c.pasteFormat(text)
        notifyListeners()
        return true
    }
}
