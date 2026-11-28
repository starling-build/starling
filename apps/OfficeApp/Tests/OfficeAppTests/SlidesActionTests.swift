import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

/// S-TX-4 PR3: Insert > Action (Action Settings). Saved as PowerPoint saves each action (lab/slides-actions: PowerPoint's
/// own ppt-actions.pptx, 2026-11-28), read back, and acted on in the slide show.
final class SlidesActionTests: XCTestCase {
    private let tone = ActionSound(name: "tone.wav", data: Data("RIFF....WAVEfmt fake".utf8))
    private let J = SlideLinks.jump

    /// The lab's cases: (shape name, actions, the p:cNvPr children PowerPoint writes; "rIdX" stands for any relationship id).
    private func cases(third: String) -> [(String, ShapeActions, String)] {
        let snd = "<a:snd r:embed=\"rIdX\" name=\"tone.wav\"/>"
        func click(_ l: String, tip: String? = nil, _ e: ActionExtra = ActionExtra()) -> ShapeActions {
            ShapeActions(click: l, clickTip: tip, extras: LinkExtras.make(click: e, hover: ActionExtra()))
        }
        return [
            ("01", click(J + "nextslide"), "<a:hlinkClick r:id=\"\" action=\"ppaction://hlinkshowjump?jump=nextslide\"/>"),
            ("05", click(J + "lastslideviewed"), "<a:hlinkClick r:id=\"\" action=\"ppaction://hlinkshowjump?jump=lastslideviewed\"/>"),
            ("06", click(J + "endshow"), "<a:hlinkClick r:id=\"\" action=\"ppaction://hlinkshowjump?jump=endshow\"/>"),
            ("07", click("https://example.com/", tip: "Example tip"), "<a:hlinkClick r:id=\"rIdX\" tooltip=\"Example tip\"/>"),
            ("08", click("slide:" + third), "<a:hlinkClick r:id=\"rIdX\" action=\"ppaction://hlinksldjump\"/>"),
            ("09", click(SlideLinks.withTarget(SlideLinks.file, "file:///home/me/note.txt")), "<a:hlinkClick r:id=\"rIdX\" action=\"ppaction://hlinkfile\"/>"),
            ("10", click(SlideLinks.withTarget(SlideLinks.program, "notepad.exe")), "<a:hlinkClick r:id=\"rIdX\" action=\"ppaction://program\"/>"),
            ("11", click(SlideLinks.noAction, ActionExtra(sound: tone)), "<a:hlinkClick r:id=\"\" action=\"ppaction://noaction\">\(snd)</a:hlinkClick>"),
            ("12", click(J + "nextslide", ActionExtra(highlight: true)),
             "<a:hlinkClick r:id=\"\" action=\"ppaction://hlinkshowjump?jump=nextslide\" highlightClick=\"1\"/>"),
            ("13", click(J + "nextslide", ActionExtra(stopSound: true)),
             "<a:hlinkClick r:id=\"\" action=\"ppaction://hlinkshowjump?jump=nextslide\" endSnd=\"1\"/>"),
            ("14", ShapeActions(hover: J + "nextslide"), "<a:hlinkHover r:id=\"\" action=\"ppaction://hlinkshowjump?jump=nextslide\"/>"),
            ("15", ShapeActions(hover: "https://example.com/", extras: LinkExtras.make(click: ActionExtra(), hover: ActionExtra(sound: tone))),
             "<a:hlinkHover r:id=\"rIdX\">\(snd)</a:hlinkHover>"),
            ("17", click(SlideLinks.noAction, ActionExtra(highlight: true)), "<a:hlinkClick r:id=\"\" action=\"ppaction://noaction\" highlightClick=\"1\"/>"),
            ("18", click(J + "lastslide", ActionExtra(sound: tone, highlight: true)),
             "<a:hlinkClick r:id=\"\" action=\"ppaction://hlinkshowjump?jump=lastslide\" highlightClick=\"1\">\(snd)</a:hlinkClick>"),
        ]
    }

    private func actions(of s: ShapeState) -> ShapeActions {
        ShapeActions(click: s.link, clickTip: s.linkTip, hover: s.hoverLink, hoverTip: s.hoverLinkTip, extras: s.linkExtras)
    }

