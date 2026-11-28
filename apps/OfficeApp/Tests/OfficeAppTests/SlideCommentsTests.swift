import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

final class SlideCommentsTests: XCTestCase {
    /// Counts what a deck holds of comments: legacy entries, modern threads and replies, authors,
    /// and the comment parts with their relationships and content types.
    static func census(_ p: PptxPackage) -> [String: Int] {
        var c = [String: Int]()
        func count(_ s: String, _ needle: String) -> Int {
            var n = 0, rest = Substring(s)
            while let r = rest.range(of: needle) { n += 1; rest = rest[r.upperBound...] }
            return n
        }
        for (name, data) in p.parts {
            let s = String(decoding: data, as: UTF8.self)
            if name.hasPrefix("ppt/comments/") {
                c["parts", default: 0] += 1
                c["legacy cm", default: 0] += count(s, "<p:cm ")
                c["modern cm", default: 0] += count(s, ":cm ") - count(s, "<p:cm ")
                c["modern reply", default: 0] += count(s, ":reply ")
                c["text runs", default: 0] += count(s, "<a:t>") + count(s, "<p:text>")
            }
            if name.hasSuffix("commentAuthors.xml") { c["legacy authors", default: 0] += count(s, "<p:cmAuthor ") }
            if name.hasSuffix("/authors.xml") { c["modern authors", default: 0] += count(s, ":author ") }
            if name.hasSuffix(".rels") {
                c["rels to comments", default: 0] += count(s, "relationships/comments\"") + count(s, "/modernComment\"")
                c["rels to authors", default: 0] += count(s, "relationships/commentAuthors\"") + count(s, "/authors\"")
            }
            if name == "[Content_Types].xml" {
                c["ctype comments", default: 0] += count(s, "comments+xml") + count(s, "comment+xml")
                c["ctype authors", default: 0] += count(s, "commentAuthors+xml") + count(s, "authors+xml")
            }
            if name.hasPrefix("ppt/slides/slide"), name.hasSuffix(".xml") {
                c["slide comment refs", default: 0] += count(s, "commentRel")
                // Every commentRel must name a comments relationship of this slide.
                var rest = Substring(s)
                while let r = rest.range(of: "commentRel ") {
                    rest = rest[r.upperBound...]
                    guard let a = rest.range(of: "r:id=\""), let q = rest[a.upperBound...].range(of: "\"") else { break }
                    let id = String(rest[a.upperBound..<q.lowerBound])
                    let relsName = "ppt/slides/_rels/" + (name as NSString).lastPathComponent + ".rels"
                    let rels = p.parts[relsName].map { String(decoding: $0, as: UTF8.self) } ?? ""
                    let ok = rels.components(separatedBy: "<Relationship ").contains { $0.contains("Id=\"\(id)\"") && $0.contains("/comments\"") }
                    if !ok { c["dangling commentRel", default: 0] += 1 }
                }
            }
        }
        return c
    }

    /// A modern comment is named from the slide's extLst; the pointer follows the relationship's new id,
    /// and goes (with its p:ext) when the comments did not come along.
    func testCommentRelFollowsTheCommentsRelationship() {
        let ext = "<p:extLst><p:ext uri=\"{6950BFC3-D8DA-4A85-94F7-54DA5524770B}\"><p188:commentRel r:id=\"rId2\" xmlns:p188=\"http://schemas.microsoft.com/office/powerpoint/2018/8/main\"/></p:ext><p:ext uri=\"{X}\"><p14:creationId val=\"1\"/></p:ext></p:extLst>"
        XCTAssertEqual(Pptx.relinkComments(ext, ["rId2": "rIdCmt1"]), ext.replacingOccurrences(of: "r:id=\"rId2\"", with: "r:id=\"rIdCmt1\""))
        XCTAssertEqual(Pptx.relinkComments(ext, [:]), "<p:extLst><p:ext uri=\"{X}\"><p14:creationId val=\"1\"/></p:ext></p:extLst>")
        let only = "<p:extLst><p:ext uri=\"{6950BFC3-D8DA-4A85-94F7-54DA5524770B}\"><p188:commentRel r:id=\"rId2\"/></p:ext></p:extLst>"
        XCTAssertNil(Pptx.relinkComments(only, [:]))
        XCTAssertEqual(Pptx.relinkComments("<p:extLst/>", [:]), "<p:extLst/>")
    }

