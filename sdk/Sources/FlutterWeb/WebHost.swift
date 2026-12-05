// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Runs a Starling app in a browser tab. The counterpart of CocoaHost, GTKHost
// and Win32Host — with one difference that shapes all of it: there is no
// engine to start and no event loop to run. The PAGE is the embedder
// (web/host/starling.js). It owns the canvas, the clock and the input
// devices, and it calls the functions exported at the bottom of this file;
// every one of them returns promptly, because a tab has one thread and
// blocking it freezes the page.
//
// So where the other hosts hand the engine a SwiftRuntimeCallbacks table,
// this one calls the SwiftRuntimeDelegate behind that table directly. The
// delegate is the same object either way.

import CSkwasm
import Flutter
import FlutterSwiftBridge
import FlutterSwiftBridgeCxx
import Foundation
import SwiftRuntime

public final class WebHost {
    /// The only one: a tab has one canvas. Created on first use, which may
    /// be the page delivering metrics before the app's `main` has run.
    nonisolated(unsafe) public static let shared = WebHost()

    let delegate = SwiftRuntimeDelegate()

    private var frameRequested = false
    /// A frame was asked for while the last one was still being rasterized.
    private var frameDeferred = false
    private var frameNumber: UInt64 = 0

    private var devicePixelRatio: Double = 1
    private var viewAdded = false
    /// The page's hidden text field has focus (SoftKeyboard.isVisible).
    private var softKeyboardShown = false

    private init() {
        WebExecutor.install()
        WebPlatform.scheduleFrame = { [unowned self] in self.scheduleFrame() }
        // The page owns the on-screen keyboard: a phone shows one only for
        // an editable element, so the page keeps a hidden one and focuses
        // it when a text field here asks. Installed on every browser —
        // on a desktop it costs nothing and carries the browser's own
        // input method's text (starling_text) to the field.
        Clipboard.provider = WebClipboard.shared
        hostOpenURL = { url in
            var url = url
            url.withUTF8 { starling_host_open_url($0.baseAddress, UInt32($0.count)) }
        }
        SoftKeyboard.handler = SoftKeyboard.Handler(
            show: { [unowned self] in
                self.softKeyboardShown = true
                starling_host_soft_keyboard(1)
            },
            hide: { [unowned self] in
                self.softKeyboardShown = false
                starling_host_soft_keyboard(0)
            },
            isVisible: { [unowned self] in self.softKeyboardShown })
        // The text-input plugin: the editors' marked text, committed text and
        // caret, through the page's hidden field (PageTextInputPlugin).
        TextInputChannel.plugin = PageTextInputPlugin(
            // (The field's hide on losing focus is left to SoftKeyboard.focusMoved,
            // which lets it go a beat later unless the next field shows it.)
            keyboard: { show in if show { SoftKeyboard.show() } },
            caret: { x, y, width, height in starling_host_ime_rect(x, y, width, height) })
    }

    public func mountWidget(_ builder: () -> Widget) {
        runApp(builder())
        scheduleFrame()
    }

    // MARK: Frames

    func scheduleFrame() {
        if frameRequested { return }
        // One frame in flight. skwasm would queue a second, but the user
        // would only ever see the last, a frame late.
        if WebSurface.frameInFlight {
            frameDeferred = true
            return
        }
        frameRequested = true
        starling_host_request_frame()
    }

    func beginFrame(milliseconds: Double) {
        frameRequested = false
        frameNumber += 1
        delegate.beginFrame(Int64(milliseconds * 1000), frameNumber)
        delegate.drawFrame()
    }

    func framePresented() {
        WebSurface.framePresented()
        WebAccessibility.framePresented()
        if frameDeferred {
            frameDeferred = false
            scheduleFrame()
        }
    }

    // MARK: Metrics

