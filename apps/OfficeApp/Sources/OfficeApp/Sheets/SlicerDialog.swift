// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-PV-1: Insert → Slicer asks which fields of the table or pivot at the active cell to make slicers for
// (insertSlicers). Slicer → Slicer Settings edits the selected slicer: its caption, whether the header shows,
// its columns of buttons and a button's height (setSlicer), as one undo step on OK.

import Flutter
import FlutterSwiftBridge
import Foundation

final class SlicerDialog: StatefulWidget {
    let controller: WorkbookController
    /// The slicer whose settings are shown; nil: Insert Slicers.
    let slicer: String?
    let onClose: () -> Void

    init(controller: WorkbookController, slicer: String?, onClose: @escaping () -> Void) {
        self.controller = controller
        self.slicer = slicer
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { SlicerDialogState() }
}

final class SlicerDialogState: State<StatefulWidget> {
    private var _w: SlicerDialog { widget as! SlicerDialog }

    private(set) var fields: [String] = []
    private(set) var picked: Set<String> = []
    private(set) var showCaption = true
    private(set) var message = ""
    private let _caption = TextEditingController()
    private let _columns = TextEditingController()
    private let _height = TextEditingController()

    override func initState() {
        super.initState()
        let c = _w.controller
        if let name = _w.slicer, let s = c.sheet.slicers.first(where: { $0.name == name }) {
            _caption.text = s.caption
            showCaption = s.showCaption
            _columns.text = "\(s.columnCount)"
            let h = (s.rowHeight * 100).rounded() / 100
            _height.text = h == h.rounded() ? "\(Int(h))" : "\(h)"
        } else {
            fields = c.slicerFields() ?? []
            if c.slicerHost() == nil { message = "Select a cell in a table or PivotTable, then insert a slicer." }
        }
    }

    func toggle(_ field: String, _ on: Bool) { setState { if on { picked.insert(field) } else { picked.remove(field) } } }
    func setShowCaption(_ on: Bool) { setState { showCaption = on } }

    func ok() {
        let c = _w.controller
        if let name = _w.slicer {
            guard let cols = Int(_columns.text.replacingAll(" ", with: "")), cols >= 1 else {
                message = "Number of columns must be a whole number from 1 to 20000."; setState {}; return
            }
            guard let h = Double(_height.text.replacingAll(" ", with: "").replacingAll("pt", with: "")), h > 0 else {
                message = "Button height must be a number of points."; setState {}; return
            }
            c.setSlicer(name, caption: _caption.text, showCaption: showCaption, columns: cols, buttonHeight: h)
            _w.onClose()
            return
        }
        let chosen = fields.filter { picked.contains($0) }
        guard !chosen.isEmpty else { _w.onClose(); return }
        if c.insertSlicers(chosen) { _w.onClose() } else { message = "These slicers could not be made here."; setState {} }
    }

    private func _gap(_ h: Double = 8) -> Widget { SizedBox(width: nil, height: h, child: nil) }
    private func _field(_ id: String, _ c: TextEditingController) -> Widget {
        SizedBox(width: nil, height: Chrome.fieldHeight, child: FluentTextBox(
            key: ValueKey(id), controller: c, placeholderText: "", onSubmitted: { [weak self] _ in self?.ok() }))
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        var rows: [Widget] = []
        let settings = _w.slicer != nil
        if settings {
            rows += [Text("Caption", style: fluent.typography.caption), _gap(4), _field("slicer-caption", _caption), _gap(6),
                     Checkbox(key: ValueKey("slicer-header"), checked: showCaption, onChanged: { [weak self] v in self?.setShowCaption(v ?? false) },
                              content: Text("Display header")), _gap(),
                     Text("Number of columns", style: fluent.typography.caption), _gap(4), _field("slicer-columns", _columns), _gap(6),
                     Text("Button height (pt)", style: fluent.typography.caption), _gap(4), _field("slicer-height", _height)]
        } else {
            for f in fields {
                rows += [Checkbox(key: ValueKey("slicer-field-" + f), checked: picked.contains(f), onChanged: { [weak self] v in self?.toggle(f, v ?? false) },
                                  content: Text(f)), _gap(4)]
            }
        }
        rows += [_gap(6), Text(message, style: fluent.typography.caption?.copyWith(color: Color(0xFFC42B1C)))]
        return DialogShell(
            title: settings ? "Slicer Settings" : "Insert Slicers",
            page: SingleChildScrollView(child: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: rows)),
            okLabel: "OK", cancelLabel: "Cancel", okEnabled: settings || !picked.isEmpty, width: 320,
            onOK: { [weak self] in self?.ok() }, onCancel: _w.onClose)
    }
}
