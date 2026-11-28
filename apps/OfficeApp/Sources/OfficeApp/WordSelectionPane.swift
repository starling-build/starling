// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Word's Selection Pane (W-ED-4): every floating object of the document, front first, as Word lists them (the objects in
// front of the text, then those behind it). A row selects its object (Shift or Ctrl adds it to the
// selection); a double-click on a name renames it (its `wp:docPr name`); the chevrons and a drag move it in its stack;
// the eye hides it (`wp:docPr hidden`), and Show All and Hide All act on every one.
// It looks like the Slides pane (Slides/SelectionPane.swift).

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

final class WordSelectionPane: StatefulWidget {
    let controller: RichDocumentController
    let onClose: () -> Void

    init(controller: RichDocumentController, onClose: @escaping () -> Void) {
        self.controller = controller
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { WordSelectionPaneState() }
}

final class WordSelectionPaneState: State<StatefulWidget> {
    private var _w: WordSelectionPane { widget as! WordSelectionPane }
    private var c: RichDocumentController { _w.controller }
    /// The object whose name is being typed.
    private var _renaming: DocumentObject? = nil
    private let _renameText = TextEditingController()
    /// Double-click on a name, detected by hand: registering onDoubleTap kills taps on the DRM embedder (CLAUDE.md).
    private var _lastDown: (row: DocumentObject, at: Date)? = nil

    static let rowHeight = 36.0
    /// The rows as last built, front first.
    private(set) var objects: [DocumentObject] = []
    /// A row pressed (and, once it moves past a few points, dragged): where it began and the row it is over.
    private var _drag: (from: Int, downY: Double, over: Int?, up: Bool)? = nil

    /// Starts typing a new name for `object`, its whole old name selected so typing replaces it.
    func startRename(_ object: DocumentObject) {
        let name = object.name
        _renameText.value = TextEditingValue(text: name, selection: TextSelection(baseOffset: 0, extentOffset: name.count))
        setState { _renaming = object }
    }

    private func _finishRename(_ object: DocumentObject, _ name: String) {
        guard _renaming == object else { return }
        _renaming = nil
        c.renameObject(at: object.index, inline: object.id, name)
        setState {}
    }

    /// Whether `object` is (part of) the selection.
    func isSelected(_ o: DocumentObject) -> Bool {
        c.pickedObjects.contains { $0.index == o.index && $0.id == o.id }
    }

    /// A click on `object`'s row: it alone is selected, or with Shift or Ctrl a floating shape is added to (or dropped
    /// from) the selection, as a Shift-click on the page does.
    func select(_ o: DocumentObject, adding: Bool) {
        if adding, let main = c.pickedObjects.first, !(main.index == o.index && main.id == o.id) {
            c.toggleObjectPick(at: o.index, inline: o.id); return
        }
        c.pickObjects([(index: o.index, id: o.id)])
    }

    private func _press(row: Int, _ e: PointerEvent) { _drag = (row, e.position.dy, nil, false) }

