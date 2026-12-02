// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge
import Foundation

/// A sheet draws its chart in pixels with the chart's text already enlarged by 4/3 (`statedTextScaled`), but the chart painter
/// strokes its lines at their stated widths in points times a scale of 1: a 2.25 pt line came out 2.25 px, which is 1.69 pt on the
/// page, and a 0.75 pt gridline 0.56. Excel for Windows' print has 2.25 and 0.75. This canvas draws every stroke 4/3 as wide as the
/// painter asks, so a width in points is that many points on the page (fills, text and clips pass through untouched).
final class PointStrokeCanvas: Canvas {
    let base: any Canvas
    /// What a stroke's width is multiplied by: 96 / 72 for pixels drawn at 100%.
    let factor: Double
    init(_ base: any Canvas, factor: Double = 4.0 / 3) { self.base = base; self.factor = factor }

    /// The paint with its stroke widened, drawn, and put back as it was.
    @inline(__always) private func widened(_ paint: Paint, _ draw: () -> Void) {
        guard paint.style == .stroke else { draw(); return }
        let was = paint.strokeWidth
        paint.strokeWidth = was * factor
        draw()
        paint.strokeWidth = was
    }

    func save() { base.save() }
    func saveLayer(_ bounds: Rect?, _ paint: Paint) { base.saveLayer(bounds, paint) }
    func restore() { base.restore() }
    func restoreToCount(_ count: Int) { base.restoreToCount(count) }
    func getSaveCount() -> Int { base.getSaveCount() }
    func translate(_ dx: Double, _ dy: Double) { base.translate(dx, dy) }
    func scale(_ sx: Double, _ sy: Double?) { base.scale(sx, sy) }
    func rotate(_ radians: Double) { base.rotate(radians) }
    func skew(_ sx: Double, _ sy: Double) { base.skew(sx, sy) }
    func transform(_ matrix4: [Double]) { base.transform(matrix4) }
    func getTransform() -> [Double] { base.getTransform() }
    func clipRect(_ rect: Rect, clipOp: ClipOp, doAntiAlias: Bool) { base.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias) }
    func clipRRect(_ rrect: RRect, doAntiAlias: Bool) { base.clipRRect(rrect, doAntiAlias: doAntiAlias) }
    func clipRSuperellipse(_ rsuperellipse: RSuperellipse, doAntiAlias: Bool) { base.clipRSuperellipse(rsuperellipse, doAntiAlias: doAntiAlias) }
    func clipPath(_ path: Path, doAntiAlias: Bool) { base.clipPath(path, doAntiAlias: doAntiAlias) }
    func getLocalClipBounds() -> Rect { base.getLocalClipBounds() }
    func getDestinationClipBounds() -> Rect { base.getDestinationClipBounds() }
    func drawColor(_ color: Color, _ blendMode: BlendMode) { base.drawColor(color, blendMode) }
    func drawLine(_ p1: Offset, _ p2: Offset, _ paint: Paint) { widened(paint) { base.drawLine(p1, p2, paint) } }
    func drawPaint(_ paint: Paint) { base.drawPaint(paint) }
    func drawRect(_ rect: Rect, _ paint: Paint) { widened(paint) { base.drawRect(rect, paint) } }
    func drawRRect(_ rrect: RRect, _ paint: Paint) { widened(paint) { base.drawRRect(rrect, paint) } }
    func drawDRRect(_ outer: RRect, _ inner: RRect, _ paint: Paint) { widened(paint) { base.drawDRRect(outer, inner, paint) } }
    func drawRSuperellipse(_ rsuperellipse: RSuperellipse, _ paint: Paint) { widened(paint) { base.drawRSuperellipse(rsuperellipse, paint) } }
    func drawOval(_ rect: Rect, _ paint: Paint) { widened(paint) { base.drawOval(rect, paint) } }
    func drawCircle(_ c: Offset, _ radius: Double, _ paint: Paint) { widened(paint) { base.drawCircle(c, radius, paint) } }
    func drawArc(_ rect: Rect, _ startAngle: Double, _ sweepAngle: Double, _ useCenter: Bool, _ paint: Paint) {
        widened(paint) { base.drawArc(rect, startAngle, sweepAngle, useCenter, paint) }
    }
    func drawPath(_ path: Path, _ paint: Paint) { widened(paint) { base.drawPath(path, paint) } }
    func drawImage(_ image: Image, _ offset: Offset, _ paint: Paint) { base.drawImage(image, offset, paint) }
    func drawImageRect(_ image: Image, _ src: Rect, _ dst: Rect, _ paint: Paint) { base.drawImageRect(image, src, dst, paint) }
    func drawImageNine(_ image: Image, _ center: Rect, _ dst: Rect, _ paint: Paint) { base.drawImageNine(image, center, dst, paint) }
    func drawPicture(_ picture: any Picture) { base.drawPicture(picture) }
    func drawParagraph(_ paragraph: any Paragraph, _ offset: Offset) { base.drawParagraph(paragraph, offset) }
    func drawPoints(_ pointMode: PointMode, _ points: [Offset], _ paint: Paint) { widened(paint) { base.drawPoints(pointMode, points, paint) } }
    func drawRawPoints(_ pointMode: PointMode, _ points: [Float], _ paint: Paint) { widened(paint) { base.drawRawPoints(pointMode, points, paint) } }
    func drawVertices(_ vertices: Vertices, _ blendMode: BlendMode, _ paint: Paint) { base.drawVertices(vertices, blendMode, paint) }
    func drawAtlas(_ atlas: Image, _ transforms: [RSTransform], _ rects: [Rect], _ colors: [Color]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {
        base.drawAtlas(atlas, transforms, rects, colors, blendMode, cullRect, paint)
    }
    func drawRawAtlas(_ atlas: Image, _ rstTransforms: [Float], _ rects: [Float], _ colors: [Int32]?, _ blendMode: BlendMode?, _ cullRect: Rect?, _ paint: Paint) {
        base.drawRawAtlas(atlas, rstTransforms, rects, colors, blendMode, cullRect, paint)
    }
    func drawShadow(_ path: Path, _ color: Color, _ elevation: Double, _ transparentOccluder: Bool) { base.drawShadow(path, color, elevation, transparentOccluder) }
}
