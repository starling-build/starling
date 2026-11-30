/// `Character ==` for a one-scalar literal, without the string comparison's normalising path.
///
/// Swift compares two Characters by canonical equivalence: a CJK or punctuation character against a different literal
/// takes the slow path (decode both, look up normalisation data) every time, and the per-character rules ask that
/// dozens of times per character (8% of a Chinese document's layout). Two different single scalars that are both their
/// own NFC form are never equivalent, so for those a scalar compare gives the same answer; any other case (a character
/// of several scalars, or a scalar NFC changes: U+2000, U+2126, the CJK compatibility ideographs ...) asks `==` as before.
extension Character {
    @inline(__always)
    static func _nfcStableScalar(_ w: UInt32) -> Bool {
        // (Every scalar of the Basic Multilingual Plane that NFC maps to something else lies outside these ranges:
        // 0340-0387, 0958-1FFD, 2000-2001, 2126-212B, 2329-232A, 2ADC, F900-FB4E. Unicode 16.)
        w < 0x340 || (w >= 0x388 && w < 0x958) || (w >= 0x2002 && w < 0x2126) || (w >= 0x212C && w < 0x2329)
            || (w >= 0x232B && w < 0x2ADC) || (w >= 0x2ADD && w < 0xF900) || (w >= 0xFB4F && w < 0x1_0000)
    }

    /// Not a scalar value: what `_oneScalar` gives a character of several scalars (or none).
    static let _noScalar: UInt32 = 0xFFFF_FFFF

    /// The character's one scalar, or `_noScalar` when it has several (or is nil).
    /// (Decoded from the UTF-8 by hand: `unicodeScalars.first` validates an index on every call.)
    @inline(__always)
    static func _oneScalar(_ c: Character?) -> UInt32 {
        guard let c else { return _noScalar }
        var it = c.utf8.makeIterator()
        guard let b0 = it.next() else { return _noScalar }
        var w = UInt32(b0)
        if b0 >= 0x80 {
            let n = b0 >= 0xF0 ? 3 : b0 >= 0xE0 ? 2 : 1
            w = b0 >= 0xF0 ? w & 0x07 : b0 >= 0xE0 ? w & 0x0F : w & 0x1F
            for _ in 0..<n {
                guard let b = it.next() else { return _noScalar }
                w = w << 6 | UInt32(b & 0x3F)
            }
        }
        return it.next() == nil ? w : _noScalar
    }

    /// Whether `c`, whose `_oneScalar` is `w`, is `u` (as `c == Character(u)`; nil is not).
    @inline(__always)
    static func _scalarIs(_ w: UInt32, _ c: Character?, _ u: Unicode.Scalar) -> Bool {
        let v = u.value
        if w == v { return true }
        // (`_noScalar` is not NFC-stable, so a character of several scalars asks `==`.)
        if _nfcStableScalar(w), _nfcStableScalar(v) { return false }
        guard let c else { return false }
        return c == Character(u)
    }

    /// Whether this character is `u` (as `self == Character(u)`).
    @inline(__always)
    func isScalar(_ u: Unicode.Scalar) -> Bool {
        Character._scalarIs(Character._oneScalar(self), self, u)
    }
}

extension Optional where Wrapped == Character {
    /// Whether this is a character and it is `u` (as `self == Character(u)`: nil is not).
    @inline(__always)
    func isScalar(_ u: Unicode.Scalar) -> Bool {
        guard let c = self else { return false }
        return c.isScalar(u)
    }
}

extension Unicode.Scalar {
    /// `self == u`, spelled as the Character test is.
    @inline(__always)
    func isScalar(_ u: Unicode.Scalar) -> Bool { self == u }
}
