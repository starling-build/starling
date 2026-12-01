// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-OB-6: SmartArt in Word, on Slides' SmartArt model (SmartArtData, SmartArtCatalog), shared rather than copied.
// Word keeps a diagram as four parts under word/diagrams/ (data, layout, quickStyle, colors) named from an inline
// drawing's `dgm:relIds`, plus the drawing part it caches its shapes in. A new diagram here has no drawing part:
// the file reader lays it out from the data and the layout definition (`DiagramLayout.render`), as it does for a
// file LibreOffice wrote, so the layout, the writer and a later edit all see it as one read from a file.

import Foundation
import OfficeText
import Flutter
import FlutterSwiftBridge

enum WordSmartArt {
    static let relBase = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

    /// What inserting a new diagram of `layout` into `document` adds: the attachment, the new parts and their
    /// content types. Word inserts a new SmartArt in line at the caret, 6 x 3.5 inches (432 x 252 pt).
    static func make(_ layout: SmartArtCatalog.Layout, colors: SmartArtCatalog.Colors = SmartArtCatalog.colors[0],
                     style: SmartArtCatalog.Style = SmartArtCatalog.styles[0], in document: RichDocument,
                     width: Double = 432, height: Double = 252)
        -> (image: ImageAttachment, parts: [(String, Data?)], types: [String: String])? {
        var k = 1
        while document.keptParts["word/diagrams/data\(k).xml"] != nil || document.keptParts["word/diagrams/layout\(k).xml"] != nil { k += 1 }
        let files: [(rid: String, kind: String, name: String, xml: String)] = [
            ("rIdDm", "diagramData", "data\(k).xml", SmartArtDoc.newData(layout, colors: colors, style: style)),
            ("rIdLo", "diagramLayout", "layout\(k).xml", SmartArtCatalog.layoutXML(layout)),
            ("rIdQs", "diagramQuickStyle", "quickStyle\(k).xml", SmartArtCatalog.styleXML(style)),
            ("rIdCs", "diagramColors", "colors\(k).xml", SmartArtCatalog.colorsXML(colors)),
        ]
        let number = TextBoxInsert.nextShapeNumber(in: document)
        let cx = Int(width * 12700), cy = Int(height * 12700)
        let drawing = "<w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\">"
            + "<wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:effectExtent l=\"0\" t=\"0\" r=\"0\" b=\"0\"/>"
            + "<wp:docPr id=\"\(number)\" name=\"Diagram \(number)\"/><wp:cNvGraphicFramePr/>"
            + "<a:graphic xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\">"
            + "<a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\">"
            + "<dgm:relIds xmlns:dgm=\"http://schemas.openxmlformats.org/drawingml/2006/diagram\" "
            + "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" "
            + "r:dm=\"rIdDm\" r:lo=\"rIdLo\" r:qs=\"rIdQs\" r:cs=\"rIdCs\"/>"
            + "</a:graphicData></a:graphic></wp:inline></w:drawing>"
        let rels = files.map { KeptRel(id: $0.rid, type: relBase + $0.kind, target: "diagrams/" + $0.name, external: false) }
        var parts: [String: Data] = [:], types: [String: String] = [:]
        for f in files {
            let path = "word/diagrams/" + f.name
            parts[path] = Data(f.xml.utf8)
            types[path] = SmartArtDoc.contentType(f.xml)
        }
        let dataPath = "word/diagrams/" + files[0].name
        guard let image = TextBoxInsert.read(drawing, rels: rels, parts: parts, inline: true, {
            dataPart($0) == dataPath
        }) else { return nil }
        return (image, parts.sorted { $0.key < $1.key }.map { ($0.key, Optional($0.value)) }, types)
    }

    /// The package path of a diagram attachment's data part, or nil where it is not a diagram.
    static func dataPart(_ image: ImageAttachment) -> String? {
        guard let rel = image.sourceRels.first(where: { $0.type.hasSuffix("/diagramData") && !$0.external }) else { return nil }
        return DocxFormat._resolvePath("word", rel.target)
    }

