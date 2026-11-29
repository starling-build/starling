import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

final class AnimationTests: XCTestCase {
    func testPlanGroupsAndProgress() {
        let a = [
            ShapeAnimation(shapeId: 1, effect: .fade),
            ShapeAnimation(shapeId: 2, effect: .zoom, start: .withPrevious),
            ShapeAnimation(shapeId: 3, effect: .flyIn, start: .afterPrevious, duration: 1),
            ShapeAnimation(shapeId: 4, effect: .appear),
        ]
        let plan = AnimationPlan(a)
        XCTAssertFalse(plan.autoStart)
        XCTAssertEqual(plan.groups.count, 2)
        XCTAssertEqual(plan.groups[0].map(\.begin), [0, 0, 0.5], "after previous waits for the fade")
        XCTAssertEqual(plan.length(0), 1.5)
        XCTAssertEqual(AnimationPlan.clickNumbers(a), [1, 1, 1, 2])
        // Before the first click every animated shape is hidden.
        let before = plan.reveals(played: 0, elapsed: nil)
        XCTAssertEqual(Set(before.whole.keys), [1, 2, 3, 4])
        XCTAssertTrue(before.whole.values.allSatisfy { $0.progress == 0 })
        // A second into group 0: the fade done, the fly half way.
        let mid = plan.reveals(played: 0, elapsed: 1.0)
        XCTAssertNil(mid.whole[1], "done: drawn as it is")
        XCTAssertEqual(mid.whole[3]?.progress ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mid.whole[4]?.progress, 0, "the next click's shape still waits")
        XCTAssertEqual(Set(plan.reveals(played: 1, elapsed: nil).whole.keys), [4])

        let auto = AnimationPlan([ShapeAnimation(shapeId: 1, effect: .fade, start: .afterPrevious)])
        XCTAssertTrue(auto.autoStart)
    }

    func testOurTimingReadsBack() throws {
        let animations = [
            ShapeAnimation(shapeId: 10, paragraph: 0, effect: .flyIn, direction: .left),
            ShapeAnimation(shapeId: 10, paragraph: 1, effect: .flyIn, direction: .left),
            ShapeAnimation(shapeId: 11, effect: .wipe, start: .withPrevious, direction: .top, duration: 1, delay: 0.25),
            ShapeAnimation(shapeId: 12, effect: .zoom, start: .afterPrevious),
            ShapeAnimation(shapeId: 13, effect: .appear),
            ShapeAnimation(shapeId: 14, effect: .fade, duration: 2),
        ]
        let xml = AnimationXML.write(animations, spid: { $0 + 100 }, textShapes: [10, 11])
        XCTAssertTrue(xml.contains("<p:bldP spid=\"110\" grpId=\"0\" build=\"p\"/>"))
        XCTAssertTrue(xml.contains("<p:bldP spid=\"111\" grpId=\"0\" animBg=\"1\"/>"))
        let read = try XCTUnwrap(AnimationXML.read(try XCTUnwrap(XNode.parse(Data(xml.utf8)))))
        XCTAssertEqual(read.map(\.spid), [110, 110, 111, 112, 113, 114])
        XCTAssertEqual(read.map { var a = $0.animation; a.shapeId = $0.spid - 100; return a }, animations)
    }

