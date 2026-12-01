// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Writer's Draw tab: the same tools as Slides' (pen, highlighter, eraser, the colours, the weight, Draw with Touch), with
// the strokes laid on the page as Word's ink (`WriterInk`). Picking a tool puts it in the document's hand; leaving the tab
// puts it down.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

extension Ribbon {
    func writerDrawGroups(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        func tool(_ icon: IconData, _ label: String, _ t: InkTool) -> Widget {
            Chrome.bigToggle(icon, label, c.inkTool == t, fluent) { [c] in c.inkTool = c.inkTool == t ? nil : t }
        }
        let inking = c.inkTool == .pen || c.inkTool == .highlighter
        let swatches: [Widget] = DrawPalette.colors.map { (name, color) in
            let on = inking && DrawPalette.opaque(c.inkColor) == color
            return SizedBox(key: ValueKey("draw.color.\(name)"), width: 32, height: 32, child: FlatButton(
                child: Chrome.swatch(color, fluent), tip: name, checked: on, isToggle: true, width: 32, height: 32) { [c] in
                    c.inkColor = color
                    if c.inkTool == nil || c.inkTool == .eraser { c.inkTool = .pen }
                })
        }
        let weight = c.inkTool == .highlighter ? c.highlighterWeight : c.penWeight
        return [
            Chrome.group("Tools", fluent, [
                tool(FluentSystemIcons.edit, "Pen", .pen),
                tool(FluentSystemIcons.highlight, "Highlighter", .highlighter),
                tool(FluentSystemIcons.textClearFormatting, "Eraser", .eraser),
            ]),
            Chrome.group("Colour and Weight", fluent, [
                Chrome.rows([Chrome.row(Array(swatches.prefix(4))), Chrome.row(Array(swatches.dropFirst(4)))]),
                Chrome.rows([
                    Chrome.spinner("Weight", weight, fluent, step: 0.5, unit: "pt", minimum: 0.25) { [c] in
                        let v = max(0.25, min(48, $0))
                        if c.inkTool == .highlighter { c.highlighterWeight = v } else { c.penWeight = v }
                    },
                ]),
            ]),
            Chrome.group("Ink", fluent, [
                Chrome.rows([
                    Chrome.textToggle("Draw with Touch", c.inkWithTouch, fluent) { [c] in c.inkWithTouch = !c.inkWithTouch },
                    Chrome.small(FluentSystemIcons.delete, "Clear Ink", fluent, enabled: c.hasInk) { [c] in c.clearInk() },
                ]),
            ]),
        ]
    }
}
