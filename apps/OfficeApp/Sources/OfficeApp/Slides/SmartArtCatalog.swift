// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The colours and styles the SmartArt Design tab offers (S-SM-1). Each is a definition part written here: a colours
// definition (`dgm:colorsDef`) gives every style label of a diagram its fill, line and text colours, and a style
// definition (`dgm:styleDef`) its line, fill, effect and font references into the theme. A diagram names the
// label of each of its shapes, so one definition recolours any layout.

import Foundation

enum SmartArtCatalog {
    /// A colour scheme: the theme colours its shapes are filled with, one per shape in turn.
    struct Colors: Equatable {
        let id: String
        let name: String
        /// Theme colours the main shapes take, in turn.
        let colors: [String]
        /// Shapes drawn as outlines in those colours on the background colour, instead of filled with them.
        let outlined: Bool
        /// The category PowerPoint files the scheme under (`accent1`, `colorful`, ...).
        let category: String

        var uniqueId: String { "urn:starling/smartart/colors/\(id)" }
    }

    /// A style: how heavy the shapes' outlines are and whether they cast a shadow, as theme references.
    struct Style: Equatable {
        let id: String
        let name: String
        /// The outline reference for a shape that has one (0: none, 1 thin to 3 thick).
        let line: Int
        /// The effect reference of a filled shape (0: none; the theme's third effect is its strongest).
        let effect: Int

        var uniqueId: String { "urn:starling/smartart/quickstyle/\(id)" }
    }

    static let colors: [Colors] = [
        Colors(id: "accent1", name: "Accent 1", colors: ["accent1"], outlined: false, category: "accent1"),
        Colors(id: "colorful", name: "Colorful", colors: ["accent2", "accent3", "accent4", "accent5", "accent6"],
               outlined: false, category: "colorful"),
        Colors(id: "accent2", name: "Accent 2", colors: ["accent2"], outlined: false, category: "accent2"),
        Colors(id: "accent3", name: "Accent 3", colors: ["accent3"], outlined: false, category: "accent3"),
        Colors(id: "accent4", name: "Accent 4", colors: ["accent4"], outlined: false, category: "accent4"),
        Colors(id: "accent5", name: "Accent 5", colors: ["accent5"], outlined: false, category: "accent5"),
        Colors(id: "accent6", name: "Accent 6", colors: ["accent6"], outlined: false, category: "accent6"),
        Colors(id: "dark2", name: "Dark", colors: ["dk2"], outlined: false, category: "mainScheme"),
        Colors(id: "outline1", name: "Outline", colors: ["accent1"], outlined: true, category: "accent1"),
    ]

    static let styles: [Style] = [
        Style(id: "simple", name: "Simple", line: 2, effect: 0),
        Style(id: "flat", name: "Flat", line: 0, effect: 0),
        Style(id: "bold", name: "Bold Outline", line: 3, effect: 0),
        Style(id: "shadow", name: "Shadow", line: 2, effect: 3),
    ]

    /// Every style label a layout may name. A label missing from a definition draws with no colour in PowerPoint,
    /// so each definition lists them all.
    static let labels: [String] = [
        "node0", "node1", "node2", "node3", "node4", "lnNode1", "alignNode1", "vennNode1",
        "asst0", "asst1", "asst2", "asst3", "asst4",
        "fgImgPlace1", "alignImgPlace1", "bgImgPlace1",
        "sibTrans2D1", "fgSibTrans2D1", "bgSibTrans2D1", "sibTrans1D1", "callout",
        "parChTrans2D1", "parChTrans2D2", "parChTrans2D3", "parChTrans2D4",
        "parChTrans1D1", "parChTrans1D2", "parChTrans1D3", "parChTrans1D4",
        "fgAcc0", "fgAcc1", "fgAcc2", "fgAcc3", "fgAcc4", "conFgAcc1", "alignAcc1", "trAlignAcc1", "bgAcc1",
        "solidFgAcc1", "solidAlignAcc1", "solidBgAcc1", "fgAccFollowNode1", "alignAccFollowNode1", "bgAccFollowNode1",
        "bgShp", "dkBgShp", "trBgShp", "fgShp", "revTx",
    ]

    /// What a label's shape is for, which decides its colours and references.
    enum Role { case node, overlap, arrow, line, followNode, accent, backAccent, solidAccent, picture, callout, background, darkBackground,
                clearBackground, foreground, text }