    func testDeckKeepsTheFilesTimingUntilEdited() throws {
        let deck = SlidesSample.make()
        var package = PptxPackage(try Zip.read(try Pptx.write(deck)))
        // Mark slide 6's timing: kept, the mark survives a save.
        var slide6 = String(data: package.parts["ppt/slides/slide6.xml"]!, encoding: .utf8)!
        slide6 = slide6.replacingOccurrences(of: "nodeType=\"tmRoot\"", with: "nodeType=\"tmRoot\" accel=\"0\"")
        package.parts["ppt/slides/slide6.xml"] = Data(slide6.utf8)
        var entries: [ZipEntry] = []
        for (k, v) in package.parts { entries.append(ZipEntry(name: k, data: v)) }
        var (state, theme, pkg) = try Pptx.read(try Zip.write(entries))
        XCTAssertEqual(state.slides[5].animations.map(\.effect), [.fade, .zoom])
        XCTAssertEqual(state.slides[1].animations.compactMap(\.paragraph), [0, 1, 2])

        func written(_ s: DeckState) throws -> String {
            let out = PptxPackage(try Zip.read(try PptxWriter.write(s, theme: theme, package: pkg)))
            return String(data: out.parts["ppt/slides/slide6.xml"]!, encoding: .utf8)!
        }
        XCTAssertTrue(try written(state).contains("accel=\"0\""), "unchanged: as read")
        state.slides[5].animations[0].duration = 1
        let edited = try written(state)
        XCTAssertFalse(edited.contains("accel=\"0\""), "edited: our own tree")
        XCTAssertTrue(edited.contains("dur=\"1000\""))
    }

    func testTimingThisAppDoesNotModelIsKeptAndLocked() throws {
        let deck = SlidesSample.make()
        var package = PptxPackage(try Zip.read(try Pptx.write(deck)))
        var slide6 = String(data: package.parts["ppt/slides/slide6.xml"]!, encoding: .utf8)!
        slide6 = slide6.replacingOccurrences(of: "presetClass=\"entr\"", with: "presetClass=\"mediacall\"")
        package.parts["ppt/slides/slide6.xml"] = Data(slide6.utf8)
        var entries: [ZipEntry] = []
        for (k, v) in package.parts { entries.append(ZipEntry(name: k, data: v)) }
        let (state, theme, pkg) = try Pptx.read(try Zip.write(entries))
        let opened = DeckController()
        opened.load(state, theme: theme, package: pkg)
        opened.select(5)
        XCTAssertTrue(opened.currentSlide.animationsKept)
        XCTAssertFalse(opened.canAnimate)
        opened.selectShapes([opened.currentSlide.shapes[1]])
        opened.setEntrance(.fade)
        XCTAssertTrue(opened.currentSlide.animations.isEmpty, "not editable here")
        let out = String(data: PptxPackage(try Zip.read(try Pptx.write(opened))).parts["ppt/slides/slide6.xml"]!, encoding: .utf8)!
        XCTAssertTrue(out.contains("presetClass=\"mediacall\""), "written back as read")
    }

    func testDeletingAndDuplicating() {
        let deck = SlidesSample.make()
        deck.select(5)
        let box = deck.currentSlide.shapes.first { $0.preset == .roundRect }!
        deck.duplicateSlide(5)
        let copy = deck.currentSlide
        XCTAssertEqual(copy.animations.count, 2)
        XCTAssertTrue(copy.animations.allSatisfy { a in copy.shapes.contains { $0.id == a.shapeId } }, "aimed at the copies")
        deck.select(5)
        deck.selectShapes([box])
        deck.deleteSelection()
        XCTAssertEqual(deck.currentSlide.animations.map(\.effect), [.zoom], "the box's fade went with it")
        deck.undo()
        XCTAssertEqual(deck.currentSlide.animations.map(\.effect), [.fade, .zoom])
    }

    func testByParagraphAndBack() {
        let deck = SlidesSample.make()
        deck.select(1)
        let body = deck.currentSlide.shapes.first { $0.role == .body }!
        deck.selectShapes([body])
        XCTAssertTrue(deck.selectionByParagraph)
        deck.setByParagraph(false)
        XCTAssertEqual(deck.currentSlide.animations.map(\.paragraph), [nil])
        deck.setEntrance(.wipe)
        deck.setByParagraph(true)
        XCTAssertEqual(deck.currentSlide.animations.map(\.paragraph), [0, 1, 2])
        XCTAssertEqual(Set(deck.currentSlide.animations.map(\.effect)), [.wipe])
    }

