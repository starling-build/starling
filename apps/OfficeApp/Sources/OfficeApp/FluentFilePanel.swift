// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A Fluent-styled open/save panel, in-process, over Foundation's
// FileManager. The SDK's MacosFilePanel is the same idea in the other
// style; a native NSOpenPanel per host is a later host-injection closure.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

enum FilePanelMode {
    case open
    case save
    case folder
}

final class FluentFilePanel: StatefulWidget {
    let mode: FilePanelMode
    let initialDirectory: String
    let suggestedName: String
    let extensions: [String]
    /// A browser tab's Save As, where the browser picks the folder (a download): only a name, a format and a
    /// Download button, no folders. The name handed back is a bare file name.
    let namesOnly: Bool
    let onDone: (String?) -> Void

    init(mode: FilePanelMode, initialDirectory: String, suggestedName: String = "",
         extensions: [String], namesOnly: Bool = false, onDone: @escaping (String?) -> Void) {
        self.mode = mode
        self.initialDirectory = initialDirectory
        self.suggestedName = suggestedName
        self.extensions = extensions
        self.namesOnly = namesOnly
        self.onDone = onDone
        super.init()
    }

    override func createState() -> State<StatefulWidget> { FluentFilePanelState() }
}

private struct Entry {
    let name: String
    let path: String
    let isDirectory: Bool
}

final class FluentFilePanelState: State<StatefulWidget> {
    private var _dir = ""
    private var _entries: [Entry] = []
    private var _selected: String? = nil
    private let _name = TextEditingController()
    private var _lastClickAt = 0.0
    private var _lastClickPath = ""
    /// The format picked in a names-only panel (an extension of `extensions`).
    private var _format = ""
    /// The list's keyboard: the entry the keys are on (any entry, a folder too), and what has been typed to jump to a
    /// name (it starts over after a second). The keys come through an interceptor that answers only what the list
    /// uses, never a focus node of its own: a node would take every other key (Esc, the Ctrl chords) from the shell.
    /// Open and folder always have them; Save As has them once a row is clicked, until the name box is.
    private var _keyToken: Int? = nil
    private var _keysOnList = false
    private let _chords = KeyChordTracker()
    private var _cursor: Int? = nil
    private var _typed = ""
    private var _typedGeneration = 0
    private let _scroll = ScrollController()
    /// A row of the list, margin included. Fixed, so the keys can scroll an entry into view: 24 + 1 for a pointer, the
    /// framework's 44 + 1 where touch needs the room.
    private var _rowExtent: Double { (LastPointerKind.touchRowHeight ?? 24) + 1 }

    private var _w: FluentFilePanel { widget as! FluentFilePanel }

    override func initState() {
        super.initState()
        _name.text = _w.suggestedName
        // (The name is ready to be typed over, as in any save panel: the
        // field has the keys and the name without its extension is
        // selected. ⌘S on an untitled document used to open the panel
        // with nothing focused, and a typed name went nowhere.)
        let name = _w.suggestedName
        let stem = name.lastIndex(of: ".").map { name[..<$0].utf16.count } ?? name.utf16.count
        _name.selection = TextSelection(baseOffset: 0, extentOffset: stem > 0 ? stem : name.utf16.count)
        let ext = name.pathExtension.lowercased()
        _format = _w.extensions.contains(ext) ? ext : _w.extensions.first ?? ""
        if _w.namesOnly { return }
        _keysOnList = _w.mode != .save
        _keyToken = FocusManager.instance.addKeyInterceptor { [weak self] key in self?._key(key) ?? false }
        _load(_w.initialDirectory)
    }

    override func dispose() {
        _name.dispose()
        if let t = _keyToken { FocusManager.instance.removeKeyInterceptor(t) }
        _scroll.dispose()
        super.dispose()
    }

    /// Shows `dir` (the panel's own folder navigation, for a host or a test to start somewhere else).
    func show(folder dir: String) { _load(dir) }