    /// Inserts a new diagram of `layout` at the caret as one undo step, and selects it as Word leaves it.
    @discardableResult
    static func insert(_ layout: SmartArtCatalog.Layout, into c: RichDocumentController) -> Bool {
        insert(layout, colors: SmartArtCatalog.colors[0], style: SmartArtCatalog.styles[0], into: c) != nil
    }

    /// Inserts a new diagram of `layout` in `colors` and `style`, `width` x `height` points, as `insert(_:into:)` does;
    /// the new attachment, nil where it could not be made.
    @discardableResult
    static func insert(_ layout: SmartArtCatalog.Layout, colors: SmartArtCatalog.Colors, style: SmartArtCatalog.Style,
                       width: Double = 432, height: Double = 252, into c: RichDocumentController) -> ImageAttachment? {
        guard let made = make(layout, colors: colors, style: style, in: c.document, width: width, height: height) else { return nil }
        c.edit {
            c.setKeptParts(made.parts, label: "Insert SmartArt", types: made.types)
            c.insertImage(made.image)
        }
        if let i = c.document.paragraphs.firstIndex(where: { $0.image?.id == made.image.id }) { c.selectImage(at: i) }
        return made.image
    }

    /// The diagram at paragraph `index`: its data part's path and its model.
    static func diagram(at index: Int, in document: RichDocument) -> (image: ImageAttachment, path: String, model: SmartArtData)? {
        guard index < document.paragraphs.count, let image = document.paragraphs[index].image, let path = dataPart(image),
              let data = document.keptParts[path], let model = SmartArtData(String(decoding: data, as: UTF8.self)) else { return nil }
        return (image, path, model)
    }

    /// The diagram's drawing part (the shapes Word cached it as), where its data still names it.
    static func drawingPart(_ image: ImageAttachment, _ data: String) -> String? {
        guard let node = XNode.parse(Data(data.utf8)), let rid = node.descendant("dsp:dataModelExt")?["relId"],
              let rel = image.sourceRels.first(where: { $0.id == rid && !$0.external }) else { return nil }
        return DocxFormat._resolvePath("word", rel.target)
    }