    /// `width` and `height` are CSS pixels, as the page measures them.
    func resize(width: Double, height: Double, ratio: Double) {
        devicePixelRatio = ratio
        WebView.devicePixelRatio = Float(ratio)
        let physicalWidth = (width * ratio).rounded()
        let physicalHeight = (height * ratio).rounded()
        // The implicit view, which an engine registers before its first
        // metrics; the canvas is view 0 on display 0.
        if !viewAdded {
            viewAdded = true
            delegate.addView(0, physicalWidth, physicalHeight, ratio, 0)
        }
        delegate.setViewportMetrics(
            0, physicalWidth, physicalHeight, ratio,
            0, 0, 0, 0,  // view padding
            0, 0, 0, 0,  // view insets
            0, 0, 0, 0,  // system gesture insets
            -1,  // touch slop: the framework's default
            0)
        scheduleFrame()
    }

    // MARK: Pointer

    // The framework expects the sequence an engine embedder produces — a
    // device is added before it hovers or goes down, and removed when it
    // leaves — where the DOM only reports what happened. This is the state
    // that fills the gap, per DOM pointerId.
    private struct Pointer {
        var down = false
        var x = 0.0, y = 0.0
        var identifier: Int64 = 0
    }
    private var pointers: [Int32: Pointer] = [:]
    private var nextPointerIdentifier: Int64 = 0

    enum PointerEvent: Int32 {
        case move = 0, down, up, leave, cancel
    }

    func pointer(
        _ event: PointerEvent, device: Int32, kind: PointerDeviceKind,
        x cssX: Double, y cssY: Double, buttons: Int32, milliseconds: Double
    ) {
        let x = cssX * devicePixelRatio
        let y = cssY * devicePixelRatio
        let time = Duration.microseconds(Int64(milliseconds * 1000))
        var packet: [PointerData] = []

        func emit(_ change: PointerChange, _ p: Pointer, dx: Double = 0, dy: Double = 0) {
            packet.append(
                PointerData(
                    timeStamp: time, change: change, kind: kind, device: Int64(device),
                    pointerIdentifier: p.identifier, physicalX: x, physicalY: y,
                    physicalDeltaX: dx, physicalDeltaY: dy,
                    buttons: Int64(buttons),
                    pressure: p.down ? 1 : 0, pressureMax: 1))
        }

        var p = pointers[device]
        if p == nil, event != .leave, event != .cancel {
            p = Pointer(x: x, y: y)
            emit(.add, p!)
        }
        guard var p else { return }

        switch event {
        case .move:
            emit(p.down ? .move : .hover, p, dx: x - p.x, dy: y - p.y)
        case .down:
            if !p.down {
                nextPointerIdentifier += 1
                p.identifier = nextPointerIdentifier
                p.down = true
                emit(.down, p)
            }
        case .up:
            if p.down {
                // `buttons` is already zero on the DOM's pointerup; the
                // framework reads the release from the change.
                emit(.up, p)
                p.down = false
            }
        case .leave, .cancel:
            if p.down {
                emit(.cancel, p)
                p.down = false
            }
            emit(.remove, p)
        }

        p.x = x
        p.y = y
        // A finger is gone once lifted; a mouse stays until it leaves.
        if event == .leave || event == .cancel {
            pointers[device] = nil
        } else if event == .up, kind == .touch {
            emit(.remove, p)
            pointers[device] = nil
        } else {
            pointers[device] = p
        }

        if !packet.isEmpty {
            delegate.dispatchPointerDataPacket(PointerDataPacket(data: packet))
        }
    }

    // MARK: Keys

    /// Whether the app used the key (a shortcut it acted on, text a field took).
    @discardableResult
    func key(
        type: Int32, physical: Int64, logical: Int64, character: String?, milliseconds: Double
    ) -> Bool {
        let types: [KeyEventType] = [.down, .up, .repeat]
        guard types.indices.contains(Int(type)) else { return false }
        let used = delegate.dispatchKeyData(
            KeyData(
                timeStamp: milliseconds / 1000, type: types[Int(type)],
                physical: physical, logical: logical, character: character,
                synthesized: false))
        // A field connected to the text-input plugin declines the characters
        // typed into it, for the plugin to insert, as the Mac's does. (The
        // page sends a character only without Ctrl or Cmd.)
        if !used, type != 1, let character, let plugin = TextInputChannel.plugin, plugin.isAttached,
           let scalar = character.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F {
            return plugin.commit(character)
        }
        return used
    }