    private func _load(_ dir: String) {
        let fm = FileManager.default
        #if os(WASI)
        return  // no directories to list in a tab
        #else
        var isDir: ObjCBool = false
        let dir = dir.portablePath
        guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { return }
        let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        var entries: [Entry] = []
        for name in names where !name.hasPrefix(".") {
            let path = dir.appendingPathComponent(name)
            var d: ObjCBool = false
            fm.fileExists(atPath: path, isDirectory: &d)
            let ext = name.pathExtension.lowercased()
            if !d.boolValue && _w.mode == .folder { continue }
            if !d.boolValue && !_w.extensions.isEmpty && !_w.extensions.contains(ext) { continue }
            entries.append(Entry(name: name, path: path, isDirectory: d.boolValue))
        }
        entries.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.lowercased() < b.name.lowercased()
        }
        _dir = dir
        _entries = entries
        _selected = nil
        _cursor = nil
        _typed = ""
        if _scroll.hasClients { _scroll.jumpTo(0) }
        setState {}
        #endif
    }

    private func _confirm() {
        switch _w.mode {
        case .folder:
            _w.onDone(_dir)
        case .open:
            if let s = _selected { _w.onDone(s) }
        case .save:
            var name = _name.text.trimmingWhitespace(newlines: false).portablePath
            // The box opens with the stem selected, so a name typed WITH
            // its extension lands in front of the one already there:
            // "report.docx.docx" was meant as "report.docx".
            let ext = name.pathExtension
            if !ext.isEmpty, name.deletingPathExtension.pathExtension.lowercased() == ext.lowercased() {
                name = name.deletingPathExtension
            }
            guard !name.isEmpty else { return }
            if _w.namesOnly {
                // A name, never a path; its extension, when it is one of the formats, wins over the picked one.
                name = name.lastPathComponent
                if !_w.extensions.contains(name.pathExtension.lowercased()) { name += ".\(_format)" }
                _w.onDone(name)
                return
            }
            // A whole path typed in the box is taken as one, not as a name
            // inside the listed folder; a folder typed there is gone to.
            var target = name.isAbsolutePath ? name : _dir.appendingPathComponent(name)
            #if !os(WASI)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: target, isDirectory: &isDir), isDir.boolValue {
                _name.text = _w.suggestedName
                _load(target)
                return
            }
            #endif
            if name.pathExtension.isEmpty, let ext = _w.extensions.first { target += ".\(ext)"; name += ".\(ext)" }
            _w.onDone(target)
        }
    }

    private func _activate(_ e: Entry, at index: Int? = nil) {
        _keysOnList = true
        if e.isDirectory {
            _load(e.path)
        } else {
            _cursor = index
            _selected = e.path
            if _w.mode == .save { _name.text = e.name }
            let now = Date().timeIntervalSince1970
            let double = now - _lastClickAt < 0.45 && _lastClickPath == e.path
            _lastClickAt = now
            _lastClickPath = e.path
            if double { _confirm() } else { setState {} }
        }
    }

    // MARK: Keyboard

    /// Puts the keys on entry `i`: a file is chosen as a click would (and fills the name in Save As), a folder is only
    /// marked, and the list scrolls to show it.
    private func _moveCursor(to i: Int) {
        guard !_entries.isEmpty else { return }
        let i = max(0, min(_entries.count - 1, i))
        let e = _entries[i]
        _cursor = i
        if e.isDirectory {
            _selected = nil
        } else {
            _selected = e.path
            if _w.mode == .save { _name.text = e.name }
        }
        setState {}
        _reveal(i)
    }

    /// Scrolls the list the least that shows entry `i` whole.
    private func _reveal(_ i: Int) {
        guard _scroll.hasClients else { return }
        let pos = _scroll.position
        let top = Double(i) * _rowExtent, bottom = top + _rowExtent
        var target = pos.pixels
        if top < target { target = top } else if bottom > target + pos.viewportDimension { target = bottom - pos.viewportDimension }
        target = max(0, min(pos.maxScrollExtent, target))
        if target != pos.pixels { _scroll.jumpTo(target) }
    }

    private func _goUp() {
        // "C:/Users" goes up to "C:/", and "C:/" is the top.
        var parent = _dir.deletingLastPathComponent
        if parent.hasSuffix(":") { parent += "/" }
        if !parent.isEmpty, parent != _dir { _load(parent) }
    }

    /// The first entry whose name starts with what has been typed.
    private func _jump(toNameStartingWith prefix: String) {
        let p = prefix.lowercased()
        if let i = _entries.firstIndex(where: { $0.name.lowercased().hasPrefix(p) }) { _moveCursor(to: i) }
    }

    private func _key(_ key: KeyData) -> Bool {
        if _chords.track(key) { return false }
        guard _keysOnList, mounted, key.type == .down || key.type == .repeat, !_entries.isEmpty || _chords.primary else { return false }
        let named = KeyChordTracker.named(key.logical)
        let here = _cursor ?? _entries.firstIndex { $0.path == _selected } ?? -1
        let page = max(1, Int(((_scroll.hasClients ? _scroll.position.viewportDimension : 0) / _rowExtent).rounded(.down)) - 1)
        // ⌘↑ goes up a folder and ⌘↓ into the one the keys are on, as in Finder.
        if _chords.primary {
            if named == .up { _goUp(); return true }
            if named == .down, here >= 0, _entries[here].isDirectory { _load(_entries[here].path); return true }
            return false
        }
        if _chords.alt || _chords.control { return false }
        switch named {
        case .down: _moveCursor(to: here + 1)
        case .up: _moveCursor(to: here < 0 ? 0 : here - 1)
        case .pageDown: _moveCursor(to: here + page)
        case .pageUp: _moveCursor(to: here - page)
        case .home: _moveCursor(to: 0)
        case .end: _moveCursor(to: _entries.count - 1)
        case .enter:
            guard here >= 0 else { return false }
            let e = _entries[here]
            if e.isDirectory { _load(e.path) } else { _selected = e.path; _confirm() }
        case .other:
            // A typed name: letters add up for a second, and the cursor goes to the first entry that starts with them.
            // (Not in Save As: what is typed there is the file's name.)
            guard _w.mode != .save, let ch = key.character, ch.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }),
                  !ch.isEmpty, !(ch == " " && _typed.isEmpty) else { return false }
            _typed += ch
            _typedGeneration += 1
            let generation = _typedGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                if let self, self._typedGeneration == generation { self._typed = "" }
            }
            _jump(toNameStartingWith: _typed)
        default: return false
        }
        return true
    }

    private static let formatNames = ["docx": "Word Document", "rtf": "Rich Text", "md": "Markdown",
                                      "txt": "Plain Text", "pptx": "PowerPoint", "xlsx": "Excel Workbook",
                                      "csv": "CSV", "tsv": "Tab-separated text"]

    /// The format buttons: a pick sets the extension of the name in the box too.
    private func _pickFormat(_ ext: String) {
        var name = _name.text
        if _w.extensions.contains(name.pathExtension.lowercased()) { name = name.deletingPathExtension }
        _name.text = name + "." + ext
        setState { _format = ext }
    }

    private func _namesOnly(_ fluent: FluentThemeData) -> Widget {
        var formats: [Widget] = [SizedBox(width: 140, height: nil, child: Text("Format:", style: fluent.typography.body))]
        for ext in _w.extensions {
            let label = Text("\(Self.formatNames[ext] ?? ext.uppercased()) (.\(ext))")
            formats.append(ext == _format
                           ? FilledButton(onPressed: {}, child: label)
                           : Button(onPressed: { [weak self] in self?._pickFormat(ext) }, child: label))
            formats.append(Chrome.gap(8))
        }
        return Column(crossAxisAlignment: .stretch, children: [
            Row(crossAxisAlignment: .center, children: [
                SizedBox(width: 140, height: nil, child: Text("File name:", style: fluent.typography.body)),
                Expanded(child: FluentTextBox(controller: _name, onSubmitted: { [weak self] _ in self?._confirm() },
                                              autofocus: true)),
            ]),
            Chrome.vgap(12),
            Row(crossAxisAlignment: .center, children: formats),
            Chrome.vgap(12),
            Text("Your browser saves the copy where it keeps downloads.", style: fluent.typography.caption),
            Chrome.vgap(12),
            Row(crossAxisAlignment: .center, children: [
                Expanded(child: SizedBox(width: 0, height: 0, child: nil)),
                Button(onPressed: { [weak self] in self?._w.onDone(nil) }, child: Text("Cancel")),
                Chrome.gap(8),
                FilledButton(onPressed: { [weak self] in self?._confirm() }, child: Text("Download")),
            ]),
        ])
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        if _w.namesOnly { return _namesOnly(fluent) }
        let places: [(String, String)] = [
            ("Home", homeDirectory()),
            ("Desktop", homeDirectory() + "/Desktop"),
            ("Documents", homeDirectory() + "/Documents"),
            ("Downloads", homeDirectory() + "/Downloads"),
        ]
        let sidebar = Column(crossAxisAlignment: .stretch, children: places.map { name, path in
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 2),
                    child: FlyoutListTile(onPressed: { [weak self] in self?._load(path) },
                                          icon: Icon(FluentSystemIcons.folderOpen, size: 16,
                                                     color: fluent.resources.textFillColorPrimary),
                                          text: Text(name, style: fluent.typography.body), selected: path == _dir))
        })

        let crumbs = Row(crossAxisAlignment: .center, children: [
            Chrome.icon(FluentSystemIcons.up, "Up", fluent) { [weak self] in self?._goUp() },
            Chrome.gap(6),
            Expanded(child: Text(_dir.displayPath, style: fluent.typography.caption)),
        ])

        let list = ListView(controller: _scroll, itemExtent: _rowExtent, itemCount: _entries.count) { [weak self] _, i in
            guard let self, i < self._entries.count else { return SizedBox(width: 0, height: 0, child: nil) }
            let e = self._entries[i]
            return FlyoutListTile(
                onPressed: { [weak self] in self?._activate(e, at: i) },
                icon: Icon(e.isDirectory ? FluentSystemIcons.folderOpen : FluentSystemIcons.document,
                           size: 16, color: fluent.resources.textFillColorPrimary),
                text: Text(e.name, style: fluent.typography.body),
                margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 1),
                selected: e.path == self._selected || i == self._cursor)
        }

        var bottom: [Widget] = []
        if _w.mode == .save {
            bottom.append(SizedBox(width: 140, height: nil, child: Text("File name:", style: fluent.typography.body)))
            bottom.append(Expanded(child: Listener(onPointerDown: { [weak self] _ in self?._keysOnList = false },
                                                   child: FluentTextBox(controller: _name, onSubmitted: { [weak self] _ in self?._confirm() }, autofocus: true))))
        } else {
            bottom.append(Expanded(child: Text(_w.mode == .folder ? "Choose this folder, or open a subfolder." : (_selected.map { $0.lastPathComponent } ?? ""),
                                               style: fluent.typography.body)))
        }
        bottom.append(Chrome.gap(12))
        bottom.append(Button(onPressed: { [weak self] in self?._w.onDone(nil) }, child: Text("Cancel")))
        bottom.append(Chrome.gap(8))
        let canConfirm = _w.mode != .open || _selected != nil
        bottom.append(FilledButton(onPressed: canConfirm ? { [weak self] in self?._confirm() } : nil,
                                   child: Text(_w.mode == .folder ? "Choose folder" : (_w.mode == .save ? "Save" : "Open"))))

        return Column(crossAxisAlignment: .stretch, children: [
            crumbs,
            Chrome.vgap(8),
            Expanded(child: Row(crossAxisAlignment: .stretch, children: [
                SizedBox(width: 160, height: nil, child: sidebar),
                Chrome.gap(12),
                Expanded(child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: fluent.resources.cardBackgroundFillColorDefault,
                        border: Border.all(color: fluent.resources.cardStrokeColorDefault, width: 1),
                        borderRadius: BorderRadius.all(Radius(circular: 4))),
                    child: Padding(padding: EdgeInsets(left: 4, top: 4, right: 4, bottom: 4),
                                   child: PanelScrollbar(controller: _scroll, contentExtent: Double(_entries.count) * _rowExtent, child: list)))),
            ])),
            Chrome.vgap(12),
            Row(crossAxisAlignment: .center, children: bottom),
        ])
    }
}

