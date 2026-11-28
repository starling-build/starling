// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Design → Slide Size → Custom Slide Size: PowerPoint's dialog. A size from PowerPoint's list or a width and height
// in inches, the orientation, the number the first slide counts from, and what to do with the content already on the
// slides: Maximize or Ensure Fit.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

/// What the Slide Size dialog's OK gives back.
struct SlideSizeChoice: Equatable {
    var size: Size
    var scaling: DeckController.SlideScaling
    /// The `p:sldSz type` of the size picked from the list ("" for Widescreen and Custom).
    var kind: String
    /// Number slides from.
    var firstSlideNum: Int
}

final class SlideSizeDialog: StatefulWidget {
    let size: Size
    let kind: String?
    let firstSlideNum: Int
    let onApply: (SlideSizeChoice) -> Void
    let onCancel: () -> Void

    init(size: Size, kind: String? = nil, firstSlideNum: Int = 1,
         onApply: @escaping (SlideSizeChoice) -> Void, onCancel: @escaping () -> Void) {
        self.size = size
        self.kind = kind
        self.firstSlideNum = firstSlideNum
        self.onApply = onApply
        self.onCancel = onCancel
        super.init()
    }

    override func createState() -> State<StatefulWidget> { SlideSizeDialogState() }
}

final class SlideSizeDialogState: State<StatefulWidget> {
    /// PowerPoint's "Slides sized for" list, in its order: the name, the `p:sldSz type` PowerPoint writes for it,
    /// and its landscape size in EMU as PowerPoint writes it.
    static let presets: [(name: String, kind: String, cx: Int, cy: Int)] = [
        ("On-screen Show (4:3)", "screen4x3", 9144000, 6858000),
        ("Letter Paper (8.5x11 in)", "letter", 9144000, 6858000),
        ("Ledger Paper (11x17 in)", "ledger", 12179300, 9134475),
        ("A3 Paper (297x420 mm)", "A3", 12801600, 9601200),
        ("A4 Paper (210x297 mm)", "A4", 9906000, 6858000),
        ("B4 (ISO) Paper (250x353 mm)", "B4ISO", 10826750, 8120063),
        ("B5 (ISO) Paper (176x250 mm)", "B5ISO", 7169150, 5376863),
        ("35mm Slides", "35mm", 10287000, 6858000),
        ("Overhead", "overhead", 9144000, 6858000),
        ("Banner", "banner", 7315200, 914400),
        ("On-screen Show (16:9)", "screen16x9", 9144000, 5143500),
        ("On-screen Show (16:10)", "screen16x10", 9144000, 5715000),
        ("Widescreen", "", 12192000, 6858000),
    ]
    /// The list's last entry: whatever the boxes say.
    static let custom = -1
    static let range = 1.0 ... 56.0

    private var _w: SlideSizeDialog { widget as! SlideSizeDialog }
    private let _width = TextEditingController()
    private let _height = TextEditingController()
    private let _number = TextEditingController()
    private var _scaling = DeckController.SlideScaling.ensureFit
    private var _preset = SlideSizeDialogState.custom

