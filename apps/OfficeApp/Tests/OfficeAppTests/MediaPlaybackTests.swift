import XCTest
import Foundation
@testable import OfficeApp

/// S-MD-1 Playback tab: the settings read from PowerPoint's own copies (test/lab/playback/word-win, one per
/// setting, each a PowerPoint save of media-anim.pptx) and written back as PowerPoint writes them.
final class MediaPlaybackTests: XCTestCase {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../test/lab/playback").standardized

    static func open(_ name: String) throws -> DeckController {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { throw XCTSkip("lab deck \(name) not restored") }
        let (state, theme, package) = try Pptx.read(data)
        let deck = DeckController()
        deck.load(state, theme: theme, package: package)
        return deck
    }

    static func clips(_ deck: DeckController) -> [SlideShape] { deck.slides[0].shapes.filter { $0.media != nil } }

    /// The copies' settings, as PowerPoint's Playback tab shows them.
    static let expected: [(String, (inout MediaPlayback) -> Void)] = [
        ("trim", { $0.trimStart = 500; $0.trimEnd = 500 }),
        ("fade", { $0.fadeIn = 1000; $0.fadeOut = 500 }),
        ("vol-low", { $0.volume = 25000 }),
        ("vol-mute", { $0.mute = true }),
        ("loop", { $0.loop = true }),
        ("auto", { $0.start = .automatically }),
        ("onclick", { $0.start = .inSequence }),
        ("hide-rewind", { $0.rewind = true }),
    ]

    func testReadsPowerPointsCopies() throws {
        _ = OfficeFonts.register()
        let base = try Self.open("media-anim.pptx")
        XCTAssertEqual(Self.clips(base).first?.media?.playback, MediaPlayback())
        for (name, set) in Self.expected {
            let deck = try Self.open("word-win/\(name).pptx")
            var want = MediaPlayback()
            set(&want)
            XCTAssertEqual(Self.clips(deck).first?.media?.playback, want, name)
        }
        // A second clip with Loop, Play Across Slides and Hide While Not Playing, started in the click sequence.
        let all = try Self.open("word-win/audio-all.pptx")
        let second = Self.clips(all).last?.media?.playback
        XCTAssertEqual(second?.loop, true)
        XCTAssertEqual(second?.acrossSlides, true)
        XCTAssertEqual(second?.hideWhenStopped, true)
    }

