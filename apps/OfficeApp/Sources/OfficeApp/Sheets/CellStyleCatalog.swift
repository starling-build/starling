// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Cell styles: the built-in named styles a workbook can carry (`cellStyles` / `cellStyleXfs`). A cell wears one by name
// (`CellStyle.namedStyle`); the file records it as the cell format's `xfId` and a `cellStyle` element whose `builtinId`
// is the number Excel gives that style, so Excel shows it as applied in its own gallery. The look of each is the one
// Excel's default theme gives it, in RGB (the model holds no theme colours).
import Foundation

enum CellStyleCatalog {
    struct Entry {
        let name: String
        /// The `builtinId` of the style's `cellStyle` element.
        let id: Int
        let group: Group
        /// What the style gives a cell: its font, fill, borders and number format.
        let style: CellStyle

        /// Whether `s` has this style's look (font, fill, borders and number format), whatever else it carries.
        func matches(_ s: CellStyle) -> Bool {
            let a = style
            let font = s.bold == a.bold && s.italic == a.italic && s.underline == a.underline && s.strike == a.strike && s.script == a.script
            let face = s.fontName == a.fontName && s.fontSize == a.fontSize && s.color == a.color
            let ground = s.fill == a.fill && s.pattern == a.pattern
            let lines = s.borders == a.borders && s.numberFormat == a.numberFormat
            return font && face && ground && lines
        }
    }

    enum Group: Int, CaseIterable {
        case goodBadNeutral, dataAndModel, titles, themed, number, custom

        var title: String {
            switch self {
            case .goodBadNeutral: return "Good, Bad and Neutral"
            case .dataAndModel: return "Data and Model"
            case .titles: return "Titles and Headings"
            case .themed: return "Themed Cell Styles"
            case .number: return "Number Format"
            case .custom: return "Custom"
            }
        }
    }

    // MARK: Building the catalog

    private static func make(_ configure: (inout CellStyle) -> Void) -> CellStyle { var s = CellStyle(); configure(&s); return s }

    private static func box(_ kind: String, _ color: UInt32, sides: [String] = ["top", "left", "bottom", "right"]) -> CellStyle.Borders {
        var b = CellStyle.Borders()
        for side in sides {
            switch side {
            case "top": b.top = true
            case "left": b.left = true
            case "bottom": b.bottom = true
            default: b.right = true
            }
            if kind != "thin" { b.kinds[side] = kind }
            b.colors[side] = color
        }
        return b
    }

    /// `base` toward white by `tint` (Excel's lighter 80%, 60%, 40% of an accent).
    private static func lighter(_ base: UInt32, _ tint: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let v = Double((base >> shift) & 0xFF)
            return UInt32((v + (255 - v) * tint).rounded())
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    /// Excel's default theme: accents 1 to 6.
    private static let accents: [UInt32] = [0x4472C4, 0xED7D31, 0xA5A5A5, 0xFFC000, 0x5B9BD5, 0x70AD47]
    private static let heading: UInt32 = 0x44546A

    static let all: [Entry] = {
        var out: [Entry] = []
        func add(_ name: String, _ id: Int, _ group: Group, _ configure: (inout CellStyle) -> Void) {
            out.append(Entry(name: name, id: id, group: group, style: make(configure)))
        }
        add("Good", 26, .goodBadNeutral) { $0.color = 0x006100; $0.fill = 0xC6EFCE }
        add("Bad", 27, .goodBadNeutral) { $0.color = 0x9C0006; $0.fill = 0xFFC7CE }
        add("Neutral", 28, .goodBadNeutral) { $0.color = 0x9C5700; $0.fill = 0xFFEB9C }
        add("Normal", 0, .goodBadNeutral) { _ in }

        add("Calculation", 22, .dataAndModel) { $0.bold = true; $0.color = 0xFA7D00; $0.fill = 0xF2F2F2; $0.borders = box("thin", 0x7F7F7F) }
        add("Check Cell", 23, .dataAndModel) { $0.bold = true; $0.color = 0xFFFFFF; $0.fill = 0xA5A5A5; $0.borders = box("double", 0x3F3F3F) }
        add("Explanatory Text", 53, .dataAndModel) { $0.italic = true; $0.color = 0x7F7F7F }
        add("Input", 20, .dataAndModel) { $0.color = 0x3F3F76; $0.fill = 0xFFCC99; $0.borders = box("thin", 0x7F7F7F) }
        add("Linked Cell", 24, .dataAndModel) { $0.color = 0xFA7D00; $0.borders = box("double", 0xFF8001, sides: ["bottom"]) }
        add("Note", 10, .dataAndModel) { $0.fill = 0xFFFFCC; $0.borders = box("thin", 0xB2B2B2) }
        add("Output", 21, .dataAndModel) { $0.bold = true; $0.color = 0x3F3F3F; $0.fill = 0xF2F2F2; $0.borders = box("thin", 0x3F3F3F) }
        add("Warning Text", 11, .dataAndModel) { $0.color = 0xFF0000 }

        add("Heading 1", 16, .titles) { $0.bold = true; $0.fontSize = 15; $0.color = heading; $0.borders = box("thick", accents[0], sides: ["bottom"]) }
        add("Heading 2", 17, .titles) { $0.bold = true; $0.fontSize = 13; $0.color = heading; $0.borders = box("thick", lighter(accents[0], 0.6), sides: ["bottom"]) }
        add("Heading 3", 18, .titles) { $0.bold = true; $0.color = heading; $0.borders = box("medium", lighter(accents[0], 0.6), sides: ["bottom"]) }
        add("Heading 4", 19, .titles) { $0.bold = true; $0.color = heading }
        add("Title", 15, .titles) { $0.fontName = "Calibri Light"; $0.fontSize = 18; $0.color = heading }
        add("Total", 25, .titles) {
            $0.bold = true
            var b = box("thin", accents[0], sides: ["top"])
            let low = box("double", accents[0], sides: ["bottom"])
            b.bottom = true; b.kinds["bottom"] = "double"; b.colors["bottom"] = low.colors["bottom"]
            $0.borders = b
        }

        // 20%, 40% and 60% lighter fills, then the solid accent: ids 30-32 / 29 for accent 1, four apart.
        for (i, accent) in accents.enumerated() {
            let n = i + 1, first = 29 + 4 * i
            add("20% - Accent\(n)", first + 1, .themed) { $0.fill = lighter(accent, 0.8) }
            add("40% - Accent\(n)", first + 2, .themed) { $0.fill = lighter(accent, 0.6) }
            add("60% - Accent\(n)", first + 3, .themed) { $0.fill = lighter(accent, 0.4); $0.color = 0xFFFFFF }
        }
        for (i, accent) in accents.enumerated() {
            add("Accent\(i + 1)", 29 + 4 * i, .themed) { $0.fill = accent; $0.color = 0xFFFFFF }
        }

        add("Comma", 3, .number) { $0.numberFormat = Xlsx.builtinFormats[43] ?? "General" }
        add("Comma [0]", 6, .number) { $0.numberFormat = Xlsx.builtinFormats[41] ?? "General" }
        add("Currency", 4, .number) { $0.numberFormat = Xlsx.builtinFormats[44] ?? "General" }
        add("Currency [0]", 7, .number) { $0.numberFormat = Xlsx.builtinFormats[42] ?? "General" }
        add("Percent", 5, .number) { $0.numberFormat = "0%" }
        return out
    }()

    static func entry(named name: String) -> Entry? { all.first { $0.name == name } }
    static func entry(id: Int) -> Entry? { all.first { $0.id == id } }
    static func entries(in group: Group) -> [Entry] { all.filter { $0.group == group } }
}

// MARK: Styles of the workbook's own

/// What a cell style can carry: the six boxes of Excel's "Style includes".
enum StyleAspect: String, CaseIterable, Sendable {
    case number, alignment, font, border, fill, protection

