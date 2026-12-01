// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import OfficeText
import XCTest
@testable import Flutter
import FlutterSwiftBridge

final class RichDocumentCodecTests: XCTestCase {
    private func sample() -> RichDocument {
        var a = RichParagraph(text: "Heading one", style: RichParagraphStyle(alignment: .center))
        a.applyStyle(0 ..< 7) { $0.bold = true; $0.color = Color(0xFF336699) }
        a.bookmarks = ["_Toc1"]
        var b = RichParagraph(text: "Body with a link and 中文。")
        b.applyStyle(5 ..< 9) { $0.italic = true; $0.link = "https://example.com/x?y=1" }
        var c = RichParagraph(text: "cell", style: .cell)
        c.cell = CellRef(table: "t1", row: 0, column: 0, fill: Color(0xFFEEEEEE))
        var doc = RichDocument(paragraphs: [a, b, c, RichParagraph()])
        doc.header = "H {PAGE}"
        doc.tableColumns["t1"] = [120, 240.5]
        doc.tableStyles["t1"] = TableStyle(borders: true, headerRow: true)
        doc.listFormats["L1"] = [0: ListLevelFormat(text: "%1)", format: .lowerRoman)]
        doc.keptParts["word/footnotes.xml"] = Data([1, 2, 3, 0, 255])
        doc.defaultTabStop = 42
        doc.keptSettings["w:autoHyphenation"] = "<w:autoHyphenation/>"
        return doc
    }

    func testRoundTripIsExact() throws {
        var doc = sample()
        doc.assignParagraphIDs()
        let data = try RichDocumentEnvelope.encode(doc)
        let back = try RichDocumentEnvelope.decode(data)
        XCTAssertEqual(back, doc)
        // And stable: the same document encodes to the same bytes.
        XCTAssertEqual(try RichDocumentEnvelope.encode(back), data)
    }

    func testIDsAssignedOnceAndUnique() {
        var doc = sample()
        XCTAssertFalse(doc.paragraphIDsAreUnique)
        doc.assignParagraphIDs()
        XCTAssertTrue(doc.paragraphIDsAreUnique)
        let ids = doc.paragraphs.map(\.id)
        doc.assignParagraphIDs()
        XCTAssertEqual(doc.paragraphs.map(\.id), ids, "a second pass changes nothing")
        XCTAssertTrue(ids.allSatisfy { $0 != 0 && $0 < 0x8000_0000 })
    }

    func testSplitKeepsHeadIDAndJoinKeepsHead() {
        var p = RichParagraph(text: "abcdef")
        p.id = 0x1234_5678
        let tail = p.split(at: 3)
        XCTAssertEqual(p.id, 0x1234_5678)
        XCTAssertNotEqual(tail.id, 0)
        XCTAssertNotEqual(tail.id, p.id)
        var head = p
        head.append(tail)
        XCTAssertEqual(head.id, 0x1234_5678)
        // A paragraph that never had an id does not invent one on split.
        var q = RichParagraph(text: "xy")
        XCTAssertEqual(q.split(at: 1).id, 0)
    }

    func testOpaqueColourSurvives() throws {
        // Above Int32.max: the decoder must not go through Int (32 bits on wasm).
        var p = RichParagraph(text: "x")
        p.applyStyle(0 ..< 1) { $0.color = Color(0xFFFFFFFF) }
        let doc = RichDocument(paragraphs: [p])
        let back = try RichDocumentEnvelope.decode(try RichDocumentEnvelope.encode(doc))
        XCTAssertEqual(back.paragraphs[0].runs[0].style.color?.toARGB32(), 0xFFFFFFFF)
    }

