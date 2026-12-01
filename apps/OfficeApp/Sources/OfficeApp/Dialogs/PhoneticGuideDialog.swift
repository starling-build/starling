// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-CH-4: the Phonetic Guide. The selected text is the base; the guide (furigana, pinyin, zhuyin, hangul) goes over it,
// one guide for the whole base or, typed with a space between, one for each character. Size and offset are left blank for
// the defaults (half the base's size). OK applies it as one undoable step (`setPhoneticGuide`); Remove takes it off.

import Flutter
import FlutterSwiftBridge
import OfficeText

private final class PGKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class PhoneticGuideDialog: StatefulWidget {
    let base: String
    let initial: PhoneticGuide?
    let onOK: (PhoneticGuide) -> Void
    let onRemove: (() -> Void)?
    let onCancel: () -> Void
    init(base: String, initial: PhoneticGuide?, onOK: @escaping (PhoneticGuide) -> Void, onRemove: (() -> Void)?,
         onCancel: @escaping () -> Void) {
        self.base = base; self.initial = initial; self.onOK = onOK; self.onRemove = onRemove; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { PhoneticGuideDialogState() }
}

final class PhoneticGuideDialogState: State<StatefulWidget> {
    private var _w: PhoneticGuideDialog { widget as! PhoneticGuideDialog }
    private let _text = TextEditingController()
    private let _size = TextEditingController()
    private let _raise = TextEditingController()
    private(set) var align: String? = nil

    override func initState() {
        super.initState()
        if let g = _w.initial {
            _text.text = g.boxText
            align = g.align
            _size.text = g.size.map { Self.number($0) } ?? ""
            _raise.text = g.raise.map { Self.number($0) } ?? ""
        }
    }

    private static func number(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : NumberFormat.fixed(v, decimals: 1) }

    /// The guide the dialog would apply now; nil while the box is empty.
    var result: PhoneticGuide? {
        let texts = PhoneticGuide.texts(box: _text.text, base: _w.base)
        guard !texts.isEmpty else { return nil }
        let size = Double(_size.text.trimmingWhitespace()).flatMap { $0 >= 1 && $0 <= 200 ? $0 : nil }
        let raise = Double(_raise.text.trimmingWhitespace()).flatMap { $0 >= 0 && $0 <= 200 ? $0 : nil }
        return PhoneticGuide(texts: texts, align: align, size: size, raise: raise)
    }

    private func _ok() { if let g = result { _w.onOK(g) } }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        func row(_ label: String, _ items: [Widget]) -> Widget {
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 8), child: Row(crossAxisAlignment: .center, children:
                [SizedBox(width: 110, height: nil, child: Text(label))] + items))
        }
        func box(_ id: String, _ c: TextEditingController, _ width: Double, submit: Bool = false) -> Widget {
            SizedBox(width: width, height: Chrome.fieldHeight, child: PGKeyed(id, FluentTextBox(
                controller: c, onChanged: { [weak self] _ in self?.setState {} },
                onSubmitted: { [weak self] _ in if submit { self?._ok() } })))
        }
        let aligns = PhoneticGuide.alignments.map { a in
            PGKeyed("pg-align-\(a.name)", Chrome.textToggle(a.label, (align ?? "center") == a.name, fluent) { [weak self] in
                self?.setState { self?.align = a.name == "center" ? nil : a.name }
            })
        }
        let characters = _w.base.count
        let hint = characters > 1 ? "A space between guides sets one over each character (\(characters) in all)." : ""
        let page = Column(crossAxisAlignment: .start, children: [
            row("Base text", [PGKeyed("pg-base", Text(_w.base))]),
            row("Guide", [box("pg-text", _text, 220, submit: true)]),
            hint.isEmpty ? Chrome.gap(0) : Padding(padding: EdgeInsets(left: 110, top: 0, right: 0, bottom: 8), child: Text(hint)),
            row("Alignment", Array(aligns[..<3])),
            row("", Array(aligns[3...])),
            row("Size (pt)", [box("pg-size", _size, 70), Chrome.gap(8), Text("blank: half the base")]),
            row("Offset (pt)", [box("pg-raise", _raise, 70), Chrome.gap(8), Text("blank: default")]),
        ])
        let shell = DialogShell(title: "Phonetic Guide", page: page, okEnabled: result != nil, width: 440,
                                onOK: { [weak self] in self?._ok() }, onCancel: { [weak self] in self?._w.onCancel() })
        if let remove = _w.onRemove { shell.middle = ("Remove Guide", remove) }
        return shell
    }
}
