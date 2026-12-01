// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-CH-4: Enclose Characters. One or two selected characters set inside a circle, square, triangle or diamond (an
// `EQ \o\ac` field, as Word writes it). None gives the characters back. OK applies it as one undoable step.

import Flutter
import FlutterSwiftBridge
import OfficeText

private final class ECKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class EncloseCharactersDialog: StatefulWidget {
    let text: String
    let initial: EnclosureShape?
    let onOK: (EnclosureShape?) -> Void
    let onCancel: () -> Void
    init(text: String, initial: EnclosureShape?, onOK: @escaping (EnclosureShape?) -> Void, onCancel: @escaping () -> Void) {
        self.text = text; self.initial = initial; self.onOK = onOK; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { EncloseCharactersDialogState() }
}

final class EncloseCharactersDialogState: State<StatefulWidget> {
    private var _w: EncloseCharactersDialog { widget as! EncloseCharactersDialog }
    private(set) var shape: EnclosureShape? = nil

    override func initState() {
        super.initState()
        shape = _w.initial
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        func pick(_ id: String, _ label: String, _ value: EnclosureShape?) -> Widget {
            ECKeyed(id, Chrome.textToggle(label, shape == value, fluent) { [weak self] in self?.setState { self?.shape = value } })
        }
        func row(_ label: String, _ items: [Widget]) -> Widget {
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 8), child: Row(crossAxisAlignment: .center, children:
                [SizedBox(width: 110, height: nil, child: Text(label))] + items))
        }
        let page = Column(crossAxisAlignment: .start, children: [
            row("Text", [ECKeyed("enc-text", Text(_w.text))]),
            row("Enclosure", [pick("enc-none", "None", nil)] + EnclosureShape.allCases.prefix(1).map { pick("enc-\($0.rawValue)", "\($0.glyph) \($0.label)", $0) }),
            row("", EnclosureShape.allCases.dropFirst().map { pick("enc-\($0.rawValue)", "\($0.glyph) \($0.label)", $0) }),
        ])
        return DialogShell(title: "Enclose Characters", page: page, width: 440,
                           onOK: { [weak self] in if let s = self { s._w.onOK(s.shape) } },
                           onCancel: { [weak self] in self?._w.onCancel() })
    }
}
