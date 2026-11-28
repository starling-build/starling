// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-PA-7: Word's Drop Cap dialog: Position (None, Dropped, In margin), and the options Font, Lines to drop and
// Distance from text. OK applies it to the paragraph at the caret as one undo step (`WordDropCap.apply`).

import Flutter
import FlutterSwiftBridge
import OfficeText

private final class DCKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class DropCapDialog: StatefulWidget {
    let initial: WordDropCap.Options
    let onOK: (WordDropCap.Options) -> Void
    let onCancel: () -> Void
    init(initial: WordDropCap.Options, onOK: @escaping (WordDropCap.Options) -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial; self.onOK = onOK; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { DropCapDialogState() }
}

final class DropCapDialogState: State<StatefulWidget> {
    private var _w: DropCapDialog { widget as! DropCapDialog }
    private let _font = TextEditingController()
    private let _lines = TextEditingController()
    var position = WordDropCap.Position.drop
    var distance = 0.0

    override func initState() {
        super.initState()
        position = _w.initial.position
        distance = _w.initial.distance
        _font.text = _w.initial.font ?? ""
        _lines.text = String(_w.initial.lines)
    }

    /// The options as typed, or nil when the lines are not a whole number from 2 to 10.
    var options: WordDropCap.Options? {
        guard let n = Int(_lines.text.trimmingWhitespace()), n >= 2, n <= 10 else { return nil }
        let font = _font.text.trimmingWhitespace()
        return WordDropCap.Options(position: position, font: font.isEmpty ? nil : font, lines: n, distance: distance)
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        func pick(_ id: String, _ p: WordDropCap.Position, _ label: String) -> Widget {
            DCKeyed(id, Checkbox(checked: position == p, onChanged: { [weak self] _ in self?.setState { self?.position = p } },
                                 content: Text(label, style: fluent.typography.body)))
        }
        func row(_ label: String, _ field: Widget) -> Widget {
            Row(crossAxisAlignment: .center, children: [SizedBox(width: 140, height: nil, child: Text(label, style: fluent.typography.body)), field])
        }
        let off = position == .none
        return DialogShell(title: "Drop Cap", page:
            Column(mainAxisSize: .min, crossAxisAlignment: .start, children: [
                Text("Position", style: fluent.typography.bodyStrong),
                SizedBox(width: nil, height: 6),
                Row(children: [pick("dc-none", .none, "None"), SizedBox(width: 12, height: nil),
                               pick("dc-drop", .drop, "Dropped"), SizedBox(width: 12, height: nil),
                               pick("dc-margin", .margin, "In margin")]),
                SizedBox(width: nil, height: 12),
                Text("Options", style: fluent.typography.bodyStrong),
                SizedBox(width: nil, height: 6),
                row("Font:", SizedBox(width: 180, height: Chrome.fieldHeight, child: DCKeyed("dc-font", FluentTextBox(
                    controller: _font, placeholderText: "The text's own", enabled: !off)))),
                SizedBox(width: nil, height: 6),
                row("Lines to drop:", SizedBox(width: 90, height: Chrome.fieldHeight, child: DCKeyed("dc-lines", FluentTextBox(
                    controller: _lines, onChanged: { [weak self] _ in self?.setState {} }, enabled: !off)))),
                SizedBox(width: nil, height: 6),
                row("Distance from text:", DCKeyed("dc-distance", UnitSpinner(points: distance, unit: .pt, min: 0, max: 72, width: 90) { [weak self] n in
                    self?.setState { self?.distance = n } })),
            ]),
            okEnabled: off || options != nil, width: 420,
            onOK: { [weak self] in
                guard let self else { return }
                if self.position == .none { self._w.onOK(.init(position: .none)) } else if let o = self.options { self._w.onOK(o) }
            },
            onCancel: { [weak self] in self?._w.onCancel() })
    }
}
