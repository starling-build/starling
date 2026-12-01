/// The text-input plugin for a host with none behind `flutter/textinput`: the
/// web page. On the desktop and the iPad the engine's plugin keeps the
/// client's text, composes with the system input method and reports the
/// result; in the browser that plugin is this, in Swift, fed by the page's
/// hidden text field (starling.js): a typed character the editor declined,
/// the input method's marked text while it composes, and its committed text.
/// The editors then work as they do on the Mac — marked text drawn inline
/// with its underline, committed text replacing it — and the caret's place
/// goes back to the page, which moves the hidden field there so the input
/// method's candidate window opens beside the caret.
///
/// Installed as `TextInputChannel.plugin`: `send` hands it every message, and
/// what it reports reaches the client through `TextInputChannel.deliver`.
public final class PageTextInputPlugin {
    /// The page's on-screen keyboard (its hidden field focused or not).
    public var keyboard: (Bool) -> Void
    /// The caret's box in the view's logical pixels: x, y, width, height.
    public var caret: (Double, Double, Double, Double) -> Void
    /// How a report reaches the client (TextInputChannel.deliver; tests watch it).
    public var deliver: (String, Int, Any?) -> Void

    public private(set) var client = -1
    private var _multiline = false
    /// The client's text as UTF-16, as the protocol counts.
    private var _text: [UInt16] = []
    private var _base = 0, _extent = 0
    private var _composing: Range<Int>? = nil
    private var _transform: [Double]? = nil

    public init(keyboard: @escaping (Bool) -> Void = { _ in },
                caret: @escaping (Double, Double, Double, Double) -> Void = { _, _, _, _ in },
                deliver: @escaping (String, Int, Any?) -> Void = { TextInputChannel.deliver($0, $1, $2) }) {
        self.keyboard = keyboard
        self.caret = caret
        self.deliver = deliver
    }

    public var isAttached: Bool { client >= 0 }
    /// The marked text's range in the client's text (UTF-16), while composing.
    public var composing: Range<Int>? { _composing }
    public var text: String { String(decoding: _text, as: UTF16.self) }

    // MARK: From the client

    public func handle(_ method: String, _ args: Any?) {
        switch method {
        case "TextInput.setClient":
            guard let list = args as? [Any], let id = list.first as? Int else { return }
            client = id
            let config = list.count > 1 ? list[1] as? [String: Any] : nil
            let type = config?["inputType"] as? [String: Any]
            _multiline = type?["name"] as? String == "TextInputType.multiline"
            _text = []; _base = 0; _extent = 0; _composing = nil
        case "TextInput.clearClient":
            client = -1
            _text = []; _base = 0; _extent = 0; _composing = nil
        case "TextInput.setEditingState":
            guard let state = args as? [String: Any] else { return }
            _text = Array(((state["text"] as? String) ?? "").utf16)
            _base = _clamp(state["selectionBase"] as? Int ?? _text.count)
            _extent = _clamp(state["selectionExtent"] as? Int ?? _text.count)
            let cb = state["composingBase"] as? Int ?? -1, ce = state["composingExtent"] as? Int ?? -1
            // No composing range from the client: the marked text is dropped,
            // as the Mac's plugin discards it (a click elsewhere ends it).
            _composing = cb >= 0 && ce > cb && ce <= _text.count ? cb ..< ce : nil
        case "TextInput.show":
            keyboard(true)
        case "TextInput.hide":
            keyboard(false)
        case "TextInput.setEditableSizeAndTransform":
            if let a = args as? [String: Any], let t = a["transform"] as? [Double], t.count == 16 { _transform = t }
        case "TextInput.setCaretRect":
            guard let a = args as? [String: Any] else { return }
            let x = a["x"] as? Double ?? 0, y = a["y"] as? Double ?? 0
            let w = a["width"] as? Double ?? 0, h = a["height"] as? Double ?? 0
            // The rect is in the editable's coordinates; its transform to the
            // view is a scale and a translation (a 2D editable).
            let t = _transform ?? [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
            caret(t[0] * x + t[4] * y + t[12], t[1] * x + t[5] * y + t[13], w * t[0], h * t[5])
        default:
            break
        }
    }

    // MARK: From the page

    /// Text typed or committed: it replaces the marked text, or else the
    /// selection, and the caret follows it. False with no client attached
    /// (the page's keys then go down the key path as before).
    @discardableResult
    public func commit(_ string: String) -> Bool {
        guard isAttached else { return false }
        let range = _composing ?? _selection
        let piece = Array(string.utf16)
        _text.replaceSubrange(range, with: piece)
        _base = range.lowerBound + piece.count
        _extent = _base
        _composing = nil
        _report()
        return true
    }

    /// The input method's marked text (`cursor` in UTF-16 within it): it
    /// replaces the marked text before it, or the selection, and stays marked.
    /// Empty: the composition was cancelled, and its text goes.
    @discardableResult
    public func compose(_ string: String, cursor: Int) -> Bool {
        guard isAttached else { return false }
        if string.isEmpty, _composing == nil { return true }
        let range = _composing ?? _selection
        let piece = Array(string.utf16)
        _text.replaceSubrange(range, with: piece)
        _composing = piece.isEmpty ? nil : range.lowerBound ..< range.lowerBound + piece.count
        _base = range.lowerBound + min(max(cursor, 0), piece.count)
        _extent = _base
        _report()
        return true
    }

    private var _selection: Range<Int> {
        let a = _clamp(_base), b = _clamp(_extent)
        return min(a, b) ..< max(a, b)
    }

    private func _clamp(_ i: Int) -> Int { min(max(i, 0), _text.count) }

    private func _report() {
        deliver("TextInputClient.updateEditingState", client, [
            "text": text,
            "selectionBase": _base,
            "selectionExtent": _extent,
            "selectionAffinity": "TextAffinity.downstream",
            "selectionIsDirectional": false,
            "composingBase": _composing?.lowerBound ?? -1,
            "composingExtent": _composing?.upperBound ?? -1,
        ] as [String: Any])
    }
}
