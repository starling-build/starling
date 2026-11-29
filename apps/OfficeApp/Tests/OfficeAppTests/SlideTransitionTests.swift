import XCTest
import FlutterSwiftBridge
@testable import OfficeApp

/// S-TR-1: the Transitions gallery's other kinds and their options, and the transition's sound, written as
/// PresentationML has them and read back.
final class SlideTransitionTests: XCTestCase {
    static func slideXML(_ bytes: Data, _ n: Int) throws -> String {
        String(decoding: PptxPackage(try Zip.read(bytes)).parts["ppt/slides/slide\(n).xml"] ?? Data(), as: UTF8.self)
    }

    static func reload(_ bytes: Data) throws -> DeckController {
        let (state, theme, package) = try Pptx.read(bytes)
        let deck = DeckController()
        deck.load(state, theme: theme, package: package)
        return deck
    }

    /// Each kind with an option set, the element and attributes it writes.
    static let cases: [(SlideTransition.Kind, (inout SlideTransition) -> Void, String)] = [
        (.fade, { $0.throughBlack = true }, "<p:fade thruBlk=\"1\"/>"),
        (.cut, { $0.throughBlack = true }, "<p:cut thruBlk=\"1\"/>"),
        (.cut, { _ in }, "<p:cut/>"),
        (.dissolve, { _ in }, "<p:dissolve/>"),
        (.randomBars, { $0.vertical = false }, "<p:randomBar dir=\"horz\"/></p:transition></mc:Fallback>"),
        (.blinds, { $0.vertical = true }, "<p:blinds dir=\"vert\"/>"),
        (.checkerboard, { $0.vertical = false }, "p14:dur=\"1250\"><p:checker/>"),
        (.comb, { $0.vertical = true }, "<p:comb dir=\"vert\"/>"),
        (.strips, { $0.corner = .rightDown }, "<p:strips dir=\"rd\"/>"),
        (.shape, { $0.outline = .diamond }, "<p:diamond/>"),
        (.shape, { $0.outline = .plus }, "<p:plus/>"),
        (.shape, { $0.outline = .circle }, "<p:circle/>"),
        (.wheel, { $0.spokes = 8 }, "<p:wheel spokes=\"8\"/>"),
        (.newsflash, { _ in }, "<p:newsflash/>"),
        (.wedge, { _ in }, "<p:wedge/>"),
        (.random, { _ in }, "<p:random/>"),
    ]

    /// Wedge opens from twelve o'clock down both sides; Random never picks itself, None or Cut.
    func testWedgeAndRandom() {
        let box = Rect.fromLTWH(0, 0, 160, 90)
        let half = SlideShowPainting.revealPath(SlideTransition(kind: .wedge), box: box, progress: 0.5)
        XCTAssertTrue(half.contains(Offset(80, 5)))
        XCTAssertTrue(half.contains(Offset(10, 40)) && half.contains(Offset(150, 40)))
        XCTAssertFalse(half.contains(Offset(80, 85)))
        XCTAssertFalse(SlideTransition.Kind.randomPicks.contains(where: { [.random, .none, .cut].contains($0) }))
        XCTAssertTrue(SlideTransition.Kind.randomPicks.contains(.wedge))
    }

    func testEveryKindAndOptionRoundTrips() throws {
        for (i, (kind, set, element)) in Self.cases.enumerated() {
            let deck = DeckController()
            deck.setTransition(kind, duration: 1.25)
            deck.editTransition(set)
            let want = deck.currentSlide.transition
            let bytes = try Pptx.write(deck)
            let xml = try Self.slideXML(bytes, 1)
            XCTAssertTrue(xml.contains(element), "\(i) \(kind): \(element)")
            XCTAssertTrue(xml.contains("p14:dur=\"1250\""), "\(i)")
            let t = try Self.reload(bytes).slides[0].transition
            XCTAssertEqual(t.kind, kind, "\(i)")
            XCTAssertEqual(t.settings, want.settings, "\(i)")
            XCTAssertNil(t.raw, "\(i)")
        }
    }

