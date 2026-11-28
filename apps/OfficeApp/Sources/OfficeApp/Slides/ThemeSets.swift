// Design > Variants > Colors and Fonts: the theme colour sets (`a:clrScheme`) and font sets (`a:fontScheme`) a deck
// can switch to. The lists are plain data, kept apart from the code that applies them, so more sets can be added
// without touching it.

import FlutterSwiftBridge

/// A theme colour set: the twelve slots of `a:clrScheme`, as 0xRRGGBB.
struct ThemeColorSet: Equatable {
    let name: String
    let dark1: UInt32, light1: UInt32, dark2: UInt32, light2: UInt32
    let accents: [UInt32]
    let hyperlink: UInt32, followedHyperlink: UInt32

    /// Office's own sets (Office's current one first, then the older Office defaults).
    static let builtIn: [ThemeColorSet] = [
        ThemeColorSet(name: "Office", dark1: 0x000000, light1: 0xFFFFFF, dark2: 0x0E2841, light2: 0xE8E8E8,
                      accents: [0x156082, 0xE97132, 0x196B24, 0x0F9ED5, 0xA02B93, 0x4EA72E],
                      hyperlink: 0x467886, followedHyperlink: 0x96607D),
        ThemeColorSet(name: "Office 2013 - 2022", dark1: 0x000000, light1: 0xFFFFFF, dark2: 0x44546A, light2: 0xE7E6E6,
                      accents: [0x4472C4, 0xED7D31, 0xA5A5A5, 0xFFC000, 0x5B9BD5, 0x70AD47],
                      hyperlink: 0x0563C1, followedHyperlink: 0x954F72),
        ThemeColorSet(name: "Office 2007 - 2010", dark1: 0x000000, light1: 0xFFFFFF, dark2: 0x1F497D, light2: 0xEEECE1,
                      accents: [0x4F81BD, 0xC0504D, 0x9BBB59, 0x8064A2, 0x4BACC6, 0xF79646],
                      hyperlink: 0x0000FF, followedHyperlink: 0x800080),
    ]

    /// The menu's preview strip: Text 1, Background 1, Text 2, Background 2 and the six accents.
    var swatches: [UInt32] { [dark1, light1, dark2, light2] + accents }
}

/// A theme font set: the Latin faces of `a:majorFont` (headings) and `a:minorFont` (body).
struct ThemeFontSet: Equatable {
    let name: String
    let heading: String
    let body: String

    static let builtIn: [ThemeFontSet] = [
        ThemeFontSet(name: "Office", heading: "Aptos Display", body: "Aptos"),
        ThemeFontSet(name: "Office 2013 - 2022", heading: "Calibri Light", body: "Calibri"),
        ThemeFontSet(name: "Office 2007 - 2010", heading: "Cambria", body: "Calibri"),
    ]
}

extension DeckTheme {
    /// This theme with `set`'s colours: text, background and accents, the second text and background colours, the
    /// link colours, and the text a placeholder greys out (Text 1 at 65% plus 35%, as PowerPoint's layouts write it).
    func with(_ set: ThemeColorSet) -> DeckTheme {
        var t = self
        func c(_ v: UInt32) -> Color { Color(0xFF00_0000 | Int64(v)) }
        t.text = c(set.dark1)
        t.background = c(set.light1)
        t.backgroundStops = []
        t.dark2 = c(set.dark2)
        t.light2 = c(set.light2)
        t.accents = set.accents.map(c)
        t.hlink = c(set.hyperlink)
        t.followedHyperlink = c(set.followedHyperlink)
        t.subtle = c(ColorMath.adjusted(set.dark1, lumMod: 65, lumOff: 35))
        t.colorSetName = set.name
        return t
    }

    /// This theme with `set`'s heading and body faces.
    func with(_ set: ThemeFontSet) -> DeckTheme {
        var t = self
        t.headingFont = set.heading
        t.bodyFont = set.body
        t.fontSetName = set.name
        return t
    }
}