    /// The p:cNvPr children of the shape named `name`, with relationship ids made "rIdX".
    private func cNvPr(_ xml: String, _ name: String) -> String? {
        guard let r = xml.range(of: "name=\"\(name)\">") else { return nil }
        let rest = xml[r.upperBound...]
        guard let end = rest.range(of: "</p:cNvPr>") else { return nil }
        var s = String(rest[..<end.lowerBound])
        while let a = s.range(of: "r:id=\"rIdL"), let q = s[a.upperBound...].firstIndex(of: "\"") {
            s.replaceSubrange(a.lowerBound...q, with: "r:id=\"rIdX\"")
        }
        while let a = s.range(of: "r:embed=\"rIdL"), let q = s[a.upperBound...].firstIndex(of: "\"") {
            s.replaceSubrange(a.lowerBound...q, with: "r:embed=\"rIdX\"")
        }
        return s
    }

    func testEveryActionIsSavedAsPowerPointSavesIt() throws {
        let deck = DeckController()
        _ = deck.addSlide(); _ = deck.addSlide(); _ = deck.addSlide()
        deck.select(0)
        let third = deck.slideLinkTargets()[2].key
        let all = cases(third: third)
        for (name, a, _) in all {
            let s = deck.addShape(.rect)
            s.name = name
            deck.selectShapes([s])
            XCTAssertTrue(deck.setShapeActions(a))
        }
        let data = try Pptx.write(deck)
        let pkg = PptxPackage(try Zip.read(data))
        let xml = String(data: pkg.parts["ppt/slides/slide1.xml"]!, encoding: .utf8)!
        let rels = String(data: pkg.parts["ppt/slides/_rels/slide1.xml.rels"]!, encoding: .utf8)!
        for (name, _, want) in all { XCTAssertEqual(cNvPr(xml, name), want, name) }
        // One sound part for the three that play the same sound, with its audio relationship and wav type.
        let sounds = pkg.parts.keys.filter { $0.hasPrefix("ppt/media/") && $0.hasSuffix(".wav") }
        XCTAssertEqual(sounds, ["ppt/media/slide1_audio1.wav"])
        XCTAssertEqual(pkg.parts[sounds[0]], tone.data)
        XCTAssertTrue(rels.contains("relationships/audio\" Target=\"../media/slide1_audio1.wav\""), rels)
        XCTAssertTrue(rels.contains("Target=\"notepad.exe\" TargetMode=\"External\""), rels)
        XCTAssertTrue(rels.contains("Target=\"file:///home/me/note.txt\" TargetMode=\"External\""), rels)
        let types = String(data: pkg.parts["[Content_Types].xml"]!, encoding: .utf8)!
        XCTAssertTrue(types.contains("Extension=\"wav\" ContentType=\"audio/x-wav\""), types)

        // Read back: each shape has the actions it was given (a slide link now names the slide's part).
        let (state, _, _) = try Pptx.read(data)
        for (name, a, _) in all {
            let s = try XCTUnwrap(state.slides[0].shapes.first { $0.name == name }, name)
            var want = a
            if want.click == "slide:" + third { want.click = "slide:ppt/slides/slide3.xml" }
            XCTAssertEqual(actions(of: s), want, name)
        }
    }

    /// PowerPoint's mouse-over on a shape is a:hlinkHover; files from older writers that say a:hlinkMouseOver still read.
    func testHoverIsReadInBothSpellings() throws {
        let deck = DeckController()
        _ = deck.addSlide()
        deck.select(0)
        let s = deck.addShape(.rect)
        s.name = "Over"
        deck.selectShapes([s])
        deck.setShapeActions(ShapeActions(hover: J + "nextslide"))
        let data = try Pptx.write(deck)
        XCTAssertEqual(try Pptx.read(data).0.slides[0].shapes.first { $0.name == "Over" }?.hoverLink, J + "nextslide")
        var pkg = PptxPackage(try Zip.read(data))
        let xml = String(data: pkg.parts["ppt/slides/slide1.xml"]!, encoding: .utf8)!
        pkg.parts["ppt/slides/slide1.xml"] = Data(xml.replacingOccurrences(of: "a:hlinkHover", with: "a:hlinkMouseOver").utf8)
        let old = try Zip.write(pkg.parts.keys.sorted().map { ZipEntry(name: $0, data: pkg.parts[$0]!) })
        XCTAssertEqual(try Pptx.read(old).0.slides[0].shapes.first { $0.name == "Over" }?.hoverLink, J + "nextslide")
    }

