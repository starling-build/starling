// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The `flutter/textinput` channel, shared by everything that takes
// composed input (Chinese, Japanese, Korean), dead keys, press-and-hold
// accents and the emoji picker: the rich editor (RichTextInputConnection)
// and the plain fields here — the Fluent text box, Sheets' in-cell
// editor. One client is the platform's at a time, so the channel's
// listener is owned: the field that attached last has it, and a detach
// from an earlier owner leaves it alone (focus can leave one field after
// the next has taken it).
//
// On by default on macOS, where composition has been seen working with
// Pinyin, dead keys and plain typing (2026-10-13; STARLING_IME=0 turns it
// off); elsewhere off unless STARLING_IME is set, because a host with no
// text-input plugin behind the channel would type nothing at all: with
// the connection on, typed characters come from the plugin, so the key
// path declines them.

import FlutterSwiftBridge
import Foundation

public enum TextInputChannel {
    public static let name = "flutter/textinput"

    /// Whether editables connect at all.
    #if os(WASI)
    /// The browser's plugin is PageTextInputPlugin, which the web host
    /// installs (FlutterWeb's WebHost).
    public nonisolated(unsafe) static var enabled: Bool = true
    #elseif os(macOS)
    public nonisolated(unsafe) static var enabled: Bool = ProcessInfo.processInfo.environment["STARLING_IME"] != "0"
    #elseif os(iOS)
    /// On by default: the engine's own text-input view is a real UITextInput
    /// (autocorrect, dictation, composed input, the selection loupe), which
    /// the key bar the Terminal uses is not. The Terminal never opens a
    /// client, so nothing changes for it. STARLING_IME=0 turns it off.
    public nonisolated(unsafe) static var enabled: Bool = ProcessInfo.processInfo.environment["STARLING_IME"] != "0"
    #else
    public nonisolated(unsafe) static var enabled: Bool = ProcessInfo.processInfo.environment["STARLING_IME"] != nil
    #endif

    /// Enabled, and there is an engine to carry the messages: a headless
    /// test has no platform message sender, so no plugin, and a field that
    /// attached there would decline every typed key for a plugin that never
    /// answers.
    public static var available: Bool {
        enabled && (plugin != nil || PlatformDispatcher.instance.platformMessageSender != nil)
    }

    /// A plugin in this process (the web page's), in place of the engine's:
    /// `send` hands it every message and it answers through `deliver`.
    public nonisolated(unsafe) static var plugin: PageTextInputPlugin? = nil
    private nonisolated(unsafe) static var _handler: ((Data?) -> Void)? = nil
    private nonisolated(unsafe) static var _delivering: (method: String, client: Int, payload: Any?)? = nil

    /// A message from the in-process plugin to the listening client, as the
    /// engine's would arrive (`decode` gives it back).
    public static func deliver(_ method: String, _ client: Int, _ payload: Any?) {
        guard let handler = _handler else { return }
        _delivering = (method, client, payload)
        defer { _delivering = nil }
        handler(Data())
    }

    private nonisolated(unsafe) static var _nextClient = 1
    public static func nextClientId() -> Int {
        defer { _nextClient += 1 }
        return _nextClient
    }

    private nonisolated(unsafe) static var _owner: ObjectIdentifier? = nil

    /// The client id of whoever holds the channel now (-1: none), and the last editing state it sent the plugin.
    /// For test drivers that play the plugin (UIKitScriptedInput); nothing in the framework reads them.
    public nonisolated(unsafe) static var activeClient = -1
    public nonisolated(unsafe) static var lastEditingState: [String: Any]?
    /// The translation of the last editable transform sent to the plugin (window coordinates).
    public nonisolated(unsafe) static var lastEditableOrigin: (x: Double, y: Double)?

