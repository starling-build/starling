// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-CH-2: the Font dialog. Font page: face, size, the style switches (bold,
// italic, underline, strike, double strike, super/subscript, small caps, all
// caps, hidden). Advanced page: letter spacing, scale, raise/lower, kerning.
// OK applies it all as one undoable step (`setCharFormat`).

import Flutter
import FlutterSwiftBridge
import OfficeText

private final class FKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class FontDialog: StatefulWidget {
    let initial: RichDocumentController.CharFormat
    /// The run's own style, for the Text Effects page: the effects it has now (as the file wrote them).
    let style: CharStyle
    /// The face the text draws with when it has none of its own (its style's, else the theme's body font): shown in
    /// Font as Word shows it, and not applied as a direct font unless it is changed.
    let inheritedFamily: String?
    /// OK: the format, and the text effects the Text Effects page changed (`w14:` element name, its new XML or nil to take it off).
    let onOK: (RichDocumentController.CharFormat, [String: String?]) -> Void
    let onCancel: () -> Void
    /// Slides: only what a deck saves (the face, size, style, underline kind, strikethrough, double strike, super and subscript,
    /// small and all caps, and the spacing between letters), under PowerPoint's own page name; no Text Effects page.
    let slides: Bool
    init(initial: RichDocumentController.CharFormat, style: CharStyle = CharStyle(), inheritedFamily: String? = nil, slides: Bool = false,
         onOK: @escaping (RichDocumentController.CharFormat, [String: String?]) -> Void, onCancel: @escaping () -> Void) {
        self.initial = initial; self.style = style; self.inheritedFamily = inheritedFamily; self.slides = slides; self.onOK = onOK; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { FontDialogState() }
}

final class FontDialogState: State<StatefulWidget> {
    private var _w: FontDialog { widget as! FontDialog }
    private(set) var v = RichDocumentController.CharFormat()
    private let _family = TextEditingController()
    private let _scale = TextEditingController()
    private let _eastAsia = TextEditingController()
    private let _complex = TextEditingController()
    /// The text effects changed on the Text Effects page so far, by element name; nil is "take it off".
    private(set) var effects: [String: String?] = [:]

    /// Emphasis marks by their `w:em` names, as the Font page offers them: a small mark over each character (or under it, for
    /// "underDot"), as East Asian text is emphasised where Western text takes italics.
    static let emphasisKinds: [(String?, String)] = [(nil, "None"), ("dot", "Dot above"), ("comma", "Comma above"),
                                                     ("circle", "Circle above"), ("underDot", "Dot below")]

    /// Word's underline styles, by their `w:u` names; nil is single.
    static let underlineKinds: [(String?, String)] = [(nil, "Single"), ("words", "Words only"), ("double", "Double"), ("thick", "Thick"),
                                                      ("dotted", "Dotted"), ("dash", "Dashed"), ("dotDash", "Dot dash"), ("wave", "Wave")]

    override func initState() {
        super.initState()
        v = _w.initial
        _family.text = v.family ?? _w.inheritedFamily ?? ""
        _eastAsia.text = v.eastAsiaFamily ?? ""
        _complex.text = v.complexFamily ?? ""
        _scale.text = String(Int(((v.scale ?? 1) * 100).rounded()))
    }

    /// What the Font box shows.
    var familyText: String { _family.text }

    /// The format the dialog would apply now: the typed face and scale folded in.
    var result: RichDocumentController.CharFormat {
        var f = v
        let face = _family.text.trimmingWhitespace()
        // (The inherited face left as shown stays inherited: OK does not pin it on as a direct font.)
        f.family = face.isEmpty || (v.family == nil && face == _w.inheritedFamily) ? nil : face
        let asian = _eastAsia.text.trimmingWhitespace()
        f.eastAsiaFamily = asian.isEmpty ? nil : asian
        let cs = _complex.text.trimmingWhitespace()
        f.complexFamily = cs.isEmpty ? nil : cs
        if let p = Double(_scale.text.trimmingWhitespace()), p >= 1, p <= 600 { f.scale = p / 100 }
        return f
    }

