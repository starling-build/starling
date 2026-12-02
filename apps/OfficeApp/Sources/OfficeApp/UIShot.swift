#if !os(WASI)
import Foundation
import Flutter
import FlutterSwiftBridge
import OfficeText

/// W-AGENT-2: a screenshot of the app's own UI with no window, for docs. The real shell (Writer, Sheets or Slides,
/// ribbon and all) is built in a headless `WidgetTester`, driven by a list of steps (taps, typing, keys) as a person
/// would, then painted to PNG, whole or cropped to one widget. `OfficeApp --ui-shot <spec.json> <out.png>` and the
/// agent op `uishot` both run it. The spec:
///
///     {"app": "writer", "width": 1280, "height": 800, "scale": 1, "dark": false, "open": "a.docx",
///      "steps": [{"tap": "Insert"}, {"tip": "Table"}, {"id": "some-key"}, {"type": "abc"}, {"press": "escape"},
///                {"at": [x, y]}],
///      "crop": "widget-id" | [x, y, w, h]}
enum UIShot {
    struct Failure: Error { let message: String }

    static let keys: [String: WidgetTester.Key] = [
        "enter": .enter, "escape": .escape, "tab": .tab, "backspace": .backspace, "f6": .f6, "space": .space,
        "alt": .alt, "left": .left, "right": .right, "up": .up, "down": .down,
    ]

    static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    /// Frames until a Writer page has finished opening (its file is read, then laid out a slice a frame): a shot taken
    /// sooner shows "Opening… 83%" instead of the document. Each slice's repaint is posted on the main queue, so the
    /// loop runs it between frames. At most 3,000 frames, so a page that never settles still
    /// gives a shot.
    static func settle(_ ui: WidgetTester) {
        for _ in 0 ..< 3000 {
            guard let editor = ui.state(RichEditableState.self), editor.busyOpening else { break }
            // (Each slice asks for the next one's repaint on the main queue, which no window drains here.)
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
            ui.pump()
        }
        flush(ui)
    }

