import Foundation

/// Reads a PNG or a baseline JPEG into RGBA pixels, so a site build can shrink a cover picture.
/// Only what documents carry: 8-bit PNG (not interlaced), baseline Huffman JPEG. Anything else is nil
/// and the caller keeps the picture as it is.
enum SiteImage {
    struct Pixels { var width: Int; var height: Int; var rgba: [UInt8] }

    static func decode(_ data: Data) -> Pixels? {
        let b = [UInt8](data)
        if b.count > 8, b[0] == 0x89, b[1] == 0x50 { return png(b) }
        if b.count > 3, b[0] == 0xFF, b[1] == 0xD8 { return jpeg(b) }
        return nil
    }

    // MARK: PNG

    static func png(_ b: [UInt8]) -> Pixels? {
        func u32(_ o: Int) -> Int { Int(b[o]) << 24 | Int(b[o + 1]) << 16 | Int(b[o + 2]) << 8 | Int(b[o + 3]) }
        var o = 8, w = 0, h = 0, depth = 0, kind = 0, interlace = 0
        var idat = Data(), palette = [UInt8](), trns = [UInt8]()
        while o + 8 <= b.count {
            let n = u32(o), t = String(decoding: b[o + 4 ..< o + 8], as: UTF8.self)
            guard n >= 0, o + 12 + n <= b.count else { return nil }
            let d = o + 8
            switch t {
            case "IHDR": w = u32(d); h = u32(d + 4); depth = Int(b[d + 8]); kind = Int(b[d + 9]); interlace = Int(b[d + 12])
            case "PLTE": palette = Array(b[d ..< d + n])
            case "tRNS": trns = Array(b[d ..< d + n])
            case "IDAT": idat.append(contentsOf: b[d ..< d + n])
            default: break
            }
            o += 12 + n
            if t == "IEND" { break }
        }
        guard w > 0, h > 0, w * h <= 40_000_000, depth == 8, interlace == 0, idat.count > 6 else { return nil }
        let channels: Int
        switch kind { case 0: channels = 1; case 2: channels = 3; case 3: channels = 1; case 4: channels = 2; case 6: channels = 4; default: return nil }
        if kind == 3, palette.isEmpty { return nil }
        let stride = w * channels
        guard let raw = try? Zip.inflate(idat.dropFirst(2), expected: (stride + 1) * h), raw.count >= (stride + 1) * h else { return nil }
        let r = [UInt8](raw)
        var rows = [UInt8](repeating: 0, count: stride * h)
        for y in 0 ..< h {
            let f = r[y * (stride + 1)], src = y * (stride + 1) + 1, dst = y * stride
            for i in 0 ..< stride {
                let x = r[src + i]
                let a = i >= channels ? Int(rows[dst + i - channels]) : 0
                let up = y > 0 ? Int(rows[dst - stride + i]) : 0
                let c = (y > 0 && i >= channels) ? Int(rows[dst - stride + i - channels]) : 0
                var v: Int
                switch f {
                case 0: v = Int(x)
                case 1: v = Int(x) + a
                case 2: v = Int(x) + up
                case 3: v = Int(x) + (a + up) / 2
                case 4:
                    let p = a + up - c, pa = abs(p - a), pb = abs(p - up), pc = abs(p - c)
                    v = Int(x) + (pa <= pb && pa <= pc ? a : (pb <= pc ? up : c))
                default: return nil
                }
                rows[dst + i] = UInt8(v & 0xFF)
            }
        }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0 ..< w * h {
            let s = i * channels, d = i * 4
            switch kind {
            case 0: out[d] = rows[s]; out[d + 1] = rows[s]; out[d + 2] = rows[s]
            case 2: out[d] = rows[s]; out[d + 1] = rows[s + 1]; out[d + 2] = rows[s + 2]
            case 3:
                let k = Int(rows[s])
                if k * 3 + 2 < palette.count { out[d] = palette[k * 3]; out[d + 1] = palette[k * 3 + 1]; out[d + 2] = palette[k * 3 + 2] }
                if k < trns.count { out[d + 3] = trns[k] }
            case 4: out[d] = rows[s]; out[d + 1] = rows[s]; out[d + 2] = rows[s]; out[d + 3] = rows[s + 1]
            default: out[d] = rows[s]; out[d + 1] = rows[s + 1]; out[d + 2] = rows[s + 2]; out[d + 3] = rows[s + 3]
            }
        }
        return Pixels(width: w, height: h, rgba: out)
    }

    // MARK: JPEG (baseline, Huffman)

