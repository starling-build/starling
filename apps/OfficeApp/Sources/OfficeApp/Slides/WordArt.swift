// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

/// WordArt: a body whose `bodyPr` has a `prstTxWarp`. PowerPoint does not
/// lay such text out in its box — it fits the text TO the box, each line
/// stretched across it and bent between two curves (inflate, wave, can…),
/// or sets it along the box's ellipse at its own size (arch, circle).
///
/// There are no glyph outlines to bend here, so each character is drawn
/// through the affine map of its own cell: exact for the text that
/// follows a path, and for the bends as close as a character is small
/// against the curve — a wave's letters lean and ride it, they do not
/// themselves curve.
enum WordArt {
    /// The top and bottom of the band the text is stretched into, as
    /// fractions of the area's height at `u` across it — or nil for a
    /// preset this does not draw (the text is then laid out as usual).
    /// How far right (as a fraction of the area's width) a letter's foot sits from its
    /// top, `u` across: the curve presets lean their stems (lab p3wc).
    static func lean(_ warp: TextWarp) -> ((Double) -> Double)? {
        let a = min(0.56338, (warp.adjust.first ?? 45977) / 100_000)
        switch warp.preset {
        case "textCurveDown": return { 0.045 * a * sin($0 * .pi) }
        case "textCurveUp": return { -0.045 * a * sin($0 * .pi) }
        default: return nil
        }
    }

    static func envelope(_ warp: TextWarp) -> ((Double) -> (top: Double, bottom: Double))? {
        func adj(_ d: Double) -> Double { (warp.adjust.first ?? d) / 100_000 }
        func bow(_ u: Double) -> Double { (2 * u - 1) * (2 * u - 1) }       // 1 at the ends, 0 in the middle
        func arc(_ u: Double) -> Double { 1 - (max(0, 1 - bow(u))).squareRoot() }   // the same, round
        switch warp.preset {
        case "textPlain": return { _ in (0, 1) }
        case "textInflate": let a = adj(18750); return { (a * bow($0), 1 - a * bow($0)) }   // a parabola (lab wordart-fit2: 14.2 pt at a fifth of the way in)
        case "textDeflate": let a = adj(18750); return { (a * (1 - bow($0)), 1 - a * (1 - bow($0))) }
        case "textInflateTop": let a = adj(40000); return { (a * (0.5 + 0.5 * bow($0)), 1) }   // spec: quad from (l,t+dy) via (hc,t)
        case "textInflateBottom": let a = max(0.6, adj(60000)); return { (0, 1 - (1 - a) * (1 + bow($0)) / 2) }   // spec: a quad from (l,a) via (hc,b) to (r,a) peaks half-way to b
        case "textDeflateTop": let a = adj(50000); return { (a * (1 - bow($0)), 1) }
        case "textDeflateBottom": let a = adj(50000); return { (0, a + (1 - a) * bow($0)) }
        // Wave: the spec's cubic (control points a third in, 10/3 of the amplitude out): per period the edge moves
        // by 10 a t (1 - t) (2 t - 1), t the position in the period; Wave 2 and 4 are the mirror.
        case "textWave1", "textWave2", "textDoubleWave1", "textWave4":
            let double = warp.preset == "textDoubleWave1" || warp.preset == "textWave4"
            let a = adj(double ? 6250 : 12500), sign = warp.preset == "textWave1" || warp.preset == "textDoubleWave1" ? 1.0 : -1.0
            return {
                let v = double ? $0 * 2 - ($0 < 0.5 ? 0 : 1) : $0
                let t = a * (1 + sign * 10 * v * (1 - v) * (2 * v - 1)); return (t, t + 1 - 2 * a)
            }
        case "textCanUp": let d = 1 - adj(85714); return { (d * arc($0), 1 - d + d * arc($0)) }
        case "textCanDown": let d = adj(14286); return { (d * (1 - arc($0)), 1 - d * arc($0)) }
        case "textTriangle": let a = adj(50000); return { (a * abs(2 * $0 - 1), 1) }
        case "textTriangleInverted": let a = adj(50000); return { (0, 1 - (1 - a) * abs(2 * $0 - 1)) }
        case "textChevron": let a = adj(25000); return { (a * abs(2 * $0 - 1), 1 - a + a * abs(2 * $0 - 1)) }
        case "textChevronInverted": let a = adj(75000); return { ((1 - a) * (1 - abs(2 * $0 - 1)), 1 - (1 - a) * abs(2 * $0 - 1)) }
        case "textSlantUp": let a = adj(55556); return { (a * (1 - $0), 1 - a * $0) }
        // The adjustment is the band's thickness: at 100000 the text is
        // rectangular, at 28569 it is thin and slopes most. ECMA's two
        // paths join (0,0) to (1,1-a), and (0,a) to (1,1).
        case "textSlantDown": let a = max(0.28569, min(1, adj(44445))); return { ((1 - a) * $0, a + (1 - a) * $0) }
        // Curve: the text shrinks (or grows) along a quarter turn over a
        // level foot.
        // (lab p3wc: PowerPoint pins the adjustment at 56338; the top peaks at 1.05 a h a
        // little past three quarters across and the foot bows 0.376 a up at both ends;
        // textCurveUp is the mirror image.)
        case "textCurveDown": let a = min(0.56338, adj(45977)); return { (1.05 * a * sin(2 * $0), 1 - 0.376 * a * bow($0)) }
        case "textCurveUp": let a = min(0.56338, adj(45977)); return { (1.05 * a * sin(2 * (1 - $0)), 1 - 0.376 * a * bow($0)) }
        // Stop: the corners cut, as a stop sign's.
        case "textStop":
            let a = adj(25000)
            return { u in let t = a * max(0, max(1 - 3 * u, 3 * u - 2)); return (t, 1 - t) }
        // Fade: the text narrows toward one side.
        case "textFadeRight": let a = adj(33333); return { ($0 * a, 1 - $0 * a) }
        case "textFadeLeft": let a = adj(33333); return { ((1 - $0) * a, 1 - (1 - $0) * a) }
        case "textFadeUp", "textFadeDown": return { _ in (0, 1) }
        // Cascade: the lines climb (or descend) and shrink as they go.
        case "textCascadeUp": let a = max(0.2857, adj(44444)); return { ((1 - a) / 4 * (1 - $0), 1 - (1 - a) * $0) }   // spec: the top runs from a quarter of the band down to the top
        case "textCascadeDown": let a = max(0.2857, adj(44444)); return { ((1 - a) / 4 * $0, a + (1 - a) * $0) }
        default: return nil
        }
    }

    /// How far apart WordArt's lines stand, in heights of a line's box:
    /// the best fit over the corpus's multi-line WordArt (1.0 to 1.6
    /// tried; 1.3 best in sum, ImportWordArtGradient's own best, the
    /// tdf155327 and tdf125085 ones a little further apart).
    static let linePitch = 1.3
    /// Text on an ellipse in PowerPoint's prints (tdf116350's 20 arcs, tdf125582, and a lab
    /// of text circles, test/labs/textcircle): the last line's baseline sits `circleInset` of its
    /// size inside the box's ellipse; each line before it rides a line's pitch (`circlePitch` of
    /// its size and 4.5pt) further out; and every line's letters are set a little closer than
    /// their advances — 1 - spacing x size in points (outer lines a touch less than the innermost).
    static let circleInset = 0.165
    static let circleSpacing = 0.002
    static let archInset = 0.195
    static let archSpacingRise = 0.17
    static let circleSpacingOuter = 0.0035
    static let circlePitch = 0.975
    /// A line of a slide's text on a circle keeps its size only up to this share of its circle's length (lab prints, textcircle).
    static let circleFit = 0.55

    /// The presets whose text follows the area's ellipse.
    static let followsPath: Set<String> = ["textArchUp", "textArchDown", "textCircle", "textButton"]
    /// The presets drawn in bands of their own making.
    private static let banded: Set<String> = ["textDeflateInflate", "textDeflateInflateDeflate", "textRingInside", "textRingOutside",
                                              "textArchUpPour", "textArchDownPour", "textCirclePour", "textButtonPour"]

    static func draws(_ warp: TextWarp) -> Bool { followsPath.contains(warp.preset) || envelope(warp) != nil || banded.contains(warp.preset) }

    private struct Glyph {
        /// The glyph in its plain colour: what is measured, and what is
        /// drawn when the run has no fill of its own.
        let painter: TextPainter
        let text: String
        let style: (Paint) -> Flutter.TextStyle
        let look: RunLook?
        var ink: Rect? { painter.getGlyphInkBounds() }
        /// The width of the face Word sets the character in, where the
        /// stand-in drawn is not that face (Georgia): the glyph is placed
        /// by it, as Word places it.
        var advance: Double? = nil
        /// The font size the glyph was set at, in the canvas's units.
        var size = 0.0
        /// The run's fill is fully transparent: a shadow follows it away.
        var clear = false
        /// The glyph's plain colour.
        var color = Color(0xFF000000)
        /// The font family the glyph was asked for (a slide's circle text stands in from its metrics).
        var face = ""
        /// The family the file asked for (`face` may be the stand-in it resolved to) and whether it is bold.
        var asked = "", bold = false
        /// The pair kerning between this glyph and the next one of its run (negative closes up).
        var kernAfter = 0.0
        var width: Double { advance ?? painter.width }
    }

    /// The warped letters' outlines, gathered to be swept into a solid.
    final class PathBag { let path = Path(); var count = 0 }

    private struct Line {
        var glyphs: [Glyph] = []
        var alignment: ParagraphAlignment = .left
        /// The paragraph's line spacing: a multiple of the 1.2 x size line, or exact points.
        var spacing = 1.0
        var spacingPoints: Double?
        /// Space before, in layout units (lab circle3: it adds to the gap above the line).
        var before = 0.0
        var width: Double { glyphs.reduce(0) { $0 + $1.width } }
        var height: Double { glyphs.map { $0.painter.height }.max() ?? 0 }
    }

