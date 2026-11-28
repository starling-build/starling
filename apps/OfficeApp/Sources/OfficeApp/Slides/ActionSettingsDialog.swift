// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Insert → Action (S-TX-4 PR3): PowerPoint's Action Settings on the selected shapes. Two tabs, Mouse Click and
// Mouse Over, each: None / Hyperlink to / Run program / Play sound / Highlight click. Saved as PowerPoint saves
// them (a:hlinkClick and a:hlinkHover on the shape's p:cNvPr; lab/slides-actions).

import Foundation
import Flutter
import OfficeText
import FlutterSwiftBridge

/// One tab of the dialog, as plain choices.
struct ActionChoice: Equatable {
    enum Kind: Equatable { case none, hyperlink, program }
    var kind = Kind.none
    /// For .hyperlink: a jump ("action:…"), "slide:<key>", "url", "file", or "kept" (an action the dialog cannot edit).
    var target = SlideLinks.jump + "nextslide"
    var url = ""
    var file = ""
    var program = ""
    var tip: String? = nil
    var kept: String? = nil
    var playSound = false
    var soundPath = ""
    var sound: ActionSound? = nil
    var stopSound = false
    var highlight = false

    /// The choices a link and its extras show as.
    init(link: String?, tip: String?, extra: ActionExtra?) {
        self.tip = tip
        if let e = extra {
            sound = e.sound; playSound = e.sound != nil; soundPath = e.sound?.name ?? ""
            stopSound = e.stopSound; highlight = e.highlight
        }
        guard let link, !link.isEmpty, link != SlideLinks.noAction else { return }
        kind = .hyperlink
        if let outside = SlideLinks.split(link) {
            if outside.action == SlideLinks.program { kind = .program; program = outside.target; return }
            if outside.action == SlideLinks.file { target = "file"; file = Self.path(ofFileURL: outside.target); return }
        }
        if link.hasPrefix("slide:") || ActionChoice.jumps.contains(where: { $0.id == link }) { target = link; return }
        if !link.hasPrefix("action:") && SlideLinks.split(link) == nil { target = "url"; url = link; return }
        target = "kept"; kept = link
    }

    init() {}

    /// The jumps Action Settings lists above the slides.
    static let jumps: [HyperlinkPlace] = [
        HyperlinkPlace(id: SlideLinks.jump + "nextslide", title: "Next Slide", kind: "Jump"),
        HyperlinkPlace(id: SlideLinks.jump + "previousslide", title: "Previous Slide", kind: "Jump"),
        HyperlinkPlace(id: SlideLinks.jump + "firstslide", title: "First Slide", kind: "Jump"),
        HyperlinkPlace(id: SlideLinks.jump + "lastslide", title: "Last Slide", kind: "Jump"),
        HyperlinkPlace(id: SlideLinks.jump + "lastslideviewed", title: "Last Slide Viewed", kind: "Jump"),
        HyperlinkPlace(id: SlideLinks.jump + "endshow", title: "End Show", kind: "Jump"),
    ]

    /// "file:///home/a/b.txt" → "/home/a/b.txt" (PowerPoint does not percent-encode it); anything else as it is (PowerPoint may keep a relative "note.txt").
    static func path(ofFileURL s: String) -> String {
        guard s.lowercased().hasPrefix("file://") else { return s }
        return String(s.dropFirst(7))
    }

    /// A path as the link's outside target: an absolute path becomes a file URL, unescaped as PowerPoint writes it
    /// ("file:///C:\\Users\\…\\note.txt").
    static func fileTarget(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        return "file://" + path
    }

    /// The link this tab saves (nil for none), or a message when a field it needs is empty.
    func link() -> (link: String?, error: String?) {
        switch kind {
        case .none:
            return ((playSound && sound != nil) || stopSound || highlight ? SlideLinks.noAction : nil, nil)
        case .program:
            let p = program.trimmingWhitespace()
            return p.isEmpty ? (nil, "Type the program to run") : (SlideLinks.withTarget(SlideLinks.program, p), nil)
        case .hyperlink:
            switch target {
            case "url":
                let u = url.trimmingWhitespace()
                return u.isEmpty ? (nil, "Type the address to link to") : (u, nil)
            case "file":
                let f = file.trimmingWhitespace()
                return f.isEmpty ? (nil, "Type the file to open") : (SlideLinks.withTarget(SlideLinks.file, Self.fileTarget(f)), nil)
            case "kept": return (kept, nil)
            default: return (target, nil)
            }
        }
    }

