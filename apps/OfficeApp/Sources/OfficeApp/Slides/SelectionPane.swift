// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The Selection Pane (S-AR-1b): every shape of the current slide, front first,
// with an eye to show or hide it and buttons to move it in the stack. A row
// selects its shape (Shift or Ctrl adds), which is the only way to reach a
// hidden one. A double-click on a name (or F2 on a selected row's name) renames
// the shape, as PowerPoint's pane does; Show All and Hide All act on the slide.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

final class SelectionPane: StatefulWidget {
    let deck: DeckController
    let onClose: () -> Void
    let modifiers: () -> KeyModifiers

    init(deck: DeckController, modifiers: @escaping () -> KeyModifiers = { [] }, onClose: @escaping () -> Void) {
        self.deck = deck
        self.modifiers = modifiers
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { SelectionPaneState() }
}

final class SelectionPaneState: State<StatefulWidget> {
    private var _w: SelectionPane { widget as! SelectionPane }
    private var deck: DeckController { _w.deck }
    private var modifiers: () -> KeyModifiers { _w.modifiers }
    private var onClose: () -> Void { _w.onClose }
    /// The shape whose name is being typed, and the text box's text.
    private var _renaming: SlideShape? = nil
    private let _renameText = TextEditingController()
    /// Double-click on a name, detected by hand: registering onDoubleTap kills taps on the DRM embedder (CLAUDE.md).
    private var _lastDown: (shape: SlideShape, at: Date)? = nil

    /// Starts typing a new name for `shape`, its whole old name selected so typing replaces it.
    func startRename(_ shape: SlideShape) {
        let name = shape.name
        _renameText.value = TextEditingValue(text: name, selection: TextSelection(baseOffset: 0, extentOffset: name.count))
        setState { _renaming = shape }
    }

    private func _finishRename(_ shape: SlideShape, _ name: String) {
        guard _renaming === shape else { return }
        _renaming = nil
        deck.renameShape(shape, name)
        setState {}
    }

    // MARK: Drag to reorder

    static let rowHeight = 36.0
    /// The list as last built: each entry's shapes, front first (one shape, or a group's members), and for each row its
    /// entry and, for a group's member, its place in the group.
    private var _items: [[SlideShape]] = []
    private var _rowItems: [(item: Int, member: Int?)] = []
    /// A row pressed (and, once it moves past a few points, dragged): where it began and the row it is over.
    private var _drag: (from: Int, downY: Double, over: Int?, up: Bool)? = nil

    /// The slide's shapes as the pane's entries, front first: an ungrouped shape alone, a group's members together (at the
    /// place of its frontmost member).
    static func entries(_ shapes: [SlideShape]) -> [[SlideShape]] {
        var out: [[SlideShape]] = []
        var seen = Set<Int>()
        for shape in shapes.reversed() {
            guard let key = shape.group?.key else { out.append([shape]); continue }
            guard seen.insert(key).inserted else { continue }
            out.append(shapes.reversed().filter { $0.group?.key == key })
        }
        return out
    }

    private func _press(row: Int, _ e: PointerEvent) { _drag = (row, e.position.dy, nil, false) }

    private func _move(_ e: PointerEvent) {
        guard var d = _drag, !_rowItems.isEmpty else { return }
        let dy = e.position.dy - d.downY
        guard d.over != nil || abs(dy) > 6 else { return }
        let over = min(max(d.from + Int((dy / Self.rowHeight).rounded()), 0), _rowItems.count - 1)
        d.over = over; d.up = over < d.from || (over == d.from && dy < 0)
        _drag = d
        setState {}
    }

    private func _release() {
        guard let d = _drag else { return }
        _drag = nil
        if let over = d.over, over != d.from { drop(row: d.from, onto: over) }
        setState {}
    }

