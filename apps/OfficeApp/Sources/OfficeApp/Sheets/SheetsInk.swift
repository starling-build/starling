// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Ink on a sheet: the Draw tab's pen and highlighter leave a stroke each, a drawing of its own that floats over the cells like
// a picture (so it is selected, moved, resized, deleted and undone as one), and the eraser takes the strokes it touches. A
// stroke is saved as Excel saves its own: InkML in `xl/ink/inkN.xml` named by a `xdr:contentPart` (see `SheetDrawingsXML`).
import Flutter
import FlutterSwiftBridge
import OfficeText
import Foundation

extension WorkbookController {
    /// The colour a stroke is drawn in: the pen's as chosen, the highlighter's as half-seen-through.
    var inkBrush: (color: Color, width: Double, highlighter: Bool) {
        let hi = inkTool == .highlighter
        return (hi ? DrawPalette.highlighter(inkColor) : DrawPalette.opaque(inkColor), hi ? highlighterWeight : penWeight, hi)
    }

    /// A stroke through `points` (sheet points from A1's corner) as a drawing of its own, one undo step. False when there are none.
    @discardableResult
    func addInk(points: [Offset]) -> Bool {
        let brush = inkBrush
        // A tap is a dot: a line of no length, which the round cap draws.
        let pts = points.count == 1 ? points + points : points
        guard let made = SheetInk.make(points: pts, color: brush.color, width: brush.width, highlighter: brush.highlighter) else { return false }
        let ws = sheet
        let count = ws.drawings.filter { if case .ink = $0.kind { return true } else { return false } }.count + 1
        structural {
            let anchor = ws.anchor(x: made.x, y: made.y, width: made.ink.width, height: made.ink.height)
            var d = SheetDrawing(name: "\(brush.highlighter ? "Highlighter" : "Ink") \(count)", anchor: anchor, kind: .ink(made.ink))
            d.editAs = "oneCell"
            ws.drawings.append(d)
            ws.drawingsEdited = true
        }
        _notify(selectionOnly: true)
        return true
    }

    /// Whether the sheet has any ink on it.
    var hasInk: Bool { sheet.drawings.contains { if case .ink = $0.kind { return true } else { return false } } }

    /// Takes away every stroke within `radius` of `(x, y)` (sheet points); true when any went. Between `beginJoinedStructural`
    /// and `endJoinedStructural` a whole drag of the eraser is one undo step.
    @discardableResult
    func eraseInk(x: Double, y: Double, radius: Double) -> Bool {
        let ws = sheet
        var hit: [Int] = []
        for (i, d) in ws.drawings.enumerated() {
            guard case .ink(let ink) = d.kind, !d.hidden else { continue }
            let f = ws.frame(d.anchor)
            let strokes = ink.scaled(toWidth: f.width, height: f.height)
            if strokes.contains(where: { $0.touches(x: x - f.x, y: y - f.y, radius: radius) }) { hit.append(i) }
        }
        guard !hit.isEmpty else { return false }
        structuralJoined {
            for i in hit.reversed() { ws.drawings.remove(at: i) }
            ws.drawingsEdited = true
        }
        selectedDrawing = nil
        return true
    }

    /// Takes all the ink off the sheet (one undo step); false when there was none.
    @discardableResult
    func clearInk() -> Bool {
        guard hasInk else { return false }
        let ws = sheet
        structural {
            ws.drawings.removeAll { if case .ink = $0.kind { return true } else { return false } }
            ws.drawingsEdited = true
        }
        selectedDrawing = nil
        _notify(selectionOnly: true)
        return true
    }
}
