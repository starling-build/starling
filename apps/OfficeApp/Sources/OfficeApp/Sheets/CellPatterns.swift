// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-FM-3: a cell's pattern fill (`CellPattern`) drawn as Excel draws it on
// screen: its 8x8 pixels tiled from the sheet's corner, so neighbouring
// cells' lines meet. (On paper Excel prints the tile at 600 dots an inch,
// where it reads as one colour: the grid then draws `CellStyle.fill`.)

import Flutter
import FlutterSwiftBridge

enum CellPatterns {
    /// The pattern's set pixels in `r`, `pixel` units a side, from a tile grid anchored at `origin`: one path of
    /// rectangles, a row's run of set pixels one rectangle.
    static func path(_ p: CellPattern, in r: Rect, origin: Offset = Offset(0, 0), pixel: Double = 1) -> Path {
        let path = Path()
        guard let rows = CellPattern.rows[p.kind], pixel > 0, r.width > 0, r.height > 0 else { return path }
        let y0 = Int(((r.top - origin.dy) / pixel).rounded(.down)), y1 = Int(((r.bottom - origin.dy) / pixel).rounded(.up))
        let x0 = Int(((r.left - origin.dx) / pixel).rounded(.down)), x1 = Int(((r.right - origin.dx) / pixel).rounded(.up))
        for y in y0 ..< y1 {
            let bits = rows[((y % 8) + 8) % 8]
            if bits == 0 { continue }
            let top = max(r.top, origin.dy + Double(y) * pixel), bottom = min(r.bottom, origin.dy + Double(y + 1) * pixel)
            var x = x0
            while x < x1 {
                guard bits & (1 << UInt8(((x % 8) + 8) % 8)) != 0 else { x += 1; continue }
                var end = x + 1
                while end < x1, bits & (1 << UInt8(((end % 8) + 8) % 8)) != 0 { end += 1 }
                let left = max(r.left, origin.dx + Double(x) * pixel), right = min(r.right, origin.dx + Double(end) * pixel)
                if right > left { path.addRect(Rect.fromLTRB(left, top, right, bottom)) }
                x = end
            }
        }
        return path
    }

    /// The background (white when it has none), then the lines.
    static func paint(_ canvas: any Canvas, _ p: CellPattern, in r: Rect, origin: Offset = Offset(0, 0), pixel: Double = 1) {
        let paint = Paint()
        paint.style = .fill
        paint.color = Color(Int64(0xFF00_0000) | Int64(p.background ?? 0xFFFFFF))
        canvas.drawRect(r, paint)
        paint.color = Color(Int64(0xFF00_0000) | Int64(p.color ?? 0x000000))
        canvas.drawPath(path(p, in: r, origin: origin, pixel: pixel), paint)
    }
}

/// A pattern (or a solid colour, or nothing) filling the box: the Fill tab's Pattern Style tiles and its Sample.
final class CellPatternSwatchPainter: CustomPainter {
    let pattern: CellPattern?
    let solid: UInt32?
    let pixel: Double
    init(_ pattern: CellPattern?, solid: UInt32? = nil, pixel: Double) {
        self.pattern = pattern; self.solid = solid; self.pixel = pixel
        super.init()
    }
    override func paint(_ canvas: any Canvas, _ size: Size) {
        let r = Rect.fromLTWH(0, 0, size.width, size.height)
        if let pattern { CellPatterns.paint(canvas, pattern, in: r, pixel: pixel) }
        else {
            let p = Paint()
            p.style = .fill
            p.color = Color(Int64(0xFF00_0000) | Int64(solid ?? 0xFFFFFF))
            canvas.drawRect(r, p)
        }
        let edge = Paint()
        edge.style = .stroke
        edge.strokeWidth = 1
        edge.color = Color(0xFF80_8080)
        canvas.drawRect(Rect.fromLTRB(0.5, 0.5, size.width - 0.5, size.height - 0.5), edge)
    }
    override func shouldRepaint(_ oldDelegate: CustomPainter) -> Bool {
        guard let o = oldDelegate as? CellPatternSwatchPainter else { return true }
        return o.pattern != pattern || o.solid != solid || o.pixel != pixel
    }
}
