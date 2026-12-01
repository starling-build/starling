// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-CH-4: East Asian typography as a Writer workflow: emphasis marks in the Font dialog, the Phonetic Guide, the Asian
/// Layout menu and Enclose Characters, each saved as the XML Word writes for it.
final class EastAsianTypographyTests: XCTestCase {
    private func xml(_ doc: RichDocument) throws -> String {
        let data = try DocxFormat.write(doc, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    func testFontDialogEmphasisMarkSavesAsWEm() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"))
        defer { ui.dispose() }
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        let c = session.controller
        c.insertText("重要な言葉"); c.selectAll()
        session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.has(id: "ft-em-dot"))
        XCTAssertTrue(ui.tap(id: "ft-em-dot")); ui.pump()
        ui.press(.enter); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.emphasis, "dot")
        let x = try xml(c.document)
        XCTAssertTrue(x.containsSubstring("<w:em w:val=\"dot\"/>"), x)
        XCTAssertEqual(try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0].runs[0].style.emphasis, "dot")
        // The mark below the text, then none.
        c.selectAll(); session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "ft-em-underDot")); ui.pump(); ui.press(.enter); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.emphasis, "underDot")
        c.selectAll(); session.onFontDialog?(); ui.pump()
        XCTAssertTrue(ui.tap(id: "ft-em-none")); ui.pump(); ui.press(.enter); ui.pump()
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.emphasis)
        XCTAssertFalse(try xml(c.document).containsSubstring("<w:em "))
        c.undo()
        XCTAssertEqual(c.document.paragraphs[0].runs[0].style.emphasis, "underDot", "one undo step")
    }
}
