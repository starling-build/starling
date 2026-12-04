// Which character scripts a page's text uses, so the page can fetch the font
// files that are their glyph fallback (docs/plans/web-lazy-fonts.md). Named
// families already load by request_font; this is for characters in a run whose
// family names no face for them (Chinese text in Calibri).

public enum ScriptFonts {
    private nonisolated(unsafe) static var requested: Set<String> = []

    /// The script (Resources/fonts/fonts.tsv's names) a scalar needs a face for,
    /// or nil when the page's eager faces cover it (Latin, Greek, Cyrillic).
    /// Han is taken as Simplified Chinese (cjk-sc), kana as Japanese, Hangul as
    /// Korean: the first face whose file serves the whole CJK block.
    static func script(of value: UInt32) -> String? {
        switch value {
        case 0x0590 ... 0x05FF, 0xFB1D ... 0xFB4F: return "hebrew"
        case 0x0600 ... 0x06FF, 0x0750 ... 0x077F, 0x08A0 ... 0x08FF, 0xFB50 ... 0xFDFF, 0xFE70 ... 0xFEFF: return "arabic"
        case 0x0900 ... 0x097F: return "devanagari"
        case 0x0E00 ... 0x0E7F: return "thai"
        case 0x1800 ... 0x18AF: return "mongolian"
        case 0x1100 ... 0x11FF, 0x3130 ... 0x318F, 0xAC00 ... 0xD7AF: return "cjk-kr"
        case 0x3040 ... 0x30FF, 0x31F0 ... 0x31FF: return "cjk-jp"
        case 0x2E80 ... 0x2FDF, 0x3100 ... 0x312F, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xF900 ... 0xFAFF,
             0xFF00 ... 0xFFEF, 0x20000 ... 0x2FA1F: return "cjk-sc"
        case 0x1F000 ... 0x1FAFF, 0xFE0F: return "emoji"   // (U+FE0F: the text-style emoji before it is drawn in colour)
        // The BMP characters whose Emoji_Presentation is Yes (✅ ⭐ ⌚ ...): the same colour face.
        case 0x231A ... 0x231B, 0x23E9 ... 0x23EC, 0x23F0, 0x23F3, 0x2614 ... 0x2615,
             0x2648 ... 0x2653, 0x267F, 0x2693, 0x26A1, 0x26BD ... 0x26BE,
             0x26C4 ... 0x26C5, 0x26CE, 0x26D4, 0x26EA, 0x26F2 ... 0x26F3, 0x26F5, 0x26FA, 0x26FD,
             0x2705, 0x270A ... 0x270B, 0x2728, 0x274C, 0x274E, 0x2753 ... 0x2755, 0x2757,
             0x2795 ... 0x2797, 0x27B0, 0x27BF, 0x2B50, 0x2B55: return "emoji"
        default: return nil
        }
    }

    private nonisolated(unsafe) static var asked: Set<UInt32> = []

    /// A character a text face may lack: Latin beyond Latin-1 to Armenian,
    /// phonetics, symbols. A page that left faces to be fetched (a site post:
    /// DejaVu Sans, the whole of a face cut to the site's characters) is told
    /// which one it is; any other page has them and ignores this.
    static func mayLack(_ value: UInt32) -> Bool {
        switch value {
        case 0x2010 ... 0x2027, 0x2030 ... 0x203A, 0x20AC, 0x2122: return false  // (everyday punctuation)
        case 0x0100 ... 0x058F, 0x1D00 ... 0x2BFF: return true
        default: return false
        }
    }

    private static func ask(_ name: String) {
        let bytes = Array(name.utf8)
        bytes.withUnsafeBytes { starling_host_request_script($0.baseAddress, UInt32($0.count)) }
    }

    /// Asks the page, once per script, for the file(s) behind any script in `text`.
    public static func request(for text: String) {
        // (ASCII is nearly all of it; skip the scan.)
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return }
        for scalar in text.unicodeScalars {
            if mayLack(scalar.value), asked.insert(scalar.value).inserted { ask("char:" + String(scalar.value, radix: 16)) }
            guard scalar.value >= 0x0590, let name = script(of: scalar.value), requested.insert(name).inserted else { continue }
            ask(name)
        }
    }

    /// Whether a script's files are still downloading (the page answers).
    static func pending(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        return bytes.withUnsafeBytes { starling_host_script_pending($0.baseAddress, UInt32($0.count)) } != 0
    }

    /// Whether one character of a script still has no glyph: the script is
    /// downloading and the page's small first-paint face lacks it too.
    static func glyphPending(_ name: String, _ value: UInt32) -> Bool {
        let bytes = Array(name.utf8)
        return bytes.withUnsafeBytes { starling_host_glyph_pending($0.baseAddress, UInt32($0.count), value) } != 0
    }

    /// Whether any font the page was asked for (a family by name, or a
    /// script's fallback) is still downloading. A request counts from the
    /// moment layout makes it, so an export that has just laid its text out
    /// can ask this, wait, and lay out again in the faces that arrived.
    public static var anyPending: Bool { starling_host_fonts_pending() != 0 }

    /// `text` cut into (substring, hidden) pieces: hidden pieces are the
    /// characters whose script is still downloading, drawn transparent rather
    /// than as boxes, unless the first-paint face (a small cut of the CJK face
    /// the page fetches first) has them. Nil when nothing needs hiding.
    static func hiddenRuns(in text: String) -> [(String, Bool)]? {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return nil }
        var cache: [String: Bool] = [:]
        var glyphs: [UInt32: Bool] = [:]
        var pieces: [(String, Bool)] = []
        var current = String.UnicodeScalarView()
        var currentHidden = false
        var any = false
        for scalar in text.unicodeScalars {
            var hidden = false
            if scalar.value >= 0x0590, let name = script(of: scalar.value) {
                if cache[name] == nil { cache[name] = pending(name) }
                if cache[name]! {
                    if glyphs[scalar.value] == nil { glyphs[scalar.value] = glyphPending(name, scalar.value) }
                    hidden = glyphs[scalar.value]!
                }
            }
            if hidden != currentHidden, !current.isEmpty {
                pieces.append((String(current), currentHidden))
                current = String.UnicodeScalarView()
            }
            currentHidden = hidden
            any = any || hidden
            current.append(scalar)
        }
        if !current.isEmpty { pieces.append((String(current), currentHidden)) }
        return any ? pieces : nil
    }
}
