// The Mac's spelling checker behind the SDK's RichSpellChecker: one
// NSSpellChecker document tag for the app, the checker's own language
// (asking with no language identifies it per string and misses short
// ones), and a version that moves when the user ignores or learns a word.

import Flutter
import OfficeText
import Foundation
#if canImport(OfficeUIKit)
import OfficeUIKit

/// The iPad's checker (UITextChecker, in OfficeUIKit) behind the SDK's RichSpellChecker.
final class UIKitSpellChecker: RichSpellChecker {
    private let _checker = OfficeTextChecker()
    var version: Int { _checker.version }
    func misspelledRanges(in text: String) -> [Range<Int>] { _checker.misspelledRanges(in: text) }
    func misspelledRanges(in text: String, language: String?) -> [Range<Int>] { _checker.misspelledRanges(in: text, language: language) }
    func suggestions(for word: String) -> [String] { _checker.suggestions(for: word) }
    func ignore(_ word: String) { _checker.ignore(word) }
    func learn(_ word: String) { _checker.learn(word) }
}
#endif

/// The platform's spelling checker; nil where there is none.
func makeSpellChecker() -> RichSpellChecker? {
    #if canImport(AppKit)
    return CocoaSpellChecker()
    #elseif canImport(OfficeUIKit)
    return UIKitSpellChecker()
    #else
    return nil
    #endif
}

#if canImport(AppKit)
import AppKit

final class CocoaSpellChecker: RichSpellChecker {
    private let _checker: NSSpellChecker
    private let _tag: Int
    private let _language: String
    private(set) var version = 0

    init() {
        // NSSpellChecker.shared blocks without an application to talk to
        // the spelling service for; the app has one, a test may not.
        _ = NSApplication.shared
        _checker = NSSpellChecker.shared
        _tag = NSSpellChecker.uniqueSpellDocumentTag()
        _language = _checker.language()
    }

    func misspelledRanges(in text: String) -> [Range<Int>] { _ranges(text, _language) }

    /// `text` in the document's language for it (Review > Language): none when the Mac has no dictionary for it.
    func misspelledRanges(in text: String, language: String?) -> [Range<Int>] {
        guard let language else { return _ranges(text, _language) }
        let t = language.replacingOccurrences(of: "-", with: "_"), all = _checker.availableLanguages
        let code = String(t.prefix(while: { $0 != "_" })).lowercased()
        guard let found = all.first(where: { $0.caseInsensitiveCompare(t) == .orderedSame })
                ?? all.first(where: { $0.lowercased() == code || $0.lowercased().hasPrefix(code + "_") }) else { return [] }
        return _ranges(text, found)
    }

    private func _ranges(_ text: String, _ language: String) -> [Range<Int>] {
        let ns = text as NSString
        var out: [Range<Int>] = []
        var at = 0
        while at < ns.length {
            var count = 0
            let r = _checker.checkSpelling(of: text, startingAt: at, language: language, wrap: false,
                                           inSpellDocumentWithTag: _tag, wordCount: &count)
            if r.location == NSNotFound || r.length == 0 { break }
            out.append(r.location ..< r.location + r.length)
            at = r.location + r.length
        }
        return out
    }

    func suggestions(for word: String) -> [String] {
        _checker.guesses(forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word,
                         language: _language, inSpellDocumentWithTag: _tag) ?? []
    }

    func ignore(_ word: String) {
        _checker.ignoreWord(word, inSpellDocumentWithTag: _tag)
        version += 1
    }

    func learn(_ word: String) {
        _checker.learnWord(word)
        version += 1
    }
}
#endif