    /// Drops the entry of row `from` at row `to`: an ungrouped shape or a whole group moves among the slide's entries, a
    /// group's member among its group (dropped outside, it goes to the group's end on that side). Up the list puts it in
    /// front of the entry dropped on, down the list behind it. One undo step.
    func drop(row from: Int, onto to: Int) {
        guard from < _rowItems.count, to < _rowItems.count else { return }
        let src = _rowItems[from], dst = _rowItems[to]
        let up = to < from
        let shapes = deck.currentSlide.shapes
        let block: [SlideShape]
        let target: SlideShape
        if let m = src.member {
            let members = _items[src.item]
            let tm = dst.item == src.item ? (dst.member ?? 0) : (to < from ? 0 : members.count - 1)
            guard tm != m else { return }
            block = [members[m]]; target = members[tm]
        } else {
            guard dst.item != src.item else { return }
            block = _items[src.item]
            target = up ? _items[dst.item].first! : _items[dst.item].last!
        }
        let rest = shapes.filter { s in !block.contains { $0 === s } }
        guard let t = rest.firstIndex(where: { $0 === target }) else { return }
        // In front of (above in the list) is later in the stack.
        if src.member == nil, up {
            let top = _items[dst.item].compactMap { s in rest.firstIndex { $0 === s } }.max() ?? t
            deck.moveStackBlock(block, to: top + 1)
        } else if src.member == nil {
            let bottom = _items[dst.item].compactMap { s in rest.firstIndex { $0 === s } }.min() ?? t
            deck.moveStackBlock(block, to: bottom)
        } else {
            deck.moveStackBlock(block, to: up ? t + 1 : t)
        }
    }

    override func build(_ context: any BuildContext) -> Widget {
        // The pane follows the deck itself: a hide or a reorder renumbers its rows.
        AnimatedBuilder(animation: deck, builder: { [self] ctx, _ in _panel(ctx) })
    }

