import Foundation
import Flutter
import FlutterSwiftBridge

/// A camera JPEG stores its pixels as the sensor saw them and says in its EXIF Orientation tag (0x0112) how to turn
/// them to stand upright: an iPhone photo held upright is orientation 6, one taken upside down 3. Word, PowerPoint and
/// Excel insert such a photo upright; our decoder draws the stored pixels, so a picture is turned upright here, once,
/// when it is inserted (Word, Slides and Sheets), and from then on is an ordinary upright picture.
enum PictureOrientation {
    /// The EXIF orientation of a JPEG, 1...8; nil when the data is not a JPEG or carries none.
    static func exifOrientation(_ d: Data) -> Int? {
        let b = [UInt8](d)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF {
            let marker = b[i + 1]
            if marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7) || marker == 0x01 { i += 2; continue }
            if marker == 0xDA || marker == 0xD9 { return nil } // the image data: no EXIF before it
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard len >= 2, i + 2 + len <= b.count else { return nil }
            let s = i + 4
            if marker == 0xE1, len >= 16, b[s] == 0x45, b[s + 1] == 0x78, b[s + 2] == 0x69, b[s + 3] == 0x66, b[s + 4] == 0, b[s + 5] == 0 {
                return _tiffOrientation(Array(b[(s + 6) ..< (i + 2 + len)]))
            }
            i += 2 + len
        }
        return nil
    }

    private static func _tiffOrientation(_ t: [UInt8]) -> Int? {
        guard t.count >= 8 else { return nil }
        let little: Bool
        if t[0] == 0x49, t[1] == 0x49 { little = true } else if t[0] == 0x4D, t[1] == 0x4D { little = false } else { return nil }
        func u16(_ o: Int) -> Int? {
            guard o >= 0, o + 2 <= t.count else { return nil }
            return little ? Int(t[o]) | Int(t[o + 1]) << 8 : Int(t[o]) << 8 | Int(t[o + 1])
        }
        func u32(_ o: Int) -> Int? {
            guard let a = u16(o), let c = u16(o + 2) else { return nil }
            return little ? a | c << 16 : a << 16 | c
        }
        guard let ifd = u32(4), let n = u16(ifd) else { return nil }
        for k in 0 ..< n {
            let e = ifd + 2 + k * 12
            guard let tag = u16(e) else { return nil }
            if tag == 0x0112 {
                guard let v = u16(e + 8), (1 ... 8).contains(v) else { return nil }
                return v
            }
        }
        return nil
    }

    /// The picture turned upright as a PNG when its EXIF orientation says the stored pixels are not; the data as it is
    /// otherwise (or when it cannot be redrawn), with the file name to match ("IMG_1.JPG" becomes "IMG_1.png").
    static func upright(_ data: Data, name: String) async -> (data: Data, name: String) {
        guard let (png, _) = await _turned(data) else { return (data, name) }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        let stem = parts.count > 1 ? parts.dropLast().joined(separator: ".") : name
        return (png, stem + ".png")
    }

    static func _turned(_ data: Data) async -> (Data, Int)? {
        guard let o = exifOrientation(data), o != 1 else { return nil }
        guard let codec = try? await instantiateImageCodec([UInt8](data)), let frame = try? await codec.getNextFrame() else {
            return nil
        }
        codec.dispose()
        let image = frame.image
        defer { image.dispose() }
        let w = Double(image.width), h = Double(image.height)
        let swap = o >= 5
        let ow = swap ? h : w, oh = swap ? w : h
        // (x', y') = (a x + c y + e, b x + d y + f), the stored pixel (x, y) to where it stands upright.
        let (a, b, c, d, e, f): (Double, Double, Double, Double, Double, Double)
        switch o {
        case 2: (a, b, c, d, e, f) = (-1, 0, 0, 1, w, 0)
        case 3: (a, b, c, d, e, f) = (-1, 0, 0, -1, w, h)
        case 4: (a, b, c, d, e, f) = (1, 0, 0, -1, 0, h)
        case 5: (a, b, c, d, e, f) = (0, 1, 1, 0, 0, 0)
        case 6: (a, b, c, d, e, f) = (0, 1, -1, 0, h, 0)
        case 7: (a, b, c, d, e, f) = (0, -1, -1, 0, h, w)
        default: (a, b, c, d, e, f) = (0, -1, 1, 0, 0, w)
        }
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, ow, oh))
        canvas.transform([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, e, f, 0, 1])
        canvas.drawImage(image, Offset(0, 0), Paint())
        let picture = recorder.endRecording()
        defer { picture.dispose() }
        guard let out = picture.toImageSync(width: Int(ow), height: Int(oh)) else { return nil }
        defer { out.dispose() }
        guard let png = try? out.toByteData(format: .png), png.count > 8 else { return nil }
        return (png, o)
    }
}
