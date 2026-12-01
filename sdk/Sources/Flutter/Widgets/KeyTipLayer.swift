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
            self._reruns = 0
            self.setState {}
        }
    }

    override func dispose() {
        if (widget as! KeyTipLayer).modal { KeyboardTraversal.shared.tipMenuClosed() }
        if let id = _listener { KeyboardTraversal.shared.removeTipsListener(id) }
        super.dispose()
    }


    /// What the badges are placed from: the controls' places, the words near them, and a string that changes when either moves.
    private var _builtWith = ""
    private var _reruns = 0
    private func _snapshot(_ context: any BuildContext) -> (items: [(rect: Rect, code: String)], labels: [Rect], home: Offset, window: Double?, signature: String)? {
        let layer = widget as! KeyTipLayer
        guard KeyboardTraversal.shared.tipsOn, let box = context.findRenderObject() as? RenderBox, box.attached, box.hasSize else { return nil }
        let home = box.localToGlobal(Offset(0, 0))
        let codes = KeyboardTraversal.shared.tipCodes().filter { $0.stop.modal == layer.modal }
        // The window's width (the topmost box above this one), so a menu's letters stay on screen.
        var root: RenderObject = box
        while let up = root.parent { root = up }
        let window = (root as? RenderBox)?.size.width
        let items = codes.compactMap { t in t.stop.rect().map { (rect: $0, code: t.code) } }
        let labels = layer.modal ? [] : KeyTipLayer.labels(under: box, near: items.map { $0.rect })
        func r(_ x: Rect) -> String { "\(Int(x.left.rounded())),\(Int(x.top.rounded())),\(Int(x.right.rounded())),\(Int(x.bottom.rounded()))" }
        let signature = items.map { "\($0.code)@\(r($0.rect))" }.joined(separator: ";") + "|" + labels.map(r).joined(separator: ";")
        return (items, labels, home, window, signature)
    }

    override func build(_ context: any BuildContext) -> Widget {
        let layer = widget as! KeyTipLayer
        // The same tree with the tips on or off: a different shape would remount everything under it, and a menu a
        // letter opened would be anchored to a button that is gone (it opened at the window's corner).
        var badges: [Widget] = []
        if let snap = _snapshot(context) {
            for p in KeyTipLayer.place(snap.items, inMenu: layer.modal, windowWidth: snap.window, labels: snap.labels) {
                badges.append(Positioned(left: p.at.dx - snap.home.dx, top: p.at.dy - snap.home.dy, child: DecoratedBox(
                    decoration: BoxDecoration(color: Color(0xFF222222), borderRadius: BorderRadius.all(Radius(circular: 3))),
                    child: SizedBox(width: p.size.width, height: p.size.height, child: Center(
                        child: Text(p.code, style: TextStyle(color: Color(0xFFFFFFFF), fontSize: KeyTipLayer.fontSize, height: 1.0)))))))
            }
            // The controls' places were read from the layout as it stood when this built. A page that lays out again
            // (a ribbon folding its groups once its words are measured: the Mac's are wider than Linux's) moves them,
            // and the badges would stay where the controls were: ask once the frame is done whether anything moved.
            _builtWith = snap.signature
            if _reruns < 8 {
                FrameCallbackScheduler.shared.addPostFrameCallback { [weak self] _ in
                    guard let self, self.mounted, KeyboardTraversal.shared.tipsOn else { return }
                    if let ctx = self.context, let now = self._snapshot(ctx), now.signature != self._builtWith {
                        self._reruns += 1
                        self.setState {}
                    }
                }
            }
        }
        // The badges' layer fills the child and never sizes it: a Stack of only positioned badges takes all the room it
        // is offered, and a menu that grew to the whole window was pushed into its corner.
        return Stack(clipBehavior: .none, children: [layer.child, Positioned(left: 0, top: 0, right: 0, bottom: 0, child: _KeyTipBadges(child: Stack(clipBehavior: .none, children: badges)))])
    }
}

extension KeyTipLayer {
    public static let fontSize = 11.0

    /// The badge's size for a code: wide enough for its letters, the same height for all.
    public static func badgeSize(_ code: String) -> Size { Size(Double(code.count) * 8 + 8, 16) }