    /// S-CO-1 save-loss count over the corpus decks that hold comments (COMMENT_DECKS: one path per line).
    func testCommentDecksKeepTheirCommentsThroughASave() throws {
        guard let list = ProcessInfo.processInfo.environment["COMMENT_DECKS"] else { throw XCTSkip("COMMENT_DECKS not set") }
        _ = OfficeFonts.register()
        let paths = try String(contentsOfFile: list, encoding: .utf8).split(separator: "\n").map(String.init)
        var lost = 0
        for path in paths where !path.isEmpty {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let (state, theme, package) = try Pptx.read(data)
            let deck = DeckController()
            deck.load(state, theme: theme, package: package)
            let bytes = try Pptx.write(deck)
            if let out = ProcessInfo.processInfo.environment["COMMENT_OUT"] {
                try bytes.write(to: URL(fileURLWithPath: out + "/" + (path as NSString).lastPathComponent))
            }
            let saved = PptxPackage(try Zip.read(bytes))
            let before = Self.census(package), after = Self.census(saved)
            var diffs = [String]()
            for k in Set(before.keys).union(after.keys).sorted() where before[k, default: 0] != after[k, default: 0] {
                diffs.append("\(k) \(before[k, default: 0])->\(after[k, default: 0])")
            }
            if !diffs.isEmpty || after["dangling commentRel", default: 0] > 0 { lost += 1 }
            // A duplicated commented slide carries its comments, and its pointer resolves too.
            let dup = DeckController()
            dup.load(state, theme: theme, package: package)
            for i in state.slides.indices.reversed() where state.slides[i].carryPart.map({ package.rels($0).contains { $0.kind == "comments" } }) == true {
                dup.duplicateSlide(i)
            }
            let dupBytes = try Pptx.write(dup)
            if let out = ProcessInfo.processInfo.environment["COMMENT_OUT"] {
                try dupBytes.write(to: URL(fileURLWithPath: out + "/dup-" + (path as NSString).lastPathComponent))
            }
            let dupped = Self.census(PptxPackage(try Zip.read(dupBytes)))
            if dupped["dangling commentRel", default: 0] > 0 { lost += 1; diffs.append("duplicate: dangling \(dupped["dangling commentRel"]!)") }
            if dupped["modern cm", default: 0] > 0 {
                let names = PptxPackage(try Zip.read(dupBytes)).parts.keys.filter { $0.hasPrefix("ppt/comments/modernComment_") }
                XCTAssertFalse(names.contains { $0.contains("-c") }, "a duplicated thread is named as PowerPoint names it: \(names.sorted())")
                diffs.append("modern parts \(names.sorted().map { ($0 as NSString).lastPathComponent })")
            }
            diffs.append("dup legacy \(dupped["legacy cm", default: 0]) modern \(dupped["modern cm", default: 0])")
            print("CENSUS \((path as NSString).lastPathComponent.prefix(24)) \(before.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")) | \(diffs.allSatisfy { $0.hasPrefix("dup") || $0.hasPrefix("modern parts") } ? "same; " + diffs.joined(separator: "; ") : diffs.joined(separator: "; "))")
        }
        print("CENSUS decks changed: \(lost)")
        XCTAssertEqual(lost, 0)
    }

    /// S-CO-1 UI: comments made here are written as PowerPoint writes them (a modern part per slide, authors.xml),
    /// and read back as made: text, replies, resolved, the shape they are on.
    func testNewCommentsRoundTrip() throws {
        _ = OfficeFonts.register()
        let deck = SlidesSample.make()
        deck.select(0)
        XCTAssertEqual(deck.newComment("  Check the title  "), 0)
        deck.replyComment(slide: 0, thread: 0, "Done & dusted\nsecond line")
        deck.select(1)
        let shape = deck.currentSlide.shapes[0]
        deck.selectShapes([shape])
        deck.newComment("On a shape <b>")
        deck.resolveComment(slide: 1, thread: 0, true)
        XCTAssertEqual(deck.commentCount, 2)
        deck.undo()
        XCTAssertFalse(deck.commentThreads(1)[0].resolved, "undo takes the resolve back")
        deck.redo()

        let bytes = try Pptx.write(deck)
        let p = PptxPackage(try Zip.read(bytes))
        let c = Self.census(p)
        XCTAssertEqual(c["modern cm"], 2)
        XCTAssertEqual(c["modern reply"], 1)
        XCTAssertEqual(c["modern authors"], 1, "one author, named once")
        XCTAssertEqual(c["dangling commentRel", default: 0], 0)
        XCTAssertEqual(c["ctype comments"], 2)
        XCTAssertEqual(c["ctype authors"], 1)
        XCTAssertEqual(c["rels to authors"], 1)
        let names = p.parts.keys.filter { $0.hasPrefix("ppt/comments/") }.sorted()
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("ppt/comments/modernComment_10") }, "\(names)")
        for n in names { XCTAssertNotNil(p.xml(n), "\(n) parses") }
        XCTAssertNotNil(p.xml("ppt/authors.xml"))
        let s2 = String(decoding: p.parts["ppt/slides/slide2.xml"]!, as: UTF8.self)
        XCTAssertTrue(s2.contains("p14:creationId"), "a commented slide gets the creation id its anchor names")

        let (state, theme, package) = try Pptx.read(bytes)
        let back = DeckController()
        back.load(state, theme: theme, package: package)
        let t0 = back.commentThreads(0), t1 = back.commentThreads(1)
        XCTAssertEqual(t0.map(\.top.text), ["Check the title"])
        XCTAssertEqual(t0.first?.replies.map(\.text), ["Done & dusted\nsecond line"])
        XCTAssertNil(t0.first?.shapeId)
        XCTAssertEqual(t1.first?.top.text, "On a shape <b>")
        XCTAssertEqual(t1.first?.resolved, true)
        XCTAssertEqual(t1.first?.shapeId.flatMap { id in back.slides[1].shapes.first { $0.id == id }?.name }, shape.name)
        XCTAssertFalse(t1.first?.top.author.isEmpty ?? true)

        // A second save of the read-back deck, untouched, keeps the parts byte for byte.
        let again = PptxPackage(try Zip.read(try Pptx.write(back)))
        for n in names { XCTAssertEqual(again.parts[n], p.parts[n], n) }

        // Deleting the last thread on a slide takes the part and the pointer with it.
        back.deleteComment(slide: 1, thread: 0)
        let gone = PptxPackage(try Zip.read(try Pptx.write(back)))
        XCTAssertEqual(Self.census(gone)["modern cm"], 1)
        XCTAssertEqual(Self.census(gone)["dangling commentRel", default: 0], 0)
        XCTAssertFalse(String(decoding: gone.parts["ppt/slides/slide2.xml"]!, as: UTF8.self).contains("commentRel"))
    }

    /// A reply on an opened deck's thread: modern threads keep their ids and anchors, the file's authors.xml gains the
    /// new author; a legacy slide's comments come over as modern ones (the lab decks, test/lab/comments1).
    func testReplyingInOpenedDecks() throws {
        _ = OfficeFonts.register()
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../test/lab/comments1").standardized
        for name in ["modern-pt.pptx", "45545_Comment.pptx"] {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { throw XCTSkip("lab deck \(name) not restored") }
            let (state, theme, package) = try Pptx.read(data)
            let deck = DeckController()
            deck.load(state, theme: theme, package: package)
            guard let i = deck.slides.indices.first(where: { !deck.commentThreads($0).isEmpty }) else { XCTFail(name); continue }
            let before = deck.commentThreads(i)
            let authorsBefore = Self.census(package)["modern authors", default: 0]
            deck.replyComment(slide: i, thread: 0, "Seen")
            let bytes = try Pptx.write(deck)
            let p = PptxPackage(try Zip.read(bytes))
            let c = Self.census(p)
            XCTAssertEqual(c["dangling commentRel", default: 0], 0, name)
            let (s2, t2, p2) = try Pptx.read(bytes)
            let back = DeckController()
            back.load(s2, theme: t2, package: p2)
            let after = back.commentThreads(i)
            XCTAssertEqual(after.count, before.count, name)
            XCTAssertEqual(after.map(\.top.text), before.map(\.top.text), name)
            XCTAssertEqual(after.first?.replies.last?.text, "Seen", name)
            XCTAssertEqual(after.first?.replies.count, (before.first?.replies.count ?? 0) + 1, name)
            if name.hasPrefix("modern") {
                XCTAssertEqual(after.map(\.top.id), before.map(\.top.id))
                XCTAssertEqual(after.map(\.top.author), before.map(\.top.author))
                XCTAssertEqual(c["modern authors"], authorsBefore + (before.contains { $0.top.author == PdfExport.authorName() } ? 0 : 1))
            } else {
                XCTAssertEqual(after.map(\.top.author), before.map(\.top.author), "legacy authors come over by name")
            }
            print("REPLY \(name) slide \(i + 1): threads \(after.count), parts \(p.parts.keys.filter { $0.hasPrefix("ppt/comments/") }.sorted())")
        }
    }

    /// Writes the PowerPoint lab decks (S-CO-1 UI) to COMMENT_LAB_OUT: comments made here, on a new deck and on opened ones.
    func testWriteCommentLab() throws {
        guard let out = ProcessInfo.processInfo.environment["COMMENT_LAB_OUT"] else { throw XCTSkip("COMMENT_LAB_OUT not set") }
        _ = OfficeFonts.register()
        let deck = SlidesSample.make()
        deck.select(0)
        deck.newComment("Slide comment from Starling")
        deck.replyComment(slide: 0, thread: 0, "A reply")
        deck.replyComment(slide: 0, thread: 0, "Second reply")
        deck.select(1)
        deck.selectShapes([deck.currentSlide.shapes[0]])
        deck.newComment("On the first shape, resolved")
        deck.resolveComment(slide: 1, thread: 0, true)
        deck.newComment("Second thread, deleted reply")
        deck.replyComment(slide: 1, thread: 1, "gone")
        deck.deleteReply(slide: 1, thread: 1, reply: 0)
        if deck.slides.count > 2 { deck.select(2); deck.newComment("Thread to delete"); deck.deleteComment(slide: 2, thread: 0) }
        try Pptx.write(deck).write(to: URL(fileURLWithPath: out + "/new-deck.pptx"))
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../test/lab/comments1").standardized
        for name in ["modern-pt.pptx", "45545_Comment.pptx"] {
            let (state, theme, package) = try Pptx.read(try Data(contentsOf: dir.appendingPathComponent(name)))
            let d = DeckController()
            d.load(state, theme: theme, package: package)
            guard let i = d.slides.indices.first(where: { !d.commentThreads($0).isEmpty }) else { continue }
            d.replyComment(slide: i, thread: 0, "Reply from Starling")
            d.select(i)
            d.newComment("New thread from Starling")
            try Pptx.write(d).write(to: URL(fileURLWithPath: out + "/edited-" + name))
        }
    }

    /// Lab comments2: PowerPoint turned a legacy dt of 09:17:10 (local, no zone) into created 17:17:10 on a UTC-8
    /// box. A converted legacy comment must say the same instant, or it shows hours early.
    func testLegacyTimeBecomesUTC() {
        let pst = TimeZone(identifier: "America/Los_Angeles")!
        let november = Date(timeIntervalSince1970: 1_795_000_000)  // 2026-11-17, standard time
        XCTAssertEqual(SlideComments.legacyToUTC("2007-10-23T09:17:10.968", zone: pst, now: november), "2007-10-23T17:17:10.968",
                       "PowerPoint's own conversion: today's offset, though October 2007 was daylight time")
        XCTAssertEqual(SlideComments.legacyToUTC("2026-11-28T20:00:00", zone: pst, now: november), "2026-11-29T04:00:00.000")
        XCTAssertEqual(SlideComments.legacyToUTC("2026-11-28T09:17:10.968", zone: TimeZone(secondsFromGMT: 0)!), "2026-11-28T09:17:10.968")
        XCTAssertEqual(SlideComments.legacyToUTC("garbage"), "garbage")
        XCTAssertEqual(SlideComments.legacyToUTC("2026-11-28T09:17:10Z"), "2026-11-28T09:17:10Z")
        XCTAssertEqual(SlideComments.now().count, 23)
    }
}
