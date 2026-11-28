// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// PivotTable Analyze → Change Data Source: the range the PivotTable reads, shown as it is and changed in one step.

import Flutter
import FlutterSwiftBridge
import Foundation

final class PivotSourceDialog: StatefulWidget {
    let controller: WorkbookController
    let pivot: Int
    let onClose: () -> Void
    init(controller: WorkbookController, pivot: Int, onClose: @escaping () -> Void) {
        self.controller = controller
        self.pivot = pivot
        self.onClose = onClose
        super.init()
    }
    override func createState() -> State<StatefulWidget> { PivotSourceDialogState() }
}

final class PivotSourceDialogState: State<StatefulWidget> {
    private var _w: PivotSourceDialog { widget as! PivotSourceDialog }
    let range = TextEditingController()
    private(set) var message = ""

    override func initState() {
        super.initState()
        range.text = _w.controller.pivotSourceText(_w.pivot)
    }

    func apply() {
        if let p = _w.controller.changePivotSource(_w.pivot, to: range.text) { message = p.message; setState {}; return }
        _w.onClose()
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let rows: [Widget] = [
            Text("Choose the data that you want to analyze"), SizedBox(width: nil, height: 8, child: nil),
            Row(children: [
                SizedBox(width: 100, height: nil, child: Text("Table/Range:")),
                SizedBox(width: 260, height: Chrome.touchFieldHeight,
                         child: FluentTextBox(key: ValueKey("pivot-source"), controller: range, placeholderText: "")),
            ]),
            SizedBox(width: nil, height: 8, child: nil),
            Text(message, style: fluent.typography.caption?.copyWith(color: Color(0xFFC42B1C))),
        ]
        return DialogShell(title: "Change PivotTable Data Source", page: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: rows),
                           okLabel: "OK", cancelLabel: "Cancel", width: 440,
                           onOK: { [weak self] in self?.apply() }, onCancel: _w.onClose)
    }
}
