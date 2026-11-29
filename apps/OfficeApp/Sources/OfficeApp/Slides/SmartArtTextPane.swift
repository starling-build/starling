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

/// What the Text pane types into: the app showing it (Slides' deck, Word's document), for the one SmartArt selected.
protocol SmartArtTextHost: AnyObject {
    /// Told of every change: the selection, an edit, an undo.
    var smartArtNotifier: ChangeNotifier { get }
    /// The selected diagram's outline, nil where no one SmartArt is selected.
    var smartArtOutline: [SmartArtLine]? { get }
    /// The node the user is on, which the Design tab's commands act on.
    var smartArtNode: String? { get set }
    /// `edit` applied to the selected diagram as one undo step (one with the last under the same `coalesce` key).
    @discardableResult func editSelectedSmartArt(coalesce key: String?, _ edit: (SmartArtData) -> Void) -> Bool
}

typealias SmartArtAdd = DeckController.SmartArtAdd
typealias SmartArtMove = DeckController.SmartArtMove

/// What the SmartArt Design tab acts on: the Text pane's host, with the graphic's definitions changed whole.
protocol SmartArtDesignHost: SmartArtTextHost {
    /// The theme the Change Colors swatches are drawn in.
    var smartArtTheme: DeckTheme { get }
    var smartArtColors: SmartArtCatalog.Colors? { get }
    var smartArtStyle: SmartArtCatalog.Style? { get }
    var smartArtLayout: SmartArtCatalog.Layout? { get }
    @discardableResult func setSmartArtColors(_ colors: SmartArtCatalog.Colors) -> Bool
    @discardableResult func setSmartArtStyle(_ style: SmartArtCatalog.Style) -> Bool
    @discardableResult func setSmartArtLayout(_ layout: SmartArtCatalog.Layout) -> Bool
    @discardableResult func smartArtAddShape(_ place: SmartArtAdd) -> Bool
    @discardableResult func smartArtMove(_ move: SmartArtMove) -> Bool
    func smartArtCanMove(_ move: SmartArtMove) -> Bool
}

extension DeckController: SmartArtDesignHost {
    var smartArtNotifier: ChangeNotifier { self }
    var smartArtOutline: [SmartArtLine]? { selectedSmartArt?.opaque?.diagram?.outline }
    var smartArtTheme: DeckTheme { theme }
    @discardableResult func editSelectedSmartArt(coalesce key: String?, _ edit: (SmartArtData) -> Void) -> Bool {
        guard let shape = selectedSmartArt else { return false }
        return editSmartArt(shape, coalesce: key, edit)
    }
}

/// The Design tab's outline commands, on any host: Add Shape, Promote, Demote, Move Up and Down act on the node the
/// user is on, or with none the last line at the top level (PowerPoint adds after the last shape when the whole
/// graphic is selected).
enum SmartArtDesign {
    static func line(_ host: SmartArtTextHost, _ lines: [SmartArtLine]) -> Int? {
        if let id = host.smartArtNode, let i = lines.firstIndex(where: { $0.id == id }) { return i }
        return lines.lastIndex { $0.depth == 0 }
    }

    /// Add Shape: a new empty node beside, above or below the current one, which becomes the current node.
    static func addShape(_ host: SmartArtTextHost, _ place: SmartArtAdd) -> Bool {
        var made: String? = nil
        let done = host.editSelectedSmartArt(coalesce: nil) { m in
            let lines = m.outline
            let i = line(host, lines)
            let id = m.addNode([""])
            made = id
            guard let i else { m.apply([SmartArtLine(id: id, depth: 0, text: [""])]); return }
            switch place {
            case .after: m.apply(SmartArtOutline.after(lines, i, id: id))
            case .before: m.apply(SmartArtOutline.before(lines, i, id: id))
            case .above: m.apply(SmartArtOutline.above(lines, i, id: id))
            case .below: m.apply(SmartArtOutline.below(lines, i, id: id))
            }
        }
        if done, let made { host.smartArtNode = made }
        return done
    }

    static func moved(_ lines: [SmartArtLine], _ i: Int, _ move: SmartArtMove) -> [SmartArtLine]? {
        switch move {
        case .promote: return SmartArtOutline.promote(lines, i)
        case .demote: return SmartArtOutline.demote(lines, i)
        case .up: return SmartArtOutline.move(lines, i, up: true)
        case .down: return SmartArtOutline.move(lines, i, up: false)
        }
    }