    /// `edit` applied to the diagram at paragraph `index`, as one undo step: its data part rewritten, Word's cached drawing
    /// patched where only text changed (and let go where the outline's shape changed, so the diagram is laid out afresh
    /// from its layout definition, as Word does on opening), and the diagram redrawn. false where nothing changed. Edits
    /// under one `coalesce` key in a row (typing in one node) are one step.
    @discardableResult
    static func edit(_ c: RichDocumentController, at index: Int, coalesce key: String? = nil, _ edit: (SmartArtData) -> Void) -> Bool {
        guard let (image, path, model) = diagram(at: index, in: c.document) else { return false }
        let old = model.xml
        let before = model.outline
        edit(model)
        let after = model.outline
        guard model.xml != old else { return false }
        let drawingPath = drawingPart(image, old)
        var drawing: String? = nil
        if after.map({ [$0.id: $0.depth] }) == before.map({ [$0.id: $0.depth] }),
           let drawingPath, let d = c.document.keptParts[drawingPath] {
            let was = Dictionary(before.map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
            drawing = model.patchDrawing(String(decoding: d, as: UTF8.self), Set(after.filter { was[$0.id] != $0.text }.map(\.id)))
        }
        if drawing == nil, drawingPath != nil { model.apply(after) }   // (drops the data's tie to the drawing)
        var changed: [(String, Data?)] = [(path, Data(model.xml.utf8))]
        if let drawingPath, let drawing { changed.append((drawingPath, Data(drawing.utf8))) }
        return redraw(c, at: index, image, path, changed, label: "SmartArt", coalesce: key)
    }

    /// The diagram at `index` with `changed` parts set and redrawn from them, as one undo step.
    private static func redraw(_ c: RichDocumentController, at index: Int, _ image: ImageAttachment, _ path: String,
                               _ changed: [(String, Data?)], label: String, coalesce key: String? = nil) -> Bool {
        let data = changed.first { $0.0 == path }.flatMap { $0.1 }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        // Redrawn by the file reader, from the parts as they now stand. The throwaway file names the parts by new ids
        // (`TextBoxInsert.read`), so the data's tie to its drawing is renamed to match there, and only there.
        var parts = c.document.keptParts
        for (name, value) in changed { parts[name] = value }
        var seen: [String] = []
        for rel in image.sourceRels where !seen.contains(rel.id) { seen.append(rel.id) }
        if let rid = (XNode.parse(Data(data.utf8))?.descendant("dsp:dataModelExt"))?["relId"], let k = seen.firstIndex(of: rid) {
            parts[path] = Data(data.replacingAll("relId=\"\(rid)\"", with: "relId=\"rIdGroupPart\(k + 1)\"").utf8)
        }
        guard let xml = image.sourceXML,
              var redrawn = TextBoxInsert.read(xml, rels: image.sourceRels, parts: parts, inline: image.float == nil, { dataPart($0) == path })
        else { return false }
        redrawn.sourceXML = xml
        redrawn.sourceRels = image.sourceRels
        c.setKeptParts(changed, label: label, coalesce: key) { _ = c.replaceDrawing(at: index, with: redrawn) }
        return true
    }

    /// The diagram at `index` with its definition part of `kind` (diagramLayout, diagramColors, diagramQuickStyle)
    /// replaced by `xml`, its data naming the new definition, and laid out afresh: Word's cached drawing holds the old
    /// shapes and colours, so the data lets go of it. One undo step.
    static func replacePart(_ c: RichDocumentController, at index: Int, kind: String, _ xml: String,
                            properties: [String: String], relayout: Bool, label: String) -> Bool {
        guard let (image, path, model) = diagram(at: index, in: c.document),
              let rel = image.sourceRels.first(where: { $0.type.hasSuffix("/" + kind) && !$0.external }) else { return false }
        let part = DocxFormat._resolvePath("word", rel.target)
        guard c.document.keptParts[part].map({ String(decoding: $0, as: UTF8.self) }) != xml else { return false }
        for (k, v) in properties.sorted(by: { $0.key < $1.key }) { model.setDocProperty(k, v) }
        if relayout { model.dropPresentation() } else { model.dropDrawing() }
        // (The cached drawing part stays, for the relationship naming it; the data no longer names it, so Word lays the
        // diagram out afresh.)
        let changed: [(String, Data?)] = [(path, Data(model.xml.utf8)), (part, Data(xml.utf8))]
        return redraw(c, at: index, image, path, changed, label: label)
    }

    /// The node drawn under `point` (in points from the diagram's top left) in the diagram at paragraph `index`: the
    /// smallest node shape holding it, as Slides picks one (`SmartArtDoc.hits`). Read from Word's cached drawing, or from
    /// the diagram laid out afresh where it has none, the shapes the page shows either way.
    static func node(at point: Offset, index: Int, in document: RichDocument) -> String? {
        guard let (image, _, model) = diagram(at: index, in: document) else { return nil }
        func part(_ path: String?) -> XNode? { path.flatMap { document.keptParts[$0] }.flatMap(XNode.parse) }
        var tree: XNode? = nil
        if let drawing = part(drawingPart(image, model.xml))?.descendant("dsp:spTree") {
            func renamed(_ n: XNode) -> XNode {
                let c = XNode(name: n.name.hasPrefix("dsp:") ? "p:" + n.name.dropFirst(4) : n.name, attrs: n.attrs)
                c.text = n.text
                c.children = n.children.map(renamed)
                return c
            }
            tree = renamed(drawing)
        } else if let ids = image.sourceXML.flatMap({ XNode.parse(Data($0.utf8)) })?.descendant("dgm:relIds") {
            func rel(_ key: String) -> XNode? {
                part(ids[key].flatMap { k in image.sourceRels.first { $0.id == k && !$0.external } }.map { DocxFormat._resolvePath("word", $0.target) })
            }
            if let data = XNode.parse(Data(model.xml.utf8)), let layout = rel("r:lo") {
                tree = DiagramLayout.render(data: data, layout: layout, colors: rel("r:cs"), style: rel("r:qs"),
                                            frame: Rect.fromLTWH(0, 0, image.width, image.height), word: true)
            }
        }
        guard let tree else { return nil }
        return SmartArtDoc.hits(tree, model).filter { $0.rect.contains(point) }
            .min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?.point
    }

    /// The selected diagram, for the Text pane and the SmartArt Design tab: its paragraph's index.
    static func selected(in c: RichDocumentController) -> Int? {
        guard let i = c.selectedImageIndex, i < c.document.paragraphs.count, let image = c.document.paragraphs[i].image,
              dataPart(image) != nil else { return nil }
        return i
    }
}

/// Word's side of the SmartArt Text pane and Design tab: the diagram selected in a document.
final class WordSmartArtHost: SmartArtDesignHost {
    private let controller: () -> RichDocumentController
    init(_ controller: @escaping () -> RichDocumentController) { self.controller = controller }

