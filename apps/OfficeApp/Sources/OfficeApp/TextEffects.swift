// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-CH-3: Text Effects on ordinary Writer text (Home > Font > Text Effects): shadow, reflection, glow and outline, set as
// Word's own `w14:` run properties. The element rides in the run's kept XML (so it is saved as written, in schema order)
// and the drawn model (`CharStyle.shadow`, `reflection`, `textLine`) is read back from that same XML, so what the layout
// draws is what the file says, whether the effect came from a Word file or from this menu.
import Flutter
import FlutterSwiftBridge
import OfficeText
import Foundation

enum TextEffects {
    static let shadowName = "w14:shadow", reflectionName = "w14:reflection", glowName = "w14:glow", outlineName = "w14:textOutline"

    // MARK: The presets

    /// A shadow's eight directions and its centre, as `w14:dir` (sixty-thousandths of a degree, clockwise from the right).
    static let shadowPlacements: [(name: String, dir: Int, dist: Int)] = [
        ("Bottom Right", 2700000, 38100), ("Bottom", 5400000, 38100), ("Bottom Left", 8100000, 38100),
        ("Right", 0, 38100), ("Center", 0, 0), ("Left", 10800000, 38100),
        ("Top Right", 18900000, 38100), ("Top", 16200000, 38100), ("Top Left", 13500000, 38100),
    ]

    /// Offset shadow: 40% transparent black, a 4 pt blur, `dist` EMU away along `dir`. (A centred one is a soft halo, so it is blurrier.)
    static func shadow(dir: Int, dist: Int) -> String {
        "<w14:shadow w14:blurRad=\"\(dist == 0 ? 63500 : 50800)\" w14:dist=\"\(dist)\" w14:dir=\"\(dir)\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\" w14:rotWithShape=\"0\">"
            + "<w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"40000\"/></w14:srgbClr></w14:shadow>"
    }

    /// Reflection sizes (how far down the mirrored copy fades out, in thousandths of a percent) and offsets (EMU).
    static let reflectionSizes: [(name: String, startAlpha: Int, endPos: Int)] = [("Tight", 52000, 35000), ("Half", 50000, 55000), ("Full", 52000, 90000)]
    static let reflectionOffsets: [(name: String, dist: Int)] = [("Touching", 0), ("4 pt Offset", 50800), ("8 pt Offset", 101600)]

    static func reflection(startAlpha: Int, endPos: Int, dist: Int) -> String {
        "<w14:reflection w14:blurRad=\"6350\" w14:stA=\"\(startAlpha)\" w14:stPos=\"0\" w14:endA=\"300\" w14:endPos=\"\(endPos)\" w14:dist=\"\(dist)\" w14:dir=\"5400000\" w14:fadeDir=\"5400000\" w14:sx=\"100000\" w14:sy=\"-100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"bl\" w14:rotWithShape=\"0\"/>"
    }

    /// Glow colours (RRGGBB) and radii (points).
    static let glowColors: [(name: String, rgb: String)] = [
        ("Blue", "4472C4"), ("Orange", "ED7D31"), ("Gray", "A5A5A5"), ("Gold", "FFC000"), ("Green", "70AD47"), ("Light Blue", "5B9BD5"),
    ]
    static let glowRadii: [Int] = [5, 8, 11, 18]

    /// A glow: `points` round the letters, in `rgb`, 60% transparent (w14's alpha is the transparency).
    static func glow(rgb: String, points: Int) -> String {
        "<w14:glow w14:rad=\"\(points * 12700)\"><w14:srgbClr w14:val=\"\(rgb)\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:glow>"
    }

    static let outlineColors: [(name: String, rgb: String)] = [
        ("Black", "000000"), ("Dark Red", "C00000"), ("Red", "FF0000"), ("Orange", "FFC000"), ("Green", "00B050"),
        ("Blue", "0070C0"), ("Dark Blue", "002060"), ("Purple", "7030A0"), ("Gray", "7F7F7F"),
    ]
    /// Outline weights, points.
    static let outlineWeights: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2.25, 3]

    static func outline(rgb: String, points: Double) -> String {
        "<w14:textOutline w14:w=\"\(Int((points * 12700).rounded()))\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\">"
            + "<w14:solidFill><w14:srgbClr w14:val=\"\(rgb)\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline>"
    }

    // MARK: Reading what a run has

    /// The effect element `name` a run has, as written, nil for none.
    static func element(_ style: CharStyle, _ name: String) -> String? { DocxFormat._keptRunProperties(style.keptXML)[name] }

    static func attribute(_ style: CharStyle, _ name: String, _ attribute: String) -> String? { RunPropertyXML.attribute(style.keptXML, name, attribute) }

    /// The outline's colour and weight (points) a run has, nil for none.
    static func currentOutline(_ style: CharStyle) -> (rgb: String, points: Double)? {
        guard let w = attribute(style, outlineName, "w14:w").flatMap(Double.init), w > 0,
              let el = element(style, outlineName), let at = el.rangeOfSubstring("<w14:srgbClr w14:val=\""),
              let end = el[at.upperBound...].firstIndex(of: "\"") else { return nil }
        return (String(el[at.upperBound ..< end]), w / 12700)
    }

    /// The glow's colour and radius (points) a run has.
    static func currentGlow(_ style: CharStyle) -> (rgb: String, points: Int)? {
        guard let r = attribute(style, glowName, "w14:rad").flatMap(Double.init),
              let el = element(style, glowName), let at = el.rangeOfSubstring("<w14:srgbClr w14:val=\""),
              let end = el[at.upperBound...].firstIndex(of: "\"") else { return nil }
        return (String(el[at.upperBound ..< end]), Int((r / 12700).rounded()))
    }

    // MARK: Putting it in the model

    /// `style` with the effect element `name` set to `xml` (nil takes it off), the drawn effects read back from the run's XML.
    static func setting(_ style: CharStyle, _ name: String, to xml: String?) -> CharStyle {
        var s = style
        s.keptXML = RunPropertyXML.setting(s.keptXML, name, to: xml)
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:w14=\"http://schemas.microsoft.com/office/word/2010/wordml\""
        if let node = XNode.parse(Data("<w:rPr \(ns)>\(s.keptXML ?? "")</w:rPr>".utf8)) {
            let read = DocxFormat._charStyle(node, base: CharStyle())
            s.shadow = read.shadow
            s.textGlow = read.textGlow
            s.reflection = read.reflection
            s.textLine = read.textLine
        }
        return s
    }
}

extension RichDocumentController {
    /// Sets (or, with nil, takes off) the effect `name` (`w14:shadow`, `w14:reflection`, `w14:glow`, `w14:textOutline`) on the
    /// selection, or on what is typed next; one undo step.
    func setTextEffect(_ name: String, to xml: String?) {
        applyCharStyle { s in s = TextEffects.setting(s, name, to: xml) }
    }

    /// Clears every text effect from the selection.
    func clearTextEffects() {
        applyCharStyle { s in
            for name in [TextEffects.glowName, TextEffects.shadowName, TextEffects.reflectionName, TextEffects.outlineName] {
                s = TextEffects.setting(s, name, to: nil)
            }
        }
    }
}