    /// Text the browser composed — a phone's keyboard, an input method, a
    /// paste into the hidden field — delivered as typed characters: a
    /// down/up pair each, with no physical key (none was pressed) and the
    /// character's first scalar as the logical key, as the iOS host does.
    func text(_ text: String, milliseconds: Double) {
        // A connected field takes it whole, over the marked text if any.
        if let plugin = TextInputChannel.plugin, plugin.commit(text) { return }
        for character in text {
            let string = String(character)
            let logical = Int64(string.unicodeScalars.first?.value ?? 0)
            delegate.dispatchKeyData(
                KeyData(
                    timeStamp: milliseconds / 1000, type: .down,
                    physical: 0, logical: logical, character: string, synthesized: false))
            delegate.dispatchKeyData(
                KeyData(
                    timeStamp: milliseconds / 1000, type: .up,
                    physical: 0, logical: logical, character: nil, synthesized: false))
        }
    }

    func scroll(
        device: Int32, x cssX: Double, y cssY: Double, deltaX: Double, deltaY: Double,
        milliseconds: Double
    ) {
        let x = cssX * devicePixelRatio
        let y = cssY * devicePixelRatio
        var packet: [PointerData] = []
        let time = Duration.microseconds(Int64(milliseconds * 1000))
        if pointers[device] == nil {
            pointers[device] = Pointer(x: x, y: y)
            packet.append(
                PointerData(
                    timeStamp: time, change: .add, kind: .mouse, device: Int64(device),
                    physicalX: x, physicalY: y))
        }
        packet.append(
            PointerData(
                timeStamp: time, change: pointers[device]!.down ? .move : .hover,
                kind: .mouse, signalKind: .scroll, device: Int64(device),
                pointerIdentifier: pointers[device]!.identifier,
                physicalX: x, physicalY: y,
                scrollDeltaX: deltaX * devicePixelRatio,
                scrollDeltaY: deltaY * devicePixelRatio))
        delegate.dispatchPointerDataPacket(PointerDataPacket(data: packet))
    }
}

// MARK: - What the page calls

@_expose(wasm, "starling_resize")
@_cdecl("starling_resize")
func starlingResize(_ width: Double, _ height: Double, _ ratio: Double) {
    WebHost.shared.resize(width: width, height: height, ratio: ratio)
}

@_expose(wasm, "starling_begin_frame")
@_cdecl("starling_begin_frame")
func starlingBeginFrame(_ milliseconds: Double) {
    WebHost.shared.beginFrame(milliseconds: milliseconds)
}

@_expose(wasm, "starling_frame_presented")
@_cdecl("starling_frame_presented")
func starlingFramePresented() {
    WebHost.shared.framePresented()
}

/// `event` is WebHost.PointerEvent; `kind` is PointerDeviceKind's order
/// (0 touch, 1 mouse, 2 stylus); `buttons` is the DOM's bitmask, which is
/// also the framework's.
@_expose(wasm, "starling_pointer")
@_cdecl("starling_pointer")
func starlingPointer(
    _ event: Int32, _ device: Int32, _ kind: Int32, _ x: Double, _ y: Double,
    _ buttons: Int32, _ milliseconds: Double
) {
    guard let event = WebHost.PointerEvent(rawValue: event) else { return }
    let kinds: [PointerDeviceKind] = [.touch, .mouse, .stylus]
    WebHost.shared.pointer(
        event, device: device,
        kind: kinds.indices.contains(Int(kind)) ? kinds[Int(kind)] : .mouse,
        x: x, y: y, buttons: buttons, milliseconds: milliseconds)
}

/// `type` is 0 down, 1 up, 2 repeat; the ids are Flutter's physical and
/// logical key ids; `character` (UTF-8, in OUR memory) is what the key
/// types, empty when nothing.
@_expose(wasm, "starling_key")
@_cdecl("starling_key")
func starlingKey(
    _ type: Int32, _ physical: Int64, _ logical: Int64,
    _ character: UnsafePointer<UInt8>?, _ characterLength: Int32, _ milliseconds: Double
) -> Int32 {
    var text: String? = nil
    if let character, characterLength > 0 {
        text = String(
            decoding: UnsafeBufferPointer(start: character, count: Int(characterLength)),
            as: UTF8.self)
    }
    return WebHost.shared.key(
        type: type, physical: physical, logical: logical, character: text,
        milliseconds: milliseconds) ? 1 : 0
}

