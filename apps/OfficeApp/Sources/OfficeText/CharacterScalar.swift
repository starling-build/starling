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

    /// Whether this character is `u` (as `self == Character(u)`).
    @inline(__always)
    func isScalar(_ u: Unicode.Scalar) -> Bool {
        let v = u.value
        // (The one scalar, decoded from the UTF-8 by hand: `unicodeScalars.first` validates an index on every call.)
        var it = utf8.makeIterator()
        if let b0 = it.next() {
            var w = UInt32(b0)
            var ok = true
            if b0 >= 0x80 {
                let n = b0 >= 0xF0 ? 3 : b0 >= 0xE0 ? 2 : 1
                w = b0 >= 0xF0 ? w & 0x07 : b0 >= 0xE0 ? w & 0x0F : w & 0x1F
                for _ in 0..<n {
                    guard let b = it.next() else { ok = false; break }
                    w = w << 6 | UInt32(b & 0x3F)
                }
            }
            if ok, it.next() == nil {
                if w == v { return true }
                if Character._nfcStableScalar(w), Character._nfcStableScalar(v) { return false }
            }
        }
        return self == Character(u)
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