    /// Where view `id` sits in the host's window, in points; nil when it is at the origin or unknown. Set by a
    /// host that shows several views in one window (the iPad): the text-input plugin works in window
    /// coordinates, and an editable's own transform stops at its view's root.
    /// Told when the view that has the keys changes (the window last touched), so the host can move the keyboard's
    /// input view into that window.
    public nonisolated(unsafe) static var keyViewChanged: ((Int) -> Void)?
    public nonisolated(unsafe) static var viewOrigin: ((Int) -> (x: Double, y: Double)?)?

    /// `object`'s transform to the window, for the plugin: its transform to the root of its view, moved by that
    /// view's place in the window. (View 0 fills the window, so for it this is the plain transform.)
    public static func windowTransform(of object: RenderObject) -> Matrix4 {
        var m = object.getTransformTo(nil as RenderObject?)
        var top: RenderObject = object
        while let up = top.parent { top = up }
        if let root = top as? RenderView, let origin = viewOrigin?(Int(root.flutterView.viewId)) {
            m.storage[12] += origin.x
            m.storage[13] += origin.y
        }
        return m
    }

    static func trace(_ s: String) {
        if FocusManager.traceFocus { fputs("[focus] " + s + "\n", stderr) }
    }

    /// Take the channel's listener.
    public static func listen(owner: AnyObject, client: Int = -1, _ handler: @escaping (Data?) -> Void) {
        _owner = ObjectIdentifier(owner)
        activeClient = client
        // The client belongs to the window that had the keys when it attached. Touch another window and the
        // keys are that window's at once, while its own client attaches a moment later (its tap is still being
        // recognised): what the platform sends in between is for the new window, not for this client.
        let attachedScope = FocusManager.instance.keyScope
        _handler = { data in if FocusManager.instance.keyScope == attachedScope { handler(data) } }
        MainActor.assumeIsolated {
            channelBuffers.setListener(name) { data, reply in
                if FocusManager.instance.keyScope == attachedScope { handler(data) }
                reply(nil)
            }
        }
    }

    /// Let go of the listener, if it is still this owner's.
    public static func unlisten(owner: AnyObject) {
        guard _owner == ObjectIdentifier(owner) else { return }
        _owner = nil
        activeClient = -1
        _handler = nil
        MainActor.assumeIsolated { channelBuffers.clearListener(name) }
    }

    static let debug = ProcessInfo.processInfo.environment["STARLING_IME_DEBUG"] != nil
    static func log(_ s: String) {
        if debug { FileHandle.standardError.write(Data(("[ime] " + s + "\n").utf8)) }
    }

    /// JSON `null` for the method codec (`NSNull` is legacy Foundation,
    /// which the web build does not link).
    static var null: Any {
        #if os(WASI)
        return Optional<Int>.none as Any
        #else
        return NSNull()
        #endif
    }

    public static func send(_ method: String, _ args: Any?) {
        if let plugin {
            plugin.handle(method, args)
            return
        }
        #if !os(WASI)
        var body: [String: Any] = ["method": method]
        if method == "TextInput.setEditingState", let state = args as? [String: Any] { lastEditingState = state }
        if method == "TextInput.setEditableSizeAndTransform", let a = args as? [String: Any],
           let t = a["transform"] as? [Double], t.count == 16 { lastEditableOrigin = (t[12], t[13]) }
        body["args"] = args ?? null
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        log("send \(method) sender=\(PlatformDispatcher.instance.platformMessageSender != nil) \(String(data: data, encoding: .utf8)?.prefix(160) ?? "")")
        PlatformDispatcher.instance.sendPlatformMessage(name, data) { _ in }
        #endif
    }

