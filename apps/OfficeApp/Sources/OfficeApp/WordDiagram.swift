// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-AGENT-2: a diagram of shapes joined by connectors, in line with the text: one Word group (`wpg:wgp`) holding a
// `wps:wsp` per box, with its words, and a `wps:wsp` connector per link, glued to the boxes it joins (`a:stCxn` /
// `a:endCxn`, so Word moves the line with the box), an arrowhead at its end. The drawing is read back through the file
// reader (`TextBoxInsert.read`), so layout, paint and save see it as a group Word made.

import Foundation
import OfficeText

enum WordDiagram {
    struct Node {
        var key: String
        var text: String
        /// The box, in points from the diagram's top left corner.
        var x: Double, y: Double, width: Double, height: Double
        /// The preset geometry (`rect`, `roundRect`, `ellipse`, `hexagon`...).
        var preset = "roundRect"
        /// Fill and line as RRGGBB; nil line is none.
        var fill = "4472C4"
        var line: String? = nil
        var textColor = "FFFFFF"
        var size = 11.0
        var bold = false
    }

    struct Link {
        var from: String, to: String
        /// straight, or elbow (out of one box's side, across, into the other's).
        var elbow = false
        var color = "404040"
        var width = 1.25
        var arrow = true
        /// The sides to leave and enter by (t, b, l, r); nil picks them from where the boxes stand.
        var fromSide: Character? = nil, toSide: Character? = nil
    }

    struct Failure: Error { let message: String }

    private static let wpgNS = "http://schemas.microsoft.com/office/word/2010/wordprocessingGroup"
    private static let wpsNS = "http://schemas.microsoft.com/office/word/2010/wordprocessingShape"

    private static func emu(_ pt: Double) -> Int { Int((pt * 12700).rounded()) }

    private static func esc(_ s: Substring) -> String {
        var out = ""
        for ch in s { out += ch == "&" ? "&amp;" : ch == "<" ? "&lt;" : ch == ">" ? "&gt;" : ch == "\"" ? "&quot;" : String(ch) }
        return out
    }

    /// The point where a link meets `n`'s side `side`, and the connection site Word numbers it by for a rectangle
    /// (top 0, left 1, bottom 2, right 3; nil for a preset with other sites).
    private static func port(_ n: Node, _ side: Character) -> (x: Double, y: Double, site: Int?) {
        let rectLike = ["rect", "roundRect", "flowChartProcess", "flowChartAlternateProcess"].contains(n.preset)
        switch side {
        case "t": return (n.x + n.width / 2, n.y, rectLike ? 0 : nil)
        case "l": return (n.x, n.y + n.height / 2, rectLike ? 1 : nil)
        case "b": return (n.x + n.width / 2, n.y + n.height, rectLike ? 2 : nil)
        default: return (n.x + n.width, n.y + n.height / 2, rectLike ? 3 : nil)
        }
    }

    /// The sides a link between `a` and `b` leaves and enters by: left and right when the boxes stand side by side (their
    /// heights overlap), else bottom and top. (By centre distance alone, a link from the end of one row to the start
    /// of the next, wider apart than tall, ran right to left across every box in between.)
    private static func sides(_ a: Node, _ b: Node) -> (Character, Character) {
        let dx = (b.x + b.width / 2) - (a.x + a.width / 2), dy = (b.y + b.height / 2) - (a.y + a.height / 2)
        let sideBySide = b.y < a.y + a.height && a.y < b.y + b.height
        let stacked = b.x < a.x + a.width && a.x < b.x + b.width
        if !sideBySide { return dy >= 0 ? ("b", "t") : ("t", "b") }
        if !stacked { return dx >= 0 ? ("r", "l") : ("l", "r") }
        // (Overlapping boxes: by centre distance.)
        if abs(dy) >= abs(dx) { return dy >= 0 ? ("b", "t") : ("t", "b") }
        return dx >= 0 ? ("r", "l") : ("l", "r")
    }

