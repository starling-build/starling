import Foundation
import OfficeText

/// Word's Restrict Editing password (ECMA-376 Part 1, 17.15.1.29 `documentProtection`): the password's 32-bit legacy key,
/// written as eight hex digits low byte first, is hashed with a random salt and spun 100,000 times with SHA-512.
enum WordProtection {
    static let initialCode: [UInt16] = [0xE1F0, 0x1D0F, 0xCC9C, 0x84C0, 0x110C, 0x0E10, 0xF1CE, 0x313E,
                                        0x1872, 0xE139, 0xD40F, 0x84F9, 0x280C, 0xA96A, 0x4EC3]
    static let encryptionMatrix: [[UInt16]] = [
        [0xAEFC, 0x4DD9, 0x9BB2, 0x2745, 0x4E8A, 0x9D14, 0x2A09], [0x7B61, 0xF6C2, 0xFDA5, 0xEB6B, 0xC6F7, 0x9DCF, 0x2BBF],
        [0x4563, 0x8AC6, 0x05AD, 0x0B5A, 0x16B4, 0x2D68, 0x5AD0], [0x0375, 0x06EA, 0x0DD4, 0x1BA8, 0x3750, 0x6EA0, 0xDD40],
        [0xD849, 0xA0B3, 0x5147, 0xA28E, 0x553D, 0xAA7A, 0x44D5], [0x6F45, 0xDE8A, 0xAD35, 0x4A4B, 0x9496, 0x390D, 0x721A],
        [0xEB23, 0xC667, 0x9CEF, 0x29FF, 0x53FE, 0xA7FC, 0x5FD9], [0x47D3, 0x8FA6, 0x0F6D, 0x1EDA, 0x3DB4, 0x7B68, 0xF6D0],
        [0xB861, 0x60E3, 0xC1C6, 0x93AD, 0x377B, 0x6EF6, 0xDDEC], [0x45A0, 0x8B40, 0x06A1, 0x0D42, 0x1A84, 0x3508, 0x6A10],
        [0xAA51, 0x4483, 0x8906, 0x022D, 0x045A, 0x08B4, 0x1168], [0x76B4, 0xED68, 0xCAF1, 0x85C3, 0x1BA7, 0x374E, 0x6E9C],
        [0x3730, 0x6E60, 0xDCC0, 0xA9A1, 0x4363, 0x86C6, 0x1DAD], [0x3331, 0x6662, 0xCCC4, 0x89A9, 0x0373, 0x06E6, 0x0DCC],
        [0x1021, 0x2042, 0x4084, 0x8108, 0x1231, 0x2462, 0x48C4],
    ]

    /// The legacy 32-bit key of a password (0 for none): high word from the matrix, low word Word 95's rotating hash.
    static func legacyKey(_ password: String) -> UInt32 {
        let bytes: [UInt8] = password.utf16.prefix(15).map { c in
            let low = UInt8(c & 0xFF)
            return low != 0 ? low : UInt8(c >> 8)
        }
        guard !bytes.isEmpty else { return 0 }
        var high = initialCode[bytes.count - 1]
        for (i, b) in bytes.enumerated() {
            let row = encryptionMatrix[15 - bytes.count + i]
            for bit in 0 ..< 7 where b & (1 << bit) != 0 { high ^= row[bit] }
        }
        func rotl15(_ v: UInt16) -> UInt16 { ((v & 0x4000) != 0 ? 1 : 0) | ((v << 1) & 0x7FFF) }
        var low: UInt16 = 0
        for b in bytes.reversed() { low = rotl15(low) ^ UInt16(b) }
        low = rotl15(low) ^ UInt16(bytes.count) ^ 0xCE4B
        return UInt32(high) << 16 | UInt32(low)
    }

    /// The key as Word hashes it: its four bytes low first, two uppercase hex digits each ("Example" is "7EEDCE64").
    static func keyText(_ password: String) -> String {
        let k = legacyKey(password)
        let digits = Array("0123456789ABCDEF")
        return (0 ..< 4).map { i -> String in
            let b = Int((k >> (8 * UInt32(i))) & 0xFF)
            return String([digits[b >> 4], digits[b & 15]])
        }.joined()
    }

    static func hash(_ password: String, salt: [UInt8], spin: Int, sha1: Bool = false) -> String {
        guard sha1 else { return ProtectionPassword.sha512(keyText(password), salt: salt, spin: spin) }
        var h = SHA1.hash(salt + keyText(password).utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        for i in 0 ..< max(0, spin) {
            let n = UInt32(i)
            h = SHA1.hash(h + [UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8(n >> 24)])
        }
        return Data(h).base64EncodedString()
    }

    /// The `w:documentProtection` element Word writes for `kind`, with the password's hash when there is one.
    static func element(kind: String, password: String, salt: [UInt8]? = nil) -> String {
        var e = "<w:documentProtection w:edit=\"\(kind)\" w:enforcement=\"1\""
        if !password.isEmpty {
            let salt = salt ?? (0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) }
            e += " w:cryptProviderType=\"rsaAES\" w:cryptAlgorithmClass=\"hash\" w:cryptAlgorithmType=\"typeAny\""
                + " w:cryptAlgorithmSid=\"14\" w:cryptSpinCount=\"100000\""
                + " w:hash=\"\(hash(password, salt: salt, spin: 100_000))\" w:salt=\"\(Data(salt).base64EncodedString())\""
        }
        return e + "/>"
    }

    /// Whether the element asks for a password.
    static func hasPassword(_ element: String) -> Bool {
        RichDocument.protectionAttribute(element, "w:hash") != nil || RichDocument.protectionAttribute(element, "w:hashValue") != nil
    }

    /// Whether `password` stops the element's protection. Both spellings: Word's `w:hash`/`w:salt` with a crypt
    /// algorithm id (4 SHA-1, 14 SHA-512) and the strict `w:hashValue`/`w:saltValue` with an algorithm name.
    static func accepts(_ element: String, _ password: String) -> Bool {
        func a(_ n: String) -> String? { RichDocument.protectionAttribute(element, n) }
        let strict = a("w:hashValue") != nil
        guard let want = a(strict ? "w:hashValue" : "w:hash") else { return true }
        guard let salt = a(strict ? "w:saltValue" : "w:salt").flatMap({ Data(base64Encoded: $0) }) else { return false }
        let spin = Int(a(strict ? "w:spinCount" : "w:cryptSpinCount") ?? "") ?? 100_000
        let sha1 = strict ? a("w:algorithmName") == "SHA-1" : a("w:cryptAlgorithmSid") == "4"
        return hash(password, salt: [UInt8](salt), spin: spin, sha1: sha1) == want
    }
}