    /// The words drawn on the given controls, in global coordinates: every paragraph under `root` that touches one
    /// of `stops` and holds a letter (icons are Private Use Area glyphs and do not count). Badges must not cover them.
    public static func labels(under root: RenderObject, near stops: [Rect]) -> [Rect] {
        var out: [Rect] = []
        func walk(_ o: RenderObject) {
            if let p = o as? RenderParagraph, p.attached, p.hasSize {
                let words = p.text.toPlainText().unicodeScalars.contains { c in
                    !(0xE000 ... 0xF8FF).contains(c.value) && c.value < 0xF0000 && !c.properties.isWhitespace
                }
                if words {
                    let at = p.localToGlobal(Offset(0, 0))
                    let r = Rect.fromLTWH(at.dx, at.dy, p.size.width, p.size.height)
                    if stops.contains(where: { $0.overlaps(r) }) { out.append(r) }
                }
            }
            if o is RenderKeyTipBadges { return }   // the badges' own letters are not labels
            o.visitChildren { walk($0) }
        }
        walk(root)
        return out
    }

    /// Where the badges go, in global coordinates. On the ribbon a badge hangs from the middle of its control's
    /// bottom edge, as Word's do, unless that covers a label or a badge already placed: then it tries over the
    /// control's icon at its left end, just below it, on its top edge, and just right of it, and takes the first spot
    /// that is clear. In a menu it sits just outside the item's right end, clear of the item's text.
    public static func place(_ items: [(rect: Rect, code: String)], inMenu: Bool, windowWidth: Double? = nil, labels: [Rect] = []) -> [(code: String, at: Offset, size: Size)] {
        var out: [(code: String, at: Offset, size: Size)] = []
        if inMenu {
            for it in items {
                let sz = badgeSize(it.code)
                // A tile (a gallery's icon button, no wider than two badges): the badge sits on the tile itself, since past
                // its end it would cover the next tile's face.
                if it.rect.width <= sz.width * 2 {
                    out.append((it.code, Offset(it.rect.center.dx - sz.width / 2, it.rect.center.dy - sz.height / 2), sz))
                    continue
                }
                // Just past the item's right end, clear of its text; past its left end when that would leave the window.
                var x = it.rect.right + 4
                if let w = windowWidth, x + sz.width > w { x = it.rect.left - 4 - sz.width }
                out.append((it.code, Offset(x, it.rect.center.dy - sz.height / 2), sz))
            }
            return out
        }
        let gap = 2.0
        func clear(_ at: Offset, _ sz: Size) -> Bool {
            let a = Rect.fromLTWH(at.dx, at.dy, sz.width, sz.height)
            if labels.contains(where: { $0.overlaps(a) }) { return false }
            return !out.contains { o in
                let b = Rect.fromLTWH(o.at.dx, o.at.dy, o.size.width, o.size.height)
                return a.left < b.right + gap && b.left < a.right + gap && a.top < b.bottom + gap && b.top < a.bottom + gap
            }
        }
        for it in items.sorted(by: { ($0.rect.bottom, $0.rect.left) < ($1.rect.bottom, $1.rect.left) }) {
            let sz = badgeSize(it.code), r = it.rect
            let spots = [
                Offset(r.center.dx - sz.width / 2, r.bottom - sz.height / 2),
                Offset(r.left, r.center.dy - sz.height / 2),
                Offset(r.left + 2, r.top + 2),
                Offset(r.center.dx - sz.width / 2, r.bottom + 1),
                Offset(r.center.dx - sz.width / 2, r.top - sz.height / 2),
                Offset(r.right + 1, r.center.dy - sz.height / 2),
            ]
            if let at = spots.first(where: { clear($0, sz) }) { out.append((it.code, at, sz)); continue }
            // Nothing is clear: the bottom-edge spot, moved right past every badge and label it would touch.
            var at = spots[0], moved = true, tries = 0
            while moved && tries < 200 {
                moved = false; tries += 1
                let a = Rect.fromLTWH(at.dx, at.dy, sz.width, sz.height)
                for b in labels + out.map({ Rect.fromLTWH($0.at.dx, $0.at.dy, $0.size.width, $0.size.height) })
                where a.left < b.right + gap && b.left < a.right + gap && a.top < b.bottom && b.top < a.bottom {
                    at = Offset(b.right + gap, at.dy); moved = true; break
                }
            }
            out.append((it.code, at, sz))
        }
        return out
    }
}

/// The layer the badges are drawn in: it ignores the pointer, and `labels` skips it.
final class _KeyTipBadges: IgnorePointer {
    override func createRenderObject(_ context: any BuildContext) -> RenderObject { RenderKeyTipBadges(ignoring: true) }
}
public final class RenderKeyTipBadges: RenderIgnorePointer {}