    /// A line's glyphs in the order they stand, left to right: a line
    /// whose first strong letter is Hebrew or Arabic runs right to left,
    /// each stretch of Latin letters and digits in it reading forwards
    /// (tdf125085_WordArtFontText's מדינת ישראל came out letter-reversed).
    private static func visualOrder(_ glyphs: [Glyph]) -> [Glyph] {
        func strong(_ g: Glyph) -> Bool? {
            guard let u = g.text.unicodeScalars.first else { return nil }
            if (0x0590 ... 0x08FF).contains(u.value) || (0xFB1D ... 0xFDFF).contains(u.value) || (0xFE70 ... 0xFEFF).contains(u.value) { return true }
            if u.properties.isAlphabetic || ("0" ... "9").contains(Character(u)) { return false }
            return nil
        }
        guard let first = glyphs.lazy.compactMap(strong).first, first else { return glyphs }
        var out: [Glyph] = []
        var i = 0
        // Reversed as a whole, the left-to-right stretches put back.
        var pieces: [[Glyph]] = []
        while i < glyphs.count {
            if strong(glyphs[i]) == false {
                var j = i
                while j < glyphs.count, strong(glyphs[j]) != true { j += 1 }
                // (Trailing neutrals belong to the right-to-left text.)
                var end = j
                while end > i, strong(glyphs[end - 1]) == nil { end -= 1 }
                pieces.append(Array(glyphs[i ..< end]))
                i = end
            } else {
                pieces.append([glyphs[i]])
                i += 1
            }
        }
        for piece in pieces.reversed() { out += piece }
        return out
    }

    /// Draws `shape`'s text in its bend, in the shape's own space (`r` is
    /// its frame). False when the preset is not one this draws.
    /// Letters drawn as real text (not outlines) since the count was last reset: their words are in the page's text
    /// layer already, so no invisible copy is written for them.
    private static var flatLetters = 0

    /// The words of a bent WordArt, for the page's text layer. A letter bent point by point is drawn as an outline,
    /// which holds no text; PowerPoint writes the body once more as invisible text, in its ordinary lines at their
    /// natural size and place, as if the shape were not warped (lo-ShapePlusImage, lo-ShapeTextInflateTop,
    /// lo-tdf125573_FontWorkScaleX, oox-tdf139618, oox-tdf155327: whole lines, never a glyph per row).
    static func paintTextLayer(_ shape: SlideShape, _ r: Rect, _ canvas: any Canvas, pxPerPt px: Double, cache: SlideTextCache) {
        guard flatLetters == 0, shape.warp != nil, !shape.isEmptyText, shape.textSpin == 0,
              let doc = shape.text?.document, let layout = cache.layout(shape, pxPerPt: px, clear: true) else { return }
        let clearDoc = SlideTextCache.clearDocument(doc)
        canvas.save()
        canvas.translate(r.left + cache.textLeft(shape, pxPerPt: px), r.top + cache.textTop(shape, pxPerPt: px))
        layout.paint(canvas, visible: Rect.fromLTWH(0, -10_000, layout.width, layout.totalHeight + 20_000), document: clearDoc, selection: nil, caret: nil)
        canvas.restore()
    }