    private struct Huff {
        var maxCode = [Int](repeating: -1, count: 18), valPtr = [Int](repeating: 0, count: 17), minCode = [Int](repeating: 0, count: 17)
        var vals = [UInt8]()
        init() {}
        init(counts: [Int], vals: [UInt8]) {
            self.vals = vals
            var code = 0, k = 0
            for l in 1 ... 16 {
                valPtr[l] = k; minCode[l] = code
                code += counts[l - 1]; k += counts[l - 1]
                maxCode[l] = counts[l - 1] > 0 ? code - 1 : -1
                code <<= 1
            }
        }
    }

    private struct Comp { var id = 0, h = 1, v = 1, tq = 0, td = 0, ta = 0, pred = 0 }

    static func jpeg(_ b: [UInt8]) -> Pixels? {
        var qt = [[Int]](repeating: [Int](repeating: 1, count: 64), count: 4)
        var dcT = [Huff](repeating: Huff(), count: 4), acT = [Huff](repeating: Huff(), count: 4)
        var comps = [Comp](), w = 0, h = 0, restart = 0, adobe = -1
        var o = 2
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        while o + 4 <= b.count {
            guard b[o] == 0xFF else { o += 1; continue }
            let m = b[o + 1]
            if m == 0xFF || m == 0x00 || m == 0x01 || (m >= 0xD0 && m <= 0xD7) { o += 2; continue }
            let len = u16(o + 2), d = o + 4, end = o + 2 + len
            guard end <= b.count else { return nil }
            switch m {
            case 0xDB:
                var p = d
                while p < end {
                    let pq = Int(b[p] >> 4), id = Int(b[p] & 15); p += 1
                    guard id < 4 else { return nil }
                    for i in 0 ..< 64 {
                        if pq == 0 { guard p < end else { return nil }; qt[id][JpegEncoder.zigzag[i]] = Int(b[p]); p += 1 }
                        else { guard p + 1 < end else { return nil }; qt[id][JpegEncoder.zigzag[i]] = u16(p); p += 2 }
                    }
                }
            case 0xC0, 0xC1:
                guard b[d] == 8 else { return nil }
                h = u16(d + 1); w = u16(d + 3)
                let n = Int(b[d + 5])
                guard n == 1 || n == 3, d + 6 + n * 3 <= end else { return nil }
                comps = (0 ..< n).map { i in
                    let p = d + 6 + i * 3
                    return Comp(id: Int(b[p]), h: Int(b[p + 1] >> 4), v: Int(b[p + 1] & 15), tq: Int(b[p + 2] & 3))
                }
            case 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF: return nil
            case 0xC4:
                var p = d
                while p + 17 <= end {
                    let tc = Int(b[p] >> 4), th = Int(b[p] & 15); p += 1
                    let counts = (0 ..< 16).map { Int(b[p + $0]) }; p += 16
                    let total = counts.reduce(0, +)
                    guard th < 4, p + total <= end else { return nil }
                    let t = Huff(counts: counts, vals: Array(b[p ..< p + total])); p += total
                    if tc == 0 { dcT[th] = t } else { acT[th] = t }
                }
            case 0xDD: restart = u16(d)
            case 0xEE: if len >= 14, b[d] == 0x41 { adobe = Int(b[d + 11]) }
            case 0xDA:
                guard !comps.isEmpty, w > 0, h > 0, w * h <= 40_000_000 else { return nil }
                let ns = Int(b[d])
                guard ns == comps.count else { return nil }
                for i in 0 ..< ns {
                    let id = Int(b[d + 1 + i * 2]), t = b[d + 2 + i * 2]
                    guard let k = comps.firstIndex(where: { $0.id == id }) else { return nil }
                    comps[k].td = Int(t >> 4) & 3; comps[k].ta = Int(t & 15) & 3
                }
                return scan(b, from: end, w: w, h: h, comps: comps, qt: qt, dc: dcT, ac: acT, restart: restart, adobe: adobe)
            default: break
            }
            o = end
        }
        return nil
    }

