// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Flutter
import FlutterSwiftBridge
import OfficeText

/// R-WEB-8: a picture of a published post, tapped, fills the screen and can be pinched and dragged. A diagram fitted to a
/// phone's column has text a few points high; this is how a reader gets at it.
final class SitePictureViewer: StatefulWidget {
    let image: ImageAttachment
    let theme: RichTextTheme
    let onClose: () -> Void
    init(key: (any Key)? = nil, image: ImageAttachment, theme: RichTextTheme, onClose: @escaping () -> Void) {
        self.image = image; self.theme = theme; self.onClose = onClose
        super.init(key: key)
    }
    override func createState() -> State<StatefulWidget> { SitePictureViewerState() }
}

/// The picture's place in the viewer: `scale` times the size that fits the screen, its centre moved by `offset`. Pure,
/// so it can be tested.
struct SitePictureView {
    static let maxScale = 8.0
    var scale = 1.0
    var offset = Offset(0, 0)

    /// The picture's box on a screen of `screen`, for a picture of `pixels` size.
    func rect(pixels: Size, screen: Size) -> Rect {
        let fit = min(screen.width / max(1, pixels.width), screen.height / max(1, pixels.height))
        let w = pixels.width * fit * scale, h = pixels.height * fit * scale
        return Rect.fromLTWH((screen.width - w) / 2 + offset.dx, (screen.height - h) / 2 + offset.dy, w, h)
    }

    /// The view after a pinch of factor `factor` (from `base`) about `focal`, with the fingers moved by `drag`: the point of
    /// the picture under the fingers stays under them. The picture is never let off the screen entirely, and never smaller
    /// than the fit.
    func pinched(from base: SitePictureView, factor: Double, focal: Offset, drag: Offset, pixels: Size, screen: Size) -> SitePictureView {
        let s = min(Self.maxScale, max(1, base.scale * factor))
        let centre = Offset(screen.width / 2, screen.height / 2)
        // The picture's centre sits at `centre + base.offset`; scaling about `focal` keeps the point under it fixed.
        let k = s / base.scale
        var o = Offset(focal.dx - centre.dx - (focal.dx - centre.dx - base.offset.dx) * k + drag.dx,
                       focal.dy - centre.dy - (focal.dy - centre.dy - base.offset.dy) * k + drag.dy)
        if s <= 1.0001 { o = Offset(0, 0) }
        var v = SitePictureView(scale: s, offset: o)
        v.offset = v.clamped(pixels: pixels, screen: screen)
        return v
    }

    /// The offset that keeps the picture on the screen: along an axis it overflows, covering it; along one it does not,
    /// centred.
    func clamped(pixels: Size, screen: Size) -> Offset {
        let r = rect(pixels: pixels, screen: screen)
        let overW = max(0, (r.width - screen.width) / 2), overH = max(0, (r.height - screen.height) / 2)
        return Offset(min(overW, max(-overW, offset.dx)), min(overH, max(-overH, offset.dy)))
    }
}

final class SitePictureViewerState: State<StatefulWidget> {
    private var _layout: RichLayout!
    private var _document = RichDocument()
    private var _content = Size(1, 1)
    private var _view = SitePictureView()
    private var _base = SitePictureView()
    private var _startFocal = Offset(0, 0)
    private var _screen = Size(0, 0)

    /// The picture's laid-out size, the box the viewer fits to the screen.
    var contentSize: Size { _content }

    private var picture: SitePictureViewer { widget as! SitePictureViewer }

    override func initState() {
        super.initState()
        // The picture, a drawing or a chart, as a paragraph of its own laid out at its own size: the layout draws all of them
        // (bytes it fetches itself, vector shapes, charts) as the page does, and the viewer only magnifies that.
        var image = picture.image
        image.float = nil
        var paragraph = RichParagraph(text: "")
        paragraph.image = image
        _document.paragraphs = [paragraph]
        let theme = picture.theme
        let layout = RichLayout(theme: theme, paragraphCount: 1)
        layout.width = max(40, image.width * theme.pixelsPerPoint)
        layout.ensureLaidOut(_document)
        layout.onNeedsRepaint = { [weak self] in DispatchQueue.main.async { self?.setState {} } }
        _layout = layout
        _content = Size(layout.width, max(1, layout.totalHeight))
    }

    override func build(_ context: any BuildContext) -> Widget {
        let close = picture.onClose
        return ColoredBox(color: Color(0xF2101318), child: Stack(children: [
            Positioned(left: 0, top: 0, right: 0, bottom: 0, child: GestureDetector(
                onTap: { [weak self] in if (self?._view.scale ?? 1) <= 1.0001 { close() } },
                onScaleStart: { [weak self] d in
                    guard let self else { return }
                    self._base = self._view; self._startFocal = d.localFocalPoint
                },
                onScaleUpdate: { [weak self] d in
                    guard let self else { return }
                    let drag = Offset(d.localFocalPoint.dx - self._startFocal.dx, d.localFocalPoint.dy - self._startFocal.dy)
                    self.setState { self._view = self._base.pinched(from: self._base, factor: d.scale, focal: self._startFocal, drag: drag, pixels: self._content, screen: self._screen) }
                },
                behavior: .opaque,
                child: CustomPaint(painter: SitePicturePainter(layout: _layout, document: _document, content: _content, view: _view,
                                                               onSize: { [weak self] size in self?._screen = size }),
                                   child: SizedBox(expand: ())))),
            Positioned(left: nil, top: 12, right: 12, bottom: nil, child: Semantics(label: "Close picture", button: true, child: Button(onPressed: close, child: Text("Close")))),
        ]))
    }
}

private final class SitePicturePainter: CustomPainter {
    let layout: RichLayout
    let document: RichDocument
    let content: Size
    let view: SitePictureView
    let onSize: (Size) -> Void
    init(layout: RichLayout, document: RichDocument, content: Size, view: SitePictureView, onSize: @escaping (Size) -> Void) {
        self.layout = layout; self.document = document; self.content = content; self.view = view; self.onSize = onSize
        super.init()
    }
    override func paint(_ canvas: any Canvas, _ size: Size) {
        onSize(size)
        let r = view.rect(pixels: content, screen: size)
        let k = r.width / max(1, content.width)
        canvas.save()
        canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height))
        canvas.translate(r.left, r.top)
        canvas.scale(k, k)
        let paper = Paint()
        paper.color = Color(0xFFFFFFFF)
        paper.style = .fill
        canvas.drawRect(Rect.fromLTWH(0, 0, content.width, content.height), paper)
        layout.paint(canvas, visible: Rect.fromLTWH(0, 0, content.width, content.height), document: document, selection: nil, caret: nil)
        canvas.restore()
    }
    override func shouldRepaint(_ oldDelegate: CustomPainter) -> Bool { true }
}
