// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-CH-4: Fit Text. The selected text is set exactly the width typed, its letters spaced out (or squeezed) to fill it
// (`w:fitText`). Starts at the width the text has now; Remove takes the fitting off.

import Flutter
import FlutterSwiftBridge
import OfficeText

private final class FTKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class FitTextDialog: StatefulWidget {
    let initial: Double
    let fitted: Bool
    let onOK: (Double) -> Void
    let onRemove: () -> Void
    let onCancel: () -> Void
    init(initial: Double, fitted: Bool, onOK: @escaping (Double) -> Void, onRemove: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial; self.fitted = fitted; self.onOK = onOK; self.onRemove = onRemove; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { FitTextDialogState() }
}

final class FitTextDialogState: State<StatefulWidget> {
    private var _w: FitTextDialog { widget as! FitTextDialog }
    private let _text = TextEditingController()

    override func initState() {
        super.initState()
        _text.text = _w.initial == _w.initial.rounded() ? String(Int(_w.initial)) : NumberFormat.fixed(_w.initial, decimals: 1)
    }

    /// The typed width in points, or nil when it is not between 1 and 1584.
    var width: Double? { Double(_text.text.trimmingWhitespace()).flatMap { $0 >= 1 && $0 <= 1584 ? $0 : nil } }

    override func build(_ context: any BuildContext) -> Widget {
        let shell = DialogShell(title: "Fit Text", page:
            Row(crossAxisAlignment: .center, children: [
                SizedBox(width: 110, height: nil, child: Text("Width (pt):")),
                SizedBox(width: 90, height: Chrome.fieldHeight, child: FTKeyed("fit-width", FluentTextBox(
                    controller: _text, onChanged: { [weak self] _ in self?.setState {} },
                    onSubmitted: { [weak self] _ in if let w = self?.width { self?._w.onOK(w) } }))),
            ]),
            okEnabled: width != nil, width: 320,
            onOK: { [weak self] in if let w = self?.width { self?._w.onOK(w) } },
            onCancel: { [weak self] in self?._w.onCancel() })
        if _w.fitted { shell.middle = ("Remove Fit", { [weak self] in self?._w.onRemove() }) }
        return shell
    }
}
