#if !os(WASI)
import Foundation
import OfficeText

/// Pictures and captions (W-AGENT-1 task 7): Insert > Pictures from a file, and References > Insert Caption, through
/// the same controller calls as the ribbon.
extension AgentSession {
    static let objectOps: [Op] = [
        Op(name: "picture", args: "path, width?, height?, alt?",
           summary: "insert a PNG or JPEG file as its own paragraph at the cursor, sized as Insert > Pictures sizes it (96 dpi, at most the text width); width or height in points (one alone keeps the aspect); replies the picture's para",
           edits: true) { s, a in try s.picture(a) },
        Op(name: "caption", args: "title?, label?, place?, excludeLabel?",
           summary: "Insert Caption for the paragraph or table at the cursor (put it on the picture's para): label (default Figure), a numbered SEQ field, then title as typed (\": A cat\"); place below (default) or above",
           edits: true) { s, a in try s.caption(a) },
    ]

    func picture(_ a: Args) throws -> Reply {
        let path = try a.string("path")
        guard let data = FileManager.default.contents(atPath: path) else { throw Failure("cannot read \(path)") }
        guard let px = ImageAttachment.headerPixelSize(data) else { throw Failure("\(path) is not a PNG or JPEG") }
        var image = ImageAttachment.inserted(data: data, name: (path as NSString).lastPathComponent,
                                             pixelWidth: Double(px.width), pixelHeight: Double(px.height),
                                             maxWidth: pageSetup.contentWidth)
        let width = try a.optionalDouble("width"), height = try a.optionalDouble("height")
        for v in [width, height].compactMap({ $0 }) where !(v > 0 && v <= 1584) {
            throw Failure("width and height are points above 0 and at most 1584")
        }
        switch (width, height) {
        case let (w?, h?): image.width = w; image.height = h
        case let (w?, nil): image.height *= w / image.width; image.width = w
        case let (nil, h?): image.width *= h / image.height; image.height = h
        case (nil, nil): break
        }
        let alt = try a.optionalString("alt")
        controller.insertImage(image)
        guard let i = controller.document.paragraphs.firstIndex(where: { $0.image?.id == image.id }) else {
            throw Failure("the picture was not inserted")
        }
        if let alt { controller.setImageAltText(at: i, alt) }
        ownParagraph(i)
        controller.assignParagraphIDs()
        return ["para": Self.idString(controller.document.paragraphs[i].id), "width": image.width, "height": image.height]
    }

    /// An object op puts its object in a paragraph of its own: when that paragraph is an empty list item (the tail Enter
    /// left after a bullet), it leaves the list, and a list style with it, so the picture is not a bulleted one.
    /// The cursor stays where the insert left it.
    func ownParagraph(_ i: Int) {
        let c = controller
        let p = c.document.paragraphs[i]
        let listStyle = p.style.named.flatMap { c.document.styles[$0] }?.paragraph.list != nil
        guard p.style.list != nil || listStyle else { return }
        let keep = c.selection
        c.moveTo(RichPosition(paragraph: i, offset: 0), extend: false)
        if listStyle { c.setNamedStyle(RichNamedStyle.normalId) }
        if c.document.paragraphs[i].style.list != nil { c.applyParagraphStyle { $0.list = nil } }
        c.moveTo(keep.anchor, extend: false)
        c.moveTo(keep.focus, extend: true)
    }

    func caption(_ a: Args) throws -> Reply {
        let label = try a.optionalString("label") ?? "Figure"
        guard !label.isEmpty else { throw Failure("label is not empty (Figure, Table, Equation...)") }
        let place: RichDocumentController.CaptionPlace
        switch try a.optionalString("place") ?? "below" {
        case "below": place = .below
        case "above": place = .above
        default: throw Failure("place is below or above")
        }
        let excludeLabel = a["excludeLabel"] as? Bool == true
        let before = controller.document.paragraphs.count
        controller.insertCaption(label: label, title: try a.optionalString("title") ?? "", place: place, excludeLabel: excludeLabel)
        guard controller.document.paragraphs.count != before else { throw Failure("the caption was not inserted") }
        controller.assignParagraphIDs()
        let doc = controller.document
        let at = doc.clamped(controller.selection.focus).paragraph
        return ["para": Self.idString(doc.paragraphs[at].id), "text": doc.paragraphs[at].text]
    }
}
#endif
