// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// S-TX-2: the Home tab's text-box controls for a deck: Text Direction, Align Text and Columns on the selected shapes'
// text, one undo step each. They set what the Text Options dialog sets (`DeckController.TextOptions`) and save what
// PowerPoint writes: `bodyPr anchor`, `vert` (`vert`, `vert270`, `wordArtVert`), `numCol` and `spcCol`.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

extension Ribbon {
    func _slideTextBoxGroup(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let now = deck.selectedTextOptions
        let on = now != nil
        func change(_ f: @escaping (inout DeckController.TextOptions) -> Void) -> () -> Void {
            { guard var o = deck.selectedTextOptions else { return }; f(&o); deck.setTextOptions(o) }
        }
        func item(_ id: String, _ text: String, _ ticked: Bool, _ act: @escaping () -> Void) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Padding(key: ValueKey(id), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Text(text)),
                           leading: ticked ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary) : nil,
                           onPressed: on ? act : nil)
        }
        typealias D = DeckController.TextOptions.Direction
        let direction: [MenuFlyoutItemBase] = [
            ("horizontal", "Horizontal", D.horizontal), ("rotate90", "Rotate all text 90°", .rotate90),
            ("rotate270", "Rotate all text 270°", .rotate270), ("stacked", "Stacked", .stacked),
        ].map { id, text, d in item("slides.textdir.\(id)", text, now?.direction == d, change { $0.direction = d }) }
        let align: [MenuFlyoutItemBase] = [("top", "Top", TextAnchor.top), ("middle", "Middle", .middle), ("bottom", "Bottom", .bottom)]
            .map { id, text, a in item("slides.textalign.\(id)", text, now?.anchor == a, change { $0.anchor = a }) }
        // A box's columns: its spacing stays what it was (PowerPoint's default is none, and writes no spcCol for it).
        func columns(_ n: Int) -> () -> Void { change { $0.columns = n } }
        let cols: [MenuFlyoutItemBase] = [
            item("slides.textcols.1", "One", now?.columns == 1, columns(1)),
            item("slides.textcols.2", "Two", now?.columns == 2, columns(2)),
            item("slides.textcols.3", "Three", now?.columns == 3, columns(3)),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("More Columns…"), onPressed: on ? { [session] in session.onTextOptions?() } : nil),
        ]
        return Chrome.group("Text Box", fluent, [Chrome.rows([
            Chrome.menuButton(FluentSystemIcons.paragraphDirectionRight, "Text Direction", "Direction of the text in the shape", fluent,
                              items: direction, enabled: on),
            Chrome.menuButton(FluentSystemIcons.alignCenter, "Align Text", "Top, middle or bottom of the shape", fluent,
                              items: align, enabled: on),
            Chrome.menuButton(FluentSystemIcons.columns, "Columns", "Columns in the shape", fluent, items: cols, enabled: on),
        ])])
    }
}