/// Composed text (UTF-8, in OUR memory) from the page's hidden text field.
@_expose(wasm, "starling_text")
@_cdecl("starling_text")
func starlingText(_ bytes: UnsafePointer<UInt8>?, _ count: Int32, _ milliseconds: Double) {
    guard let bytes, count > 0 else { return }
    WebHost.shared.text(
        String(decoding: UnsafeBufferPointer(start: bytes, count: Int(count)), as: UTF8.self),
        milliseconds: milliseconds)
}

/// The input method's marked text (UTF-8, in OUR memory; empty when the
/// composition was cancelled), with its cursor in UTF-16 units within it.
@_expose(wasm, "starling_compose")
@_cdecl("starling_compose")
func starlingCompose(_ bytes: UnsafePointer<UInt8>?, _ count: Int32, _ cursor: Int32) {
    let text = bytes.map { String(decoding: UnsafeBufferPointer(start: $0, count: Int(max(count, 0))), as: UTF8.self) } ?? ""
    TextInputChannel.plugin?.compose(text, cursor: Int(cursor))
}

@_expose(wasm, "starling_scroll")
@_cdecl("starling_scroll")
func starlingScroll(
    _ device: Int32, _ x: Double, _ y: Double, _ deltaX: Double, _ deltaY: Double,
    _ milliseconds: Double
) {
    WebHost.shared.scroll(
        device: device, x: x, y: y, deltaX: deltaX, deltaY: deltaY,
        milliseconds: milliseconds)
}

@_expose(wasm, "starling_timer_fired")
@_cdecl("starling_timer_fired")
func starlingTimerFired(_ id: Int32) {
    WebTimers.fire(id)
}

/// The page fetched a font and wrote it into an SkData in skwasm's memory.
/// `family` and `familyLength` name it (UTF-8, in OUR memory, from
/// starling_alloc); a length of 0 takes the name inside the font file.
@_expose(wasm, "starling_font_loaded")
@_cdecl("starling_font_loaded")
func starlingFontLoaded(_ data: sk_ptr, _ family: UnsafePointer<UInt8>?, _ familyLength: Int32)
    -> Int32
{
    let name = family.flatMap { pointer in
        familyLength > 0
            ? String(decoding: UnsafeBufferPointer(start: pointer, count: Int(familyLength)), as: UTF8.self)
            : nil
    }
    return WebFonts.register(data: data, family: name) ? 1 : 0
}

/// One face of a collection (or a plain file, `faceIndex` -1) the page wrote
/// into an SkData. Unlike `starling_font_loaded`, the SkData stays the
/// page's: it registers each face of a file from the one copy, then frees it.
@_expose(wasm, "starling_font_face_loaded")
@_cdecl("starling_font_face_loaded")
func starlingFontFaceLoaded(_ data: sk_ptr, _ family: UnsafePointer<UInt8>?, _ familyLength: Int32, _ faceIndex: Int32)
    -> Int32
{
    let name = family.flatMap { pointer in
        familyLength > 0
            ? String(decoding: UnsafeBufferPointer(start: pointer, count: Int(familyLength)), as: UTF8.self)
            : nil
    }
    return WebFonts.register(data: data, family: name, faceIndex: faceIndex >= 0 ? faceIndex : nil, keep: true) ? 1 : 0
}

/// Called between frames after a complete deferred family has arrived.
@_expose(wasm, "starling_fonts_changed")
@_cdecl("starling_fonts_changed")
func starlingFontsChanged() {
    SystemFontsNotifier.shared.notifyListeners()
    WebHost.shared.scheduleFrame()
}

/// The same, naming the families that arrived (UTF-8, newline between, in OUR memory), or none when it is not known
/// which: a text editor sets again only the paragraphs that use them, a slice a frame, instead of the whole document.
@_expose(wasm, "starling_fonts_changed_for")
@_cdecl("starling_fonts_changed_for")
func starlingFontsChangedFor(_ names: UnsafePointer<UInt8>?, _ length: Int32) {
    let families = names.flatMap { pointer in
        length > 0
            ? String(decoding: UnsafeBufferPointer(start: pointer, count: Int(length)), as: UTF8.self)
                .split(separator: "\n").map(String.init)
            : nil
    }
    SystemFontsNotifier.shared.notifyListeners(families: families)
    WebHost.shared.scheduleFrame()
}

