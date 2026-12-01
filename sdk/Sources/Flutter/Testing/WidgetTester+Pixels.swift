// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// What a WidgetTester shows, as pixels: the layer tree its last pump painted, replayed onto one canvas and rasterised
// with no window and no GPU surface (`Picture.toImageSync`, as the page PNGs are made). For screenshots of the app's
// UI in docs (W-AGENT-2) and for tests that look at a control's pixels. Native only.

#if !os(WASI)
import Foundation
import FlutterSwiftBridge

extension WidgetTester {
    /// The view (or `crop` of it, in logical pixels) as PNG bytes, `scale` image pixels per logical pixel. nil where
    /// nothing has been painted or the image could not be made.
    public func png(scale: Double = 1, crop: Rect? = nil) -> Data? {
        pump()
        guard scale > 0, let root = renderView.layer else { return nil }
        let area = crop ?? Rect.fromLTWH(0, 0, size.width, size.height)
        let w = Int((area.width * scale).rounded()), h = Int((area.height * scale).rounded())
        guard w > 0, h > 0 else { return nil }
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, Double(w), Double(h)))
        canvas.scale(scale, scale)
        canvas.translate(-area.left, -area.top)
        Self.replay(root, on: canvas)
        let picture = recorder.endRecording()
        defer { picture.dispose() }
        guard let image = picture.toImageSync(width: w, height: h) else { return nil }
        defer { image.dispose() }
        guard let bytes = try? image.toByteData(format: .png), bytes.count > 8 else { return nil }
        return bytes
    }

    /// The box of the widget keyed `ValueKey(id)`, in the view's logical pixels, or nil: the crop for "just the
    /// dialog" or "just the Insert tab".
    public func rect(id: String) -> Rect? {
        for e in elements() where (e.widget.key as? ValueKey<String>)?.value == id {
            guard let box = e.findRenderObject() as? RenderBox, box.hasSize else { continue }
            let o = box.localToGlobal(.zero)
            return Rect.fromLTWH(o.dx, o.dy, box.size.width, box.size.height)
        }
        return nil
    }

    /// Draws `layer` and what it holds as the compositor would: transforms, offsets, clips and opacity applied, the
    /// pictures in order.
    private static func replay(_ layer: Layer, on canvas: NativeCanvas) {
        if let p = layer as? PictureLayer {
            if let picture = p.picture { canvas.drawPicture(picture) }
            return
        }
        guard let container = layer as? ContainerLayer else { return }   // (textures, platform views: nothing headless)
        canvas.save()
        if let l = container as? LeaderLayer {
            // (A drop-down's anchor: its children paint at `offset` from its parent, as the scene's pushOffset puts them.)
            if l.offset != .zero { canvas.translate(l.offset.dx, l.offset.dy) }
        } else if let t = container as? TransformLayer {
            if t.offset != .zero { canvas.translate(t.offset.dx, t.offset.dy) }
            if let m = t.transform { canvas.transform(m.storage) }
        } else if let c = container as? ClipRectLayer, let r = c.clipRect, c.clipBehavior != .none {
            canvas.clipRect(r, clipOp: .intersect, doAntiAlias: c.clipBehavior != .hardEdge)
        } else if let c = container as? ClipRRectLayer, let r = c.clipRRect, c.clipBehavior != .none {
            canvas.clipRRect(r, doAntiAlias: c.clipBehavior != .hardEdge)
        } else if let c = container as? ClipPathLayer, let p = c.clipPath, c.clipBehavior != .none {
            canvas.clipPath(p, doAntiAlias: c.clipBehavior != .hardEdge)
        } else if let o = container as? OpacityLayer {
            if o.offset != .zero { canvas.translate(o.offset.dx, o.offset.dy) }
            let alpha = o.alpha ?? 255
            if alpha < 255 {
                let paint = Paint()
                paint.color = Color(Int64(max(0, alpha)) << 24)
                canvas.saveLayer(nil, paint)
            }
        }
        var child = container.firstChild
        while let c = child {
            replay(c, on: canvas)
            child = c.nextSibling
        }
        canvas.restore()   // (restores a saveLayer too: the save above it is matched once here, once by the layer)
        if let o = container as? OpacityLayer, (o.alpha ?? 255) < 255 { canvas.restore() }
    }
}
#endif
