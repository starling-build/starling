// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-CH-1: Home > Font puts the face in the slot of each run's script (Latin, complex scripts, East Asian), the
/// size box sets both sizes, the Font dialog has the Complex scripts face and size, and all of it saves.
final class ComplexScriptFontTests: XCTestCase {
    private func xml(_ doc: RichDocument) throws -> String {
        let data = try DocxFormat.write(doc, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    func testFontGoesToTheComplexSlotOfArabicText() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "abc مرحبا")]))
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 3))
        c.setFontFamily("Tahoma")
        var runs = c.document.paragraphs[0].runs
        XCTAssertEqual(runs[0].style.fontFamily, "Tahoma")
        XCTAssertNil(runs[0].style.complexFontFamily, "Latin letters only: the complex slot is left alone")
        c.selectAll()
        c.setFontFamily("Arial")
        runs = c.document.paragraphs[0].runs
        XCTAssertTrue(runs.allSatisfy { $0.style.fontFamily == "Arial" && $0.style.complexFontFamily == "Arial" },
                      "a selection with Arabic letters takes the face for its complex script too")
        XCTAssertTrue(runs.allSatisfy { $0.style.eastAsiaFontFamily == nil }, "Arial is not an East Asian face")
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0].runs
        XCTAssertEqual(back.last?.style.complexFontFamily, "Arial")
        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.fontFamily, "Tahoma", "one undo step")
    }

    func testAnEastAsianFaceSetsTheEastAsianSlot() {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "日本語")]))
        c.selectAll()
        c.setFontFamily("MS Mincho", eastAsianFace: OfficeFonts.isEastAsianFace("MS Mincho"))
        let s = c.document.paragraphs[0].runs[0].style
        XCTAssertEqual(s.fontFamily, "MS Mincho")
        XCTAssertEqual(s.eastAsiaFontFamily, "MS Mincho")
    }

    func testTheSizeBoxSetsBothSizesAndSavesThem() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "שלום")]))
        c.selectAll()
        c.setFontSize(14)
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.complexFontSize, 14)
        XCTAssertTrue(try xml(c.document).containsSubstring("<w:sz w:val=\"28\"/><w:szCs w:val=\"28\"/>"))
        // A complex size of its own is kept on save.
        var f = RichDocumentController.CharFormat(c.document.paragraphs[0].runs[0].style)
        f.complexSize = 16; f.complexFamily = "David"
        c.setCharFormat(f)
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:sz w:val=\"28\"/><w:szCs w:val=\"32\"/>"), x)
        XCTAssertTrue(x.containsSubstring("w:cs=\"David\""))
        c.stepFontSize(+1, base: 11)
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.complexFontSize, c.document.paragraphs[0].runs[0].style.fontSize,
                       "Grow Font moves both sizes")
    }

    func testFontDialogComplexScriptsBox() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        let c = session.controller
        c.insertText("مرحبا"); c.selectAll()
        session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "ft-cs-size"))
        XCTAssertTrue(ui.tap(id: "ft-complex")); ui.type("Traditional Arabic"); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.complexFontFamily, "Traditional Arabic")
        XCTAssertEqual(ui.overflowingFlexes(), 0)
        c.undo()
        XCTAssertNotEqual(c.document.paragraphs[0].runs[0].style.complexFontFamily, "Traditional Arabic")
    }
}