    static func paint(_ shape: SlideShape, _ r: Rect, _ canvas: any Canvas, pxPerPt px: Double, cache: SlideTextCache) -> Bool {
        flatLetters = 0
        guard let warp = shape.warp, draws(warp), let doc = shape.text?.document, let theme = shape.textTheme else { return false }
        // Text on a path keeps the body's insets; text fitted to the box
        // is fitted to all of it.
        // (PowerPoint's print of text on an ellipse — tdf116350's 20 arcs and a lab
        // of text circles — rides the WHOLE box, not the box inside its insets: the
        // last line's baseline lies 0.165 of its size inside the box's ellipse and
        // each earlier line a line's pitch further out; see `_paintAlongEllipse`.)
        let area = r
        guard area.width > 1, area.height > 1 else { return false }
        let scale = px / theme.pixelsPerPoint
        let keepLooks = shape.runLooks.count == doc.paragraphs.count
        var lines: [Line] = []
        for (pi, p) in doc.paragraphs.enumerated() where !p.text.isEmpty {
            var line = Line()
            line.alignment = p.style.alignment
            line.spacing = p.style.lineSpacing
            line.before = p.style.spaceBefore * scale * theme.pixelsPerPoint
            line.spacingPoints = p.style.lineHeightPoints.map { $0 * scale * theme.pixelsPerPoint }
            // The looks hold while they still cover the paragraph they were read with.
            let units = Array(p.text.utf16)
            var looks = keepLooks ? shape.runLooks[pi] : []
            if looks.reduce(0, { $0 + $1.length }) != units.count {
                // (Typing changed the paragraph: one look the whole shape shares, length aside, still holds for all of its text.)
                var same: RunLook? = nil, uniform = true
                for l in shape.runLooks.joined() {
                    var k = l; k.length = 0
                    if same == nil { same = k } else if same != k { uniform = false; break }
                }
                if uniform, var k = same { k.length = units.count; looks = [k] } else { looks = [] }
            }
            func look(at offset: Int) -> RunLook? {
                var end = 0
                for l in looks { end += l.length; if offset < end { return l.isPlain ? nil : l } }
                return nil
            }
            var at = 0
            for run in p.runs {
                let start = at
                let text = String(decoding: units[at ..< min(units.count, at + run.length)], as: UTF16.self)
                at += run.length
                let base = theme.textStyle(for: run.style, in: p.style, scale: scale)
                var offset = start
                for ch in text {
                    defer { offset += String(ch).utf16.count }
                    guard ch != "\n" else { continue }
                    line.glyphs.append(_glyph(String(ch), base, look(at: offset), family: run.style.fontFamily))
                }
                // PowerPoint kerns a run by its `kern` size where it says one, every pair where it says none.
                if run.style.kerningFrom.map({ $0 > 0 && (base.fontSize ?? 0) / scale >= $0 }) ?? true, text.count > 1 {
                    let n = line.glyphs.count, m = min(n, text.filter { $0 != "\n" }.count)
                    if m > 1 { for j in (n - m) ..< (n - 1) { line.glyphs[j].kernAfter = _pairKern(line.glyphs[j], line.glyphs[j + 1]) } }
                }
            }
            // A wrapping box trims the spaces that end a line (lab wordart-fit2: "Happy "
            // fills the box to the letters' edge); one that does not wrap keeps them.
            if !shape.noWrap {
                while let last = line.glyphs.last, last.text == " ", line.glyphs.count > 1 { last.painter.dispose(); line.glyphs.removeLast() }
            }
            line.glyphs = visualOrder(line.glyphs)
            // PowerPoint wraps warped text to the box (less its insets) BEFORE it bends it
            // (lab wordart-happy p15/17/19: 72 pt "Birthday" in a 330 pt box drops its "y"
            // on a line of its own, and neither line is stretched to the box's width).
            if !shape.noWrap, shape.warp.map({ !Self.followsPath.contains($0.preset) }) ?? false {
                let room = max(1, area.width - shape.drawInsets.left - shape.drawInsets.right)
                var rest = line.glyphs
                while !rest.isEmpty {
                    var w = 0.0, n = 0, lastSpace = -1
                    while n < rest.count, w + rest[n].width <= room + 0.01 || n == 0 {
                        w += rest[n].width
                        if rest[n].text == " " { lastSpace = n }
                        n += 1
                    }
                    var cut = n
                    if n < rest.count {
                        // Cut after the last space that fits; failing one, mid-word.
                        if lastSpace >= 0 { cut = lastSpace + 1 }
                    }
                    var part = Line()
                    part.alignment = line.alignment
                    part.spacing = line.spacing
                    part.spacingPoints = line.spacingPoints
                    part.before = 0
                    part.glyphs = Array(rest[..<cut])
                    rest = Array(rest[cut...])
                    if !rest.isEmpty || true, !shape.noWrap {
                        while let last = part.glyphs.last, last.text == " ", part.glyphs.count > 1 { last.painter.dispose(); part.glyphs.removeLast() }
                    }
                    if !part.glyphs.isEmpty { lines.append(part) }
                }
                continue
            }
            if !line.glyphs.isEmpty { lines.append(line) }
        }
        defer { for l in lines { for g in l.glyphs { g.painter.dispose() } } }
        guard !lines.isEmpty else { return true }
        guard let scene = shape.textScene, !scene.isFlatTurn || scene.bevelW > 0 else {
            // A shadow on the runs (`a:effectLst outerShdw`): the letters again behind them, moved and blurred.
            if lines.contains(where: { $0.glyphs.contains(where: { !$0.clear && $0.text != " " }) }), let sh = doc.paragraphs.lazy.flatMap({ $0.runs }).compactMap({ $0.style.shadow }).first(where: { $0.ground == nil && !$0.glow }) {
                RuleTrace.hit("slide-wordart-text-shadow-is-the-letters-blurred")
                // (In a layer of its own — a picture, as PowerPoint's is — so
                // the PDF holds the letters once.)
                var shadow = Shadow(color: Color(0xFF000000))
                shadow.offset = Offset(sh.dx, sh.dy)
                let layer = Paint()
                layer.colorFilter = ColorFilter(mode: sh.color, .srcIn)
                if sh.blur > 0 { layer.imageFilter = ImageFilterFactory.blur(sigmaX: sh.blur * px / 2, sigmaY: sh.blur * px / 2) }
                canvas.saveLayer(area.inflate(sh.blur * px * 2 + (abs(sh.dx) + abs(sh.dy)) * px + 4), layer)
                _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: shadow, frontless: true)
                canvas.restore()
            }
            if let rf = shape.reflection, rf.onText, shape.textSpin == 0 {
                // A reflection on the runs: the bent word mirrored about the foot of its ink, faded down from it
                // (PowerPoint's print of lab wordart-slides' arched style: one flat mirror under the whole arch).
                let bag = PathBag()
                _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: nil, collect: bag)
                let ink = bag.path.getBounds()
                if bag.count > 0, ink.height > 0 {
                    RuleTrace.hit("slide-wordart-reflection-is-the-bent-word-flipped")
                    let foot = ink.bottom, h = ink.height, top = foot + rf.dist * px
                    let mirror = Rect.fromLTRB(ink.left - 40 * px, top - 2, ink.right + 40 * px, top + h * abs(rf.scaleY) + 40 * px)
                    let layer = Paint()
                    if rf.blur > 0 { layer.imageFilter = ImageFilterFactory.blur(sigmaX: rf.blur * px / 2, sigmaY: rf.blur * px / 2) }
                    canvas.saveLayer(mirror, layer)
                    canvas.save()
                    canvas.clipRect(mirror)
                    canvas.translate(0, 2 * foot + rf.dist * px)
                    canvas.scale(1, -1)
                    _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: nil)
                    canvas.restore()
                    let mask = Paint()
                    mask.blendMode = .dstIn
                    canvas.saveLayer(mirror, mask)
                    let fade = Paint()
                    let y0 = top + rf.startPos * h, y1 = top + rf.endPos * h
                    fade.shader = Gradient(linear: Offset(0, y0), to: Offset(0, max(y1, y0 + 0.01)),
                                           colors: [Color(0xFF000000).withOpacity(rf.startAlpha), Color(0xFF000000).withOpacity(rf.endAlpha)], colorStops: [0, 1])
                    canvas.drawRect(mirror, fade)
                    canvas.restore()
                    canvas.restore()
                }
            }
            _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: nil)
            return true
        }
        // The letters as a solid: the flat word's outlines swept back into
        // a body, turned by the camera and drawn face by face. (A gradient or
        // picture fill, or letters with none, or a host without glyph
        // outlines, keeps the older stack of copies below.)
        if !lines.contains(where: { $0.glyphs.contains(where: { $0.look?.fill != nil || ($0.look?.noFill ?? false) }) }) {
            let bag = PathBag()
            _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: nil, collect: bag)
            if bag.count > 0 {
                let face = doc.paragraphs.lazy.flatMap({ $0.runs }).compactMap({ $0.style.color }).first ?? Color(0xFF808080)
                RuleTrace.hit("slide-wordart-3d-is-the-letters-swept")
                if Extrusion.solid(scene: scene, fill: face, line: scene.contourW > 0 ? scene.contourColor : nil, lineWidth: scene.contourW, outline: bag.path, area, canvas, pxPerPt: px, rim: true) { return true }
            }
        }
        // The letters as a solid: the camera turns the flat word (looked at
        // from the front, orthographically), and the depth trails behind it
        // as a stack of copies in the extrusion colour.
        let lat = -scene.lat * .pi / 180, lon = -scene.lon * .pi / 180, rev = -scene.rev * .pi / 180
        func turn(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double) {
            var qx = x * cos(lon) + z * sin(lon), qz = -x * sin(lon) + z * cos(lon)
            let qy = y * cos(lat) - qz * sin(lat)
            qz = y * sin(lat) + qz * cos(lat)
            _ = qz
            let t = qx
            qx = t
            return (qx * cos(rev) - qy * sin(rev), qx * sin(rev) + qy * cos(rev))
        }
        let ex = turn(1, 0, 0), ey = turn(0, 1, 0), back = turn(0, 0, -scene.depth * px)
        let c = area.center
        canvas.save()
        canvas.transform([ex.0, ex.1, 0, 0, ey.0, ey.1, 0, 0, 0, 0, 1, 0, c.dx - ex.0 * c.dx - ey.0 * c.dy, c.dy - ex.1 * c.dx - ey.1 * c.dy, 0, 1])
        let det = ex.0 * ey.1 - ex.1 * ey.0
        // The depth in the word's own plane, so each copy lands on the screen vector.
        let local = abs(det) > 1e-6 ? Offset((back.0 * ey.1 - back.1 * ey.0) / det, (ex.0 * back.1 - ex.1 * back.0) / det) : Offset(0, 0)
        let side = scene.extrusionColor ?? Color(0xFF808080)
        let steps = max(2, Int((scene.depth * px).rounded(.up)))
        for k in stride(from: steps, through: 1, by: -1) {
            let f = Double(k) / Double(steps)
            var sh = Shadow(color: side)
            sh.offset = Offset(local.dx * f / px, local.dy * f / px)
            _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: sh, frontless: true)
        }
        _paint(lines, warp, area, canvas, pxPerPt: px, cache: cache, shadow: nil)
        canvas.restore()
        return true
    }

    /// A shadow cast under WordArt's letters (VML's `v:shadow` on Word's
    /// WordArt): the letters again in `color`, moved `offset` points and
    /// put through `matrix` — VML's perspective, x' = sxx x + sxy y and
    /// y' = syx x + syy y about `origin` (fractions of the area from its
    /// centre, VML's -0.5 to 0.5).
    struct Shadow {
        var color: Color
        var offset = Offset(0, 0)
        var matrix = (sxx: 1.0, sxy: 0.0, syx: 0.0, syy: 1.0)
        var origin = Offset(0, 0)
        /// DrawingML's `blurRad`, in points: the copy softened.
        var blur = 0.0
    }

    /// WordArt from runs read elsewhere than a slide — a Word document's
    /// VML textpath: each line's runs, as text in a style (its colour the
    /// letters' own) and a look, fitted into `area` by `warp`.
    @discardableResult
    static func paint(lines paragraphs: [[(text: String, style: Flutter.TextStyle, look: RunLook?)]], alignment: ParagraphAlignment,
                      warp: TextWarp, area: Rect, canvas: any Canvas, pxPerPt px: Double, shadow: Shadow? = nil,
                      fitsPath: Bool = false, fitsInk: Bool = false, family: String? = nil, stacksLetters: Bool = false) -> Bool {
        guard draws(warp), area.width > 1, area.height > 1 else { return false }
        var lines: [Line] = []
        for runs in paragraphs {
            var line = Line()
            line.alignment = alignment
            for run in runs {
                for ch in run.text where ch != "\n" { line.glyphs.append(_glyph(String(ch), run.style, run.look, family: family)) }
            }
            line.glyphs = visualOrder(line.glyphs)
            if !line.glyphs.isEmpty { lines.append(line) }
        }
        defer { for l in lines { for g in l.glyphs { g.painter.dispose() } } }
        guard !lines.isEmpty else { return true }
        // Letters stacked one a line (a VML textpath's v-rotate-letters): Word sets each letter's ink a space's
        // advance below the one before, a space taking its own advance more (Word's print, Calibri and Arial).
        var gap: Double?
        if stacksLetters, let run = paragraphs.lazy.flatMap({ $0 }).first {
            let space = _glyph(" ", run.style, run.look, family: family)
            gap = space.width
            space.painter.dispose()
        }
        _paint(lines, warp, area, canvas, pxPerPt: px, cache: nil, shadow: shadow, fitsPath: fitsPath, fitsInk: fitsInk, letterGap: gap)
        return true
    }

    /// One character as WordArt measures and draws it: at `base`'s face and
    /// size on a line one em high.
    /// What the font's kerning takes off the advance of `a` before `b`, from shaping the two together.
    private static func _pairKern(_ a: Glyph, _ b: Glyph) -> Double {
        guard a.width > 0, b.width > 0, a.advance == nil, b.advance == nil, a.text != " ", b.text != " " else { return 0 }
        let fill = Paint(); fill.style = .fill
        let tp = TextPainter(text: TextSpan(text: a.text + b.text, style: a.style(fill)), textDirection: .ltr)
        tp.layout(minWidth: 0, maxWidth: Double.infinity)
        let k = tp.width - a.painter.width - b.painter.width
        return abs(k) < 1e-6 ? 0 : k
    }

    private static func _glyph(_ ch: String, _ base: Flutter.TextStyle, _ look: RunLook?, family: String? = nil) -> Glyph {
        func style(_ paint: Paint) -> Flutter.TextStyle {
            Flutter.TextStyle(fontSize: base.fontSize, fontWeight: base.fontWeight, fontStyle: base.fontStyle, letterSpacing: base.letterSpacing, height: 1.0,
                              foreground: paint, fontFamily: base.fontFamily, fontFamilyFallback: base.fontFamilyFallback)
        }
        let fill = Paint()
        fill.style = .fill
        fill.color = base.color ?? Color(0xFF000000)
        let tp = TextPainter(text: TextSpan(text: ch, style: style(fill)), textDirection: .ltr)
        tp.layout(minWidth: 0, maxWidth: Double.infinity)
        var g = Glyph(painter: tp, text: ch, style: style, look: look)
        g.size = base.fontSize ?? 14
        g.face = base.fontFamily ?? family ?? ""
        g.asked = family ?? base.fontFamily ?? ""
        g.bold = base.fontWeight == .bold || (base.fontWeight.map { $0.value >= 600 } ?? false)
        g.color = base.color ?? Color(0xFF000000)
        g.clear = (base.color?.alpha ?? 255) == 0 && !(look?.fill != nil)
        if RichTextTheme.wordWindowsPages, family?.lowercased() == "georgia", base.fontWeight == nil || base.fontWeight == .normal,
           base.fontStyle != .italic, let u = ch.unicodeScalars.first, ch.unicodeScalars.count == 1,
           u.value >= 32, Int(u.value) - 32 < OfficeFonts.georgiaAdvances.count {
            g.advance = OfficeFonts.georgiaAdvances[Int(u.value) - 32] * (base.fontSize ?? 14)
        }
        return g
    }
    /// One WordArt paint: the letters drawn through `draw`, every letter once in `pass`. The shadow
    /// runs it first, with `shadowPaint` set (every letter in it, filled).
    private struct _PaintPass {
        let lines: [Line], warp: TextWarp, area: Rect, canvas: any Canvas
        let px: Double, cache: SlideTextCache?, shadow: Shadow?, fitsPath: Bool, fitsInk: Bool, collect: PathBag?
        var shadowPaint: Paint? = nil
        // Text on a path is filled letter by letter, each with the whole
        // gradient; text fitted to the box shares one across it.
        let fillsEachGlyph: Bool
        /// Lines stacked by their ink, this far apart (see `paint(lines:...stacksLetters:)`); nil: by the line pitch.
        var letterGap: Double? = nil

    func draw(_ g: Glyph, origin: Offset, x: Offset, y: Offset, map: ((Double, Double) -> Offset)? = nil) {
        var warped: Path? = nil
        if let map, let outline = g.painter.glyphPath() {
            let bent = Path()
            bent.fillType = outline.fillType
            for metric in outline.computeMetrics() {
                let n = max(8, min(900, Int(metric.length / 1.0)))
                var started = false
                for i in 0 ..< n {
                    guard let t = metric.getTangentForOffset(metric.length * Double(i) / Double(n)) else { continue }
                    let p = map(t.position.dx, t.position.dy)
                    if started { bent.lineTo(p.dx, p.dy) } else { bent.moveTo(p.dx, p.dy); started = true }
                }
                if started { bent.close() }
            }
            warped = bent
        }
        let m = [x.dx, x.dy, 0, 0, y.dx, y.dy, 0, 0, 0, 0, 1, 0, origin.dx, origin.dy, 0, 1]
        let det = warped != nil ? 1.0 : x.dx * y.dy - x.dy * y.dx
        guard abs(det) > 1e-9 else { return }
        // (A shadow follows its letter's fill: none under a clear one.)
        if shadowPaint != nil, g.clear { return }
        // Collecting the letters' outlines, as the page sees them, to be drawn as a solid.
        if let collect {
            if let warped { collect.path.addPath(warped, .zero); collect.count += 1 }
            else if let outline = g.painter.glyphPath() { collect.path.addPath(outline.transform(m), .zero); collect.count += 1 }
            return
        }
        /// The glyph again with another paint, through the same map.
        func drawn(_ paint: Paint) {
            if let warped { canvas.drawPath(warped, paint); return }
            let tp = TextPainter(text: TextSpan(text: g.text, style: g.style(paint)), textDirection: .ltr)
            tp.layout(minWidth: 0, maxWidth: Double.infinity)
            tp.paint(canvas, .zero)
            tp.dispose()
        }
        /// The letter in its own colour.
        func plain() {
            if let warped {
                let paint = Paint()
                paint.style = .fill
                paint.color = g.color
                canvas.drawPath(warped, paint)
            } else {
                g.painter.paint(canvas, .zero)
            }
        }
        if warped == nil, g.text != " " { WordArt.flatLetters += 1 }
        canvas.save()
        if warped == nil { canvas.transform(m) }
        if let shadowPaint {
            // The letters' silhouette, outline and all.
            if !(g.look?.noFill ?? false) { drawn(shadowPaint) }
            if g.look?.outline != nil {
                let stroke = Paint()
                stroke.style = .stroke
                stroke.strokeJoin = SlidePainter.join(g.look?.outlineJoin ?? "round")
                stroke.color = shadowPaint.color
                if let outlinePath = g.painter.glyphPath() {
                    canvas.restore()
                    stroke.strokeWidth = max(0.25, (g.look?.outlineWidth ?? 0.75) * px)
                    canvas.drawPath(warped ?? outlinePath.transform(m), stroke)
                    return
                }
                stroke.strokeWidth = max(0.25, (g.look?.outlineWidth ?? 0.75) * px) / max(1e-6, abs(det).squareRoot())
                drawn(stroke)
            }
            canvas.restore()
            return
        }
        if let fill = g.look?.fill {
            // The fill is the whole area's — one gradient across the
            // word, not one a letter — so its shader is set in the
            // area's space: under the inverse of the glyph's map.
            let inv = warped != nil ? nil : [y.dy / det, -x.dy / det, 0, 0, -y.dx / det, x.dx / det, 0, 0, 0, 0, 1, 0,
                       (y.dx * origin.dy - y.dy * origin.dx) / det, (x.dy * origin.dx - x.dx * origin.dy) / det, 0, 1]
            let paint = Paint()
            paint.style = .fill
            paint.color = Color(0xFFFFFFFF)
            if fill.path != nil, fill.stops.contains(where: { $0.color.alpha == 0 }),
               let solid = fill.stops.max(by: { $0.color.alpha < $1.color.alpha })?.color {
                // A path gradient that runs up from a fully clear stop is
                // printed flat by PowerPoint for Windows, in its most opaque
                // stop's colour (ImportWordArtGradient's third "Happy
                // Birthday": plain accent1 where it fades out to nothing).
                paint.color = solid
                drawn(paint)
            } else if fillsEachGlyph, let shader = SlidePainter.gradientShader(fill, Rect.fromLTWH(0, 0, g.width, g.painter.height)) {
                paint.shader = shader
                drawn(paint)
            } else if let shader = SlidePainter.gradientShader(fill, area, pre: inv) {
                paint.shader = shader
                drawn(paint)
            } else if let image = fill.image, let decoded = cache?.image(image) {
                // A picture: tiled at its own size, or stretched over the area.
                let w = Double(decoded.width), h = Double(decoded.height)
                let sx = fill.tiled ? 0.75 * fill.tileScale * px : area.width / max(1, w)
                let sy = fill.tiled ? 0.75 * fill.tileScaleY * px : area.height / max(1, h)
                // A tile's grid starts where its alignment and offset put one tile.
                let ox = fill.tiled ? (area.width - w * sx) * fill.tileAlign.dx + fill.tileOffset.dx * px : 0
                let oy = fill.tiled ? (area.height - h * sy) * fill.tileAlign.dy + fill.tileOffset.dy * px : 0
                let own = [sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, 1, 0, area.left + ox, area.top + oy, 0, 1]
                var local = [Double](repeating: 0, count: 16)
                if let inv { for c in 0 ..< 4 { for r in 0 ..< 4 { for k in 0 ..< 4 { local[c * 4 + r] += inv[k * 4 + r] * own[c * 4 + k] } } } } else { local = own }
                if let shader = try? ImageShader(decoded, .repeated, .repeated, local, filterQuality: .medium) {
                    paint.shader = shader
                    drawn(paint)
                } else {
                    plain()
                }
            } else {
                plain()
            }
        } else if !(g.look?.noFill ?? false) {
            plain()
        }
        if let o = g.look?.outline {
            let stroke = Paint()
            stroke.style = .stroke
            // The line's width is the page's, not the stretched glyph's.
            stroke.strokeWidth = max(0.25, (g.look?.outlineWidth ?? 0.75) * px) / max(1e-6, abs(det).squareRoot())
            stroke.strokeJoin = SlidePainter.join(g.look?.outlineJoin ?? "round")
            stroke.color = o
            if g.look?.outlineDash != nil, let outlinePath = warped ?? g.painter.glyphPath() {
                // A dashed line is cut from the letter's own outline, in its
                // unwarped space: the pattern scales with the line's width,
                // not the letter (PowerPoint's sysDot is 1 wide on, 1 off).
                let round = g.look?.outlineRound ?? false
                if round { stroke.strokeCap = .round }
                canvas.drawPath(SlidePainter.dashed(outlinePath, g.look?.outlineDash, width: stroke.strokeWidth, capped: round), stroke)
            } else if let outlinePath = g.painter.glyphPath() {
                // The letter's outline is carried to the page first and
                // stroked there: a line as wide on every side, where a
                // stroke inside the stretched glyph is thick across the
                // stretch and thin along it (PowerPoint's is even).
                canvas.restore()
                stroke.strokeWidth = max(0.25, (g.look?.outlineWidth ?? 0.75) * px)
                // (Where the letter was bent point by point, the line follows the bent outline the fill does.)
                canvas.drawPath(warped ?? outlinePath.transform(m), stroke)
                return
            } else {
                drawn(stroke)
            }
        }
        canvas.restore()
    }

    /// One drawing of every letter, through `draw`.
    func pass() {
        // DrawingML WordArt fits the visible letters into the text
        // rectangle. Advance bearings and a font's line leading are
        // not part of that rectangle (especially CJK parentheses).
        if fitsInk, let envelope = envelope(warp) {
            let leaning = WordArt.lean(warp)
            let width = lines.map(\.width).max() ?? 0
            let height = lines.map(\.height).max() ?? 0
            var placed: [(glyph: Glyph, origin: Offset)] = []
            var ink: Rect?
            var cursor = 0.0
            for (index, line) in lines.enumerated() {
                let baseline = line.glyphs.map { $0.painter.computeDistanceToActualBaseline(.alphabetic) }.max() ?? 0
                let spare = width - line.width
                var x = line.alignment == .center ? spare / 2 : line.alignment == .right ? spare : 0
                var top = Double(index) * height * linePitch
                if let gap = letterGap {
                    let own = line.glyphs.compactMap { g in g.ink.flatMap { $0.isEmpty ? nil : $0.shift(Offset(0, baseline - g.painter.computeDistanceToActualBaseline(.alphabetic))) } }
                    if let first = own.first {
                        let span = own.dropFirst().reduce(first) { $0.expandToInclude($1) }
                        top = cursor - span.top
                        cursor += span.height + gap
                    } else {
                        cursor += line.width + gap
                    }
                }
                for glyph in line.glyphs {
                    let origin = Offset(x, top + baseline - glyph.painter.computeDistanceToActualBaseline(.alphabetic))
                    placed.append((glyph, origin))
                    if let bounds = glyph.ink?.shift(origin), !bounds.isEmpty {
                        ink = ink.map { $0.expandToInclude(bounds) } ?? bounds
                    }
                    x += glyph.width
                }
            }
            if let ink, ink.width > 0, ink.height > 0 {
                func point(_ x: Double, _ y: Double) -> Offset {
                    let u = (x - ink.left) / ink.width, v = (y - ink.top) / ink.height
                    let edge = envelope(u)
                    return Offset(area.left + (u + (leaning?(u) ?? 0) * v) * area.width, area.top + (edge.top + (edge.bottom - edge.top) * v) * area.height)
                }
                for (glyph, origin) in placed where glyph.width > 0 && glyph.painter.height > 0 {
                    let p00 = point(origin.dx, origin.dy)
                    let p10 = point(origin.dx + glyph.width, origin.dy)
                    let p01 = point(origin.dx, origin.dy + glyph.painter.height)
                    let p11 = point(origin.dx + glyph.width, origin.dy + glyph.painter.height)
                    let x = Offset((p10.dx - p00.dx + p11.dx - p01.dx) / (2 * glyph.width),
                                   (p10.dy - p00.dy + p11.dy - p01.dy) / (2 * glyph.width))
                    let y = Offset((p01.dx - p00.dx + p11.dx - p10.dx) / (2 * glyph.painter.height),
                                   (p01.dy - p00.dy + p11.dy - p10.dy) / (2 * glyph.painter.height))
                    let center = Offset((p00.dx + p10.dx + p01.dx + p11.dx) / 4, (p00.dy + p10.dy + p01.dy + p11.dy) / 4)
                    draw(glyph, origin: Offset(center.dx - x.dx * glyph.width / 2 - y.dx * glyph.painter.height / 2,
                                              center.dy - x.dy * glyph.width / 2 - y.dy * glyph.painter.height / 2), x: x, y: y)
                }
                return
            }
            // A host without the optional ink query keeps the existing
            // advance-box fit instead of losing the shape's text.
        }
        if followsPath.contains(warp.preset) {
            _paintAlongEllipse(lines, warp, area, fits: fitsPath, narrow: fitsInk, slide: cache != nil, pxPerPt: px, { draw($0, origin: $1, x: $2, y: $3) })
            return
        }
        // The bands: one for the whole text, or several — deflate-inflate's
        // first line squeezed above a curve and the rest swelling below it,
        // a ring's two halves. A mirrored band runs right to left, its
        // letters seen from behind; `sides` narrows a band toward its top
        // or bottom.
        typealias Envelope = (Double) -> (top: Double, bottom: Double)
        var bands: [(lines: [Line], env: Envelope, mirrored: Bool, sides: ((Double) -> (Double, Double))?)] = []
        // A pour: the text poured between two arcs of the box's ellipse —
        // across the arc from `start` through `sweep` degrees, from the
        // outer curve in to one at `inner` of its radius (or out, when the
        // letters' feet are on the outside).
        var pour: ((Double, Double) -> Offset)? = nil
        var farPour: ((Double, Double) -> Offset)? = nil   // a ring's second half, on the far side
        func poured(start: Double, sweep: Double, feetOut: Bool) {
            // (Arch Down Pour's ring is thinner at 25000: PowerPoint's print of warps2, overlap .36 at 50000, .91 at 25000.)
            let inner = (warp.adjust.count > 1 ? warp.adjust[1] : (warp.preset == "textArchDownPour" ? 25000 : 50000)) / 100_000
            // (The text runs along the outer ellipse by its length, not by its angle: the two differ on
            // a box wider than tall.)
            let rx = area.width / 2, ry = area.height / 2, steps = 360
            var arc = [0.0]
            for k in 1...steps {
                let a0 = (start + sweep * Double(k - 1) / Double(steps)) * .pi / 180, a1 = (start + sweep * Double(k) / Double(steps)) * .pi / 180
                arc.append(arc[k - 1] + ((rx * (cos(a1) - cos(a0))) * (rx * (cos(a1) - cos(a0))) + (ry * (sin(a1) - sin(a0))) * (ry * (sin(a1) - sin(a0)))).squareRoot())
            }
            func angle(_ u: Double) -> Double {
                let want = max(0, min(1, u)) * (arc.last ?? 1)
                var lo = 0, hi = steps
                while hi - lo > 1 { let mid = (lo + hi) / 2; if arc[mid] <= want { lo = mid } else { hi = mid } }
                let span = arc[hi] - arc[lo], t = span > 0 ? (want - arc[lo]) / span : 0
                return (start + sweep * (Double(lo) + t) / Double(steps)) * .pi / 180
            }
            pour = { u, v in
                let a = angle(u)
                let rho = feetOut ? inner + (1 - inner) * v : 1 - (1 - inner) * v
                return Offset(area.center.dx + area.width / 2 * rho * cos(a), area.center.dy + area.height / 2 * rho * sin(a))
            }
        }
        func bow(_ u: Double) -> Double { (2 * u - 1) * (2 * u - 1) }
        // Every line stands as tall as the fullest band makes it: a band
        // with fewer lines keeps that height and sits in the middle of its
        // envelope (lab wordart-banded: 3 lines of a deflate-inflate leave
        // the lone last line unstretched; 1 + 1 stretches both).
        func centreShortBands() {
            let most = bands.map { $0.lines.count }.max() ?? 1
            for i in bands.indices where bands[i].lines.count < most {
                let env = bands[i].env, share = Double(bands[i].lines.count) / Double(most)
                bands[i].env = { u in
                    let (t, b) = env(u), c = (t + b) / 2, h = (b - t) * share
                    return (c - h / 2, c + h / 2)
                }
            }
        }
        switch warp.preset {
        case "textDeflateInflate":
            let a = (warp.adjust.first ?? 35000) / 100_000
            func mid(_ u: Double) -> Double { 0.5 - (0.5 - a) * (1 - bow(u)) }
            if lines.count == 1 {
                // One line has the upper band alone.
                bands = [(lines, { u in (0, mid(u) - 0.05) }, false, nil)]   // spec: the first curve runs 0.05 above the adjust point
            } else {
                // The lines shared between the two bands, the upper one
                // taking the odd one (lab wordart-banded: 3 lines stand
                // 2 + 1, 4 stand 2 + 2, 5 stand 3 + 2).
                let top = (lines.count + 1) / 2
                bands = [(Array(lines[..<top]), { u in (0, mid(u) - 0.045) }, false, nil),
                         (Array(lines[top...]), { u in (mid(u) + 0.06, 1) }, false, nil)]
                centreShortBands()
            }
        case "textDeflateInflateDeflate":
            // Three bands: pinched, swollen, pinched.
            // The pinch stops short of the middle: at the largest adjusts
            // the upper band reaches 0.59 of the box and the lower one
            // starts 0.07 below it, so the middle band stays a thin strip
            // instead of the curves crossing (lab wordart-banded, adjust
            // 80000: Happy 0-148 pt, Birthday a thin strip, To from 168).
            let a = min((warp.adjust.first ?? 25000) / 100_000, 0.59)
            func upper(_ u: Double) -> Double { 1.0 / 3 - (1.0 / 3 - a) * (1 - bow(u)) }
            func lower(_ u: Double) -> Double { max(1 - upper(u), upper(u) + 0.07) }
            if lines.count < 3 {
                // Fewer lines than bands: the bands from the top down.
                bands = [([lines[0]], { u in (0, upper(u) - (lines.count == 1 ? 0.03 : 0.02)) }, false, nil)]
                if lines.count == 2 { bands.append(([lines[1]], { u in (upper(u) + 0.02, lower(u) - 0.02) }, false, nil)) }
            } else {
                // Shared out from the top, the extra lines to the upper
                // bands first (lab wordart-banded: 4 lines stand 2 + 1 + 1,
                // 5 stand 2 + 2 + 1).
                let n = lines.count, each = n / 3, extra = n % 3
                let first = each + (extra > 0 ? 1 : 0), second = each + (extra > 1 ? 1 : 0)
                bands = [(Array(lines[..<first]), { u in (0, upper(u) - 0.02) }, false, nil),
                         (Array(lines[first ..< first + second]), { u in (upper(u) + 0.02, lower(u) - 0.02) }, false, nil),
                         (Array(lines[(first + second)...]), { u in (lower(u) + 0.02, 1) }, false, nil)]
                centreShortBands()
            }
        case "textRingInside", "textRingOutside":
            // The text round a ring seen from the front: its first half
            // across the near side, the second coming back across the far
            // side, mirrored. Inside the ring the near side is the upper
            // arc; outside it, the lower.
            var all = Line()
            all.glyphs = lines.flatMap(\.glyphs)
            let half = (all.glyphs.count + 1) / 2
            var near = Line(), far = Line()
            near.glyphs = Array(all.glyphs[..<half])
            far.glyphs = Array(all.glyphs[half...])
            // The preset's own geometry (presetTextWarpDefinitions): two full
            // ellipses of the box's width, each `a` of its height tall, one
            // hung from the top and one from the foot. A letter's top follows
            // the first and its foot the second, at the same angle, so each
            // column stands straight. The first half of the text goes round
            // the upper half of the ellipses (the lower one, outside), the
            // second back along the other side, reading the other way.
            let a = max(0.5, min(0.99, (warp.adjust.first ?? 60000) / 100_000))
            let r = a * area.height / 2, rx = area.width / 2
            let top = area.top + r, foot = area.bottom - r
            // The text runs along the ellipse by its length, not its angle.
            var arc = [0.0]
            for k in 1 ... 360 {
                let p0 = Double(k - 1) * .pi / 360, p1 = Double(k) * .pi / 360
                let dx = rx * (cos(p1) - cos(p0)), dy = r * (sin(p1) - sin(p0))
                arc.append(arc[k - 1] + (dx * dx + dy * dy).squareRoot())
            }
            func phi(_ u: Double) -> Double {
                let want = max(0, min(1, u)) * (arc.last ?? 1)
                var lo = 0, hi = 360
                while hi - lo > 1 { let mid = (lo + hi) / 2; if arc[mid] <= want { lo = mid } else { hi = mid } }
                let span = arc[hi] - arc[lo], t = span > 0 ? (want - arc[lo]) / span : 0
                return (Double(lo) + t) * .pi / 360
            }
            func side(_ sign: Double) -> (Double, Double) -> Offset {
                { u, v in
                    let p = phi(u)
                    let y0 = top + sign * r * sin(p), y1 = foot + sign * r * sin(p)
                    return Offset(area.center.dx - rx * cos(p), y0 + (y1 - y0) * v)
                }
            }
            let inside = warp.preset == "textRingInside"
            pour = side(inside ? -1 : 1)
            farPour = side(inside ? 1 : -1)
            bands = [([near], { _ in (0, 1) }, false, nil)]
            if !far.glyphs.isEmpty { bands.append(([far], { _ in (0, 1) }, true, nil)) }
        case "textArchUpPour", "textButtonPour":
            poured(start: 180, sweep: 180, feetOut: false)
            bands = [(lines, { _ in (0, 1) }, false, nil)]
        case "textArchDownPour":
            poured(start: 180, sweep: -180, feetOut: true)
            bands = [(lines, { _ in (0, 1) }, false, nil)]
        case "textCirclePour":
            poured(start: 180, sweep: 360, feetOut: false)
            bands = [(lines, { _ in (0, 1) }, false, nil)]
        default:
            if let env = envelope(warp) {
                var sides: ((Double) -> (Double, Double))? = nil
                let a = (warp.adjust.first ?? 33333) / 100_000
                if warp.preset == "textFadeUp" { sides = { v in (a * (1 - v), 1 - a * (1 - v)) } }
                if warp.preset == "textFadeDown" { sides = { v in (a * v, 1 - a * v) } }
                bands = [(lines, env, false, sides)]
            }
        }
        // textPlain's adjust slants the block: its top and bottom edges slide
        // apart by twice the adjust's distance from the middle, and the
        // text is that much narrower.
        // A wave's second adjust does the same (its `dx`, ±10%): the top
        // edge slides right of the bottom one by twice it when negative
        // (FontWorkScaleX's −5661, its lines leaning right in PowerPoint's
        // print), left when positive.
        let waves: Set<String> = ["textWave1", "textWave2", "textDoubleWave1", "textWave4"]
        let slant = warp.preset == "textPlain" ? 2 * ((warp.adjust.first ?? 50000) / 100_000 - 0.5)
            : waves.contains(warp.preset) && warp.adjust.count >= 2 ? 2 * max(-0.1, min(0.1, warp.adjust[1] / 100_000)) : 0
        // Fitted to the letters there are: with nothing hanging below the
        // line, the line itself is the foot of the band.
        let descends = lines.contains { $0.glyphs.contains { "gjpqyQ,;".containsSubstring($0.text) } }
        // Every line at the widest one's scale, whichever band it is in —
        // but a ring's two halves each go the whole way across.
        let ring = warp.preset.hasPrefix("textRing")
        // (textInflate's two lines stand 1.24 of a line box apart in PowerPoint's print, the
        // inked parts as measured on ImportWordArtGradient's three blocks: ours, at 1.3,
        // 6 pt too far apart with each line 3 to 7% too short.)
        let linePitch = warp.preset == "textInflate" ? 1.24 : WordArt.linePitch
        let widestOfAll = max(1e-6, bands.flatMap(\.lines).map(\.width).max() ?? 1)
        for band in bands {
            let n = Double(band.lines.count)
            let widest = ring ? max(1e-6, band.lines.map(\.width).max() ?? 1) : widestOfAll
            // PowerPoint fits the VISIBLE letters to the box (lab prints,
            // wordart-fit: first letter's ink on the left edge, last one's
            // on the right, capitals on the top, foot on the bottom,
            // whatever the side bearings). Horizontal ink extent over the
            // band's lines, in units of `widest`; vertical, in line boxes.
            var inkU: (Double, Double)? = nil, inkV: (Double, Double)? = nil
            if cache != nil, !ring {
                func extent(_ ls: [Line], _ total: Double) -> (l: Double, r: Double, t: Double, b: Double) {
                    var l = Double.infinity, r = -Double.infinity, t = Double.infinity, b = -Double.infinity
                    for (li, line) in ls.enumerated() {
                        let spare = total - line.width
                        var x = line.alignment == .center ? spare / 2 : line.alignment == .right ? spare : 0
                        for g in line.glyphs {
                            if let k = g.ink, !k.isEmpty, g.painter.height > 0 {
                                var kl = k.left, kr = k.right
                                if let side = WordArtInk.horizontal(face: g.asked, bold: g.bold, g.text) { kl = side.0 * g.size; kr = side.1 * g.size }
                                l = min(l, x + kl); r = max(r, x + kr)
                                var kt = k.top, kb = k.bottom
                                // The stand-in's letters differ in height from the real face's (its "d" outgrows its capitals,
                                // Arial Black's does not): take the real letter's foot and top about the same baseline.
                                if let real = WordArtInk.vertical(face: g.asked, bold: g.bold, g.text) {
                                    let base = g.painter.computeDistanceToActualBaseline(.alphabetic)
                                    kt = base - real.1 * g.size; kb = base - real.0 * g.size
                                }
                                t = min(t, Double(li) * linePitch + kt / g.painter.height)
                                b = max(b, Double(li) * linePitch + kb / g.painter.height)
                            }
                            else if g.width > 0 { l = min(l, x); r = max(r, x + g.width) }  // a space counts by its advance
                            x += g.width
                        }
                    }
                    return (l, r, t, b)
                }
                // Horizontal: every band's lines together (a short first
                // line stays short); vertical: this band's own lines.
                let all = extent(bands.flatMap(\.lines), widest), mine = extent(band.lines, widest)
                if all.r > all.l, mine.b > mine.t {
                    inkU = (all.l / widest, all.r / widest)
                    // Every band is fitted by its own letters' ink.
                    inkV = (mine.t, mine.b)
                }
            }
            func point(_ u: Double, _ v: Double) -> Offset {
                if let pour { return band.mirrored ? (farPour ?? pour)(1 - u, v) : pour(u, v) }
                let u = band.mirrored ? 1 - u : u
                let e = band.env(u)
                let shift = slant >= 0 ? slant * v : -slant * (1 - v)
                var x = u * (1 - abs(slant)) + shift
                if let sides = band.sides { let (l, r) = sides(max(0, min(1, v))); x = l + (r - l) * u }
                return Offset(area.left + x * area.width, area.top + (e.top + (e.bottom - e.top) * v) * area.height)
            }
            for (li, line) in band.lines.enumerated() {
                let total = widest
                let spare = widest - line.width
                var x = line.alignment == .center ? spare / 2 : line.alignment == .right ? spare : 0
                // A line's share of the band is its letters', capital top
                // to descender, not its whole box: what is above the
                // capitals goes outside.
                // Lines stand a line's pitch apart (`pitch`, in heights of
                // a line's box), the gaps between them kept: the band is
                // the first line's capitals to the last one's foot, all of
                // it scaled to fit (ImportWordArtGradient's two lines,
                // 27 pt apart in PowerPoint's print, where squeezed
                // together they ran into each other).
                // (Fitted over the corpus's WordArt, 2026-10-22: the box is
                // one em, so the capitals' top sits only a few hundredths
                // in, and a descender hangs past its foot — Archivo Black's
                // "y" 0.017 em. At 0.13 and 0.03 the letters stood past
                // WordArtBitmapFill's frame top and foot; 20 decks 75.6 →
                // 70.1 in sum, ImportWordArtGradient's two lines 0.9 worse.)
                let above = 0.04, below = descends ? -0.02 : 0.15
                let pitch = linePitch
                var span = (n - 1) * pitch + 1 - above - below
                var top = above
                if let (t, b) = inkV {
                    span = b - t; top = t
                    // Two lines or more stand 0.975 of the box, centred: ink to ink,
                    // ImportWordArtGradient's three blocks end 2 pt in at the top and
                    // 2.3 at the foot in PowerPoint's print (a single line fills it; textPlain's
                    // two lines do not stand in: WordArtDefaultColor and FontText got worse).
                    if n > 1.5, warp.preset == "textInflate" { let pad = span * (1 / 0.975 - 1) / 2; top -= pad; span += 2 * pad }
                }
                let v0 = (Double(li) * pitch - top) / span, v1 = (Double(li) * pitch + 1 - top) / span
                for g in line.glyphs {
                    var u0 = x / total, u1 = (x + g.width) / total
                    if let (l, r) = inkU { u0 = (u0 - l) / (r - l); u1 = (u1 - l) / (r - l) }
                    x += g.width
                    guard g.width > 0, g.painter.height > 0 else { continue }
                    // Each stand-in letter stood on the real letter's foot and top (its capitals are not
                    // the real capitals' height): stretched between them, so a warp that tops out on the real
                    // letters meets the drawn ones.
                    var v0 = v0, v1 = v1
                    if cache != nil, let k = g.ink, !k.isEmpty, k.bottom - k.top > 0.5,
                       let real = WordArtInk.vertical(face: g.asked, bold: g.bold, g.text) {
                        let h = g.painter.height, base = g.painter.computeDistanceToActualBaseline(.alphabetic)
                        func vAt(_ y: Double) -> Double { (Double(li) * pitch + y / h - top) / span }
                        let rt = vAt(base - real.1 * g.size), rb = vAt(base - real.0 * g.size)
                        let per = (rb - rt) / (k.bottom - k.top)
                        v0 = rt + (0 - k.top) * per; v1 = rt + (h - k.top) * per
                    }
                    let p00 = point(u0, v0), p10 = point(u1, v0), p01 = point(u0, v1), p11 = point(u1, v1)
                    let ax = Offset((p10.dx - p00.dx + p11.dx - p01.dx) / 2 / g.width, (p10.dy - p00.dy + p11.dy - p01.dy) / 2 / g.width)
                    let ay = Offset((p01.dx - p00.dx + p11.dx - p10.dx) / 2 / g.painter.height,
                                    (p01.dy - p00.dy + p11.dy - p10.dy) / 2 / g.painter.height)
                    let c = Offset((p00.dx + p10.dx + p01.dx + p11.dx) / 4, (p00.dy + p10.dy + p01.dy + p11.dy) / 4)
                    let o = Offset(c.dx - ax.dx * g.width / 2 - ay.dx * g.painter.height / 2,
                                   c.dy - ax.dy * g.width / 2 - ay.dy * g.painter.height / 2)
                    draw(g, origin: o, x: ax, y: ay, map: cache == nil ? nil : { gx, gy in
                        point(u0 + (u1 - u0) * gx / g.width, v0 + (v1 - v0) * gy / g.painter.height)
                    })
                }
            }
        }
    }
    }


    /// The lines fitted into `area` and drawn: the shadow first, if any,
    /// then the letters.
    private static func _paint(_ lines: [Line], _ warp: TextWarp, _ area: Rect, _ canvas: any Canvas,
                               pxPerPt px: Double, cache: SlideTextCache?, shadow: Shadow?, fitsPath: Bool = false, fitsInk: Bool = false, frontless: Bool = false, collect: PathBag? = nil, letterGap: Double? = nil) {
        var run = _PaintPass(lines: lines, warp: warp, area: area, canvas: canvas, px: px, cache: cache, shadow: shadow, fitsPath: fitsPath, fitsInk: fitsInk, collect: collect, fillsEachGlyph: followsPath.contains(warp.preset))
        run.letterGap = letterGap
        if let shadow {
            let p = Paint()
            p.style = .fill
            p.color = shadow.color
            if shadow.blur > 0 { p.maskFilter = MaskFilter(blur: .normal, shadow.blur * px / 2) }
            run.shadowPaint = p
            let o = Offset(area.center.dx + shadow.origin.dx * area.width, area.center.dy + shadow.origin.dy * area.height)
            let k = shadow.matrix
            canvas.save()
            canvas.translate(shadow.offset.dx * px, shadow.offset.dy * px)
            canvas.transform([k.sxx, k.syx, 0, 0, k.sxy, k.syy, 0, 0, 0, 0, 1, 0,
                              o.dx - k.sxx * o.dx - k.sxy * o.dy, o.dy - k.syx * o.dx - k.syy * o.dy, 0, 1])
            run.pass()
            canvas.restore()
            run.shadowPaint = nil
        }
        if !frontless { run.pass() }
    }

    /// Arch, circle and button: each line at its own size along the
    /// area's ellipse, its baseline on the curve — shrunk only when it is
    /// longer than its stretch of it.
    private static func _paintAlongEllipse(_ lines: [Line], _ warp: TextWarp, _ area: Rect, fits: Bool = false, narrow: Bool = false, slide: Bool = false, pxPerPt: Double = 1,
                                           _ draw: (Glyph, Offset, Offset, Offset) -> Void) {
        // A Word document's own shape text (not a fitted VML path, not a slide) rides an ellipse a
        // few points narrower than the box: lab prints (lo-e8c1ae37, lo-677416be arches) fit
        // 7.6 pt narrower each side (the path works in twentieths); 4.7 pt left lo-677416be at 96.9.
        let rx0 = max(1, area.width / 2 - (narrow && !fits ? 152 : 0)), ry0 = area.height / 2, c = area.center
        /// A line along the arc from `start`, sweeping `sweep` degrees
        /// (clockwise positive, as DrawingML measures).
        func along(_ line: Line, start: Double, sweep: Double, ring: Int = 0, room: Double = 1, bottom: Bool = false, outer: Int = 0) {
            // A slide's line rides inside the box's ellipse by 0.165 of its size, and each
            // line after it (toward the middle) a pitch nearer.
            let size = line.glyphs.map(\.size).max() ?? 0
            func liftFor(_ scale: Double) -> Double {
                // Arch Up / Down, two or more lines (lab warplab2): each line stands 1.2 of its size outside the next, on the same
                // box ellipse inset by 0.195 of its size.
                if slide, ring > 0, warp.preset == "textArchUp" || warp.preset == "textArchDown" {
                    return (warp.preset == "textArchDown" ? 1 : -1) * Self.archInset * size * scale + Double(ring) * 1.2 * size
                }
                return slide ? (warp.preset == "textArchDown" ? Self.circleInset : -Self.circleInset) * size * scale + Double(ring) * (Self.circlePitch * size + 4.5 * pxPerPt) : 0 }
            let offset = false
            let steps = 720
            var lift = liftFor(1)
            var c = c
            var sx = 1.0
            var pts: [Offset] = [], lens: [Double] = [0]
            func build() {
                let rx = max(1, offset ? rx0 : rx0 * sx + lift), ry = max(1, offset ? ry0 : ry0 + lift)
                pts = []; lens = [0]
                for i in 0 ... steps {
                    let a = (start + sweep * Double(i) / Double(steps)) * .pi / 180
                    pts.append(Offset(c.dx + rx * cos(a), c.dy + ry * sin(a)))
                    if i > 0 { lens.append(lens[i - 1] + hypot(pts[i].dx - pts[i - 1].dx, pts[i].dy - pts[i - 1].dy)) }
                }
            }
            build()
            // A slide's arch that has to shrink stands off the ellipse by the shrunk size (p3q: 100 and 200 pt draw one box).
            if slide, ring == 0, warp.preset == "textArchUp" || warp.preset == "textArchDown", line.width > 0, lens[steps] > 0 {
                let f = min(1, lens[steps] / line.width)
                if f < 0.84, size / pxPerPt >= 48 {
                    // PowerPoint's print puts big text on the box's own ellipse, a tenth of the box's height
                    // lower and 4.8% of its width to the right (lab p3q, p3r: four box sizes agree).
                    if warp.preset == "textArchDown" {
                        // Arch down (p3s): centred on the box, a tenth wider than its ellipse, raised.
                        lift = 0; sx = 1.103; c = Offset(c.dx - 0.029 * area.width, c.dy - 0.085 * area.height); build()
                    } else {
                        lift = 0; c = Offset(c.dx + 0.048 * area.width, c.dy + 0.1 * area.height); build()
                    }
                } else if f < 0.84 { lift = liftFor(f); build() }
            }
            // PowerPoint's print (lab warplab1: Arial, three boxes, 24 and 54 pt, glyph centres fit an ellipse
            // to 0.5 pt): the baseline rides the box's own ellipse pulled in (Arch Down: out) by 0.195 of the
            // letters' size, which keep their advances; the text is only shrunk when it is longer than half the
            // box's ellipse, down to that length, and a line longer than the path runs past its ends.
            var archFit: Double?
            var spaced: [Double]?
            if slide, ring == 0 || warp.fromWordArt, line.alignment == .center || warp.fromWordArt, line.width > 0, warp.preset == "textArchUp" || warp.preset == "textArchDown" || warp.preset == "textButton" {
                var per = 0.0, prev = Offset(rx0 * cos(start * .pi / 180), ry0 * sin(start * .pi / 180))
                for i in 1 ... 360 {
                    let a = (start + sweep * Double(i) / 360) * .pi / 180
                    let q = Offset(rx0 * cos(a), ry0 * sin(a))
                    per += hypot(q.dx - prev.dx, q.dy - prev.dy); prev = q
                }
                var f = min(1, per / line.width)
                // fromWordArt text is fitted to the box's own ellipse path, grown as well as shrunk, the run's size ignored
                // (lab fwa1: arch down 3.45x at 49 chars, "Hi" 45x, a circle twice an arch; the print's size is the path
                // length over the line's advance to 0.3%).
                if warp.fromWordArt, warp.preset != "textButton" { f = per / max(line.width, lines.map(\.width).max() ?? 0) }
                archFit = f
                lift = (warp.preset == "textArchDown" || bottom ? 1 : -1) * Self.archInset * size * f
                // Button, four lines (lab warplab2): the first line stands a line pitch (1.2 of its size) outside the second, on the same arc.
                lift += Double(outer) * 1.2 * size
                if warp.fromWordArt { lift += (warp.preset == "textArchDown" ? 1 : -1) * Double(ring) * 1.2 * size * f }
                sx = 1; c = area.center
                let ext = 60.0, dir = sweep < 0 ? -1.0 : 1.0
                let (st, sw) = (start - dir * ext, sweep + dir * 2 * ext)
                let rxl = max(1, rx0 + lift), ryl = max(1, ry0 + lift)
                pts = []; lens = [0]
                for i in 0 ... steps {
                    let a = (st + sw * Double(i) / Double(steps)) * .pi / 180
                    pts.append(Offset(c.dx + rxl * cos(a), c.dy + ryl * sin(a)))
                    if i > 0 { lens.append(lens[i - 1] + hypot(pts[i].dx - pts[i - 1].dx, pts[i].dy - pts[i - 1].dy)) }
                }
                // The letters are spaced along a path a quarter of their size from the baseline, toward their tops.
                let up = (warp.preset == "textArchDown" || bottom ? -1.0 : 1.0) * Self.archSpacingRise * size * f
                let rxs = max(1, rx0 + lift + up), rys = max(1, ry0 + lift + up)
                var sp = [0.0], q = Offset(c.dx + rxs * cos(st * .pi / 180), c.dy + rys * sin(st * .pi / 180))
                for i in 1 ... steps {
                    let a = (st + sw * Double(i) / Double(steps)) * .pi / 180
                    let n = Offset(c.dx + rxs * cos(a), c.dy + rys * sin(a))
                    sp.append(sp[i - 1] + hypot(n.dx - q.dx, n.dy - q.dy)); q = n
                }
                spaced = sp
            }
            let rx = max(1, offset ? rx0 : rx0 * sx + lift), ry = max(1, offset ? ry0 : ry0 + lift)
            let arc = (spaced ?? lens)[steps]
            guard arc > 0, line.width > 0 else { return }
            // (Fitted to its path — VML's `fitshape`/`fitpath`, Word's
            // WordArt — the line runs the arc's whole length, grown or
            // shrunk: F13's 30pt "Arch Up: Open software" spans its
            // 450 x 88 box's upper half in Word's print, about 52pt.)
            // Word sets a Georgia line on a warp at 0.84 of its size (labs: textArch*, textCircle).
            let top = line.glyphs.contains { $0.advance != nil } ? 0.84 : 1.0
            // The letters keep their size (`fit`); a slide's text on a circle only sets them
            // a little closer (`k`, lab prints) — it is the advances that shrink, not the glyphs.
            var fit = fits ? arc / line.width : min(top, arc / line.width)
            if slide, room == 1, warp.preset == "textCircle" { fit = min(fit, Self.circleFit * arc / line.width) }
            let archSpread = slide && (warp.preset == "textArchDown" || (warp.preset == "textArchUp" && line.glyphs.count <= 8)) ? 1.05 : (slide && warp.preset == "textArchUp" ? 0.975 : 1.0)
            // A slide's arch whose text is longer than the arc fills the arc exactly (texteffects shapes
            // 1, 2, 6: the glyph origins span the arc, where the loose-fit spread left 7% short).
            let tight = slide && ring == 0 && fit < 0.97 && (warp.preset == "textArchUp" || warp.preset == "textArchDown")
            var k = tight ? fit : fit * archSpread * (slide ? 1 - (ring > 0 ? Self.circleSpacingOuter : Self.circleSpacing) * size / pxPerPt : 1)
            if let f = archFit { fit = f; k = f }
            let used = line.width * k
            let free = arc * (slide ? room : 1) - used
            var s = line.alignment == .center ? free / 2 : line.alignment == .right ? free : 0
            if warp.fromWordArt, archFit != nil {
                // The path runs past the arc's ends; the text's own span is the arc between them, where its alignment holds.
                let ls = spaced ?? lens, i0 = min(steps / 2, Int((Double(steps) * 60 / max(1, abs(sweep) + 120)).rounded()))
                let span = ls[steps - i0] - ls[i0]
                s = ls[i0] + (line.alignment == .center ? (span - used) / 2 : line.alignment == .right ? span - used : 0)
            }
            func at(_ d: Double) -> (Offset, Offset) {
                let d = max(0, min(arc, d))
                let ls = spaced ?? lens
                var i = ls.firstIndex { $0 >= d } ?? steps
                i = max(1, i)
                let t = (d - ls[i - 1]) / max(1e-9, ls[i] - ls[i - 1])
                let p = Offset(pts[i - 1].dx + (pts[i].dx - pts[i - 1].dx) * t, pts[i - 1].dy + (pts[i].dy - pts[i - 1].dy) * t)
                let len = max(1e-9, hypot(pts[i].dx - pts[i - 1].dx, pts[i].dy - pts[i - 1].dy))
                return (p, Offset((pts[i].dx - pts[i - 1].dx) / len, (pts[i].dy - pts[i - 1].dy) / len))
            }
            for g in line.glyphs {
                let w = g.width * k
                let (p, t) = at(s + w / 2)
                s += w
                guard g.width > 0 else { continue }
                let base = g.painter.computeDistanceToActualBaseline(.alphabetic) * fit
                // Along the tangent, and down its right-hand normal.
                let ax = Offset(t.dx * fit, t.dy * fit), ay = Offset(-t.dy * fit, t.dx * fit)
                let gw = g.width * fit
                var o = Offset(p.dx - t.dx * gw / 2 + t.dy * base, p.dy - t.dy * gw / 2 - t.dx * base)
                if offset {
                    let nx = (p.dx - c.dx) / (rx * rx), ny = (p.dy - c.dy) / (ry * ry), nl = max(1e-9, hypot(nx, ny))
                    o = Offset(o.dx + lift * nx / nl, o.dy + lift * ny / nl)
                }
                draw(g, o, ax, ay)
            }
        }
        /// A slide's Circle text as PowerPoint prints it (lab circle2): the preset's own path from the adjust angle,
        /// the letters rigid on it with their advances laid by arc length, the baseline of the last line a face-specific
        /// share of the size inside the box's ellipse and each earlier line 1.2 sizes further out; text longer than the
        /// path is scaled whole (size, advances, pitch, inset) down to it.
        func circleSlide(_ a: Double) {
            let sweep: Double = a > 180 && a < 360 ? 2 * (360 - a) : a > 0 && a < 180 ? 2 * (180 - a) : 360
            let mid = (a + sweep / 2) * .pi / 180
            let steps = 720
            func curve(_ off: Double) -> (pts: [Offset], lens: [Double]) {
                var pts: [Offset] = [], lens = [0.0]
                for i in 0 ... steps {
                    let t = (a + sweep * Double(i) / Double(steps)) * .pi / 180
                    let nx = ry0 * cos(t), ny = rx0 * sin(t), nl = max(1e-9, hypot(nx, ny))
                    pts.append(Offset(c.dx + rx0 * cos(t) + off * nx / nl, c.dy + ry0 * sin(t) + off * ny / nl))
                    if i > 0 { lens.append(lens[i - 1] + hypot(pts[i].dx - pts[i - 1].dx, pts[i].dy - pts[i - 1].dy)) }
                }
                return (pts, lens)
            }
            let widest = lines.map { $0.glyphs.reduce(0) { $0 + $1.width + $1.kernAfter } }.max() ?? 0
            let path0 = curve(0).lens[steps]
            guard widest > 0, path0 > 0 else { return }
            // fromWordArt text is grown to the path as well (lab fwa1: a circle prints at 73.8 pt, twice the arch's 36.9).
            let f = warp.fromWordArt ? path0 / widest : min(1, path0 / widest)
            for (i, l) in lines.enumerated() {
                let ring = lines.count - 1 - i
                let size = l.glyphs.map(\.size).max() ?? 0
                let face = l.glyphs.first { $0.width > 0 }?.face ?? ""
                // Inset of the baseline: 0.418 - 1.2 x (win descent share of the win line); Arial .190, Times .183, Calibri .152 (lab).
                let inset: Double = SheetPrintMetrics.descent(family: face).flatMap { d in SheetPrintMetrics.ascent(family: face).map { 0.418 - 1.2 * d / ($0 + d) } } ?? 0.19
                // Rings stand one line apart: 1.2 x size x the line spacing, or the exact points (lab circle3, Arial 24/36 pt, 50-200%).
                var off = 0.0
                for m in i ..< max(i, lines.count - 1) {
                    let sz = lines[m].glyphs.map(\.size).max() ?? 0
                    off += lines[m].spacingPoints ?? (1.2 * sz * lines[m].spacing)
                    off += lines[m + 1].before
                }
                let (pts, lens) = curve(off * f)
                let total = lens[steps]
                let w = l.glyphs.reduce(0) { $0 + $1.width + $1.kernAfter } * f
                var s0 = 0.0
                if l.alignment == .center {
                    // the path's middle, by parameter
                    var best = 0, bd = Double.infinity
                    for j in 0 ... steps {
                        let t = (a + sweep * Double(j) / Double(steps)) * .pi / 180
                        let dd = abs(atan2(sin(t - mid), cos(t - mid)))
                        if dd < bd { bd = dd; best = j }
                    }
                    s0 = lens[best] - w / 2
                } else if l.alignment == .right { s0 = total - w }
                func at(_ d: Double) -> (Offset, Offset) {
                    let d = max(0, min(total, d))
                    let j = max(1, lens.firstIndex { $0 >= d } ?? steps)
                    let u = (d - lens[j - 1]) / max(1e-9, lens[j] - lens[j - 1])
                    let p = Offset(pts[j - 1].dx + (pts[j].dx - pts[j - 1].dx) * u, pts[j - 1].dy + (pts[j].dy - pts[j - 1].dy) * u)
                    let len = max(1e-9, hypot(pts[j].dx - pts[j - 1].dx, pts[j].dy - pts[j - 1].dy))
                    return (p, Offset((pts[j].dx - pts[j - 1].dx) / len, (pts[j].dy - pts[j - 1].dy) / len))
                }
                var s = s0
                for g in l.glyphs {
                    let adv = g.width * f
                    let (p, t) = at(s + adv / 2)
                    s += adv + g.kernAfter * f
                    guard g.width > 0 else { continue }
                    let n = Offset(t.dy, -t.dx)
                    let q = Offset(p.dx - n.dx * inset * size * f, p.dy - n.dy * inset * size * f)
                    let base = g.painter.computeDistanceToActualBaseline(.alphabetic) * f
                    let o = Offset(q.dx - t.dx * adv / 2 + n.dx * base, q.dy - t.dy * adv / 2 + n.dy * base)
                    draw(g, o, Offset(t.dx * f, t.dy * f), Offset(-t.dy * f, t.dx * f))
                }
            }
        }
        func angle(_ d: Double) -> Double { (warp.adjust.first ?? d) / 60000 }
        switch warp.preset {
        case "textArchUp":
            let a = angle(10_800_000)
            var sweep = (540 - a).truncatingRemainder(dividingBy: 360) - a
            while sweep <= 0 { sweep += 360 }
            for (i, l) in lines.enumerated() { along(l, start: a, sweep: sweep, ring: lines.count - 1 - i) }
        case "textArchDown":
            let a = angle(0)
            let start = 180 - a
            var sweep = start - a
            while sweep <= 0 { sweep += 360 }
            for (i, l) in lines.enumerated() { along(l, start: start, sweep: -sweep, ring: i) }
        case "textCircle":
            let a = angle(10_800_000)
            if slide { circleSlide(a); return }
            // A slide's circle text that is centred or right-aligned sits in a half circle,
            // the left half (from the bottom) or the right half (from the top) — whichever
            // the start angle is nearer, the right at a tie (lab prints, test/labs/textcircle:
            // 30 and 90 degrees centre on the left, 180 and 270 on the right).
            func gap(_ x: Double, _ y: Double) -> Double { abs(((x - y).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180) }
            let half = gap(a, 90) < gap(a, 270) ? 90.0 : 270.0
            for (i, l) in lines.enumerated() {
                let sits = slide && l.alignment != .left
                along(l, start: sits ? half : a, sweep: 360, ring: lines.count - 1 - i, room: sits ? 0.5 : 1)
            }
        default:   // textButton: over the top, straight across, under the bottom
            let a = angle(10_800_000)
            var sweep = (540 - a).truncatingRemainder(dividingBy: 360) - a
            while sweep <= 0 { sweep += 360 }
            // A slide's lines go to the preset's three paths (lab warplab2): two lines take the top arc and the
            // straight one; three take top, straight, bottom; four put the first two on the top arc (the first
            // a line pitch outside) and then straight, bottom. Beyond four the extra lines are taken to join the top arc.
            let n = lines.count
            for (i, l) in lines.enumerated() {
                let centred = slide && n >= 2 && l.alignment == .center
                if centred, n == 2 ? i == 1 : (n >= 3 && i == n - 2) {
                    let size = l.glyphs.map(\.size).max() ?? 0
                    let base = c.dy + Self.archInset * size
                    var x = c.dx - l.width / 2
                    for g in l.glyphs {
                        draw(g, Offset(x, base - g.painter.computeDistanceToActualBaseline(.alphabetic)), Offset(1, 0), Offset(0, 1))
                        x += g.width
                    }
                } else if centred, n >= 3, i == n - 1 { along(l, start: a, sweep: -(360 - sweep), bottom: true) }
                else if centred, i < max(1, n - 2) { along(l, start: a, sweep: sweep, outer: max(0, n - 3 - i)) }
                else if i == 0 { along(l, start: a, sweep: sweep) }
                else if i == n - 1 { along(l, start: a, sweep: -(360 - sweep)) }
                else {
                    var x = c.dx - l.width / 2
                    for g in l.glyphs {
                        draw(g, Offset(x, c.dy - g.painter.height / 2), Offset(1, 0), Offset(0, 1))
                        x += g.width
                    }
                }
            }
        }
    }
}