    func testEmphasisExitPathAndTriggerReadBack() throws {
        let animations = [
            ShapeAnimation(shapeId: 1, effect: .spin, amount: -90),
            ShapeAnimation(shapeId: 1, effect: .growShrink, start: .withPrevious, amount: 2),
            ShapeAnimation(shapeId: 2, effect: .pulse),
            ShapeAnimation(shapeId: 2, effect: .teeter, start: .afterPrevious),
            ShapeAnimation(shapeId: 3, effect: .transparency, amount: 0.25),
            ShapeAnimation(shapeId: 3, effect: .flyOut, direction: .right),
            ShapeAnimation(shapeId: 4, effect: .wipeOut, direction: .top),
            ShapeAnimation(shapeId: 4, effect: .fadeOut, start: .withPrevious),
            ShapeAnimation(shapeId: 5, effect: .zoomOut),
            ShapeAnimation(shapeId: 5, effect: .disappear, start: .afterPrevious),
            ShapeAnimation(shapeId: 6, effect: .lines, direction: .left),
            ShapeAnimation(shapeId: 6, effect: .circle),
            ShapeAnimation(shapeId: 7, effect: .customPath, path: "M 0 0 C 0.1 0 0.2 0.1 0.2 0.2 L 0 0.3 E"),
            ShapeAnimation(shapeId: 8, effect: .fade, trigger: 1),
            ShapeAnimation(shapeId: 8, effect: .spin, trigger: 1),
            ShapeAnimation(shapeId: 9, effect: .zoomOut, trigger: 2),
        ]
        let xml = AnimationXML.write(animations, spid: { $0 + 100 }, textShapes: [])
        XCTAssertTrue(xml.contains("presetClass=\"emph\""))
        XCTAssertTrue(xml.contains("presetClass=\"exit\""))
        XCTAssertTrue(xml.contains("presetClass=\"path\""))
        XCTAssertTrue(xml.contains("nodeType=\"interactiveSeq\""))
        XCTAssertTrue(xml.contains("<p:spTgt spid=\"101\"/>"))
        let read = try XCTUnwrap(AnimationXML.read(try XCTUnwrap(XNode.parse(Data(xml.utf8)))))
        let back = read.map { r -> ShapeAnimation in
            var a = r.animation
            a.shapeId = r.spid - 100
            a.trigger = a.trigger.map { $0 - 100 }
            return a
        }
        XCTAssertEqual(back, animations)
    }

    func testExitEmphasisAndPathLooks() {
        let plan = AnimationPlan([
            ShapeAnimation(shapeId: 1, effect: .fadeOut, duration: 1),
            ShapeAnimation(shapeId: 2, effect: .spin, start: .withPrevious, duration: 1, amount: 360),
            ShapeAnimation(shapeId: 3, effect: .lines, start: .withPrevious, direction: .bottom, duration: 1),
            ShapeAnimation(shapeId: 4, effect: .growShrink, start: .withPrevious, duration: 1, amount: 2),
        ])
        let before = plan.reveals(played: 0, elapsed: nil)
        XCTAssertTrue(before.whole.isEmpty, "an exit's or emphasis's shape shows from the start")
        let mid = plan.reveals(played: 0, elapsed: 0.5)
        XCTAssertEqual(mid.whole[1]?.effect, .fade)
        XCTAssertEqual(mid.whole[1]?.progress ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mid.whole[2]?.rotation ?? -1, 180, accuracy: 1e-9)
        XCTAssertEqual(mid.whole[3]?.dy ?? -1, 0.125, accuracy: 1e-6, "half way down, eased")
        XCTAssertEqual(mid.whole[4]?.scale ?? -1, 1.5, accuracy: 1e-9)
        let after = plan.reveals(played: 1, elapsed: nil)
        XCTAssertEqual(after.whole[1]?.progress, 0, "gone")
        XCTAssertEqual(after.whole[3]?.dy ?? -1, 0.25, accuracy: 1e-6, "stays at the path's end")
        XCTAssertEqual(after.whole[4]?.scale, 2, "stays grown")
    }