    func testRunOriginalCheckAboveInt32Decodes() throws {
        // A run read from a .docx keeps its w:rPr and a hashValue check of its look: 64 bits when written
        // natively (1545075023452001557 in office-suite.docx's page). Decoding it as Int failed on wasm,
        // where Int is 32 bits, and the web reader could not open the page (R-SITE-1).
        var p = RichParagraph(text: "x")
        p.applyStyle(0 ..< 1) { $0.stampOriginal("<w:b/>") }
        let doc = RichDocument(paragraphs: [p])
        let back = try RichDocumentEnvelope.decode(try RichDocumentEnvelope.encode(doc))
        XCTAssertEqual(back.paragraphs[0].runs[0].style.originalRPr, "<w:b/>", "same process: the check still matches")
        // A page stored before the stable check (R-FIDELITY-5b) holds the raw 64-bit check.
        var text = String(decoding: try RichDocumentEnvelope.encode(doc), as: UTF8.self)
        let stable = StableCheck.of({ var s = back.paragraphs[0].runs[0].style; s.origRPr = nil; s.origCheck = 0; s.origExtras = nil; return s }())
        text = text.replacingOccurrences(of: "\"origStable\":\(stable)", with: "\"origCheck\":1545075023452001557")
        XCTAssertTrue(text.contains("1545075023452001557"))
        let far = try RichDocumentEnvelope.decode(Data(text.utf8))
        XCTAssertEqual(far.paragraphs[0].runs[0].style.origRPr, "<w:b/>")
    }

    /// The check that a run's look still matches the file's run properties is the same in every process: a page
    /// saved by one process and opened by another (a restart, the web reader) writes the file's own properties back.
    /// It was `hashValue`, seeded per process, so after a restart every run was written from the fields (R-FIDELITY-5b).
    func testRunOriginalCheckSurvivesAFreshProcess() throws {
        var p = RichParagraph(text: "xy")
        p.applyStyle(0 ..< 2) { $0.bold = true; $0.fontSize = 13; $0.stampOriginal("<w:b/><w:bCs/><w:sz w:val=\"26\"/>") }
        let text = String(decoding: try RichDocumentEnvelope.encode(RichDocument(paragraphs: [p])), as: UTF8.self)
        // The stored check is a constant: any process writes and accepts the same number.
        XCTAssertTrue(text.contains("\"origStable\":\(Self.boldThirteen)"), "stored: \(text)")
        XCTAssertFalse(text.contains("\"origCheck\""), "no per-process check stored")
        let back = try RichDocumentEnvelope.decode(Data(text.utf8))
        XCTAssertEqual(back.paragraphs[0].runs[0].style.originalRPr, "<w:b/><w:bCs/><w:sz w:val=\"26\"/>")
        // A look edited outside this code (the stored size changed) no longer checks.
        let edited = text.replacingOccurrences(of: "\"fontSize\":13", with: "\"fontSize\":14")
        XCTAssertNotEqual(edited, text)
        XCTAssertNil(try RichDocumentEnvelope.decode(Data(edited.utf8)).paragraphs[0].runs[0].style.originalRPr)
        // And a dictionary field checks the same whatever order its keys come in.
        var a = CharStyle(); a.preservedFieldProperties = ["k1": "a", "k2": "b", "k3": "c"]
        var b = CharStyle(); b.preservedFieldProperties = ["k3": "c", "k2": "b", "k1": "a"]
        XCTAssertEqual(StableCheck.of(a), StableCheck.of(b))
        b.preservedFieldProperties["k2"] = "x"
        XCTAssertNotEqual(StableCheck.of(a), StableCheck.of(b))
    }

    private static let boldThirteen: Int64 = -564757197115939932

    func testUnknownSchemaIsRefused() throws {
        let data = Data(#"{"schema":99,"document":{"paragraphs":[]}}"#.utf8)
        XCTAssertThrowsError(try RichDocumentEnvelope.decode(data))
    }

    func testShapeEffectsSurviveEncoding() throws {
        var shape = ShapeOutline(kind: .box, color: Color(0xFF336699), width: 1.5)
        shape.fill = Color(0xFF963F46)
        shape.blur = 10
        shape.innerShadow = (Color(0x80000000), 3, 4, 2)
        let back = try JSONDecoder().decode(ShapeOutline.self, from: JSONEncoder().encode(shape))
        XCTAssertEqual(back, shape)
        XCTAssertEqual(back.innerShadow?.dx, 3)
        XCTAssertEqual(back.innerShadow?.color.toARGB32(), 0x80000000)
    }

    func testShapeSavedBeforeEffectsStillDecodes() throws {
        let data = Data(#"{"kind":{"box":{}},"width":1.5,"flipped":false}"#.utf8)
        let shape = try JSONDecoder().decode(ShapeOutline.self, from: data)
        XCTAssertEqual(shape, ShapeOutline(kind: .box, color: nil, width: 1.5))
        XCTAssertEqual(shape.blur, 0)
        XCTAssertNil(shape.innerShadow)
    }
}