    /// The clip's timing nodes and its picture's `p14:media`, ids taken out and attributes in one order.
    static func mediaXML(_ slide: String, spid: Int) -> [String] {
        guard let tree = MiniXML.parse(Array(slide.utf8)), let timing = tree.descendant("p:timing"),
              let kids = timing.first("p:tnLst")?.first("p:par")?.first("p:cTn")?.first("p:childTnLst") else { return [] }
        let target = "spid=\"\(spid)\""
        var out: [String] = []
        for k in kids.children {
            let xml = PptxXML.serialize(k)
            if k.first("p:cTn")?["nodeType"] == "mainSeq" {
                for click in k.first("p:cTn")?.first("p:childTnLst")?.children ?? [] {
                    for sub in click.first("p:cTn")?.first("p:childTnLst")?.children ?? [] {
                        let s = PptxXML.serialize(sub)
                        if s.contains("mediacall") && s.contains(target) { out.append("main: " + s) }
                    }
                }
            } else if xml.contains(target) {
                out.append(xml)
            }
        }
        if let m = tree.descendants("p14:media").first { let n = XNode(name: m.name, attrs: [:]); n.children = m.children; out.append(PptxXML.serialize(n)) }
        return out.map { $0.replacingOccurrences(of: #" id="\d+""#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<p:tn val="\d+"/>"#, with: "<p:tn/>", options: .regularExpression) }
    }

    static func slideXML(_ bytes: Data) throws -> String {
        let p = PptxPackage(try Zip.read(bytes))
        return String(decoding: p.parts["ppt/slides/slide1.xml"] ?? Data(), as: UTF8.self)
    }

    /// Each setting made here on the original deck saves the timing PowerPoint saved for it.
    func testWritesAsPowerPointDoes() throws {
        _ = OfficeFonts.register()
        for (name, set) in Self.expected where name != "hide-rewind" {
            let deck = try Self.open("media-anim.pptx")
            guard let clip = Self.clips(deck).first else { XCTFail(name); continue }
            deck.selection = [clip]
            deck.setPlayback(set)
            let ours = Self.mediaXML(try Self.slideXML(try Pptx.write(deck)), spid: 4)
            guard let theirs = try? Data(contentsOf: Self.dir.appendingPathComponent("word-win/\(name).pptx")) else { throw XCTSkip("lab") }
            let word = Self.mediaXML(try Self.slideXML(theirs), spid: 4)
            // Round 1's "auto" copy came through PowerPoint's old object model, which also rebuilt the slide's
            // other effects (its fade became Appear, and the clip's delay kept the fade's 500 ms): compared
            // without delays. The delay itself is checked against round 2 (testAutomaticallyStartsAfterLastClick).
            if name == "auto" {
                let strip = { (x: [String]) in x.map { $0.replacingOccurrences(of: #"delay="\d+""#, with: "", options: .regularExpression) } }
                XCTAssertEqual(strip(ours), strip(word), name)
            } else {
                XCTAssertEqual(ours, word, name)
            }
            // And it reads back as set.
            let (s2, t2, p2) = try Pptx.read(try Pptx.write(deck))
            let back = DeckController()
            back.load(s2, theme: t2, package: p2)
            var want = MediaPlayback()
            set(&want)
            XCTAssertEqual(Self.clips(back).first?.media?.playback, want, name)
        }
    }

    /// A clip inserted here, with each start, round-trips (with no timing on the slide before).
    func testInsertedClipRoundTrips() throws {
        _ = OfficeFonts.register()
        for start in MediaPlayback.Start.allCases {
            for video in [true, false] {
                let deck = DeckController()
                var clip = MediaClip(data: Data([0, 1, 2, 3]), name: video ? "clip.mp4" : "clip.mp3", isVideo: video)
                clip.playback = .inserted(video: video)
                let (poster, size) = MediaPoster.attachment(video: video, name: "poster.png")
                let shape = deck.addMedia(clip, poster: poster, size: size)
                deck.selection = [shape]
                deck.setPlayback { $0.start = start; $0.loop = true; $0.volume = 50000; $0.trimStart = 250; $0.fadeOut = 750 }
                let bytes = try Pptx.write(deck)
                let (s2, t2, p2) = try Pptx.read(bytes)
                let back = DeckController()
                back.load(s2, theme: t2, package: p2)
                let i = back.slides.firstIndex { $0.shapes.contains { $0.media != nil } }
                XCTAssertNotNil(i, "\(start) \(video)")
                guard let i else { continue }
                let read = back.slides[i].shapes.first { $0.media != nil }?.media?.playback
                var want = MediaPlayback.inserted(video: video)
                want.start = start; want.loop = true; want.volume = 50000; want.trimStart = 250; want.fadeOut = 750
                XCTAssertEqual(read, want, "\(start) \(video)")
            }
        }
    }

    /// Automatically starts the clip when the last click's effects end: 2000 after a 2 s fade, 0 after an Appear
    /// (PowerPoint's copies in test/lab/playback2/word-win/*-auto3.pptx).
    func testAutomaticallyStartsAfterLastClick() throws {
        _ = OfficeFonts.register()
        for (name, delay) in [("fade-then-appear", "0"), ("appear-then-fade", "2000")] {
            guard let data = try? Data(contentsOf: Self.dir.appendingPathComponent("../playback2/\(name).pptx")) else { throw XCTSkip("lab") }
            let (state, theme, package) = try Pptx.read(data)
            let deck = DeckController()
            deck.load(state, theme: theme, package: package)
            guard let clip = Self.clips(deck).first else { XCTFail(name); continue }
            deck.selection = [clip]
            deck.setPlayback { $0.start = .automatically }
            let main = Self.mediaXML(try Self.slideXML(try Pptx.write(deck)), spid: 4).first { $0.hasPrefix("main: ") } ?? ""
            XCTAssertTrue(main.hasPrefix("main: <p:par><p:cTn fill=\"hold\"><p:stCondLst><p:cond delay=\"\(delay)\"/>"), "\(name): \(main.prefix(120))")
            // PowerPoint's own copy agrees.
            let theirs = try Data(contentsOf: Self.dir.appendingPathComponent("../playback2/word-win/\(name)-auto3.pptx"))
            let word = Self.mediaXML(try Self.slideXML(theirs), spid: 4).first { $0.hasPrefix("main: ") } ?? ""
            XCTAssertTrue(word.contains("<p:cond delay=\"\(delay)\"/>"), name)
        }
    }
}
