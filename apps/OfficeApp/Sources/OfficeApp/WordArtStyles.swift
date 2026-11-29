/// WordArt's looks, one model for Word and Slides: each style is the letters' colour, fill, outline, glow, shadow and
/// reflection, written as Word's `w14:` run properties or as DrawingML's `a:rPr` children; and the shapes the text can take.
struct WordArtStyle {
    enum Fill: Equatable {
        /// One colour (the style's `color`).
        case solid
        /// Stops (position in thousandths of a percent, RGB) down the letters.
        case gradient([Stop])
        /// Hollow letters: only the outline is drawn.
        case none
    }
    struct Stop: Equatable { var position: Int; var rgb: String }
    struct Line: Equatable { var rgb: String; var emu: Int }
    struct Glow: Equatable { var rgb: String; var emu: Int }

    var name: String
    /// The letters' colour (RRGGBB): the font colour, and the fill where `fill` is solid.
    var color: String
    var fill: Fill = .solid
    var outline: Line? = nil
    var glow: Glow? = nil
    var shadow = false
    var reflection = false
    /// The letters' size in points.
    var points = 36

    /// Insert > WordArt: the gallery, in order.
    static let all: [WordArtStyle] = [
        WordArtStyle(name: "Fill: Black; Shadow", color: "000000", shadow: true),
        WordArtStyle(name: "Fill: Blue; Shadow", color: "4472C4", shadow: true),
        WordArtStyle(name: "Fill: Orange; Shadow", color: "ED7D31", shadow: true),
        WordArtStyle(name: "Fill: White; Outline: Blue", color: "FFFFFF", outline: Line(rgb: "4472C4", emu: 9525)),
        WordArtStyle(name: "Outline: Black; No fill", color: "000000", fill: .none, outline: Line(rgb: "000000", emu: 9525)),
        WordArtStyle(name: "Gradient Fill: Blue; Outline: White", color: "4472C4",
                     fill: .gradient([Stop(position: 0, rgb: "8FAADC"), Stop(position: 50000, rgb: "4472C4"), Stop(position: 100000, rgb: "203864")]),
                     outline: Line(rgb: "FFFFFF", emu: 6350)),
        WordArtStyle(name: "Gradient Fill: Gold; Shadow", color: "FFC000",
                     fill: .gradient([Stop(position: 0, rgb: "FFE699"), Stop(position: 50000, rgb: "FFC000"), Stop(position: 100000, rgb: "BF9000")]),
                     shadow: true),
        WordArtStyle(name: "Fill: Orange; Glow: Orange", color: "ED7D31", glow: Glow(rgb: "ED7D31", emu: 101600)),
        WordArtStyle(name: "Fill: White; Outline: Black; Glow: Gold", color: "FFFFFF", outline: Line(rgb: "000000", emu: 9525),
                     glow: Glow(rgb: "FFC000", emu: 127000)),
        WordArtStyle(name: "Fill: Blue; Reflection", color: "4472C4", reflection: true),
        WordArtStyle(name: "Fill: Gray; Shadow; Reflection", color: "7F7F7F", shadow: true, reflection: true),
    ]

    /// Text Effects > Transform: the shapes WordArt's text can take (`a:prstTxWarp`), "No Transform" first.
    static let transforms: [(name: String, preset: String)] = [
        ("No Transform", "textNoShape"), ("Arch", "textArchUp"), ("Arch: Down", "textArchDown"), ("Circle", "textCircle"),
        ("Square", "textPlain"), ("Triangle: Up", "textTriangle"), ("Triangle: Down", "textTriangleInverted"),
        ("Chevron: Up", "textChevron"), ("Chevron: Down", "textChevronInverted"), ("Inflate", "textInflate"),
        ("Deflate", "textDeflate"), ("Wave: Up", "textWave1"), ("Wave: Down", "textWave2"), ("Slant Up", "textSlantUp"),
        ("Slant Down", "textSlantDown"), ("Can Up", "textCanUp"), ("Can Down", "textCanDown"),
    ]

    // The effects' shared numbers. Shadow: down-right, soft, black. Glow: `emu` round the letters. Reflection: a copy
    // mirrored below the letters, fading over `reflectionEnd` of their height. Shadow and glow show 40% of their colour; the reflection starts 55% opaque.
    static let shadowBlur = 38100, shadowDistance = 19050, shadowDirection = 2700000
    /// How much of the effect colour shows, in thousandths of a percent.
    static let effectOpacity = 40000
    static let reflectionBlur = 6350, reflectionStartAlpha = 55000, reflectionEndAlpha = 300, reflectionEnd = 45500

    // MARK: Word (w14)

    /// The run properties of the letters in Word: colour, size, then the w14 effects in the order Word's schema keeps
    /// (glow, shadow, reflection, outline, fill). w14 alphas are transparencies.
    var wordRunProperties: String {
        let clear = 100000 - Self.effectOpacity
        var s = "<w:color w:val=\"\(color)\"/><w:sz w:val=\"\(points * 2)\"/><w:szCs w:val=\"\(points * 2)\"/>"
        if let g = glow {
            s += "<w14:glow w14:rad=\"\(g.emu)\"><w14:srgbClr w14:val=\"\(g.rgb)\"><w14:alpha w14:val=\"\(clear)\"/></w14:srgbClr></w14:glow>"
        }
        if shadow {
            s += "<w14:shadow w14:blurRad=\"\(Self.shadowBlur)\" w14:dist=\"\(Self.shadowDistance)\" w14:dir=\"\(Self.shadowDirection)\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\">"
                + "<w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"\(clear)\"/></w14:srgbClr></w14:shadow>"
        }
        if reflection {
            s += "<w14:reflection w14:blurRad=\"\(Self.reflectionBlur)\" w14:stA=\"\(Self.reflectionStartAlpha)\" w14:stPos=\"0\" w14:endA=\"\(Self.reflectionEndAlpha)\" w14:endPos=\"\(Self.reflectionEnd)\" w14:dist=\"0\" w14:dir=\"5400000\" w14:fadeDir=\"5400000\" w14:sx=\"100000\" w14:sy=\"-100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"bl\"/>"
        }
        if let o = outline {
            s += "<w14:textOutline w14:w=\"\(o.emu)\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\"><w14:solidFill><w14:srgbClr w14:val=\"\(o.rgb)\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline>"
        }
        // (A solid fill the colour already gives is left out where there is no outline: Word drops it on reopen, lab wobart.)
        switch fill {
        case .solid where outline != nil:
            s += "<w14:textFill><w14:solidFill><w14:srgbClr w14:val=\"\(color)\"/></w14:solidFill></w14:textFill>"
        case .solid: break
        case .none: s += "<w14:textFill><w14:noFill/></w14:textFill>"
        case .gradient(let stops):
            s += "<w14:textFill><w14:gradFill><w14:gsLst>" + stops.map { "<w14:gs w14:pos=\"\($0.position)\"><w14:srgbClr w14:val=\"\($0.rgb)\"/></w14:gs>" }.joined()
                + "</w14:gsLst><w14:lin w14:ang=\"5400000\" w14:scaled=\"0\"/></w14:gradFill></w14:textFill>"
        }
        return s
    }
}