/// The page decoded an image (or could not: `skImage` 0).
@_expose(wasm, "starling_image_decoded")
@_cdecl("starling_image_decoded")
func starlingImageDecoded(_ requestId: UInt32, _ skImage: sk_ptr, _ width: Int32, _ height: Int32) {
    WebImageDecoder.complete(requestId, skImage: skImage, width: width, height: height)
}

/// A family to try for glyphs the requested family lacks (UTF-8, in OUR
/// memory). skwasm's font provider does no per-glyph matching of its own;
/// the paragraph builder appends these to every style's family list and
/// skparagraph tries them in order, which is how Flutter web does it too.
@_expose(wasm, "starling_font_fallback")
@_cdecl("starling_font_fallback")
func starlingFontFallback(_ family: UnsafePointer<UInt8>?, _ familyLength: Int32) {
    guard let family, familyLength > 0 else { return }
    let name = String(
        decoding: UnsafeBufferPointer(start: family, count: Int(familyLength)), as: UTF8.self)
    if WebFonts.fallbackFamilies.contains(name) { return }
    // (The colour pictographs go first: DejaVu Sans draws some emoji as black outlines.)
    if name == "Noto Color Emoji Pictographs" { WebFonts.fallbackFamilies.insert(name, at: 0) } else { WebFonts.fallbackFamilies.append(name) }
}

/// The page's answer to starling_host_open_file. `bytes` came from
/// starling_alloc and is freed here.
@_expose(wasm, "starling_file_opened")
@_cdecl("starling_file_opened")
func starlingFileOpened(
    _ name: UnsafePointer<UInt8>?, _ nameLength: Int32,
    _ bytes: UnsafeMutableRawPointer?, _ byteCount: Int32, _ handle: UInt32
) {
    defer { bytes?.deallocate() }
    guard let name, nameLength > 0, let bytes, byteCount > 0 else {
        WebFiles.opened(nil)
        return
    }
    WebFiles.opened(
        WebFiles.Picked(
            name: String(decoding: UnsafeBufferPointer(start: name, count: Int(nameLength)), as: UTF8.self),
            data: Data(bytes: bytes, count: Int(byteCount)),
            handle: handle == 0 ? nil : Int(handle)))
}

/// The page's answer to starling_host_pick_place: the handle (0 when the
/// user cancelled) and the name given, in memory the page frees.
@_expose(wasm, "starling_place_picked")
@_cdecl("starling_place_picked")
func starlingPlacePicked(_ request: UInt32, _ handle: UInt32, _ name: UnsafePointer<UInt8>?, _ nameLength: Int32) {
    let text = name.map { String(decoding: UnsafeBufferPointer(start: $0, count: Int(nameLength)), as: UTF8.self) } ?? ""
    WebFiles.placePicked(request, handle: Int(handle), name: text)
}

/// The page's answer to starling_host_write_file: 1 written, 0 not.
@_expose(wasm, "starling_file_written")
@_cdecl("starling_file_written")
func starlingFileWritten(_ request: UInt32, _ ok: UInt32) {
    WebFiles.fileWritten(request, ok != 0)
}

/// Recent files: the names the page keeps, newest first, one per line (before the app starts).
@_expose(wasm, "starling_recent_names")
@_cdecl("starling_recent_names")
func starlingRecentNames(_ names: UnsafePointer<UInt8>?, _ length: Int32) {
    guard let names, length > 0 else { return }
    WebFiles.recentNames = String(decoding: UnsafeBufferPointer(start: names, count: Int(length)), as: UTF8.self)
        .split(separator: "\n").map(String.init)
}