    static func role(_ label: String) -> Role {
        if label.hasPrefix("node") || label.hasPrefix("asst") || label == "lnNode1" || label == "alignNode1" { return .node }
        if label == "vennNode1" { return .overlap }
        if label.hasSuffix("Trans2D1") || label.hasPrefix("parChTrans2D") { return .arrow }
        if label == "sibTrans1D1" || label.hasPrefix("parChTrans1D") { return .line }
        // (A shape beside a node, holding its details, in a light shade of the node's colour.)
        if label.hasSuffix("FollowNode1") { return .followNode }
        if label.hasPrefix("solid") { return .solidAccent }
        if label == "trAlignAcc1" || label.hasPrefix("bgAcc") { return .backAccent }
        if label.hasPrefix("fgAcc") || label == "conFgAcc1" || label.hasPrefix("alignAcc") { return .accent }
        if label.hasSuffix("ImgPlace1") { return .picture }
        switch label {
        case "callout": return .callout
        case "bgShp": return .background
        case "dkBgShp": return .darkBackground
        case "trBgShp": return .clearBackground
        case "fgShp": return .foreground
        default: return .text
        }
    }

    private static func color(_ val: String, _ mods: [(String, Int)] = []) -> String {
        mods.isEmpty ? "<a:schemeClr val=\"\(val)\"/>"
            : "<a:schemeClr val=\"\(val)\">" + mods.map { "<a:\($0.0) val=\"\($0.1)\"/>" }.joined() + "</a:schemeClr>"
    }

    private static func list(_ tag: String, _ colors: [String]) -> String {
        colors.isEmpty ? "<dgm:\(tag)/>" : "<dgm:\(tag) meth=\"repeat\">" + colors.joined() + "</dgm:\(tag)>"
    }

    /// The colours definition part for `c`.
    static func colorsXML(_ c: Colors) -> String {
        func each(_ mods: [(String, Int)] = []) -> [String] { c.colors.map { color($0, mods) } }
        let back = color("lt1"), ink = color("dk1")
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
            + "<dgm:colorsDef xmlns:dgm=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" uniqueId=\"\(c.uniqueId)\">"
            + "<dgm:title val=\"\(c.name)\"/><dgm:desc val=\"\"/><dgm:catLst><dgm:cat type=\"\(c.category)\" pri=\"10000\"/></dgm:catLst>"
        for label in labels {
            let fill: [String], line: [String], text: [String]
            switch role(label) {
            case .node:
                if c.outlined { (fill, line, text) = ([back], each(), [ink]) } else { (fill, line, text) = (each(), [back], [back]) }
            case .overlap:
                (fill, line, text) = (each([("alpha", 50000)]), [back], [ink])
            case .arrow:
                (fill, line, text) = (each([("tint", 60000)]), each([("tint", 60000)]), [back])
            case .line:
                (fill, line, text) = (each(), each(), [ink])
            case .followNode:
                // (Outlined like the nodes in an outline scheme: every level drawn the same way.)
                if c.outlined { (fill, line, text) = ([back], each(), [ink]) } else {
                    (fill, line, text) = (each([("tint", 40000), ("alpha", 90000)]), each([("tint", 40000), ("alpha", 90000)]), [ink])
                }
            case .accent:
                (fill, line, text) = ([color("lt1", [("alpha", 90000)])], each(), [ink])
            case .backAccent:
                (fill, line, text) = ([color("lt1", [("alpha", 40000)])], each([("tint", 50000)]), [ink])
            case .solidAccent:
                (fill, line, text) = ([back], each(), [ink])
            case .picture:
                (fill, line, text) = (each([("tint", 50000)]), [back], [back])
            case .callout:
                (fill, line, text) = (each(), each([("tint", 50000)]), [ink])
            case .background:
                (fill, line, text) = (each([("tint", 40000)]), each(), [ink])
            case .darkBackground:
                (fill, line, text) = (each([("shade", 80000)]), [back], [back])
            case .clearBackground:
                (fill, line, text) = (each([("tint", 50000), ("alpha", 40000)]), each(), [back])
            case .foreground:
                (fill, line, text) = (each([("tint", 60000)]), [back], [ink])
            case .text:
                (fill, line, text) = ([color("lt1", [("alpha", 0)])], [color("dk1", [("alpha", 0)])], [color("tx1")])
            }
            out += "<dgm:styleLbl name=\"\(label)\">" + list("fillClrLst", fill) + list("linClrLst", line)
                + "<dgm:effectClrLst/><dgm:txLinClrLst/>" + list("txFillClrLst", text) + "<dgm:txEffectClrLst/></dgm:styleLbl>"
        }
        return out + "</dgm:colorsDef>"
    }

