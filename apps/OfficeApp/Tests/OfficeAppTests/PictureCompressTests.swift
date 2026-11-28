import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// Picture Format > Compress Pictures: the resolution and crop arithmetic, the JPEG writer read back by the engine's own
/// decoder, and a compressed picture saved (kept and new) and undone.
final class PictureCompressTests: XCTestCase {
    private func gradient(_ w: Int, _ h: Int) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0 ..< h { for x in 0 ..< w {
            let o = (y * w + x) * 4
            px[o] = UInt8(x * 255 / max(1, w - 1)); px[o + 1] = UInt8(y * 255 / max(1, h - 1)); px[o + 2] = 128
        } }
        return px
    }

    private func load(_ data: Data) throws -> DeckController {
        let (state, theme, package) = try Pptx.read(data)
        let d = DeckController()
        d.load(state, theme: theme, package: package)
        return d
    }

    @MainActor private func decode(_ data: Data) async throws -> (Int, Int, [UInt8]) {
        let att = ImageAttachment(data: data, width: 10, height: 10, name: "x")
        let (img, _) = await SlideTextCache.decode(att)
        let i = try XCTUnwrap(img, "the engine could not read it")
        return (i.width, i.height, [UInt8](try i.toByteData(format: .rawStraightRgba)))
    }

    // 2000 px shown 200 pt wide: 220 ppi wants 611 px; 96 ppi 267 px.
    func testPlanScalesToTheShownSize() throws {
        let p = try XCTUnwrap(PictureCompress.plan(pixelWidth: 2000, pixelHeight: 1000, crop: nil, frame: Size(200, 100), ppi: 220, deleteCropped: true))
        XCTAssertEqual(p.width, 611); XCTAssertEqual(p.height, 306)
        XCTAssertNil(p.crop)
        let e = try XCTUnwrap(PictureCompress.plan(pixelWidth: 2000, pixelHeight: 1000, crop: nil, frame: Size(200, 100), ppi: 96, deleteCropped: false))
        XCTAssertEqual(e.width, 267)
        // Never enlarged; High fidelity with no crop changes nothing.
        XCTAssertNil(PictureCompress.plan(pixelWidth: 200, pixelHeight: 100, crop: nil, frame: Size(400, 200), ppi: 220, deleteCropped: true))
        XCTAssertNil(PictureCompress.plan(pixelWidth: 2000, pixelHeight: 1000, crop: nil, frame: Size(200, 100), ppi: nil, deleteCropped: true))
    }

    func testPlanCutsTheCrop() throws {
        // A quarter off the left and right: the middle 1000 px kept, the crop gone.
        let crop = EdgeInsets(left: 0.25, top: 0, right: 0.25, bottom: 0)
        let p = try XCTUnwrap(PictureCompress.plan(pixelWidth: 2000, pixelHeight: 1000, crop: crop, frame: Size(500, 500), ppi: nil, deleteCropped: true))
        XCTAssertEqual(p.source.x, 500); XCTAssertEqual(p.source.w, 1000); XCTAssertEqual(p.width, 1000); XCTAssertEqual(p.height, 1000)
        XCTAssertNil(p.crop)
        // Not cut: the crop stays and the resolution counts the hidden part (shown 1000 pt wide in all).
        let q = try XCTUnwrap(PictureCompress.plan(pixelWidth: 4000, pixelHeight: 2000, crop: crop, frame: Size(500, 500), ppi: 96, deleteCropped: false))
        XCTAssertEqual(q.source.w, 4000); XCTAssertEqual(q.width, 1333); XCTAssertEqual(q.crop, crop)
        // An outward crop (frame partly empty) is kept, measured against the smaller picture.
        let mixed = EdgeInsets(left: 0.5, top: -0.1, right: 0, bottom: 0)
        let m = try XCTUnwrap(PictureCompress.plan(pixelWidth: 1000, pixelHeight: 1000, crop: mixed, frame: Size(100, 100), ppi: nil, deleteCropped: true))
        XCTAssertEqual(m.source.w, 500)
        XCTAssertEqual(m.crop?.left ?? 1, 0, accuracy: 1e-9); XCTAssertEqual(m.crop?.top ?? 0, -0.1, accuracy: 1e-9)
    }

    func testResampleAveragesAndIgnoresTransparentColour() {
        // 2x1: opaque red beside transparent green: the average is red at half alpha, not a brown.
        let px: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 0]
        let p = PictureCompress.Plan(source: (0, 0, 2, 1), width: 1, height: 1, crop: nil)
        XCTAssertEqual(PictureCompress.resample(px, width: 2, plan: p), [255, 0, 0, 128])
    }

    @MainActor func testJpegReadsBackThroughTheEngine() async throws {
        let w = 37, h = 21
        let px = gradient(w, h)
        let data = JpegEncoder.encode(px, width: w, height: h, quality: 90)
        XCTAssertEqual(SlideTextCache.jpegQuality([UInt8](data)), 90)
        let (dw, dh, back) = try await decode(data)
        XCTAssertEqual(dw, w); XCTAssertEqual(dh, h)
        var worst = 0
        for i in 0 ..< w * h { for c in 0 ..< 3 { worst = max(worst, abs(Int(back[i * 4 + c]) - Int(px[i * 4 + c]))) } }
        XCTAssertLessThan(worst, 24, "JPEG at q90 should stay close to a smooth gradient")
    }

    @MainActor func testCompressKeptAndNewSaveSmallerAndUndo() async throws {
        let w = 1200, h = 900
        let png = MediaPoster.encode(gradient(w, h), width: w, height: h)
        let jpeg = JpegEncoder.encode(gradient(w, h), width: w, height: h, quality: 80)
        let first = DeckController()
        _ = first.addSlide(.blank)
        _ = first.addPicture(ImageAttachment(data: jpeg, width: 200, height: 150, name: "photo.jpg", naturalWidth: 900, naturalHeight: 675),
                             naturalSize: Size(900, 675), at: Rect.fromLTWH(50, 50, 200, 150))
        while first.slides.count > 1 { first.deleteSlide(0) }
        let deck = try load(try Pptx.write(first))
        let kept = try XCTUnwrap(deck.currentSlide.shapes.first { $0.picture != nil })
        XCTAssertNotNil(kept.keptPicture)
        kept.crop = EdgeInsets(left: 0.25, top: 0, right: 0.25, bottom: 0)
        let fresh = deck.addPicture(ImageAttachment(data: png, width: 200, height: 150, name: "chart.png", naturalWidth: 900, naturalHeight: 675),
                                    naturalSize: Size(900, 675), at: Rect.fromLTWH(300, 50, 200, 150))
        let beforeKept = kept.picture!.data.count, beforeFresh = png.count
        let n = await deck.compressPictures(ppi: 96, deleteCropped: true, onlySelected: false)
        XCTAssertEqual(n, 2)
        let k = try XCTUnwrap(kept.picture), f = try XCTUnwrap(fresh.picture)
        XCTAssertLessThan(k.data.count, beforeKept); XCTAssertLessThan(f.data.count, beforeFresh)
        XCTAssertNil(kept.crop, "the cropped-away part is gone, so no crop is left")
        XCTAssertTrue(k.name.hasSuffix(".jpeg")); XCTAssertEqual(f.name, "chart.png")
        let (kw, kh, _) = try await decode(k.data)
        XCTAssertEqual(kw, 267); XCTAssertEqual(kh, 400)  // 600x900 px kept, shown 200x150 pt: 96 ppi needs 267 px across; the shape is kept
        // Saved: the kept element points at the new file and has no srcRect; the old file is not in the package.
        let saved = try load(try Pptx.write(deck))
        let pics = saved.currentSlide.shapes.compactMap(\.picture)
        XCTAssertEqual(pics.count, 2)
        XCTAssertTrue(pics.contains { $0.data == k.data }); XCTAssertTrue(pics.contains { $0.data == f.data })
        let reread = try XCTUnwrap(saved.currentSlide.shapes.first { $0.picture?.data == k.data })
        XCTAssertNil(reread.crop)
        // One undo puts both back.
        deck.undo()
        XCTAssertTrue(deck.currentSlide.shapes.contains { $0.picture?.data.count == beforeKept })
        XCTAssertTrue(deck.currentSlide.shapes.contains { $0.picture?.data == png })
    }
}