    func testTriggeredAnimationsWaitForTheirShape() {
        let plan = AnimationPlan([
            ShapeAnimation(shapeId: 1, effect: .fade),
            ShapeAnimation(shapeId: 2, effect: .appear, trigger: 5),
            ShapeAnimation(shapeId: 3, effect: .appear, trigger: 5),
        ])
        XCTAssertEqual(plan.groups.count, 1, "the slide's own clicks")
        XCTAssertEqual(plan.triggers[5]?.count, 2, "two clicks on the trigger")
        XCTAssertEqual(AnimationPlan.clickNumbers(plan.groups.flatMap { $0.map(\.animation) }), [1])
        let start = plan.reveals(played: 1, elapsed: nil)
        XCTAssertEqual(Set(start.whole.keys), [2, 3], "the slide's click shows only its own")
        let once = plan.reveals(played: 1, elapsed: nil, triggered: [5: AnimationPlan.Progress(played: 1, elapsed: nil)])
        XCTAssertEqual(Set(once.whole.keys), [3])
    }

    func testAddTriggerPainterAndPick() throws {
        let deck = SlidesSample.make()
        deck.select(5)
        let slide = deck.currentSlide
        let box = slide.shapes.first { $0.preset == .roundRect }!
        let other = slide.shapes.first { $0.id != box.id && { s in !slide.animations.contains(where: { $0.shapeId == s.id }) }($0) }!
        deck.selectShapes([box])
        deck.addAnimation(.spin)
        XCTAssertEqual(deck.currentSlide.animations.filter { $0.shapeId == box.id }.map(\.effect), [.fade, .spin])
        XCTAssertEqual(deck.selectedAnimations.map(\.effect), [.spin], "the added one is picked")
        deck.setTrigger(other.id)
        XCTAssertEqual(deck.currentSlide.animations.last?.trigger, other.id)
        XCTAssertNil(deck.currentSlide.animations.first { $0.effect == .fade && $0.shapeId == box.id }?.trigger, "only the picked one")
        // Picking the fade row edits the fade alone.
        let fade = deck.currentSlide.animations.firstIndex { $0.effect == .fade && $0.shapeId == box.id }!
        deck.pickAnimation(fade)
        deck.setEntrance(.wipe)
        XCTAssertEqual(deck.currentSlide.animations.filter { $0.shapeId == box.id }.map(\.effect), [.wipe, .spin])
        // Animation Painter: the box's animations go to the other shape.
        deck.selectShapes([box])
        deck.copyAnimations()
        deck.selectShapes([other])
        XCTAssertNil(deck.animationPainter, "used once")
        XCTAssertEqual(deck.currentSlide.animations.filter { $0.shapeId == other.id }.map(\.effect), [.wipe, .spin])
        // Saved and opened: the trigger survives.
        let (state, _, _) = try Pptx.read(try Pptx.write(deck))
        let saved = state.slides[5]
        XCTAssertEqual(saved.animations.filter { $0.trigger != nil }.count, 2)
        // The file keeps each trigger's animations in a sequence of their own, after the slide's.
        XCTAssertEqual(saved.animations.filter { $0.trigger == nil }.map(\.effect),
                       deck.currentSlide.animations.filter { $0.trigger == nil }.map(\.effect))
        XCTAssertEqual(saved.animations.filter { $0.trigger != nil }.map(\.effect), [.spin, .spin])
        // Deleting the trigger shape takes its animations.
        deck.selectShapes([deck.currentSlide.shapes.first { $0.id == other.id }!])
        deck.deleteSelection()
        XCTAssertFalse(deck.currentSlide.animations.contains { $0.trigger == other.id })
    }
}