    /// A new Random Bars starts vertical (the attribute's default), like PowerPoint's.
    func testRandomBarsStartVertical() {
        let deck = DeckController()
        deck.setTransition(.randomBars)
        XCTAssertTrue(deck.currentSlide.transition.vertical)
        XCTAssertTrue(SlideTransition(kind: .randomBars).name == "Random Bars")
        // Left out, the direction is horizontal and the speed fast (PowerPoint's own choice, test/lab/transitions).
        let read = PptxReader._transition(MiniXML.parse(Array(
            "<p:sld><p:transition><p:randomBar/></p:transition></p:sld>".utf8))!)
        XCTAssertFalse(read.vertical)
        XCTAssertEqual(read.duration, 0.5)
    }

    func testSoundRoundTrips() throws {
        let deck = DeckController()
        deck.setTransition(.fade)
        let wav = Data("RIFF....WAVEfmt fake".utf8)
        deck.editTransition(effect: false) { $0.sound = ActionSound(name: "chime.wav", data: wav); $0.loopSound = true }
        let bytes = try Pptx.write(deck)
        let xml = try Self.slideXML(bytes, 1)
        XCTAssertTrue(xml.contains("<p:sndAc><p:stSnd loop=\"1\"><p:snd r:embed=\""), xml)
        XCTAssertTrue(xml.contains("name=\"chime.wav\"/></p:stSnd></p:sndAc></p:transition>"))
        let back = try Self.reload(bytes)
        let t = back.slides[0].transition
        XCTAssertEqual(t.sound, ActionSound(name: "chime.wav", data: wav))
        XCTAssertTrue(t.loopSound)
        XCTAssertFalse(t.soundChanged)
        // Saved again unchanged: as read, its sound carried along.
        let again = try Self.reload(try Pptx.write(back)).slides[0].transition
        XCTAssertEqual(again.sound?.data, wav)
        // Stop Previous Sound instead.
        back.editTransition(effect: false) { $0.sound = nil; $0.loopSound = false; $0.stopSound = true }
        let stopped = try Pptx.write(back)
        XCTAssertTrue(try Self.slideXML(stopped, 1).contains("<p:sndAc><p:endSnd/></p:sndAc>"))
        let s = try Self.reload(stopped).slides[0].transition
        XCTAssertNil(s.sound)
        XCTAssertTrue(s.stopSound)
    }

    /// A sound alone, with no effect, still writes a transition to hold it.
    func testSoundWithoutAnEffect() throws {
        let deck = DeckController()
        deck.editTransition(effect: false) { $0.stopSound = true }
        let xml = try Self.slideXML(try Pptx.write(deck), 1)
        XCTAssertTrue(xml.contains("<p:transition spd=\"fast\"><p:sndAc><p:endSnd/></p:sndAc></p:transition>"), xml)
    }

    /// A transition this app does not draw keeps its effect when its sound is changed, in the choice and the fallback.
    func testSoundOnAnUndrawnTransition() throws {
        let raw = "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\">"
            + "<mc:Choice xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\" Requires=\"p14\">"
            + "<p:transition spd=\"slow\" p14:dur=\"2000\"><p14:vortex dir=\"r\"/></p:transition></mc:Choice>"
            + "<mc:Fallback><p:transition spd=\"slow\"><p:fade/></p:transition></mc:Fallback></mc:AlternateContent>"
        let deck = DeckController()
        deck.currentSlide.transition.raw = raw
        deck.currentSlide.transition.kind = .fade
        deck.editTransition(effect: false) { $0.stopSound = true }
        let xml = try Self.slideXML(try Pptx.write(deck), 1)
        XCTAssertTrue(xml.contains("<p14:vortex dir=\"r\"/><p:sndAc><p:endSnd/></p:sndAc></p:transition></mc:Choice>"), xml)
        XCTAssertTrue(xml.contains("<p:fade/><p:sndAc><p:endSnd/></p:sndAc></p:transition></mc:Fallback>"), xml)
        // And taken out again.
        XCTAssertEqual(PptxWriter._resound("<p:transition><p:fade/><p:sndAc><p:endSnd/></p:sndAc></p:transition>", ""),
                       "<p:transition><p:fade/></p:transition>")
        XCTAssertEqual(PptxWriter._resound("<p:transition spd=\"slow\"/>", "<p:sndAc><p:endSnd/></p:sndAc>"),
                       "<p:transition spd=\"slow\"><p:sndAc><p:endSnd/></p:sndAc></p:transition>")
    }