    /// The underline's style and colour, shown while Underline is on.
    private func underlinePage(_ toggle: (String, String, Bool, @escaping (inout RichDocumentController.CharFormat) -> Void) -> Widget,
                               _ row: (String, [Widget]) -> Widget, _ fluent: FluentThemeData) -> Widget {
        let kinds = Self.underlineKinds.map { k in
            toggle("ft-ul-\(k.0 ?? "single")", k.1, v.underlineKind == k.0) { $0.underlineKind = k.0 }
        }
        if _w.slides { return Column(crossAxisAlignment: .start, children: [row("Underline style", Array(kinds[..<4])), row("", Array(kinds[4...]))]) }
        var colors: [Widget] = [toggle("ft-ulc-auto", "Automatic", v.underlineColor == nil) { $0.underlineColor = nil }]
        for c in ColorBar.standard {
            let hex = String(printf: "%06X", UInt32(truncatingIfNeeded: c.value & 0xFFFFFF))
            colors.append(FKeyed("ft-ulc-\(hex)", FlatButton(child: Chrome.swatch(c, fluent), tip: "#\(hex)", checked: v.underlineColor == hex,
                                                             width: 22) { [weak self] in self?.setState { self?.v.underlineColor = hex } }))
        }
        return Column(crossAxisAlignment: .start, children: [
            row("Underline style", Array(kinds[..<4])), row("", Array(kinds[4...])), row("Underline colour", colors),
        ])
    }

    /// The run's style with the page's changes so far, so the page shows what OK would leave.
    private var effectStyle: CharStyle {
        var s = _w.style
        for (name, xml) in effects { s = TextEffects.setting(s, name, to: xml) }
        return s
    }

