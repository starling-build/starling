// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Data → Edit Links: the workbooks this one links to, with Change Source and Break Link (see ExternalLinks.swift).

import Flutter
import FlutterSwiftBridge
import Foundation

final class EditLinksDialog: StatefulWidget {
    let controller: WorkbookController
    let onClose: () -> Void
    init(controller: WorkbookController, onClose: @escaping () -> Void) {
        self.controller = controller
        self.onClose = onClose
        super.init()
    }
    override func createState() -> State<StatefulWidget> { EditLinksDialogState() }
}

final class EditLinksDialogState: State<StatefulWidget> {
    private var _w: EditLinksDialog { widget as! EditLinksDialog }
    private(set) var chosen = 0
    /// Change Source is open: the new path is typed here.
    private(set) var changing = false
    let path = TextEditingController()
    /// Break Link asks first: it cannot be put back except by Undo.
    private(set) var confirmBreak = false

    func choose(_ i: Int) { chosen = i; changing = false; confirmBreak = false; setState {} }
    func startChange() {
        guard _w.controller.book.externals.indices.contains(chosen) else { return }
        path.text = _w.controller.book.externals[chosen].target
        changing = true; confirmBreak = false; setState {}
    }
    func applyChange() { _w.controller.changeLinkSource(chosen, to: path.text); changing = false; setState {} }
    func breakChosen() {
        guard confirmBreak else { confirmBreak = true; changing = false; setState {}; return }
        _w.controller.breakLink(chosen)
        confirmBreak = false
        if _w.controller.book.externals.isEmpty { _w.onClose(); return }
        chosen = min(chosen, _w.controller.book.externals.count - 1)
        setState {}
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let wc = _w.controller, links = wc.book.externals
        let caption = fluent.typography.caption
        func gap(_ h: Double) -> Widget { SizedBox(width: nil, height: h, child: nil) }
        func cell(_ s: String, _ w: Double) -> Widget { SizedBox(width: w, height: nil, child: Text(s, style: caption, overflow: .ellipsis, maxLines: 1)) }
        var rows: [Widget] = [Row(children: [cell("Source", 240), cell("Type", 90), cell("Update", 60), cell("Status", 160)])]
        for (i, l) in links.enumerated() {
            let n = wc.cellsReadingLink(i)
            let on = i == chosen, status = n == 0 ? "Not used in a cell" : "Values as saved"
            rows.append(KeyboardRow(label: l.shownName + ", Worksheet, " + status, activate: { [weak self] in self?.choose(i) }, child: GestureDetector(onTap: { [weak self] in self?.choose(i) }, behavior: .opaque, child: ColoredBox(
                color: on ? fluent.resources.subtleFillColorSecondary : Color(0x00000000),
                child: Chrome.touchSized(fluent, alignment: Alignment.centerLeft, Padding(padding: EdgeInsets(left: 0, top: 4, right: 0, bottom: 4), child: Row(children: [
                    cell(l.shownName.isEmpty ? "(unnamed)" : l.shownName, 240), cell("Worksheet", 90), cell("A", 60),
                    cell(status, 160),
                ])))))))
        }
        if links.indices.contains(chosen) {
            rows += [gap(8), Text("Location: " + links[chosen].target, style: caption)]
        }
        rows.append(gap(10))
        rows.append(Row(children: [
            Chrome.textToggle("Change Source...", changing, fluent) { [weak self] in self?.startChange() },
            Chrome.textToggle(confirmBreak ? "Break Link: click again to convert formulas to values" : "Break Link", confirmBreak, fluent) { [weak self] in self?.breakChosen() },
        ]))
        if changing {
            rows += [gap(6), Row(children: [
                SizedBox(width: 340, height: Chrome.touchFieldHeight, child: FluentTextBox(key: ValueKey("link-source"), controller: path, placeholderText: "Book2.xlsx")),
                Chrome.textToggle("Change", false, fluent) { [weak self] in self?.applyChange() },
            ])]
        }
        rows += [gap(6), Text("Values are read from the file as it was last saved; Excel updates them from the linked workbook.", style: caption)]
        return DialogShell(title: "Edit Links", page: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: rows),
                           okLabel: "Close", cancelLabel: "Close", width: 600, onOK: _w.onClose, onCancel: _w.onClose)
    }
}