/// A scrollbar for a list of fixed-height rows: a thumb that shows how much of the list is in view, drags, and pages
/// when its track is clicked. (`FluentScrollbar` paints a thumb that cannot be moved.) The list's extent is given, not
/// measured, so the thumb is right in the first frame.
final class PanelScrollbar: StatefulWidget {
    let controller: ScrollController
    let contentExtent: Double
    let child: Widget

    init(controller: ScrollController, contentExtent: Double, child: Widget) {
        self.controller = controller
        self.contentExtent = contentExtent
        self.child = child
        super.init()
    }

    override func createState() -> State<StatefulWidget> { PanelScrollbarState() }
}

final class PanelScrollbarState: State<StatefulWidget> {
    private var _w: PanelScrollbar { widget as! PanelScrollbar }
    private var _attached: ScrollController?
    private var _hover = false
    private var _dragging = false
    static let width = 10.0

    override func initState() {
        super.initState()
        _attach()
    }

    override func didUpdateWidget(_ oldWidget: StatefulWidget) {
        super.didUpdateWidget(oldWidget)
        _attach()
    }

    override func dispose() {
        _attached?.removeListeners(owner: self)
        super.dispose()
    }

    private func _attach() {
        guard _attached !== _w.controller else { return }
        _attached?.removeListeners(owner: self)
        _attached = _w.controller
        _w.controller.addListener({ [weak self] in
            guard let self, self.mounted else { return }
            self.setState {}
        }, owner: self)
    }

