import Flutter
import FlutterSwiftBridge

/// Shows its child at `scale` times its size without laying it out again: the
/// child is laid out at 100% in the room divided by the scale, and the result is
/// painted (and hit-tested) magnified. A zoomed page therefore keeps every line
/// break and page break it has at 100%, and the glyphs are drawn at the new size
/// (vector, not a stretched bitmap).
final class SiteScaledBox: SingleChildRenderObjectWidget {
    let scale: Double
    init(scale: Double, child: Widget?) {
        self.scale = scale
        super.init(key: nil, child: child)
    }
    override func createRenderObject(_ context: any BuildContext) -> RenderObject {
        RenderSiteScaledBox(scale: scale)
    }
    override func updateRenderObject(_ context: any BuildContext, renderObject: RenderObject) {
        (renderObject as! RenderSiteScaledBox).scale = scale
    }
}

final class RenderSiteScaledBox: RenderTransform {
    private var _scale: Double
    init(scale: Double) {
        _scale = max(0.05, scale)
        super.init(transform: Matrix4.diagonal3Values(_scale, _scale, 1), alignment: nil, child: nil)
    }
    var scale: Double {
        get { _scale }
        set {
            let s = max(0.05, newValue)
            guard s != _scale else { return }
            _scale = s
            transform = Matrix4.diagonal3Values(s, s, 1)
            markNeedsLayout()
        }
    }
    private func inner(_ c: BoxConstraints) -> BoxConstraints {
        let w = c.maxWidth / _scale, h = c.maxHeight / _scale
        return BoxConstraints(minWidth: c.hasBoundedWidth ? w : 0, maxWidth: c.hasBoundedWidth ? w : c.maxWidth,
                              minHeight: c.hasBoundedHeight ? h : 0, maxHeight: c.hasBoundedHeight ? h : c.maxHeight)
    }
    override func computeDryLayout(_ constraints: BoxConstraints) -> Size { constraints.biggest }
    override func performLayout() {
        let c = boxConstraints
        size = c.biggest
        child?.layout(inner(c), parentUsesSize: false)
    }
}