    /// A layout: how the nodes are arranged (Change Layout). Each is a layout definition written here, one per
    /// family: a list, a process, a cycle and a hierarchy.
    struct Layout: Equatable {
        let id: String
        let name: String
        /// The family PowerPoint files the layout under (`list`, `process`, `cycle`, `hierarchy`).
        let category: String

        var uniqueId: String { "urn:starling/smartart/layout/\(id)" }
    }

    static let layouts: [Layout] = [
        Layout(id: "blockList", name: "Block List", category: "list"),
        Layout(id: "stepProcess", name: "Step Process", category: "process"),
        Layout(id: "circleCycle", name: "Circle Cycle", category: "cycle"),
        Layout(id: "hierarchyBlocks", name: "Hierarchy Blocks", category: "hierarchy"),
    ]

    private static func constr(_ type: String, _ attrs: KeyValuePairs<String, String>) -> String {
        "<dgm:constr type=\"\(type)\"" + attrs.map { " \($0.key)=\"\($0.value)\"" }.joined() + "/>"
    }

    /// A text box: the node's text (and, with `bullets`, the text of the nodes under it as bullets), its margins
    /// `margin` × its font size, its text shrinking to fit down to 5 pt.
    private static func box(_ name: String, _ shape: String, presOf: String = "desOrSelf", bullets: Bool = true,
                            margin: String = "0.25") -> String {
        "<dgm:layoutNode name=\"\(name)\" styleLbl=\"node1\"><dgm:varLst>" + (bullets ? "<dgm:bulletEnabled val=\"1\"/>" : "")
            + "</dgm:varLst><dgm:alg type=\"tx\"/><dgm:shape type=\"\(shape)\" r:blip=\"\"><dgm:adjLst/></dgm:shape>"
            + "<dgm:presOf axis=\"\(presOf)\" ptType=\"node\"/><dgm:constrLst>"
            + ["lMarg", "rMarg", "tMarg", "bMarg"].map { constr($0, ["refType": "primFontSz", "fact": margin]) }.joined()
            + "</dgm:constrLst><dgm:ruleLst><dgm:rule type=\"primFontSz\" val=\"5\" fact=\"NaN\" max=\"NaN\"/></dgm:ruleLst></dgm:layoutNode>"
    }

    private static func space(_ name: String) -> String {
        "<dgm:layoutNode name=\"\(name)\"><dgm:alg type=\"sp\"/><dgm:shape r:blip=\"\"><dgm:adjLst/></dgm:shape><dgm:presOf/>"
            + "<dgm:constrLst/><dgm:ruleLst/></dgm:layoutNode>"
    }

    private static let blank = "<dgm:shape r:blip=\"\"><dgm:adjLst/></dgm:shape><dgm:presOf/>"

