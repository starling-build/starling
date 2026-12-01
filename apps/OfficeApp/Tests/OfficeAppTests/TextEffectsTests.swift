// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-CH-3: text effects (glow, shadow, reflection, outline, fill) on ordinary Writer text: what a Word file carries survives
/// a save, and the Home > Font > Text Effects menu writes what Word writes.
final class TextEffectsTests: XCTestCase {
    private static let w14 = "xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\""

    /// A document whose one run has `rPr` as its run properties, read from a docx the way a Word file is.
    private func read(_ rPr: String, text: String = "Effect") throws -> RichDocument {
        var entries = try Zip.read(try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "x")]), pageSetup: .letter))
        let di = try XCTUnwrap(entries.firstIndex { $0.name == "word/document.xml" })
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        if !xml.containsSubstring("xmlns:w14=") {
            let at = try XCTUnwrap(xml.rangeOfSubstring("<w:document "))
            xml.replaceSubrange(at, with: "<w:document \(Self.w14) ")
        }
        let a = try XCTUnwrap(xml.rangeOfSubstring("<w:body>")), b = try XCTUnwrap(xml.rangeOfSubstring("<w:sectPr"))
        xml.replaceSubrange(a.upperBound ..< b.lowerBound, with: "<w:p><w:r><w:rPr>\(rPr)</w:rPr><w:t>\(text)</w:t></w:r></w:p>")
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        return try DocxFormat.read(try Zip.write(entries)).document
    }

    private func saved(_ doc: RichDocument) throws -> String {
        let data = try DocxFormat.write(doc, pageSetup: .letter)
        return String(decoding: try XCTUnwrap(Zip.read(data).first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    static let glow = "<w14:glow w14:rad=\"101600\"><w14:schemeClr w14:val=\"accent1\"><w14:alpha w14:val=\"40000\"/><w14:satMod w14:val=\"175000\"/></w14:schemeClr></w14:glow>"
    static let shadow = "<w14:shadow w14:blurRad=\"50800\" w14:dist=\"38100\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:shadow>"
    static let reflection = "<w14:reflection w14:blurRad=\"6350\" w14:stA=\"52000\" w14:stPos=\"0\" w14:endA=\"300\" w14:endPos=\"35000\" w14:dist=\"0\" w14:dir=\"5400000\" w14:fadeDir=\"5400000\" w14:sx=\"100000\" w14:sy=\"-100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"bl\"/>"
    static let outline = "<w14:textOutline w14:w=\"9525\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\"><w14:solidFill><w14:srgbClr w14:val=\"FF0000\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline>"
    static let fill = "<w14:textFill><w14:gradFill><w14:gsLst><w14:gs w14:pos=\"0\"><w14:srgbClr w14:val=\"FF0000\"/></w14:gs><w14:gs w14:pos=\"100000\"><w14:srgbClr w14:val=\"0000FF\"/></w14:gs></w14:gsLst><w14:lin w14:ang=\"5400000\" w14:scaled=\"0\"/></w14:gradFill></w14:textFill>"

    /// A Word file's effects (glow, shadow, reflection, outline, gradient fill) come back out of a save as they went in.
    func testEffectsOfAWordFileSurviveASave() throws {
        let rPr = "<w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\"/>" + Self.glow + Self.shadow + Self.reflection + Self.outline + Self.fill
        let doc = try read(rPr)
        let out = try saved(doc)
        // (The writer sorts a kept element's attributes, so each is looked for on its own, not in Word's order.)
        for element in ["<w14:glow ", "w14:rad=\"101600\"", "w14:satMod", "<w14:shadow ", "w14:blurRad=\"50800\"", "w14:dist=\"38100\"", "w14:dir=\"2700000\"", "w14:algn=\"tl\"",
                        "<w14:reflection ", "w14:blurRad=\"6350\"", "w14:stA=\"52000\"", "w14:endPos=\"35000\"", "w14:fadeDir=\"5400000\"",
                        "<w14:textOutline ", "w14:w=\"9525\"", "<w14:prstDash w14:val=\"solid\"/>", "<w14:round/>",
                        "<w14:textFill><w14:gradFill>", "<w14:lin ", "w14:ang=\"5400000\""] {
            XCTAssertTrue(out.containsSubstring(element), "\(element) lost on save: \(out)")
        }
        // And a second save of what was saved changes nothing.
        let again = try saved(try DocxFormat.read(try DocxFormat.write(doc, pageSetup: .letter)).document)
        XCTAssertEqual(again, out)
    }

    /// The legacy run effects of Word's Font dialog: outline, shadow, emboss, engrave.
    func testLegacyEffectsOfAWordFileSurviveASave() throws {
        let doc = try read("<w:outline/><w:shadow/><w:emboss/>")
        let out = try saved(doc)
        for element in ["<w:outline/>", "<w:shadow/>", "<w:emboss/>"] { XCTAssertTrue(out.containsSubstring(element), "\(element) lost: \(out)") }
    }

    /// Typing and formatting over an effect keeps it; a run edited beside it does not drop it.
    func testEffectSurvivesEditingTheText() throws {
        let doc = try read(Self.glow + Self.shadow)
        let c = RichDocumentController(document: doc)
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 3))
        c.applyCharStyle { $0.bold = true }
        let out = try saved(c.document)
        XCTAssertTrue(out.containsSubstring("<w14:glow "), out)
        XCTAssertTrue(out.containsSubstring("<w14:shadow "), out)
    }

    // MARK: Home > Font > Text Effects

    private func controller(_ text: String = "Effect") -> RichDocumentController {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: text)]))
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: text.utf16.count))
        return c
    }

    /// The menu's effects reach the drawn model at once and the saved file as Word's elements, in Word's order.
    func testMenuEffectsAreDrawnAndSavedInWordsOrder() throws {
        let c = controller()
        // Set out of order on purpose: the file must still have glow, shadow, reflection, outline.
        c.setTextEffect(TextEffects.outlineName, to: TextEffects.outline(rgb: "FF0000", points: 1))
        c.setTextEffect(TextEffects.reflectionName, to: TextEffects.reflection(startAlpha: 52000, endPos: 35000, dist: 0))
        c.setTextEffect(TextEffects.shadowName, to: TextEffects.shadow(dir: 2700000, dist: 38100))
        c.setTextEffect(TextEffects.glowName, to: TextEffects.glow(rgb: "ED7D31", points: 8))
        let style = c.document.paragraphs[0].runs[0].style
        XCTAssertNotNil(style.shadow, "the shadow reaches the drawn model")
        XCTAssertNotNil(style.reflection)
        XCTAssertEqual(style.textLine?.width ?? 0, 1, accuracy: 0.001)
        let out = try saved(c.document)
        let at = ["<w14:glow ", "<w14:shadow ", "<w14:reflection ", "<w14:textOutline "].map { out.rangeOfSubstring($0)?.lowerBound }
        XCTAssertFalse(at.contains { $0 == nil }, out)
        XCTAssertEqual(at.compactMap { $0 }, at.compactMap { $0 }.sorted(), "w14 effects out of schema order: \(out)")
        // Read again, the same effects are there.
        let back = try DocxFormat.read(try DocxFormat.write(c.document, pageSetup: .letter)).document.paragraphs[0].runs[0].style
        XCTAssertNotNil(back.reflection)
        XCTAssertEqual(back.textLine?.width ?? 0, 1, accuracy: 0.001)
    }

    /// Choosing another preset replaces the effect, never doubles it; "No …" takes it off; Clear All takes all of them.
    func testReplacingAndClearingEffects() throws {
        let c = controller()
        c.setTextEffect(TextEffects.shadowName, to: TextEffects.shadow(dir: 2700000, dist: 38100))
        c.setTextEffect(TextEffects.shadowName, to: TextEffects.shadow(dir: 16200000, dist: 38100))
        var out = try saved(c.document)
        XCTAssertEqual(out.components(separatedBy: "<w14:shadow ").count - 1, 1, out)
        XCTAssertEqual(TextEffects.attribute(c.document.paragraphs[0].runs[0].style, TextEffects.shadowName, "w14:dir"), "16200000")
        c.setTextEffect(TextEffects.shadowName, to: nil)
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.shadow)
        c.setTextEffect(TextEffects.glowName, to: TextEffects.glow(rgb: "4472C4", points: 5))
        c.setTextEffect(TextEffects.outlineName, to: TextEffects.outline(rgb: "000000", points: 0.75))
        c.clearTextEffects()
        out = try saved(c.document)
        XCTAssertFalse(out.containsSubstring("w14:"), out)
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.textLine)
    }

    /// An effect is one undo step, and applies only to the selected letters.
    func testEffectIsOneUndoStepOnTheSelection() throws {
        let c = controller("Hello world")
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 5))
        c.setTextEffect(TextEffects.glowName, to: TextEffects.glow(rgb: "FFC000", points: 11))
        XCTAssertEqual(c.document.paragraphs[0].runs.count, 2)
        XCTAssertNotNil(c.document.paragraphs[0].runs[0].style.shadow)
        XCTAssertNil(c.document.paragraphs[0].runs[1].style.shadow)
        c.undo()
        XCTAssertNil(c.document.paragraphs[0].runs[0].style.shadow)
        XCTAssertFalse(try saved(c.document).containsSubstring("w14:glow"))
    }

    /// The menu knows a run's outline and glow from the file's own elements, so the current preset can be ticked.
    func testCurrentOutlineAndGlowAreReadFromTheRun() throws {
        let doc = try read(Self.glow.replacingAll("accent1", with: "accent1") + Self.outline)
        let style = doc.paragraphs[0].runs[0].style
        XCTAssertEqual(TextEffects.currentOutline(style)?.rgb, "FF0000")
        XCTAssertEqual(TextEffects.currentOutline(style)?.points ?? 0, 0.75, accuracy: 0.001)
        let set = TextEffects.setting(CharStyle(), TextEffects.glowName, to: TextEffects.glow(rgb: "70AD47", points: 18))
        XCTAssertEqual(TextEffects.currentGlow(set)?.rgb, "70AD47")
        XCTAssertEqual(TextEffects.currentGlow(set)?.points, 18)
    }

    /// A sample using every preset the menu has, one paragraph each, as a docx Word can open and print to compare.
    /// With TEXTEFFECTS_SAMPLE set it is also written there.
    func testSampleDocumentUsesEveryPreset() throws {
        var lines: [(String, [(String, String?)])] = [("Text effects sample", [])]
        for p in TextEffects.shadowPlacements { lines.append(("Shadow: \(p.name)", [(TextEffects.shadowName, TextEffects.shadow(dir: p.dir, dist: p.dist))])) }
        for o in TextEffects.reflectionOffsets { for z in TextEffects.reflectionSizes {
            lines.append(("Reflection: \(z.name), \(o.name)", [(TextEffects.reflectionName, TextEffects.reflection(startAlpha: z.startAlpha, endPos: z.endPos, dist: o.dist))]))
        } }
        for g in TextEffects.glowColors { lines.append(("Glow: \(g.name), 11 pt", [(TextEffects.glowName, TextEffects.glow(rgb: g.rgb, points: 11))])) }
        for w in TextEffects.outlineWeights { lines.append(("Outline: red \(w) pt", [(TextEffects.outlineName, TextEffects.outline(rgb: "FF0000", points: w))])) }
        lines.append(("Outline and shadow and glow", [(TextEffects.outlineName, TextEffects.outline(rgb: "0070C0", points: 1)),
                                                      (TextEffects.shadowName, TextEffects.shadow(dir: 2700000, dist: 38100)),
                                                      (TextEffects.glowName, TextEffects.glow(rgb: "FFC000", points: 8))]))
        lines.append(("Fill: solid dark red", [(TextEffects.fillName, TextEffects.solidFill(rgb: "C00000"))]))
        for d in TextEffects.gradientDirections { lines.append(("Fill: blue gradient, \(d.name)", [(TextEffects.fillName, TextEffects.gradientFill(rgb: "4472C4", angle: d.angle))])) }
        lines.append(("Fill: gold gradient with a dark outline", [(TextEffects.fillName, TextEffects.gradientFill(rgb: "FFC000", angle: 5400000)),
                                                                  (TextEffects.outlineName, TextEffects.outline(rgb: "7F6000", points: 0.75))]))
        lines.append(("Fill: none, outline only", [(TextEffects.fillName, TextEffects.noFill), (TextEffects.outlineName, TextEffects.outline(rgb: "0070C0", points: 1))]))
        let c = RichDocumentController(document: RichDocument(paragraphs: lines.map { RichParagraph(text: $0.0) }))
        for (i, line) in lines.enumerated() {
            c.selection = RichSelection(anchor: RichPosition(paragraph: i, offset: 0), focus: RichPosition(paragraph: i, offset: line.0.utf16.count))
            c.setFontSize(i == 0 ? 20 : 24)
            for (name, xml) in line.1 { c.setTextEffect(name, to: xml) }
        }
        let data = try DocxFormat.write(c.document, pageSetup: .letter)
        if let path = ProcessInfo.processInfo.environment["TEXTEFFECTS_SAMPLE"] { try data.write(to: URL(fileURLWithPath: path)) }
        let back = try DocxFormat.read(data).document
        for (i, line) in lines.enumerated() where !line.1.isEmpty {
            XCTAssertTrue(back.paragraphs[i].runs.contains { $0.style.shadow != nil || $0.style.reflection != nil || $0.style.textLine != nil || $0.style.textGradient != nil || $0.style.color != nil }, line.0)
        }
    }
}