    /// The group's markup (`wpg:wgp`) and its size in points.
    static func groupXML(nodes: [Node], links: [Link]) throws -> (xml: String, width: Double, height: Double) {
        guard !nodes.isEmpty else { throw Failure(message: "a diagram needs at least one node") }
        var index: [String: Int] = [:]
        for (k, n) in nodes.enumerated() {
            guard index[n.key] == nil else { throw Failure(message: "two nodes are called \"\(n.key)\"") }
            guard n.width > 0, n.height > 0, n.x >= 0, n.y >= 0 else { throw Failure(message: "node \"\(n.key)\" needs x, y >= 0 and w, h > 0") }
            index[n.key] = k
        }
        let width = nodes.map { $0.x + $0.width }.max()!, height = nodes.map { $0.y + $0.height }.max()!
        var children = ""
        for (k, n) in nodes.enumerated() {
            let lineXML = n.line.map { "<a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"\($0)\"/></a:solidFill></a:ln>" } ?? "<a:ln><a:noFill/></a:ln>"
            let rpr = "<w:rPr>" + (n.bold ? "<w:b/><w:bCs/>" : "") + "<w:color w:val=\"\(n.textColor)\"/>"
                + "<w:sz w:val=\"\(Int((n.size * 2).rounded()))\"/><w:szCs w:val=\"\(Int((n.size * 2).rounded()))\"/></w:rPr>"
            let paras = n.text.split(separator: "\n", omittingEmptySubsequences: false).map {
                "<w:p><w:pPr><w:spacing w:after=\"0\" w:line=\"240\" w:lineRule=\"auto\"/><w:jc w:val=\"center\"/>\(rpr)</w:pPr>"
                    + ($0.isEmpty ? "" : "<w:r>\(rpr)<w:t xml:space=\"preserve\">\(esc($0))</w:t></w:r>") + "</w:p>"
            }.joined()
            children += "<wps:wsp><wps:cNvPr id=\"\(k + 1)\" name=\"\(TextBoxInsert.shapeLabel(n.preset)) \(k + 1)\"/><wps:cNvSpPr/>"
                + "<wps:spPr><a:xfrm><a:off x=\"\(emu(n.x))\" y=\"\(emu(n.y))\"/><a:ext cx=\"\(emu(n.width))\" cy=\"\(emu(n.height))\"/></a:xfrm>"
                + "<a:prstGeom prst=\"\(n.preset)\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"\(n.fill)\"/></a:solidFill>\(lineXML)</wps:spPr>"
                + "<wps:txbx><w:txbxContent>\(paras)</w:txbxContent></wps:txbx>"
                + "<wps:bodyPr rot=\"0\" vert=\"horz\" wrap=\"square\" lIns=\"45720\" tIns=\"45720\" rIns=\"45720\" bIns=\"45720\" anchor=\"ctr\" anchorCtr=\"0\"><a:noAutofit/></wps:bodyPr></wps:wsp>"
        }
        for (k, l) in links.enumerated() {
            guard let ia = index[l.from], let ib = index[l.to] else {
                throw Failure(message: "link \(k + 1) joins \"\(index[l.from] == nil ? l.from : l.to)\", which is no node")
            }
            guard ia != ib else { throw Failure(message: "link \(k + 1) joins a node to itself") }
            let a = nodes[ia], b = nodes[ib]
            let auto = sides(a, b)
            let sa = l.fromSide ?? auto.0, sb = l.toSide ?? auto.1
            // A straight line or one elbow joins facing sides only (bottom to top, right to left...).
            guard ["tb", "bt", "lr", "rl"].contains(String([sa, sb])) else {
                throw Failure(message: "link \(k + 1) leaves by \(sa) and enters by \(sb): sides pair t with b, or l with r")
            }
            let pa = port(a, sa), pb = port(b, sb)
            let vertical = "tb".contains(sa)
            var x0 = min(pa.x, pb.x), y0 = min(pa.y, pb.y), w = abs(pb.x - pa.x), h = abs(pb.y - pa.y)
            var flipH = pb.x < pa.x, flipV = pb.y < pa.y, rot = 0
            let preset: String
            if l.elbow, vertical, w > 0.01 {
                // Down, across, down: Word's elbow (across, down, across) turned a quarter, its box stored unturned about the
                // same centre (so width and height swap), and flipped so it runs from the start to the end. Turned
                // clockwise, unflipped it runs top right to bottom left; flipV top left to bottom right, flipH bottom right
                // to top left, both bottom left to top right.
                let cx = x0 + w / 2, cy = y0 + h / 2
                (w, h) = (h, w)
                x0 = cx - w / 2; y0 = cy - h / 2
                rot = 5_400_000
                flipH = pb.y < pa.y
                flipV = pb.x >= pa.x
                preset = "bentConnector3"
            } else if l.elbow, !vertical, h > 0.01 {
                preset = "bentConnector3"
            } else {
                preset = "straightConnector1"
            }
            let flips = (rot != 0 ? " rot=\"\(rot)\"" : "") + (flipH ? " flipH=\"1\"" : "") + (flipV ? " flipV=\"1\"" : "")
            let glue = (pa.site.map { "<a:stCxn id=\"\(ia + 1)\" idx=\"\($0)\"/>" } ?? "") + (pb.site.map { "<a:endCxn id=\"\(ib + 1)\" idx=\"\($0)\"/>" } ?? "")
            let id = nodes.count + k + 1
            children += "<wps:wsp><wps:cNvPr id=\"\(id)\" name=\"Connector \(id)\"/><wps:cNvCnPr>\(glue)</wps:cNvCnPr>"
                + "<wps:spPr><a:xfrm\(flips)><a:off x=\"\(emu(x0))\" y=\"\(emu(y0))\"/><a:ext cx=\"\(emu(w))\" cy=\"\(emu(h))\"/></a:xfrm>"
                + "<a:prstGeom prst=\"\(preset)\"><a:avLst/></a:prstGeom>"
                + "<a:ln w=\"\(emu(l.width))\"><a:solidFill><a:srgbClr val=\"\(l.color)\"/></a:solidFill>"
                + (l.arrow ? "<a:tailEnd type=\"triangle\"/>" : "") + "</a:ln></wps:spPr><wps:bodyPr/></wps:wsp>"
        }
        let cx = emu(width), cy = emu(height)
        let xml = "<wpg:wgp xmlns:wpg=\"\(wpgNS)\" xmlns:wps=\"\(wpsNS)\"><wpg:cNvGrpSpPr/><wpg:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/>"
            + "<a:ext cx=\"\(cx)\" cy=\"\(cy)\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm></wpg:grpSpPr>\(children)</wpg:wgp>"
        return (xml, width, height)
    }

    /// The diagram as an in-line drawing named "Group `number`", read as the file reader reads one.
    static func make(nodes: [Node], links: [Link], number: Int) throws -> ImageAttachment {
        let g = try groupXML(nodes: nodes, links: links)
        let drawing = "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\">"
            + "<wp:extent cx=\"\(emu(g.width))\" cy=\"\(emu(g.height))\"/><wp:effectExtent l=\"0\" t=\"0\" r=\"0\" b=\"0\"/>"
            + "<wp:docPr id=\"\(number)\" name=\"Group \(number)\"/><wp:cNvGraphicFramePr/>"
            + "<a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"><a:graphicData uri=\"\(wpgNS)\">\(g.xml)</a:graphicData></a:graphic>"
            + "</wp:inline></w:drawing>"
        guard let image = TextBoxInsert.read(drawing, inline: true, { $0.sourceXML?.containsSubstring("<wpg:wgp") == true }) else {
            throw Failure(message: "the diagram's drawing did not read back")
        }
        return image
    }
}