    var extra: ActionExtra {
        ActionExtra(sound: playSound ? sound : nil, stopSound: stopSound, highlight: highlight)
    }
}

final class ActionSettingsDialog: StatefulWidget {
    let initial: ShapeActions
    /// The deck's slides as (key, "Slide N: title"), for Hyperlink to: Slide….
    let slides: [(key: String, title: String)]
    let onApply: (ShapeActions) -> Void
    let onCancel: () -> Void
    /// Reads a sound file the user names (tests stub it).
    let readFile: (String) -> Data?

    init(initial: ShapeActions, slides: [(key: String, title: String)], onApply: @escaping (ShapeActions) -> Void,
         onCancel: @escaping () -> Void, readFile: @escaping (String) -> Data? = { FileManager.default.contents(atPath: $0) }) {
        self.initial = initial
        self.slides = slides
        self.onApply = onApply
        self.onCancel = onCancel
        self.readFile = readFile
        super.init()
    }

    override func createState() -> State<StatefulWidget> { ActionSettingsDialogState() }

    /// The actions two tabs save; an error names the field still empty.
    static func actions(click: ActionChoice, hover: ActionChoice) -> (ShapeActions?, String?) {
        let c = click.link(), h = hover.link()
        if let e = c.error { return (nil, "Mouse Click: " + e) }
        if let e = h.error { return (nil, "Mouse Over: " + e) }
        return (ShapeActions(click: c.link, clickTip: c.link == nil ? nil : click.tip,
                             hover: h.link, hoverTip: h.link == nil ? nil : hover.tip,
                             extras: LinkExtras.make(click: c.link == nil ? ActionExtra() : click.extra,
                                                     hover: h.link == nil ? ActionExtra() : hover.extra)), nil)
    }
}

final class ActionSettingsDialogState: State<StatefulWidget> {
    private var _w: ActionSettingsDialog { widget as! ActionSettingsDialog }
    private var _tabs = [ActionChoice(), ActionChoice()]
    private var _tab = 0
    private var _status = ""
    private let _url = TextEditingController(), _file = TextEditingController()
    private let _program = TextEditingController(), _sound = TextEditingController()

    override func initState() {
        super.initState()
        let a = _w.initial
        _tabs = [ActionChoice(link: a.click, tip: a.clickTip, extra: a.extras?.click),
                 ActionChoice(link: a.hover, tip: a.hoverTip, extra: a.extras?.hover)]
        _load()
    }

    /// The fields show the open tab.
    private func _load() {
        let t = _tabs[_tab]
        _url.text = t.url; _file.text = t.file; _program.text = t.program; _sound.text = t.soundPath
    }

    /// The fields back into the open tab.
    private func _store() {
        _tabs[_tab].url = _url.text; _tabs[_tab].file = _file.text; _tabs[_tab].program = _program.text
        let path = _sound.text.trimmingWhitespace()
        if path != _tabs[_tab].soundPath {
            _tabs[_tab].soundPath = path
            _tabs[_tab].sound = nil
        }
    }

