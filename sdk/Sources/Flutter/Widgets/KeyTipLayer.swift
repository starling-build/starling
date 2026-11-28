// Alt key tips: a small letter badge over each control that has one while the tips are on. The ribbon draws the
// letters of its tabs and commands; a menu (a flyout) draws its own items' letters, above the ribbon.
import FlutterSwiftBridge

public final class KeyTipLayer: StatefulWidget {
    let child: Widget
    /// True for a layer inside a menu or dialog: it draws the letters of the open menu's items only.
    public let modal: Bool
    public init(modal: Bool = false, child: Widget) { self.modal = modal; self.child = child; super.init(key: nil) }
    public override func createState() -> State<StatefulWidget> { _KeyTipLayerState() }
}

private final class _KeyTipLayerState: State<StatefulWidget> {
    private var _listener: Int?

    override func initState() {
        super.initState()
        if (widget as! KeyTipLayer).modal { KeyboardTraversal.shared.tipMenuOpened() }
        _listener = KeyboardTraversal.shared.addTipsListener { [weak self] in
            guard let self, self.mounted else { return }
            self.setState {}
        }
    }

    override func dispose() {
        if (widget as! KeyTipLayer).modal { KeyboardTraversal.shared.tipMenuClosed() }
        if let id = _listener { KeyboardTraversal.shared.removeTipsListener(id) }
        super.dispose()
    }

    override func build(_ context: any BuildContext) -> Widget {
        let layer = widget as! KeyTipLayer
        // The same tree with the tips on or off: a different shape would remount everything under it, and a menu a
        // letter opened would be anchored to a button that is gone (it opened at the window's corner).
        var badges: [Widget] = []
        if KeyboardTraversal.shared.tipsOn, let box = context.findRenderObject() as? RenderBox, box.attached, box.hasSize {
            let home = box.localToGlobal(Offset(0, 0))
            let codes = KeyboardTraversal.shared.tipCodes().filter { $0.stop.modal == layer.modal }
            // The window's width (the topmost box above this one), so a menu's letters stay on screen.
            var root: RenderObject = box
            while let up = root.parent { root = up }
            let window = (root as? RenderBox)?.size.width
            for p in KeyTipLayer.place(codes.compactMap { t in t.stop.rect().map { (rect: $0, code: t.code) } }, inMenu: layer.modal, windowWidth: window) {
                badges.append(Positioned(left: p.at.dx - home.dx, top: p.at.dy - home.dy, child: DecoratedBox(
                    decoration: BoxDecoration(color: Color(0xFF222222), borderRadius: BorderRadius.all(Radius(circular: 3))),
                    child: SizedBox(width: p.size.width, height: p.size.height, child: Center(
                        child: Text(p.code, style: TextStyle(color: Color(0xFFFFFFFF), fontSize: KeyTipLayer.fontSize, height: 1.0)))))))
            }
        }
        // The badges' layer fills the child and never sizes it: a Stack of only positioned badges takes all the room it
        // is offered, and a menu that grew to the whole window was pushed into its corner.
        return Stack(clipBehavior: .none, children: [layer.child, Positioned(left: 0, top: 0, right: 0, bottom: 0, child: IgnorePointer(child: Stack(clipBehavior: .none, children: badges)))])
    }
}

extension KeyTipLayer {
    public static let fontSize = 11.0

    /// The badge's size for a code: wide enough for its letters, the same height for all.
    public static func badgeSize(_ code: String) -> Size { Size(Double(code.count) * 8 + 8, 16) }

    /// Where the badges go, in global coordinates. On the ribbon a badge hangs from the middle of its control's
    /// bottom edge, as Word's do, and a badge that would touch the one before it on its row moves right past it, so
    /// none overlap. In a menu it sits just outside the item's right end, clear of the item's text.
    public static func place(_ items: [(rect: Rect, code: String)], inMenu: Bool, windowWidth: Double? = nil) -> [(code: String, at: Offset, size: Size)] {
        var out: [(code: String, at: Offset, size: Size)] = []
        if inMenu {
            for it in items {
                let sz = badgeSize(it.code)
                // Just past the item's right end, clear of its text; past its left end when that would leave the window.
                var x = it.rect.right + 4
                if let w = windowWidth, x + sz.width > w { x = it.rect.left - 4 - sz.width }
                out.append((it.code, Offset(x, it.rect.center.dy - sz.height / 2), sz))
            }
            return out
        }
        let gap = 2.0
        for it in items.sorted(by: { ($0.rect.bottom, $0.rect.left) < ($1.rect.bottom, $1.rect.left) }) {
            let sz = badgeSize(it.code)
            var at = Offset(it.rect.center.dx - sz.width / 2, it.rect.bottom - sz.height / 2)
            // Nudge right past every badge already placed that it would touch (they are placed left to right per row).
            var moved = true
            while moved {
                moved = false
                for o in out {
                    let a = Rect.fromLTWH(at.dx, at.dy, sz.width, sz.height), b = Rect.fromLTWH(o.at.dx, o.at.dy, o.size.width, o.size.height)
                    if a.left < b.right + gap && b.left < a.right + gap && a.top < b.bottom && b.top < a.bottom {
                        at = Offset(b.right + gap, at.dy); moved = true
                    }
                }
            }
            out.append((it.code, at, sz))
        }
        return out
    }
}