    /// For test drivers: play the plugin typing `text` over the selection of the attached client (the editing
    /// state with the text in, as `TextInputClient.updateEditingState`). False when no client is attached.
    /// The plugin keeps the state it sent and the client takes it without echoing it back, so it becomes
    /// `lastEditingState`: from the state the client last sent, each key would replace the one before.
    public static func playTyping(_ text: String) -> Bool {
        #if os(WASI)
        return false
        #else
        guard activeClient >= 0, var st = lastEditingState else { return false }
        let u16 = Array(((st["text"] as? String) ?? "").utf16)
        let a = min(u16.count, max(0, st["selectionBase"] as? Int ?? u16.count))
        let b = min(u16.count, max(0, st["selectionExtent"] as? Int ?? u16.count))
        let lo = min(a, b), hi = max(a, b)
        let ins = Array(text.utf16)
        st["text"] = String(decoding: Array(u16[..<lo]) + ins + Array(u16[hi...]), as: UTF16.self)
        st["selectionBase"] = lo + ins.count; st["selectionExtent"] = lo + ins.count
        lastEditingState = st
        let body: [String: Any] = ["method": "TextInputClient.updateEditingState", "args": [activeClient, st]]
        if let data = try? JSONSerialization.data(withJSONObject: body) {
            MainActor.assumeIsolated { channelBuffers.push(name, data) { _ in } }
        }
        return true
        #endif
    }

    /// A decoded message: its method and the client id and payload of a
    /// `TextInputClient.*` call, or nil for anything else.
    public static func decode(_ data: Data?) -> (method: String, client: Int, payload: Any?)? {
        if let message = _delivering { return message }
        #if os(WASI)
        return nil
        #else
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = json["method"] as? String else { return nil }
        log("recv \(method) \(String(data: data, encoding: .utf8)?.prefix(200) ?? "")")
        let list = json["args"] as? [Any]
        return (method, list?.first as? Int ?? -1, list?.count ?? 0 >= 2 ? list?[1] : nil)
        #endif
    }

    /// The client configuration for `TextInput.setClient`.
    /// `prose`: the text is a document's running text, so on iOS the system's
    /// autocorrect, suggestions and sentence capitalisation apply (as in Pages).
    /// Everywhere else, and for fields and cells, they stay off: the macOS plugin
    /// has nothing to correct with, and a cell or a filename is not prose.
    /// `number`: the field is for a number, so a touch keyboard opens on its numbers and punctuation (with the letters a
    /// key away, and its return key kept), as Excel's does on a number cell.
    public static func config(multiline: Bool, prose: Bool = false, number: Bool = false) -> [String: Any] {
        #if os(iOS)
        let assist = prose
        #else
        let assist = false
        #endif
        return [
            "inputType": number && !multiline ? ["name": "TextInputType.number", "signed": true, "decimal": true]
                       : ["name": multiline ? "TextInputType.multiline" : "TextInputType.text", "signed": null, "decimal": null],
            "inputAction": multiline ? "TextInputAction.newline" : "TextInputAction.done",
            "readOnly": false,
            "obscureText": false,
            "autocorrect": assist,
            "enableSuggestions": assist,
            "enableDeltaModel": false,
            "textCapitalization": assist ? "TextCapitalization.sentences" : "TextCapitalization.none",
            "keyboardAppearance": "Brightness.light",
            "enableIMEPersonalizedLearning": true,
            "enableInteractiveSelection": true,
        ]
    }
}

/// A plain text field, as the plugin sees it: one string, a selection and
/// a composing range, all in characters (what `TextEditingController`
/// counts in; the connection converts to the plugin's UTF-16 offsets).
/// Setting the value is the plugin's edit — composed, accented or plain —
/// and the field shows it; while the composing range is non-empty an
/// input method owns the keys.
public protocol TextInputClient: AnyObject {
    var textInputValue: TextEditingValue { get set }
    /// The plugin's action key (`TextInputAction.done`, `.newline`).
    func textInputPerformAction(_ action: String)
}

extension TextInputClient {
    public func textInputPerformAction(_ action: String) {}
}