    /// Apply To All carries the sound too.
    func testApplyToAllCarriesTheSound() {
        let deck = SlidesSample.make()
        deck.select(0)
        deck.setTransition(.wheel)
        deck.editTransition(effect: false) { $0.sound = ActionSound(name: "a.wav", data: Data([1, 2])) }
        deck.setTransition(all: true)
        XCTAssertTrue(deck.slides.allSatisfy { $0.transition.kind == .wheel && $0.transition.sound?.name == "a.wav" })
    }

    /// The lab deck: one slide per case, then a looping sound and Stop Previous Sound.
    static func labDeck(_ wav: Data, cases: [(SlideTransition.Kind, (inout SlideTransition) -> Void, String)] = cases) -> (DeckController, [String]) {
        let deck = DeckController()
        var notes: [String] = []
        for (i, (kind, set, element)) in cases.enumerated() {
            if i > 0 { deck.addSlide(.titleOnly) }
            deck.setTransition(kind, duration: 1.25)
            deck.editTransition(set)
            notes.append("slide \(i + 1): \(element), 1.25 s")
        }
        deck.addSlide(.titleOnly)
        deck.setTransition(.fade)
        deck.editTransition(effect: false) { $0.sound = ActionSound(name: "chime.wav", data: wav); $0.loopSound = true }
        notes.append("slide \(cases.count + 1): fade, sound chime.wav, loop until next sound")
        deck.addSlide(.titleOnly)
        deck.setTransition(.dissolve)
        deck.editTransition(effect: false) { $0.stopSound = true }
        notes.append("slide \(cases.count + 2): dissolve, stop previous sound")
        return (deck, notes)
    }

    static let lab = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../test/lab/transitions2").standardized

    /// Each slide's transition, namespaces and relationship ids taken out.
    static func transitionXML(_ slide: String) -> String {
        guard let a = slide.range(of: "<mc:AlternateContent"), let b = slide.range(of: "</mc:AlternateContent>") else { return "" }
        return String(slide[a.lowerBound ..< b.upperBound])
            .replacingOccurrences(of: #" xmlns(:\w+)?="[^"]*""#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"r:embed="\w+""#, with: "r:embed", options: .regularExpression)
    }

    /// PowerPoint's own save of the lab deck (test/lab/transitions2/word-win, Wedge and Random included): ours writes each slide's transition
    /// as it does, the choice without the defaults and the fallback with them.
    func testWritesAsPowerPointDoes() throws {
        guard let wav = try? Data(contentsOf: Self.lab.appendingPathComponent("chime.wav")),
              let theirs = try? Data(contentsOf: Self.lab.appendingPathComponent("word-win/transitions.pptx")) else { throw XCTSkip("lab not restored") }
        // The cases PowerPoint's save covers: an older lab round has fewer (Wedge and Random came later).
        let slides = PptxPackage(try Zip.read(theirs)).parts.keys.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.count
        let covered = Array(Self.cases.prefix(slides - 2))
        let ours = try Pptx.write(Self.labDeck(wav, cases: covered).0)
        for n in 1 ... covered.count + 2 {
            XCTAssertEqual(Self.transitionXML(try Self.slideXML(ours, n)), Self.transitionXML(try Self.slideXML(theirs, n)), "slide \(n)")
        }
    }

    /// For the PowerPoint check: the lab deck saved to STARLING_TRANSITION_OUT, chime.wav beside it.
    func testSaveTransitionLabDeck() throws {
        guard let out = ProcessInfo.processInfo.environment["STARLING_TRANSITION_OUT"] else { throw XCTSkip("no output path") }
        let wav = try Data(contentsOf: URL(fileURLWithPath: out).deletingLastPathComponent().appendingPathComponent("chime.wav"))
        let (deck, notes) = Self.labDeck(wav)
        try Pptx.write(deck).write(to: URL(fileURLWithPath: out))
        try notes.joined(separator: "\n").write(toFile: out + ".txt", atomically: true, encoding: .utf8)
    }
}
