import Flutter
import FlutterSwiftBridge
import Foundation
import OfficeText

/// Picture Format > Compress Pictures: each picture's pixels brought down to a resolution for the size it is shown at,
/// and (optionally) the parts its crop hides cut away. A JPEG is saved again as a JPEG at the quality it had; anything
/// else as a PNG. A picture is never enlarged, and one that would come out no smaller is left as it was.
enum PictureCompress {
    /// The Resolution choices: label and pixels per inch (nil: High fidelity, the pixels kept).
    static let resolutions: [(label: String, ppi: Double?)] = [
        ("High fidelity: preserves quality of the original picture", nil),
        ("HD (330 ppi): good quality for high-definition (HD) displays", 330),
        ("Print (220 ppi): excellent quality on most printers and screens", 220),
        ("Web (150 ppi): good for web pages and projectors", 150),
        ("E-mail (96 ppi): minimize document size for sharing", 96),
        ("Use default resolution", 220),
    ]

    struct Plan: Equatable {
        /// The part of the pixels kept: x, y, width, height.
        var source: (x: Int, y: Int, w: Int, h: Int)
        var width: Int, height: Int
        /// The crop after: the hidden parts gone when they were cut away, otherwise as before.
        var crop: EdgeInsets?
        static func == (a: Plan, b: Plan) -> Bool {
            a.source == b.source && a.width == b.width && a.height == b.height && a.crop == b.crop
        }
    }

    /// What compressing a `pixelWidth` x `pixelHeight` picture shown in `frame` (points) with `crop` does: nil when nothing
    /// changes. `ppi` nil keeps the resolution; `deleteCropped` cuts away what the crop hides (an outward crop, which
    /// leaves the frame partly empty, stays, measured against the smaller picture).
    static func plan(pixelWidth W: Int, pixelHeight H: Int, crop: EdgeInsets?, frame: Size, ppi: Double?, deleteCropped: Bool) -> Plan? {
        guard W > 0, H > 0, frame.width > 0, frame.height > 0 else { return nil }
        let c = crop ?? .zero
        var x0 = 0, y0 = 0, x1 = W, y1 = H
        var after = crop
        if deleteCropped, c.left > 0 || c.top > 0 || c.right > 0 || c.bottom > 0 {
            x0 = Int((max(0, c.left) * Double(W)).rounded()); x1 = W - Int((max(0, c.right) * Double(W)).rounded())
            y0 = Int((max(0, c.top) * Double(H)).rounded()); y1 = H - Int((max(0, c.bottom) * Double(H)).rounded())
            guard x1 - x0 >= 1, y1 - y0 >= 1 else { return nil }
            let sw = Double(x1 - x0), sh = Double(y1 - y0)
            let rest = EdgeInsets(left: min(0, c.left) * Double(W) / sw, top: min(0, c.top) * Double(H) / sh,
                                  right: min(0, c.right) * Double(W) / sw, bottom: min(0, c.bottom) * Double(H) / sh)
            after = rest == .zero ? nil : rest
        }
        let sw = x1 - x0, sh = y1 - y0
        let r = after ?? .zero
        var w = sw, h = sh
        if let ppi {
            // The whole (kept) picture is drawn frame / (1 - crop) points wide; keep `ppi` along the axis that needs more.
            let shownW = frame.width / max(1e-6, 1 - r.left - r.right), shownH = frame.height / max(1e-6, 1 - r.top - r.bottom)
            let scale = min(1, max(ppi * shownW / 72 / Double(sw), ppi * shownH / 72 / Double(sh)))
            if scale < 1 {
                w = max(1, Int((Double(sw) * scale).rounded())); h = max(1, Int((Double(sh) * scale).rounded()))
            }
        }
        if w == W, h == H, x0 == 0, y0 == 0 { return nil }
        return Plan(source: (x0, y0, sw, sh), width: w, height: h, crop: after)
    }

    /// The source rectangle of straight RGBA pixels scaled to `width` x `height` by area averaging (colour weighted by
    /// alpha, so transparent pixels do not darken the edges).
    static func resample(_ px: [UInt8], width W: Int, plan p: Plan) -> [UInt8] {
        let (sx, sy, sw, sh) = p.source
        let ow = p.width, oh = p.height
        func weights(_ n: Int, _ out: Int) -> [[(Int, Double)]] {
            let step = Double(n) / Double(out)
            return (0 ..< out).map { o in
                let a = Double(o) * step, b = a + step
                var list: [(Int, Double)] = []
                var i = Int(a)
                while Double(i) < b, i < n {
                    let wgt = min(b, Double(i + 1)) - max(a, Double(i))
                    if wgt > 0 { list.append((i, wgt)) }
                    i += 1
                }
                return list
            }
        }
        let wx = weights(sw, ow), wy = weights(sh, oh)
        // Horizontal pass into premultiplied floats, then vertical.
        var mid = [Double](repeating: 0, count: ow * sh * 4)
        for y in 0 ..< sh {
            let row = (sy + y) * W
            for x in 0 ..< ow {
                var r = 0.0, g = 0.0, b = 0.0, a = 0.0, t = 0.0
                for (i, wgt) in wx[x] {
                    let o = (row + sx + i) * 4
                    let al = Double(px[o + 3]) * wgt
                    r += Double(px[o]) * al; g += Double(px[o + 1]) * al; b += Double(px[o + 2]) * al; a += al; t += wgt
                }
                let m = (y * ow + x) * 4
                mid[m] = r / t; mid[m + 1] = g / t; mid[m + 2] = b / t; mid[m + 3] = a / t
            }
        }
        var out = [UInt8](repeating: 0, count: ow * oh * 4)
        for y in 0 ..< oh {
            for x in 0 ..< ow {
                var r = 0.0, g = 0.0, b = 0.0, a = 0.0, t = 0.0
                for (j, wgt) in wy[y] {
                    let m = (j * ow + x) * 4
                    r += mid[m] * wgt; g += mid[m + 1] * wgt; b += mid[m + 2] * wgt; a += mid[m + 3] * wgt; t += wgt
                }
                let o = (y * ow + x) * 4
                let alpha = a / t
                func c(_ v: Double) -> UInt8 { UInt8(max(0, min(255, (alpha > 0 ? v / t / alpha : 0).rounded()))) }
                out[o] = c(r); out[o + 1] = c(g); out[o + 2] = c(b); out[o + 3] = UInt8(max(0, min(255, alpha.rounded())))
            }
        }
        return out
    }

