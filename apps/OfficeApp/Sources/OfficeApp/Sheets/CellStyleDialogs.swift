// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Home > Cell Styles > New Cell Style…, Modify… and Merge Styles…: the workbook's own styles, on the shared dialog.

import Flutter
import FlutterSwiftBridge
import Foundation

/// New Cell Style (a name, and which parts of the active cell's formatting the style takes) and Modify (the same
/// boxes for a style that exists; the look comes from the active cell when that has been changed from the style's).
final class CellStyleDialog: StatefulWidget {
    let controller: WorkbookController
    /// The style being modified; nil makes a new one.
    let modifying: String?
    let onClose: () -> Void

    init(controller: WorkbookController, modifying: String?, onClose: @escaping () -> Void) {
        self.controller = controller
        self.modifying = modifying
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { CellStyleDialogState() }
}

final class CellStyleDialogState: State<StatefulWidget> {
    private var _w: CellStyleDialog { widget as! CellStyleDialog }
    let nameField = TextEditingController()
    private(set) var includes = StyleAspect.builtin
    /// Modify: take the look from the active cell.
    private(set) var fromCell = false
    private(set) var message = ""
    private var _seeded = false

    override func initState() {
        super.initState()
        if let name = _w.modifying, let def = _w.controller.book.cellStyleDef(named: name) {
            includes = def.includes
            fromCell = !def.matches(_w.controller.style(at: _w.controller.active))
        } else {
            includes = StyleAspect.builtin
        }
    }

    func toggle(_ a: StyleAspect, _ on: Bool) {
        if on { includes.insert(a) } else { includes.remove(a) }
        message = ""
        setState {}
    }

    func setFromCell(_ on: Bool) { fromCell = on; setState {} }

    func apply() {
        let c = _w.controller
        if let name = _w.modifying {
            c.modifyCellStyle(name, includes: includes, fromActiveCell: fromCell)
            _w.onClose()
            return
        }
        let name = nameField.text.trimmingWhitespace()
        if let p = c.cellStyleNameProblem(name) { message = p; setState {}; return }
        c.newCellStyle(named: name, includes: includes)
        _w.onClose()
    }

    /// What the active cell has in this aspect, in a few words.
    func summary(_ a: StyleAspect, of s: CellStyle) -> String {
        switch a {
        case .number: return s.numberFormat ?? "General"
        case .alignment:
            var parts = [s.hAlign == .general ? "General" : "\(s.hAlign)".capitalized]
            if s.wrap { parts.append("Wrap text") }
            if s.indent > 0 { parts.append("Indent \(s.indent)") }
            return parts.joined(separator: ", ")
        case .font:
            var parts = [s.fontName ?? OfficeFonts.defaultFamily, "\(Int(s.fontSize ?? 11))"]
            if s.bold { parts.append("Bold") }
            if s.italic { parts.append("Italic") }
            return parts.joined(separator: ", ")
        case .border:
            let b = s.borders
            return b.top || b.right || b.bottom || b.left ? "Lines" : "No borders"
        case .fill: return s.fill == nil ? "No shading" : "Shaded"
        case .protection: return s.locked ? "Locked" : "Unlocked"
        }
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let gap: (Double) -> Widget = { SizedBox(width: nil, height: $0, child: nil) }
        let source: CellStyle = {
            if let n = _w.modifying, let def = _w.controller.book.cellStyleDef(named: n), !fromCell { return def.look }
            return _w.controller.style(at: _w.controller.active)
        }()
        var rows: [Widget] = []
        if let name = _w.modifying {
            rows += [Text("Style name", style: fluent.typography.caption), Text(name, style: fluent.typography.bodyStrong), gap(10)]
        } else {
            rows += [Text("Style name", style: fluent.typography.caption),
                     SizedBox(width: nil, height: Chrome.fieldHeight, child: FluentTextBox(
                        key: ValueKey("cellstyle-name"), controller: nameField,
                        onSubmitted: { [weak self] _ in self?.apply() }, autofocus: true)),
                     gap(10)]
        }
        rows.append(Text("Style includes (by example)", style: fluent.typography.bodyStrong))
        rows.append(gap(4))
        for a in StyleAspect.allCases {
            rows.append(Checkbox(key: ValueKey("cellstyle-\(a.rawValue)"), checked: includes.contains(a),
                                 onChanged: { [weak self] v in self?.toggle(a, v ?? false) },
                                 content: Text("\(a.title): \(summary(a, of: source))")))
            rows.append(gap(2))
        }
        if _w.modifying != nil {
            rows.append(gap(6))
            rows.append(Checkbox(key: ValueKey("cellstyle-from-cell"), checked: fromCell,
                                 onChanged: { [weak self] v in self?.setFromCell(v ?? false) },
                                 content: Text("Take the look from the selected cell")))
        }
        rows.append(gap(4))
        rows.append(Text(message, style: fluent.typography.caption?.copyWith(color: Color(0xFFC42B1C))))
        return DialogShell(title: _w.modifying == nil ? "New Cell Style" : "Modify Cell Style",
                           page: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: rows),
                           okLabel: "OK", cancelLabel: "Cancel", width: 420,
                           onOK: { [weak self] in self?.apply() }, onCancel: _w.onClose)
    }
}

/// Merge Styles: bring the custom styles of another open workbook into this one.
final class MergeStylesDialog: StatefulWidget {
    let controller: WorkbookController
    let sources: [(name: String, defs: [CellStyleDef])]
    let onClose: () -> Void

    init(controller: WorkbookController, sources: [(name: String, defs: [CellStyleDef])], onClose: @escaping () -> Void) {
        self.controller = controller
        self.sources = sources
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { MergeStylesDialogState() }
}

final class MergeStylesDialogState: State<StatefulWidget> {
    private var _w: MergeStylesDialog { widget as! MergeStylesDialog }
    private(set) var picked: Int?

    func pick(_ i: Int) { picked = i; setState {} }

    func apply() {
        guard let i = picked, _w.sources.indices.contains(i) else { return }
        let n = _w.controller.mergeCellStyles(from: _w.sources[i].defs)
        _w.controller.onCommand?(.status(n == 0 ? "No new styles: this workbook has all of them already" : n == 1 ? "1 style merged" : "\(n) styles merged"))
        _w.onClose()
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        var rows: [Widget] = [Text("Merge styles from:", style: fluent.typography.body), SizedBox(width: nil, height: 6, child: nil)]
        if _w.sources.isEmpty {
            rows.append(Text("No other open workbook has styles of its own. Open the workbook to take them from first.", style: fluent.typography.caption))
        }
        for (i, s) in _w.sources.enumerated() {
            rows.append(SizedBox(key: ValueKey("merge-styles-\(i)"), width: nil, height: Chrome.tap(28), child: FlatButton(
                child: Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 0),
                               child: Text("\(s.name)  (\(s.defs.count) style\(s.defs.count == 1 ? "" : "s"))")),
                checked: picked == i, width: nil, height: Chrome.tap(28), alignLeft: true,
                action: { [weak self] in self?.pick(i) })))
        }
        return DialogShell(title: "Merge Styles", page: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: rows),
                           okLabel: "OK", cancelLabel: "Cancel", width: 420,
                           onOK: { [weak self] in self?.apply() }, onCancel: _w.onClose)
    }
}