/// A plain field's connection to the platform's text-input plugin. The
/// field attaches on focus, syncs after each local change, and takes the
/// plugin's whole state as its own on every update.
public final class TextInputConnection {
    private let _clientId: Int
    private unowned let _client: TextInputClient
    private var _attached = false
    private var _applying = false
    private var _syncing = false
    private var _lastSent: TextEditingValue? = nil
    private var _lastCaret: (rect: Rect, size: Size, transform: Matrix4)? = nil

    public init(client: TextInputClient) {
        _client = client
        _clientId = TextInputChannel.nextClientId()
    }

    public var isAttached: Bool { _attached }

    /// Whether an input method is composing: every key is its.
    public var isComposing: Bool {
        guard _attached else { return false }
        let c = _client.textInputValue.composing
        return c.isValid && !c.isCollapsed
    }

    /// Focus gained: become the platform's text-input client.
    public func attach(multiline: Bool = false) {
        guard TextInputChannel.available, !_attached else { return }
        _attached = true
        _multiline = multiline
        TextInputChannel.listen(owner: self, client: _clientId) { [weak self] data in self?._handle(data) }
        TextInputChannel.send("TextInput.setClient", [_clientId, TextInputChannel.config(multiline: multiline, prose: _prose, number: _number)])
        sync(force: true)
        TextInputChannel.send("TextInput.show", nil)
    }

    private var _multiline = false
    private var _number = false
    /// Whether the field now takes a number (a sheet's cursor moved onto a number cell): an attached connection tells
    /// the plugin, and a keyboard on screen changes to the new kind.
    public func setNumber(_ number: Bool) {
        guard number != _number else { return }
        _number = number
        guard _attached else { return }
        TextInputChannel.send("TextInput.setClient", [_clientId, TextInputChannel.config(multiline: _multiline, prose: _prose, number: number)])
        sync(force: true)
        TextInputChannel.send("TextInput.show", nil)
    }

    private var _prose = false
    /// Whether what is typed now is prose (a sheet's selected shape takes it): an attached connection tells the plugin,
    /// so a touch keyboard capitalises its sentences and suggests words (iOS only; see `TextInputChannel.config`).
    public func setProse(_ prose: Bool) {
        guard prose != _prose else { return }
        _prose = prose
        guard _attached else { return }
        TextInputChannel.send("TextInput.setClient", [_clientId, TextInputChannel.config(multiline: _multiline, prose: prose, number: _number)])
        sync(force: true)
        TextInputChannel.send("TextInput.show", nil)
    }

    /// A fresh session with the plugin, as a change of keyboard kind makes one: the client set again, the field's value
    /// sent and the keyboard shown. The platform's own copy of the text is dropped with it, so nothing it still held of
    /// a field just committed can come back as an edit (iPad: a cell committed by done, text cell to text cell).
    public func restart() {
        guard _attached else { return }
        TextInputChannel.send("TextInput.setClient", [_clientId, TextInputChannel.config(multiline: _multiline, prose: _prose, number: _number)])
        sync(force: true)
        TextInputChannel.send("TextInput.show", nil)
    }

    /// Ask the plugin to be the responder again (a click; see
    /// RichTextInputConnection.show).
    public func show() {
        guard _attached else { return }
        TextInputChannel.send("TextInput.show", nil)
    }

    /// Focus lost: let go of the plugin.
    public func detach() {
        guard _attached else { return }
        _attached = false
        _lastCaret = nil
        _lastSent = nil
        TextInputChannel.send("TextInput.clearClient", nil)
        TextInputChannel.send("TextInput.hide", nil)
        TextInputChannel.unlisten(owner: self)
        let v = _client.textInputValue
        if v.composing.isValid { _client.textInputValue = v.copyWith(composing: TextRange.empty) }
    }

