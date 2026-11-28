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
}