    private func _ok() {
        _store()
        for i in 0..<2 where _tabs[i].playSound && _tabs[i].sound == nil {
            let path = _tabs[i].soundPath
            guard !path.isEmpty, let data = _w.readFile(path), !data.isEmpty else {
                setState { _status = (i == 0 ? "Mouse Click" : "Mouse Over") + ": cannot read the sound file" }
                return
            }
            let name = path.split(separator: "/").last.map(String.init) ?? path
            _tabs[i].sound = ActionSound(name: name, data: data)
        }
        let (a, error) = ActionSettingsDialog.actions(click: _tabs[0], hover: _tabs[1])
        guard let a else { setState { _status = error ?? "" }; return }
        _w.onApply(a)
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let t = _tabs[_tab]
        let tag = _tab == 0 ? "click" : "over"
        func gap(_ h: Double) -> Widget { SizedBox(width: nil, height: h, child: nil) }
        func set(_ f: @escaping (inout ActionChoice) -> Void) {
            setState { [self] in _store(); f(&_tabs[_tab]); _status = "" }
        }
        func radio(_ id: String, _ label: String, _ k: ActionChoice.Kind) -> Widget {
            RadioButton<ActionChoice.Kind>(key: ValueKey("action-\(tag)-\(id)"), value: k, groupValue: t.kind,
                                           onChanged: { _ in set { $0.kind = k } }, content: Text(label))
        }
        func field(_ id: String, _ c: TextEditingController, enabled: Bool) -> Widget {
            Padding(padding: EdgeInsets(left: 28, top: 0, right: 0, bottom: 0),
                    child: SizedBox(width: nil, height: Chrome.fieldHeight, child: PKeyed("action-\(tag)-\(id)", FluentTextBox(
                        controller: c, onSubmitted: { [weak self] _ in self?._ok() }, enabled: enabled))))
        }
        func tabButton(_ i: Int, _ label: String) -> Widget {
            PKeyed("action-tab-\(i)", Button(onPressed: { [weak self] in
                guard let self, self._tab != i else { return }
                self.setState { self._store(); self._tab = i; self._load(); self._status = "" }
            }, child: Text((_tab == i ? "● " : "") + label, style: _tab == i ? fluent.typography.bodyStrong : fluent.typography.body)))
        }

        var page: [Widget] = [
            Row(children: [tabButton(0, "Mouse Click"), SizedBox(width: 8, height: nil, child: nil), tabButton(1, "Mouse Over")]),
            gap(10),
            Text(_tab == 0 ? "Action on click" : "Action on mouse over", style: fluent.typography.bodyStrong),
            gap(4),
            radio("none", "None", .none),
            radio("hyperlink", "Hyperlink to:", .hyperlink),
        ]
        // The targets: the jumps, the slides, then a URL and another file.
        var rows: [Widget] = []
        let on = t.kind == .hyperlink
        func row(_ id: String, _ title: String) {
            let picked = on && t.target == id
            rows.append(SizedBox(width: 205, height: nil, child: PKeyed("action-\(tag)-target-\(id)", Button(onPressed: { set { $0.kind = .hyperlink; $0.target = id } },
                child: Text((picked ? "● " : "") + title, style: fluent.typography.body, overflow: .ellipsis, maxLines: 1)))))
        }
        // Two columns: the jumps, a URL and another file stay in view; the slides (any number) follow and scroll.
        for j in ActionChoice.jumps { row(j.id, j.title) }
        row("url", "URL…")
        row("file", "Other File…")
        if t.kept != nil { row("kept", "Kept: " + (t.kept ?? "")) }
        for s in _w.slides { row("slide:" + s.key, s.title) }
        page.append(Padding(padding: EdgeInsets(left: 28, top: 0, right: 0, bottom: 0), child: SizedBox(width: nil, height: 190, child: SingleChildScrollView(
            child: Wrap(spacing: 8, runSpacing: 2, children: rows)))))
        if on && t.target == "url" { page.append(gap(4)); page.append(field("url", _url, enabled: true)) }
        if on && t.target == "file" { page.append(gap(4)); page.append(field("file", _file, enabled: true)) }
        page.append(gap(6))
        page.append(radio("program", "Run program:", .program))
        page.append(field("program", _program, enabled: t.kind == .program))
        page.append(gap(10))
        page.append(Checkbox(key: ValueKey("action-\(tag)-sound"), checked: t.playSound,
                             onChanged: { (v: Bool?) in set { $0.playSound = v ?? false } }, content: Text("Play sound:")))
        page.append(field("sound-file", _sound, enabled: t.playSound))
        page.append(Checkbox(key: ValueKey("action-\(tag)-stop"), checked: t.stopSound,
                             onChanged: { (v: Bool?) in set { $0.stopSound = v ?? false } }, content: Text("Stop previous sound")))
        page.append(Checkbox(key: ValueKey("action-\(tag)-highlight"), checked: t.highlight,
                             onChanged: { (v: Bool?) in set { $0.highlight = v ?? false } },
                             content: Text(_tab == 0 ? "Highlight click" : "Highlight when mouse over")))
        if !_status.isEmpty {
            page.append(gap(8))
            page.append(Text(_status, style: fluent.typography.body?.copyWith(color: fluent.resources.textFillColorSecondary)))
        }
        return DialogShell(title: "Action Settings", page: Column(crossAxisAlignment: .stretch, children: page),
                           okLabel: "OK", cancelLabel: "Cancel", width: 480,
                           onOK: { [weak self] in self?._ok() }, onCancel: { [weak self] in self?._w.onCancel() })
    }
}
