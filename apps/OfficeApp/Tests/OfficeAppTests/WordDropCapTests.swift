// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-PA-7: Insert > Drop Cap, saved as Word saves it.
final class WordDropCapTests: XCTestCase {
    private func controller() -> RichDocumentController {
        RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Once upon a time there was a drop cap."), RichParagraph(text: "Next")]))
    }

    private func documentXML(_ d: RichDocument) throws -> String {
        let data = try DocxFormat.write(d, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(try Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    func testDroppedSavesWordsDropCapParagraph() throws {
        let c = controller()
        XCTAssertTrue(WordDropCap.apply(.init(position: .drop, lines: 3), in: c))
        let p = c.document.paragraphs[0]
        XCTAssertEqual(p.text, "\u{FFFC}nce upon a time there was a drop cap.")
        XCTAssertEqual(WordDropCap.current(p)?.options, .init(position: .drop, lines: 3))
        let xml = try documentXML(c.document)
        XCTAssertTrue(xml.containsSubstring("w:dropCap=\"drop\""), xml)
        XCTAssertTrue(xml.containsSubstring("w:lines=\"3\""), xml)
        XCTAssertTrue(xml.containsSubstring("<w:t>O</w:t>"), xml)
        XCTAssertFalse(xml.containsSubstring("Drop cap"), "no text box: \(xml)")
        // Read back, it is the same drop cap, and the paragraphs are as they were.
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document
        XCTAssertEqual(back.paragraphs.count, 2)
        XCTAssertEqual(WordDropCap.current(back.paragraphs[0])?.options, .init(position: .drop, lines: 3))
        XCTAssertEqual(try documentXML(back).components(separatedBy: "w:dropCap=").count, 2)
    }

    /// Lab dcap: Word's size, line and lowering for a 12 pt Aptos paragraph at 1.16 lines (278), single, double and exact 18.
    func testSizesAreWords() throws {
        func xml(lines: Int, multiple: Double = 278.0 / 240, exact: Double? = nil, size: Double = 12) throws -> String {
            var p = RichParagraph(text: "Once upon a time")
            p.runs = [Run(length: 16, style: { var s = CharStyle(); s.fontSize = size; return s }())]
            p.style.lineSpacing = multiple; p.style.lineHeightPoints = exact
            let c = RichDocumentController(document: RichDocument(paragraphs: [p]))
            XCTAssertTrue(WordDropCap.apply(.init(position: .drop, lines: lines), in: c))
            return try documentXML(c.document)
        }
        for (lines, multiple, exact, size, line, sz, position) in [
            (3, 278.0 / 240, nil, 12.0, 1018, 126, -8), (2, 278.0 / 240, nil, 12, 678, 76, -2), (5, 278.0 / 240, nil, 12, 1696, 227, -21),
            (10, 278.0 / 240, nil, 12, 3393, 478, -52), (3, 1, nil, 12, 878, 112, -10), (3, 2, nil, 12, 1757, 199, 3),
            (3, 1, 18.0, 12, 1080, 132, -13), (3, 278.0 / 240, nil, 20, 1696, 210, -13)] as [(Int, Double, Double?, Double, Int, Int, Int)] {
            let x = try xml(lines: lines, multiple: multiple, exact: exact, size: size)
            let cap = x.rangeOfSubstring("<w:framePr").map { String(x[$0.lowerBound...].prefix(420)) } ?? x
            let tag = "\(lines) lines, \(multiple), \(exact ?? 0), \(size) pt: want \(line) \(sz) \(position)"
            XCTAssertTrue(x.containsSubstring("w:line=\"\(line)\""), tag + ": " + cap)
            XCTAssertTrue(x.containsSubstring("<w:sz w:val=\"\(sz)\"/>"), tag + ": " + cap)
            XCTAssertTrue(x.containsSubstring("<w:position w:val=\"\(position)\"/>"), tag + ": " + cap)
        }
    }

    func testInMarginWithFontAndDistance() throws {
        let c = controller()
        XCTAssertTrue(WordDropCap.apply(.init(position: .margin, font: "Georgia", lines: 4, distance: 6), in: c))
        XCTAssertEqual(WordDropCap.current(c.document.paragraphs[0])?.options, .init(position: .margin, font: "Georgia", lines: 4, distance: 6))
        let xml = try documentXML(c.document)
        XCTAssertTrue(xml.containsSubstring("w:dropCap=\"margin\""), xml)
        XCTAssertTrue(xml.containsSubstring("w:hSpace=\"120\""), xml)
        XCTAssertTrue(xml.containsSubstring("w:ascii=\"Georgia\""), xml)
    }

    func testNoneGivesTheLetterBackAndUndoRestores() {
        let c = controller()
        let before = c.document
        WordDropCap.apply(.init(position: .drop), in: c)
        XCTAssertTrue(WordDropCap.apply(.init(position: .none), in: c))
        XCTAssertEqual(c.document.paragraphs[0].text, "Once upon a time there was a drop cap.")
        XCTAssertNil(WordDropCap.current(c.document.paragraphs[0]))
        c.undo(); c.undo()
        XCTAssertEqual(c.document.paragraphs[0].text, before.paragraphs[0].text)
        XCTAssertNil(WordDropCap.current(c.document.paragraphs[0]))
    }

    func testInsertTabDropCapMenuAndDialog() {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"), size: Size(1600, 900))
        let state = ui.state(OfficeShellState.self)!
        state.session.controller.insertText("Hello world")
        XCTAssertTrue(ui.tap(text: "Insert")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Drop Cap")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Dropped")); ui.pump()
        XCTAssertEqual(WordDropCap.current(state.session.controller.document.paragraphs[0])?.options.position, .drop)
        XCTAssertTrue(ui.tap(text: "Drop Cap")); ui.pump()
        XCTAssertTrue(ui.tap(text: "Drop Cap Options...")); ui.pump()
        XCTAssertTrue(ui.has(text: "Lines to drop:"))
        XCTAssertTrue(ui.tap(text: "In margin")); ui.pump()
        XCTAssertTrue(ui.tap(text: "OK")); ui.pump()
        XCTAssertEqual(WordDropCap.current(state.session.controller.document.paragraphs[0])?.options.position, .margin)
        XCTAssertFalse(ui.has(text: "Lines to drop:"))
    }

    func testAFilesDropCapIsWrittenBackAsItWas() throws {
        // A Word drop cap paragraph, as Word writes one, read and saved.
        let cap = "<w:p><w:pPr><w:keepNext/><w:framePr w:dropCap=\"drop\" w:lines=\"3\" w:wrap=\"around\" w:vAnchor=\"text\" w:hAnchor=\"text\"/><w:spacing w:after=\"0\" w:line=\"1077\" w:lineRule=\"exact\"/><w:textAlignment w:val=\"baseline\"/><w:rPr><w:position w:val=\"-9\"/><w:sz w:val=\"143\"/></w:rPr></w:pPr><w:r><w:rPr><w:position w:val=\"-9\"/><w:sz w:val=\"143\"/></w:rPr><w:t>W</w:t></w:r></w:p>"
        let base = try Zip.read(try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "ord here.")]), pageSetup: .letter)).map { e -> ZipEntry in
            guard e.name == "word/document.xml" else { return e }
            let x = String(decoding: e.data, as: UTF8.self)
            let at = try XCTUnwrap(x.rangeOfSubstring("<w:body>"))
            var y = x; y.insert(contentsOf: cap, at: at.upperBound)
            return ZipEntry(name: e.name, data: Data(y.utf8))
        }
        let doc = try DocxFormat.read(try Zip.write(base)).document
        XCTAssertEqual(WordDropCap.current(doc.paragraphs[0])?.options.lines, 3)
        let xml = try documentXML(doc)
        XCTAssertTrue(xml.containsSubstring("w:line=\"1077\""), xml)
        XCTAssertTrue(xml.containsSubstring("<w:sz w:val=\"143\"/>"), xml)
        XCTAssertFalse(xml.containsSubstring("Drop cap"), xml)
    }
}
