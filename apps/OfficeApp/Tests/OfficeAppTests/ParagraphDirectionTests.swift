// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// W-PA-5: right-to-left paragraphs and runs — Word's direction buttons and Ctrl+Left/Right Shift, alignment
/// buttons that mean the side they show, typed Hebrew marked w:rtl, arrows that move the caret on screen.
final class ParagraphDirectionTests: XCTestCase {
    private func controller(_ texts: [String]) -> RichDocumentController {
        let c = RichDocumentController(document: RichDocument(paragraphs: texts.map { RichParagraph(text: $0) }))
        return c
    }

    func testDirectionIsOneUndoStepAndKeepsTheStoredAlignment() {
        let c = controller(["Alpha", "Beta"])
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 1), focus: RichPosition(paragraph: 1, offset: 2))
        c.setParagraphDirection(rightToLeft: true)
        XCTAssertTrue(c.document.paragraphs.allSatisfy { $0.style.rightToLeft })
        XCTAssertTrue(c.document.paragraphs.allSatisfy { $0.style.alignment == .left }, "still at its start: now the right margin")
        XCTAssertTrue(c.caretParagraphIsRightToLeft)
        c.undo()
        XCTAssertTrue(c.document.paragraphs.allSatisfy { !$0.style.rightToLeft })
    }

    func testAlignmentButtonsMeanTheSideTheyShow() {
        let c = controller(["שלום", "Hello"])
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 0))
        c.setParagraphDirection(rightToLeft: true)
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 1, offset: 5))
        c.setAlignmentShown(.right)
        XCTAssertEqual(c.document.paragraphs[0].style.alignment, .left, "Align Right in a right-to-left paragraph is its start (w:jc left)")
        XCTAssertEqual(c.document.paragraphs[1].style.alignment, .right)
        c.setAlignmentShown(.left)
        XCTAssertEqual(c.document.paragraphs[0].style.alignment, .right)
        XCTAssertEqual(c.document.paragraphs[1].style.alignment, .left)
        c.setAlignmentShown(.center)
        XCTAssertTrue(c.document.paragraphs.allSatisfy { $0.style.alignment == .center })
        XCTAssertEqual(RichDocumentController.alignment(shown: .justify, rightToLeft: true), .justify)
    }

    func testTypedHebrewIsMarkedRightToLeftAndLatinIsNot() {
        let c = controller([""])
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 0))
        c.insertText("שלום")
        c.insertText(" 12 ")
        c.insertText("abc")
        let p = c.document.paragraphs[0]
        XCTAssertEqual(p.text, "שלום 12 abc")
        XCTAssertTrue(p.style(at: 1).rightToLeft, "Hebrew letters: w:rtl")
        XCTAssertTrue(p.style(at: 6).rightToLeft, "the space and digits keep the run's direction")
        XCTAssertFalse(p.style(at: 9).rightToLeft, "Latin letters: no w:rtl")
    }

    func testArrowsMoveTheWayTheyPointOnScreen() {
        // "שלום abc": the Hebrew word reads from the right, so Left from its start goes forward through it.
        let c = controller(["שלום abc"])
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 0))
        c.setParagraphDirection(rightToLeft: true)
        c.moveLeftShown(extend: false)
        XCTAssertEqual(c.selection.focus.offset, 1)
        c.moveLeftShown(extend: false)
        XCTAssertEqual(c.selection.focus.offset, 2)
        c.moveRightShown(extend: false)
        XCTAssertEqual(c.selection.focus.offset, 1)
        // In the Latin word Left goes back toward its start, as in left-to-right text.
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 7))
        c.moveLeftShown(extend: false)
        XCTAssertEqual(c.selection.focus.offset, 6)
        c.moveRightShown(extend: false)
        XCTAssertEqual(c.selection.focus.offset, 7)
        // A left-to-right paragraph of English is unchanged.
        let e = controller(["Hello"])
        e.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 2))
        e.moveLeftShown(extend: false); XCTAssertEqual(e.selection.focus.offset, 1)
        e.moveRightShown(extend: false); XCTAssertEqual(e.selection.focus.offset, 2)
        // A selection collapses to its left side on screen: the logical end in Hebrew.
        let h = controller(["שלום"])
        h.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 1), focus: RichPosition(paragraph: 0, offset: 3))
        h.moveLeftShown(extend: false)
        XCTAssertEqual(h.selection.focus.offset, 3)
    }

    func testSavedAsWordWritesIt() throws {
        let c = controller(["", "Plain"])
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 0))
        c.insertText("שלום")
        c.setParagraphDirection(rightToLeft: true)
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        let xml = String(decoding: try XCTUnwrap(try Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(xml.containsSubstring("<w:bidi/>"))
        XCTAssertTrue(xml.containsSubstring("<w:rtl/>"))
        let back = try DocxFormat.read(data).document
        XCTAssertTrue(back.paragraphs[0].style.rightToLeft, "w:bidi read back")
        XCTAssertTrue(back.paragraphs[0].style(at: 1).rightToLeft, "w:rtl read back")
        XCTAssertFalse(back.paragraphs[1].style.rightToLeft)
    }

    func testRightToLeftParagraphStartsAtTheRightMargin() {
        let c = controller(["שלום"])
        c.selection = RichSelection(caret: RichPosition(paragraph: 0, offset: 0))
        func x() -> Double {
            let theme = RichTextTheme(fontFamily: "Times New Roman", fontSize: 12)
            let layout = RichLayout(theme: theme, paragraphCount: c.document.paragraphs.count)
            layout.width = 400
            layout.ensureLaidOut(c.document)
            return layout.caretRect(RichPosition(paragraph: 0, offset: 0), c.document).left
        }
        let ltrX = x()
        c.setParagraphDirection(rightToLeft: true)
        let rtlX = x()
        XCTAssertGreaterThan(rtlX, ltrX + 300, "the first letter stands at the right margin")
    }

    /// The ribbon's two buttons and Word's Ctrl+Right Shift / Ctrl+Left Shift.
    func testRibbonButtonsAndCtrlShiftKeys() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1440, 932))
        defer { ui.dispose() }
        ui.pump()
        ui.type("Alpha"); ui.pump()
        let session = try XCTUnwrap(ui.state(OfficeShellState.self)).session
        func rtl() -> Bool { session.controller.document.paragraphs[0].style.rightToLeft }
        // The points test/scripts/writer-rtl.txt clicks, at the Mac window size (RTL_MARKS=file writes them).
        if let path = ProcessInfo.processInfo.environment["RTL_MARKS"], !path.isEmpty {
            let tips = ["Left-to-Right Text Direction", "Right-to-Left Text Direction", "Align Left", "Align Right"]
            let lines = ScreenMarks.lines(root: ui.elements().first, view: Size(1440, 932))
            let out = lines.filter { l in tips.contains { l.hasPrefix("tip\t\($0)\t") } }.joined(separator: "\n") + "\n"
            FileManager.default.createFile(atPath: path, contents: Data(out.utf8))
        }
        XCTAssertTrue(ui.tap(tip: "Right-to-Left Text Direction")); ui.pump()
        XCTAssertTrue(rtl())
        XCTAssertTrue(session.summary.rightToLeft)
        XCTAssertEqual(session.summary.alignment, .right, "Align Right lights for a right-to-left paragraph at its start")
        XCTAssertTrue(ui.tap(tip: "Left-to-Right Text Direction")); ui.pump()
        XCTAssertFalse(rtl())
        func key(_ logical: Int64, _ type: KeyEventType) {
            _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: type, physical: 0, logical: logical, character: nil, synthesized: false))
        }
        let ctrl: Int64 = 0xFFE3, shiftLeft: Int64 = 0xFFE1, shiftRight: Int64 = 0xFFE2
        key(ctrl, .down); key(shiftRight, .down); key(shiftRight, .up); key(ctrl, .up); ui.pump()
        XCTAssertTrue(rtl(), "Ctrl+Right Shift")
        key(ctrl, .down); key(shiftLeft, .down); key(shiftLeft, .up); key(ctrl, .up); ui.pump()
        XCTAssertFalse(rtl(), "Ctrl+Left Shift")
        // Ctrl+Shift+another key is that key's shortcut, not a direction.
        key(ctrl, .down); key(shiftRight, .down); key(0xFF51, .down); key(0xFF51, .up); key(shiftRight, .up); key(ctrl, .up); ui.pump()
        XCTAssertFalse(rtl())
        XCTAssertEqual(ui.overflowingFlexes(), 0)
    }
}