    private var index: Int? { WordSmartArt.selected(in: controller()) }
    private var model: SmartArtData? { index.flatMap { WordSmartArt.diagram(at: $0, in: controller().document)?.model } }
    var smartArtNotifier: ChangeNotifier { controller() }
    var smartArtOutline: [SmartArtLine]? { model?.outline }
    var smartArtTheme: DeckTheme { DeckTheme() }
    var smartArtNode: String? {
        get { _node.flatMap { id in smartArtOutline?.contains { $0.id == id } == true ? id : nil } }
        set { _node = newValue }
    }
    private var _node: String? = nil

    @discardableResult func editSelectedSmartArt(coalesce key: String?, _ edit: (SmartArtData) -> Void) -> Bool {
        guard let i = index else { return false }
        return WordSmartArt.edit(controller(), at: i, coalesce: key, edit)
    }

    var smartArtColors: SmartArtCatalog.Colors? { model?.docProperty("csTypeId").flatMap { id in SmartArtCatalog.colors.first { $0.uniqueId == id } } }
    var smartArtStyle: SmartArtCatalog.Style? { model?.docProperty("qsTypeId").flatMap { id in SmartArtCatalog.styles.first { $0.uniqueId == id } } }
    var smartArtLayout: SmartArtCatalog.Layout? { model?.docProperty("loTypeId").flatMap { id in SmartArtCatalog.layouts.first { $0.uniqueId == id } } }

    private func replace(_ kind: String, _ xml: String, _ properties: [String: String], relayout: Bool = false, _ label: String) -> Bool {
        guard let i = index else { return false }
        return WordSmartArt.replacePart(controller(), at: i, kind: kind, xml, properties: properties, relayout: relayout, label: label)
    }
    @discardableResult func setSmartArtColors(_ colors: SmartArtCatalog.Colors) -> Bool {
        replace("diagramColors", SmartArtCatalog.colorsXML(colors), ["csTypeId": colors.uniqueId, "csCatId": colors.category], "Change Colors")
    }
    @discardableResult func setSmartArtStyle(_ style: SmartArtCatalog.Style) -> Bool {
        replace("diagramQuickStyle", SmartArtCatalog.styleXML(style), ["qsTypeId": style.uniqueId, "qsCatId": "simple"], "SmartArt Style")
    }
    @discardableResult func setSmartArtLayout(_ layout: SmartArtCatalog.Layout) -> Bool {
        replace("diagramLayout", SmartArtCatalog.layoutXML(layout), ["loTypeId": layout.uniqueId, "loCatId": layout.category], relayout: true, "Change Layout")
    }
    @discardableResult func smartArtAddShape(_ place: SmartArtAdd) -> Bool { SmartArtDesign.addShape(self, place) }
    @discardableResult func smartArtMove(_ move: SmartArtMove) -> Bool { SmartArtDesign.move(self, move) }
    func smartArtCanMove(_ move: SmartArtMove) -> Bool { SmartArtDesign.canMove(self, move) }
}