    private var _offset: Double { _w.controller.hasClients ? _w.controller.position.pixels : 0 }

    /// The height the list is laid out at (reported a frame after layout; nil before).
    private var _view: Double? = nil

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let control = _w.controller
        let content = _w.contentExtent
        let view = _view ?? 0
        var thumbWidget: Widget = SizedBox(width: 0, height: 0, child: nil)
        var top = 0.0, thumb = 0.0, travel = 1.0
        let maxOffset = content - view
        if view > 0, content > view + 0.5 {
            thumb = max(28, view * view / content)
            travel = max(1, view - thumb)
            top = travel * min(1, max(0, _offset / maxOffset))
            let color = _hover || _dragging ? fluent.resources.controlStrongFillColorDefault
                                            : fluent.resources.textFillColorDisabled
            thumbWidget = Positioned(left: 2, top: top, right: 2, height: thumb, child: DecoratedBox(
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.all(Radius(circular: 3)))))
        }
        let scrollable = view > 0 && content > view + 0.5
        return Row(crossAxisAlignment: .stretch, children: [
            Expanded(child: SizeReporter(onSize: { [weak self] size in
                guard let self, self.mounted, self._view != size.height else { return }
                self.setState { self._view = size.height }
            }, child: _w.child)),
            SizedBox(width: Self.width, height: nil, child: MouseRegion(
                onEnter: { [weak self] _ in self?.setState { self?._hover = true } },
                onExit: { [weak self] _ in self?.setState { self?._hover = false } },
                child: GestureDetector(
                    // A click on the track beside the thumb pages toward it.
                    onTapDown: { d in
                        guard scrollable, control.hasClients else { return }
                        let y = d.localPosition.dy
                        if y < top { control.jumpTo(max(0, control.position.pixels - view)) }
                        else if y > top + thumb { control.jumpTo(min(maxOffset, control.position.pixels + view)) }
                    },
                    onVerticalDragStart: { [weak self] _ in self?.setState { self?._dragging = true } },
                    onVerticalDragUpdate: { d in
                        guard scrollable, control.hasClients else { return }
                        control.jumpTo(max(0, min(maxOffset, control.position.pixels + d.delta.dy * maxOffset / travel)))
                    },
                    onVerticalDragEnd: { [weak self] _ in self?.setState { self?._dragging = false } },
                    behavior: .opaque,
                    child: Stack(children: [thumbWidget])))),
        ])
    }
}
