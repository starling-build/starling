import Foundation

/// A picture from a file's bytes, sized as Insert > Pictures sizes it: its pixels at 96 per inch (0.75 pt each),
/// scaled down to `maxWidth` when wider, its own size kept as the natural size (Picture Format > Reset).
extension ImageAttachment {
    public static func inserted(data: Data, name: String, pixelWidth: Double, pixelHeight: Double, maxWidth: Double) -> ImageAttachment {
        var w = pixelWidth * 0.75, h = pixelHeight * 0.75
        if maxWidth > 0, w > maxWidth { h *= maxWidth / w; w = maxWidth }
        return ImageAttachment(data: data, width: w, height: h, name: name,
                               naturalWidth: pixelWidth * 0.75, naturalHeight: pixelHeight * 0.75)
    }

    /// The pixel size from a PNG or JPEG header, without decoding: what a picture needs when nothing has decoded it
    /// (the headless agent session; Slides' natural size).
    public static func headerPixelSize(_ data: Data) -> (width: Int, height: Int)? {
        pngPixelSize(data) ?? jpegPixelSize(data)
    }

    /// A JPEG's pixel size from its first start-of-frame marker (SOF0...SOF15 but DHT, JPG and DAC), without decoding it.
    public static func jpegPixelSize(_ d: Data) -> (width: Int, height: Int)? {
        let b = [UInt8](d)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 9 < b.count {
            guard b[i] == 0xFF else { return nil }
            let m = b[i + 1]
            if m == 0xFF { i += 1; continue }
            if m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7) { i += 2; continue }
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            if m >= 0xC0, m <= 0xCF, m != 0xC4, m != 0xC8, m != 0xCC {
                let h = Int(b[i + 5]) << 8 | Int(b[i + 6]), w = Int(b[i + 7]) << 8 | Int(b[i + 8])
                return w > 0 && h > 0 ? (w, h) : nil
            }
            i += 2 + len
        }
        return nil
    }
}