    private static func scan(_ b: [UInt8], from start: Int, w: Int, h: Int, comps cin: [Comp], qt: [[Int]],
                             dc: [Huff], ac: [Huff], restart: Int, adobe: Int) -> Pixels? {
        var comps = cin
        let hmax = comps.map { $0.h }.max() ?? 1, vmax = comps.map { $0.v }.max() ?? 1
        guard hmax > 0, vmax > 0, hmax <= 4, vmax <= 4 else { return nil }
        let mcuW = 8 * hmax, mcuH = 8 * vmax
        let mx = (w + mcuW - 1) / mcuW, my = (h + mcuH - 1) / mcuH
        var planes = comps.map { [UInt8](repeating: 0, count: mx * $0.h * 8 * my * $0.v * 8) }
        let pw = comps.map { mx * $0.h * 8 }
        var pos = start, bitBuf = 0, bitCnt = 0
        func bit() -> Int? {
            if bitCnt == 0 {
                guard pos < b.count else { return nil }
                var v = Int(b[pos]); pos += 1
                if v == 0xFF {
                    guard pos < b.count else { return nil }
                    if b[pos] == 0 { pos += 1 } else { pos -= 1; v = 0; bitBuf = 0; bitCnt = 8; return 0 }
                }
                bitBuf = v; bitCnt = 8
            }
            bitCnt -= 1
            return (bitBuf >> bitCnt) & 1
        }
        func bits(_ n: Int) -> Int? { var v = 0; for _ in 0 ..< n { guard let x = bit() else { return nil }; v = v << 1 | x }; return v }
        func decodeHuff(_ t: Huff) -> Int? {
            var code = 0
            for l in 1 ... 16 {
                guard let x = bit() else { return nil }
                code = code << 1 | x
                if t.maxCode[l] >= 0, code <= t.maxCode[l], code >= t.minCode[l] {
                    let i = t.valPtr[l] + code - t.minCode[l]
                    return i < t.vals.count ? Int(t.vals[i]) : nil
                }
            }
            return nil
        }
        func extend(_ v: Int, _ n: Int) -> Int { n == 0 ? 0 : (v < (1 << (n - 1)) ? v - (1 << n) + 1 : v) }
        let cosT: [Double] = (0 ..< 64).map { i in
            let x = i / 8, u = i % 8
            return (u == 0 ? 0.35355339059327373 : 0.5) * cos(Double(2 * x + 1) * Double(u) * Double.pi / 16)
        }
        var blk = [Double](repeating: 0, count: 64), tmp = [Double](repeating: 0, count: 64)
        var count = 0
        for my_ in 0 ..< my {
            for mx_ in 0 ..< mx {
                if restart > 0, count > 0, count % restart == 0 {
                    bitCnt = 0
                    while pos + 1 < b.count, !(b[pos] == 0xFF && b[pos + 1] >= 0xD0 && b[pos + 1] <= 0xD7) { pos += 1 }
                    pos += 2
                    for k in comps.indices { comps[k].pred = 0 }
                }
                count += 1
                for k in comps.indices {
                    for by in 0 ..< comps[k].v {
                        for bx in 0 ..< comps[k].h {
                            for i in 0 ..< 64 { blk[i] = 0 }
                            guard let t = decodeHuff(dc[comps[k].td]), let bitsV = bits(t) else { return nil }
                            comps[k].pred += extend(bitsV, t)
                            let q = qt[comps[k].tq]
                            blk[0] = Double(comps[k].pred * q[0])
                            var i = 1
                            while i < 64 {
                                guard let rs = decodeHuff(ac[comps[k].ta]) else { return nil }
                                let r = rs >> 4, s = rs & 15
                                if s == 0 { if r == 15 { i += 16; continue } else { break } }
                                i += r
                                if i > 63 { break }
                                guard let v = bits(s) else { return nil }
                                let z = JpegEncoder.zigzag[i]
                                blk[z] = Double(extend(v, s) * q[z])
                                i += 1
                            }
                            // Inverse DCT, rows then columns.
                            for y in 0 ..< 8 { for x in 0 ..< 8 {
                                var s = 0.0
                                for u in 0 ..< 8 { s += cosT[x * 8 + u] * blk[y * 8 + u] }
                                tmp[y * 8 + x] = s
                            } }
                            let px = (mx_ * comps[k].h + bx) * 8, py = (my_ * comps[k].v + by) * 8
                            for x in 0 ..< 8 { for y in 0 ..< 8 {
                                var s = 0.0
                                for u in 0 ..< 8 { s += cosT[y * 8 + u] * tmp[u * 8 + x] }
                                planes[k][(py + y) * pw[k] + px + x] = UInt8(max(0, min(255, Int((s + 128).rounded()))))
                            } }
                        }
                    }
                }
            }
        }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let inverted = adobe >= 0 && comps.count == 3 && adobe == 0
        for y in 0 ..< h {
            for x in 0 ..< w {
                func s(_ k: Int) -> Double {
                    let sx = x * comps[k].h / hmax, sy = y * comps[k].v / vmax
                    return Double(planes[k][sy * pw[k] + sx])
                }
                let d = (y * w + x) * 4
                if comps.count == 1 { let g = UInt8(s(0)); out[d] = g; out[d + 1] = g; out[d + 2] = g; continue }
                if inverted { out[d] = UInt8(s(0)); out[d + 1] = UInt8(s(1)); out[d + 2] = UInt8(s(2)); continue }
                let yy = s(0), cb = s(1) - 128, cr = s(2) - 128
                func c(_ v: Double) -> UInt8 { UInt8(max(0, min(255, Int(v.rounded())))) }
                out[d] = c(yy + 1.402 * cr); out[d + 1] = c(yy - 0.344136 * cb - 0.714136 * cr); out[d + 2] = c(yy + 1.772 * cb)
            }
        }
        return Pixels(width: w, height: h, rgba: out)
    }
}
