// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Picture Format > Compress Pictures: PowerPoint's dialog. Apply only to this picture, Delete cropped areas of pictures,
// and a resolution (High fidelity keeps the pixels). The work itself is PictureCompress; it is one undo step.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

final class CompressPicturesDialog: StatefulWidget {
    /// Whether a picture is selected (Apply only to this picture is offered, and on).
    let hasSelection: Bool
    let onApply: (_ ppi: Double?, _ deleteCropped: Bool, _ onlySelected: Bool) -> Void
    let onCancel: () -> Void

    init(hasSelection: Bool, onApply: @escaping (Double?, Bool, Bool) -> Void, onCancel: @escaping () -> Void) {
        self.hasSelection = hasSelection
        self.onApply = onApply
        self.onCancel = onCancel
        super.init()
    }

    override func createState() -> State<StatefulWidget> { CompressPicturesDialogState() }
}

final class CompressPicturesDialogState: State<StatefulWidget> {
    private var _w: CompressPicturesDialog { widget as! CompressPicturesDialog }
    private var _only = true
    private var _cut = true
    /// Index into PictureCompress.resolutions; PowerPoint starts on "Use default resolution".
    private var _choice = PictureCompress.resolutions.count - 1

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let caption = fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary)
        func gap(_ h: Double) -> Widget { SizedBox(width: nil, height: h, child: nil) }
        let only = _w.hasSelection && _only
        let radios = PictureCompress.resolutions.enumerated().map { i, r -> Widget in
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 4), child: RadioButton<Int>(
                key: ValueKey("compressdlg.res.\(i)"), value: i, groupValue: _choice,
                onChanged: { [weak self] _ in self?.setState { self?._choice = i } },
                content: Text(r.label)))
        }
        let page = Column(mainAxisSize: .min, crossAxisAlignment: .start, children: [
            Text("Compression options:", style: caption), gap(6),
            Checkbox(key: ValueKey("compressdlg.only"), checked: only,
                     onChanged: _w.hasSelection ? { [weak self] v in self?.setState { self?._only = v ?? false } } : nil,
                     content: Text("Apply only to this picture")),
            gap(4),
            Checkbox(key: ValueKey("compressdlg.cut"), checked: _cut,
                     onChanged: { [weak self] v in self?.setState { self?._cut = v ?? false } },
                     content: Text("Delete cropped areas of pictures")),
            gap(12),
            Text("Resolution:", style: caption), gap(6),
        ] + radios)
        return DialogShell(title: "Compress Pictures", page: page, okEnabled: true, width: 460,
                           onOK: { [weak self] in
                               guard let self else { return }
                               self._w.onApply(PictureCompress.resolutions[self._choice].ppi, self._cut, self._w.hasSelection && self._only)
                           },
                           onCancel: { [weak self] in self?._w.onCancel() })
    }
}