    /// The Text Effects page: fill, outline, shadow, reflection and glow, each as the menu offers it (the same presets, the same
    /// `w14:` elements); a choice here is one more change to the run, applied with the rest by OK.
    private func effectsPage(_ toggle: (String, String, Bool, @escaping (inout RichDocumentController.CharFormat) -> Void) -> Widget,
                             _ row: (String, [Widget]) -> Widget, _ fluent: FluentThemeData) -> Widget {
        typealias T = TextEffects
        let style = effectStyle
        func pick(_ id: String, _ label: String, _ on: Bool, _ name: String, _ xml: String?) -> Widget {
            FKeyed(id, Chrome.textToggle(label, on, fluent) { [weak self] in self?.setState { self?.effects[name] = .some(xml) } })
        }
        let fill = T.currentFill(style), fillXML = T.element(style, T.fillName) ?? ""
        let outline = T.currentOutline(style), glow = T.currentGlow(style)
        func attr(_ name: String, _ a: String) -> Int? { T.attribute(style, name, a).flatMap { Int($0) } }
        func colors(_ id: String, _ list: [(name: String, rgb: String)], _ isOn: @escaping (String) -> Bool, _ xml: @escaping (String) -> (String, String?)) -> [Widget] {
            list.map { c in
                let v = Int(c.rgb, radix: 16) ?? 0
                let (name, x) = xml(c.rgb)
                return FKeyed("\(id)-\(c.rgb)", FlatButton(child: Chrome.swatch(Color(argb: 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF), fluent), tip: c.name,
                                                             checked: isOn(c.rgb), width: 22) { [weak self] in self?.setState { self?.effects[name] = .some(x) } })
            }
        }
        var gradientRGB = "4472C4"
        for c in T.gradientColors where fillXML.containsSubstring("w14:val=\"\(c.rgb)\"") { gradientRGB = c.rgb }
        var gradientAngle = 5400000
        if case .gradient(let a) = fill { gradientAngle = a }
        var solidRGB = "000000"
        if case .solid(let c) = fill { solidRGB = c }
        let weight = outline?.points ?? 0.75
        let shadowOn = T.element(style, T.shadowName) != nil
        let reflectionOn = T.element(style, T.reflectionName) != nil
        let sizeEnd = attr(T.reflectionName, "w14:endPos") ?? 35000, dist = attr(T.reflectionName, "w14:dist") ?? 0
        let radius = glow?.points ?? 8, glowRGB = glow?.rgb ?? "4472C4"
        var page: [Widget] = [
            row("Text fill", [
                pick("fx-fill-auto", "Automatic", fill == .none, T.fillName, nil),
                pick("fx-fill-none", "No fill", fill == .hollow, T.fillName, T.noFill),
                pick("fx-fill-solid", "Solid", { if case .solid = fill { return true }; return false }(), T.fillName, T.solidFill(rgb: solidRGB)),
                pick("fx-fill-grad", "Gradient", { if case .gradient = fill { return true }; return false }(), T.fillName, T.gradientFill(rgb: gradientRGB, angle: gradientAngle)),
            ]),
        ]
        if case .solid = fill {
            page.append(row("Fill colour", colors("fx-fc", T.fillColors, { $0 == solidRGB }, { (T.fillName, T.solidFill(rgb: $0)) })))
        }
        if case .gradient = fill {
            page.append(row("Gradient colour", colors("fx-gc", T.gradientColors, { $0 == gradientRGB }, { (T.fillName, T.gradientFill(rgb: $0, angle: gradientAngle)) })))
            page.append(row("Direction", T.gradientDirections.prefix(3).map { d in
                pick("fx-gd-\(d.angle)", d.name, d.angle == gradientAngle, T.fillName, T.gradientFill(rgb: gradientRGB, angle: d.angle)) }))
            page.append(row("", T.gradientDirections.suffix(2).map { d in
                pick("fx-gd-\(d.angle)", d.name, d.angle == gradientAngle, T.fillName, T.gradientFill(rgb: gradientRGB, angle: d.angle)) }))
        }
        page.append(row("Text outline", [
            pick("fx-ol-none", "None", outline == nil, T.outlineName, nil),
            pick("fx-ol-solid", "Solid line", outline != nil, T.outlineName, T.outline(rgb: outline?.rgb ?? "000000", points: weight)),
        ]))
        if outline != nil {
            page.append(row("Outline colour", colors("fx-oc", T.outlineColors, { $0 == outline?.rgb }, { (T.outlineName, T.outline(rgb: $0, points: weight)) })))
            page.append(row("Outline weight", T.outlineWeights.prefix(4).map { w in
                pick("fx-ow-\(w)", "\(w == w.rounded() ? String(Int(w)) : NumberFormat.fixed(w, decimals: 2)) pt", abs(weight - w) < 0.001, T.outlineName, T.outline(rgb: outline?.rgb ?? "000000", points: w)) }))
            page.append(row("", T.outlineWeights.suffix(3).map { w in
                pick("fx-ow-\(w)", "\(w == w.rounded() ? String(Int(w)) : NumberFormat.fixed(w, decimals: 2)) pt", abs(weight - w) < 0.001, T.outlineName, T.outline(rgb: outline?.rgb ?? "000000", points: w)) }))
        }
        page.append(row("Shadow", [pick("fx-sh-none", "None", !shadowOn, T.shadowName, nil)] + T.shadowPlacements.prefix(3).map { p in
            pick("fx-sh-\(p.name)", p.name, shadowOn && attr(T.shadowName, "w14:dir") == p.dir && attr(T.shadowName, "w14:dist") == p.dist, T.shadowName, T.shadow(dir: p.dir, dist: p.dist)) }))
        for chunk in [Array(T.shadowPlacements[3 ..< 6]), Array(T.shadowPlacements[6 ..< 9])] {
            page.append(row("", chunk.map { p in
                pick("fx-sh-\(p.name)", p.name, shadowOn && attr(T.shadowName, "w14:dir") == p.dir && attr(T.shadowName, "w14:dist") == p.dist, T.shadowName, T.shadow(dir: p.dir, dist: p.dist)) }))
        }
        page.append(row("Reflection", [pick("fx-rf-none", "None", !reflectionOn, T.reflectionName, nil)] + T.reflectionSizes.map { z in
            pick("fx-rf-\(z.name)", z.name, reflectionOn && sizeEnd == z.endPos, T.reflectionName, T.reflection(startAlpha: z.startAlpha, endPos: z.endPos, dist: dist)) }))
        if reflectionOn {
            let z = T.reflectionSizes.first { $0.endPos == sizeEnd } ?? T.reflectionSizes[0]
            page.append(row("Reflection offset", T.reflectionOffsets.map { o in
                pick("fx-ro-\(o.name)", o.name, dist == o.dist, T.reflectionName, T.reflection(startAlpha: z.startAlpha, endPos: z.endPos, dist: o.dist)) }))
        }
        page.append(row("Glow", [pick("fx-gl-none", "None", glow == nil, T.glowName, nil)] + T.glowRadii.map { r in
            pick("fx-gl-\(r)", "\(r) pt", glow?.points == r, T.glowName, T.glow(rgb: glowRGB, points: r)) }))
        if glow != nil {
            page.append(row("Glow colour", colors("fx-gc2", T.glowColors, { $0 == glowRGB }, { (T.glowName, T.glow(rgb: $0, points: radius)) })))
        }
        return Column(crossAxisAlignment: .start, children: page)
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        func toggle(_ id: String, _ label: String, _ on: Bool, _ set: @escaping (inout RichDocumentController.CharFormat) -> Void) -> Widget {
            FKeyed(id, Chrome.textToggle(label, on, fluent) { [weak self] in self?.setState { if let s = self { set(&s.v) } } })
        }
        func row(_ label: String, _ items: [Widget]) -> Widget {
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 8), child: Row(crossAxisAlignment: .center, children:
                [SizedBox(width: 110, height: nil, child: Text(label))] + items))
        }
        func spin(_ id: String, _ label: String, _ pts: Double, _ lo: Double, _ hi: Double,
                  _ set: @escaping (Double) -> Void) -> Widget {
            row(label, [FKeyed(id, UnitSpinner(points: pts, unit: .pt, min: lo, max: hi, width: 90) { [weak self] n in
                self?.setState { set(n) } })])
        }
        let fontPage = Column(crossAxisAlignment: .start, children: [
            row("Font", [SizedBox(width: 200, height: Chrome.fieldHeight, child: FKeyed("ft-family", FluentTextBox(controller: _family)))]),
            _w.slides ? Chrome.gap(0) : row("Asian text font", [SizedBox(width: 200, height: Chrome.fieldHeight, child: FKeyed("ft-eastasia", FluentTextBox(controller: _eastAsia)))]),
            spin("ft-size", "Size (pt)", v.size ?? 11, 1, 1638) { [weak self] n in self?.v.size = n },
            // Word's Complex scripts box: the face and size of Arabic, Hebrew, Thai and Indic text (w:cs, w:szCs).
            _w.slides ? Chrome.gap(0) : row("Complex scripts", [SizedBox(width: 200, height: Chrome.fieldHeight, child: FKeyed("ft-complex", FluentTextBox(controller: _complex)))]),
            _w.slides ? Chrome.gap(0) : spin("ft-cs-size", "Complex size", v.complexSize ?? v.size ?? 11, 1, 1638) { [weak self] n in self?.v.complexSize = n },
            row("Style", [
                toggle("ft-bold", "Bold", v.bold) { $0.bold.toggle() },
                toggle("ft-italic", "Italic", v.italic) { $0.italic.toggle() },
                toggle("ft-underline", "Underline", v.underline) { $0.underline.toggle() },
            ]),
            v.underline ? underlinePage(toggle, row, fluent) : Chrome.gap(0),
            row("Effects", [
                toggle("ft-strike", "Strikethrough", v.strikethrough) { $0.strikethrough.toggle(); if $0.strikethrough { $0.doubleStrike = false } },
                toggle("ft-double", "Double strike", v.doubleStrike) { $0.doubleStrike.toggle(); if $0.doubleStrike { $0.strikethrough = false } },
            ]),
            row("", [
                toggle("ft-super", "Superscript", v.script == .superscript) { $0.script = $0.script == .superscript ? .normal : .superscript },
                toggle("ft-sub", "Subscript", v.script == .subscript) { $0.script = $0.script == .subscript ? .normal : .subscript },
            ]),
            _w.slides ? Chrome.gap(0) : row("Emphasis mark", Self.emphasisKinds.prefix(3).map { k in
                toggle("ft-em-\(k.0 ?? "none")", k.1, v.emphasis == k.0) { $0.emphasis = k.0 }
            }),
            _w.slides ? Chrome.gap(0) : row("", Self.emphasisKinds.suffix(2).map { k in
                toggle("ft-em-\(k.0 ?? "none")", k.1, v.emphasis == k.0) { $0.emphasis = k.0 }
            }),
            row("", [
                toggle("ft-smallcaps", "Small caps", v.smallCaps) { $0.smallCaps.toggle(); if $0.smallCaps { $0.caps = false } },
                toggle("ft-caps", "All caps", v.caps) { $0.caps.toggle(); if $0.caps { $0.smallCaps = false } },
            ] + (_w.slides ? [] : [toggle("ft-hidden", "Hidden", v.hidden) { $0.hidden.toggle() }])),
        ])
        let advancedPage = _w.slides ? Column(crossAxisAlignment: .start, children: [
            spin("ft-spacing", "Spacing (pt)", v.spacing ?? 0, -100, 100) { [weak self] n in self?.v.spacing = n == 0 ? nil : n },
        ]) : Column(crossAxisAlignment: .start, children: [
            spin("ft-spacing", "Spacing (pt)", v.spacing ?? 0, -100, 100) { [weak self] n in self?.v.spacing = n == 0 ? nil : n },
            row("Scale (%)", [SizedBox(width: 90, height: Chrome.fieldHeight, child: FKeyed("ft-scale", FluentTextBox(controller: _scale)))]),
            spin("ft-raised", "Position (pt)", v.raised ?? 0, -1584, 1584) { [weak self] n in self?.v.raised = n == 0 ? nil : n },
            row("Kerning", [
                toggle("ft-kern", "Kern from size", v.kerningFrom != nil) { $0.kerningFrom = $0.kerningFrom == nil ? ($0.size ?? 11) : nil },
            ]),
            v.kerningFrom == nil ? Chrome.gap(0) : spin("ft-kern-size", "Points and above", v.kerningFrom ?? 11, 1, 1638) { [weak self] n in self?.v.kerningFrom = n },
        ])
        let tabs = [DialogTab(title: "Font", page: fontPage), DialogTab(title: _w.slides ? "Character Spacing" : "Advanced", page: advancedPage)]
        return DialogShell(title: "Font", tabs: _w.slides ? tabs : tabs + [DialogTab(title: "Text Effects", page: effectsPage(toggle, row, fluent))],
                           width: 540,
                           onOK: { [weak self] in guard let self else { return }; self._w.onOK(self.result, self.effects) },
                           onCancel: { [weak self] in self?._w.onCancel() })
    }
}