    var title: String {
        switch self {
        case .number: return "Number"
        case .alignment: return "Alignment"
        case .font: return "Font"
        case .border: return "Border"
        case .fill: return "Fill"
        case .protection: return "Protection"
        }
    }

    /// What the built-in styles carry: font, border, fill and number format (alignment and protection are the cell's).
    static let builtin: Set<StyleAspect> = [.number, .font, .border, .fill]
}

/// A cell style the user made (or the file carried without a `builtinId`): a name, a look and which parts of the look
/// it takes over. Cells that wear it keep a copy of the look (as Excel's cell formats do); changing the style
/// re-applies it to every cell that wears it.
struct CellStyleDef: Equatable, Sendable {
    var name: String
    /// The look. Only the parts in `includes` matter.
    var look: CellStyle
    var includes: Set<StyleAspect>
    /// Changed here since the file was read: its `cellStyleXfs` entry is written afresh.
    var edited = false

    /// A style named `name` that takes `includes` from the formatting of `cell`.
    init(name: String, from cell: CellStyle, includes: Set<StyleAspect>) {
        self.name = name
        var l = cell
        l.namedStyle = nil; l.linkStyle = false; l.baseXf = nil; l.pivotButton = false
        self.look = l
        self.includes = includes
    }

    /// Gives `s` what the style includes; the rest of `s` stays. The cell is marked as wearing the style.
    func apply(to s: inout CellStyle) {
        let l = look
        if includes.contains(.number) { s.numberFormat = l.numberFormat }
        if includes.contains(.font) {
            s.bold = l.bold; s.italic = l.italic
            s.underline = l.underline; s.doubleUnderline = l.doubleUnderline; s.accounting = l.accounting
            s.strike = l.strike; s.script = l.script
            s.fontName = l.fontName; s.fontSize = l.fontSize; s.color = l.color
        }
        if includes.contains(.border) { s.borders = l.borders }
        if includes.contains(.fill) { s.fill = l.fill; s.pattern = l.pattern }
        if includes.contains(.alignment) {
            s.hAlign = l.hAlign; s.centerAcross = l.centerAcross; s.vAlign = l.vAlign
            s.wrap = l.wrap; s.shrink = l.shrink; s.justify = l.justify
            s.readingOrder = l.readingOrder; s.indent = l.indent; s.rotation = l.rotation
        }
        if includes.contains(.protection) { s.locked = l.locked; s.formulaHidden = l.formulaHidden }
        s.namedStyle = name
    }

    /// Whether `s` has the style's look in every part the style includes.
    func matches(_ s: CellStyle) -> Bool {
        var probe = s
        apply(to: &probe)
        probe.namedStyle = s.namedStyle
        return probe == s
    }

    /// The style as a catalog entry, for drawing its swatch in the gallery (id -1: no `builtinId`).
    var entry: CellStyleCatalog.Entry {
        var shown = CellStyle()
        apply(to: &shown)
        shown.namedStyle = nil
        return CellStyleCatalog.Entry(name: name, id: -1, group: .custom, style: shown)
    }
}