    /// Changing only a sound or a highlight on a shape read from a file rewrites its actions; an unchanged one stays as read.
    func testChangingOnlyTheExtrasIsSaved() throws {
        let deck = DeckController()
        _ = deck.addSlide()
        deck.select(0)
        let s = deck.addShape(.rect)
        s.name = "Box"
        deck.selectShapes([s])
        deck.setShapeActions(ShapeActions(click: J + "nextslide"))
        let (state, theme, pkg) = try Pptx.read(try Pptx.write(deck))
        let loaded = DeckController()
        loaded.load(state, theme: theme, package: pkg)
        loaded.current = 0
        let box = try XCTUnwrap(loaded.slides[0].shapes.first { $0.name == "Box" })
        loaded.selectShapes([box])
        XCTAssertTrue(loaded.setShapeActions(ShapeActions(click: J + "nextslide",
            extras: LinkExtras.make(click: ActionExtra(highlight: true), hover: ActionExtra()))))
        let out = PptxPackage(try Zip.read(try Pptx.write(loaded)))
        let xml = String(data: out.parts["ppt/slides/slide1.xml"]!, encoding: .utf8)!
        // The shape's own XML is patched: same attributes as PowerPoint writes (their order may differ).
        let got = try XCTUnwrap(cNvPr(xml, "Box"))
        for a in ["<a:hlinkClick ", "r:id=\"\"", "action=\"ppaction://hlinkshowjump?jump=nextslide\"", "highlightClick=\"1\""] {
            XCTAssertTrue(got.contains(a), got)
        }
    }

    // MARK: The dialog

    private var applied: [ShapeActions] = []