    /// Where the caret is, for the input method's candidate window (see
    /// RichTextInputConnection.setCaretRect). Sent only when it moved.
    public func setCaretRect(_ rect: Rect, editableSize: Size, transform: Matrix4) {
        guard _attached else { return }
        if let last = _lastCaret, last.rect == rect, last.size == editableSize, last.transform == transform { return }
        _lastCaret = (rect, editableSize, transform)
        TextInputChannel.send("TextInput.setEditableSizeAndTransform",
                              ["width": editableSize.width, "height": editableSize.height, "transform": transform.storage])
        TextInputChannel.send("TextInput.setCaretRect", ["x": rect.left, "y": rect.top, "width": rect.width, "height": rect.height])
    }

    /// Tell the plugin the field's text and selection, when they differ
    /// from what it last heard. A local change while an input method
    /// composes ends the composition (the plugin discards its marked text
    /// on seeing no composing range).
    public func sync(force: Bool = false) {
        guard _attached, !_applying, !_syncing else { return }
        _syncing = true
        defer { _syncing = false }
        var v = _client.textInputValue
        if v.composing.isValid {
            v = v.copyWith(composing: TextRange.empty)
            _client.textInputValue = v
        }
        if !force, let last = _lastSent, last == v { return }
        _lastSent = v
        let text = v.text
        let end = text.count
        let base = v.selection.isValid ? min(max(0, v.selection.baseOffset), end) : end
        let extent = v.selection.isValid ? min(max(0, v.selection.extentOffset), end) : end
        TextInputChannel.send("TextInput.setEditingState", [
            "text": text,
            "selectionBase": Self._utf16(text, base),
            "selectionExtent": Self._utf16(text, extent),
            "selectionAffinity": "TextAffinity.downstream",
            "selectionIsDirectional": false,
            "composingBase": -1,
            "composingExtent": -1,
        ] as [String: Any])
    }

    // MARK: Incoming

    private func _handle(_ data: Data?) {
        guard let (method, client, payload) = TextInputChannel.decode(data), client == _clientId else { return }
        switch method {
        case "TextInputClient.updateEditingState":
            if let state = payload as? [String: Any] { _apply(state) }
        case "TextInputClient.updateEditingStateWithTag":
            if let states = payload as? [String: Any], let state = states.values.first as? [String: Any] { _apply(state) }
        case "TextInputClient.performAction":
            if let action = payload as? String { _client.textInputPerformAction(action) }
        case "TextInputClient.onConnectionClosed":
            _attached = false
            _lastSent = nil
            TextInputChannel.unlisten(owner: self)
        default:
            break
        }
    }

    /// The plugin's whole state becomes the field's. A newline the plugin
    /// put in (a multiline client, before its action) stays: the field
    /// decides what to do with it.
    private func _apply(_ state: [String: Any]) {
        guard let text = state["text"] as? String else { return }
        let end = text.utf16.count
        let base = min(end, max(0, state["selectionBase"] as? Int ?? end))
        let extent = min(end, max(0, state["selectionExtent"] as? Int ?? end))
        let cb = state["composingBase"] as? Int ?? -1
        let ce = state["composingExtent"] as? Int ?? -1
        let composing = cb >= 0 && ce > cb && ce <= end
            ? TextRange(start: Self._chars(text, cb), end: Self._chars(text, ce))
            : TextRange.empty
        let value = TextEditingValue(
            text: text,
            selection: TextSelection(baseOffset: Self._chars(text, base), extentOffset: Self._chars(text, extent)),
            composing: composing)
        _applying = true
        defer { _applying = false }
        _client.textInputValue = value
        _lastSent = _client.textInputValue
    }

    // MARK: Offsets

    /// A character offset as a UTF-16 offset.
    private static func _utf16(_ s: String, _ chars: Int) -> Int {
        let i = s.index(s.startIndex, offsetBy: min(chars, s.count))
        return s.utf16.distance(from: s.utf16.startIndex, to: i)
    }

    /// A UTF-16 offset as a character offset.
    private static func _chars(_ s: String, _ utf16: Int) -> Int {
        let i = String.Index(utf16Offset: min(utf16, s.utf16.count), in: s)
        return s.distance(from: s.startIndex, to: i)
    }
}
