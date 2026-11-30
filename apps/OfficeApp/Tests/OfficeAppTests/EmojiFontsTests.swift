// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp
@testable import OfficeText

/// The colour emoji where CoreText is the font manager (macOS and iOS): the bundled Noto faces are CBDT bitmaps it cannot read
/// ("could not load Noto Color Emoji Pictographs" on every run of the 0.5.0 macOS app), so they are not registered and
/// Apple Color Emoji, the system's, heads the fallback, as it has on iOS.
final class EmojiFontsTests: XCTestCase {
    #if os(macOS) || os(iOS)
    func testTheBundledCBDTFacesAreLeftToTheSystem() {
        XCTAssertTrue(OfficeFonts.leavesToSystem(script: "emoji"))
        XCTAssertFalse(OfficeFonts.leavesToSystem(script: "han"), "only the colour emoji are skipped")
        XCTAssertEqual(OfficeFonts.emojiPictographs, "Apple Color Emoji")
    }

    func testAppleColorEmojiHeadsTheFallbackAndNamesBothEmojiFamilies() {
        _ = OfficeFonts.register()
        XCTAssertEqual(RichTextTheme.glyphFallback.first, "Apple Color Emoji")
        XCTAssertFalse(RichTextTheme.glyphFallback.contains("Noto Color Emoji Pictographs"), "\(RichTextTheme.glyphFallback)")
        XCTAssertEqual(RichLayout.emojiPictographFamily, "Apple Color Emoji")
        XCTAssertEqual(RichLayout.emojiVariationFamily, "Apple Color Emoji")
    }
    #else
    func testTheBundledFacesAreStillRegisteredWhereCoreTextIsNotInPlay() {
        XCTAssertFalse(OfficeFonts.leavesToSystem(script: "emoji"))
        XCTAssertEqual(OfficeFonts.emojiPictographs, "Noto Color Emoji Pictographs")
    }
    #endif
}