    /// The new picture file for `image`'s straight RGBA pixels: resampled, then a JPEG (at the source's quality) for a JPEG
    /// source, otherwise a PNG. Nil when it would be no smaller and nothing was cut away.
    static func compressed(_ image: ImageAttachment, pixels: [UInt8], pixelWidth: Int, plan: Plan, cut: Bool) -> ImageAttachment? {
        let src = [UInt8](image.data.prefix(64 * 1024))
        let jpeg = src.count > 2 && src[0] == 0xFF && src[1] == 0xD8
        let px = resample(pixels, width: pixelWidth, plan: plan)
        let data = jpeg ? JpegEncoder.encode(px, width: plan.width, height: plan.height, quality: SlideTextCache.jpegQuality(src) ?? 90)
                        : MediaPoster.encode(px, width: plan.width, height: plan.height)
        guard cut || data.count < image.data.count else { return nil }
        let base = image.name.split(separator: ".").dropLast().joined(separator: ".")
        let name = (base.isEmpty ? image.name : base) + (jpeg ? ".jpeg" : ".png")
        // Its own size (Reset Picture & Size) is the original's, less what was cut away.
        var nw: Double? = nil, nh: Double? = nil
        if let full = DeckController.naturalSize(image) {
            let pixelHeight = pixels.count / 4 / max(1, pixelWidth)
            nw = full.0 * Double(plan.source.w) / Double(pixelWidth); nh = full.1 * Double(plan.source.h) / Double(pixelHeight)
        }
        return ImageAttachment(data: data, width: image.width, height: image.height, name: name, naturalWidth: nw, naturalHeight: nh)
    }
}

extension DeckController {
    /// The pictures Compress Pictures works on: the selected ones, or (`onlySelected` false) every picture in the deck.
    /// Sounds and movies (their poster) and metafiles are left alone.
    func compressTargets(onlySelected: Bool) -> [SlideShape] {
        let all = onlySelected ? selection : slides.flatMap(\.shapes)
        return all.filter { s in
            guard s.media == nil, let img = s.picture, img.sourceXML == nil else { return false }
            return !Metafile.isMetafile(img.data)
        }
    }

    /// Put compressed pictures in place: the new file, and the crop left after cutting. One undo step. A picture read from
    /// the file keeps its element (its recolouring, effects and the rest), with only the picture file swapped.
    func applyCompressed(_ results: [(SlideShape, ImageAttachment, EdgeInsets?)]) {
        guard !results.isEmpty else { return }
        _checkpoint()
        for (s, image, crop) in results {
            s.kind = .picture(image)
            s.crop = crop
            if var k = s.keptPicture { k.compressedImageId = image.id; s.keptPicture = k }
        }
        _changed()
    }

    /// Compress Pictures: decode each target as the slide shows it, work out the new pixels off the UI thread, and put
    /// them all in place as one undo step. Returns how many pictures changed.
    @MainActor @discardableResult
    func compressPictures(ppi: Double?, deleteCropped: Bool, onlySelected: Bool) async -> Int {
        var work: [(SlideShape, ImageAttachment, [UInt8], Int, PictureCompress.Plan)] = []
        for s in compressTargets(onlySelected: onlySelected) {
            guard let img = s.picture else { continue }
            let (decoded, _) = await SlideTextCache.decode(img)
            guard let d = decoded else { continue }
            let w = d.width, h = d.height
            let raw = try? d.toByteData(format: .rawStraightRgba)
            d.dispose()
            guard let raw, raw.count >= w * h * 4,
                  let plan = PictureCompress.plan(pixelWidth: w, pixelHeight: h, crop: s.crop, frame: Size(s.frame.width, s.frame.height),
                                                  ppi: ppi, deleteCropped: deleteCropped) else { continue }
            work.append((s, img, [UInt8](raw), w, plan))
        }
        guard !work.isEmpty else { return 0 }
        let jobs = work.map { (image: $0.1, pixels: $0.2, width: $0.3, plan: $0.4) }
        let made: [ImageAttachment?] = await Task.detached {
            jobs.map { j in
                let cut = j.plan.source.w != j.width || j.plan.source.h != j.pixels.count / 4 / max(1, j.width)
                return PictureCompress.compressed(j.image, pixels: j.pixels, pixelWidth: j.width, plan: j.plan, cut: cut)
            }
        }.value
        var results: [(SlideShape, ImageAttachment, EdgeInsets?)] = []
        for (i, item) in work.enumerated() {
            guard let image = made[i], item.0.picture?.id == item.1.id else { continue }
            results.append((item.0, image, item.4.crop))
        }
        applyCompressed(results)
        return results.count
    }
}