    private func dialog(_ initial: ShapeActions = ShapeActions(), read: @escaping (String) -> Data? = { _ in nil }) -> WidgetTester {
        applied = []
        let d = ActionSettingsDialog(initial: initial, slides: [(key: "k2", title: "Slide 2: Plans")],
                                     onApply: { [unowned self] in applied.append($0) }, onCancel: {}, readFile: read)
        return WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: d, title: "T"), size: Size(1280, 900))
    }

    func testDialogSetsAClickJumpAndAMouseOverAddress() {
        let ui = dialog()
        XCTAssertTrue(ui.has(text: "Action Settings"))
        ui.tap(id: "action-click-target-" + J + "lastslideviewed"); ui.pump()
        ui.tap(id: "action-click-highlight"); ui.pump()
        XCTAssertTrue(ui.tap(id: "action-tab-1")); ui.pump()
        XCTAssertTrue(ui.tap(id: "action-over-target-url")); ui.pump()
        XCTAssertTrue(ui.tap(id: "action-over-url")); ui.type("https://example.com/over")
        ui.tap(text: "OK"); ui.pump()
        XCTAssertEqual(applied, [ShapeActions(click: J + "lastslideviewed", hover: "https://example.com/over",
                                              extras: LinkExtras.make(click: ActionExtra(highlight: true), hover: ActionExtra()))])
    }

    func testDialogStartsFromTheShapesActionsAndKeepsItsSound() {
        let start = ShapeActions(click: "slide:k2", hover: SlideLinks.withTarget(SlideLinks.program, "calc.exe"),
                                 extras: LinkExtras.make(click: ActionExtra(sound: tone), hover: ActionExtra()))
        let ui = dialog(start)
        XCTAssertTrue(ui.texts().contains { $0.hasSuffix("Slide 2: Plans") }, "\(ui.texts())")
        ui.tap(text: "OK"); ui.pump()
        XCTAssertEqual(applied, [start], "OK unchanged keeps every action, the sound's bytes too")
    }

    func testDialogPlaySoundReadsTheFileAndNoneWithSoundIsNoAction() {
        let ui = dialog(read: { $0 == "/snd/ding.wav" ? Data("wav".utf8) : nil })
        ui.tap(id: "action-click-sound"); ui.pump()
        ui.tap(id: "action-click-sound-file"); ui.type("/snd/missing.wav")
        ui.tap(text: "OK"); ui.pump()
        XCTAssertTrue(applied.isEmpty, "a sound file that cannot be read keeps the dialog open")
        XCTAssertTrue(ui.has(text: "Mouse Click: cannot read the sound file"))
        let again = dialog(read: { $0 == "/snd/ding.wav" ? Data("wav".utf8) : nil })
        again.tap(id: "action-click-sound"); again.pump()
        again.tap(id: "action-click-sound-file"); again.type("/snd/ding.wav")
        again.tap(text: "OK"); again.pump()
        XCTAssertEqual(applied.first?.click, SlideLinks.noAction)
        XCTAssertEqual(applied.first?.extras?.click.sound, ActionSound(name: "ding.wav", data: Data("wav".utf8)))
    }

    func testDialogNeedsTheFieldItsChoiceUses() {
        let ui = dialog()
        ui.tap(id: "action-click-program"); ui.pump()
        ui.tap(text: "OK"); ui.pump()
        XCTAssertTrue(applied.isEmpty)
        XCTAssertTrue(ui.has(text: "Mouse Click: Type the program to run"))
    }

    func testFileTargetsAsPowerPointWritesThem() {
        XCTAssertEqual(ActionChoice.fileTarget("/home/me/a b.txt"), "file:///home/me/a b.txt")
        XCTAssertEqual(ActionChoice.fileTarget("note.txt"), "note.txt")
        XCTAssertEqual(ActionChoice.path(ofFileURL: "file:///home/me/a b.txt"), "/home/me/a b.txt")
        XCTAssertEqual(ActionChoice(link: SlideLinks.withTarget(SlideLinks.file, "note.txt"), tip: nil, extra: nil).file, "note.txt")
        let kept = ActionChoice(link: "action:ppaction://customshow?id=0&return=true", tip: nil, extra: nil)
        XCTAssertEqual(kept.target, "kept")
        XCTAssertEqual(kept.link().link, "action:ppaction://customshow?id=0&return=true", "an action the dialog cannot edit is kept")
    }

    // MARK: The slide show

    private func onScreen(_ box: SlideShape, _ ui: WidgetTester, _ deck: DeckController) -> Offset {
        let size = (ui.state(SlideShowState.self)?.context?.findRenderObject() as? RenderBox)?.size ?? ui.size
        let k = min(size.width / deck.slideSize.width, size.height / deck.slideSize.height)
        let left = ((size.width - (deck.slideSize.width * k).rounded()) / 2).rounded()
        let top = ((size.height - (deck.slideSize.height * k).rounded()) / 2).rounded()
        return Offset(left + (box.frame.left + 20) * k, top + (box.frame.top + 12) * k)
    }

    private func show(_ deck: DeckController, start: Int = 0) -> (WidgetTester, SlideShowState)? {
        let ui = WidgetTester(SlideShowView(deck: deck, images: SlideTextCache(), start: start, onEnd: {}),
                              size: Size(deck.slideSize.width, deck.slideSize.height))
        guard let s = ui.state(SlideShowState.self) else { return nil }
        return (ui, s)
    }

    private func boxWith(_ deck: DeckController, slide: Int, _ a: ShapeActions) -> SlideShape {
        deck.select(slide)
        let s = deck.addShape(.rect)
        s.frame = Rect.fromLTWH(100, 100, 300, 120)
        deck.selectShapes([s])
        deck.setShapeActions(a)
        return s
    }

    func testShowSoundAndHighlightWithNoActionDoNotAdvance() throws {
        let deck = DeckController()
        _ = deck.addSlide()
        let box = boxWith(deck, slide: 0, ShapeActions(click: SlideLinks.noAction,
            extras: LinkExtras.make(click: ActionExtra(sound: tone, highlight: true), hover: ActionExtra())))
        let (ui, state) = try XCTUnwrap(show(deck))
        ui.click(at: onScreen(box, ui, deck)); ui.pump()
        XCTAssertEqual(state._at, 0)
        XCTAssertEqual(state.actionSoundsPlayed, ["tone.wav"])
        XCTAssertNotNil(state._highlight, "Highlight click lights the shape up")
    }

    func testShowGoesBackToTheLastSlideViewed() throws {
        let deck = DeckController()
        _ = deck.addSlide(); _ = deck.addSlide(); _ = deck.addSlide()
        let jump = boxWith(deck, slide: 0, ShapeActions(click: J + "lastslide"))
        let back = boxWith(deck, slide: 3, ShapeActions(click: J + "lastslideviewed"))
        let (ui, state) = try XCTUnwrap(show(deck))
        ui.click(at: onScreen(jump, ui, deck)); ui.pump()
        XCTAssertEqual(state._at, 3)
        ui.click(at: onScreen(back, ui, deck)); ui.pump()
        XCTAssertEqual(state._at, 0)
    }

    func testShowActsOnAMouseOverOnceOnEnteringTheShape() throws {
        let deck = DeckController()
        _ = deck.addSlide(); _ = deck.addSlide()
        let box = boxWith(deck, slide: 0, ShapeActions(hover: J + "nextslide"))
        let (ui, state) = try XCTUnwrap(show(deck))
        let at = onScreen(box, ui, deck)
        let sz = (state.context?.findRenderObject() as? RenderBox)?.size ?? ui.size
        state._hover(at: Offset(5, 5), size: sz); ui.pump()
        XCTAssertEqual(state._at, 0)
        state._hover(at: at, size: sz); ui.pump()
        XCTAssertEqual(state._at, 1)
        state._hover(at: Offset(at.dx + 4, at.dy), size: sz); ui.pump()
        XCTAssertEqual(state._at, 1, "moving inside the same place does nothing more")
    }

    func testShowDoesNotRunAProgramOrAdvance() throws {
        let deck = DeckController()
        _ = deck.addSlide()
        let box = boxWith(deck, slide: 0, ShapeActions(click: SlideLinks.withTarget(SlideLinks.program, "calc.exe")))
        var opened: [String] = []
        let saved = hostOpenURL
        hostOpenURL = { opened.append($0) }
        defer { hostOpenURL = saved }
        let (ui, state) = try XCTUnwrap(show(deck))
        ui.click(at: onScreen(box, ui, deck)); ui.pump()
        XCTAssertEqual(state._at, 0)
        XCTAssertEqual(opened, [])
    }

    /// The Mac script's click points: SCREEN_MARKS_DIR=dir writes slides-action.pptx (three slides, a box on the first)
    /// and slides-action-marks-1440x932.txt (the box, Insert, Action, then the dialog's choices) there.
    func testInsertActionMarks() throws {
        guard let dir = ProcessInfo.processInfo.environment["SCREEN_MARKS_DIR"] else { throw XCTSkip("no SCREEN_MARKS_DIR") }
        let deck = DeckController()
        _ = deck.addSlide(); _ = deck.addSlide()
        deck.select(0)
        let s = deck.addShape(.rect)
        s.frame = Rect.fromLTWH(120, 160, 300, 120)
        s.name = "Action box"
        let path = dir + "/slides-action.pptx"
        try Pptx.write(deck).write(to: URL(fileURLWithPath: path))
        let size = Size(1440, 932)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: path, onSwitch: { _, _ in }), title: "Test"), size: size)
        ui.pump()
        let shell = try XCTUnwrap(ui.state(SlidesShellState.self))
        let box = try XCTUnwrap(shell.session.deck!.slides[0].shapes.first { $0.name == "Action box" })
        shell.session.deck!.selectShapes([box]); ui.pump()
        var out = "--- opened (select the box first)\n"
        out += ScreenMarks.lines(root: ui.elements().first, view: size).filter { $0.hasPrefix("text\tInsert\t") }.joined(separator: "\n") + "\n"
        XCTAssertTrue(ui.tap(text: "Insert")); ui.pump()
        out += ScreenMarks.lines(root: ui.elements().first, view: size).filter { $0.hasPrefix("text\tAction\t") }.joined(separator: "\n") + "\n"
        XCTAssertTrue(ui.tap(text: "Action")); ui.pump()
        XCTAssertTrue(ui.has(text: "Action Settings"))
        out += "--- dialog\n"
        for id in ["action-tab-0", "action-tab-1", "action-click-none", "action-click-hyperlink", "action-click-target-" + J + "lastslide",
                   "action-click-highlight", "action-click-sound"] {
            if let c = ui.centre(id: id) { out += "field\t\(id)\t\(Int(c.dx)) \(Int(c.dy))\n" }
        }
        out += ScreenMarks.lines(root: ui.elements().first, view: size)
            .filter { $0.hasPrefix("text\tOK") || $0.hasPrefix("text\tCancel") }.joined(separator: "\n") + "\n"
        XCTAssertTrue(ui.tap(id: "action-click-target-" + J + "lastslide")); ui.pump()
        XCTAssertTrue(ui.tap(text: "OK")); ui.pump()
        XCTAssertEqual(box.link, J + "lastslide")
        FileManager.default.createFile(atPath: dir + "/slides-action-marks-1440x932.txt", contents: Data(out.utf8))
    }
}
