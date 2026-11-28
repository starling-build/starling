import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// S-P0-3: a saved deck keeps its slide ids, sections, comments and rich notes.
final class SlideIdentityTests: XCTestCase {
    private func corpus(_ name: String) throws -> Data {
        let path = "/data/corpus-cache/test/corpus/pptx/decks/\(name)"
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("\(name) not in the corpus cache") }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }
    private func roundTrip(_ d: DeckController) throws -> PptxPackage { PptxPackage(try Zip.read(try Pptx.write(d))) }
    private func presentation(_ p: PptxPackage) -> String { String(data: p.parts["ppt/presentation.xml"]!, encoding: .utf8)! }
    private func slideIds(_ pres: String) -> [Int] {
        pres.components(separatedBy: "<p:sldId id=\"").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
    }
    private func sections(_ pres: String) -> [(name: String, ids: [Int])] {
        pres.components(separatedBy: "<p14:section name=\"").dropFirst().map { chunk in
            let name = String(chunk.prefix { $0 != "\"" })
            let ids = chunk.components(separatedBy: "<p14:sldId id=\"").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
            return (name, ids)
        }
    }
    private func load(_ data: Data) throws -> DeckController {
        let (state, theme, package) = try Pptx.read(data)
        let d = DeckController()
        d.load(state, theme: theme, package: package)
        return d
    }

    func testSlidesKeepTheirIdsAndSectionsFollowAnAddedSlide() throws {
        let d = try load(try corpus("lo-slide-sections.pptx"))
        _ = d.addSlide()
        let pres = presentation(try roundTrip(d))
        XCTAssertEqual(slideIds(pres).prefix(7), [401, 405, 377, 366, 402, 403, 404])
        XCTAssertEqual(slideIds(pres).count, 8)
        XCTAssertTrue(slideIds(pres).contains(309))
        let s = sections(pres)
        XCTAssertEqual(s.map(\.name), ["Default Section", "section-demo"])
        XCTAssertEqual(s[0].ids, [401, 405, 377, 366])
        XCTAssertEqual(s[1].ids.count, 4, "the new slide joins the section of the slide before it")
        XCTAssertEqual(Set(s.flatMap(\.ids)), Set(slideIds(pres)))
    }

    func testSectionsFollowAMovedAndADeletedSlide() throws {
        let d = try load(try corpus("lo-slide-sections.pptx"))
        d.deleteSlide(0)          // 401 goes
        d.moveSlide(2, to: 0)     // 402 first: now a first-section slide
        let pres = presentation(try roundTrip(d))
        let ids = slideIds(pres)
        XCTAssertEqual(ids, [402, 377, 366, 403, 404, 309])
        let s = sections(pres)
        // A slide dragged to the top joins the first section, as in PowerPoint; the sections keep their order.
        XCTAssertEqual(s.map(\.name), ["Default Section", "section-demo"])
        XCTAssertEqual(s[0].ids, [402, 377, 366])
        XCTAssertEqual(s[1].ids, [403, 404, 309])
        XCTAssertEqual(Set(s.flatMap(\.ids)), Set(ids))
    }

    func testCommentsSurviveASave() throws {
        let d = try load(try corpus("45545_Comment.pptx"))
        _ = d.addSlide()
        let out = try roundTrip(d)
        let comments = out.parts.keys.filter { $0.hasPrefix("ppt/comments/") }
        XCTAssertEqual(comments.count, 2)
        XCTAssertNotNil(out.parts["ppt/commentAuthors.xml"])
        for part in comments {
            XCTAssertTrue(out.parts.keys.contains { $0.hasPrefix("ppt/slides/_rels/") && String(data: out.parts[$0]!, encoding: .utf8)!.contains((part as NSString).lastPathComponent) },
                          "a slide points at \(part)")
        }
        // A second save keeps them too.
        let again = try roundTrip(try load(try Pptx.write(d)))
        XCTAssertEqual(again.parts.keys.filter { $0.hasPrefix("ppt/comments/") }.count, 2)
    }

    /// Every internal relationship target exists, and no slide-owned part (an embedding, a drawing, a chart, comments) is named by two parts.
    private func assertWholeAndUnshared(_ p: PptxPackage, file: StaticString = #filePath, line: UInt = #line) {
        var owners: [String: String] = [:]
        for k in p.parts.keys.sorted() where k.hasSuffix(".rels") {
            let source = k.replacingOccurrences(of: "_rels/", with: "").replacingOccurrences(of: ".rels", with: "")
            for r in p.rels(source) where !r.external {
                XCTAssertNotNil(p.parts[r.target], "\(source) points at missing \(r.target)", file: file, line: line)
                if PptxWriterCopy.isOwned(r.target) {
                    if let o = owners[r.target], o != source { XCTFail("\(r.target) is shared by \(o) and \(source)", file: file, line: line) }
                    owners[r.target] = source
                }
            }
        }
    }

    func testADuplicatedCommentedSlideCarriesItsComments() throws {
        let d = try load(try corpus("45545_Comment.pptx"))
        let before = try roundTrip(d).parts.keys.filter { $0.hasPrefix("ppt/comments/") }.count
        XCTAssertGreaterThan(before, 0)
        d.duplicateSlide(0)
        let out = try roundTrip(d)
        let comments = out.parts.keys.filter { $0.hasPrefix("ppt/comments/") }
        XCTAssertGreaterThan(comments.count, before, "the copy owns a comments part of its own")
        assertWholeAndUnshared(out)
        let again = try roundTrip(try load(try Pptx.write(d)))
        XCTAssertEqual(again.parts.keys.filter { $0.hasPrefix("ppt/comments/") }.count, comments.count)
    }

    func testRichNotesKeepTheirLook() throws {
        let d = DeckController()
        d.newDeck()
        let slide = d.slides[0]
        var cs = CharStyle(); cs.bold = true; cs.italic = true
        slide.notes.load(RichDocument(paragraphs: [RichParagraph(text: "Say this loudly", runs: [Run(length: 15, style: cs)], style: RichParagraphStyle())]))
        let out = try roundTrip(d)
        let notes = String(data: out.parts["ppt/notesSlides/notesSlide1.xml"]!, encoding: .utf8)!
        XCTAssertTrue(notes.contains("b=\"1\"") && notes.contains("i=\"1\""), "bold and italic are written")
        let back = try load(try Pptx.write(d))
        XCTAssertTrue(back.slides[0].notes.document.paragraphs[0].runs.contains { $0.style.bold && $0.style.italic })
    }

    /// S-PI-1b: Change Picture on a picture read from a file swaps its pixels in one undo step, keeps its place (the new
    /// proportions fitted inside the old frame, centred), its alt text, and drops the old crop; the saved file holds the new pixels.
    func testChangePictureKeepsThePlaceAndAltTextAndSavesTheNewPixels() throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGNgYPgPRAAFAgH/wSuWnwAAAABJRU5ErkJggg==")!
        let d = try load(try Pptx.write(SlidesSample.make()))
        let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
        d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
        d.selectShapes([pic])
        d.setAltText("Bands")
        d.cropPictures(aspect: 1)
        let old = try XCTUnwrap(pic.picture), box = pic.frame, oldCrop = try XCTUnwrap(pic.crop)
        d.changePictures(to: ImageAttachment(data: png, width: 1.5, height: 0.75, name: "wide.png", naturalWidth: 1.5, naturalHeight: 0.75))
        XCTAssertEqual(pic.picture?.data, png)
        XCTAssertNil(pic.crop)
        XCTAssertEqual(pic.frame.width, box.width, accuracy: 0.001, "a 2:1 picture in a square box takes its width")
        XCTAssertEqual(pic.frame.height, box.width / 2, accuracy: 0.001)
        XCTAssertEqual(pic.frame.center.dx, box.center.dx, accuracy: 0.001)
        XCTAssertEqual(pic.frame.center.dy, box.center.dy, accuracy: 0.001)
        XCTAssertEqual(pic.altText, "Bands")
        d.undo()
        let back = try XCTUnwrap(d.currentSlide.shapes.first { $0.picture != nil })
        XCTAssertEqual(back.picture?.id, old.id, "one undo step brings the old picture back")
        XCTAssertEqual(back.crop?.left ?? -1, oldCrop.left, accuracy: 0.001)
        XCTAssertEqual(back.frame, box)
        d.redo()
        let out = try roundTrip(d)
        XCTAssertTrue(out.parts.contains { $0.key.hasPrefix("ppt/media/") && $0.value == png }, "the new pixels are saved")
        let again = try load(try Pptx.write(d))
        let read = try XCTUnwrap(again.slides.flatMap(\.shapes).first { $0.picture != nil })
        XCTAssertEqual(read.picture?.data, png)
        XCTAssertNil(read.crop)
        XCTAssertEqual(read.altText, "Bands")
        XCTAssertEqual(read.frame.width / read.frame.height, 2, accuracy: 0.01)
    }

    func testCropHandlesCutThePictureWhereItStandsAndSave() throws {
        // The left handle moved 20 pt in on a 200 pt frame with no crop: a tenth cut off the left, the picture unmoved.
        let c = DeckController.cropAfterHandle(nil, old: Rect.fromLTWH(100, 50, 200, 100), new: Rect.fromLTWH(120, 50, 180, 100), handle: 7)
        XCTAssertEqual(c.left, 0.1, accuracy: 1e-9)
        XCTAssertEqual(c.right, 0)
        // Already cropped by half across: a frame 100 pt wide shows a picture 200 pt wide, so 10 pt more is 5 percent.
        let c2 = DeckController.cropAfterHandle(EdgeInsets(left: 0.25, top: 0, right: 0.25, bottom: 0), old: Rect.fromLTWH(0, 0, 100, 50),
                                                new: Rect.fromLTWH(0, 0, 90, 40), handle: 4)
        XCTAssertEqual(c2.right, 0.30, accuracy: 1e-9)
        XCTAssertEqual(c2.bottom, 0.20, accuracy: 1e-9)
        XCTAssertEqual(c2.left, 0.25, accuracy: 1e-9)
        // Outward past the picture pads (a negative share), as PowerPoint's crop does.
        XCTAssertEqual(DeckController.cropAfterHandle(nil, old: Rect.fromLTWH(0, 0, 100, 50), new: Rect.fromLTWH(0, -10, 100, 60), handle: 1).top, -0.2, accuracy: 1e-9)

        // Sliding the picture 10 pt right under a 100 pt frame showing half of it gives 5 percent back on the left.
        let pan = DeckController.cropAfterPan(EdgeInsets(left: 0.25, top: 0.1, right: 0.25, bottom: 0.1), frame: Rect.fromLTWH(0, 0, 100, 80), by: Offset(10, -10))
        XCTAssertEqual(pan.left, 0.20, accuracy: 1e-9)
        XCTAssertEqual(pan.right, 0.30, accuracy: 1e-9)
        XCTAssertEqual(pan.top, 0.2, accuracy: 1e-9)
        XCTAssertEqual(pan.bottom, 0.0, accuracy: 1e-9)

        let d = try load(try Pptx.write(SlidesSample.make()))
        let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
        d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
        d.selectShapes([pic])
        d.beginCrop()
        XCTAssertTrue(d.cropping === pic)
        let f0 = pic.frame, crop0 = pic.crop
        d.beginFrameEdit()
        let mid = Rect.fromLTRB(f0.left + f0.width / 8, f0.top, f0.right, f0.bottom)
        d.setCropLive(pic, crop0: crop0, frame0: f0, frame: mid, handle: 7)
        let f1 = Rect.fromLTRB(f0.left + f0.width / 4, f0.top, f0.right, f0.bottom)
        d.setCropLive(pic, crop0: crop0, frame0: f0, frame: f1, handle: 7)
        d.endFrameEdit()
        XCTAssertEqual(pic.crop?.left ?? 0, (crop0?.left ?? 0) + 0.25 * (1 - (crop0?.left ?? 0) - (crop0?.right ?? 0)), accuracy: 1e-6)
        XCTAssertEqual(pic.frame, f1)
        d.undo()
        let back = try XCTUnwrap(d.currentSlide.shapes.first { $0.picture != nil })
        XCTAssertEqual(back.frame, f0, "the whole drag is one undo step")
        XCTAssertEqual(back.crop, crop0)
        d.redo()
        let again = try load(try Pptx.write(d))
        let read = try XCTUnwrap(again.slides.flatMap(\.shapes).first { $0.picture != nil })
        XCTAssertEqual(read.crop?.left ?? 0, pic.crop?.left ?? -1, accuracy: 1e-4)
        XCTAssertEqual(read.frame.width, f1.width, accuracy: 0.01)
        // Crop mode ends when the selection moves on.
        let now = try XCTUnwrap(d.currentSlide.shapes.first { $0.picture != nil })
        d.selectShapes([now]); d.beginCrop()
        XCTAssertNotNil(d.cropping)
        d.selectShapes([])
        XCTAssertNil(d.cropping)
    }

    func testPictureTransparencyIsOneUndoStepAndSaves() throws {
        func picture(_ d: DeckController) throws -> SlideShape {
            let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
            d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
            d.selectShapes([pic])
            return pic
        }
        func blips(_ data: Data) throws -> [String] {
            let package = PptxPackage(try Zip.read(data))
            return package.parts.keys.sorted().filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.flatMap { part -> [String] in
                let xml = String(decoding: package.parts[part] ?? Data(), as: UTF8.self)
                return xml.components(separatedBy: "<a:blip ").dropFirst().map { String($0.prefix(200)) }
            }
        }
        let d = try load(try Pptx.write(SlidesSample.make()))
        let pic = try picture(d)
        XCTAssertEqual(pic.pictureAlpha, 1)
        d.setPictureTransparency(30)
        XCTAssertEqual(pic.pictureAlpha, 0.7, accuracy: 1e-9)
        d.undo()
        XCTAssertEqual(try picture(d).pictureAlpha, 1, "one undo step")
        d.redo()
        // The picture as read, its element kept: the transparency is patched into its blip.
        let saved = try Pptx.write(d)
        XCTAssertEqual(try blips(saved).filter { $0.containsSubstring("alphaModFix amt=\"70000\"") }.count, 1)
        let again = try load(saved)
        XCTAssertEqual(try picture(again).pictureAlpha, 0.7, accuracy: 1e-6)
        // Changed again on the re-read picture: one alphaModFix, the new amount; back to 0 % removes it.
        again.setPictureTransparency(50)
        let twice = try Pptx.write(again)
        XCTAssertEqual(try blips(twice).filter { $0.containsSubstring("alphaModFix") }.count, 1)
        XCTAssertEqual(try picture(try load(twice)).pictureAlpha, 0.5, accuracy: 1e-6)
        again.setPictureTransparency(0)
        XCTAssertEqual(try blips(try Pptx.write(again)).filter { $0.containsSubstring("alphaModFix") }.count, 0)
        XCTAssertEqual(try picture(try load(try Pptx.write(again))).pictureAlpha, 1)
        // A picture written fresh (no kept element) carries it too.
        let fresh = try picture(again)
        fresh.keptPicture = nil
        again.setPictureTransparency(65)
        XCTAssertEqual(try picture(try load(try Pptx.write(again))).pictureAlpha, 0.35, accuracy: 1e-6)
    }

    func testPictureBorderAndEffectsSaveOnKeptAndNewPictures() throws {
        func picture(_ d: DeckController) throws -> SlideShape {
            let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
            d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
            d.selectShapes([pic])
            return pic
        }
        func spPr(_ data: Data) throws -> [String] {
            let package = PptxPackage(try Zip.read(data))
            return package.parts.keys.sorted().filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.flatMap { part -> [String] in
                let xml = String(decoding: package.parts[part] ?? Data(), as: UTF8.self)
                return xml.components(separatedBy: "<p:pic>").dropFirst().map { String($0.components(separatedBy: "</p:spPr>")[0]) }
            }
        }
        func check(_ d: DeckController, _ why: String) throws {
            let saved = try Pptx.write(d)
            let pics = try spPr(saved).filter { $0.containsSubstring("a:outerShdw") }
            XCTAssertEqual(pics.count, 1, why)
            let x = pics.first ?? ""
            let ln = x.rangeOfSubstring("<a:ln w=\"38100\"")?.lowerBound, fx = x.rangeOfSubstring("<a:effectLst>")?.lowerBound
            let geom = x.rangeOfSubstring("<a:prstGeom")?.lowerBound
            XCTAssertNotNil(ln, why); XCTAssertNotNil(fx, why); XCTAssertNotNil(geom, why)
            if let ln, let fx, let geom { XCTAssertTrue(geom < ln && ln < fx, "spPr order: geometry, line, effects (\(why))") }
            XCTAssertTrue(x.containsSubstring("<a:glow rad=\"127000\">"), why)
            XCTAssertTrue(x.containsSubstring("<a:softEdge rad=\"63500\"/>"), why)
            XCTAssertTrue(x.containsSubstring("<a:prstDash val=\"dash\"/>"), why)
            let back = try picture(try load(saved))
            XCTAssertEqual(back.outline, Color(0xFFC00000), why)
            XCTAssertEqual(back.outlineWidth, 3, accuracy: 1e-6, why)
            XCTAssertEqual(back.outlineDash, "dash", why)
            XCTAssertNotNil(back.shadow, why)
            XCTAssertEqual(back.glowRadius ?? 0, 10, accuracy: 1e-6, why)
            XCTAssertEqual(back.softEdge ?? 0, 5, accuracy: 1e-6, why)
        }
        let d = try load(try Pptx.write(SlidesSample.make()))
        let pic = try picture(d)
        XCTAssertNotNil(pic.keptPicture)
        d.setOutline(Color(0xFFC00000))
        d.setOutlineWidth(3)
        d.setOutlineDash("dash")
        d.setShadow(ShapeEffectPresets.shadow(angle: 45))
        d.setGlow(radius: 10, color: Color(0xFF4472C4))
        d.setSoftEdge(5)
        d.undo()
        XCTAssertNil(try picture(d).softEdge, "each choice is one undo step")
        d.redo()
        // A picture read from the file keeps its element: the line and the effects are patched into its spPr.
        try check(d, "kept")
        // Saved again after a reload, still one ln and one effectLst.
        let again = try load(try Pptx.write(d))
        let twice = try spPr(try Pptx.write(again)).filter { $0.containsSubstring("a:outerShdw") }.first ?? ""
        XCTAssertEqual(twice.components(separatedBy: "<a:effectLst>").count, 2)
        XCTAssertEqual(twice.components(separatedBy: "<a:ln ").count, 2)
        // Removing them takes them out of the file.
        _ = try picture(again)
        again.clearEffects()
        again.setOutline(nil)
        XCTAssertEqual(try spPr(try Pptx.write(again)).filter { $0.containsSubstring("a:outerShdw") || $0.containsSubstring("a:glow") }.count, 0)
        // A new picture (no kept element) is written with them too.
        try picture(d).keptPicture = nil
        try check(d, "new")
    }

    func testPictureCorrectionsAreOneUndoStepAndSave() throws {
        func picture(_ d: DeckController) throws -> SlideShape {
            let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
            d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
            d.selectShapes([pic])
            return pic
        }
        func blips(_ data: Data) throws -> [String] {
            let package = PptxPackage(try Zip.read(data))
            return package.parts.keys.sorted().filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.flatMap { part -> [String] in
                let xml = String(decoding: package.parts[part] ?? Data(), as: UTF8.self)
                return xml.components(separatedBy: "<a:blip ").dropFirst().map { String($0.prefix(200)) }
            }
        }
        let d = try load(try Pptx.write(SlidesSample.make()))
        let pic = try picture(d)
        XCTAssertNil(pic.pictureLevels)
        d.setPictureCorrection(brightness: 20, contrast: -40)
        XCTAssertEqual(pic.pictureBrightness, 0.2, accuracy: 1e-9)
        XCTAssertEqual(pic.pictureContrast, -0.4, accuracy: 1e-9)
        XCTAssertEqual(pic.pictureLevels ?? [], PptxReader.lumLevels(bright: 0.2, contrast: -0.4) ?? [1], "the picture is drawn with the new levels")
        d.undo()
        XCTAssertEqual(try picture(d).pictureBrightness, 0, "one undo step")
        XCTAssertNil(try picture(d).pictureLevels)
        d.redo()
        // The kept element gets one a:lum with the pair; a re-read picture has them back.
        let saved = try Pptx.write(d)
        XCTAssertEqual(try blips(saved).filter { $0.containsSubstring("<a:lum bright=\"20000\" contrast=\"-40000\"/>") }.count, 1)
        let again = try load(saved)
        XCTAssertEqual(try picture(again).pictureBrightness, 0.2, accuracy: 1e-6)
        XCTAssertEqual(try picture(again).pictureContrast, -0.4, accuracy: 1e-6)
        // Only the contrast changed: the brightness stays, still one a:lum; both back to 0 removes it.
        again.setPictureCorrection(contrast: 40)
        let twice = try Pptx.write(again)
        XCTAssertEqual(try blips(twice).filter { $0.containsSubstring("a:lum") }.count, 1)
        XCTAssertEqual(try picture(try load(twice)).pictureBrightness, 0.2, accuracy: 1e-6)
        XCTAssertEqual(try picture(try load(twice)).pictureContrast, 0.4, accuracy: 1e-6)
        again.setPictureCorrection(brightness: 0, contrast: 0)
        XCTAssertEqual(try blips(try Pptx.write(again)).filter { $0.containsSubstring("a:lum") }.count, 0)
        XCTAssertNil(try picture(again).pictureLevels)
        // A picture written fresh (no kept element) carries it too, beside its transparency.
        let fresh = try picture(again)
        fresh.keptPicture = nil
        again.setPictureTransparency(30)
        again.setPictureCorrection(brightness: -20)
        let written = try blips(try Pptx.write(again))
        XCTAssertEqual(written.filter { $0.containsSubstring("<a:alphaModFix amt=\"70000\"/><a:lum bright=\"-20000\"/></a:blip>") }.count, 1)
        XCTAssertEqual(try picture(try load(try Pptx.write(again))).pictureBrightness, -0.2, accuracy: 1e-6)
    }

    func testACroppedAndTurnedPictureKeepsItsRecolouring() throws {
        var package = PptxPackage(try Zip.read(try Pptx.write(SlidesSample.make())))
        let part = try XCTUnwrap(package.parts.keys.first { $0.hasPrefix("ppt/slides/slide") && !$0.contains("_rels")
            && String(data: package.parts[$0]!, encoding: .utf8)!.contains("<p:pic>") })
        var xml = String(data: package.parts[part]!, encoding: .utf8)!
        let blip = try XCTUnwrap(xml.range(of: "<a:blip r:embed=\"[^\"]+\"/>", options: .regularExpression))
        let tag = String(xml[blip])
        xml.replaceSubrange(blip, with: String(tag.dropLast(2)) + "><a:duotone><a:srgbClr val=\"FF0000\"/><a:srgbClr val=\"0000FF\"/></a:duotone></a:blip>")
        package.parts[part] = Data(xml.utf8)
        let d = try load(try Zip.write(package.parts.keys.sorted().map { ZipEntry(name: $0, data: package.parts[$0]!) }) )
        let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
        d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
        d.selectShapes([pic])
        d.cropPictures(aspect: 1)
        d.setRotationLive(pic, 90)
        let out = try roundTrip(d)
        let saved = out.parts.keys.compactMap { k -> String? in
            guard k.hasPrefix("ppt/slides/slide"), !k.contains("_rels") else { return nil }
            let t = String(data: out.parts[k]!, encoding: .utf8)!
            return t.contains("<p:pic>") ? t : nil
        }.first ?? ""
        XCTAssertTrue(saved.contains("<a:duotone>"), "the recolouring survives the crop and the turn")
        XCTAssertTrue(saved.contains("<a:srcRect"), "the crop is written")
        XCTAssertTrue(saved.contains("rot=\"5400000\""), "the turn is written")
    }
    func testCropToShapeIsOneUndoStepAndSavesInPlace() throws {
        func picture(_ d: DeckController) throws -> SlideShape {
            let pic = try XCTUnwrap(d.slides.flatMap(\.shapes).first { $0.picture != nil })
            d.select(try XCTUnwrap(d.slides.firstIndex { $0.shapes.contains { $0 === pic } }))
            d.selectShapes([pic])
            return pic
        }
        func geoms(_ data: Data) throws -> [String] {
            let package = PptxPackage(try Zip.read(data))
            return package.parts.keys.sorted().filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.flatMap { part -> [String] in
                let xml = String(decoding: package.parts[part] ?? Data(), as: UTF8.self)
                return xml.components(separatedBy: "<p:pic>").dropFirst().map { (pic: String) -> String in
                    let tail: String = pic.components(separatedBy: "<p:spPr>").dropFirst().first ?? ""
                    let spPr: String = tail.components(separatedBy: "</p:spPr>").first ?? ""
                    let count: Int = spPr.components(separatedBy: "prstGeom").count - 1
                    let after: String = spPr.components(separatedBy: "prst=\"").dropFirst().first ?? ""
                    let name: String = String(after.prefix { $0 != "\"" })
                    return "\(count):\(name)"
                }
            }
        }
        let d = try load(try Pptx.write(SlidesSample.make()))
        let pic = try picture(d)
        XCTAssertNil(pic.pictureGeometry)
        d.setPictureGeometry(.ellipse)
        XCTAssertEqual(pic.pictureGeometry, .ellipse)
        d.undo()
        XCTAssertNil(try picture(d).pictureGeometry, "one undo step")
        d.redo()
        // The picture as read, its element kept: the one outline in it is the oval.
        let saved = try Pptx.write(d)
        XCTAssertEqual(try geoms(saved), ["2:ellipse"])
        let again = try load(saved)
        XCTAssertEqual(try picture(again).pictureGeometry, .ellipse)
        // Back to a rectangle: no shape kept, and nothing written twice.
        again.setPictureGeometry(.rect)
        let rect = try Pptx.write(again)
        XCTAssertEqual(try geoms(rect), ["2:rect"])
        XCTAssertNil(try picture(try load(rect)).pictureGeometry)
    }

    /// Writes the Picture Border / Picture Effects lab when PICLOOK_LAB_OUT names a file and PICLOOK_LAB_PNG a picture
    /// (skipped otherwise). Six pictures: four read back from a first save (kept elements, patched in place), two added
    /// after the reload (written new). README beside the deck in test/lab/piclook.
    /// Picture Effects > Bevel and 3-D Rotation: saved into the picture's spPr (kept pictures patched in place, new ones
    /// written), after its border and effects, and read back.
    func testPictureBevelAndRotationSave() throws {
        func image() -> ImageAttachment {
            ImageAttachment(data: MediaPoster.encode([UInt8](repeating: 200, count: 8 * 6 * 4), width: 8, height: 6),
                            width: 200, height: 150, name: "p.png", naturalWidth: 8, naturalHeight: 6)
        }
        func cell(_ i: Int) -> Rect { Rect.fromLTWH(40 + Double(i) * 220, 100, 200, 150) }
        func pics(_ d: DeckController) -> [SlideShape] { d.currentSlide.shapes.filter { $0.picture != nil } }
        func spPrs(_ data: Data) throws -> [String] {
            let package = PptxPackage(try Zip.read(data))
            let xml = String(decoding: package.parts["ppt/slides/slide1.xml"] ?? Data(), as: UTF8.self)
            return xml.components(separatedBy: "<p:pic>").dropFirst().map { String($0.components(separatedBy: "</p:spPr>")[0]) }
        }
        let first = DeckController()
        _ = first.addSlide(.blank)
        while first.slides.count > 1 { first.deleteSlide(0) }
        for i in 0..<3 { _ = first.addPicture(image(), naturalSize: Size(8, 6), at: cell(i)) }
        // The third saved new with a bevel and a border.
        first.selectShapes([pics(first)[2]]); first.setOutline(Color(0xFF4472C4))
        first.setBevel(ShapeBevel(width: 6, height: 6, preset: "relaxedInset"))
        let d = try load(try Pptx.write(first))
        let kept = pics(d)
        XCTAssertEqual(kept.count, 3)
        XCTAssertEqual(kept[2].bevel?.preset, "relaxedInset", "a picture's bevel is read")
        XCTAssertEqual(kept[2].keptPicture?.bevelEdited, false, "a read picture starts unedited")
        // Kept: a bevel; a 3-D rotation; the bevel taken off. New: both.
        d.selectShapes([kept[0]]); d.setBevel(ShapeBevel(width: 6, height: 6, preset: "angle"))
        d.selectShapes([kept[1]]); d.setCamera("isometricRightUp")
        d.selectShapes([kept[2]]); d.setBevel(nil)
        let p4 = d.addPicture(image(), naturalSize: Size(8, 6), at: cell(3))
        d.selectShapes([p4]); d.setBevel(ShapeBevel(width: 6, height: 6, preset: "circle")); d.setCamera("perspectiveFront")
        let saved = try Pptx.write(d)
        let xml = try spPrs(saved)
        XCTAssertEqual(xml.count, 4)
        XCTAssertTrue(xml[0].containsSubstring("<a:bevelT") && xml[0].containsSubstring("prst=\"angle\""))
        XCTAssertTrue(xml[1].containsSubstring("<a:camera prst=\"isometricRightUp\"/>"))
        XCTAssertFalse(xml[2].containsSubstring("bevelT"), "the bevel taken off is gone")
        XCTAssertTrue(xml[2].containsSubstring("<a:ln"), "its border stays")
        XCTAssertTrue(xml[3].containsSubstring("prst=\"circle\"") && xml[3].containsSubstring("<a:camera prst=\"perspectiveFront\""))
        for x in xml {
            // spPr order: line, effects, scene3d, sp3d.
            let at = ["<a:ln", "<a:effectLst", "<a:scene3d", "<a:sp3d"].compactMap { x.rangeOfSubstring($0)?.lowerBound }
            XCTAssertEqual(at, at.sorted())
            XCTAssertLessThanOrEqual(x.components(separatedBy: "<a:scene3d").count, 2)
        }
        let back = pics(try load(saved))
        XCTAssertEqual(back[0].bevel?.preset, "angle")
        XCTAssertEqual(back[1].scene3d?.cameraName, "isometricRightUp")
        XCTAssertNil(back[2].bevel)
        XCTAssertEqual(back[3].scene3d?.cameraName, "perspectiveFront")
        // Undone, the rotation is gone again.
        d.undo(); d.undo()
        XCTAssertNil(try spPrs(try Pptx.write(d))[3].rangeOfSubstring("perspectiveFront"))
    }

    func testWritePicture3DLab() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["PIC3D_LAB_OUT"], let png = env["PICLOOK_LAB_PNG"] else { throw XCTSkip("no PIC3D_LAB_OUT") }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: png))
        func image() -> ImageAttachment {
            ImageAttachment(data: bytes, width: 200, height: 150, name: "picture.png", naturalWidth: 400, naturalHeight: 300)
        }
        func cell(_ i: Int) -> Rect { Rect.fromLTWH(80 + Double(i % 3) * 290, 70 + Double(i / 3) * 250, 220, 165) }
        let first = DeckController()
        _ = first.addSlide(.blank)
        for i in 0..<4 { _ = first.addPicture(image(), naturalSize: Size(400, 300), at: cell(i)) }
        let fourth = try XCTUnwrap(first.currentSlide.shapes.last)
        first.selectShapes([fourth]); first.setBevel(ShapeBevel(width: 6, height: 6, preset: "circle"))
        while first.slides.count > 1 { first.deleteSlide(0) }
        let d = try load(try Pptx.write(first))
        let kept = d.currentSlide.shapes.filter { $0.picture != nil }
        XCTAssertEqual(kept.count, 4)
        d.selectShapes([kept[0]]); d.setBevel(ShapeBevel(width: 6, height: 6, preset: "angle"))
        d.selectShapes([kept[1]]); d.setCamera("isometricRightUp")
        d.selectShapes([kept[2]]); d.setOutline(Color(0xFFC00000)); d.setOutlineWidth(3)
        d.setBevel(ShapeBevel(width: 6, height: 6, preset: "softRound")); d.setCamera("perspectiveContrastingLeftFacing")
        d.selectShapes([kept[3]]); d.setBevel(nil)
        let p5 = d.addPicture(image(), naturalSize: Size(400, 300), at: cell(4))
        d.selectShapes([p5]); d.setBevel(ShapeBevel(width: 6, height: 6, preset: "cross"))
        let p6 = d.addPicture(image(), naturalSize: Size(400, 300), at: cell(5))
        d.selectShapes([p6]); d.setCamera("obliqueTopLeft")
        for (i, t) in ["1 kept: Angle bevel", "2 kept: Isometric Right Up rotation", "3 kept: red 3 pt border, Soft Round bevel, perspective contrasting left",
                       "4 kept: Circle bevel removed", "5 new: Cross bevel", "6 new: Oblique Top Left rotation"].enumerated() {
            let r = cell(i)
            d.addTextBox(text: t, at: Rect.fromLTWH(r.left - 20, r.top - 50, r.width + 40, 40))
        }
        try Pptx.write(d).write(to: URL(fileURLWithPath: out))
    }

    func testWritePictureLookLab() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["PICLOOK_LAB_OUT"], let png = env["PICLOOK_LAB_PNG"] else { throw XCTSkip("no PICLOOK_LAB_OUT") }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: png))
        func image() -> ImageAttachment {
            ImageAttachment(data: bytes, width: 200, height: 150, name: "picture.png", naturalWidth: 400, naturalHeight: 300)
        }
        func cell(_ i: Int) -> Rect { Rect.fromLTWH(80 + Double(i % 3) * 290, 70 + Double(i / 3) * 250, 220, 165) }
        func label(_ d: DeckController, _ i: Int, _ text: String) {
            let r = cell(i)
            d.addTextBox(text: text, at: Rect.fromLTWH(r.left - 20, r.top - 50, r.width + 40, 40))
        }
        // First save: four plain pictures, except the fourth (green border and a reflection).
        let first = DeckController()
        _ = first.addSlide(.blank)
        for i in 0..<4 { _ = first.addPicture(image(), naturalSize: Size(400, 300), at: cell(i)) }
        let fourth = try XCTUnwrap(first.currentSlide.shapes.last)
        first.selectShapes([fourth])
        first.setOutline(Color(0xFF00B050)); first.setOutlineWidth(4.5)
        first.setReflection(ShapeEffectPresets.reflection(ShapeEffectPresets.reflections[4]))
        while first.slides.count > 1 { first.deleteSlide(0) }
        let d = try load(try Pptx.write(first))
        let kept = d.currentSlide.shapes.filter { $0.picture != nil }
        XCTAssertEqual(kept.count, 4); XCTAssertTrue(kept.allSatisfy { $0.keptPicture != nil })
        // 1. Kept: red 3 pt dashed border.
        d.selectShapes([kept[0]]); d.setOutline(Color(0xFFC00000)); d.setOutlineWidth(3); d.setOutlineDash("dash")
        // 2. Kept: blue 6 pt border and the Offset: Bottom Right shadow.
        d.selectShapes([kept[1]]); d.setOutline(Color(0xFF4472C4)); d.setOutlineWidth(6)
        d.setShadow(ShapeEffectPresets.shadow(angle: 45))
        // 3. Kept: orange 18 pt glow and 10 pt soft edges, no border.
        d.selectShapes([kept[2]]); d.setGlow(radius: 18, color: ShapeEffectPresets.glowColor(Color(0xFFED7D31))); d.setSoftEdge(10)
        // 4. Kept, already styled: border taken off, reflection kept, 5 pt soft edges added.
        d.selectShapes([kept[3]]); d.setOutline(nil); d.setSoftEdge(5)
        // 5. New: black 1 pt round-dot border and the centred shadow.
        let p5 = d.addPicture(image(), naturalSize: Size(400, 300), at: cell(4))
        d.selectShapes([p5]); d.setOutline(Color(0xFF000000)); d.setOutlineWidth(1); d.setOutlineDash("sysDot")
        d.setShadow(ShapeEffectPresets.shadow(angle: nil))
        // 6. New: purple 2.25 pt border and the tight touching reflection.
        let p6 = d.addPicture(image(), naturalSize: Size(400, 300), at: cell(5))
        d.selectShapes([p6]); d.setOutline(Color(0xFF7030A0)); d.setOutlineWidth(2.25)
        d.setReflection(ShapeEffectPresets.reflection(ShapeEffectPresets.reflections[0]))
        for (i, t) in ["1 kept: red 3 pt dash border", "2 kept: blue 6 pt border, shadow bottom right",
                       "3 kept: orange 18 pt glow, 10 pt soft edges", "4 kept: green border removed, reflection kept, 5 pt soft edges",
                       "5 new: black 1 pt round dot, centred shadow", "6 new: purple 2.25 pt border, tight reflection"].enumerated() {
            label(d, i, t)
        }
        try Pptx.write(d).write(to: URL(fileURLWithPath: out))
    }
}
