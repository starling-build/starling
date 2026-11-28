import Foundation

/// A baseline JPEG (JFIF) encoder: YCbCr with 2x2 subsampled chroma, the standard (ITU T.81 Annex K) quantisation
/// tables scaled by the IJG quality, and the standard Huffman tables. Compress Pictures re-saves a photo with it, at
/// the quality the photo was saved at (`SlideTextCache.jpegQuality`), so a JPEG stays a JPEG.
enum JpegEncoder {
    static let zigzag: [Int] = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
                                35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63]
    static let lumaQ: [Int] = [16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
                               18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99]
    static let chromaQ: [Int] = [17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
                                 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99]
    static let dcLumaBits: [UInt8] = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0]
    static let dcChromaBits: [UInt8] = [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]
    static let dcValues: [UInt8] = Array(0 ... 11)
    static let acLumaBits: [UInt8] = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d]
    static let acLumaValues: [UInt8] = [
        0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
        0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xa1, 0x08, 0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0,
        0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28,
        0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
        0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
        0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
        0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7,
        0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5,
        0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2,
        0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8,
        0xf9, 0xfa,
    ]
    static let acChromaBits: [UInt8] = [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77]
    static let acChromaValues: [UInt8] = [
        0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
        0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0,
        0x15, 0x62, 0x72, 0xd1, 0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26,
        0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
        0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
        0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
        0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5,
        0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3,
        0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda,
        0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8,
        0xf9, 0xfa,
    ]

    /// A quantisation table (natural order) at IJG `quality` 1...100.
    static func table(_ base: [Int], quality: Int) -> [Int] {
        let q = max(1, min(100, quality))
        let scale = q < 50 ? 5000 / q : 200 - 2 * q
        return base.map { max(1, min(255, ($0 * scale + 50) / 100)) }
    }

    /// Code and length per symbol from a table's bit counts and values (Annex C).
    static func codes(_ bits: [UInt8], _ values: [UInt8]) -> [(code: Int, length: Int)] {
        var out = [(code: Int, length: Int)](repeating: (0, 0), count: 256)
        var code = 0, k = 0
        for len in 1 ... 16 {
            for _ in 0 ..< Int(bits[len - 1]) { out[Int(values[k])] = (code, len); code += 1; k += 1 }
            code <<= 1
        }
        return out
    }

    private struct Bits {
        var out: [UInt8] = []
        var acc = 0, count = 0
        mutating func put(_ code: Int, _ length: Int) {
            guard length > 0 else { return }
            acc = (acc << length) | (code & ((1 << length) - 1)); count += length
            while count >= 8 {
                let b = UInt8((acc >> (count - 8)) & 0xFF)
                out.append(b); if b == 0xFF { out.append(0) }
                count -= 8; acc &= (1 << count) - 1
            }
        }
        mutating func flush() { if count > 0 { put((1 << (8 - count)) - 1, 8 - count) } }
    }

    /// Straight (unpremultiplied) RGBA pixels, `width` x `height`, as a JPEG at IJG `quality`. Alpha is dropped.
    static func encode(_ rgba: [UInt8], width w: Int, height h: Int, quality: Int) -> Data {
        precondition(w > 0 && h > 0 && rgba.count >= w * h * 4)
        let qY = table(lumaQ, quality: quality), qC = table(chromaQ, quality: quality)
        var out: [UInt8] = [0xFF, 0xD8]
        func u16(_ v: Int) { out += [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        // JFIF APP0, 72 dpi.
        out += [0xFF, 0xE0]; u16(16); out += Array("JFIF".utf8) + [0, 1, 1, 1]; u16(72); u16(72); out += [0, 0]
        // Quantisation tables, zigzag order.
        out += [0xFF, 0xDB]; u16(2 + 2 * 65)
        out.append(0); out += zigzag.map { UInt8(qY[$0]) }
        out.append(1); out += zigzag.map { UInt8(qC[$0]) }
        // Frame: 8 bits, three components, Y at 2x2.
        out += [0xFF, 0xC0]; u16(17); out.append(8); u16(h); u16(w); out.append(3)
        out += [1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1]
        // Huffman tables.
        let tables: [(UInt8, [UInt8], [UInt8])] = [(0x00, dcLumaBits, dcValues), (0x10, acLumaBits, acLumaValues),
                                                   (0x01, dcChromaBits, dcValues), (0x11, acChromaBits, acChromaValues)]
        out += [0xFF, 0xC4]; u16(2 + tables.reduce(0) { $0 + 17 + $1.2.count })
        for (id, bits, values) in tables { out.append(id); out += bits; out += values }
        // Scan header.
        out += [0xFF, 0xDA]; u16(12); out.append(3); out += [1, 0x00, 2, 0x11, 3, 0x11]; out += [0, 63, 0]

        let dcY = codes(dcLumaBits, dcValues), acY = codes(acLumaBits, acLumaValues)
        let dcC = codes(dcChromaBits, dcValues), acC = codes(acChromaBits, acChromaValues)
        // The DCT basis: cos((2x+1) u pi / 16), with the 1/sqrt(2) for u = 0.
        var basis = [Double](repeating: 0, count: 64)
        for u in 0 ..< 8 { for x in 0 ..< 8 { basis[u * 8 + x] = cos(Double(2 * x + 1) * Double(u) * .pi / 16) * (u == 0 ? 1 / 2.0.squareRoot() : 1) } }
        var bits = Bits()
        var prev = [0, 0, 0]
        var tmp = [Double](repeating: 0, count: 64), coef = [Double](repeating: 0, count: 64)

        func block(_ px: [Double], _ q: [Int], _ comp: Int, _ dc: [(code: Int, length: Int)], _ ac: [(code: Int, length: Int)]) {
            // Rows, then columns: F(u,v) = 1/4 C(u) C(v) sum f(x,y) cos cos.
            for y in 0 ..< 8 { for u in 0 ..< 8 {
                var s = 0.0
                for x in 0 ..< 8 { s += px[y * 8 + x] * basis[u * 8 + x] }
                tmp[y * 8 + u] = s
            } }
            for v in 0 ..< 8 { for u in 0 ..< 8 {
                var s = 0.0
                for y in 0 ..< 8 { s += tmp[y * 8 + u] * basis[v * 8 + y] }
                coef[v * 8 + u] = s / 4
            } }
            func category(_ v: Int) -> Int { var n = abs(v), c = 0; while n > 0 { c += 1; n >>= 1 }; return c }
            func bitsOf(_ v: Int, _ c: Int) -> Int { v >= 0 ? v : v + (1 << c) - 1 }
            let z = (0 ..< 64).map { Int((coef[zigzag[$0]] / Double(q[zigzag[$0]])).rounded()) }
            let diff = z[0] - prev[comp]; prev[comp] = z[0]
            let c = category(diff)
            bits.put(dc[c].code, dc[c].length); bits.put(bitsOf(diff, c), c)
            var run = 0
            for k in 1 ..< 64 {
                if z[k] == 0 { run += 1; continue }
                while run > 15 { bits.put(ac[0xF0].code, ac[0xF0].length); run -= 16 }
                let c = category(z[k])
                let sym = run << 4 | c
                bits.put(ac[sym].code, ac[sym].length); bits.put(bitsOf(z[k], c), c)
                run = 0
            }
            if run > 0 { bits.put(ac[0].code, ac[0].length) }
        }

        func ycc(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let o = (min(y, h - 1) * w + min(x, w - 1)) * 4
            let r = Double(rgba[o]), g = Double(rgba[o + 1]), b = Double(rgba[o + 2])
            return (0.299 * r + 0.587 * g + 0.114 * b,
                    -0.168736 * r - 0.331264 * g + 0.5 * b + 128,
                    0.5 * r - 0.418688 * g - 0.081312 * b + 128)
        }
        var yb = [Double](repeating: 0, count: 64), cb = yb, cr = yb
        var mcu = [(Double, Double, Double)](repeating: (0, 0, 0), count: 256)
        for my in stride(from: 0, to: h, by: 16) {
            for mx in stride(from: 0, to: w, by: 16) {
                for j in 0 ..< 16 { for i in 0 ..< 16 { mcu[j * 16 + i] = ycc(mx + i, my + j) } }
                for by in 0 ..< 2 { for bx in 0 ..< 2 {
                    for j in 0 ..< 8 { for i in 0 ..< 8 { yb[j * 8 + i] = mcu[(by * 8 + j) * 16 + bx * 8 + i].0 - 128 } }
                    block(yb, qY, 0, dcY, acY)
                } }
                for j in 0 ..< 8 { for i in 0 ..< 8 {
                    let a = mcu[(2 * j) * 16 + 2 * i], b = mcu[(2 * j) * 16 + 2 * i + 1]
                    let c = mcu[(2 * j + 1) * 16 + 2 * i], d = mcu[(2 * j + 1) * 16 + 2 * i + 1]
                    cb[j * 8 + i] = (a.1 + b.1 + c.1 + d.1) / 4 - 128
                    cr[j * 8 + i] = (a.2 + b.2 + c.2 + d.2) / 4 - 128
                } }
                block(cb, qC, 1, dcC, acC)
                block(cr, qC, 2, dcC, acC)
            }
        }
        bits.flush()
        out += bits.out
        out += [0xFF, 0xD9]
        return Data(out)
    }
}
