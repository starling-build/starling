import XCTest
@testable import OfficeText

/// `isScalar` answers exactly as `Character ==` does, including the characters Unicode counts equal to another one
/// (U+2000 is U+2002, the Ohm sign is Omega, e + combining acute is é) and characters of several scalars.
final class CharacterScalarTests: XCTestCase {
    func testTheFastTestAgreesWithCharacterEquality() {
        let literals: [Unicode.Scalar] = ["(", " ", "\u{A0}", "°", "é", "\u{3A9}", "\u{2002}", "\u{2003}", "\u{201C}", "\u{201D}",
                                          "\u{2019}", "\u{3001}", "\u{3002}", "\u{3000}", "％", "\u{2126}", "\u{F900}", "\u{8C48}",
                                          "\u{1F600}", "\u{2329}", "\u{3008}"]
        var chars: [Character] = ["e\u{301}", "\u{1F1EF}\u{1F1F5}", "\r\n", "\u{0915}\u{094D}"]
        for v in Array(0x20..<0x3A0) + Array(0x2000..<0x2140) + Array(0x2320..<0x2330) + Array(0x3000..<0x3010)
            + [0x8C48, 0xF900, 0xFF05, 0x1F600, 0x2F800] {
            if let u = Unicode.Scalar(v) { chars.append(Character(u)) }
        }
        for c in chars {
            for u in literals {
                XCTAssertEqual(c.isScalar(u), c == Character(u), "U+\(String(u.value, radix: 16)) against \(c.unicodeScalars.map { $0.value })")
            }
        }
        let none: Character? = nil
        XCTAssertFalse(none.isScalar("("))
        XCTAssertTrue(Character?("\u{2000}").isScalar("\u{2002}"))
        XCTAssertTrue(Character("\u{2126}").isScalar("\u{3A9}"))
        XCTAssertTrue(Character("e\u{301}").isScalar("é"))
        // The scalar decoded once (`_oneScalar`) answers as the character does, for every literal.
        for c in chars + ["\u{AD}"] {
            let w = Character._oneScalar(c)
            XCTAssertEqual(w == Character._noScalar, c.unicodeScalars.count != 1)
            for u in literals + ["\u{AD}"] { XCTAssertEqual(Character._scalarIs(w, c, u), c == Character(u)) }
        }
        XCTAssertEqual(Character._oneScalar(nil), Character._noScalar)
        XCTAssertFalse(Character._scalarIs(Character._noScalar, nil, "("))
    }
}