    static func inches(_ v: Double) -> String {
        let r = (v * 1000).rounded() / 1000
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// A preset's size in points, landscape or portrait.
    static func size(_ i: Int, portrait: Bool) -> Size {
        let p = presets[i]
        let a = Double(p.cx) / Pptx.emu, b = Double(p.cy) / Pptx.emu
        return portrait ? Size(b, a) : Size(a, b)
    }

    /// The preset a size and kind show as: the one the file names when its size agrees (either way round), else the
    /// first of that size, else Custom.
    static func preset(for size: Size, kind: String?) -> Int {
        func fits(_ i: Int) -> Bool {
            let shown = (inches(size.width / 72), inches(size.height / 72))
            return [false, true].contains { p in
                let s = Self.size(i, portrait: p)
                return (inches(s.width / 72), inches(s.height / 72)) == shown
            }
        }
        if let kind, let i = presets.indices.first(where: { presets[$0].kind == kind && fits($0) }) { return i }
        if kind == "" { return presets.indices.last.flatMap { fits($0) ? $0 : nil } ?? custom }
        return presets.indices.first(where: fits) ?? custom
    }

    override func initState() {
        super.initState()
        _width.text = Self.inches(_w.size.width / 72)
        _height.text = Self.inches(_w.size.height / 72)
        _number.text = String(_w.firstSlideNum)
        _preset = Self.preset(for: _w.size, kind: _w.kind)
    }

    override func dispose() {
        _width.dispose()
        _height.dispose()
        _number.dispose()
        super.dispose()
    }

    private static func _number(_ c: TextEditingController) -> Double? { Double(String(c.text.filter { $0 != " " })) }

    /// The typed size in points, or nil when either box is not a number within PowerPoint's 1 to 56 inches. A preset's
    /// own size while the boxes still show it, so A4 saves as PowerPoint's 9906000 EMU.
    private func _typed() -> Size? {
        guard let w = Self._number(_width), let h = Self._number(_height), Self.range.contains(w), Self.range.contains(h) else { return nil }
        if _preset != Self.custom {
            let s = Self.size(_preset, portrait: h > w)
            if Self.inches(s.width / 72) == Self.inches(w), Self.inches(s.height / 72) == Self.inches(h) { return s }
        }
        return Size((w * 72).rounded(), (h * 72).rounded())   // whole points: 13.333 in is the 960 pt of Widescreen
    }

    /// Number slides from: PowerPoint takes 0 to 9999.
    private func _first() -> Int? {
        guard let n = Int(String(_number.text.filter { $0 != " " })), (0 ... 9999).contains(n) else { return nil }
        return n
    }

    private var _portrait: Bool { (Self._number(_height) ?? 0) > (Self._number(_width) ?? 0) }

    private func _pick(_ i: Int) {
        _preset = i
        if i != Self.custom {
            let s = Self.size(i, portrait: _portrait)
            _width.text = Self.inches(s.width / 72)
            _height.text = Self.inches(s.height / 72)
        }
        setState {}
    }

    /// Portrait or Landscape: the width and height change places.
    private func _orient(portrait: Bool) {
        guard portrait != _portrait else { return }
        let w = _width.text
        _width.text = _height.text
        _height.text = w
        setState {}
    }

    /// A typed box: the list shows the preset the boxes now match, or Custom.
    private func _typedChanged() {
        if let w = Self._number(_width), let h = Self._number(_height) {
            let kind = _preset == Self.custom ? nil : Self.presets[_preset].kind
            _preset = Self.preset(for: Size(w * 72, h * 72), kind: kind)
        } else {
            _preset = Self.custom
        }
        setState {}
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let caption = fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary)
        func gap(_ h: Double) -> Widget { SizedBox(width: nil, height: h, child: nil) }
        let list = ComboBox<Int>(
            key: ValueKey("size.kind"), value: _preset,
            items: Self.presets.enumerated().map { ComboBoxItem<Int>(value: $0.offset, child: Text($0.element.name)) }
                + [ComboBoxItem<Int>(value: Self.custom, child: Text("Custom"))],
            onChanged: { [weak self] v in if let v { self?._pick(v) } })
        func field(_ id: String, _ label: String, _ c: TextEditingController, unit: String = "in") -> Widget {
            Row(children: [
                SizedBox(width: 130, height: nil, child: Text(label, style: caption)),
                SizedBox(key: ValueKey(id), width: 90, height: Chrome.fieldHeight, child: FluentTextBox(controller: c, onChanged: { [weak self] _ in self?._typedChanged() })),
                SizedBox(width: 6, height: nil, child: Text(unit, style: caption)),
            ])
        }
        let sizeOK = _typed() != nil, ok = sizeOK && _first() != nil
        let portrait = _portrait
        let card = Column(mainAxisSize: .min, crossAxisAlignment: .start, children: [
            Text("Slide Size", style: fluent.typography.subtitle), gap(12),
            Text("Slides sized for", style: caption), gap(6),
            SizedBox(width: 260, height: nil, child: list), gap(10),
            field("size.width", "Width", _width), gap(6),
            field("size.height", "Height", _height), gap(6),
            field("size.first", "Number slides from", _number, unit: ""),
            sizeOK ? gap(0) : Padding(padding: EdgeInsets(left: 0, top: 6, right: 0, bottom: 0),
                                  child: Text("Width and height must be between 1 and 56 inches.", style: caption)),
            _first() != nil ? gap(0) : Padding(padding: EdgeInsets(left: 0, top: 6, right: 0, bottom: 0),
                                               child: Text("Number slides from must be between 0 and 9999.", style: caption)),
            gap(14),
            Text("Orientation", style: caption), gap(6),
            Row(children: [
                RadioButton<Bool>(key: ValueKey("size.portrait"), value: true, groupValue: portrait,
                    onChanged: { [weak self] _ in self?._orient(portrait: true) }, content: Text("Portrait")),
                SizedBox(width: 16, height: nil, child: nil),
                RadioButton<Bool>(key: ValueKey("size.landscape"), value: false, groupValue: portrait,
                    onChanged: { [weak self] _ in self?._orient(portrait: false) }, content: Text("Landscape")),
            ]),
            gap(14),
            Text("Scale the content on your slides", style: caption), gap(6),
            RadioButton<DeckController.SlideScaling>(key: ValueKey("size.maximize"), value: .maximize, groupValue: _scaling,
                onChanged: { [weak self] _ in self?.setState { self?._scaling = .maximize } },
                content: Text("Maximize (larger content; it may not fit)")), gap(4),
            RadioButton<DeckController.SlideScaling>(key: ValueKey("size.fit"), value: .ensureFit, groupValue: _scaling,
                onChanged: { [weak self] _ in self?.setState { self?._scaling = .ensureFit } },
                content: Text("Ensure Fit (smaller content that fits)")),
            gap(20),
            Row(mainAxisAlignment: .end, children: [
                FilledButton(key: ValueKey("size.ok"), onPressed: ok ? { [weak self] in
                    guard let self, let s = self._typed(), let first = self._first() else { return }
                    let kind = self._preset == Self.custom ? "" : Self.presets[self._preset].kind
                    self._w.onApply(SlideSizeChoice(size: s, scaling: self._scaling, kind: kind, firstSlideNum: first))
                } : nil, child: Text("OK")),
                SizedBox(width: 8, height: nil, child: nil),
                Button(key: ValueKey("size.cancel"), onPressed: { [weak self] in self?._w.onCancel() }, child: Text("Cancel")),
            ]),
        ])
        return Stack(children: [
            Positioned(left: 0, top: 0, right: 0, bottom: 0, child: Listener(
                behavior: .opaque,
                child: ColoredBox(color: Color(0x33000000), child: SizedBox(expand: ())))),
            Positioned(left: 0, top: 0, right: 0, bottom: 0, child: Center(child: SizedBox(width: 460, height: nil, child: DecoratedBox(
                decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                          border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1),
                                          borderRadius: BorderRadius.circular(8),
                                          boxShadow: [BoxShadow(color: Color(0x40000000), offset: Offset(0, 8), blurRadius: 24)]),
                child: Padding(padding: EdgeInsets(all: 24), child: KeyboardRegion(name: "dialog", modal: true, child: card)))))),
        ])
    }
}