    private func _move(_ e: PointerEvent) {
        guard var d = _drag, !objects.isEmpty else { return }
        let dy = e.position.dy - d.downY
        guard d.over != nil || abs(dy) > 6 else { return }
        let over = min(max(d.from + Int((dy / Self.rowHeight).rounded()), 0), objects.count - 1)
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

    /// Drops row `from` on row `to`: up the list it goes in front of that object, down the list behind it. An object moves
    /// only within its own stack (in front of the text or behind it), as Word's pane moves it. One undo step.
    @discardableResult
    func drop(row from: Int, onto to: Int) -> Bool {
        guard from < objects.count, to < objects.count, from != to else { return false }
        let src = objects[from], dst = objects[to]
        guard src.behindText == dst.behindText else { return false }
        let layer = c.stackLayer(at: src.index, inline: src.id)
        guard let place = layer.firstIndex(where: { $0.index == dst.index && $0.id == dst.id }) else { return false }
        return c.restackPicture(at: src.index, inline: src.id, toPlace: place)
    }

    override func build(_ context: any BuildContext) -> Widget {
        // The pane follows the document: an edit, a rename or a reorder renumbers its rows.
        AnimatedBuilder(animation: c, builder: { [self] ctx, _ in _panel(ctx) })
    }

    private func _panel(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let ink = fluent.resources.textFillColorPrimary
        let accent = fluent.accentColor.defaultBrushFor(fluent.brightness)
        let list = c.floatingObjects
        objects = list
        var rows: [Widget] = []
        for (r, o) in list.enumerated() {
            let layer = c.stackLayer(at: o.index, inline: o.id)
            let place = layer.firstIndex { $0.index == o.index && $0.id == o.id } ?? 0
            let label = o.name.isEmpty ? "Object \(r + 1)" : o.name
            let mark = _drag?.over == r
            let shown = o.hidden ? fluent.resources.textFillColorDisabled : ink
            let row = ColoredBox(color: isSelected(o) ? accent.withOpacity(0.14) : Color(0x00000000), child: Row(children: [
                // The eye: a hidden object is neither shown nor printed (`wp:docPr hidden`), and its name greys.
                Padding(key: ValueKey("wselpane.eye.\(r)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                    FlatButton(child: Text(o.hidden ? "○" : "●", style: fluent.typography.body?.copyWith(color: shown)),
                               tip: o.hidden ? "Show" : "Hide") { [c] in _ = c.setObjectHidden(at: o.index, inline: o.id, !o.hidden) }),
                Expanded(child: _renaming == o
                    ? Padding(key: ValueKey("wselpane.rename.\(r)"), padding: EdgeInsets(left: 0, top: 2, right: 0, bottom: 2),
                              child: SizedBox(width: nil, height: 28, child: FluentTextBox(
                                  controller: _renameText,
                                  onSubmitted: { [weak self] name in self?._finishRename(o, name) },
                                  autofocus: true,
                                  onFocusChanged: { [weak self] f in
                                      if !f, let self { self._finishRename(o, self._renameText.text) } })))
                    : KeyboardRow(label: label, activate: { [weak self] in self?.select(o, adding: false) }, child: Listener(
                        key: ValueKey("wselpane.row.\(r)"),
                        onPointerDown: { [weak self] e in
                            guard let self else { return }
                            self._press(row: r, e)
                            let now = Date()
                            if let last = self._lastDown, last.row == o, now.timeIntervalSince(last.at) < 0.4 {
                                self._lastDown = nil
                                self.select(o, adding: false)
                                self.startRename(o)
                                return
                            }
                            self._lastDown = (o, now)
                            let m = self.c.heldModifiers
                            self.select(o, adding: m.contains(.shift) || m.contains(.control) || m.contains(.meta))
                        },
                        onPointerMove: { [weak self] e in self?._move(e) },
                        onPointerUp: { [weak self] _ in self?._release() },
                        behavior: .opaque,
                        child: Padding(padding: EdgeInsets(left: 4, top: 8, right: 4, bottom: 8),
                                       child: Text(label, style: fluent.typography.body?.copyWith(color: shown),
                                                   overflow: .ellipsis, maxLines: 1))))),
                Padding(key: ValueKey("wselpane.front.\(r)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                    Chrome.icon(FluentSystemIcons.chevronUp, "Bring forward", fluent, enabled: place < layer.count - 1) { [c] in
                        _ = c.arrangePicture(at: o.index, inline: o.id, .forward) }),
                Padding(key: ValueKey("wselpane.back.\(r)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child:
                    Chrome.icon(FluentSystemIcons.chevronDown, "Send backward", fluent, enabled: place > 0) { [c] in
                        _ = c.arrangePicture(at: o.index, inline: o.id, .backward) }),
            ]))
            // Each row a fixed height, so a drag counts rows by distance; the drop row is marked.
            rows.append(SizedBox(width: nil, height: Self.rowHeight, child: DecoratedBox(
                decoration: BoxDecoration(border: mark ? Border(top: _drag!.up ? BorderSide(color: accent, width: 2) : BorderSide.none,
                                                                bottom: _drag!.up ? BorderSide.none : BorderSide(color: accent, width: 2)) : nil),
                child: row)))
        }
        if rows.isEmpty {
            rows.append(Padding(padding: EdgeInsets(left: 8, top: 8, right: 8, bottom: 8), child: Text(
                "This document has no floating objects.", style: fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary))))
        }
        let header = Row(children: [
            Expanded(child: Text("Selection", style: fluent.typography.bodyStrong)),
            Padding(key: ValueKey("wselpane.close"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                    child: IconButton(icon: Icon(FluentSystemIcons.close, size: 14, color: ink), onPressed: _w.onClose)),
        ])
        // Show All and Hide All over the list, as Word's pane has them.
        let bulk = Row(children: [
            Padding(key: ValueKey("wselpane.showAll"), padding: EdgeInsets(left: 0, top: 0, right: 4, bottom: 0),
                    child: Button(onPressed: list.allSatisfy({ !$0.hidden }) ? nil : { [c] in _ = c.setAllObjectsHidden(false) },
                                  child: Text("Show All"))),
            Padding(key: ValueKey("wselpane.hideAll"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                    child: Button(onPressed: list.allSatisfy(\.hidden) ? nil : { [c] in _ = c.setAllObjectsHidden(true) },
                                  child: Text("Hide All"))),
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
