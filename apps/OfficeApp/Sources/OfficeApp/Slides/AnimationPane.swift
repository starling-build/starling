// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The Animation Pane (S7): the current slide's animations in the order they
// play, numbered by the click that starts them, beside the slide; each
// trigger shape's under its own heading. A row picks that animation (and
// selects its shape) for the ribbon's edits; the pane's buttons reorder and
// remove.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

final class AnimationPane: StatelessWidget {
    let deck: DeckController
    let onClose: () -> Void

    init(deck: DeckController, onClose: @escaping () -> Void) {
        self.deck = deck
        self.onClose = onClose
        super.init()
    }

    /// PowerPoint's colours for the four kinds: green comes in, yellow stands out, red goes, the accent moves.
    static func kindColor(_ k: ShapeAnimation.Kind, _ accent: Color) -> Color {
        switch k {
        case .entrance: return Color(0xFF2E9E44)
        case .emphasis: return Color(0xFFC9A000)
        case .exit: return Color(0xFFD13438)
        case .path: return accent
        }
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let ink = fluent.resources.textFillColorPrimary
        let accent = fluent.accentColor.defaultBrushFor(fluent.brightness)
        let slide = deck.currentSlide
        let numbers = AnimationPlan.clickNumbers(slide.animations)
        let selectedSet = deck.selectedAnimationIndices
        let selected = selectedSet.first
        var rows: [Widget] = []
        // The slide's own clicks first, then each trigger shape's section.
        var sections: [Int?] = [nil]
        for a in slide.animations { if let t = a.trigger, !sections.contains(t) { sections.append(t) } }
        for section in sections {
            if let t = section {
                rows.append(Padding(padding: EdgeInsets(left: 8, top: 10, right: 8, bottom: 4), child: Text(
                    "Trigger: \(deck.animationLabel(t))", style: fluent.typography.bodyStrong)))
            }
            for (i, a) in slide.animations.enumerated() where a.trigger == section {
                let label = deck.animationLabel(a.shapeId, paragraph: a.paragraph)
                let isSelected = selectedSet.contains(i)
                let number = a.start == .onClick || numbers[i] == 0 ? "\(numbers[i])" : ""
                let marker: Widget = a.start == .afterPrevious
                    ? Icon(FluentSystemIcons.clock, size: 12, color: fluent.resources.textFillColorSecondary)
                    : SizedBox(width: 12, height: 12, child: nil)
                rows.append(KeyboardRow(label: "\(a.effect.kind.name) \(a.effect.name) \(label)", activate: { [deck] in deck.pickAnimation(i) }, child: Listener(
                    onPointerDown: { [deck] _ in deck.pickAnimation(i) },
                    behavior: .opaque,
                    child: ColoredBox(
                        color: isSelected ? accent.withOpacity(0.14) : Color(0x00000000),
                        child: Padding(padding: EdgeInsets(left: 8, top: 6, right: 8, bottom: 6), child: Row(children: [
                            SizedBox(width: 22, height: nil, child: Text(number, style: fluent.typography.bodyStrong)),
                            marker,
                            SizedBox(width: 6, height: nil, child: nil),
                            SizedBox(width: 84, height: nil, child: Text(a.effect.name,
                                                                         style: fluent.typography.caption?.copyWith(color: Self.kindColor(a.effect.kind, accent)))),
                            Expanded(child: Text(label, style: fluent.typography.caption, overflow: .ellipsis, maxLines: 1)),
                        ]))))))
            }
        }
        if rows.isEmpty {
            rows.append(Padding(padding: EdgeInsets(left: 8, top: 8, right: 8, bottom: 8), child: Text(
                slide.animationsKept
                    ? "This slide's animations come from the file and are kept as they are."
                    : "Select a shape, then pick an animation on the Animations tab.",
                style: fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary))))
        }
        let toolbar = Row(children: [
            Chrome.icon(FluentSystemIcons.chevronUp, "Move earlier", fluent) { [deck] in
                if let i = selected { deck.moveAnimation(i, by: -1) }
            },
            Chrome.icon(FluentSystemIcons.chevronDown, "Move later", fluent) { [deck] in
                if let i = selected { deck.moveAnimation(i, by: 1) }
            },
            Chrome.icon(FluentSystemIcons.delete, "Remove", fluent) { [deck] in
                if let i = selected { deck.removeAnimation(i) }
            },
        ])
        let header = Row(children: [
            Expanded(child: Text("Animation Pane", style: fluent.typography.bodyStrong)),
            IconButton(icon: Icon(FluentSystemIcons.close, size: 14, color: ink), onPressed: onClose),
        ])
        return SizedBox(width: 300, height: nil, child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border(left: BorderSide(color: fluent.resources.controlStrokeColorDefault, width: 1))),
            child: Padding(padding: EdgeInsets(left: 12, top: 12, right: 12, bottom: 12), child: Column(
                crossAxisAlignment: .stretch, children: [
                    header,
                    SizedBox(width: nil, height: 8, child: nil),
                    toolbar,
                    SizedBox(width: nil, height: 6, child: nil),
                    Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: rows))),
                ]))))
    }
}
