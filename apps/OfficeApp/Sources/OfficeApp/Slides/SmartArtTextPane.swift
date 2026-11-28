// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The SmartArt Text pane (S-SM-1): the selected diagram's nodes as an outline, one line per node, indented by level.
// Typing into a line types into its node; Enter starts a new node after the line, Tab and Shift+Tab move the line a level
// in or out, Backspace on an empty line deletes its node, and Up and Down move between lines. Every change goes into the
// diagram's data, which is what PowerPoint lays the diagram out from.

import Flutter
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// The Text pane's key actions on a SmartArt outline, apart from the widget so they can be tested.
enum SmartArtTextKeys {
    /// What a key on line `i` (its text `text`) does to the diagram: the edit, and the line to type into afterwards (an
    /// index in the new outline). Nil when the key is the text box's own (Backspace inside a line, Up on the first line).
    static func action(_ key: FluentTextBoxKey, shift: Bool, line i: Int, text: String, lines: [SmartArtLine])
        -> (edit: ((SmartArtData) -> Void)?, focus: Int)? {
        guard i < lines.count else { return nil }
        switch key {
        case .enter:
            return ({ m in m.apply(SmartArtOutline.newLine(m.outline, i, id: m.addNode([""]))) }, i + 1)
        case .tab:
            guard let l = shift ? SmartArtOutline.promote(lines, i) : SmartArtOutline.demote(lines, i) else { return (nil, i) }
            return ({ m in m.apply(l) }, i)
        case .backspace:
            guard text.isEmpty, lines.count > 1 else { return nil }
            return ({ m in m.apply(SmartArtOutline.deleteLine(m.outline, i)) }, max(i - 1, 0))
        case .up:
            return i > 0 ? (nil, i - 1) : nil
        case .down:
            return i + 1 < lines.count ? (nil, i + 1) : nil
        }
    }
}

final class SmartArtTextPane: StatefulWidget {
    let deck: DeckController
    let onClose: () -> Void
    /// The node to type into, with a tag that changes each time it is asked for ("id#tag"), so the same node asked for
    /// twice takes the focus twice.
    let focus: String?

    init(deck: DeckController, focus: String? = nil, onClose: @escaping () -> Void) {
        self.deck = deck
        self.focus = focus
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { SmartArtTextPaneState() }
}

final class SmartArtTextPaneState: State<StatefulWidget> {
    private var _w: SmartArtTextPane { widget as! SmartArtTextPane }
    private var deck: DeckController { _w.deck }
    /// Each node's line text, by node id.
    private var _text: [String: TextEditingController] = [:]
    /// The line to type into next (a node id) and a count that remounts its box, so it takes the focus.
    private var _focus: String? = nil
    private var _focusGen = 0
    private var _listening: DeckController? = nil
    /// The deck's current node as the pane last saw it: one the ribbon moves to (a shape just added) takes the focus.
    private var _seen: String? = nil

    /// The diagram the pane is for: the one shape selected, when it is a SmartArt.
    private var _shape: SlideShape? {
        guard deck.selection.count == 1, let s = deck.selection.first, s.opaque?.diagram != nil else { return nil }
        return s
    }

    override func initState() {
        super.initState()
        _listen()
        _sync()
        _take(_w.focus)
    }

    override func didUpdateWidget(_ oldWidget: StatefulWidget) {
        super.didUpdateWidget(oldWidget)
        if _listening !== deck { _listen(); _sync() }
        if let old = oldWidget as? SmartArtTextPane, old.focus != _w.focus { _take(_w.focus) }
    }

    /// Types into the node the canvas asked for ("id#tag").
    private func _take(_ focus: String?) {
        guard let focus, let id = focus.split(separator: "#").first else { return }
        _focus = String(id)
        _focusGen += 1
        _seen = _focus
        deck.smartArtNode = _focus
    }

    override func dispose() {
        _listening?.removeListeners(owner: self)
        _listening = nil
        super.dispose()
    }

    private func _listen() {
        _listening?.removeListeners(owner: self)
        deck.addListener({ [weak self] in self?._sync() }, owner: self)
        _listening = deck
    }

