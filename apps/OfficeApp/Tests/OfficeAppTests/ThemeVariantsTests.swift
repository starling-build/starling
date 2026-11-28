import XCTest
@testable import OfficeApp
import FlutterSwiftBridge

/// S-TH-1: Design > Variants > Colors and Fonts.
final class ThemeVariantsTests: XCTestCase {
    private func themePart(_ p: PptxPackage) -> String {
        let key = p.parts.keys.sorted().first { $0.hasPrefix("ppt/theme/theme") }!
        return String(decoding: p.parts[key]!, as: UTF8.self)
    }

    /// A new deck takes all twelve slots and both names of a colour set, and a font set's faces, and reads them back.
    func testNewDeckWritesColorAndFontSets() throws {
        _ = OfficeFonts.register()
        let deck = SlidesSample.make()
        let colors = ThemeColorSet.builtIn.first { $0.name == "Office 2007 - 2010" }!
        let fonts = ThemeFontSet.builtIn.first { $0.name == "Office 2007 - 2010" }!
        deck.applyColorSet(colors)
        deck.applyFontSet(fonts)
        XCTAssertEqual(deck.theme.accents[0], Color(0xFF4F81BD))
        XCTAssertEqual(deck.theme.colorSetName, colors.name, "the font set keeps the colour set")
        XCTAssertEqual(deck.theme.slots[2], 0xEEECE1, "Background 2 is the set's lt2")
        XCTAssertEqual(deck.theme.slots[3], 0x1F497D, "Text 2 is the set's dk2")
        let (_, theme, package) = try Pptx.read(Pptx.write(deck))
        let xml = themePart(package)
        XCTAssertTrue(xml.contains("<a:clrScheme name=\"Office 2007 - 2010\">"))
        XCTAssertTrue(xml.contains("<a:fontScheme name=\"Office 2007 - 2010\">"))
        for hex in ["1F497D", "EEECE1", "4F81BD", "F79646", "0000FF", "800080"] { XCTAssertTrue(xml.contains("val=\"\(hex)\""), hex) }
        XCTAssertEqual(theme.headingFont, "Cambria")
        XCTAssertEqual(theme.bodyFont, "Calibri")
        XCTAssertEqual(theme.dark2, Color(0xFF1F497D))
        XCTAssertEqual(theme.followedHyperlink, Color(0xFF800080))
        XCTAssertEqual(theme.colorSetName, colors.name)
        XCTAssertEqual(theme.fontSetName, fonts.name)
        deck.undo()
        XCTAssertEqual(deck.theme.fontSetName, nil)
        XCTAssertEqual(deck.theme.colorSetName, colors.name)
    }

    /// An opened deck keeps its masters; its own theme part gets the set's slots and names.
    func testOpenedDeckRecoloursItsThemePart() throws {
        _ = OfficeFonts.register()
        let (state, theme, package) = try Pptx.read(Pptx.write(SlidesSample.make()))
        let opened = DeckController()
        opened.load(state, theme: theme, package: package)
        let colors = ThemeColorSet.builtIn.first { $0.name == "Office 2013 - 2022" }!
        opened.applyColorSet(colors)
        opened.applyFontSet(ThemeFontSet.builtIn.first { $0.name == "Office 2013 - 2022" }!)
        XCTAssertFalse(opened.ownTemplates)
        let (_, back, written) = try Pptx.read(Pptx.write(opened))
        let xml = themePart(written)
        XCTAssertTrue(xml.contains("<a:clrScheme name=\"Office 2013 - 2022\">"))
        XCTAssertTrue(xml.contains("<a:fontScheme name=\"Office 2013 - 2022\">"))
        XCTAssertTrue(xml.contains("<a:dk2><a:srgbClr val=\"44546A\"/></a:dk2>"))
        XCTAssertTrue(xml.contains("<a:hlink><a:srgbClr val=\"0563C1\"/></a:hlink>"))
        XCTAssertEqual(back.accents, colors.accents.map { Color(0xFF00_0000 | Int64($0)) })
        XCTAssertEqual(back.headingFont, "Calibri Light")
        // The notes master's theme takes the set too.
        for key in written.parts.keys where key.hasPrefix("ppt/theme/theme") {
            XCTAssertTrue(String(decoding: written.parts[key]!, as: UTF8.self).contains("<a:clrScheme name=\"Office 2013 - 2022\">"), key)
        }
        XCTAssertGreaterThan(written.parts.keys.filter { $0.hasPrefix("ppt/theme/theme") }.count, 1)
    }

    /// A shape's text in the body face (its style's fontRef) follows a font set, not only placeholders and text boxes.
    func testShapeTextFollowsTheFontSet() throws {
        _ = OfficeFonts.register()
        let deck = SlidesSample.make()
        let shape = deck.slides.flatMap(\.shapes).first { $0.preset == .roundRect && $0.text != nil }!
        XCTAssertEqual(shape.textTheme?.fontFamily, deck.theme.bodyFont)
        deck.applyFontSet(ThemeFontSet.builtIn.first { $0.name == "Office" }!)
        XCTAssertEqual(shape.textTheme?.fontFamily, "Aptos")
        let slide = deck.slides.firstIndex { $0.shapes.contains { $0 === shape } }!
        let xml = String(decoding: PptxPackage(try Zip.read(try Pptx.write(deck))).parts["ppt/slides/slide\(slide + 1).xml"]!, as: UTF8.self)
        XCTAssertFalse(xml.contains("typeface=\"Calibri\""), "no run keeps the old face")
    }

    /// The PowerPoint lab's decks, written when STARLING_THEMES_OUT names a folder.
    func testWriteLabDecks() throws {
        guard let out = ProcessInfo.processInfo.environment["STARLING_THEMES_OUT"] else { return }
        _ = OfficeFonts.register()
        let set = { (n: String) in ThemeColorSet.builtIn.first { $0.name == n }! }
        let font = { (n: String) in ThemeFontSet.builtIn.first { $0.name == n }! }
        let a = SlidesSample.make()
        a.applyColorSet(set("Office 2007 - 2010")); a.applyFontSet(font("Office 2007 - 2010"))
        try Pptx.write(a).write(to: URL(fileURLWithPath: out + "/new-2007.pptx"))
        let b = SlidesSample.make()
        b.applyColorSet(set("Office 2013 - 2022"))
        try Pptx.write(b).write(to: URL(fileURLWithPath: out + "/new-2013-colors.pptx"))
        let (state, theme, package) = try Pptx.read(Pptx.write(SlidesSample.make()))
        let c = DeckController(); c.load(state, theme: theme, package: package)
        c.applyColorSet(set("Office")); c.applyFontSet(font("Office"))
        try Pptx.write(c).write(to: URL(fileURLWithPath: out + "/opened-office.pptx"))
    }
}