/// The page's answer to starling_host_recent_open; both buffers are the page's to free. A byteCount of 0: gone.
/// `handle`: the file's handle when the page may write it back (0: none).
@_expose(wasm, "starling_recent_bytes")
@_cdecl("starling_recent_bytes")
func starlingRecentBytes(
    _ name: UnsafePointer<UInt8>?, _ nameLength: Int32,
    _ bytes: UnsafeRawPointer?, _ byteCount: Int32, _ handle: UInt32
) {
    guard let name, nameLength > 0 else { return }
    let text = String(decoding: UnsafeBufferPointer(start: name, count: Int(nameLength)), as: UTF8.self)
    WebFiles.recentOpened(text, bytes.flatMap { byteCount > 0 ? Data(bytes: $0, count: Int(byteCount)) : nil },
                          handle: handle == 0 ? nil : Int(handle))
}

/// Scratch memory in our heap for the page to write arguments into.
/// `starling.debug(kind)`: the app's answer to a debugging query, as
/// UTF-8 in OUR memory (`starling_alloc`ed; the page frees it) with the
/// length stored at `length`; null for a kind the app does not answer.
@_expose(wasm, "starling_debug")
@_cdecl("starling_debug")
func starlingDebug(
    _ kind: UnsafePointer<UInt8>?, _ kindLength: Int32, _ length: UnsafeMutablePointer<Int32>?
) -> UnsafeMutableRawPointer? {
    guard let kind, kindLength > 0, let query = hostDebugQuery,
          let answer = query(String(decoding: UnsafeBufferPointer(start: kind, count: Int(kindLength)), as: UTF8.self))
    else { return nil }
    var bytes = Array(answer.utf8)
    if bytes.isEmpty { bytes = [0] }
    let out = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 8)
    out.copyMemory(from: bytes, byteCount: bytes.count)
    length?.pointee = Int32(answer.utf8.count)
    return out
}

/// The page's tab was hidden or is closing (`visibilitychange`, `pagehide`).
@_expose(wasm, "starling_page_hidden")
@_cdecl("starling_page_hidden")
func starlingPageHidden() {
    hostPageHidden?()
}

@_expose(wasm, "starling_alloc")
@_cdecl("starling_alloc")
func starlingAlloc(_ byteCount: Int32) -> UnsafeMutableRawPointer? {
    UnsafeMutableRawPointer.allocate(byteCount: Int(max(byteCount, 1)), alignment: 8)
}

@_expose(wasm, "starling_free")
@_cdecl("starling_free")
func starlingFree(_ pointer: UnsafeMutableRawPointer?) {
    pointer?.deallocate()
}

/// Page-selected entry route, set before main, without emulating command-line args.
@_expose(wasm, "starling_initial_route")
@_cdecl("starling_initial_route")
func starlingInitialRoute(_ bytes: UnsafePointer<UInt8>?, _ count: Int32) {
    guard let bytes, count > 0 else { return }
    WebPlatform.defaultRouteName = String(decoding: UnsafeBufferPointer(start: bytes, count: Int(count)), as: UTF8.self)
}

/// A recovery copy a closed tab left ("id\nkind\nname" and the bytes), offered
/// before main, newest first; the page frees its transfer buffers.
@_expose(wasm, "starling_recovery_offer")
@_cdecl("starling_recovery_offer")
func starlingRecoveryOffer(_ meta: UnsafePointer<UInt8>?, _ metaCount: Int32,
                           _ bytes: UnsafeRawPointer?, _ count: Int32) {
    guard let meta, metaCount > 0, let bytes, count > 0 else { return }
    let fields = String(decoding: UnsafeBufferPointer(start: meta, count: Int(metaCount)), as: UTF8.self)
        .split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
    guard fields.count == 3 else { return }
    WebFiles.recoveryOffers.append(.init(id: fields[0], kind: fields[1], name: fields[2],
                                         data: Data(bytes: bytes, count: Int(count))))
}

/// Copy a named startup document; the page retains/frees its transfer buffers.
@_expose(wasm, "starling_startup_file")
@_cdecl("starling_startup_file")
func starlingStartupFile(_ name: UnsafePointer<UInt8>?, _ nameCount: Int32,
                        _ bytes: UnsafeRawPointer?, _ count: Int32) {
    guard let name, nameCount > 0, let bytes, count > 0 else { return }
    let key = String(decoding: UnsafeBufferPointer(start: name, count: Int(nameCount)), as: UTF8.self)
    WebFiles.startupFiles[key] = Data(bytes: bytes, count: Int(count))
}