    /// Promote, Demote, Move Up and Move Down on the current node and the nodes under it.
    static func move(_ host: SmartArtTextHost, _ move: SmartArtMove) -> Bool {
        guard let lines = host.smartArtOutline, let i = line(host, lines), let to = moved(lines, i, move) else { return false }
        host.smartArtNode = lines[i].id
        return host.editSelectedSmartArt(coalesce: nil) { $0.apply(to) }
    }

    static func canMove(_ host: SmartArtTextHost, _ move: SmartArtMove) -> Bool {
        guard let lines = host.smartArtOutline, let i = line(host, lines) else { return false }
        return moved(lines, i, move) != nil
    }
}

final class SmartArtTextPane: StatefulWidget {
    let host: SmartArtTextHost
    let onClose: () -> Void
    /// The node to type into, with a tag that changes each time it is asked for ("id#tag"), so the same node asked for
    /// twice takes the focus twice.
    let focus: String?

    init(host: SmartArtTextHost, focus: String? = nil, onClose: @escaping () -> Void) {
        self.host = host
        self.focus = focus
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { SmartArtTextPaneState() }
}

final class SmartArtTextPaneState: State<StatefulWidget> {
    private var _w: SmartArtTextPane { widget as! SmartArtTextPane }
    private var host: SmartArtTextHost { _w.host }
    /// Each node's line text, by node id.
    private var _text: [String: TextEditingController] = [:]
    /// The line to type into next (a node id) and a count that remounts its box, so it takes the focus.
    private var _focus: String? = nil
    private var _focusGen = 0
    private var _listening: SmartArtTextHost? = nil
    /// The deck's current node as the pane last saw it: one the ribbon moves to (a shape just added) takes the focus.
    private var _seen: String? = nil


    override func initState() {
        super.initState()
        _listen()
        _sync()
        _take(_w.focus)
    }

    override func didUpdateWidget(_ oldWidget: StatefulWidget) {
        super.didUpdateWidget(oldWidget)
        if _listening !== host { _listen(); _sync() }
        if let old = oldWidget as? SmartArtTextPane, old.focus != _w.focus { _take(_w.focus) }
    }

    /// Types into the node the canvas asked for ("id#tag").
    private func _take(_ focus: String?) {
        guard let focus, let id = focus.split(separator: "#").first else { return }
        _focus = String(id)
        _focusGen += 1
        _seen = _focus
        host.smartArtNode = _focus
    }

    override func dispose() {
        _listening?.smartArtNotifier.removeListeners(owner: self)
        _listening = nil
        super.dispose()
    }

    private func _listen() {
        _listening?.smartArtNotifier.removeListeners(owner: self)
        host.smartArtNotifier.addListener({ [weak self] in self?._sync() }, owner: self)
        _listening = host
    }

    /// Each line's box says its node's text: after an undo, a layout change or another diagram selected. A box already
    /// saying it is left alone, so its cursor stays where the user is typing.
    private func _sync() {
        guard let outline = host.smartArtOutline else { return }
        if let n = host.smartArtNode, n != _seen {
            _seen = n
            _focus = n
            _focusGen += 1
        }
        for line in outline {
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

    private func _key(_ key: FluentTextBoxKey, _ shift: Bool, _ i: Int) -> Bool {
        guard let lines = host.smartArtOutline else { return false }
        guard i < lines.count,
              let act = SmartArtTextKeys.action(key, shift: shift, line: i, text: _text[lines[i].id]?.text ?? "", lines: lines)
        else { return false }
        if let edit = act.edit { host.editSelectedSmartArt(coalesce: nil, edit) }
        let now = host.smartArtOutline ?? lines
        if act.focus < now.count {
            _focus = now[act.focus].id
            _focusGen += 1
            _seen = _focus
            host.smartArtNode = _focus
        }
        _sync()
        setState {}
        return true
    }

    override func build(_ context: any BuildContext) -> Widget {
        AnimatedBuilder(animation: host.smartArtNotifier, builder: { [self] ctx, _ in _panel(ctx) })
    }

    private func _panel(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let ink = fluent.resources.textFillColorPrimary
        var rows: [Widget] = []
        if let outline = host.smartArtOutline {
            for (i, line) in outline.enumerated() {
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
                            onChanged: { [host] text in
                                // (A box set to its node's text, after an undo, is no edit.)
                                guard host.smartArtOutline?.first(where: { $0.id == id })?.text.joined(separator: " ") != text
                                else { return }
                                host.smartArtNode = id
                                host.editSelectedSmartArt(coalesce: "satext.\(id)") { $0.setText(id, [text]) }
                            },
                            autofocus: focused,
                            onKey: { [weak self] key, shift in self?._key(key, shift, i) ?? false }))),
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
