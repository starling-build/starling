// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-CH-3: Text Fill (Home > Font > Text Effects > Fill): solid, gradient and no fill, saved as Word's `w14:textFill`.
final class TextFillTests: XCTestCase {
    private func controller() -> RichDocumentController {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Effect")]))
        c.selectAll()
        return c
    }

    private func saved(_ doc: RichDocument) throws -> String {
        let data = try DocxFormat.write(doc, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    private var style: (RichDocumentController) -> CharStyle { { $0.document.paragraphs[0].runs[0].style } }

    /// Word re-saves a plain solid fill as the run's colour alone; so do we, and a solid with transparency keeps its element.
    func testASolidFillColoursTheLettersAndIsSavedAsAPlainColour() throws {
        let c = controller()
        c.setTextEffect(TextEffects.fillName, to: TextEffects.solidFill(rgb: "C00000"))
        let s = style(c)
        XCTAssertEqual(s.color?.toARGB32() ?? 0, 0xFFC00000)
        XCTAssertEqual(TextEffects.currentFill(s), .solid("C00000"))
        let out = try saved(c.document)
        XCTAssertFalse(out.containsSubstring("<w14:textFill"), out)
        XCTAssertTrue(out.containsSubstring("<w:color w:val=\"C00000\"/>"), out)
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0].runs[0].style
        XCTAssertEqual(back.color?.toARGB32() ?? 0, 0xFFC00000)
        // With transparency it is no plain colour: the element stays as written.
        let alpha = "<w14:textFill><w14:solidFill><w14:srgbClr w14:val=\"C00000\"><w14:alpha w14:val=\"50000\"/></w14:srgbClr></w14:solidFill></w14:textFill>"
        let d = controller()
        d.setTextEffect(TextEffects.fillName, to: alpha)
        XCTAssertTrue(try saved(d.document).containsSubstring("<w14:textFill>"))
    }

    func testAGradientFillIsDrawnAsAGradientAndSaved() throws {
        let c = controller()
        c.setTextEffect(TextEffects.fillName, to: TextEffects.gradientFill(rgb: "4472C4", angle: 5400000))
        let s = style(c)
        let g = try XCTUnwrap(s.textGradient)
        XCTAssertEqual(g.colors.count, 3)
        XCTAssertEqual(g.angle, 90, accuracy: 0.01)
        XCTAssertEqual(g.positions, [0, 0.5, 1])
        XCTAssertEqual(TextEffects.currentFill(s), .gradient(angle: 5400000))
        XCTAssertGreaterThan(g.colors[0].red, g.colors[2].red, "light to dark")
        let out = try saved(c.document)
        XCTAssertTrue(out.containsSubstring("<w14:gradFill>") && out.containsSubstring("w14:ang=\"5400000\""), out)
    }

    func testNoFillMakesHollowLettersAndAutomaticTakesTheFillOff() throws {
        let c = controller()
        c.setTextEffect(TextEffects.fillName, to: TextEffects.noFill)
        XCTAssertTrue(style(c).noFill)
        XCTAssertEqual(TextEffects.currentFill(style(c)), .hollow)
        c.setTextEffect(TextEffects.fillName, to: TextEffects.gradientFill(rgb: "ED7D31", angle: 0))
        XCTAssertFalse(style(c).noFill)
        XCTAssertNotNil(style(c).textGradient)
        c.setTextEffect(TextEffects.fillName, to: nil)
        XCTAssertNil(style(c).textGradient)
        XCTAssertEqual(TextEffects.currentFill(style(c)), .none)
        XCTAssertFalse(try saved(c.document).containsSubstring("<w14:textFill"))
    }

    func testAFillIsReplacedNotDoubledAndInSchemaOrderWithTheOthers() throws {
        let c = controller()
        c.setTextEffect(TextEffects.fillName, to: TextEffects.gradientFill(rgb: "FF0000", angle: 0))
        c.setTextEffect(TextEffects.outlineName, to: TextEffects.outline(rgb: "000000", points: 1))
        c.setTextEffect(TextEffects.glowName, to: TextEffects.glow(rgb: "4472C4", points: 8))
        c.setTextEffect(TextEffects.fillName, to: TextEffects.gradientFill(rgb: "0000FF", angle: 5400000))
        let out = try saved(c.document)
        XCTAssertEqual(out.components(separatedBy: "<w14:textFill>").count - 1, 1, out)
        let at = ["<w14:glow ", "<w14:textOutline ", "<w14:textFill>"].map { out.rangeOfSubstring($0)?.lowerBound }
        XCTAssertFalse(at.contains { $0 == nil }, out)
        XCTAssertEqual(at.compactMap { $0 }, at.compactMap { $0 }.sorted(), out)
    }

    /// Clear All Text Effects takes the fill off with the rest; a Font Color chosen over a fill takes the fill off, as in Word.
    func testClearAllAndAFontColorTakeTheFillOff() throws {
        let c = controller()
        c.setTextEffect(TextEffects.fillName, to: TextEffects.gradientFill(rgb: "70AD47", angle: 2700000))
        c.clearTextEffects()
        XCTAssertEqual(TextEffects.currentFill(style(c)), .none)
        XCTAssertNil(style(c).textGradient)
        c.setTextEffect(TextEffects.fillName, to: TextEffects.gradientFill(rgb: "70AD47", angle: 2700000))
        c.setTextColor(Color(0xFF123456))
        XCTAssertNil(style(c).textGradient)
        XCTAssertEqual(TextEffects.currentFill(style(c)), .none)
        XCTAssertEqual(style(c).color?.toARGB32() ?? 0, 0xFF123456)
        XCTAssertFalse(try saved(c.document).containsSubstring("<w14:textFill"))
    }

    /// A sample with a line for each fill the menu offers, set through the same controller path as the menu (TEXTFILL_SAMPLE=file writes it).
    func testSampleDocumentUsesEveryFill() throws {
        typealias T = TextEffects
        var lines: [(String, [(String, String?)])] = [("Text fill sample", [])]
        lines.append(("Fill: solid dark red", [(T.fillName, T.solidFill(rgb: "C00000"))]))
        lines.append(("Fill: solid dark blue", [(T.fillName, T.solidFill(rgb: "002060"))]))
        for d in T.gradientDirections { lines.append(("Fill: blue gradient, \(d.name)", [(T.fillName, T.gradientFill(rgb: "4472C4", angle: d.angle))])) }
        for g in T.gradientColors where g.rgb != "4472C4" { lines.append(("Fill: \(g.name.lowercased()) gradient, Linear Down", [(T.fillName, T.gradientFill(rgb: g.rgb, angle: 5400000))])) }
        lines.append(("Fill: none, outline only", [(T.fillName, T.noFill), (T.outlineName, T.outline(rgb: "0070C0", points: 1))]))
        lines.append(("Fill: gold gradient with a dark outline", [(T.fillName, T.gradientFill(rgb: "FFC000", angle: 5400000)), (T.outlineName, T.outline(rgb: "7F6000", points: 0.75))]))
        lines.append(("Fill: solid green with a black outline", [(T.fillName, T.solidFill(rgb: "00B050")), (T.outlineName, T.outline(rgb: "000000", points: 1))]))
        let c = RichDocumentController(document: RichDocument(paragraphs: lines.map { RichParagraph(text: $0.0) }))
        for (i, line) in lines.enumerated() {
            c.selection = RichSelection(anchor: RichPosition(paragraph: i, offset: 0), focus: RichPosition(paragraph: i, offset: line.0.utf16.count))
            c.setFontSize(i == 0 ? 20 : 28)
            for (name, xml) in line.1 { c.setTextEffect(name, to: xml) }
        }
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        if let path = ProcessInfo.processInfo.environment["TEXTFILL_SAMPLE"] { try data.write(to: URL(fileURLWithPath: path)) }
        let back = try DocxFormat.read(data).document
        XCTAssertEqual(back.paragraphs.map(\.text), lines.map(\.0))
        for (i, line) in lines.enumerated() where i > 0 {
            let st = back.paragraphs[i].runs[0].style
            XCTAssertTrue(T.currentFill(st) != .none || st.color != nil, line.0)   // a solid comes back as its colour, as from Word
        }
    }

    func testAFillIsOneUndoStep() throws {
        let c = controller()
        c.setTextEffect(TextEffects.fillName, to: TextEffects.solidFill(rgb: "FF0000"))
        c.undo()
        XCTAssertEqual(TextEffects.currentFill(style(c)), .none)
        XCTAssertNil(style(c).color)
    }
}

/// The Font dialog's Text Effects page: the same effects as the menu, applied with the dialog's other changes by OK, in one undo step.
final class FontDialogTextEffectsTests: XCTestCase {
    private func open(style: CharStyle = CharStyle(), onOK: @escaping (RichDocumentController.CharFormat, [String: String?]) -> Void) -> WidgetTester {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: FontDialog(initial: RichDocumentController.CharFormat(style), style: style, onOK: onOK, onCancel: {}), title: "Test"),
                              size: Size(1440, 932))
        ui.pump()
        return ui
    }

    func testTheTextEffectsPageSetsFillOutlineAndShadowOnOK() throws {
        var got: [String: String?] = [:]
        let ui = open { _, effects in got = effects }
        defer { ui.dispose() }
        XCTAssertTrue(ui.tap(text: "Text Effects")); ui.pump()
        XCTAssertTrue(ui.has(text: "Text fill"))
        XCTAssertTrue(ui.tap(text: "Gradient")); ui.pump()
        XCTAssertTrue(ui.has(text: "Direction"), "a gradient asks for its direction")
        XCTAssertTrue(ui.tap(text: "Solid line")); ui.pump()
        XCTAssertTrue(ui.has(text: "Outline weight"))
        XCTAssertTrue(ui.tap(text: "Bottom Right")); ui.pump()
        XCTAssertEqual(ui.overflowingFlexes(), 0)
        XCTAssertTrue(ui.tap(text: "OK")); ui.pump()
        XCTAssertTrue((got[TextEffects.fillName] ?? nil)?.containsSubstring("<w14:gradFill>") == true, "\(got)")
        XCTAssertTrue((got[TextEffects.outlineName] ?? nil)?.containsSubstring("<w14:textOutline ") == true)
        XCTAssertTrue((got[TextEffects.shadowName] ?? nil)?.containsSubstring("w14:dir=\"2700000\"") == true)
        XCTAssertNil(got[TextEffects.glowName] as Any? as? String, "what the page did not touch is not in the changes")
        XCTAssertFalse(got.keys.contains(TextEffects.glowName))
    }

    func testOKAppliesTheEffectsWithTheFormatInOneUndoStep() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Effect")]))
        c.selectAll()
        var f = RichDocumentController.CharFormat(c.currentCharStyle)
        f.bold = true
        c.setCharFormat(f, also: { s in
            s = TextEffects.setting(s, TextEffects.fillName, to: TextEffects.solidFill(rgb: "C00000"))
            s = TextEffects.setting(s, TextEffects.glowName, to: TextEffects.glow(rgb: "4472C4", points: 8))
        })
        let s = c.document.paragraphs[0].runs[0].style
        XCTAssertTrue(s.bold)
        XCTAssertEqual(TextEffects.currentFill(s), .solid("C00000"))
        XCTAssertNotNil(s.textGlow ?? s.shadow)
        c.undo()
        let u = c.document.paragraphs[0].runs[0].style
        XCTAssertFalse(u.bold)
        XCTAssertEqual(TextEffects.currentFill(u), .none)
        XCTAssertNil(u.shadow); XCTAssertNil(u.textGlow)
    }

    func testThePageShowsWhatTheRunHas() throws {
        var s = CharStyle()
        s = TextEffects.setting(s, TextEffects.glowName, to: TextEffects.glow(rgb: "ED7D31", points: 11))
        s = TextEffects.setting(s, TextEffects.reflectionName, to: TextEffects.reflection(startAlpha: 50000, endPos: 55000, dist: 50800))
        let ui = open(style: s) { _, _ in }
        defer { ui.dispose() }
        XCTAssertTrue(ui.tap(text: "Text Effects")); ui.pump()
        XCTAssertTrue(ui.has(text: "Glow colour"), "a run with a glow shows its colours")
        XCTAssertTrue(ui.has(text: "Reflection offset"))
        XCTAssertEqual(ui.overflowingFlexes(), 0)
    }
}
