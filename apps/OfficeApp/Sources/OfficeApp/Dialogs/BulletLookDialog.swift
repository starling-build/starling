// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// S-TX-3: the size and colour of a bullet or number in a shape's text. Size is a share of the text's own (PowerPoint's
// 25% to 400%); colour is a hex value, or empty for the text's own. OK applies both as one undoable step.

import Flutter
import FlutterSwiftBridge
import OfficeText

private final class BLKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class BulletLookDialog: StatefulWidget {
    let initial: (scale: Double?, color: Color?)
    let onOK: (Double?, Color?) -> Void
    let onCancel: () -> Void
    init(initial: (scale: Double?, color: Color?), onOK: @escaping (Double?, Color?) -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial; self.onOK = onOK; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { BulletLookDialogState() }
}

final class BulletLookDialogState: State<StatefulWidget> {
    private var _w: BulletLookDialog { widget as! BulletLookDialog }
    private let _size = TextEditingController()
    private let _color = TextEditingController()

    override func initState() {
        super.initState()
        _size.text = String(Int(((_w.initial.scale ?? 1) * 100).rounded()))
        _color.text = _w.initial.color.map(ColorBar.hex) ?? ""
    }

    /// The typed size as a share of the text (1 = its own), or nil when it is not a whole percent from 25 to 400.
    var scale: Double? {
        guard let n = Int(_size.text.trimmingWhitespace()), n >= 25, n <= 400 else { return nil }
        return Double(n) / 100
    }

    /// The typed colour: `.some(nil)` for empty (the text's own), `.some(c)` for a hex colour, nil when it is neither.
    var color: Color?? {
        let t = _color.text.trimmingWhitespace()
        if t.isEmpty { return .some(nil) }
        return ColorBar.parse(t).map { .some($0) }
    }

    private func submit() {
        guard let k = scale, let c = color else { return }
        _w.onOK(k == 1 ? nil : k, c)
    }

    override func build(_ context: any BuildContext) -> Widget {
        DialogShell(title: "Bullet Size and Color", page:
            Column(crossAxisAlignment: .start, children: [
                Row(crossAxisAlignment: .center, children: [
                    SizedBox(width: 150, height: nil, child: Text("Size (% of text):")),
                    SizedBox(width: 90, height: Chrome.fieldHeight, child: BLKeyed("bullet-size", FluentTextBox(
                        controller: _size, onChanged: { [weak self] _ in self?.setState {} },
                        onSubmitted: { [weak self] _ in self?.submit() }))),
                ]),
                SizedBox(height: 8, child: nil),
                Row(crossAxisAlignment: .center, children: [
                    SizedBox(width: 150, height: nil, child: Text("Color (#RRGGBB, empty: text's):")),
                    SizedBox(width: 110, height: Chrome.fieldHeight, child: BLKeyed("bullet-color", FluentTextBox(
                        controller: _color, onChanged: { [weak self] _ in self?.setState {} },
                        onSubmitted: { [weak self] _ in self?.submit() }))),
                ]),
            ]),
            okEnabled: scale != nil && color != nil, width: 380,
            onOK: { [weak self] in self?.submit() },
            onCancel: { [weak self] in self?._w.onCancel() })
    }
}