    /// The layout definition part for `l`.
    static func layoutXML(_ l: Layout) -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
            + "<dgm:layoutDef xmlns:dgm=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" "
            + "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" uniqueId=\"\(l.uniqueId)\">"
            + "<dgm:title val=\"\(l.name)\"/><dgm:desc val=\"\"/><dgm:catLst><dgm:cat type=\"\(l.category)\" pri=\"10000\"/></dgm:catLst>"
            + "<dgm:layoutNode name=\"diagram\"><dgm:varLst><dgm:dir/></dgm:varLst>"
        let each = "<dgm:forEach name=\"each\" axis=\"ch\" ptType=\"node\">"
        let between = "<dgm:forEach name=\"between\" axis=\"followSib\" ptType=\"sibTrans\" cnt=\"1\">"
        switch l.id {
        case "stepProcess":
            // Boxes in a row, an arrow between each and the next. The arrows keep their size; a long row narrows the boxes.
            out += "<dgm:alg type=\"lin\"><dgm:param type=\"linDir\" val=\"fromL\"/><dgm:param type=\"nodeVertAlign\" val=\"mid\"/></dgm:alg>"
                + blank + "<dgm:constrLst>"
                + constr("w", ["for": "ch", "forName": "box", "refType": "w"])
                + constr("h", ["for": "ch", "forName": "box", "refType": "w", "refFor": "ch", "refForName": "box", "fact": "0.9"])
                + constr("w", ["for": "ch", "forName": "arrow", "refType": "w", "fact": "0.04"])
                + constr("h", ["for": "ch", "forName": "arrow", "refType": "w", "refFor": "ch", "refForName": "arrow", "fact": "1.2"])
                + constr("w", ["for": "ch", "forName": "gap", "refType": "w", "fact": "0.01"])
                + constr("w", ["for": "ch", "forName": "gapAfter", "refType": "w", "fact": "0.01"])
                + constr("primFontSz", ["for": "ch", "forName": "box", "op": "equ", "val": "65"])
                + "</dgm:constrLst><dgm:ruleLst><dgm:rule type=\"w\" for=\"ch\" forName=\"box\" val=\"0\" fact=\"NaN\" max=\"NaN\"/></dgm:ruleLst>"
                + each + box("box", "roundRect") + between + space("gap")
                + "<dgm:layoutNode name=\"arrow\" styleLbl=\"sibTrans2D1\"><dgm:alg type=\"sp\"/><dgm:shape type=\"rightArrow\" r:blip=\"\">"
                + "<dgm:adjLst><dgm:adj idx=\"1\" val=\"0.6\"/><dgm:adj idx=\"2\" val=\"0.5\"/></dgm:adjLst></dgm:shape>"
                + "<dgm:presOf axis=\"self\"/><dgm:constrLst/><dgm:ruleLst/></dgm:layoutNode>"
                + space("gapAfter") + "</dgm:forEach></dgm:forEach>"
        case "circleCycle":
            // Circles round a ring, an arrow from each to the next and from the last back to the first.
            out += "<dgm:alg type=\"cycle\"><dgm:param type=\"stAng\" val=\"0\"/><dgm:param type=\"spanAng\" val=\"360\"/></dgm:alg>"
                + blank + "<dgm:constrLst>"
                + constr("w", ["for": "ch", "forName": "circle", "refType": "w"])
                + constr("h", ["for": "ch", "forName": "circle", "refType": "w", "refFor": "ch", "refForName": "circle"])
                + constr("sibSp", ["refType": "w", "refFor": "ch", "refForName": "circle", "fact": "0.45"])
                + constr("w", ["for": "ch", "forName": "link", "refType": "w", "refFor": "ch", "refForName": "circle", "fact": "0.2"])
                + constr("h", ["for": "ch", "forName": "link", "refType": "w", "refFor": "ch", "refForName": "circle", "fact": "0.2"])
                + constr("primFontSz", ["for": "ch", "forName": "circle", "op": "equ", "val": "65"])
                + "</dgm:constrLst><dgm:ruleLst/>"
                // (A loop over the following transition skips the last item's unless told to keep it; a cycle closes.)
                + each + box("circle", "ellipse", margin: "0.12")
                + "<dgm:forEach name=\"between\" axis=\"followSib\" ptType=\"sibTrans\" hideLastTrans=\"0\" cnt=\"1\">"
                + "<dgm:layoutNode name=\"link\" styleLbl=\"sibTrans2D1\"><dgm:alg type=\"conn\"><dgm:param type=\"begPts\" val=\"auto\"/>"
                + "<dgm:param type=\"endPts\" val=\"auto\"/><dgm:param type=\"srcNode\" val=\"circle\"/><dgm:param type=\"dstNode\" val=\"circle\"/></dgm:alg>"
                + "<dgm:shape type=\"conn\" r:blip=\"\"><dgm:adjLst/></dgm:shape><dgm:presOf axis=\"self\"/><dgm:constrLst>"
                + constr("begPad", ["refType": "w", "fact": "0.15"]) + constr("endPad", ["refType": "w", "fact": "0.15"])
                + "</dgm:constrLst><dgm:ruleLst/></dgm:layoutNode></dgm:forEach></dgm:forEach>"
        case "hierarchyBlocks":
            // Each node a box with the nodes under it in a row beneath, as deep as the outline goes.
            out += "<dgm:alg type=\"lin\"><dgm:param type=\"linDir\" val=\"fromL\"/><dgm:param type=\"nodeVertAlign\" val=\"t\"/></dgm:alg>"
                + blank + "<dgm:constrLst>"
                + constr("w", ["for": "des", "forName": "box", "refType": "w", "fact": "0.3"])
                + constr("h", ["for": "des", "forName": "box", "refType": "w", "refFor": "des", "refForName": "box", "fact": "0.5"])
                + constr("h", ["for": "des", "forName": "down", "refType": "w", "refFor": "des", "refForName": "box", "fact": "0.08"])
                + constr("w", ["for": "des", "forName": "gap", "refType": "w", "refFor": "des", "refForName": "box", "fact": "0.08"])
                + constr("primFontSz", ["for": "des", "forName": "box", "op": "equ", "val": "65"])
                + "</dgm:constrLst><dgm:ruleLst/>" + each
                + "<dgm:layoutNode name=\"branch\"><dgm:alg type=\"lin\"><dgm:param type=\"linDir\" val=\"fromT\"/>"
                + "<dgm:param type=\"nodeHorzAlign\" val=\"ctr\"/></dgm:alg>" + blank + "<dgm:constrLst/><dgm:ruleLst/>"
                + box("box", "roundRect", presOf: "self", bullets: false, margin: "0.15")
                + "<dgm:choose name=\"has\"><dgm:if name=\"hasKids\" axis=\"ch\" ptType=\"node\" func=\"cnt\" op=\"gte\" val=\"1\">" + space("down")
                + "<dgm:layoutNode name=\"kids\"><dgm:alg type=\"lin\"><dgm:param type=\"linDir\" val=\"fromL\"/>"
                + "<dgm:param type=\"nodeVertAlign\" val=\"t\"/></dgm:alg>" + blank + "<dgm:constrLst/><dgm:ruleLst/>"
                + "<dgm:forEach name=\"again\" ref=\"each\"/></dgm:layoutNode></dgm:if><dgm:else name=\"none\"/></dgm:choose></dgm:layoutNode>"
                + between + space("gap") + "</dgm:forEach></dgm:forEach>"
        default:
            // A grid of rounded boxes, rows filled left to right, the last row centred.
            out += "<dgm:alg type=\"snake\"><dgm:param type=\"grDir\" val=\"tL\"/><dgm:param type=\"flowDir\" val=\"row\"/>"
                + "<dgm:param type=\"contDir\" val=\"sameDir\"/><dgm:param type=\"off\" val=\"ctr\"/></dgm:alg>"
                + blank + "<dgm:constrLst>"
                + constr("w", ["for": "ch", "forName": "box", "refType": "w"])
                + constr("h", ["for": "ch", "forName": "box", "refType": "w", "refFor": "ch", "refForName": "box", "fact": "0.62"])
                + constr("w", ["for": "ch", "forName": "space", "refType": "w", "refFor": "ch", "refForName": "box", "fact": "0.1"])
                + constr("sp", ["refType": "w", "refFor": "ch", "refForName": "space"])
                + constr("primFontSz", ["for": "ch", "forName": "box", "op": "equ", "val": "65"])
                + "</dgm:constrLst><dgm:ruleLst/>" + each + box("box", "roundRect") + between + space("space")
                + "</dgm:forEach></dgm:forEach>"
        }
        return out + "</dgm:layoutNode></dgm:layoutDef>"
    }

    /// The style definition part for `s`.
    static func styleXML(_ s: Style) -> String {
        let scene = "<dgm:scene3d><a:camera prst=\"orthographicFront\"/><a:lightRig rig=\"threePt\" dir=\"t\"/></dgm:scene3d>"
        let black = "<a:scrgbClr r=\"0\" g=\"0\" b=\"0\"/>"
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
            + "<dgm:styleDef xmlns:dgm=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\" "
            + "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" uniqueId=\"\(s.uniqueId)\">"
            + "<dgm:title val=\"\(s.name)\"/><dgm:desc val=\"\"/><dgm:catLst><dgm:cat type=\"simple\" pri=\"10000\"/></dgm:catLst>" + scene
        for label in labels {
            let r = role(label)
            // A connecting line is drawn by its outline alone and keeps it in every style; a text label has neither.
            let filled = r != .line && r != .text
            let outlined: Bool
            switch r {
            case .arrow, .background, .darkBackground, .clearBackground, .text: outlined = false
            default: outlined = true
            }
            let line = r == .line ? max(1, s.line) : (outlined ? s.line : 0)
            let effect = filled && r != .backAccent && r != .clearBackground ? s.effect : 0
            let font = [.node, .arrow, .picture, .darkBackground, .clearBackground].contains(r) ? color("lt1") : color("tx1")
            out += "<dgm:styleLbl name=\"\(label)\">" + scene + "<dgm:sp3d/><dgm:txPr/><dgm:style>"
                + "<a:lnRef idx=\"\(line)\">\(black)</a:lnRef><a:fillRef idx=\"\(filled ? 1 : 0)\">\(black)</a:fillRef>"
                + "<a:effectRef idx=\"\(effect)\">\(black)</a:effectRef><a:fontRef idx=\"minor\">\(font)</a:fontRef>"
                + "</dgm:style></dgm:styleLbl>"
        }
        return out + "</dgm:styleDef>"
    }
}