    private func _panel(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let ink = fluent.resources.textFillColorPrimary
        let accent = fluent.accentColor.defaultBrushFor(fluent.brightness)
        let shapes = deck.currentSlide.shapes
        // Front of the stack first, as PowerPoint lists it: a group is one entry, its name over its members (indented).
        let items = Self.entries(shapes)
        var rows: [Widget] = []
        var rowItems: [(item: Int, member: Int?)] = []
        func shapeRow(_ shape: SlideShape, _ i: Int, row: Int, indent: Double) -> Widget {
            let selected = deck.isSelected(shape)
            let hidden = shape.invisible
            let byGroup = shape.group?.hidden == true
            let label = shape.name.isEmpty ? "Shape \(i + 1)" : shape.name
            let color = hidden ? fluent.resources.textFillColorDisabled : ink
            return Padding(padding: EdgeInsets(left: indent, top: 0, right: 0, bottom: 0), child: ColoredBox(
                color: selected ? accent.withOpacity(0.14) : Color(0x00000000),
                child: Row(children: [
                    Padding(key: ValueKey("selpane.eye.\(i)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                        FlatButton(child: Text(hidden ? "○" : "●", style: fluent.typography.body?.copyWith(color: color)),
                                   tip: hidden ? "Show" : "Hide", enabled: !byGroup) { [deck] in deck.setHidden(shape, !hidden) }),
                    Expanded(child: _renaming === shape
                        ? Padding(key: ValueKey("selpane.rename.\(i)"), padding: EdgeInsets(left: 0, top: 2, right: 0, bottom: 2),
                                  child: SizedBox(width: nil, height: 28, child: FluentTextBox(
                                      controller: _renameText,
                                      onSubmitted: { [weak self] name in self?._finishRename(shape, name) },
                                      autofocus: true,
                                      onFocusChanged: { [weak self] f in
                                          if !f, let self { self._finishRename(shape, self._renameText.text) } })))
                        : KeyboardRow(label: label, activate: { [deck] in deck.selectShapes([shape]) }, child: Listener(
                        key: ValueKey("selpane.row.\(i)"),
                        onPointerDown: { [weak self, deck, modifiers] e in
                            self?._press(row: row, e)
                            let now = Date()
                            if let self, let last = self._lastDown, last.shape === shape, now.timeIntervalSince(last.at) < 0.4 {
                                self._lastDown = nil
                                deck.selectShapes([shape])
                                self.startRename(shape)
                                return
                            }
                            self?._lastDown = (shape, now)
                            let m = modifiers()
                            if deck.selectMultiple || m.contains(.shift) || m.contains(.control) || m.contains(.meta) { deck.toggleSelected(shape) }
                            else { deck.selectShapes([shape]) }
                        },
                        onPointerMove: { [weak self] e in self?._move(e) },
                        onPointerUp: { [weak self] _ in self?._release() },
                        behavior: .opaque,
                        child: Padding(padding: EdgeInsets(left: 4, top: 8, right: 4, bottom: 8),
                                       child: Text(label, style: fluent.typography.body?.copyWith(color: color),
                                                   overflow: .ellipsis, maxLines: 1))))),
                    Padding(key: ValueKey("selpane.front.\(i)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                        Chrome.icon(FluentSystemIcons.chevronUp, "Bring forward", fluent, enabled: i < shapes.count - 1) { [deck] in
                            deck.moveInStack(shape, by: 1) }),
                    Padding(key: ValueKey("selpane.back.\(i)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                        Chrome.icon(FluentSystemIcons.chevronDown, "Send backward", fluent, enabled: i > 0) { [deck] in
                            deck.moveInStack(shape, by: -1) }),
                ])))
        }
        for (k, members) in items.enumerated() {
            if members.count == 1, members[0].group == nil {
                rowItems.append((k, nil))
                rows.append(shapeRow(members[0], shapes.firstIndex { $0 === members[0] } ?? 0, row: rows.count, indent: 0))
                continue
            }
            let group = members[0].group!
            let hidden = members.allSatisfy { $0.invisible } || group.hidden
            let selected = members.allSatisfy { deck.isSelected($0) }
            let color = hidden ? fluent.resources.textFillColorDisabled : ink
            rowItems.append((k, nil))
            let headerRow = rows.count
            rows.append(ColoredBox(color: selected ? accent.withOpacity(0.14) : Color(0x00000000), child: Row(children: [
                Padding(key: ValueKey("selpane.groupEye.\(group.key)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                    FlatButton(child: Text(hidden ? "○" : "●", style: fluent.typography.body?.copyWith(color: color)),
                               tip: hidden ? "Show" : "Hide") { [deck] in deck.setGroupHidden(members, !hidden) }),
                Expanded(child: Listener(
                    key: ValueKey("selpane.group.\(group.key)"),
                    onPointerDown: { [weak self, deck] e in deck.selectShapes(members); self?._press(row: headerRow, e) },
                    onPointerMove: { [weak self] e in self?._move(e) },
                    onPointerUp: { [weak self] _ in self?._release() },
                    behavior: .opaque,
                    child: Padding(padding: EdgeInsets(left: 4, top: 8, right: 4, bottom: 8),
                                   child: Text("▾ " + (group.name.isEmpty ? "Group \(group.key)" : group.name),
                                               style: fluent.typography.body?.copyWith(color: color), overflow: .ellipsis, maxLines: 1)))),
            ])))
            for (m, shape) in members.enumerated() {
                rowItems.append((k, m))
                rows.append(shapeRow(shape, shapes.firstIndex { $0 === shape } ?? 0, row: rows.count, indent: 16))
            }
        }
        _rowItems = rowItems
        _items = items
        // Each row a fixed height, so a drag counts rows by distance; the drop row is marked.
        rows = rows.enumerated().map { r, w in
            let mark = _drag?.over == r
            return SizedBox(width: nil, height: Self.rowHeight, child: DecoratedBox(
                decoration: BoxDecoration(border: mark ? Border(top: _drag!.up ? BorderSide(color: accent, width: 2) : BorderSide.none,
                                                                bottom: _drag!.up ? BorderSide.none : BorderSide(color: accent, width: 2)) : nil),
                child: w))
        }
        if rows.isEmpty {
            rows.append(Padding(padding: EdgeInsets(left: 8, top: 8, right: 8, bottom: 8), child: Text(
                "This slide has no shapes.", style: fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary))))
        }
        let header = Row(children: [
            Expanded(child: Text("Selection Pane", style: fluent.typography.bodyStrong)),
            Padding(key: ValueKey("selpane.close"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                    child: IconButton(icon: Icon(FluentSystemIcons.close, size: 14, color: ink), onPressed: onClose)),
        ])
        // PowerPoint's pane opens with Show All and Hide All over the list.
        let allHidden = !shapes.isEmpty && shapes.allSatisfy(\.invisible)
        let noneHidden = shapes.allSatisfy { !$0.invisible }
        let bulk = Row(children: [
            Padding(key: ValueKey("selpane.showAll"), padding: EdgeInsets(left: 0, top: 0, right: 4, bottom: 0),
                    child: Button(onPressed: noneHidden ? nil : { [deck] in deck.setAllHidden(false) }, child: Text("Show All"))),
            Padding(key: ValueKey("selpane.hideAll"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                    child: Button(onPressed: allHidden || shapes.isEmpty ? nil : { [deck] in deck.setAllHidden(true) }, child: Text("Hide All"))),
        ])
        return SizedBox(width: 300, height: nil, child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border(left: BorderSide(color: fluent.resources.controlStrokeColorDefault, width: 1))),
            child: Padding(padding: EdgeInsets(left: 12, top: 12, right: 12, bottom: 12), child: Column(
                crossAxisAlignment: .stretch, children: [
                    header,
                    SizedBox(width: nil, height: 8, child: nil),
                    bulk,
                    SizedBox(width: nil, height: 8, child: nil),
                    Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: rows))),
                ]))))
    }
}