    /// Runs what the last frames left on the main queue and waits for the pictures they asked for, so a shot shows
    /// what a window would a moment later: the status bar's page count is posted on the main queue after a layout
    /// (it said "Page 1 of 1" without this), and a picture is a grey box until its decode arrives (at most 8 s, as
    /// a PDF export waits).
    static func flush(_ ui: WidgetTester) {
        let deadline = Date().addingTimeInterval(8)
        var quiet = 0
        while quiet < 3, Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            var pending = WriterMetafiles.hasPendingImages || WriterGroups.hasPendingImages
            for editor in ui.elements().compactMap({ ($0 as? StatefulElement)?.state as? RichEditableState }) {
                editor.applyDecodedPictures()
                pending = pending || editor.hasPendingPictures
            }
            ui.pump()
            quiet = pending ? 0 : quiet + 1
        }
    }

    /// `--open-bench <writer|sheets|slides> [file] [runs]`: how long a window takes to open (T-OPEN-1). Mounts the shell in a
    /// headless window, pumps frames until the document has finished opening, and prints the first (cold) run and the
    /// median of the rest (warm), in milliseconds: `mount` is the shell's first frames, `open` is the rest until settled.
    static func openBench(_ app: String, file: String?, runs: Int) -> String {
        func once() -> (mount: Double, open: Double) {
            func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
            let t0 = now()
            let theme = OfficeAppearance.theme(.light)
            let home: Widget
            switch app {
            case "sheets": home = SheetsShell(initialPath: file, onSwitch: { _, _ in })
            case "slides": home = SlidesShell(initialPath: file, startBlank: file == nil, onSwitch: { _, _ in })
            default: home = OfficeShell(initialPath: file, startBlank: file == nil)
            }
            let ui = WidgetTester(FluentApp(theme: theme, home: home, title: "Starling Office"), size: Size(1280, 800))
            ui.pump()
            let t1 = now()
            // The longest single frame while the document opens is how long the window stops answering.
            var longest = 0.0, frames = 0
            for _ in 0 ..< 3000 {
                guard let editor = ui.state(RichEditableState.self), editor.busyOpening else { break }
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002))
                let f0 = now(); ui.pump(); frames += 1
                longest = max(longest, Double(now() - f0) / 1e6)
            }
            if ProcessInfo.processInfo.environment["OPEN_BENCH_FRAMES"] != nil { print("open-bench: \(frames) frames, longest \(Int(longest)) ms") }
            settle(ui)
            let t2 = now()
            ui.dispose()
            return (Double(t1 - t0) / 1e6, Double(t2 - t1) / 1e6)
        }
        let cold = once()
        var warm: [(mount: Double, open: Double)] = []
        for _ in 0 ..< max(runs - 1, 0) { warm.append(once()) }
        func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        func f(_ x: Double) -> String { String(Int(x.rounded())) }
        return "open-bench \(app) \(file ?? "blank"): cold mount \(f(cold.mount)) ms, open \(f(cold.open)) ms; warm (median of \(warm.count)) mount \(f(median(warm.map(\.mount)))) ms, open \(f(median(warm.map(\.open)))) ms"
    }

    /// The PNG the spec describes.
    /// `inspect` sees the settled window just before it is painted (tests).
    static func shoot(_ spec: [String: Any], inspect: ((WidgetTester) -> Void)? = nil) throws -> Data {
        let app = ((spec["app"] as? String) ?? "writer").lowercased()
        let width = number(spec["width"]) ?? 1280, height = number(spec["height"]) ?? 800
        let scale = number(spec["scale"]) ?? 1
        guard (200 ... 4000).contains(width), (150 ... 4000).contains(height) else { throw Failure(message: "width and height are 200...4000 and 150...4000") }
        guard (0.25 ... 4).contains(scale) else { throw Failure(message: "scale is 0.25...4") }
        let open = spec["open"] as? String
        if let open, !FileManager.default.fileExists(atPath: open) { throw Failure(message: "no file \(open)") }
        let home: Widget
        switch app {
        case "writer", "word", "document": home = OfficeShell(initialPath: open, startBlank: open == nil)
        case "sheets", "excel", "workbook": home = SheetsShell(initialPath: open, onSwitch: { _, _ in })
        case "slides", "powerpoint", "presentation": home = SlidesShell(initialPath: open, startBlank: open == nil, onSwitch: { _, _ in })
        default: throw Failure(message: "app is writer, sheets or slides")
        }
        let dark = spec["dark"] as? Bool ?? false
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(dark ? .dark : .light), home: home, title: "Starling Office"),
                              size: Size(width, height))
        defer { ui.dispose() }
        settle(ui)
        for (k, step) in ((spec["steps"] as? [[String: Any]]) ?? []).enumerated() {
            let n = k + 1
            if let label = step["tap"] as? String {
                guard ui.tap(text: label) else { throw Failure(message: "step \(n): no control labelled \"\(label)\" on screen") }
            } else if let tip = step["tip"] as? String {
                guard ui.tap(tip: tip) else { throw Failure(message: "step \(n): no control with the tooltip \"\(tip)\"") }
            } else if let id = step["id"] as? String {
                guard ui.tap(id: id) else { throw Failure(message: "step \(n): no widget keyed \"\(id)\"") }
            } else if let text = step["type"] as? String {
                ui.type(text)
            } else if let name = step["press"] as? String {
                guard let key = keys[name.lowercased()] else { throw Failure(message: "step \(n): press is one of \(keys.keys.sorted().joined(separator: ", "))") }
                ui.press(key)
            } else if let secs = number(step["hold"] as Any) {
                // Keep the window alive and answering for a while, so an agent can connect to its socket and edit it.
                let until = Date().addingTimeInterval(secs)
                while Date() < until { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)); ui.pump() }
            } else if let at = step["at"] as? [Any], at.count == 2, let x = number(at[0]), let y = number(at[1]) {
                ui.tap(at: Offset(x, y))
            } else {
                throw Failure(message: "step \(n) is one of tap, tip, id, type, press, at, hold")
            }
            ui.pump()
            settle(ui)
        }
        var crop: Rect? = nil
        if let id = spec["crop"] as? String {
            guard let r = ui.rect(id: id) else { throw Failure(message: "crop: no widget keyed \"\(id)\"") }
            crop = r
        } else if let box = spec["crop"] as? [Any] {
            let v = box.compactMap(number)
            guard v.count == 4, v[2] > 0, v[3] > 0 else { throw Failure(message: "crop is a widget id or [x, y, width, height]") }
            crop = Rect.fromLTWH(v[0], v[1], v[2], v[3])
        }
        if let c = crop {
            // (Kept inside the window: what lies outside it was never painted.)
            let l = max(0, c.left), t = max(0, c.top), r = min(width, c.right), b = min(height, c.bottom)
            guard r > l, b > t else { throw Failure(message: "crop lies outside the window") }
            crop = Rect.fromLTRB(l, t, r, b)
        }
        inspect?(ui)
        guard let png = ui.png(scale: scale, crop: crop) else { throw Failure(message: "the UI did not paint") }
        return png
    }
}
#endif