    /// Each line's box says its node's text: after an undo, a layout change or another diagram selected. A box already
    /// saying it is left alone, so its cursor stays where the user is typing.
    private func _sync() {
        guard let doc = _shape?.opaque?.diagram else { return }
        if let n = deck.smartArtNode, n != _seen {
            _seen = n
            _focus = n
            _focusGen += 1
        }
        for line in doc.outline {
            let said = line.text.joined(separator: " ")
            if let c = _text[line.id] {
                if c.text != said { c.value = TextEditingValue(text: said, selection: TextSelection(baseOffset: said.count, extentOffset: said.count)) }
            } else {
                let c = TextEditingController()
                c.value = TextEditingValue(text: said, selection: TextSelection(baseOffset: said.count, extentOffset: said.count))
                _text[line.id] = c
            }
        }
    }

    private func _key(_ key: FluentTextBoxKey, _ shift: Bool, _ shape: SlideShape, _ i: Int) -> Bool {
        guard let doc = shape.opaque?.diagram else { return false }
        let lines = doc.outline
        guard i < lines.count,
              let act = SmartArtTextKeys.action(key, shift: shift, line: i, text: _text[lines[i].id]?.text ?? "", lines: lines)
        else { return false }
        if let edit = act.edit { deck.editSmartArt(shape, edit) }
        let now = shape.opaque?.diagram?.outline ?? lines
        if act.focus < now.count {
            _focus = now[act.focus].id
            _focusGen += 1
            _seen = _focus
            deck.smartArtNode = _focus
        }
        _sync()
        setState {}
        return true
    }

    override func build(_ context: any BuildContext) -> Widget {
        AnimatedBuilder(animation: deck, builder: { [self] ctx, _ in _panel(ctx) })
    }

    private func _panel(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let ink = fluent.resources.textFillColorPrimary
        var rows: [Widget] = []
        if let shape = _shape, let doc = shape.opaque?.diagram {
            for (i, line) in doc.outline.enumerated() {
                let id = line.id
                let c = _text[id] ?? TextEditingController(text: line.text.joined(separator: " "))
                _text[id] = c
                let focused = _focus == id
                rows.append(Padding(
                    key: ValueKey("satext.row.\(id)" + (focused ? ".\(_focusGen)" : "")),
                    padding: EdgeInsets(left: 18 * Double(line.depth), top: 2, right: 0, bottom: 2),
                    child: Row(children: [
                        Padding(padding: EdgeInsets(left: 0, top: 0, right: 6, bottom: 0),
                                child: Text(line.depth == 0 ? "•" : "◦", style: fluent.typography.body?.copyWith(color: ink))),
                        Expanded(child: SizedBox(width: nil, height: 28, child: FluentTextBox(
                            controller: c,
                            placeholderText: "[Text]",
                            onChanged: { [deck] text in
                                // (A box set to its node's text, after an undo, is no edit.)
                                guard shape.opaque?.diagram?.outline.first(where: { $0.id == id })?.text.joined(separator: " ") != text
                                else { return }
                                deck.smartArtNode = id
                                deck.editSmartArt(shape, coalesce: "satext.\(id)") { $0.setText(id, [text]) }
                            },
                            autofocus: focused,
                            onKey: { [weak self] key, shift in self?._key(key, shift, shape, i) ?? false }))),
                    ])))
            }
        } else {
            rows.append(Padding(padding: EdgeInsets(left: 8, top: 8, right: 8, bottom: 8), child: Text(
                "Select a SmartArt graphic to type its text here.",
                style: fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary))))
        }
        let header = Row(children: [
            Expanded(child: Text("Type your text here", style: fluent.typography.bodyStrong)),
            Padding(key: ValueKey("satext.close"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                    child: IconButton(icon: Icon(FluentSystemIcons.close, size: 14, color: ink), onPressed: _w.onClose)),
        ])
        return SizedBox(width: 300, height: nil, child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border(left: BorderSide(color: fluent.resources.controlStrokeColorDefault, width: 1))),
            child: Padding(padding: EdgeInsets(left: 12, top: 12, right: 12, bottom: 12), child: Column(
                crossAxisAlignment: .stretch, children: [
                    header,
                    SizedBox(width: nil, height: 8, child: nil),
                    Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: rows))),
                ]))))
    }
}
