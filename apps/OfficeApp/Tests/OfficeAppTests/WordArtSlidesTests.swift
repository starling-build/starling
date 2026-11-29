import XCTest
@testable import OfficeApp

/// Insert > WordArt and Transform in Slides: the letters' outline, gradient or hollow fill, glow, shadow and reflection
/// are saved with a new deck and read back the same; Transform's shape is saved on a new shape and on one read from a file.
final class WordArtSlidesTests: XCTestCase {
    private func reopen(_ deck: DeckController) throws -> (DeckController, String) {
        let saved = try Pptx.write(deck)
        let slide = try XCTUnwrap(try Zip.read(saved).first { $0.name == "ppt/slides/slide1.xml" })
        let (state, theme, pkg) = try Pptx.read(saved)
        let again = DeckController()
        again.load(state, theme: theme, package: pkg)
        return (again, String(decoding: slide.data, as: UTF8.self))
    }

    private func wordArt(_ deck: DeckController) throws -> SlideShape {
        try XCTUnwrap(deck.slides[0].shapes.first { $0.text?.document.plainText().hasSuffix("here") == true })
    }

    func testEveryStyleKeepsItsLettersLookThroughASave() throws {
        for style in WordArtStyle.all {
            let deck = DeckController()
            let made = deck.addWordArt(style)
            let (again, xml) = try reopen(deck)
            let back = try wordArt(again)
            XCTAssertEqual(back.text?.document.plainText(), "Your text here", style.name)
            XCTAssertTrue(xml.containsSubstring("<a:prstTxWarp prst=\"textNoShape\">"), style.name)
            let look = RunLook.uniform(back.runLooks)
            XCTAssertEqual(look?.outline, RunLook.uniform(made.runLooks)?.outline, style.name)
            XCTAssertEqual(look?.outline != nil, style.outline != nil, style.name)
            XCTAssertEqual(look?.noFill ?? false, style.fill == .none, style.name)
            if case .gradient(let stops) = style.fill {
                XCTAssertEqual(look?.fill?.stops.count, stops.count, style.name)
            } else {
                XCTAssertNil(look?.fill, style.name)
            }
            let run = back.text?.document.paragraphs.first?.runs.first?.style
            XCTAssertEqual(run?.shadow?.glow ?? false, style.glow != nil, style.name)
            XCTAssertEqual(run?.shadow != nil, style.glow != nil || style.shadow, style.name)
            XCTAssertEqual(back.reflection?.onText ?? false, style.reflection, style.name)
            // Unbent letters are drawn from their characters: the outline and hollow fill are there, new and read back.
            for r in [run, made.text?.document.paragraphs.first?.runs.first?.style] {
                XCTAssertEqual(r?.outline != nil, style.outline != nil, style.name)
                XCTAssertEqual(r?.noFill ?? false, style.fill == .none, style.name)
            }
            // A glow is a glow in the file, not a shadow.
            XCTAssertEqual(xml.containsSubstring("<a:glow "), style.glow != nil, style.name)
            XCTAssertEqual(xml.containsSubstring("<a:outerShdw "), style.glow == nil && style.shadow, style.name)
        }
    }

    func testTypedTextKeepsTheLettersLook() throws {
        let deck = DeckController()
        let gold = try XCTUnwrap(WordArtStyle.all.first { $0.name == "Gradient Fill: Blue; Outline: White" })
        let shape = deck.addWordArt(gold)
        shape.text?.replaceText(in: 0, 0 ..< 14, with: "Longer words typed here")
        let (again, _) = try reopen(deck)
        let back = try wordArt(again)
        XCTAssertEqual(back.text?.document.plainText(), "Longer words typed here")
        let look = try XCTUnwrap(RunLook.uniform(back.runLooks))
        XCTAssertNotNil(look.outline)
        XCTAssertEqual(look.fill?.stops.count, 3)
    }

    func testTransformIsSavedOnANewShapeAndOnOneReadFromAFile() throws {
        let deck = DeckController()
        deck.addWordArt(WordArtStyle.all[0])
        XCTAssertTrue(deck.setWarp("textArchUp"))
        XCTAssertFalse(deck.setWarp("textArchUp"))
        let (again, xml) = try reopen(deck)
        XCTAssertTrue(xml.containsSubstring("<a:prstTxWarp prst=\"textArchUp\">"))
        again.selection = [try wordArt(again)]
        XCTAssertEqual(again.selectedWarp, "textArchUp")
        XCTAssertTrue(again.setWarp("textWave1"))
        let (third, xml2) = try reopen(again)
        XCTAssertEqual(try wordArt(third).warp?.preset, "textWave1")
        XCTAssertFalse(xml2.containsSubstring("textArchUp"))
    }
}
