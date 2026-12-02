// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The rich-text document model: paragraphs of character runs.
//
// This is the value half of the editing stack (docs/plans/office.md). It has
// no engine dependency at all — offsets are UTF-16 code units because that is
// what `TextPainter` speaks, but nothing here lays anything out — so it is
// unit-tested in the fast tier without a GPU. `RichDocumentController` owns
// the mutations, `RichLayout` the geometry, `RichEditable` the widget.
//
// Offsets are UTF-16 throughout. A caller that wants grapheme-aware motion
// (the caret must not land inside an emoji) goes through
// `RichParagraph.graphemeBefore/After`, which convert at the edge.

import Flutter
import FlutterSwiftBridge
import Foundation

// MARK: - Styles

/// Vertical position of a run: normal, superscript or subscript.
public enum ScriptPosition: Int, Hashable, Codable, Sendable {
    case normal
    case superscript
    case `subscript`
}

/// Character-level formatting. Every field is optional in the sense that
/// `nil`/`false` means "the document default" — the layout resolves those
/// against its `RichTextTheme`.
/// A footnote or endnote reference mark: the run it sits on shows the
/// note's number, and a save writes the reference back into the document's
/// kept notes part (`RichDocument.keptParts`), where the note's text lives.
public struct NoteReference: Hashable, Codable, Sendable {
    public enum Kind: Int, Hashable, Codable, Sendable { case footnote, endnote }
    public var kind: Kind
    /// The note's id in the file's footnotes/endnotes part.
    public var id: Int
    public init(kind: Kind, id: Int) { self.kind = kind; self.id = id }
}

/// A tracked change on a run: text someone inserted or deleted, shown
/// as Word shows it (underlined or struck through, in the reviewer's
/// colour) and saved back as the change it was.
/// A tracked FORMAT change on a run (Word's `w:rPrChange`): who changed
/// it, when, and the run properties it had before, kept as written so the
/// "Formatted:" balloon comes back (delins has thirty).
public struct FormatChange: Hashable, Codable, Sendable {
    public var author: String
    public var date: String
    public var oldRPrXML: String
    /// A paragraph change's current `w:pPr` (without the change itself) and its style's display name, which
    /// Word's "Formatted:" balloon words (style, line spacing, borders, shading) are read from.
    public var newPPrXML: String = ""
    public var styleName: String = ""
    /// A change made in the editor: the paragraph style before it, which the save writes as the old `w:pPr`
    /// (a file's change has `oldRPrXML` instead).
    public var previous: Previous? = nil
    /// What Reject puts back: the run's look (or the paragraph's formatting) before the change, as read from the
    /// file's old properties or kept by the editor. The save never writes it; nil leaves Reject only clearing the mark.
    public var restore: Previous? = nil
    public indirect enum Previous: Hashable, Codable, Sendable { case paragraph(RichParagraphStyle), run(CharStyle) }
    public init(author: String, date: String, oldRPrXML: String, newPPrXML: String = "", styleName: String = "", previous: Previous? = nil,
                restore: Previous? = nil) {
        self.author = author; self.date = date; self.oldRPrXML = oldRPrXML
        self.newPPrXML = newPPrXML; self.styleName = styleName; self.previous = previous; self.restore = restore
    }
}

public struct RevisionMark: Hashable, Codable, Sendable {
    public enum Kind: Int, Hashable, Codable, Sendable { case inserted, deleted }
    public var kind: Kind
    public var author: String
    public var date: String
    /// Moved text (Word's `w:moveTo`, an insertion, and `w:moveFrom`, a
    /// deletion): shown so in a print with markup, written back as the
    /// insertion or deletion it is.
    public var moved = false
    /// Changed twice, with a move: a deletion made in moved text's new
    /// place (the place still printed "Moved (insertion)"), or moved-away
    /// text that was itself an insertion (gone from a print, unremarked).
    public var nested = false
    /// The name of the move this text is one end of (`w:moveFromRangeStart`'s `w:name`), so a save pairs the two ends again.
    public var moveName = ""
    /// Which stretch of a paragraph a deletion is in, the stretches parted by comment references.
    public var segment = 0
    public init(kind: Kind, author: String = "", date: String = "", moved: Bool = false, nested: Bool = false, segment: Int = 0) {
        self.kind = kind; self.author = author; self.date = date; self.moved = moved; self.nested = nested; self.segment = segment
    }
}

/// The boolean switches of a `CharStyle`, as a set.
public struct CharSwitches: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let bold = CharSwitches(rawValue: 1)
    public static let italic = CharSwitches(rawValue: 2)
    public static let underline = CharSwitches(rawValue: 4)
    public static let strikethrough = CharSwitches(rawValue: 8)
    public static let caps = CharSwitches(rawValue: 16)
    public static let smallCaps = CharSwitches(rawValue: 32)
    public static let hidden = CharSwitches(rawValue: 64)
    /// The run says its colour is `auto`: the text colour, not the paragraph style's.
    public static let autoColor = CharSwitches(rawValue: 128)
}

/// A shadow cast by a run's letters (PowerPoint's `a:outerShdw` on a
/// run): its colour, where it falls in points, and how far it blurs.
public struct CharShadow: Hashable, Codable, Sendable {
    public var color: Color
    public var dx: Double
    public var dy: Double
    public var blur: Double
    /// A shape's shadow scaled alike both ways (`sx` = `sy`), about the
    /// point of the shape `anchor` names in fractions of its box (0, 0
    /// its top left; PowerPoint's `algn`). 1 for none; text ignores it.
    public var scale: Double = 1
    public var anchor = Offset(0.5, 0.5)
    /// A glow (`a:glow` on a run), not a shadow: `blur` is its radius, the colour spread all round the letters.
    public var glow = false
    /// A shadow cast on the ground (`sx` ≠ `sy`, or `kx`/`ky`): the letters
    /// scaled and skewed about `anchor` of the text's box — `sx`, `sy`, and
    /// the skews as tangents (`kx`, `ky`). Not a copy beside the letters:
    /// the layout leaves it to the slide painter.
    public var ground: [Double]? = nil
    public init(color: Color, dx: Double, dy: Double, blur: Double) {
        self.color = color; self.dx = dx; self.dy = dy; self.blur = blur
    }
}

/// Word's `w14:textFill` gradient: colours at fractions along a line at `angle` degrees (0 left to right, 90 top to bottom),
/// spread over each line's box (Word's print of lab wobart's style 6: the stops span the line's ascent to its descent).
public struct CharGradient: Hashable, Codable, Sendable {
    public var positions: [Double]
    public var colors: [Color]
    public var angle: Double
    public init(positions: [Double], colors: [Color], angle: Double) {
        self.positions = positions; self.colors = colors; self.angle = angle
    }
}

/// Word's `w14:reflection` on a run: the letters mirrored below their line, fading from `startAlpha` to `endAlpha` (opacities)
/// over `endPos` of the line's height, `dist` points below it, blurred by `blur` points. (Word's print of lab wobart's style 10.)
public struct CharReflection: Hashable, Codable, Sendable {
    public var startAlpha: Double
    public var endAlpha: Double
    public var endPos: Double
    public var dist: Double
    public var blur: Double
    public init(startAlpha: Double, endAlpha: Double, endPos: Double, dist: Double, blur: Double) {
        self.startAlpha = startAlpha; self.endAlpha = endAlpha; self.endPos = endPos; self.dist = dist; self.blur = blur
    }
}

public struct CharOutline: Hashable, Codable, Sendable {
    public var color: Color
    public var width: Double
    public init(color: Color, width: Double) { self.color = color; self.width = width }
}

public struct CharStyle: Hashable, Codable, Sendable {
    public var bold = false
    /// Bold that came from w:b with no w:bCs on the style or run that set it (a complex-script run does not take it).
    public var boldWithoutBCs = false
    /// The complex-script weight (w:bCs) a style or run set, kept apart from w:b so a later style that only turns w:b off does not undo it.
    public var bCsFromStyle: Bool? = nil
    public var italic = false
    public var underline = false
    /// Word's underline kind (`w:u w:val`: double, thick, dotted, wave...) when it is not plain single; nil for single.
    public var underlineKind: String? = nil
    /// The underline's own colour (`w:u w:color`, hex or "auto"); nil for the text's colour.
    public var underlineColor: String? = nil
    /// The theme attributes of that colour (`w:themeColor`, `w:themeTint`, `w:themeShade`), as the file wrote them.
    public var underlineThemeAttrs: String? = nil
    public var strikethrough = false
    /// Word's double strikethrough (`w:dstrike`); `strikethrough` is on with it.
    public var doubleStrike = false
    public var fontFamily: String? = nil
    /// In points, the unit documents are written in (11pt, not 14.67px).
    public var fontSize: Double? = nil
    public var color: Color? = nil
    /// The colour's theme attributes as the file wrote them: its six-digit hex, then ` w:themeColor=".."` (and tint/shade). Written back only while `color` still has that hex, so a colour the user changed loses them.
    public var colorTheme: String? = nil
    /// The theme-font attributes of `w:rFonts` as the file wrote them (` w:asciiTheme=".."` ...), behind the faces they resolved to when read (the four faces joined by `|`, then `#`). Written back only while those faces are unchanged: a face the user picked replaces the theme font.
    public var fontTheme: String? = nil
    /// The run properties (`w:rPr` children) exactly as the file wrote them, and a check of every other field of this look at that moment.
    /// A save writes them back while the look still matches, so a run the user did not touch keeps all its properties (theme fonts, effects,
    /// complex-script twins); any edit to the look makes the check fail and the properties are written from the fields as before.
    public var origRPr: String? = nil
    public var origCheck: Int = 0
    /// The file's run properties the fields cannot say (elements the writer would not produce for this look: `w:bCs`, `w:szCs`,
    /// effects, an auto colour...), in the file's form. After an edit the look is written from the fields and these go back beside them.
    public var origExtras: String? = nil
    public mutating func stampOriginal(_ xml: String, extras: String? = nil) {
        origRPr = nil; origCheck = 0; origExtras = nil
        let h = hashValue
        origRPr = xml; origCheck = h; origExtras = extras
    }
    /// The file's own run properties, when the look has not changed since the file was read.
    public var originalRPr: String? {
        guard let o = origRPr else { return nil }
        var c = self
        c.origRPr = nil; c.origCheck = 0; c.origExtras = nil
        return c.hashValue == origCheck ? o : nil
    }
    public var highlight: Color? = nil
    /// The text came from a `w:sym` in this font (its code points are the font's own, `00A3` as well as `F0A3`):
    /// saved back as `w:sym`, since as plain text it would print in the run's text font.
    public var symbolFont: String? = nil
    /// A `w:shd` the file wrote beside a `w:highlight` (the highlight draws over it), as written; saved after the highlight.
    public var shdUnderHighlight: String? = nil
    /// The highlight came from a `w:shd` (not `w:highlight`): its hex, `#`, then the element's other attributes as written (pattern, theme link).
    /// Written back as that `w:shd` while the highlight is still that colour.
    public var shdSource: String? = nil
    public var link: String? = nil
    /// The hyperlink's screen tip (Word's w:tooltip); only meaningful with a link.
    public var linkTip: String? = nil
    /// The HYPERLINK field instruction (as written) this run's text is the result of, and which field it is: the link is
    /// kept as the field on save, and is not drawn blue or underlined unless the run's own look says so.
    public var linkField: String? = nil
    public var linkFieldID = 0
    /// The link came from a file: the save adds no Hyperlink character style to its runs (the file's runs keep the look they had).
    public var linkKeepsLook = false
    /// The file's w:hyperlink carried w:history (a link made in the app gets it on save).
    public var linkHistory = false
    /// Slides: the action when the pointer passes over the text (`a:hlinkMouseOver`), kept like `link` (a URL, "slide:<part>",
    /// "action:<ppaction>"), and its screen tip.
    public var hoverLink: String? = nil
    public var hoverLinkTip: String? = nil
    public var script: ScriptPosition = .normal
    /// Slides fontAlgn t, ctr or b on a line that mixes faces or sizes: where this run's baseline stands below the line's top, and where the engine's own line puts it, in ems of the run's size (nil: the paragraph is moved as a whole).
    public var alignTop: Double? = nil
    public var alignNatural: Double? = nil
    /// Set on the run that is a footnote/endnote reference mark.
    public var note: NoteReference? = nil
    /// Set on a one-character run (U+FFFC) that is a picture inline with
    /// the text: the id of an entry in the paragraph's `inlineImages`.
    public var inlineImage: String? = nil
    /// Set on a run that is a tracked insertion or deletion.
    public var revision: RevisionMark? = nil
    /// A tracked change to this run's formatting, with what it was.
    public var formatChange: FormatChange? = nil
    /// Set on the first run after a comment reference whose own look was changed (a tracked change on
    /// the reference mark): what Word's balloon for it says, and who changed it.
    public var commentRefSaid: String? = nil
    public var commentRefAuthor: String = ""
    /// Switches this run turns OFF under a style that turns them on
    /// (Word's `w:b w:val="0"`): a false `bold` alone means "inherit".
    public var off: CharSwitches = []
    /// Word's All caps: the run's letters shown as capitals (the text
    /// itself keeps its case).
    public var caps = false
    /// Word's Small caps: lowercase letters shown as smaller capitals.
    public var smallCaps = false
    /// Word's hidden text (w:vanish): kept in the document, not shown or
    /// printed.
    public var hidden = false
    /// Set in a place Word's print clips away (a first line indented past its
    /// cell): the characters stay in the text layer, at full size and as good
    /// as clear, so the print holds them and nothing shows.
    public var unseen = false
    /// The run is a legacy form field's check box (FORMCHECKBOX), which
    /// Word prints as a drawn square; a "☐" typed, or a content control's,
    /// is a character there (LibreOffice's sdt-run-checkbox).
    public var formBox = false
    /// A legacy form field's settings (its begin `w:fldChar`'s `w:ffData`, kept whole as the file had it): written back
    /// with the field so its name, help text, default and the rest survive a save (W-RV-3). Set on a FORMCHECKBOX's glyph.
    public var formField: String? = nil
    /// A run holding only a middle dot (U+00B7). Word draws such a run in the
    /// ascii face, so it must stay a run of its own (normalize() would merge it).
    public var loneDot = false
    /// A run holding only a curly quote (U+2018/2019/201C/201D); Word draws it in Malgun Gothic when the run's face is Gulim, so it stays a run of its own.
    public var loneQuote = false
    /// Extra space between characters in points (Word's w:spacing on a
    /// run); negative condenses.
    public var letterSpacing: Double? = nil
    /// The run is set in a symbol face (PowerPoint's `a:sym`) whose glyphs were already mapped to Unicode: the layout takes the face's own advance.
    public var symbolFace: String? = nil
    /// Word's run-level right-to-left flag (w:rtl), which decides how
    /// neutral characters and digits sit in a right-to-left paragraph.
    public var rightToLeft = false
    /// The text's language (W-CH-5): Word's `w:lang w:val`, a BCP 47 tag such as "fr-FR"; nil inherits. Spelling checks
    /// the run in it.
    public var language: String? = nil
    /// Review > Language's "Do not check spelling or grammar" (`w:noProof`): spelling passes over the run.
    public var noProof = false
    /// Kerning from this size up, in points (Word's w:kern); nil for none.
    public var kerningFrom: Double? = nil
    /// Word's character scale (`w:w`): the letters set this much
    /// narrower or wider than drawn, their height as it was — a
    /// letterhead's name squeezed onto one line. 1 or nil for none.
    public var horizontalScale: Double? = nil
    /// Word's raised or lowered text (`w:position`): the baseline this
    /// many points up (negative: down), the line's height as it was.
    public var raised: Double? = nil
    /// The faces a file names for complex-script (Arabic, Hebrew) and
    /// East Asian characters when it names them (Word's w:cs and
    /// w:eastAsia font slots); nil means `fontFamily` serves them too.
    /// The size a file gives complex-script characters (`w:szCs`), in points,
    /// when a style or the run says: Persian text in lo tdf163575 is 12pt
    /// where its style's `w:sz` is 10.
    public var complexFontSize: Double? = nil
    /// A complex-script run that gave `w:sz` and no `w:szCs`: its size is the szCs its style or the defaults give.
    public var sizeFromStyleSzCs: Bool = false
    /// Hebrew letters split out of a run with neither `w:rtl` nor `w:cs`: Word sets them at `w:sz`, not `w:szCs`.
    public var plainSize: Bool = false
    /// The run carries `w:cs`: its text is drawn from the complex-script slot, szCs included, whatever the script.
    public var csFlagRun: Bool = false
    /// The id of the character style the run names (`w:rStyle`), written back first in the run's properties.
    public var styleId: String? = nil
    /// The run's text holds Arabic or Hebrew letters (set where the reader builds the run): Calibri, which has none, cannot be the face it is drawn in.
    public var csLetters: Bool = false
    public var complexFontFamily: String? = nil
    /// A paragraph mark flagged `w:cs` that gives no `w:sz`: its line is set at the complex-script size.
    public var csMark: Bool = false
    /// Set by the reader on runs after one that names Raavi as its Latin face: a Gurmukhi run with a Times New Roman complex face is then drawn in Raavi.
    public var gurmukhiRaavi: Bool = false
    public var eastAsiaFontFamily: String? = nil
    /// The face for the rest of the Latin range (`w:hAnsi`) when the file
    /// names another than `fontFamily` (its `w:ascii`), and `w:hint`:
    /// which face Word sets the characters both scripts claim — the
    /// curly quotes, dashes and ellipses of Chinese text — in.
    public var hAnsiFontFamily: String? = nil
    /// The file names `w:hAnsi` and it is the same face as `w:ascii` (so `hAnsiFontFamily` stays nil).
    public var hAnsiNamedAsAscii = false
    public var fontHint: String? = nil
    /// A shadow under the letters; nil for none.
    public var shadow: CharShadow? = nil
    /// An outline round the letters (PowerPoint's `a:ln` on a run): colour and width in points; nil for none.
    /// Drawn as a ring of the colour's copies behind the letters.
    public var outline: CharOutline? = nil
    /// Word's `w14:textOutline` (colour, width in points) and `w14:textFill` noFill: with no fill the letters print as hollow outlines.
    public var textLine: CharOutline? = nil
    public var noFill = false
    /// Word's `w14:textFill` gradient, painted over the letters' own colour (its colour a quarter of the way along); nil for none.
    public var textGradient: CharGradient? = nil
    /// Word's `w14:reflection`; nil for none.
    public var reflection: CharReflection? = nil
    /// Word's `w14:glow` when the run has a `w14:shadow` as well (`shadow` holds one effect; a glow alone is `shadow` with `glow` set): the
    /// glow drawn beside it. nil for none.
    public var textGlow: CharShadow? = nil
    /// Run properties the editor does not draw by, as the file wrote
    /// them (`w:w` character scale, `w:position`, `w:bdr`, `w:lang`,
    /// `w:em`, `w:fitText`, `w:snapToGrid`): written back with the run.
    public var keptXML: String? = nil
    /// Ids of the comments whose ranges cover this run (the comments
    /// themselves live in the kept `word/comments.xml`).
    public var comments: [String] = []
    /// The instruction of the field this text is the shown result of
    /// (`PAGEREF _Toc123 \h`): written back as the field, so Word can
    /// still bring a contents page's numbers up to date.
    public var field: String? = nil
    /// A live field kept for DOCX save without evaluating it in layout.
    /// Separate from `field`, which drives page-number substitution.
    public var preservedField: String? = nil
    /// The kept field's lock/dirty flags, independent of run formatting.
    public var preservedFieldProperties: [String: String] = [:]
    /// Ruby set over this run's text (Word's `w:ruby`: furigana over
    /// kanji); nil for none.
    public var ruby: RubyText? = nil
    /// A second character drawn over this run's ring (Word's `eq \o\ac(○,예)`): its text and size in points; takes no width.
    public var overlay: String? = nil
    public var overlaySize: Double = 0
    /// Word's `w:em` (emphasis marks): "dot", "comma", "circle" (over the
    /// text) or "underDot" (under it); nil for none.
    public var emphasis: String? = nil
    /// Set on the first run of a field's result whose field code was
    /// reformatted under change tracking: Word's markup shows "Field Code
    /// Changed" there. Read, not written back.
    public var fieldCodeChanged = false
    /// Which field's shown result this run is, numbered through the
    /// document (0 for none): Word's markup ends a "Formatted:" stretch
    /// at a field's ends. Read, not written back.
    public var fieldResult = 0
    /// Set on the "{ instruction }" text that stands in for a field's result while its code is shown (Shift+F9 / Alt+F9):
    /// which field it is, so hiding the code puts the result back with the instruction as edited. Never written to a file.
    public var fieldCodeID = 0

    public init(bold: Bool = false, italic: Bool = false, underline: Bool = false,
                strikethrough: Bool = false, fontFamily: String? = nil,
                fontSize: Double? = nil, color: Color? = nil, highlight: Color? = nil,
                link: String? = nil, script: ScriptPosition = .normal, note: NoteReference? = nil,
                letterSpacing: Double? = nil, caps: Bool = false) {
        self.caps = caps
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.color = color
        self.highlight = highlight
        self.link = link
        self.script = script
        self.note = note
        self.letterSpacing = letterSpacing
    }

    public static let plain = CharStyle()
}

/// Ruby over a run of text (Word's `w:ruby`): the small text set above
/// the base — a reading over kanji — at `size` points, its baseline
/// `raise` points over the base's. `group` tells one ruby from the next
/// that says the same (runs of one ruby are one base); `xml` is the
/// file's `w:rubyPr` and `w:rt`, written back as they were.
public struct RubyText: Hashable, Codable, Sendable {
    public var text: String
    public var size: Double
    public var raise: Double
    /// Word's `w:rubyAlign` ("distributeSpace", "center", …); nil for its default.
    public var align: String?
    public var group: Int
    public var xml: String

    public init(text: String, size: Double, raise: Double, align: String? = nil, group: Int = 0, xml: String = "") {
        self.text = text
        self.size = size
        self.raise = raise
        self.align = align
        self.group = group
        self.xml = xml
    }
}

public enum ParagraphAlignment: Int, Hashable, Codable, Sendable {
    case left
    case center
    case right
    case justify
}

public enum ListKind: Int, Hashable, Codable, Sendable {
    case bullet
    case numbered
}

/// One edge of a paragraph border: a line of `width` points in `color`
/// (nil for the text colour), `space` points away from the text.
public struct BorderLine: Hashable, Codable, Sendable {
    public var width: Double
    public var color: Color?
    public var space: Double
    /// Word's line style when it is not a single line ("double",
    /// "thinThickSmallGap", …): drawn as a single line here, written back
    /// by name — the thick-and-thin red rule under an official letterhead.
    public var style: String? = nil
    public init(width: Double = 0.75, color: Color? = nil, space: Double = 1) {
        self.width = width
        self.color = color
        self.space = space
    }
}

/// A header or footer part kept as the file had it (see
/// `RichDocument.keptHeaderFooters`).
public struct KeptHeaderFooter: Hashable, Codable, Sendable {
    public enum Kind: Int, Hashable, Codable, Sendable { case header, footer }
    public var kind: Kind
    /// Word's type: "default", "first" or "even".
    public var type: String
    /// The package path of the part, a key of `keptParts`.
    public var part: String
    /// Its text as read, with the page fields as placeholders.
    public var text: String
    public init(kind: Kind, type: String, part: String, text: String) {
        self.kind = kind; self.type = type; self.part = part; self.text = text
    }
}

/// Where an anchored object floats (`ImageAttachment.float`): its
/// offsets in points from what Word measures them from ("column",
/// "margin", "page", "paragraph", "line"…), or an alignment in place of
/// an offset ("left", "center", "right"; "top", "bottom"), and whether
/// the text keeps clear above and below it (`wp:wrapTopAndBottom`).
public struct WrapPoint: Hashable, Codable, Sendable { public var x: Double, y: Double; public init(x: Double, y: Double) { self.x = x; self.y = y } }

public struct ImageFloat: Hashable, Codable, Sendable {
    /// The anchor says `layoutInCell="0"`: it is not laid out in its table cell.
    public var leavesCell = false
    public var x: Double = 0
    public var y: Double = 0
    public var horizontalFrom = "column"
    public var verticalFrom = "paragraph"
    public var horizontalAlign: String? = nil
    public var verticalAlign: String? = nil
    public var takesRoom = false
    /// A table nested in a cell and floating that is placed against the
    /// text (`w:vertAnchor="text"`), not the page: only that one is as
    /// tall in its row as it lays out (see the row's height).
    public var againstText = false
    /// A table nested in a cell and floating that is placed against the
    /// page or its margin (`w:vertAnchor`): Word stands it its `tblpY`
    /// down from the cell's top, not from the paragraph that holds its anchor
    /// (lo-5c5eb1f7's calculator, 151pt under its row's top).
    public var fromCellTop = false
    /// A nested table floating against the "margin" (`w:horzAnchor`) stands
    /// from its cell's text edge, not the cell's own (lab `tf`'s page anchor
    /// is the cell edge; lo-1960d9df's margin anchor is 6.8pt inside it).
    public var fromCellText = false
    /// Placed against the page or its margin with the text above and
    /// below it (`takesRoom` as the file has it): a band of its page the
    /// text keeps off, wherever on the page its anchor is — laid out and
    /// drawn as a free float, `takesRoom` false.
    public var bandsPage = false
    /// Text wraps round it (Word's square, tight and through wrapping):
    /// the lines beside it are shorter, or start under it.
    public var wraps = false
    /// … on which side (`wrapText` of `wp:wrapSquare`/`Tight`/`Through`,
    /// VML's `w10:wrap side`): "left" or "right" alone, "largest" for the side
    /// with more room, or nil for both.
    public var wrapSide: String? = nil
    /// How far its drawn effects reach below its box (`wp:effectExtent`'s
    /// `b`, points): its outline's and shadow's share of the room Word
    /// gives it.
    public var effectBottom = 0.0
    /// How far its effects reach above its box (`wp:effectExtent`'s `t`, points).
    public var effectTop = 0.0
    /// Set for a VML straight line (`v:line`) given by its end points: the only float whose own `y` and height stand its line down.
    public var fromVMLLine = false
    /// What `wp:effectExtent` adds on the left and right (points): Word centres a box aligned "center" with these counted, so its box stands
    /// (left - right) / 2 from the middle (lab tbx1: r 2.25 pt moves a 504.8 pt box 1.1 pt left; l = r does not move it).
    public var effectLeft = 0.0
    public var effectRight = 0.0
    var effectCentreShift: Double { (effectLeft - effectRight) / 2 }
    /// A tight wrap's polygon that starts narrow at the top and reaches its full width within the
    /// first few points (points): the lines over that stretch keep the full width.
    public var wrapTopSkip = 0.0
    /// The wrap is tight or through (not square): lab anch.
    public var wrapsTight = false
    /// A tight wrap's polygon reaches this share of the picture's width at its right (1 when it fills the box).
    public var wrapReach = 1.0
    /// A tight wrap's polygon ends this share of the picture's height down (1 when it reaches the box's foot): sa1 2303e6f9, 21441 of 21600.
    public var wrapBottomShare = 1.0
    /// A tight wrap's polygon as shares of the picture's width and height (x, y), in the file's order: a line is held in by the
    /// polygon's reach over the strip it covers, not by the box (sa1 5e813226: "2017-2021" at 208.01 in Word's print).
    public var wrapPolygon: [WrapPoint] = []
    /// How far text keeps from its top and its foot where it wraps round
    /// it (`wp:anchor`'s `distT`/`distB`, VML's `mso-wrap-distance-top`
    /// and `-bottom`), in points.
    public var distanceTop = 0.0
    public var distanceBottom = 0.0
    /// … and from its sides (`distL`, `distR`), where the file says: nil for
    /// the nine points the layout assumes.
    public var distanceLeft: Double? = nil
    public var distanceRight: Double? = nil
    /// A height that is a share of the page's or its margins' height
    /// (`wp14:sizeRelV`'s `pctHeight`, as a fraction), measured from
    /// `heightFrom` ("page" or "margin"): the box and its effects take
    /// that share, in place of the file's fixed extent.
    public var heightShare: Double? = nil
    public var heightFrom = "margin"
    public init() {}
}

/// A text box's contents (`ImageAttachment.textBox`): its paragraphs,
/// and how far inside the box's edges they are set, in points.
public struct RichTextBox: Hashable, Codable, Sendable {
    public var paragraphs: [RichParagraph]
    public var insetLeft = 7.2
    public var insetTop = 3.6
    public var insetRight = 7.2
    public var insetBottom = 3.6
    /// The box takes its text's width (`wrap="none"` with `spAutoFit`,
    /// or VML's `mso-wrap-style:none` with `mso-fit-shape-to-text`):
    /// Word shrinks it to the text before it places it.
    public var fitsText = false
    /// DrawingML `wrap="none"` without `spAutoFit`: the box keeps its size and its text stays on its lines, past the box's edge.
    public var noWrap = false
    /// False where another painter draws the text (a warped WordArt box's bent letters): the box still takes its text's size.
    public var drawsText = true
    /// The box takes its text's height (VML's `mso-fit-shape-to-text`
    /// without `mso-wrap-style:none`): in the line, it is as tall as its
    /// text and insets, whatever its own height says.
    public var fitsHeight = false
    /// … and is sized once, on the first page its header or footer is on
    /// (lab `ftD`, DrawingML; lab `vf`, VML alike).
    public var fitsOnce = false
    /// … and is DrawingML's (`wps:bodyPr`), not VML's: an em dash its
    /// text says is Latin (`w:hint` "default") is then set as Latin when
    /// the box is fitted, where a VML box's is not.
    public var fitsAsDrawing = false
    /// DrawingML's explicit `noAutofit`: the saved frame is fixed.
    /// Used to retain an overflowing first-line indent at its stated
    /// position and clip that corrected line to the frame.
    public var hasFixedFrame = false
    /// The tables among `paragraphs` (their cells' `CellRef.table`), with
    /// their looks and grids: a table nested in a cell is read as a box
    /// of its own, laid out as a document is.
    public var tableStyles: [String: TableStyle] = [:]
    public var tableColumns: [String: [Double]] = [:]
    /// The box is as tall as what is in it lays out (a nested table),
    /// not as `ImageAttachment.height` says.
    public var growsToFit = false
    /// A header's or footer's wrapping box with `spAutoFit` (width kept): Word makes it
    /// as tall as its text, whatever extent the file states.
    public var autoHeight = false
    /// The boxes after the first in a group of them (`wpg:wgp`): where
    /// each one's paragraphs start in `paragraphs`, and its place in the
    /// group in points — its top, its height, and whether its text
    /// stands at its foot (`anchor="b"`) or in its middle (`anchor="ctr"`).
    public struct Part: Hashable, Codable, Sendable {
        public var first: Int
        public var top: Double
        public var height: Double
        public var atFoot: Bool
        public var inMiddle = false
        /// The box's own turn in degrees clockwise, about its centre
        /// (`pivotX`, `pivotY`: points from the group's text origin).
        public var rotation = 0.0
        public var pivotX = 0.0
        public var pivotY = 0.0
        /// The box grows to hold its text (`a:spAutoFit`): its text is not cut at its foot.
        public var growsToText: Bool? = nil
        public init(first: Int, top: Double, height: Double, atFoot: Bool, inMiddle: Bool = false) {
            self.first = first; self.top = top; self.height = height; self.atFoot = atFoot; self.inMiddle = inMiddle
        }
    }
    public var parts: [Part] = []
    /// Where the text of a box with a fixed frame stands in it, when not at
    /// its top (`wps:bodyPr anchor`): "ctr" in its middle, "b" at its foot.
    public var anchor: String? = nil
    /// Which way the box's text runs (`wps:bodyPr vert`): across, or
    /// turned a quarter — `vert270` reads up from the box's foot, its
    /// lines stacking rightwards from its left; `vert` reads down from
    /// its top, stacking leftwards from its right. Turned, its lines are
    /// as long as the box is tall.
    public var textDirection: CellRef.CellTextDirection = .horizontal
    /// East Asian vertical writing (`eaVert`): the text runs down as
    /// `vert` does, but an ideograph stands upright in it — as a cell's
    /// `uprightIdeographs`.
    public var uprightIdeographs = false
    /// The shape's own turn in degrees clockwise (`a:xfrm rot` / 60000): its text turns with it.
    public var shapeRotation: Double = 0
    public init(paragraphs: [RichParagraph]) { self.paragraphs = paragraphs }
}

/// Where a framed paragraph (`w:framePr`) is set: its offsets in points
/// from what it is anchored to ("text", "margin" or "page"), or an
/// alignment in place of one ("center", "right"; "top", "bottom"), and
/// its width where it states one.
public struct ParagraphFrame: Hashable, Codable, Sendable {
    public var x: Double = 0
    public var y: Double = 0
    public var width: Double? = nil
    public var horizontalAnchor = "text"
    public var verticalAnchor = "text"
    public var horizontalAlign: String? = nil
    public var verticalAlign: String? = nil
    /// The frame's stated height (points): what a vertical alignment on the
    /// margins sets it by.
    public var height: Double? = nil
    public init() {}
}

/// A header or footer as the paragraphs the file wrote (with the
/// tables and pictures among them), for the layout to set on each page:
/// `kind` and `type` as `KeptHeaderFooter`'s. A run whose `field` is
/// PAGE or NUMPAGES shows that page's number, or the count. `section`
/// is the section whose pages it is for, counted as the layout counts
/// them (a paragraph that carries a `sectionPage` ends one) — what a
/// section does not name it has from the one before, type by type —
/// or nil for every page of the document.
public struct RichHeaderFooter: Hashable, Codable, Sendable {
    public var kind: KeptHeaderFooter.Kind
    public var type: String
    public var paragraphs: [RichParagraph]
    public var section: Int?
    /// Set when the editor wrote these paragraphs (W-HF-1): the save writes a part from them
    /// rather than keeping the file's own.
    public var edited: Bool? = nil
    public init(kind: KeptHeaderFooter.Kind, type: String, paragraphs: [RichParagraph], section: Int? = nil) {
        self.kind = kind; self.type = type; self.paragraphs = paragraphs; self.section = section
    }
}

/// A table nested in a cell, kept as the file wrote it (see
/// `RichDocument.keptTables`): the editor shows its text flattened into
/// the cell; the save writes this markup back while that text stands.
public struct KeptTable: Hashable, Codable, Sendable {
    public var xml: String
    public var rels: [KeptRel]
    /// The flattened paragraphs' texts as read, in order.
    public var texts: [String]
    public init(xml: String, rels: [KeptRel], texts: [String]) {
        self.xml = xml; self.rels = rels; self.texts = texts
    }
}

/// A tab stop: `position` points from the paragraph's left edge.
public struct TabStop: Hashable, Codable, Sendable {
    public enum Alignment: Int, Hashable, Codable, Sendable { case left, center, right, decimal }
    public var position: Double
    public var alignment: Alignment
    /// The fill before the tab ("dot" in a table of contents) and Word's
    /// own kind where `alignment` only stands in for it ("num", "bar"):
    /// not drawn here, written back.
    public var leader: String? = nil
    public var rawKind: String? = nil
    public init(position: Double, alignment: Alignment = .left) {
        self.position = position
        self.alignment = alignment
    }
}

/// A paragraph's borders, each edge its own line or none.
public struct ParagraphBorders: Hashable, Codable, Sendable {
    public var top: BorderLine? = nil
    public var bottom: BorderLine? = nil
    public var left: BorderLine? = nil
    public var right: BorderLine? = nil
    /// The line between two joined paragraphs of one box (`w:between`, Word's Inside border).
    public var between: BorderLine? = nil
    public init(top: BorderLine? = nil, bottom: BorderLine? = nil, left: BorderLine? = nil, right: BorderLine? = nil, between: BorderLine? = nil) {
        self.between = between
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }
    public var isEmpty: Bool { top == nil && bottom == nil && left == nil && right == nil && between == nil }
}

/// Paragraph-level formatting. Lengths are in points.
public struct RichParagraphStyle: Hashable, Codable, Sendable {
    public var alignment: ParagraphAlignment = .left
    public var indentLeft: Double = 0
    public var indentRight: Double = 0
    /// Points. A paragraph read from an invisible wrapper table whose stated width passes the column: the room its text has
    /// (Word lays the wrapper at that width, past the margin: ebb4a037's 521pt table in a 451pt column).
    public var wrapperRoom: Double?
    /// Points. A paragraph read from an invisible wrapper table of a fixed width: where its text ends, counted from the margin
    /// (the table's indent, its width, less both cell margins: Word's labs nestwrap and nestwrap2, Latin and CJK alike).
    public var wrapperRight: Double?
    /// Points. For a paragraph in a table nested in a table cell (flattened
    /// into the cell): the top margins and top lines of the nested cells it
    /// stands in, outer ones too, which began on an earlier paragraph. Where
    /// the row parts over a page, Word sets the part that goes over under
    /// them again, as under the row's own cell margin: lo-c7082c66's middle
    /// table, a cell of 5.65pt top margin in a cell of the same, opens
    /// page 2 12.3pt down, twice the room one cell takes.
    public var nestedTopRepeat: Double = 0
    /// A table floating in a cell, centred (`w:tblpXSpec` center), read as paragraphs of the cell: its indent is already the middle
    /// of the cell, and a nested cell's left margin is not added to it.
    public var centredFloat = false
    /// The paragraph a centred float in a cell is anchored to, the first after it: Word sets it beside the float's last part and gives
    /// it no height of its own (lo-c7082c66's "End of inner table", on page 4's first line at x 48; the lines after it follow the float).
    public var besideFloat = false
    /// Points. The same for the room under: the bottom margins and bottom lines
    /// of the nested cells the paragraph stands in and that go on past it. A
    /// part of the row that ends a page keeps that room clear of the foot, as
    /// of the row's own cell margin.
    public var nestedBottomRepeat: Double = 0
    /// Where a group's text boxes are set in one text (`RichTextBox.parts`),
    /// the right inset of the box this paragraph stands in, in points —
    /// its indents hold its box's place and both insets. nil elsewhere.
    public var boxInsetRight: Double? = nil
    public var firstLineIndent: Double = 0
    /// Points. What the paragraph says, and what the layout draws: 0 is
    /// no space, not "the default" — a file's Heading 1 that says 0 after
    /// gets 0 after. The defaults are Word's Normal (8pt after, 1.08
    /// lines); readers fill in what the file's own defaults say.
    public var spaceBefore: Double = 0
    public var spaceAfter: Double = 8
    /// Word's "auto" spacing (w:beforeAutospacing/w:afterAutospacing,
    /// HTML's paragraph gap): 14pt, none between items of one list; the
    /// stated `spaceBefore`/`spaceAfter` is then ignored.
    public var spaceBeforeAuto = false
    public var spaceAfterAuto = false
    /// Multiple of the font's natural line height (1.0 = single).
    public var lineSpacing: Double = 1.08
    /// Slides: no spacing is said for the paragraph anywhere (its
    /// single is the format's default, not a stated 100%), which a
    /// shrink-to-fit's reduction treats otherwise (`RichTextTheme
    /// .baselineShift`). False — Word's — for every paragraph.
    public var lineSpacingUnstated = false
    /// Slides: the face the paragraph's end mark names when it is not the last run's. PowerPoint counts it in the depth of the line that ends the paragraph.
    public var endMarkFace: String? = nil
    /// The end mark came from the last run's Latin face (no endParaRPr): it raises the last line alone, the lines before it do not share its split.
    public var endMarkLastOnly = false
    /// Slides table cells: the share of the line below the baseline (Windows descent over ascent plus descent) of the face with the most of it, the biggest run's or the end mark's (lab tbl-rows3: it sets the first-line loss of a percent line spacing above 100%).
    public var cellDescentShare: Double? = nil
    /// Slides table cells: fontAlgn ctr takes the full m x 1.2 x size first line, no trim (lab tblrow2).
    public var cellFullFirstLine = false
    /// Slides table cells: how far, in ems of the font size, fontAlgn t, ctr or b moves the first baseline from where the default puts it (lab tbl-rows7).
    public var cellFontAlignDrop: Double? = nil
    /// Slides fontAlgn t, ctr or b on a paragraph whose runs differ in face or size: each run is set on its own baseline (`CharStyle.alignTop`).
    public var alignPerRun = false
    /// Exact line height in points ("exactly 20 pt"), which then wins over
    /// `lineSpacing`; nil for a multiple.
    public var lineHeightPoints: Double? = nil
    /// With `lineHeightPoints`: a minimum ("at least 20 pt") rather than
    /// an exact height — a taller font still gets its own line.
    public var lineHeightIsMinimum = false
    /// Word's `w:noExtraLineSpacing`: the text of an exact line stands at
    /// its face's own ascent (never below the line's foot), not at four
    /// fifths of the line.
    public var exactBaselineAtAscent = false
    /// Word's line spacing of no lines (`w:line="0"`, a multiple): the
    /// paragraph takes its spacing before and after and no line, and
    /// what text it has is not shown — a footer's last empty paragraph,
    /// written so by converters to take no room.
    public var lineCollapsed = false
    /// The empty paragraph that ends a cell right under a table nested
    /// in it, which Word sets at half a point whatever its mark says
    /// (drawing.docx: five such marks of 8.5pt, five lines of 0.48pt in
    /// Word's print). Read from the file's shape, not written back.
    public var markUnderNestedTable = false
    /// Points: the room a page's frame — a one-cell table read as the
    /// body (Word's invisible wrapper) — keeps inside each page it goes on
    /// to, over the text and under it: its cell's top and bottom margin
    /// and twice its cell spacing. Set on each of its paragraphs.
    public var frameInsetTop = 0.0
    public var frameInsetBottom = 0.0
    /// Points: a table row flattened into paragraphs (a narrow floating
    /// table in a cell, whose rows Word parts across pages) is at least
    /// this tall, counted over this paragraph and the `blockParagraphs - 1`
    /// before it; the layout gives the last the room that is missing as
    /// space after. Set on the row's last paragraph.
    public var blockMinHeight: Double? = nil
    public var blockParagraphs = 1
    public var list: ListKind? = nil
    public var listLevel: Int = 0
    /// The glyph this bulleted paragraph shows, when the file names one
    /// (PowerPoint's `buChar`); nil for the list's or the level's own.
    public var bulletText: String? = nil
    /// The marker's own colour and size as a share of the text's
    /// (PowerPoint's `buClr`, `buSzPct`); nil follows the text.
    public var bulletColor: Color? = nil
    public var bulletScale: Double? = nil
    /// The face the marker is set in (PowerPoint's `buFont`); nil is the
    /// text's. Arial's bullet is two thirds the width of Calibri's.
    public var bulletFontFamily: String? = nil
    /// How a bullet that stands in for a symbol face's is drawn — its
    /// face and how much larger than its size — where the stand-in's
    /// glyph is not the symbol's size: Wingdings' round bullet is 0.565
    /// of an em, the "●" drawn for it 0.46 in Carlito. Drawing only:
    /// `bulletFontFamily` and `bulletScale` stay the file's.
    public var bulletStandInFamily: String? = nil
    public var bulletStandInScale: Double? = nil
    /// How far the stand-in glyph stands above the baseline, in em of the marker (a glyph the stand-in draws lower than the face does).
    public var bulletStandInRaise: Double? = nil
    /// A symbol-face bullet drawn as our own shape from the face's measured
    /// ink box (metrics only, no outlines): kind (0 round, 1 square, 2 diamond),
    /// then x0, y0, x1, y1 in ems, y up from the baseline.
    public var bulletInk: [Double]? = nil
    /// A picture bullet (PowerPoint's `buBlip`): drawn by the slide in the
    /// bullet's place, the marker itself left empty.
    public var bulletPicture: ImageAttachment? = nil
    /// Which list this paragraph belongs to, for numbering: Word's numId.
    /// Items of one id number on across other paragraphs; nil items number
    /// as a run, restarting after an interruption.
    public var listId: String? = nil
    /// The paragraph says "no numbering" (numPr numId 0) over a style that numbers: kept so a save says it again.
    public var numberingOff = false
    /// A list paragraph's OWN left indent, in points, when it states one:
    /// direct formatting that overrides its level's (`ListLevelFormat.
    /// indentLeft`). nil is the level's. bug65649's appendix says left 0
    /// under levels indented 6186 twips, and lost it, so every numbered
    /// clause started two-thirds of the way across the page.
    public var listIndentLeft: Double? = nil
    /// The paragraph mark is hidden text (w:vanish on w:pPr/w:rPr). With
    /// every run hidden too, Word shows nothing of the paragraph, borders
    /// included; without the mark's flag the line stays, empty, with its
    /// rules (bug59058's "Bottom of Form" paragraphs).
    public var markHidden = false
    /// A heading saved folded shut (`w15:collapsed`): Word's print leaves out
    /// every paragraph after it up to the next of its outline level or higher
    /// (xd 8e81b68d's four folded Heading 4s, dx4j-d5b6ee0cfa case 58).
    public var collapsed = false
    /// Under such a heading: laid out as nothing. Read, not saved.
    public var foldedAway = false
    /// That hidden mark is a style separator (`w:specVanish` too): the
    /// paragraph it runs on into keeps the first's properties; a plain
    /// hidden mark leaves the joined paragraph the second's.
    public var markSpecVanish = false
    /// The paragraph's own properties, not its style's, turn the
    /// document grid off (`w:snapToGrid` 0 on its `w:pPr`): Word then
    /// keeps its Latin text on the character grid all the same.
    public var ownGridOff = false
    /// The HTML block this paragraph came from (Word's `w:divId`, an
    /// entry of the kept web settings part): Word spaces the paragraph by
    /// that block's margins, so the reference goes back with the part.
    public var divId: String? = nil
    /// East Asian typography the editor does not lay out by, as the file
    /// (and the styles under the paragraph) stated it, by Word's name:
    /// the switches `w:snapToGrid`, `w:kinsoku`, `w:wordWrap`,
    /// `w:overflowPunct`, `w:topLinePunct`, `w:autoSpaceDE`,
    /// `w:autoSpaceDN`, `w:adjustRightInd` ("1"/"0"), `w:textAlignment`,
    /// and the measures in character and line units that override the
    /// point ones (`w:firstLineChars`, `w:leftChars`, `w:beforeLines`, …).
    /// A Chinese document is set on a line grid with these; written back
    /// on every paragraph so Word sets the copy the same way.
    public var eastAsian: [String: String] = [:]
    /// The paragraph mark's own run properties as the file had them
    /// (w:pPr/w:rPr), written back on every paragraph that had any: Word
    /// formats a list paragraph's NUMBER with them (bug65649's bold "1."
    /// came back small and plain), and sizes a last line by them.
    public var mark: CharStyle? = nil
    /// A list paragraph's own first-line indent, in points, when it states
    /// one (negative hangs): direct formatting above its level's hanging,
    /// zero included. nil is the level's.
    public var listFirstLine: Double? = nil
    /// 1...6 for a heading, nil for body text. The outline level is what
    /// `.docx`, RTF and Markdown all carry; the look comes from the
    /// document's style sheet ("Heading1"...) when it has that entry.
    public var heading: Int? = nil
    /// A named style other than a heading: "Title", "Quote", ... — an id in
    /// the document's `RichStyleSheet`. Applying one copies its paragraph
    /// props here and the layout takes its character defaults from the
    /// sheet, under any direct formatting.
    public var named: String? = nil
    public var pageBreakBefore = false
    /// W-FD-2: the paragraph opens a table of contents field (the instruction, `TOC \o "1-3" \h`); its entries are the
    /// paragraphs up to the one that `contentsEnd` closes. Written back as the field so Word can update it.
    public var contentsStart: String? = nil
    public var contentsEnd = false
    /// The page break is a break character at the paragraph's start
    /// (Word's `w:br w:type="page"` in its first run), not the paragraph
    /// property: laid out the same here, written back as it was — Word
    /// places the text after one differently by the paragraph's spacing.
    public var pageBreakInline = false
    /// The paragraph opens with a line break that clears the floats (`w:br w:clear`), right after
    /// a table floating over the text: the text stands under the table, not in the room beside it.
    public var clearsFloat = false
    /// The paragraph's first line holds only anchored objects and ends in a line break that clears
    /// (`w:br w:clear="all"`): the text after it stands under the objects. (Word's print of xd 07356df9:
    /// "Source" under its figure, not in the room beside it.)
    public var clearsFirstLine = false
    /// A page break character opened this paragraph in a table cell, where
    /// Word sets no break (the reader drops it) but, from 2013's layout,
    /// takes the paragraph's space before off: zh-ab9cbe66.
    public var cellBreakOpens = false
    /// Where (UTF-16 offsets in the text) the file had page-break characters in a table cell, where Word sets none and the
    /// reader draws none; kept so a save writes them back.
    public var cellBreaks: [Int] = []
    /// That break character is a COLUMN break (`w:br w:type="column"`):
    /// a new page here, where a page is one column, and written back as
    /// the column break it was.
    public var columnBreak = false
    /// The run properties that break character was written with, as the
    /// file had them: Word measures an indent counted in characters by
    /// the paragraph's first run, and the break is it.
    public var breakRunPropertiesXML: String? = nil
    /// The page break is a break character ENDING the paragraph before
    /// (a paragraph that is only the break, most often): written back
    /// there — Word drops the space before a paragraph that follows a
    /// break character, and keeps it under "page break before".
    public var breakEndsPrevious = false
    /// The paragraph is the MARK of one that ended in its page break (a
    /// file with `w:splitPgBreakAndParaMark`): the same paragraph's last
    /// line on the new page, which keeps the space before.
    public var markFollowsBreak = false
    /// A page break that ended the paragraph holding a continuous section's
    /// mark, which Word for Windows does not keep: the mark then keeps its line.
    public var ignoredSectionPageBreak = false
    /// The paragraph is the rest of one a break character split (its
    /// `w:p` went on past a `w:br w:type="page"`): its first line is no
    /// first line, and takes no first-line indent.
    public var continuesParagraph = false
    /// The paragraph opens with its own page break right after a
    /// paragraph that ended with one: two breaks, and the page between
    /// them stands blank (its start before the break is all it holds).
    public var pageBreakTwice = false
    /// Word's pagination hints, kept through a save (the layout paginates
    /// its own way): keep with next, keep lines together, widow control.
    public var keepNext = false
    public var keepLines = false
    public var widowControl = true
    /// Lines around the paragraph (Word's paragraph borders); nil for none.
    public var borders: ParagraphBorders? = nil
    /// The paragraph (or its style) carries a `w:pBdr` element, even one whose sides are all "none": Word's
    /// compat-14 line-end comma carry follows it (labs comma-hang10/11).
    public var pBdrElement = false
    /// A fill behind the whole paragraph (Word's paragraph shading).
    public var fill: Color? = nil
    /// The rest of that shading as the file wrote it (pattern, pattern colour, theme link), after the fill's hex and a `#`:
    /// `FFFFFF# w:val="pct10" w:color="auto"`. Written back only while the fill is still that colour.
    public var fillAttrs: String? = nil
    /// Word's frame (w:framePr: a paragraph positioned on the page), kept
    /// as written for the save; the layout flows it like any other.
    public var frameXML: String? = nil
    /// That frame's place, read off it: see `ParagraphFrame`.
    public var frame: ParagraphFrame? = nil
    /// Word's "don't add space between paragraphs of the same style"
    /// (w:contextualSpacing): the space before/after is dropped where the
    /// neighbour has the same named style.
    public var contextualSpacing = false
    /// The section this paragraph ends, as Word wrote it (a `w:sectPr`
    /// without its header/footer references): page size, margins,
    /// columns, numbering. The layout shows one page size for the whole
    /// document; the saved file keeps every section's.
    public var sectionXML: String? = nil
    /// That section's page — size, margins, gutter — where it states
    /// one: the pages its paragraphs are laid out on. (The document's
    /// last section's is the layout's own page setup.)
    public var sectionPage: PageSetup? = nil
    /// The header and footer parts that section names, kept with it: the
    /// sections after it that name none show the same ones.
    public var sectionRels: [KeptRel] = []
    /// Whether the section AFTER this one starts a page — which is the
    /// next section's `w:type` to say, not this one's.
    public var sectionBreaksPage: Bool? = nil
    /// Right-to-left paragraph direction (Word's w:bidi): the lines run
    /// from the right and "left" alignment means the start edge.
    public var rightToLeft = false
    /// A slide paragraph whose master level says rtl="1": its list indent and
    /// bullet stand at the RIGHT, but the text keeps its left-to-right order
    /// and its physical alignment (GeomLec1's body, as PowerPoint prints it).
    public var bulletAtEnd = false
    /// Custom tab stops (Word's w:tabs), kept through a save; the layout
    /// still uses the default tab width.
    public var tabStops: [TabStop] = []
    /// This paragraph's own default tab distance in points (PowerPoint's `defTabSz`), over the document's.
    public var defaultTab: Double? = nil
    /// Slides: the first line's text starts this far (pt) from the text edge (marL), the bullet clamped at the edge (a hang past the margin mirrored).
    public var firstTextLead: Double? = nil
    /// Positional tabs (Word's w:ptab), by the paragraph's count of tabs
    /// before them: each goes to its place on the margins (left, centre,
    /// right), past whatever stops lie between.
    public var positionalTabs: [Int: TabStop.Alignment] = [:]
    /// A tracked change to the paragraph mark itself: deleted, the
    /// paragraph joins the next once accepted (and Word prints nothing
    /// for a paragraph whose text and mark are both deleted).
    public var markRevision: RevisionMark? = nil
    /// A tracked change to the paragraph's own properties (`w:pPrChange`):
    /// who made it and the properties it had before, as the file wrote them.
    public var propertyChange: FormatChange? = nil

    public init(alignment: ParagraphAlignment = .left, indentLeft: Double = 0,
                indentRight: Double = 0, firstLineIndent: Double = 0,
                spaceBefore: Double = 0, spaceAfter: Double = 8,
                lineSpacing: Double = 1.08, list: ListKind? = nil, listLevel: Int = 0,
                listId: String? = nil, heading: Int? = nil, named: String? = nil,
                pageBreakBefore: Bool = false) {
        self.alignment = alignment
        self.indentLeft = indentLeft
        self.indentRight = indentRight
        self.firstLineIndent = firstLineIndent
        self.spaceBefore = spaceBefore
        self.spaceAfter = spaceAfter
        self.lineSpacing = lineSpacing
        self.list = list
        self.listLevel = listLevel
        self.listId = listId
        self.heading = heading
        self.named = named
        self.pageBreakBefore = pageBreakBefore
    }

    /// Word's Normal: 8pt after, 1.08 lines.
    public static let body = RichParagraphStyle()
    /// A table cell's, as Word's Table Grid sets it: no space after,
    /// single lines. Readers take a file's own table style over this.
    public static let cell = RichParagraphStyle(spaceAfter: 0, lineSpacing: 1.0)
}

// MARK: - Named styles

/// An immutable heap cell: keeps a big value out of its owner's inline size.
final class _StyleBox<T: Sendable>: @unchecked Sendable {
    let value: T
    init(_ v: T) { value = v }
}

extension _StyleBox: Encodable where T: Encodable {
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

extension _StyleBox: Decodable where T: Decodable {
    convenience init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(T.self))
    }
}

/// W-ST-2: a character style (`w:style w:type="character"`): a name and
/// the run properties it gives the runs that name it (`w:rStyle`). `look`
/// holds only what the style sets: a property at its `CharStyle()` default
/// is one the style leaves to the paragraph. Runs carry the look flattened
/// (as the reader gives them a file style's chain), so the layout needs
/// nothing; the save writes `w:rStyle` and only what a run adds.
public struct RichCharacterStyle: Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var look: CharStyle
    /// Read from the file and not changed since: the save writes the
    /// file's own definition (`RichDocument.keptCharacterStyles`).
    public var fromFile: Bool

    public init(id: String, name: String, look: CharStyle, fromFile: Bool = false) {
        self.id = id; self.name = name; self.look = look; self.fromFile = fromFile
    }

    /// The properties a style may hold: what the Styles pane's Modify strip edits.
    public static func held(_ s: CharStyle) -> CharStyle {
        var out = CharStyle()
        out.bold = s.bold; out.italic = s.italic
        out.underline = s.underline; out.underlineKind = s.underline ? s.underlineKind : nil
        out.strikethrough = s.strikethrough
        out.fontFamily = s.fontFamily; out.fontSize = s.fontSize; out.color = s.color
        return out
    }

    /// `run` with this style's look laid on (what it sets replaces the run's).
    public func put(on run: inout CharStyle) {
        if look.bold { run.bold = true; run.off.remove(.bold) }
        if look.italic { run.italic = true; run.off.remove(.italic) }
        if look.underline { run.underline = true; run.underlineKind = look.underlineKind; run.off.remove(.underline) }
        if look.strikethrough { run.strikethrough = true; run.off.remove(.strikethrough) }
        if let f = look.fontFamily { run.fontFamily = f; run.fontTheme = nil }
        if let z = look.fontSize { run.fontSize = z }
        if let c = look.color { run.color = c; run.colorTheme = nil }
        run.styleId = id
    }

    /// `run` with what this style gave it taken back to the defaults (a
    /// property the run holds at the style's value is the style's).
    public func take(from run: inout CharStyle) {
        let none = CharStyle()
        if look.bold, run.bold { run.bold = none.bold }
        if look.italic, run.italic { run.italic = none.italic }
        if look.underline, run.underline, run.underlineKind == look.underlineKind { run.underline = false; run.underlineKind = nil }
        if look.strikethrough, run.strikethrough { run.strikethrough = false }
        if let f = look.fontFamily, run.fontFamily == f { run.fontFamily = nil }
        if let z = look.fontSize, run.fontSize == z { run.fontSize = nil }
        if let c = look.color, run.color == c { run.color = nil }
        if run.styleId == id { run.styleId = nil }
    }

    /// `run`, which names `old`, moved to this style (Modify): a property
    /// the run holds at `old`'s value takes this style's; one the run set
    /// by hand stays.
    public func restyle(_ run: inout CharStyle, from old: RichCharacterStyle) {
        let a = old.look, b = look
        if run.bold == a.bold { run.bold = b.bold; if b.bold { run.off.remove(.bold) } }
        if run.italic == a.italic { run.italic = b.italic; if b.italic { run.off.remove(.italic) } }
        if run.underline == a.underline, !run.underline || run.underlineKind == a.underlineKind {
            run.underline = b.underline; run.underlineKind = b.underline ? b.underlineKind : nil
            if b.underline { run.off.remove(.underline) }
        }
        if run.strikethrough == a.strikethrough { run.strikethrough = b.strikethrough; if b.strikethrough { run.off.remove(.strikethrough) } }
        if run.fontFamily == a.fontFamily { run.fontFamily = b.fontFamily; if b.fontFamily != nil { run.fontTheme = nil } }
        if run.fontSize == a.fontSize { run.fontSize = b.fontSize }
        if run.color == a.color { run.color = b.color; if b.color != nil { run.colorTheme = nil } }
        run.styleId = id
    }

    /// The run's own properties for the save: those the style supplies are
    /// left out, and one the style turns on that the run has off is said off.
    public func direct(_ run: CharStyle) -> CharStyle {
        var out = run
        let id = run.styleId
        take(from: &out)
        out.styleId = id
        if look.bold, !run.bold { out.off.insert(.bold) }
        if look.italic, !run.italic { out.off.insert(.italic) }
        if look.underline, !run.underline { out.off.insert(.underline) }
        if look.strikethrough, !run.strikethrough { out.off.insert(.strikethrough) }
        return out
    }
}

/// `paragraph` is copied onto a paragraph when the style is applied;
/// `char` supplies the defaults a run's own formatting does not set.
public struct RichNamedStyle: Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    // paragraph (about 3 KB) and char (about 0.7 KB) live in immutable boxes:
    // the layout code copies a RichNamedStyle many times per frame, and each
    // copy was its own 3.7 KB stack slot (the layout chain needed over 1 MB).
    private var _paragraph: _StyleBox<RichParagraphStyle>
    private var _char: _StyleBox<CharStyle>
    public var paragraph: RichParagraphStyle {
        get { _paragraph.value }
        set { _paragraph = _StyleBox(newValue) }
    }
    public var char: CharStyle {
        get { _char.value }
        set { _char = _StyleBox(newValue) }
    }
    /// The style Enter at the end of the paragraph moves to; nil keeps it.
    public var next: String?
    /// Modify Style's "Based on" (`w:basedOn`): the style this one inherits what it does not state itself
    /// from. nil is Normal (Normal itself is based on nothing). The look above is already resolved down
    /// the chain; the base decides which values follow when the base changes.
    public var basedOn: String? = nil
    /// The properties this style states itself (its `w:pPr`/`w:rPr`), the rest coming from its base; nil
    /// where not known (a built-in sheet): then whatever differs from the base (RichNamedStyle+Own.swift).
    public var own: Set<StyleProp>? = nil

    public init(id: String, name: String, paragraph: RichParagraphStyle = .body,
                char: CharStyle = CharStyle(), next: String? = nil, basedOn: String? = nil) {
        self.id = id
        self.name = name
        self._paragraph = _StyleBox(paragraph)
        self._char = _StyleBox(char)
        self.next = next
        self.basedOn = basedOn
    }

    public static func == (a: RichNamedStyle, b: RichNamedStyle) -> Bool {
        a.id == b.id && a.name == b.name && a.next == b.next && a.basedOn == b.basedOn && a.own == b.own
            && (a._paragraph === b._paragraph || a._paragraph.value == b._paragraph.value)
            && (a._char === b._char || a._char.value == b._char.value)
    }

    public func hash(into h: inout Hasher) {
        h.combine(id); h.combine(name); h.combine(_paragraph.value); h.combine(_char.value); h.combine(next); h.combine(basedOn); h.combine(own)
    }

    public static let normalId = "Normal"
    public static func headingId(_ level: Int) -> String { "Heading\(level)" }
}

/// The style sheet, in gallery order. `word` is what a new document gets;
/// a `.docx` replaces entries with what its own styles.xml says.
public struct RichStyleSheet: Hashable, Codable, Sendable {
    public var styles: [RichNamedStyle]

    public init(styles: [RichNamedStyle]) { self.styles = styles }

    public subscript(id: String) -> RichNamedStyle? {
        get { styles.first { $0.id == id } }
        set {
            if let i = styles.firstIndex(where: { $0.id == id }) {
                if let newValue { styles[i] = newValue } else { styles.remove(at: i) }
            } else if let newValue {
                styles.append(newValue)
            }
        }
    }

    /// The entry a paragraph's style resolves to: its named style, else
    /// its heading's, else nil for body text.
    public func resolve(_ style: RichParagraphStyle) -> RichNamedStyle? {
        if let n = style.named { return self[n] }
        if let h = style.heading { return self[RichNamedStyle.headingId(h)] }
        return nil
    }

    public func id(of style: RichParagraphStyle) -> String {
        resolve(style)?.id ?? (style.heading.map(RichNamedStyle.headingId) ?? RichNamedStyle.normalId)
    }

    /// Give `style` the named style `id`: the sheet's paragraph props
    /// replace the direct ones (Word copies them the same way), the list
    /// and page-break flags survive, and the outline level follows the
    /// entry. Unknown ids are ignored.
    public func apply(_ id: String, to style: inout RichParagraphStyle) {
        let entry: RichNamedStyle
        if id == RichNamedStyle.normalId {
            entry = self[id] ?? RichNamedStyle(id: id, name: "Normal")
        } else {
            guard let e = self[id] else { return }
            entry = e
        }
        var s = entry.paragraph
        s.list = style.list
        s.listLevel = style.listLevel
        s.listId = style.listId
        s.pageBreakBefore = style.pageBreakBefore
        s.heading = entry.paragraph.heading
        s.named = id == RichNamedStyle.normalId || entry.paragraph.heading != nil ? nil : id
        style = s
    }

    /// Word's defaults, in points.
    public static let word: RichStyleSheet = {
        let blue = Color(0xFF2F5496)
        func heading(_ n: Int, _ size: Double, bold: Bool, italic: Bool = false,
                     before: Double, after: Double) -> RichNamedStyle {
            RichNamedStyle(id: RichNamedStyle.headingId(n), name: "Heading \(n)",
                           paragraph: RichParagraphStyle(spaceBefore: before, spaceAfter: after, heading: n),
                           char: CharStyle(bold: bold, italic: italic, fontSize: size, color: blue),
                           next: RichNamedStyle.normalId)
        }
        return RichStyleSheet(styles: [
            RichNamedStyle(id: RichNamedStyle.normalId, name: "Normal"),
            RichNamedStyle(id: "Title", name: "Title",
                           paragraph: RichParagraphStyle(spaceAfter: 4, lineSpacing: 1.0),
                           char: CharStyle(fontSize: 28, color: Color(0xFF1F3864)), next: RichNamedStyle.normalId),
            RichNamedStyle(id: "Subtitle", name: "Subtitle",
                           paragraph: RichParagraphStyle(spaceAfter: 8),
                           char: CharStyle(fontSize: 13, color: Color(0xFF5A5A5A)), next: RichNamedStyle.normalId),
            heading(1, 20, bold: true, before: 12, after: 4),
            heading(2, 16, bold: true, before: 8, after: 4),
            heading(3, 14, bold: true, before: 8, after: 4),
            heading(4, 12, bold: true, italic: true, before: 4, after: 2),
            heading(5, 11, bold: false, before: 4, after: 2),
            heading(6, 11, bold: false, italic: true, before: 4, after: 2),
            RichNamedStyle(id: "Quote", name: "Quote",
                           paragraph: RichParagraphStyle(alignment: .center, indentLeft: 36, indentRight: 36,
                                                         spaceBefore: 8, spaceAfter: 8),
                           char: CharStyle(italic: true, color: Color(0xFF404040))),
            RichNamedStyle(id: "Caption", name: "Caption",
                           paragraph: RichParagraphStyle(spaceAfter: 10),
                           char: CharStyle(italic: true, fontSize: 9, color: Color(0xFF44546A)),
                           next: RichNamedStyle.normalId),
            RichNamedStyle(id: "Code", name: "Code",
                           paragraph: RichParagraphStyle(spaceAfter: 0, lineSpacing: 1.0),
                           char: CharStyle(fontSize: 10)),
        ])
    }()
}

// MARK: - Images

/// A picture that is a paragraph of its own: encoded bytes (PNG, JPEG,
/// GIF, WebP — whatever the engine decodes) and the size it is shown at, in
/// points. `id` identifies the bytes for decode caches without hashing them
/// on every paint.
/// A relationship an opaque object's markup names — its chart part, its
/// embedded workbook, a hyperlink — carried so a save can put it back
/// under a fresh id.
public struct KeptRel: Hashable, Codable, Sendable {
    public var id: String
    public var type: String
    public var target: String
    public var external: Bool
    public init(id: String, type: String, target: String, external: Bool) {
        self.id = id; self.type = type; self.target = target; self.external = external
    }
}

/// What of a drawn shape the layout draws itself: a straight line, or
/// a box's outline (and fill), in the line's colour and width (points).
/// The rule under a letterhead and the frame of a text box are these;
/// every other shape is kept for the file and not drawn.
public struct ShapeOutline: Hashable, Codable, Sendable {
    public enum Kind: Codable, Sendable { case line, box }
    public var kind: Kind
    public var color: Color?
    public var width: Double
    public var fill: Color? = nil
    /// A line that runs from the bottom left to the top right.
    public var flipped = false
    /// A box's effects (`a:effectLst`): its blur's radius (`a:blur`),
    /// in points, 0 for none; and its inner shadow (`a:innerShdw`) —
    /// what lies outside it, moved by `dx`/`dy` and blurred by `blur`,
    /// seen inside it.
    public var blur = 0.0
    public var innerShadow: (color: Color, dx: Double, dy: Double, blur: Double)? {
        get { _innerShadow.map { ($0.color, $0.dx, $0.dy, $0.blur) } }
        set { _innerShadow = newValue.map { InnerShadow(color: $0.color, dx: $0.dx, dy: $0.dy, blur: $0.blur) } }
    }
    private struct InnerShadow: Hashable, Codable, Sendable { var color: Color; var dx: Double; var dy: Double; var blur: Double }
    private var _innerShadow: InnerShadow? = nil
    public init(kind: Kind, color: Color?, width: Double) { self.kind = kind; self.color = color; self.width = width }
    private enum CodingKeys: String, CodingKey { case kind, color, width, fill, flipped, blur, _innerShadow }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(Kind.self, forKey: .kind)
        color = try values.decodeIfPresent(Color.self, forKey: .color)
        width = try values.decode(Double.self, forKey: .width)
        fill = try values.decodeIfPresent(Color.self, forKey: .fill)
        flipped = try values.decode(Bool.self, forKey: .flipped)
        // Documents saved before shape effects have no blur or shadow keys.
        blur = try values.decodeIfPresent(Double.self, forKey: .blur) ?? 0
        _innerShadow = try values.decodeIfPresent(InnerShadow.self, forKey: ._innerShadow)
    }
}

/// Shares of a picture's width and height cut off each side.
public struct PictureCrop: Hashable, Codable, Sendable {
    public var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0
    public init(left: Double, top: Double, right: Double, bottom: Double) { self.left = left; self.top = top; self.right = right; self.bottom = bottom }
}

/// An inline equation's height above and below its baseline, points.
public struct MathExtent: Hashable, Codable, Sendable {
    public var ascent: Double, descent: Double
    public init(_ ascent: Double, _ descent: Double) { self.ascent = ascent; self.descent = descent }
}

/// How far an equation's ink reaches above and below its baseline, points.
public struct MathInk: Hashable, Codable, Sendable {
    public var up: Double, down: Double
    public init(_ up: Double, _ down: Double) { self.up = up; self.down = down }
}

/// A pen or highlighter stroke of a drawing laid on the page (Word's ink): its points in points from the top left of the
/// object that holds it, the colour (a highlighter's half seen through), and the nib's width.
public struct DocInkStroke: Hashable, Codable, Sendable {
    /// x, y, x, y… in points from the object's top left corner.
    public var points: [Double]
    public var color: Color
    public var width: Double
    public var highlighter: Bool
    public init(points: [Double], color: Color, width: Double, highlighter: Bool) {
        self.points = points; self.color = color; self.width = width; self.highlighter = highlighter
    }
    /// The points as offsets.
    public var offsets: [Offset] { stride(from: 0, to: points.count - 1, by: 2).map { Offset(points[$0], points[$0 + 1]) } }
    /// Whether `(x, y)` (points, from the object's top left) is within `radius` of the stroke's line or its nib.
    public func touches(x: Double, y: Double, radius: Double) -> Bool {
        let reach = radius + width / 2
        var i = 0
        if points.count == 2 { return hypot(points[0] - x, points[1] - y) <= reach }
        while i + 3 < points.count {
            let ax = points[i], ay = points[i + 1], bx = points[i + 2], by = points[i + 3]
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / len2))
            if hypot(ax + t * dx - x, ay + t * dy - y) <= reach { return true }
            i += 2
        }
        return false
    }
}

/// What the pointer does on the page while the Draw tab is up.
public enum InkTool: Sendable { case pen, highlighter, eraser }

public struct ImageAttachment: Hashable, Codable, Sendable {
    public private(set) var id: String
    /// The order the attachments were made in — the order a file's reader meets them, which is document
    /// order. `id` is random (a UUID) and a dictionary keyed by it has no order at all; anything that
    /// walks a paragraph's images and lets the walk's order show in the layout goes by this
    /// (`inlineImages.inOrder`).
    public private(set) var seq: Int
    public var data: Data
    /// A published page keeps the picture's bytes in a file next to it, named here (content-addressed), and
    /// leaves `data` empty; the reader fetches it when the picture is about to be drawn. nil for a picture
    /// whose bytes are in `data`.
    public var dataFile: String? = nil
    /// The picture's bytes are in `data` or in the file `dataFile` names (an attachment with neither is a kept object).
    public var hasPicture: Bool { !data.isEmpty || dataFile != nil }
    public var width: Double
    public var height: Double
    /// A file name for formats that store media as parts ("image1.png").
    public var name: String
    /// The pixel size as points at 96/in, when the inserter knew it: what
    /// "Original Size" restores. nil for a picture from a file format.
    public var naturalWidth: Double? = nil
    public var naturalHeight: Double? = nil
    /// Slides: the picture's pixels are converted from the file's own colour profile to sRGB when decoded,
    /// as PowerPoint does for a picture with `a:alphaModFix` (`IccConvert`).
    public var colourManaged: Bool? = nil
    /// For an object the editor cannot show (a chart, a shape, an embedded
    /// file): the file's own markup for it, kept verbatim and written back
    /// as it was, with `sourceRels` for the parts and links it names. Such
    /// an attachment has no decodable `data` and lays out as an empty box
    /// of its size.
    public var sourceXML: String? = nil
    /// A drop cap Docx folded into a text box (Word prints its text after the page's body).
    public var isDropCap = false
    /// W-PA-7: a drop cap's own paragraph as Word writes it (`w:framePr w:dropCap`, its letters): the save writes this
    /// before the paragraph the cap drops into, so the file keeps Word's drop cap rather than a text box. nil for a
    /// drop cap saved as a text box.
    public var dropCapXML: String? = nil
    /// An embedded ActiveX control (a `w:control` in the object), not an OLE picture such as an equation.
    public var isActiveXControl = false
    public var sourceRels: [KeptRel] = []
    /// A kept shape's outline, where it is one the layout draws.
    public var outline: ShapeOutline? = nil
    /// The size the kept markup was read at, in points: an inline picture
    /// is written from `sourceXML` only while it still has this size, and
    /// regenerated once the editor resized it. (An anchored one is always
    /// kept.) issue_51265_3's four inline pictures lost their effectExtent
    /// when regenerated, and the row of them wrapped elsewhere.
    public var sourceWidth: Double? = nil
    public var sourceHeight: Double? = nil
    /// The picture's alternative text (`wp:docPr descr`): what a screen reader says for it. `sourceAltText` is what
    /// the file held, so a save patches the kept markup only when the text was changed.
    /// What `crop` was when the file was read, so a save rewrites the kept markup's `a:srcRect` only after a crop.
    public var sourceCrop: PictureCrop? = nil
    /// What `rotation` was when the file was read (see `sourceCrop`).
    public var sourceRotation: Double = 0
    public var altText: String = ""
    public var sourceAltText: String = ""
    /// The alt text's short title (`wp:docPr title`); `sourceAltTitle` is what the file held.
    public var altTitle: String = ""
    public var sourceAltTitle: String = ""
    /// The properties of the run the picture sat in (`w:rPr`), as the
    /// file wrote them: a character border round a thumbnail, the size
    /// that sets the line it stands on. Written back with `sourceXML`.
    public var sourceRunPropertiesXML: String? = nil
    /// A footer or header picture the file wrapped in `IF PAGE = NUMPAGES "<picture>" ""`: Word shows it on
    /// the last page only (lo-c25842c80b: the logo, on page 5 of 5).
    public var lastPageOnly = false
    /// A character border round the picture in its line (`w:bdr` on the
    /// run it sits in): drawn `space` out from the picture's box, and
    /// its line taller by `space + width` above and below. bug59058's
    /// "tab1", 72.75pt in a 0.75pt grey frame, stands on a line of 75 in
    /// Word's print (with its effect extent below).
    public var frame: BorderLine? = nil
    /// How far an inline picture's effects reach past each edge of its
    /// box (`wp:effectExtent`, points): its line holds all four sides.
    public var effectLeft = 0.0
    public var effectRight = 0.0
    public var effectTop = 0.0
    /// Where the object's own baseline stands, in points from its top,
    /// where it has one (an equation's): set in a line, it stands there.
    public var baseline: Double? = nil
    /// An inline equation's whole height above and below its baseline, points, before the line-box cap (`WriterMath.register`).
    public var naturalExtent: MathExtent? = nil
    /// How far an equation's ink reaches (set only for one built of fractions: a fraction's line follows its ink).
    public var naturalInk: MathInk? = nil
    /// An inline equation holding a stacked object (fraction, radical, n-ary, matrix, limit): the kind whose line Word grows.
    public var stackedEquation = false
    /// An inline equation's base size in points (the 1.1733 em line the multiple spacing takes under it).
    public var mathSize = 0.0
    public var effectBottom = 0.0
    /// For an object anchored to its paragraph rather than standing in
    /// the line (Word's `wp:anchor`): where it floats. The text makes no
    /// room for it in the line, and none above and below unless it
    /// `takesRoom`. nil for an object in the line.
    public var float: ImageFloat? = nil
    /// The part of the picture's pixels that shows, as shares cut off each side (`a:srcRect`, a VML
    /// `croptop`…); nil when the whole picture shows.
    public var crop: PictureCrop? = nil
    /// Where the picture stands inside its box, as shares from each side: a picture in a Word drawing
    /// canvas (`wpc:wpc`), which is the box, smaller than it; nil when it fills the box.
    public var inset: PictureCrop? = nil
    /// The picture's turn, in degrees clockwise (`a:xfrm rot` / 60000):
    /// its size is the unturned one, and it turns about its centre.
    /// Laid out and drawn for a floating picture only.
    public var rotation: Double = 0
    /// For a text box: the text inside it, which the layout sets in the
    /// box (a page number in a footer's text box, a letterhead's lines).
    /// The box itself — its outline, its fill — stays the kept markup's.
    public var textBox: RichTextBox? = nil
    /// For ink (a drawing whose content is Word's InkML, `wpi:contentPart`): the strokes it draws, in points from its top
    /// left. nil for any other object.
    public var ink: [DocInkStroke]? = nil

    public init(data: Data, width: Double, height: Double, name: String = "image.png",
                naturalWidth: Double? = nil, naturalHeight: Double? = nil) {
        self.id = UUID().uuidString
        self.seq = ImageAttachment._nextSeq()
        self.data = data
        self.width = width
        self.height = height
        self.name = name
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
    }

    /// The same object under a new identity (a new `id`, and the next `seq`): what Duplicate puts beside the original, so
    /// the two are not one picture to the paragraph that holds both.
    public func withFreshID() -> ImageAttachment {
        var copy = self
        copy.id = UUID().uuidString
        copy.seq = ImageAttachment._nextSeq()
        return copy
    }

    private static let _seqLock = OfficeLock()
    nonisolated(unsafe) private static var _seqCounter = 0
    static func _nextSeq() -> Int {
        _seqLock.lock(); defer { _seqLock.unlock() }
        _seqCounter += 1
        return _seqCounter
    }

    public static func == (a: ImageAttachment, b: ImageAttachment) -> Bool {
        a.id == b.id && a.width == b.width && a.height == b.height
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(width)
        hasher.combine(height)
    }

    public var isPNG: Bool { data.count > 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 }
    public var isJPEG: Bool { data.count > 2 && data[0] == 0xFF && data[1] == 0xD8 }

    /// A PNG's pixel size from its IHDR chunk, without decoding it — what a
    /// paste needs before the engine has looked at the bytes.
    public static func pngPixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard data.count >= 24, data[0] == 0x89, data[1] == 0x50, data[2] == 0x4E, data[3] == 0x47,
              data[12] == 0x49, data[13] == 0x48, data[14] == 0x44, data[15] == 0x52 else { return nil }
        func be32(_ at: Int) -> Int {
            (Int(data[at]) << 24) | (Int(data[at + 1]) << 16) | (Int(data[at + 2]) << 8) | Int(data[at + 3])
        }
        let w = be32(16), h = be32(20)
        return w > 0 && h > 0 ? (w, h) : nil
    }
    public var isGIF: Bool { data.count > 3 && data[0] == 0x47 && data[1] == 0x49 && data[2] == 0x46 }
    public var fileExtension: String { isJPEG ? "jpeg" : isGIF ? "gif" : "png" }
}

// MARK: - Tables

/// Which table cell a paragraph belongs to. A table is a run of consecutive
/// paragraphs tagged with the same `table` id in row-major order; a cell
/// may hold several paragraphs. Keeping cells as ordinary paragraphs keeps
/// every edit, selection and format operation on the flat model.
public struct CellRef: Hashable, Codable, Sendable {
    public var table: String
    public var row: Int
    public var column: Int
    /// Grid columns this cell covers (Word's gridSpan): 1, or more for a
    /// cell merged across its neighbours to the right.
    public var span: Int
    /// Rows this cell covers (Word's vMerge): 1, or more for a cell merged
    /// downward; the rows below then have no cell in these columns.
    public var rowSpan: Int
    /// This cell's own shading (Word's `w:shd` on the cell), over the
    /// table style's row fills.
    public var fill: Color? = nil
    /// The theme link of that shading as the file wrote it (` w:themeFill="accent1" w:themeFillTint="99"`): the fill
    /// above is the colour it resolved to. Cleared when the shading is set to a plain colour.
    public var fillThemeAttrs: String? = nil
    /// The cell's own `w:shd` when it gives no colour (fill `auto` or none: an explicit no fill over its table style's, or a bare pattern),
    /// as the file wrote it: written back while the cell has no colour.
    public var fillNoneXML: String? = nil
    /// `fill` is the table style's colour (drawn, but not the user's own): a save leaves it to the style.
    public var styleFilled: Bool? = nil
    /// This cell's own borders, by side (Word's `w:tcBorders`), where
    /// they differ from the table's: a heading cell that says none on
    /// every side inside a ruled table (bug65649's estimates), a title
    /// cell with a bottom rule alone (Bug54771a), a form cell with no
    /// right edge (form_footnotes). A side left nil is the table's.
    public var edges: BorderEdges? = nil
    /// Where the cell's content sits when the row is taller than it:
    /// Word's `w:vAlign` ("center" or "bottom"; nil is the top).
    public var verticalAlign: String? = nil
    /// For a cell spanning rows: the sides each continuation row's cell
    /// stated (Word's w:tcBorders on the vMerge-continued cells), by row
    /// offset 1...rowSpan-1. Word draws a merged cell's bottom edge from
    /// its LAST continuation cell; writing the first cell's sides on
    /// every row left bug65649's merged headers open at the bottom and
    /// ruled inside.
    public var continuationEdges: [BorderEdges?] = []
    /// This cell's own border line width in points, where it differs from
    /// the table's: bug65649's header cells are ruled at 1.5pt over data
    /// rows at 0.75, and the extra width eats into the text area — Word
    /// wrapped "зарплаты" onto a second line and we did not, which made
    /// the header row a line shorter and every section a page longer.
    public var borderWidth: Double? = nil
    /// The cell's `w:tcBorders` as the file wrote it, and each continuation
    /// row's for a cell merged downward: every side's own line style,
    /// width and colour, which `edges` and `borderWidth` only summarise.
    /// Written back while the table's border switch is what the file had
    /// (`bordersKeptUnder`). form_footnotes rules one row's bottom
    /// double under single inside rules, 2pt taller — which decided a page.
    public var bordersXML: String? = nil
    /// The sides the cell's row gives it where the cell states none (a
    /// row's `w:tblPrEx` borders, as this cell's `w:tcBorders`): read
    /// for layout, never written — the row's exception is.
    public var rowBordersXML: String? = nil
    /// The cell's own margins (`w:tcMar`) as the file wrote them. The
    /// editor lays every cell out with the table's; a save restates the
    /// cell's so Word spaces it as it did.
    public var marginsXML: String? = nil
    /// The cell's preferred width (`w:tcW`) as the file wrote it — a
    /// percentage, a measure, or "auto" — written back while the columns
    /// it spans still add up to `widthKeptUnder` twips, as when read. The
    /// grid alone says none of it, and Word autofits by the cells' word.
    public var widthXML: String? = nil
    /// Cell properties kept as written (`w:noWrap`, `w:tcFitText`,
    /// `w:hideMark`): no-wrap decides how Word autofits the column.
    public var keptPropertiesXML: String? = nil
    /// The content controls (`w:sdt`) that wrapped this cell in its row, outermost first, each as its `w:sdtPr` XML, written back round the cell.
    public var sdtWrappers: [String]? = nil
    public var widthKeptUnder: Int? = nil
    public var continuationBordersXML: [String?] = []
    /// The shading (`w:shd`) of each continuation cell of a merged-down cell, as the file wrote it, kept for the save.
    public var continuationShdXML: [String?] = []
    /// A merged first-row cell's foot line the file draws nowhere, yet Word gives room for where the span ends (lab sa1f9).
    public var spanFootStyle: String? = nil
    public var spanFootWidth: Double = 0
    /// What each continuation row's cell holds, as written, when it is
    /// only paragraphs: their marks' sizes and spacing are the height the
    /// merged cell asks of that row, which a bare empty paragraph is not.
    public var continuationContentXML: [String?] = []
    /// The same paragraphs read (empty where `continuationContentXML`
    /// is nil), by row offset: Word sizes a row in which no cell stands
    /// alone — every one merged on into the next row, or down from the
    /// one above — by what its cells hold, and a continued cell holds
    /// these.
    public var continuationParagraphs: [[RichParagraph]] = []
    /// By row offset: the continued cell hides its end mark (`w:hideMark`).
    public var continuationHidden: [Bool] = []
    /// Points: the top and bottom margins of a cell merged down into this
    /// cell's row from above, where they exceed what the row's cells say —
    /// Word sets every cell of the row that far in (lab `rgap`); nil: none.
    public var rowMarginTop: Double? = nil
    public var rowMarginBottom: Double? = nil
    /// The table's border switch when `bordersXML` was read: once the
    /// editor toggles the table's borders, the summary is written instead.
    public var bordersKeptUnder: Bool? = nil
    /// A tracked change to the cell itself (`w:cellIns`, `w:cellDel`): Word
    /// prints "Inserted Cells" / "Deleted Cells" in the margin for it.
    public var revision: RevisionMark? = nil
    /// Which way the cell's text runs (PowerPoint's `vert`, Word's
    /// `w:textDirection`): across as usual, or turned a quarter so the
    /// lines run up or down the cell and stack across its width.
    public var textDirection: CellTextDirection = .horizontal
    /// Word's vertical writing (`tbRl`, `tbRlV`, `tbLrV`): the text runs
    /// down as `.down` does, but an ideograph stands upright in it, each
    /// a character's advance under the last — zh-2b955411's "评估目的"
    /// and "经济行为类型" in Word's print. (PowerPoint's `vert` turns
    /// every glyph; its upright kind is `eaVert`.)
    public var uprightIdeographs = false
    /// PowerPoint's `wordArtVert`: every character upright, one to a row down the cell, the next column
    /// to the right when the cell's height runs out (lo-tcPr-vert-roundtrip's "Stacked text"). Read with `.down`.
    public var stackedUpright = false
    /// `w:textDirection` as the file wrote it, written back while the
    /// cell still runs the way it read as (`tbRlV` and `tbLrV` read as
    /// `.down`, which would be written `tbRl`).
    public var textDirectionValue: String? = nil
    /// The cell's own margins, in points (PowerPoint's `marL`…`marB`,
    /// Word's `w:tcMar`), over the table's (`TableStyle.cellMargin…`);
    /// nil: the table's.
    public var padding: EdgeInsets? = nil
    /// The cell's own edge lines where each has its own width and colour
    /// (PowerPoint's `lnL`…`lnB`), over `edges` and the table's rules;
    /// an edge left nil is theirs.
    public var borders = CellBorders()

    /// One edge's line: a width in points and a colour, or no line at all
    /// (`color` nil) where the style would have drawn one.
    public struct CellLine: Hashable, Codable, Sendable {
        public var width: Double
        public var color: Color?
        /// Dashed: its pieces, on and off by turns, in widths of the line
        /// (PowerPoint's `a:prstDash` on a cell's edge). nil is solid.
        public var dash: [Double]? = nil
        public init(width: Double, color: Color?, dash: [Double]? = nil) { self.width = width; self.color = color; self.dash = dash }
        /// No line on the edge (the name avoids `Optional.none`, which an
        /// unqualified `.none` resolves to on a `CellLine?`).
        public static let hidden = CellLine(width: 0, color: nil)
    }

    public struct CellBorders: Hashable, Codable, Sendable {
        public var left: CellLine? = nil
        public var right: CellLine? = nil
        public var top: CellLine? = nil
        public var bottom: CellLine? = nil
        public init() {}
        public var isEmpty: Bool { left == nil && right == nil && top == nil && bottom == nil }
    }

    public enum CellTextDirection: Hashable, Codable, Sendable {
        case horizontal
        /// Turned a quarter clockwise: the text reads top to bottom and the
        /// first line is at the cell's right (PowerPoint's `vert`, Word's
        /// `tbRl`).
        case down
        /// Turned a quarter anticlockwise: the text reads bottom to top and
        /// the first line is at the cell's left (`vert270`, `btLr`).
        case up
    }

    public init(table: String, row: Int, column: Int, span: Int = 1, rowSpan: Int = 1, fill: Color? = nil, edges: BorderEdges? = nil, verticalAlign: String? = nil) {
        self.table = table
        self.row = row
        self.column = column
        self.span = max(1, span)
        self.rowSpan = max(1, rowSpan)
        self.fill = fill
        self.edges = edges
        self.verticalAlign = verticalAlign
    }

    /// Whether this cell covers grid position (row, column).
    public func covers(row r: Int, column c: Int) -> Bool {
        r >= row && r < row + rowSpan && c >= column && c < column + span
    }

    /// Whether the cell's extent touches the grid rectangle.
    public func intersects(rows: ClosedRange<Int>, columns: ClosedRange<Int>) -> Bool {
        row <= rows.upperBound && row + rowSpan - 1 >= rows.lowerBound
            && column <= columns.upperBound && column + span - 1 >= columns.lowerBound
    }

    /// Same cell, ignoring the span.
    public func sameCell(as other: CellRef) -> Bool {
        table == other.table && row == other.row && column == other.column
    }
}

/// A table's look beyond its cells: Word's borders on or off, and a
/// header row that repeats at the top of every page the table runs on
/// (and is shaded so the reader sees it is one).
/// Border switches by side, each nil where nothing is said. A table's
/// six (Word's `w:tblBorders`, the inside ones between its cells) or a
/// cell's four (`w:tcBorders`) refine the one switch `TableStyle.borders`.
public struct BorderEdges: Hashable, Codable, Sendable {
    public var top: Bool? = nil
    public var left: Bool? = nil
    public var bottom: Bool? = nil
    public var right: Bool? = nil
    public var insideH: Bool? = nil
    public var insideV: Bool? = nil

    public init(top: Bool? = nil, left: Bool? = nil, bottom: Bool? = nil, right: Bool? = nil,
                insideH: Bool? = nil, insideV: Bool? = nil) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
        self.insideH = insideH; self.insideV = insideV
    }
    /// The four outer sides set alike.
    public init(all: Bool) { self.init(top: all, left: all, bottom: all, right: all) }
    public var isEmpty: Bool { top == nil && left == nil && bottom == nil && right == nil && insideH == nil && insideV == nil }
}

/// The bits of a Word table's `w:tblLook`, the Table Style Options.
public struct TableCondFills: Hashable, Codable, Sendable {
    /// The fill of each conditional part of the style (Word's `w:tblStylePr` types: "firstRow", "lastRow",
    /// "firstCol", "lastCol", "band1Horz", "band2Horz", "band1Vert", "band2Vert", "nwCell", "neCell", "swCell", "seCell").
    public var byType: [String: Color]
    /// How many rows or columns make one band (`w:tblStyleRowBandSize` / `w:tblStyleColBandSize` in the style's `w:tblPr`).
    /// Word draws no band at all when the style does not say: 0 here.
    public var rowBandSize = 0, colBandSize = 0
    public init(byType: [String: Color], rowBandSize: Int = 0, colBandSize: Int = 0) {
        self.byType = byType; self.rowBandSize = rowBandSize; self.colBandSize = colBandSize
    }

    /// The colour the style gives the cell at `row`, `column` under the look switches (`TableLook` bits). Word applies the
    /// parts in order, each over the last: row bands, column bands (Word prints the column band where both meet), first and last column, first and last row, the corners.
    public func fill(look: Int, row r: Int, column c: Int, lastRow: Bool, lastColumn: Bool) -> Color? {
        let firstRowOn = look & TableLook.firstRow != 0, lastRowOn = look & TableLook.lastRow != 0
        let firstColOn = look & TableLook.firstColumn != 0, lastColOn = look & TableLook.lastColumn != 0
        let isFirstRow = firstRowOn && r == 0, isLastRow = lastRowOn && lastRow
        let isFirstCol = firstColOn && c == 0, isLastCol = lastColOn && lastColumn
        var f: Color? = nil
        func over(_ key: String) { if let v = byType[key] { f = v } }
        // The style's own cell shading (its root w:tcPr), under every part: Grid Table 5 Dark's light body.
        over("wholeTable")
        if look & TableLook.noRowBands == 0, rowBandSize > 0, !isFirstRow, !isLastRow {
            over((r - (firstRowOn ? 1 : 0)) / rowBandSize % 2 == 0 ? "band1Horz" : "band2Horz")
        }
        if look & TableLook.noColumnBands == 0, colBandSize > 0, !isFirstCol, !isLastCol {
            over((c - (firstColOn ? 1 : 0)) / colBandSize % 2 == 0 ? "band1Vert" : "band2Vert")
        }
        if isFirstCol { over("firstCol") }
        if isLastCol { over("lastCol") }
        if isFirstRow { over("firstRow") }
        if isLastRow { over("lastRow") }
        if isFirstRow && isFirstCol { over("nwCell") }
        if isFirstRow && isLastCol { over("neCell") }
        if isLastRow && isFirstCol { over("swCell") }
        if isLastRow && isLastCol { over("seCell") }
        return f
    }
}

/// The character look a table style gives one cell's text (its conditional parts' w:rPr, as the reader applies them).
public struct CellCharLook: Hashable, Sendable {
    public var bold = false, italic = false
    public var color: Color? = nil
    public var colorTheme: String? = nil
    /// The cell's paragraph alignment (a part's w:pPr: List Table 7 Colorful's first column is right-aligned).
    public var align: ParagraphAlignment = .left
    public init(bold: Bool = false, italic: Bool = false, color: Color? = nil, colorTheme: String? = nil, align: ParagraphAlignment = .left) {
        self.bold = bold; self.italic = italic; self.color = color; self.colorTheme = colorTheme; self.align = align
    }
    public init(_ c: CharStyle) { self.init(bold: c.bold, italic: c.italic, color: c.color, colorTheme: c.colorTheme) }
}

/// What a named table style gives a table under one set of Table Style Options: its borders, its fills and the look of
/// each cell's text. Worked out by the app (it runs the style through the file reader); the controller applies it.
public struct TableStyleLook: Sendable {
    /// Only the border fields are used (`TableStyleLook.copyBorders`).
    public var borders: TableStyle
    public var fills: TableCondFills?
    /// By row, then by grid column.
    public var chars: [[CellCharLook]]
    public init(borders: TableStyle, fills: TableCondFills?, chars: [[CellCharLook]]) {
        self.borders = borders; self.fills = fills; self.chars = chars
    }

    public func char(row: Int, column: Int, span: Int, rowSpan: Int) -> CellCharLook {
        guard !chars.isEmpty else { return CellCharLook() }
        let rows = chars.count
        let r = row + rowSpan >= rows ? rows - 1 : min(row, rows - 1)
        let line = chars[r]
        guard !line.isEmpty else { return CellCharLook() }
        let c = column == 0 ? 0 : (column + span >= line.count ? line.count - 1 : min(column, line.count - 1))
        return line[c]
    }

    public static func copyBorders(_ from: TableStyle, into s: inout TableStyle) {
        s.borders = from.borders; s.edges = from.edges; s.borderColor = from.borderColor; s.borderWidth = from.borderWidth
        s.borderStyle = from.borderStyle; s.edgeStyles = from.edgeStyles; s.edgeWidths = from.edgeWidths
        s.bordersFromCells = from.bordersFromCells
    }
}

public enum TableLook {
    public static let firstRow = 0x20, lastRow = 0x40, firstColumn = 0x80, lastColumn = 0x100
    /// Set when the style's row bands are OFF (Word writes the switches as "no band").
    public static let noRowBands = 0x200, noColumnBands = 0x400
    public static func hex(_ v: Int) -> String {
        let h = String(v, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 4 - h.count)) + h
    }
}

public struct TableStyle: Hashable, Codable, Sendable {
    public var borders = true
    /// A section's text columns set as a one-row table (the docx reader's
    /// emulation of `w:cols`), not a table of the file's.
    public var sectionColumns = false
    /// A floating table's position as the file wrote it (Word's
    /// w:tblpPr, and w:tblOverlap after it): the editor lays the table
    /// out in the text's flow, and a save puts it back where it floated.
    public var keptPosition: String? = nil
    /// The table's own `w:tblPr/w:shd`, kept as the file wrote it.
    public var keptShdXML: String? = nil
    /// How far below the text's place a floating table anchored to the
    /// text stands (its w:tblpY under w:vertAnchor="text"), in points:
    /// laid out in the flow, it starts that much lower.
    public var floatOffsetY: Double? = nil
    /// … and how far ABOVE it one stands whose w:tblpY is negative, in
    /// points: at a page's head it reaches up into the top margin.
    public var floatRaiseY: Double? = nil
    /// A floating table's left (`w:tblpX`, points) and what it is from
    /// (`w:horzAnchor`: "page", "margin" or "text").
    public var floatX: Double? = nil
    public var floatXAnchor: String? = nil
    /// A floating table centred in its margin (`w:tblpXSpec` center) that is also `w:bidiVisual`: Word 2010's layout
    /// (compat 14) stands it half a cell margin right of the middle (lab rtlctr; dx2 5b919053).
    public var floatCentredBidi = false
    /// A table laid out right to left (`w:bidiVisual`): its `w:tblInd` is measured from the right margin.
    public var bidiVisual = false
    /// A floating table placed against the page (`w:tblpPr w:vertAnchor="page"`):
    /// where it does not fit whole, Word sets its first row alone on its page
    /// and the rest on the next (zh-6cd1befe p51, zh-a4b0f6ea p20).
    public var pageAnchored = false
    /// Where such a table stands: its `w:tblpY` from the page's top edge,
    /// in points (nil where an alignment places it, `w:tblpYSpec`).
    /// A floating table naming no w:vertAnchor stands w:tblpY under the top
    /// margin (Word for Windows' print of fdo68607 and lo-89daf93d), in points.
    public var marginOffsetY: Double? = nil
    /// `w:bottomFromText` (points) of a table floating by the text: what follows it stays this far clear.
    public var floatBottomGap: Double? = nil
    public var pageOffsetY: Double? = nil
    /// `w:tblpYSpec="bottom"`: the table's foot stands at the body's foot.
    public var bottomAligned = false
    /// The table floats anchored to the text (w:vertAnchor="text"): in a
    /// header or footer it takes no room, and stands over the paragraph
    /// after it (`RichLayout.floatsFrames`).
    public var floatsOverText = false
    /// Floats by the text with `w:tblpYSpec="top"` (vertAnchor text stated): Word sets the empty paragraph before it under it too.
    public var floatsTopByText = false
    /// The table holds a drawing anchored with `layoutInCell="0"`.
    public var shapesLeaveCell = false
    /// The table's own `w:tblCellMar` when the editor's margins were
    /// taken from the cells instead (most of them stating a `w:tcMar`),
    /// with the margins that were current when it was read: written
    /// back while those still stand.
    /// The table's own left cell margin (tblCellMar, else its style's, else 5.4), whatever its cells state.
    public var tableOwnMarginLeft: Double? = nil
    /// A table Word stands on the page's margin, not set out by its cell margin or its cell spacing (lab tbauto).
    public var notSetOut = false
    public var keptCellMarginsXML: String? = nil
    public var keptCellMarginsUnder: [Double?] = []
    /// A table that names a style and states no borders (or cell margins) of
    /// its own inherits them from the style: the editor's summary of those is
    /// kept here as a key, and a save writes no direct override while the
    /// summary still matches the key (an edit to the borders changes it).
    public var inheritedBordersKey: String? = nil
    public var inheritedMarginsKey: String? = nil
    public var bordersKey: String { "\(borders)|\(String(describing: edges))|\(borderColor.map { String($0.value) } ?? "")|\(borderWidth ?? -1)|\(borderStyle ?? "")|\(edgeStyles)|\(edgeWidths)|\(bordersFromCells)" }
    public var marginsKey: String { "\(cellMarginTop ?? -1)|\(cellMarginLeft ?? -1)|\(cellMarginBottom ?? -1)|\(cellMarginRight ?? -1)" }
    /// Per-side exceptions to `borders` (a form table ruled outside but
    /// not between its cells); nil sides follow `borders`.
    public var edges: BorderEdges? = nil
    public var headerRow = false
    /// Word's `w:tblLook` switches the user set (Table Style Options), as the bits of its `w:val`
    /// (0x20 first row, 0x40 last row, 0x80 first column, 0x100 last column, 0x200 no row bands, 0x400 no column bands).
    /// Nil: the file's own look stands.
    public var look: Int? = nil
    /// Slides' other table style switches (`a:tblPr` lastRow, firstCol, lastCol, bandCol): kept so a save writes them back.
    public var totalRow = false
    public var firstColumn = false
    public var lastColumn = false
    public var bandedColumns = false
    /// Slides: banded rows on or off as the file says (`bandRow`), for a style that has no band colour to read it from (Table
    /// Grid); nil derives it from the band fills.
    public var bandRows: Bool? = nil
    /// Slides: the built-in or deck table style (`a:tableStyleId`) the table names; nil writes the plain default.
    public var styleId: String? = nil
    /// How many leading rows repeat at the top of every page the table
    /// runs onto when `headerRow` is set (Word's w:tblHeader on each):
    /// bug59058's data tables repeat a caption row and a column-heading
    /// row, and came back repeating only the caption.
    public var headerRowCount = 1
    /// The table's preferred width as a share of the text width (Word's
    /// `w:tblW` in pct; 100 = full width), or in points (`width`); the
    /// grid's columns are scaled to it. Nil: the grid's own widths.
    public var widthPercent: Double? = nil
    public var width: Double? = nil
    /// Word's fixed layout (w:tblLayout fixed): the grid as given, no
    /// autofit to the cells' content.
    public var fixedLayout = false
    /// The cells state no preferred width (Word's `w:tcW` auto or absent):
    /// Word then autofits the columns to their content, and the grid is
    /// only a starting point. Writing the grid's widths as the cells'
    /// preferences froze bib-chernigovka's number column at its grid
    /// width and wrapped the text column a line early.
    public var autoCellWidths = false
    /// Nor does the table (`w:tblW` auto), nor any of its cells: Word
    /// then fits every column between its narrowest and its widest
    /// content, the saved grid set aside (`RichLayout._autofit`).
    public var contentFit = false
    /// … but for these columns, by grid index, which keep the width their
    /// cells state (points).
    public var contentFitFixed: [Int: Double] = [:]
    /// … and these columns (by grid index, points) are each at least as wide at their widest as the width the
    /// first row states for them; the other rows state none.
    public var contentFitFloor: [Int: Double] = [:]
    /// A gridless 100%-wide table whose cells all state twips: each column is the larger of that and its narrowest content, all scaled to the room (lab pctfit).
    public var twipScale = false
    public var twipStated: [Double] = []
    public var twipShares: [Int: Double] = [:]
    /// Columns whose cells state a share of the table's width (`w:tcW`
    /// in pct; 12 = 12%), and those whose cells do not wrap (`w:noWrap`):
    /// a spaced table of a stated share sizes them so (`_pctColumns`).
    public var columnPercents: [Int: Double] = [:]
    /// Some cell of the table states its width as a share (`w:tcW` type pct).
    public var hasPctCells = false
    public var noWrapColumns: Set<Int> = []
    /// Space between cells in points (w:tblCellSpacing, HTML's
    /// cellspacing); nil when the file says nothing. Zero is kept apart
    /// from nil: Word draws a table that states it with separate borders.
    public var cellSpacing: Double? = nil
    /// Rows that say they have no cell spacing (`w:tblCellSpacing` of
    /// type nil, in their `w:tblPrEx` or `w:trPr`) in a table that has
    /// some: their borders collapse, as a table's of none do.
    public var rowsUnspaced: Set<Int> = []
    /// How far left of its place the table's edge stands so that its
    /// first column's text lines up with the paragraphs' (points): its
    /// left cell margin — the table's own, else its style's, else
    /// Word's 5.4 — in Word's layouts before 2013 (the layout decides:
    /// `RichLayout._tableLeft`). And the right one, by which a
    /// right-aligned table stands past the right margin.
    public var textOutdent: Double = 0
    public var textOutdentRight: Double = 0
    /// A table read from a page-frame wrapper's cell: Word for Windows sets it
    /// in from the cell with no cell-spacing outdent (lab float-015dbec5).
    public var inWrapperCell = false
    /// The header row's fill (nil: a faint tint of the text colour).
    public var headerFill: Color? = nil
    /// Banded rows: every other body row filled with this, the rest with
    /// `bandAltFill` (PowerPoint's default table look). nil: no bands.
    public var bandFill: Color? = nil
    public var bandAltFill: Color? = nil
    /// Border colour (nil: the text colour at 60%).
    public var borderColor: Color? = nil
    /// The border lines' width in points (Word's sz / 8); nil for 0.5pt.
    public var borderWidth: Double? = nil
    /// Word's line style when it is not a plain single line (`outset`,
    /// `inset`, `double`, `dashed`, ...), carried through unchanged: Word
    /// draws bib-chernigovka's outset rules as grey 3D lines, and single
    /// black ones in their place were most of what differed on 16 pages.
    public var borderStyle: String? = nil
    /// Per-side line styles and widths (points) where a side differs from
    /// `borderStyle`/`borderWidth`, keyed by Word's side names (top, left,
    /// bottom, right, insideH, insideV): form_footnotes' tables are double
    /// outside and single between their cells, and one style for all six
    /// sides drew the inside rules double and grew every row.
    public var edgeStyles: [String: String] = [:]
    public var edgeWidths: [String: Double] = [:]
    /// The file ruled this table through its CELLS (w:tcBorders on each)
    /// and said nothing at the table level. `borders` then only summarises
    /// them for the editor; the writer puts no w:tblBorders back and every
    /// cell keeps its own sides. Adding table-level inside rules on top of
    /// bug65649's cell rules grew its 370-row estimate a point a row.
    public var bordersFromCells = false
    /// Where a table narrower than the text column sits: Word's table
    /// alignment (`w:jc` on the table). Justify reads as left.
    public var alignment: ParagraphAlignment = .left
    /// A left-aligned table's offset from the text column's left edge, in
    /// points (Word's `w:tblInd`); negative hangs it into the margin.
    public var indent: Double = 0
    /// Minimum row heights in points by row index (Word's `w:trHeight`);
    /// a row without one is as tall as its content.
    /// Rows Word may not split across pages (w:cantSplit), by index.
    public var rowsCantSplit: Set<Int> = []
    /// A row's exceptions to the table's properties (Word's `w:tblPrEx`:
    /// its own borders or cell margins), by row index, kept as written.
    /// form_footnotes rules twenty of its form rows this way, and without
    /// the last one's 2.25pt box that row fitted a page Word breaks before.
    public var rowExceptions: [Int: String] = [:]
    /// A row's tracked insertion or deletion (`w:trPr/w:ins|w:del`), as read, by row index: the row itself was
    /// inserted or deleted. Without it Word counts each cell's deleted text as a deletion of its own (lo-9f27).
    public var rowRevisionXML: [Int: String] = [:]
    /// Grid columns a row leaves empty before its first cell (Word's
    /// `w:gridBefore`), by row index: its cells start that far in.
    public var rowsGridBefore: [Int: Int] = [:]
    public var rowHeights: [Int: Double] = [:]
    /// Rows whose height is exact, not a minimum (Word's `w:hRule`
    /// "exact": the row clips what does not fit), by index.
    public var rowsExactHeight: Set<Int> = []
    /// Cell margins in points (Word's `w:tblCellMar`: 0 above and below,
    /// 5.4 at the sides by default); nil takes the layout's own padding.
    public var cellMarginTop: Double? = nil
    public var cellMarginLeft: Double? = nil
    public var cellMarginBottom: Double? = nil
    public var cellMarginRight: Double? = nil

    public init(borders: Bool = true, headerRow: Bool = false, headerFill: Color? = nil,
                bandFill: Color? = nil, bandAltFill: Color? = nil, borderColor: Color? = nil,
                alignment: ParagraphAlignment = .left, indent: Double = 0, rowHeights: [Int: Double] = [:],
                cellMarginTop: Double? = nil, cellMarginLeft: Double? = nil,
                cellMarginBottom: Double? = nil, cellMarginRight: Double? = nil) {
        self.cellMarginTop = cellMarginTop
        self.cellMarginLeft = cellMarginLeft
        self.cellMarginBottom = cellMarginBottom
        self.cellMarginRight = cellMarginRight
        self.borders = borders
        self.headerRow = headerRow
        self.headerFill = headerFill
        self.bandFill = bandFill
        self.bandAltFill = bandAltFill
        self.borderColor = borderColor
        self.alignment = alignment
        self.indent = indent
        self.rowHeights = rowHeights
    }
}

// MARK: - List numbering

public enum ListNumberFormat: Hashable, Codable, Sendable {
    case decimal, lowerLetter, upperLetter, lowerRoman, upperRoman
    /// A bullet: the level's `text` is the glyph itself, no counter.
    case bullet

    public func string(_ n: Int) -> String {
        switch self {
        case .decimal: return String(n)
        case .bullet: return ""
        case .lowerLetter, .upperLetter:
            guard n >= 1 else { return String(n) }
            let scalar = (self == .lowerLetter ? 97 : 65) + (n - 1) % 26
            return String(repeating: String(UnicodeScalar(UInt8(scalar))), count: (n - 1) / 26 + 1)
        case .lowerRoman, .upperRoman:
            guard n >= 1, n < 4000 else { return String(n) }
            var out = ""
            var v = n
            for (value, glyph) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
                                   (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
                while v >= value { out += glyph; v -= value }
            }
            return self == .upperRoman ? out.uppercased() : out
        }
    }
}

/// One level's label: `text` with `%1`…`%9` standing for the counters of
/// levels 1…9 ("%1.%2" gives "3.2"), each in that level's `format`.
public struct ListLevelFormat: Hashable, Codable, Sendable {
    public var text: String
    public var format: ListNumberFormat
    /// The level's own indents in points (Word's w:lvl/w:pPr/w:ind), kept
    /// through a save; nil for the editor's defaults.
    public var indentLeft: Double? = nil
    public var hanging: Double? = nil
    /// The level's own run properties for the NUMBER (Word's w:rPr on the
    /// w:lvl), kept as written: bug65649's sub-levels set their numbers
    /// at 14pt under 11pt text, and a 14pt number makes the line taller.
    public var numberRPrXML: String? = nil
    /// What follows the number (w:suff: "tab" is the default, "space",
    /// "nothing"), kept when the level says.
    public var suffix: String? = nil
    /// A bullet level's `w:lvlText` as the file wrote it — often a
    /// private-use code that means a glyph only in the level's symbol
    /// font — with the display glyph it was read as. Written back while
    /// `text` is still that glyph: form_footnotes' lists are Symbol
    /// U+F094 boxes, and came back as round bullets a little shorter.
    public var rawText: String? = nil
    public var rawTextGlyph: String? = nil
    /// The level's bullet is a picture (`w:lvlPicBulletId`), not a glyph.
    public var pictureBullet = false
    /// Word's own name for the number format when `format` only stands
    /// in for it ("chineseCounting", "taiwaneseCountingThousand",
    /// "decimalEnclosedCircle", …: shown as 1, 2, 3 here, written back by
    /// name), and the level's first number and alignment when the file
    /// states other than 1 and left.
    public var rawFormat: String? = nil
    public var start: Int? = nil
    public var justification: String? = nil
    /// Word's Legal style numbering (`w:isLgl`): every number in this
    /// level's label is written in digits ("Article II" over a "1.1"
    /// level reads "2.1").
    public var legal: Bool? = nil
    /// The paragraph style this level is linked to (`w:pStyle` on the
    /// level, Word's "Link level to style"), by the id the file uses:
    /// giving a paragraph that style makes it an item at this level.
    public var styleLink: String? = nil

    public init(text: String, format: ListNumberFormat = .decimal) {
        self.text = text
        self.format = format
    }

    public static func plain(_ level: Int) -> ListLevelFormat { ListLevelFormat(text: "%\(level + 1).") }

    /// The `n`th number of this level as it is written: by the file's
    /// own format where that is one of the East Asian ones `format`
    /// has no case for (`rawFormat`: 一二三, 壹貳參, 甲乙丙, ①②③…),
    /// else by `format`.
    public func number(_ n: Int) -> String {
        guard let raw = rawFormat, n >= 1 else { return format.string(n) }
        func counting(_ digits: [Character], ten: String, hundred: String, thousand: String, legal: Bool = false) -> String {
            guard n < 10000 else { return String(n) }
            var out = ""
            let parts = [(n / 1000, thousand), (n / 100 % 10, hundred), (n / 10 % 10, ten), (n % 10, "")]
            var pendingZero = false
            for (k, (d, unit)) in parts.enumerated() {
                if d == 0 {
                    if !out.isEmpty { pendingZero = true }
                    continue
                }
                if pendingZero { out.append(digits[0]); pendingZero = false }
                // (十, not 一十, for ten to nineteen — but 壹拾 in the
                // legal forms: zh-64044a1d's tenth chapter is "壹拾、" in
                // Word's print, ours "拾、".)
                if !(k == 2 && d == 1 && out.isEmpty && !legal) { out.append(digits[d]) }
                out += unit
            }
            return out
        }
        func cycle(_ glyphs: String) -> String {
            let g = Array(glyphs)
            return n <= g.count ? String(g[n - 1]) : String(n)
        }
        switch raw {
        case "taiwaneseCountingThousand", "taiwaneseCounting", "chineseCountingThousand", "chineseCounting",
             "japaneseCounting", "ideographDigital", "taiwaneseDigital", "japaneseDigitalTenThousand":
            return counting(Array("〇一二三四五六七八九"), ten: "十", hundred: "百", thousand: "千")
        case "ideographLegalTraditional", "japaneseLegal":
            return counting(Array("零壹貳參肆伍陸柒捌玖"), ten: "拾", hundred: "佰", thousand: "仟", legal: true)
        case "chineseLegalSimplified":
            return counting(Array("零壹贰叁肆伍陆柒捌玖"), ten: "拾", hundred: "佰", thousand: "仟", legal: true)
        case "ideographTraditional": return cycle("甲乙丙丁戊己庚辛壬癸")
        case "ideographZodiac": return cycle("子丑寅卯辰巳午未申酉戌亥")
        case "decimalEnclosedCircle", "decimalEnclosedCircleChinese": return cycle("①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳")
        case "decimalEnclosedParen": return cycle("⑴⑵⑶⑷⑸⑹⑺⑻⑼⑽⑾⑿⒀⒁⒂⒃⒄⒅⒆⒇")
        case "decimalEnclosedFullstop": return cycle("⒈⒉⒊⒋⒌⒍⒎⒏⒐⒑⒒⒓⒔⒕⒖⒗⒘⒙⒚⒛")
        case "decimalFullWidth", "decimalFullWidth2":
            return String(String(n).unicodeScalars.map { Character(UnicodeScalar($0.value - 0x30 + 0xFF10)!) })
        case "decimalZero": return n < 10 ? "0\(n)" : String(n)
        // Word's own sequences, read from its print of lab numfmt1 (lists 1-30 and page numbers 1-12): a letter format repeats
        // its letter ("أأ", "بب") past the last; Word's hindiConsonants and hindiVowels are named the wrong way round (its
        // "consonants" are the vowels अ आ इ…).
        case "thaiNumbers", "thaiCounting": return Self.digits(n, 0x0E50)
        case "hindiNumbers": return Self.digits(n, 0x0966)
        case "arabicAlpha": return Self.repeating(n, "أبتثجحخدذرزسشصضطظعغفقكلمنهوي")
        case "arabicAbjad": return Self.repeating(n, "أبجدهوزحطيكلمنسعفصقرشتثخذضظغ")
        case "hindiConsonants": return Self.repeating(n, ["अ", "आ", "इ", "ई", "उ", "ऊ", "ऋ", "ऌ", "ऍ", "ऎ", "ए", "ऐ", "ऑ", "ऒ", "ओ", "औ", "अं", "अः"])
        case "hindiVowels": return Self.repeating(n, "कखगघङचछजझञटठडढणतथदधनऩपफबभमयरऱलळऴवशषसह")
        case "thaiLetters": return Self.repeating(n, "กขคงจฉชซฌญฎฏฐฑฒณดตถทธนบปผฝพฟภมยรลวศษสหฬอฮ")
        case "hindiCounting":
            let w = ["एक", "दो", "तीन", "चार", "पाँच", "छः", "सात", "आठ", "नौ", "दस", "ग्यारह", "बारह", "तेरह", "चौदह", "पंद्रह", "सोलह", "सत्रह",
                     "अठ्ठारह", "उन्नीस", "बीस", "इक्कीस", "बाईस", "तेईस", "चौबीस", "पच्चीस", "छब्बीस", "सत्ताईस", "अठ्ठाईस", "उन्तीस", "तीस"]
            return n <= w.count ? w[n - 1] : String(n)
        case "hebrew1":
            guard n < 1000 else { return String(n) }
            var out = ""
            var v = n
            for (value, glyph) in [(400, "ת"), (300, "ש"), (200, "ר"), (100, "ק"), (90, "צ"), (80, "פ"), (70, "ע"), (60, "ס"), (50, "נ"),
                                   (40, "מ"), (30, "ל"), (20, "כ"), (10, "י"), (9, "ט"), (8, "ח"), (7, "ז"), (6, "ו"), (5, "ה"),
                                   (4, "ד"), (3, "ג"), (2, "ב"), (1, "א")] {
                while v >= value { out += glyph; v -= value }
                if v == 15 { out += "טו"; v = 0 } else if v == 16 { out += "טז"; v = 0 }
            }
            return out
        case "hebrew2":
            let g = Array("אבגדהוזחטיכלמנסעפצקרשת")
            return String(repeating: "ת", count: (n - 1) / g.count) + String(g[(n - 1) % g.count])
        // Korean letter lists (lab-free: Word's ganada and chosung runs through its 14 syllables / consonants, then repeats).
        case "aiueoFullWidth": return Self.cycling(n, "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン")
        case "irohaFullWidth": return Self.cycling(n, "イロハニホヘトチリヌルヲワカヨタレソツネナラムウヰノオクヤマケフコエテアサキユメミシヱヒモセスン")
        case "chicago": return Self.repeating(n, "*†‡§")
        case "ordinal":
            let m = n % 100
            let suf = (m >= 11 && m <= 13) ? "th" : (n % 10 == 1 ? "st" : n % 10 == 2 ? "nd" : n % 10 == 3 ? "rd" : "th")
            return "\(n)\(suf)"
        case "cardinalText": return Self.englishWords(n, ordinal: false)
        case "ordinalText": return Self.englishWords(n, ordinal: true)
        case "ganada": return Self.cycling(n, "가나다라마바사아자차카타파하")
        case "chosung": return Self.cycling(n, "ㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎ")
        case "koreanCounting":
            guard n < 100 else { return String(n) }
            let d = Array("일이삼사오육칠팔구")
            var out = ""
            if n / 10 >= 1 { out += (n / 10 > 1 ? String(d[n / 10 - 1]) : "") + "십" }
            if n % 10 > 0 { out += String(d[n % 10 - 1]) }
            return out
        case "koreanDigital":
            return String(String(n).map { Array("영일이삼사오육칠팔구")[Int(String($0)) ?? 0] })
        case "koreanDigital2":
            return String(String(n).map { Array("零一二三四五六七八九")[Int(String($0)) ?? 0] })
        case "koreanLegal":
            guard n < 100 else { return String(n) }
            let tens = ["", "열", "스물", "서른", "마흔", "쉰", "예순", "일흔", "여든", "아흔"]
            let ones = ["", "하나", "둘", "셋", "넷", "다섯", "여섯", "일곱", "여덟", "아홉"]
            return tens[n / 10] + ones[n % 10]
        // (A level that shows no number: zh-90e0cea8's chapters are
        // "%1%2　" over a level 0 of "none" — "6　", not "16　".)
        case "none": return ""
        case let r where r.hasPrefix("custom:"):
            return Self.customNumber(String(r.dropFirst(7)), n) ?? format.string(n)
        default: return format.string(n)
        }
    }

    static func digits(_ n: Int, _ zero: UInt32) -> String {
        String(String(n).unicodeScalars.map { Character(UnicodeScalar(zero + $0.value - 0x30) ?? $0) })
    }

    /// Plain cycle (Word's ganada/chosung/aiueo/iroha, lab kolist and numfmt7): the letter after the last is the first again.
    /// English number words for 1...99, "Twenty-one"; ordinal gives "Twenty-first" (lab numfmt7).
    static func englishWords(_ n: Int, ordinal: Bool) -> String {
        guard n >= 1, n < 100 else { return String(n) }
        let ones = ["", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
                    "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let onesOrd = ["", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh",
                       "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth"]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        let tensOrd = ["", "", "twentieth", "thirtieth", "fortieth", "fiftieth", "sixtieth", "seventieth", "eightieth", "ninetieth"]
        var w: String
        if n < 20 { w = ordinal ? onesOrd[n] : ones[n] }
        else if n % 10 == 0 { w = ordinal ? tensOrd[n / 10] : tens[n / 10] }
        else { w = tens[n / 10] + "-" + (ordinal ? onesOrd[n % 10] : ones[n % 10]) }
        return w.prefix(1).uppercased() + w.dropFirst()
    }
    static func cycling(_ n: Int, _ letters: String) -> String {
        let l = Array(letters)
        guard n >= 1, !l.isEmpty else { return String(n) }
        return String(l[(n - 1) % l.count])
    }
    /// The n-th item of a letter sequence that repeats the letter past its end ("أ", "ب" … "أأ", "بب").
    static func repeating(_ n: Int, _ letters: String) -> String { repeating(n, letters.map { String($0) }) }
    static func repeating(_ n: Int, _ letters: [String]) -> String {
        guard n >= 1, !letters.isEmpty else { return String(n) }
        return String(repeating: letters[(n - 1) % letters.count], count: (n - 1) / letters.count + 1)
    }

    /// A number in a Word 2010 custom format, given as samples of its
    /// first items ("α, β, γ, ...", "001, 002, 003, ..."): letters run on
    /// from the first (the Greek ones skipping the final sigma), digits
    /// are padded to the sample's width. nil for a sample not read.
    static func customNumber(_ spec: String, _ n: Int) -> String? {
        let items = spec.split(separator: ",").map { String($0.filter { $0 != " " }) }.filter { !$0.isEmpty && $0 != "..." }
        guard let first = items.first else { return nil }
        if first.allSatisfy({ $0.isASCII && $0.isNumber }) {
            let digits = String(n)
            return String(repeating: "0", count: max(0, first.count - digits.count)) + digits
        }
        guard first.unicodeScalars.count == 1, let start = first.unicodeScalars.first?.value else { return nil }
        var code = start
        var k = 1
        while k < n {
            code += 1
            if code == 0x3C2 || code == 0x3A2 { code += 1 }   // ς, and the unassigned capital
            k += 1
        }
        return Unicode.Scalar(code).map { String(Character($0)) }
    }

    /// The bullet a level shows when its list names none.
    public static func defaultBullet(_ level: Int) -> String { level % 2 == 0 ? "\u{2022}" : "\u{25E6}" }

    /// Word's numbering library, in its order.
    /// The multilevel gallery: each scheme names the nine levels.
    public static let multilevelLibrary: [(name: String, levels: [ListLevelFormat])] = {
        func cycle(_ formats: [ListNumberFormat], _ suffix: String) -> [ListLevelFormat] {
            (0 ..< 9).map { ListLevelFormat(text: "%\($0 + 1)\(suffix)", format: formats[$0 % formats.count]) }
        }
        let legal = (0 ..< 9).map { l in
            ListLevelFormat(text: (1 ... l + 1).map { "%\($0)" }.joined(separator: ".") + (l == 0 ? "." : ""), format: .decimal)
        }
        let glyphs = ["\u{2022}", "o", "\u{25AA}"]
        let bullets = (0 ..< 9).map { ListLevelFormat(text: glyphs[$0 % 3], format: .bullet) }
        return [
            ("1. a. i.", cycle([.decimal, .lowerLetter, .lowerRoman], ".")),
            ("1) a) i)", cycle([.decimal, .lowerLetter, .lowerRoman], ")")),
            ("1. 1.1. 1.1.1.", legal),
            ("Bullets", bullets),
        ]
    }()

    public static let numberingLibrary: [ListLevelFormat] = [
        ListLevelFormat(text: "%1.", format: .decimal),
        ListLevelFormat(text: "%1)", format: .decimal),
        ListLevelFormat(text: "%1.", format: .lowerLetter),
        ListLevelFormat(text: "%1)", format: .lowerLetter),
        ListLevelFormat(text: "%1.", format: .lowerRoman),
        ListLevelFormat(text: "%1.", format: .upperLetter),
        ListLevelFormat(text: "%1.", format: .upperRoman),
    ]

    /// Word's bullet library.
    public static let bulletLibrary: [ListLevelFormat] = [
        "\u{2022}", "\u{25E6}", "\u{25AA}", "\u{2013}", "\u{27A2}", "\u{2713}", "\u{2756}",
    ].map { ListLevelFormat(text: $0, format: .bullet) }

    /// A library entry is written for level 1 ("%1."); at a deeper level
    /// its counter is that level's ("%3." at level 2). The reverse gives
    /// the entry a stored format matches, for the library's check mark.
    public func forLevel(_ level: Int) -> ListLevelFormat {
        var f = self
        f.text = text.replacingAll("%1", with: "%\(level + 1)")
        return f
    }

    public func asLibraryEntry(atLevel level: Int) -> ListLevelFormat {
        guard level > 0, !text.containsSubstring("%1") else { return self }
        return ListLevelFormat(text: text.replacingAll("%\(level + 1)", with: "%1"), format: format)
    }

    /// What the level shows for item `n` at level `level`, as the ribbon
    /// previews it: "1.", "a)", "•".
    public func sample(_ n: Int = 1) -> String {
        if format == .bullet { return text }
        var out = ""
        var chars = text.makeIterator()
        while let ch = chars.next() {
            if ch == "%", let d = chars.next(), Int(String(d)) != nil { out += format.string(n) } else { out.append(ch) }
        }
        return out
    }
}

/// The label of every list paragraph, computed over the whole document:
/// Word's rules — a list id numbers on across other paragraphs, a deeper
/// level restarts when a shallower item appears, and anonymous items
/// (no id) form runs that restart after an interruption.
public enum RichListNumbering {
    public static func labels(_ document: RichDocument) -> [String?] {
        var out: [String?] = Array(repeating: nil, count: document.paragraphs.count)
        var counters: [String: [Int]] = [:]
        var restarted = Set<String>()
        let anonymous = ""
        for (i, p) in document.paragraphs.enumerated() {
            let s = p.style
            guard let kind = s.list else {
                counters[anonymous] = nil
                continue
            }
            // (An empty paragraph that ends a section is the break
            // alone: Word neither numbers nor counts it. zh-e6d54ae4's
            // section ends on an empty level-0 item before "計畫內容",
            // which Word's print numbers 肆, ours 伍.)
            if p.text.isEmpty, p.image == nil, s.sectionXML != nil { continue }
            let lvl = min(max(0, s.listLevel), 8)
            if kind == .bullet {
                let chosen = s.listId.flatMap { document.listFormats[$0]?[lvl] }
                out[i] = s.bulletText ?? (chosen?.format == .bullet ? chosen!.text : ListLevelFormat.defaultBullet(lvl))
                if s.listId == nil { counters[anonymous] = nil }
                continue
            }
            let key = s.listId.map { document.listCounterOf[$0] ?? $0 } ?? anonymous
            let formats = s.listId.flatMap { document.listFormats[$0] } ?? [:]
            let f = formats[lvl] ?? .plain(lvl)
            // (A level not yet counted, `Int.min`, begins at its own
            // start: zh-a7728bc9's fifth heading is a list of its own
            // whose level starts at 5 — "五、" in Word's print, "一、"
            // in ours.)
            var c = counters[key] ?? Array(repeating: Int.min, count: 9)
            if let id = s.listId, let start = document.listRestarts[id]?[lvl], !restarted.contains("\(id)|\(lvl)") {
                restarted.insert("\(id)|\(lvl)")
                c[lvl] = start - 1
            }
            if c[lvl] == Int.min { c[lvl] = (f.start ?? 1) - 1 }
            c[lvl] += 1
            for deeper in (lvl + 1) ..< 9 { c[deeper] = Int.min }
            // (And a shallower level not yet counted, where a deeper item
            // comes first, is counted at its start, not only shown so: the
            // next item there is the one after it. zh-505b9619's quality
            // list opens at level 2 ("1.1下列檢驗項目…"), and its first
            // two level-1 items are "2自主檢查與監造檢查（驗）" and
            // "3品質管制" in Word's print; ours numbered them 1 and 2,
            // and every "3.x" after read "2.x".)
            for shallower in 0 ..< lvl where c[shallower] == Int.min { c[shallower] = formats[shallower]?.start ?? 1 }
            counters[key] = c
            var label = ""
            var chars = f.text.makeIterator()
            while let ch = chars.next() {
                if ch == "%", let d = chars.next(), let k = Int(String(d)), k >= 1, k <= 9 {
                    let n = c[k - 1] == Int.min ? max(1, formats[k - 1]?.start ?? 1) : max(1, c[k - 1])
                    let src = formats[k - 1] ?? .plain(k - 1)
                    label += f.legal == true && src.format != .bullet ? String(n) : src.number(n)
                } else {
                    label.append(ch)
                }
            }
            out[i] = label
        }
        return out
    }
}

// MARK: - Runs and paragraphs

/// A stretch of `length` UTF-16 units sharing one `CharStyle`.
public struct Run: Hashable, Codable, Sendable {
    public var length: Int
    public var style: CharStyle

    public init(length: Int, style: CharStyle = .plain) {
        self.length = length
        self.style = style
    }
}

/// One endpoint of a named DOCX text range, in paragraph-local UTF-16 units.
public struct RichBookmarkMarker: Hashable, Codable, Sendable {
    public var id: String
    /// A start marker's name; nil for its matching end.
    public var name: String?
    public var offset: Int

    public init(id: String, name: String? = nil, offset: Int) {
        self.id = id; self.name = name; self.offset = offset
    }
}

/// One end of a content control (`w:sdt`) that wraps runs inside one paragraph, in paragraph-local UTF-16 units.
/// The start carries the control's properties as the file had them (`w:sdtPr` kept whole, namespaces declared),
/// so a save writes back every setting, known to us or not. A control whose other end is gone (an edit joined or
/// split it) is written as its plain content.
public struct RichControlMarker: Hashable, Codable, Sendable {
    public var id: Int
    /// The start's `w:sdtPr` element as XML; nil for the matching end.
    public var properties: String?
    public var offset: Int
    public var isStart: Bool { properties != nil }

    public init(id: Int, properties: String? = nil, offset: Int) {
        self.id = id; self.properties = properties; self.offset = offset
    }
}

/// What a content control's lock settings forbid, from its `w:sdtPr` XML. A group control locks what it holds (Word reads
/// LockContents True with no `w:lock`); `sdtContentLocked` locks both, `contentLocked` the contents, `sdtLocked` the control.
public struct RichControlLock: Hashable, Sendable {
    /// The contents cannot be edited.
    public var contents = false
    /// The control cannot be deleted.
    public var control = false
    public init(properties: String?) {
        guard let props = properties else { return }
        if props.containsSubstring("<w:group/>") || props.containsSubstring("<w:group ") || props.containsSubstring("<w:group>") { contents = true }
        if let t = props.rangeOfSubstring("<w:lock "), let a = props.rangeOfSubstring("w:val=\"", in: t.upperBound ..< props.endIndex),
           let q = props[a.upperBound...].firstIndex(of: "\"") {
            switch props[a.upperBound ..< q] {
            case "sdtContentLocked": contents = true; control = true
            case "contentLocked": contents = true
            case "sdtLocked": control = true
            default: break
            }
        }
    }
    public var isAny: Bool { contents || control }
}

/// A block-level content control (`w:sdt` around whole paragraphs or a table). The first paragraph it covers carries the
/// start in `blockControlsBefore`, the last carries the end in `blockControlsAfter`; the start holds the control's
/// `w:sdtPr` as the file had it. `aroundTable`: the control wraps a table, so it is written outside the table's cells.
/// A start whose end is gone (an edit removed the paragraph) is written as the plain paragraphs.
public struct RichBlockControl: Hashable, Codable, Sendable {
    public var id: Int
    public var properties: String?
    public var aroundTable: Bool
    public var isStart: Bool { properties != nil }
    public init(id: Int, properties: String? = nil, aroundTable: Bool = false) {
        self.id = id; self.properties = properties; self.aroundTable = aroundTable
    }
}

extension RichControlMarker {
    /// The range of `attr`'s value inside the first `<tag ...>` of the properties.
    private func _valueRange(_ attr: String, of tag: String, in props: String) -> Range<String.Index>? {
        guard let t = props.rangeOfSubstring("<" + tag + " ") ?? props.rangeOfSubstring("<" + tag + "/"),
              let close = props[t.upperBound...].firstIndex(of: ">"),
              let a = props.rangeOfSubstring(attr + "=\"", in: t.upperBound ..< close),
              let q = props[a.upperBound...].firstIndex(of: "\""), q <= close else { return nil }
        return a.upperBound ..< q
    }
    private func _attribute(_ attr: String, of tag: String) -> String? {
        guard let props = properties, let r = _valueRange(attr, of: tag, in: props) else { return nil }
        return String(props[r])
    }
    /// The custom XML data store and path this control is bound to (`w:dataBinding`); nil when unbound or bound to the
    /// document's own properties, which are not edited here.
    public var customBinding: (store: String, xpath: String)? {
        guard let store = _attribute("w:storeItemID", of: "w:dataBinding"), let xpath = _attribute("w:xpath", of: "w:dataBinding"),
              store.uppercased() != "{6C3C8BC8-F283-45AE-878A-BAB7291924A1}" else { return nil }
        return (store.uppercased(), xpath)
    }
    /// The glossary entry this control's placeholder names (`w:placeholder`'s `w:docPart`); nil when there is none.
    public var placeholderName: String? {
        guard let props = properties, let p = props.rangeOfSubstring("<w:placeholder"),
              let d = props.rangeOfSubstring("<w:docPart ", in: p.upperBound ..< props.endIndex),
              let a = props.rangeOfSubstring("w:val=\"", in: d.upperBound ..< props.endIndex),
              let q = props[a.upperBound...].firstIndex(of: "\""), a.upperBound < q else { return nil }
        return String(props[a.upperBound ..< q])
    }
    /// Whether this is a check box control (Word 2010's `w14:checkbox`).
    public var isCheckBox: Bool { properties?.containsSubstring("<w14:checkbox") ?? false }
    /// A check box control's state; nil when this is not a check box.
    public var isChecked: Bool? {
        guard isCheckBox else { return nil }
        let v = _attribute("w14:val", of: "w14:checked") ?? "0"
        return v == "1" || v == "true" || v == "on"
    }
    /// The text a check box shows in `state`: the control's own glyph when it names one, Word's default otherwise.
    public func checkBoxGlyph(_ state: Bool) -> String {
        let hex = _attribute("w14:val", of: state ? "w14:checkedState" : "w14:uncheckedState")
        let code = hex.flatMap { UInt32($0, radix: 16) } ?? (state ? 0x2612 : 0x2610)
        return Unicode.Scalar(code).map { String($0) } ?? (state ? "\u{2612}" : "\u{2610}")
    }
    /// This start marker's properties with the check box state set to `state`.
    fileprivate func _settingChecked(_ state: Bool) -> String? {
        guard var props = properties, let r = _valueRange("w14:val", of: "w14:checked", in: props) else { return properties }
        props.replaceSubrange(r, with: state ? "1" : "0")
        return props
    }
}

extension RichParagraph {
    /// The check box controls of this paragraph: each start marker with its text range.
    public var checkBoxes: [(id: Int, range: Range<Int>, checked: Bool)] {
        controlMarkers.compactMap { m in
            guard m.isStart, let on = m.isChecked,
                  let end = controlMarkers.first(where: { $0.id == m.id && !$0.isStart }) else { return nil }
            return (m.id, m.offset ..< max(m.offset, end.offset), on)
        }
    }
    /// The controls of this paragraph bound to custom XML: each with its text range and text.
    public var customBoundControls: [(id: Int, store: String, xpath: String, range: Range<Int>, text: String)] {
        guard !controlMarkers.isEmpty else { return [] }
        let units = Array(text.utf16)
        return controlMarkers.compactMap { m in
            guard m.isStart, let b = m.customBinding,
                  let end = controlMarkers.first(where: { $0.id == m.id && !$0.isStart }) else { return nil }
            let lo = min(m.offset, units.count), hi = min(max(m.offset, end.offset), units.count)
            return (m.id, b.store, b.xpath, lo ..< hi, String(decoding: units[lo ..< hi], as: UTF16.self))
        }
    }
    /// This paragraph with the text of control `id` replaced by `value` (the control's first character's formatting
    /// carries over); nil when there is no such control or it already shows `value`.
    public func settingControlText(_ id: Int, to value: String) -> RichParagraph? {
        guard let c = customBoundControls.first(where: { $0.id == id }), c.text != value,
              let si = controlMarkers.firstIndex(where: { $0.id == id && $0.isStart }),
              let ei = controlMarkers.firstIndex(where: { $0.id == id && !$0.isStart }) else { return nil }
        var p = self
        let lo = c.range.lowerBound, hi = c.range.upperBound
        let style = p.style(at: hi > lo ? lo + 1 : lo)
        let n = value.utf16.count
        if n > 0 { p.insert(value, at: hi, runs: [Run(length: n, style: style)]) }
        p.controlMarkers[si].offset = lo
        p.controlMarkers[ei].offset = hi + n
        if hi > lo { _ = p.delete(lo ..< hi) }
        return p
    }
    /// This paragraph with check box `id` set to `state`, its glyph swapped; nil when there is no such box or it is already so.
    public func settingCheckBox(_ id: Int, to state: Bool) -> RichParagraph? {
        guard let box = checkBoxes.first(where: { $0.id == id }), box.checked != state,
              let si = controlMarkers.firstIndex(where: { $0.id == id && $0.isStart }),
              let ei = controlMarkers.firstIndex(where: { $0.id == id && !$0.isStart }) else { return nil }
        var p = self
        let glyph = p.controlMarkers[si].checkBoxGlyph(state)
        let lo = box.range.lowerBound, hi = box.range.upperBound
        let style = p.style(at: hi > lo ? lo + 1 : lo)
        let n = glyph.utf16.count
        p.insert(glyph, at: hi, runs: [Run(length: n, style: style)])
        p.controlMarkers[si].offset = lo
        p.controlMarkers[ei].offset = hi + n   // the insert left the end marker before the glyph
        if hi > lo { _ = p.delete(lo ..< hi) }
        if let props = p.controlMarkers[si]._settingChecked(state) { p.controlMarkers[si].properties = props }
        return p
    }
}

extension RichParagraph {
    /// The legacy form check boxes (FORMCHECKBOX, read as a "☐" / "☒" run marked `formBox`): each glyph's offset and state.
    public var formCheckBoxes: [(offset: Int, checked: Bool)] {
        var out: [(offset: Int, checked: Bool)] = []
        var at = 0
        let units = Array(text.utf16)
        for r in runs {
            if r.style.formBox {
                for k in at ..< min(at + r.length, units.count) where units[k] == 0x2610 || units[k] == 0x2612 {
                    out.append((k, units[k] == 0x2612))
                }
            }
            at += r.length
        }
        return out
    }
    /// This paragraph with the legacy check box at `offset` set to `state` (its glyph swapped, its run kept); nil when
    /// there is no such box or it is already so.
    public func settingFormCheckBox(at offset: Int, to state: Bool) -> RichParagraph? {
        guard let box = formCheckBoxes.first(where: { $0.offset == offset }), box.checked != state else { return nil }
        var p = self
        let style = p.style(at: offset + 1)
        p.insert(state ? "\u{2612}" : "\u{2610}", at: offset + 1, runs: [Run(length: 1, style: style)])
        _ = p.delete(offset ..< offset + 1)
        return p
    }
}

/// A drop-down in a paragraph: a legacy FORMDROPDOWN field (its shown entry is a run carrying the field's `w:ffData`) or a
/// drop-down list / combo box content control. `control` is the control's id, nil for a legacy field.
public struct RichDropDown: Hashable, Sendable {
    public var control: Int?
    /// The text it shows (UTF-16 offsets in the paragraph).
    public var range: Range<Int>
    /// Its entries: the text shown and the value saved (the same for a legacy field).
    public var entries: [(text: String, value: String)]
    /// A combo box also takes typed text.
    public var isComboBox: Bool
    /// A date picker control (no entries: it opens a calendar).
    public var date: RichDateControl? = nil
    public static func == (a: Self, b: Self) -> Bool {
        a.control == b.control && a.range == b.range && a.isComboBox == b.isComboBox && a.date == b.date
            && a.entries.map(\.text) == b.entries.map(\.text) && a.entries.map(\.value) == b.entries.map(\.value)
    }
    public func hash(into h: inout Hasher) { h.combine(control); h.combine(range) }
}

/// A date picker content control's `w:date`: the picture it shows a date in, its language and the date it holds.
public struct RichDateControl: Hashable, Sendable {
    /// `w:dateFormat`, a Word date picture ("M/d/yyyy"); empty when the control names none.
    public var picture: String
    /// `w:lid` ("en-US"); empty when absent.
    public var language: String
    /// `w:fullDate` (W3C date-time), nil before a date is picked.
    public var fullDate: String?
}

extension RichParagraph {
    /// The `attr` values of every `<tag ...>` in `xml`, unescaped, as (attr1, attr2) pairs.
    fileprivate static func _tags(_ tag: String, _ attrs: [String], in xml: String) -> [[String?]] {
        var out: [[String?]] = []
        var at = xml.startIndex
        while let t = xml.rangeOfSubstring("<" + tag + " ", in: at ..< xml.endIndex),
              let close = xml[t.upperBound...].firstIndex(of: ">") {
            out.append(attrs.map { a in
                guard let r = xml.rangeOfSubstring(" " + a + "=\"", in: t.lowerBound ..< close),
                      let q = xml[r.upperBound...].firstIndex(of: "\"") else { return nil }
                return RichDocumentController._xmlUnescaped(String(xml[r.upperBound ..< q]))
            })
            at = close
        }
        return out
    }
    /// The drop-downs of this paragraph, in text order.
    public var dropDowns: [RichDropDown] {
        var out: [RichDropDown] = []
        var at = 0
        var prev: String? = nil
        for r in runs {
            if let ff = r.style.formField, ff.containsSubstring("<w:ddList"), r.style.revision?.kind != .deleted {
                if ff == prev, let last = out.indices.last, out[last].control == nil, out[last].range.upperBound == at {
                    out[last].range = out[last].range.lowerBound ..< at + r.length
                } else {
                    let entries = Self._tags("w:listEntry", ["w:val"], in: ff).compactMap { $0[0] }.map { (text: $0, value: $0) }
                    out.append(RichDropDown(control: nil, range: at ..< at + r.length, entries: entries, isComboBox: false))
                }
                prev = ff
            } else { prev = nil }
            at += r.length
        }
        for m in controlMarkers where m.isStart {
            guard let props = m.properties,
                  let list = props.rangeOfSubstring("<w:dropDownList") ?? props.rangeOfSubstring("<w:comboBox"),
                  let end = controlMarkers.first(where: { $0.id == m.id && !$0.isStart }) else { continue }
            let combo = props[list.lowerBound...].hasPrefix("<w:comboBox")
            let entries = Self._tags("w:listItem", ["w:displayText", "w:value"], in: String(props[list.lowerBound...])).compactMap { v -> (text: String, value: String)? in
                guard let text = v[0] ?? v[1] else { return nil }
                return (text, v[1] ?? text)
            }
            out.append(RichDropDown(control: m.id, range: m.offset ..< max(m.offset, end.offset), entries: entries, isComboBox: combo))
        }
        for m in controlMarkers where m.isStart {
            guard let props = m.properties, let d = props.rangeOfSubstring("<w:date"),
                  let after = props[d.upperBound...].first, after == " " || after == ">" || after == "/",
                  let end = controlMarkers.first(where: { $0.id == m.id && !$0.isStart }) else { continue }
            let rest = String(props[d.lowerBound...])
            let full = Self._tags("w:date", ["w:fullDate"], in: rest).first?[0] ?? nil
            let picture = Self._tags("w:dateFormat", ["w:val"], in: rest).first?[0] ?? nil
            let lid = Self._tags("w:lid", ["w:val"], in: rest).first?[0] ?? nil
            out.append(RichDropDown(control: m.id, range: m.offset ..< max(m.offset, end.offset), entries: [], isComboBox: false,
                                    date: RichDateControl(picture: picture ?? "", language: lid ?? "", fullDate: full)))
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
    /// This paragraph with the drop-down starting at `start` showing entry `index`; nil when there is no such drop-down
    /// or entry, or it already shows it. A content control leaves its placeholder and records the entry's value as
    /// `w:lastValue` when it has one.
    public func choosingDropDownEntry(at start: Int, _ index: Int) -> RichParagraph? {
        guard let d = dropDowns.first(where: { $0.range.lowerBound == start }), d.entries.indices.contains(index) else { return nil }
        let entry = d.entries[index]
        let units = Array(text.utf16)
        let lo = min(d.range.lowerBound, units.count), hi = min(d.range.upperBound, units.count)
        var p = self
        if let id = d.control {
            return _replacingControlText(id, d.range, with: entry.text) { props in
            if let list = props.rangeOfSubstring("<w:dropDownList ") ?? props.rangeOfSubstring("<w:comboBox "),
               let close = props[list.upperBound...].firstIndex(of: ">"),
               let a = props.rangeOfSubstring(" w:lastValue=\"", in: list.lowerBound ..< close),
               let q = props[a.upperBound...].firstIndex(of: "\"") {
                props.replaceSubrange(a.upperBound ..< q, with: RichDocumentController._xmlEscaped(entry.value))
            }
            }
        }
        guard String(decoding: units[lo ..< hi], as: UTF16.self) != entry.text, hi > lo else { return nil }
        let style = p.style(at: lo + 1)
        let n = entry.text.utf16.count
        p.insert(entry.text, at: hi, runs: [Run(length: n, style: style)])
        _ = p.delete(lo ..< hi)
        return p
    }

    /// This paragraph with the date picker starting at `start` showing `text` and holding `fullDate` (W3C date-time,
    /// written as its `w:fullDate`); nil when there is no such control or it already shows that date.
    public func choosingDate(at start: Int, text: String, fullDate: String) -> RichParagraph? {
        guard let d = dropDowns.first(where: { $0.range.lowerBound == start && $0.date != nil }), let id = d.control else { return nil }
        return _replacingControlText(id, d.range, with: text) { props in
            guard let tag = props.rangeOfSubstring("<w:date"), let close = props[tag.upperBound...].firstIndex(of: ">") else { return }
            let value = RichDocumentController._xmlEscaped(fullDate)
            if let a = props.rangeOfSubstring(" w:fullDate=\"", in: tag.lowerBound ..< close),
               let q = props[a.upperBound...].firstIndex(of: "\"") {
                props.replaceSubrange(a.upperBound ..< q, with: value)
            } else {
                props.insert(contentsOf: " w:fullDate=\"\(value)\"", at: tag.upperBound)
            }
        }
    }

    /// The text controls of this paragraph (plain or rich: not a check box, list or date picker) that have a placeholder
    /// (`w:placeholder` naming a glossary entry): each with its text range, its entry's name and whether it shows it now.
    public var placeholderControls: [(id: Int, range: Range<Int>, name: String, showing: Bool)] {
        controlMarkers.compactMap { m in
            guard m.isStart, let props = m.properties, let name = m.placeholderName, !m.isCheckBox,
                  !props.containsSubstring("<w:dropDownList"), !props.containsSubstring("<w:comboBox"),
                  !props.containsSubstring("<w:date ") && !props.containsSubstring("<w:date>") && !props.containsSubstring("<w:date/"),
                  let end = controlMarkers.first(where: { $0.id == m.id && !$0.isStart }) else { return nil }
            return (m.id, m.offset ..< max(m.offset, end.offset), name, props.containsSubstring("<w:showingPlcHdr"))
        }
    }

    /// This paragraph with text control `id`'s placeholder replaced by `text` in the style of the text before the
    /// control, as Word's typing over a placeholder does; nil when the control is not showing its placeholder.
    public func fillingPlaceholder(_ id: Int, with text: String) -> RichParagraph? {
        guard let c = placeholderControls.first(where: { $0.id == id && $0.showing }) else { return nil }
        return _replacingControlText(id, c.range, with: text) { _ in }
    }

    /// This paragraph with the emptied control `id` showing its placeholder `text` (in `runs`) again, flagged
    /// `w:showingPlcHdr` as Word saves it; nil when the control is not empty.
    public func restoringPlaceholder(_ id: Int, text: String, runs: [Run]) -> RichParagraph? {
        guard !text.isEmpty, let si = controlMarkers.firstIndex(where: { $0.id == id && $0.isStart }),
              let ei = controlMarkers.firstIndex(where: { $0.id == id && !$0.isStart }),
              controlMarkers[si].offset == controlMarkers[ei].offset, var props = controlMarkers[si].properties else { return nil }
        var p = self
        let at = controlMarkers[si].offset, n = text.utf16.count
        p.insert(text, at: at, runs: runs)
        p.controlMarkers[si].offset = at
        p.controlMarkers[ei].offset = at + n
        if !props.containsSubstring("<w:showingPlcHdr") {
            // (After w:placeholder and w:temporary, where the schema puts it.)
            var pos = props.rangeOfSubstring("</w:placeholder>")?.upperBound ?? props.endIndex
            if pos == props.endIndex, let close = props.rangeOfSubstring("</w:sdtPr>") { pos = close.lowerBound }
            for t in ["<w:temporary/>", "<w:temporary w:val=\"1\"/>", "<w:temporary w:val=\"true\"/>"]
                where props[pos...].hasPrefix(t) { pos = props.index(pos, offsetBy: t.count) }
            props.insert(contentsOf: "<w:showingPlcHdr/>", at: pos)
            p.controlMarkers[si].properties = props
        }
        return p
    }

    /// This paragraph with content control `id` (its text at `range`) showing `text` instead, out of its placeholder,
    /// its properties then passed through `edit`; nil when it already shows `text` and is not a placeholder.
    fileprivate func _replacingControlText(_ id: Int, _ range: Range<Int>, with text: String,
                                           _ edit: (inout String) -> Void) -> RichParagraph? {
        let units = Array(self.text.utf16)
        let lo = min(range.lowerBound, units.count), hi = min(range.upperBound, units.count)
        var p = self
        guard let si = p.controlMarkers.firstIndex(where: { $0.id == id && $0.isStart }),
              let ei = p.controlMarkers.firstIndex(where: { $0.id == id && !$0.isStart }),
              var props = p.controlMarkers[si].properties else { return nil }
        let placeholder = props.containsSubstring("<w:showingPlcHdr")
        if !placeholder, String(decoding: units[lo ..< hi], as: UTF16.self) == text { return nil }
        // The placeholder's grey prompt style is not the entry's: take the text's before the control.
        let style = placeholder ? (lo > 0 ? p.style(at: lo) : CharStyle()) : p.style(at: hi > lo ? lo + 1 : lo)
        let n = text.utf16.count
        if n > 0 { p.insert(text, at: hi, runs: [Run(length: n, style: style)]) }
        p.controlMarkers[si].offset = lo
        p.controlMarkers[ei].offset = hi + n
        if hi > lo { _ = p.delete(lo ..< hi) }
        for tag in ["<w:showingPlcHdr/>", "<w:showingPlcHdr w:val=\"1\"/>", "<w:showingPlcHdr w:val=\"true\"/>"] {
            if let r = props.rangeOfSubstring(tag) { props.removeSubrange(r) }
        }
        edit(&props)
        p.controlMarkers[si].properties = props
        return p
    }
}

/// One paragraph: its text, the runs that cover it exactly, and its style.
///
/// Invariant (`isValid`): the run lengths sum to `text.utf16.count`, no run
/// has length 0 — except that an EMPTY paragraph keeps exactly one zero-length
/// run, so the style a new character will take survives deleting the last
/// one — and no two adjacent runs share a style (`normalize()` restores that).
public struct RichParagraph: Hashable, Codable, Sendable {
    public var text: String
    public var runs: [Run]
    public var style: RichParagraphStyle
    /// Set on a picture paragraph, whose text is empty.
    public var image: ImageAttachment? = nil
    /// Set on a paragraph that lives in a table cell.
    public var cell: CellRef? = nil
    /// Pictures inline with the text, by the id a run's
    /// `CharStyle.inlineImage` names; each stands where its U+FFFC is.
    public var inlineImages: [String: ImageAttachment] = [:]
    /// Set on the paragraphs flattened out of a nested table: the key of
    /// the entry in `RichDocument.keptTables`.
    public var keptTable: String? = nil
    /// Names of the bookmarks that start in this paragraph (what a
    /// contents page's page references point at).
    public var bookmarks: [String] = []
    /// The paragraph's identity across edits: Word's `w14:paraId` (a
    /// 32-bit number, printed as eight hex digits) when the file carried
    /// one, else assigned the first time something needs it
    /// (`RichDocument.assignParagraphIDs`). 0 is "none yet". A split keeps
    /// the id on the head and gives the tail a fresh one; a join keeps the
    /// head's. Comments, merges and the wiki's anchors hang off it.
    public var id: UInt32 = 0
    /// Ordered start/end markers at UTF-16 positions, including empty ranges.
    public var bookmarkMarkers: [RichBookmarkMarker] = []
    /// Content controls over runs of this paragraph (see `RichControlMarker`).
    public var controlMarkers: [RichControlMarker] = []
    /// Whether an edit here moves markers (undo then restores the whole paragraph).
    public var hasMarkers: Bool { !bookmarkMarkers.isEmpty || !controlMarkers.isEmpty || !blockControlsBefore.isEmpty || !blockControlsAfter.isEmpty }
    /// Block-level content controls that open before / close after this paragraph (outermost first / innermost first).
    public var blockControlsBefore: [RichBlockControl] = []
    public var blockControlsAfter: [RichBlockControl] = []
    /// Set on a paragraph that is a copy of an endnote (-1: the separator above them), flowed after the body's last
    /// paragraph where the notes are too long to stand under it. Layout only: the file's endnotes part is kept as it
    /// was and a save leaves these out.
    public var flowedEndnote: Int? = nil

    public static let inlineImageCharacter = "\u{FFFC}"

    /// A fresh, non-zero id. Word keeps paraIds below 0x80000000; so do we,
    /// so a file that goes to Word and back keeps the ones we wrote.
    public static func freshID() -> UInt32 {
        var v: UInt32 = 0
        repeat { v = UInt32.random(in: 1 ..< 0x8000_0000) } while v == 0
        return v
    }

    public init(text: String = "", runs: [Run]? = nil, style: RichParagraphStyle = .body) {
        self.text = text
        self.style = style
        self.runs = runs ?? [Run(length: text.utf16.count)]
        normalize()
    }

    public init(text: String, charStyle: CharStyle, style: RichParagraphStyle = .body) {
        self.init(text: text, runs: [Run(length: text.utf16.count, style: charStyle)],
                  style: style)
    }

    public init(image: ImageAttachment, style: RichParagraphStyle = .body) {
        self.init(text: "", runs: nil, style: style)
        self.image = image
    }

    public var isImage: Bool { image != nil }

    public var length: Int { text.utf16.count }
    public var isEmpty: Bool { text.isEmpty }

    public var isValid: Bool {
        let total = runs.reduce(0) { $0 + $1.length }
        if total != length { return false }
        if text.isEmpty { return runs.count == 1 && runs[0].length == 0 }
        if runs.contains(where: { $0.length <= 0 }) { return false }
        for i in 1 ..< max(1, runs.count) where runs[i - 1].style == runs[i].style {
            return false
        }
        return true
    }

    /// Merge equal neighbours and drop empty runs (keeping one for an empty
    /// paragraph). Every mutation ends here.
    public mutating func normalize() {
        if text.isEmpty {
            let style = runs.first?.style ?? .plain
            runs = [Run(length: 0, style: style)]
            return
        }
        var out: [Run] = []
        out.reserveCapacity(runs.count)
        for run in runs where run.length > 0 {
            if let last = out.last, last.style == run.style {
                out[out.count - 1].length += run.length
            } else {
                out.append(run)
            }
        }
        // Repair a total that drifted (a caller that edited `text` directly):
        // the last run absorbs the difference rather than the invariant
        // silently failing downstream.
        let total = out.reduce(0) { $0 + $1.length }
        if total != length {
            if out.isEmpty {
                out = [Run(length: length)]
            } else {
                out[out.count - 1].length += length - total
                if out[out.count - 1].length <= 0 { out.removeLast() }
            }
        }
        runs = out.isEmpty ? [Run(length: length)] : out
    }

    // MARK: Styles at offsets

    /// The style typing at `offset` would continue: the run holding the
    /// character BEFORE the offset (so typing after a bold word stays bold),
    /// or the first run at the paragraph start.
    public func style(at offset: Int) -> CharStyle {
        if runs.isEmpty { return .plain }
        if offset <= 0 { return runs[0].style }
        var pos = 0
        for run in runs {
            pos += run.length
            if offset <= pos { return run.style }
        }
        return runs[runs.count - 1].style
    }

    /// Index of the run containing the character AT `offset` (0-based unit),
    /// clamped to the last run.
    public func runIndex(containing offset: Int) -> Int {
        var pos = 0
        for (i, run) in runs.enumerated() {
            pos += run.length
            if offset < pos { return i }
        }
        return max(0, runs.count - 1)
    }

    /// The runs covering `range`, with lengths clipped to it.
    public func runs(in range: Range<Int>) -> [Run] {
        var out: [Run] = []
        var pos = 0
        for run in runs {
            let start = pos
            let end = pos + run.length
            pos = end
            let lo = max(start, range.lowerBound)
            let hi = min(end, range.upperBound)
            if hi > lo { out.append(Run(length: hi - lo, style: run.style)) }
        }
        return out
    }

    // MARK: Mutations

    /// Insert `string` at `offset`. `runs` gives its styling; nil means the
    /// style typing there would continue.
    public mutating func insert(_ string: String, at offset: Int, runs newRuns: [Run]? = nil) {
        let insertUnits = string.utf16.count
        guard insertUnits > 0 else { return }
        let offset = max(0, min(offset, length))
        for i in bookmarkMarkers.indices where bookmarkMarkers[i].offset >= offset {
            bookmarkMarkers[i].offset += insertUnits
        }
        // (A control bound to custom XML takes text typed at either end, and into the empty one: what the user types there
        // is the bound value, and outside the control it would be lost on the next open.)
        let boundIds = Set(controlMarkers.filter { $0.customBinding != nil }.map { $0.id })
        for i in controlMarkers.indices {
            let m = controlMarkers[i]
            let bound = boundIds.contains(m.id)
            if m.offset > offset
                || m.offset == offset && m.isStart && !(bound && controlMarkers.contains { $0.id == m.id && !$0.isStart && $0.offset == offset })
                || m.offset == offset && !m.isStart && bound {
                controlMarkers[i].offset += insertUnits
            }
        }
        // (Typed text takes the style before the caret, but not a tracked deletion: it is new text, not struck out. Word's print of a
        // box typed at the end of a deleted run read "deleted EDITED" inside the deletion.)
        var typed = style(at: offset)
        if typed.revision?.kind == .deleted { typed.revision = nil }
        let styled = newRuns ?? [Run(length: insertUnits, style: typed)]
        // Split the run at `offset` and splice the new runs between.
        var out: [Run] = []
        var pos = 0
        var spliced = false
        for run in runs {
            let start = pos
            let end = pos + run.length
            pos = end
            if !spliced && offset >= start && offset <= end {
                let before = offset - start
                let after = end - offset
                if before > 0 { out.append(Run(length: before, style: run.style)) }
                out.append(contentsOf: styled)
                if after > 0 { out.append(Run(length: after, style: run.style)) }
                spliced = true
            } else {
                out.append(run)
            }
        }
        if !spliced { out.append(contentsOf: styled) }
        runs = out
        let idx = String.Index(utf16Offset: offset, in: text)
        text.insert(contentsOf: string, at: idx)
        normalize()
    }

    /// Remove `range` (UTF-16). Returns the removed text and its runs, which
    /// is exactly what re-inserting on undo needs.
    @discardableResult
    public mutating func delete(_ range: Range<Int>) -> (text: String, runs: [Run]) {
        let lo = max(0, min(range.lowerBound, length))
        let hi = max(lo, min(range.upperBound, length))
        guard hi > lo else { return ("", []) }
        for i in bookmarkMarkers.indices {
            bookmarkMarkers[i].offset = bookmarkMarkers[i].offset > hi
                ? bookmarkMarkers[i].offset - (hi - lo)
                : min(bookmarkMarkers[i].offset, lo)
        }
        for i in controlMarkers.indices {
            controlMarkers[i].offset = controlMarkers[i].offset > hi
                ? controlMarkers[i].offset - (hi - lo)
                : min(controlMarkers[i].offset, lo)
        }
        let removedRuns = runs(in: lo ..< hi)
        var out: [Run] = []
        var pos = 0
        for run in runs {
            let start = pos
            let end = pos + run.length
            pos = end
            let keepBefore = max(0, min(lo, end) - start)
            let keepAfter = max(0, end - max(hi, start))
            let kept = keepBefore + keepAfter
            if kept > 0 { out.append(Run(length: kept, style: run.style)) }
        }
        // Keep the style for an emptied paragraph.
        if out.isEmpty, let first = runs.first { out = [Run(length: 0, style: first.style)] }
        runs = out
        let a = String.Index(utf16Offset: lo, in: text)
        let b = String.Index(utf16Offset: hi, in: text)
        let removed = String(text[a ..< b])
        text.removeSubrange(a ..< b)
        normalize()
        return (removed, removedRuns)
    }

    /// Apply `transform` to the styles over `range`, splitting runs at its
    /// edges. A collapsed range is a no-op (the controller keeps a pending
    /// "typing style" for that case).
    public mutating func applyStyle(_ range: Range<Int>, _ transform: (inout CharStyle) -> Void) {
        let lo = max(0, min(range.lowerBound, length))
        let hi = max(lo, min(range.upperBound, length))
        if text.isEmpty {
            transform(&runs[0].style)
            return
        }
        guard hi > lo else { return }
        var out: [Run] = []
        var pos = 0
        for run in runs {
            let start = pos
            let end = pos + run.length
            pos = end
            let a = max(start, lo)
            let b = min(end, hi)
            if b <= a {
                out.append(run)
                continue
            }
            if a > start { out.append(Run(length: a - start, style: run.style)) }
            var styled = run.style
            transform(&styled)
            out.append(Run(length: b - a, style: styled))
            if end > b { out.append(Run(length: end - b, style: run.style)) }
        }
        runs = out
        normalize()
    }

    /// Split at `offset`: self keeps the head, the returned paragraph is the
    /// tail with the same paragraph style.
    public mutating func split(at offset: Int) -> RichParagraph {
        let offset = max(0, min(offset, length))
        let tailRuns = runs(in: offset ..< length)
        let idx = String.Index(utf16Offset: offset, in: text)
        let tailText = String(text[idx...])
        let headStyleAtEnd = style(at: offset)
        var tail = RichParagraph(text: tailText,
                                 runs: tailRuns.isEmpty ? [Run(length: 0, style: headStyleAtEnd)] : tailRuns,
                                 style: style)
        tail.bookmarkMarkers = bookmarkMarkers.filter { $0.offset >= offset }.map {
            RichBookmarkMarker(id: $0.id, name: $0.name, offset: $0.offset - offset)
        }
        bookmarkMarkers.removeAll { $0.offset >= offset }
        tail.controlMarkers = controlMarkers.filter { $0.offset >= offset }.map {
            RichControlMarker(id: $0.id, properties: $0.properties, offset: $0.offset - offset)
        }
        controlMarkers.removeAll { $0.offset >= offset }
        tail.blockControlsAfter = blockControlsAfter
        blockControlsAfter = []
        let movedNames = Set(tail.bookmarkMarkers.compactMap(\.name))
        tail.bookmarks = bookmarks.filter { movedNames.contains($0) }
        bookmarks.removeAll { movedNames.contains($0) }
        tail.normalize()
        if image != nil { tail.image = nil }
        tail.cell = cell
        tail.id = id == 0 ? 0 : RichParagraph.freshID()
        text = String(text[..<idx])
        runs = runs(in: 0 ..< offset)
        if runs.isEmpty { runs = [Run(length: 0, style: headStyleAtEnd)] }
        normalize()
        return tail
    }

    /// Append `other`'s text and runs; the paragraph style stays self's.
    public mutating func append(_ other: RichParagraph) {
        bookmarkMarkers += other.bookmarkMarkers.map {
            RichBookmarkMarker(id: $0.id, name: $0.name, offset: length + $0.offset)
        }
        controlMarkers += other.controlMarkers.map {
            RichControlMarker(id: $0.id, properties: $0.properties, offset: length + $0.offset)
        }
        blockControlsBefore += other.blockControlsBefore
        blockControlsAfter += other.blockControlsAfter
        bookmarks += other.bookmarks.filter { !bookmarks.contains($0) }
        if other.text.isEmpty { return }
        if text.isEmpty {
            text = other.text
            runs = other.runs
        } else {
            text += other.text
            runs.append(contentsOf: other.runs)
        }
        normalize()
    }

    // MARK: Grapheme-aware motion

    /// The UTF-16 offset one grapheme cluster before `offset` (0 at the start).
    public func graphemeBefore(_ offset: Int) -> Int {
        guard offset > 0 else { return 0 }
        let clamped = min(offset, length)
        var idx = String.Index(utf16Offset: clamped, in: text)
        // If the offset fell inside a cluster, `index(before:)` from the
        // scalar-aligned index still lands on the cluster start.
        if idx > text.startIndex {
            idx = text.index(before: idx)
        }
        return idx.utf16Offset(in: text)
    }

    /// The UTF-16 offset one grapheme cluster after `offset` (length at the end).
    public func graphemeAfter(_ offset: Int) -> Int {
        guard offset < length else { return length }
        let idx = String.Index(utf16Offset: max(0, offset), in: text)
        let next = idx < text.endIndex ? text.index(after: idx) : text.endIndex
        return next.utf16Offset(in: text)
    }

    /// Snap an arbitrary offset to a grapheme boundary (rounding down).
    public func alignedOffset(_ offset: Int) -> Int {
        let clamped = max(0, min(offset, length))
        let idx = String.Index(utf16Offset: clamped, in: text)
        // `String.Index(utf16Offset:)` may produce an index inside a cluster;
        // round-tripping through the Character view rounds it down.
        let aligned = text.indices.last(where: { $0 <= idx }) ?? text.startIndex
        return clamped == length ? length : aligned.utf16Offset(in: text)
    }

    // MARK: Word motion

    enum UnitClass { case space, word, punct }

    static func classify(_ u: UInt16) -> UnitClass {
        guard let scalar = Unicode.Scalar(u) else { return .word }  // surrogate half: part of a word
        if scalar.properties.isWhitespace { return .space }
        if scalar.properties.isAlphabetic || scalar.properties.numericType != nil || u == 0x5F {
            return .word
        }
        return .punct
    }

    /// The sentence at `offset`: from after the previous terminator
    /// (. ! ? followed by space) or the paragraph's start, to the next
    /// terminator and the spaces after it, as ⌘-click selects in Word.
    public func sentenceRange(at offset: Int) -> Range<Int> {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return 0 ..< 0 }
        let at = max(0, min(offset, units.count - 1))
        func terminator(_ i: Int) -> Bool { [0x2E, 0x21, 0x3F].contains(units[i]) }
        func isSpace(_ i: Int) -> Bool { Self.classify(units[i]) == .space }
        func endsSentence(_ i: Int) -> Bool {
            guard terminator(i) else { return false }
            var j = i + 1
            while j < units.count, terminator(j) { j += 1 }
            return j >= units.count || isSpace(j)
        }
        var lo = at
        while lo > 0 {
            // Stop after a terminator run that is followed by space.
            if endsSentence(lo - 1) && !terminator(lo) { break }
            lo -= 1
        }
        while lo < units.count, isSpace(lo), lo < at { lo += 1 }
        var hi = at
        while hi < units.count, !endsSentence(hi) { hi += 1 }
        while hi < units.count, terminator(hi) { hi += 1 }
        while hi < units.count, isSpace(hi) { hi += 1 }
        return lo ..< max(hi, lo)
    }

    /// Start of the word before `offset` (Ctrl/Alt+Left): skip trailing
    /// spaces, then the run of like-classed units.
    public func wordStart(before offset: Int) -> Int {
        let units = Array(text.utf16)
        var i = max(0, min(offset, units.count))
        while i > 0 && Self.classify(units[i - 1]) == .space { i -= 1 }
        guard i > 0 else { return 0 }
        let cls = Self.classify(units[i - 1])
        while i > 0 && Self.classify(units[i - 1]) == cls { i -= 1 }
        return i
    }

    /// End of the word after `offset` (Ctrl/Alt+Right).
    public func wordEnd(after offset: Int) -> Int {
        let units = Array(text.utf16)
        var i = max(0, min(offset, units.count))
        while i < units.count && Self.classify(units[i]) == .space { i += 1 }
        guard i < units.count else { return units.count }
        let cls = Self.classify(units[i])
        while i < units.count && Self.classify(units[i]) == cls { i += 1 }
        return i
    }

    /// The word around `offset`, for double-click selection.
    public func wordRange(at offset: Int) -> Range<Int> {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return 0 ..< 0 }
        var i = max(0, min(offset, units.count))
        if i == units.count { i -= 1 }
        let cls = Self.classify(units[i])
        var lo = i
        var hi = i + 1
        while lo > 0 && Self.classify(units[lo - 1]) == cls { lo -= 1 }
        while hi < units.count && Self.classify(units[hi]) == cls { hi += 1 }
        return lo ..< hi
    }
}

// MARK: - Positions and selections

/// A caret position: paragraph index + UTF-16 offset within it.
public struct RichPosition: Hashable, Comparable, Codable, Sendable {
    public var paragraph: Int
    public var offset: Int

    public init(paragraph: Int, offset: Int) {
        self.paragraph = paragraph
        self.offset = offset
    }

    public static let start = RichPosition(paragraph: 0, offset: 0)

    public static func < (a: RichPosition, b: RichPosition) -> Bool {
        a.paragraph != b.paragraph ? a.paragraph < b.paragraph : a.offset < b.offset
    }
}

/// Anchor (where the selection started) and focus (where the caret is).
/// A rectangle of whole cells in one table (Word's cell selection): what
/// dragging or shift-selecting from one cell into another makes.
public struct CellBlock: Hashable, Codable, Sendable {
    public var table: String
    public var rows: ClosedRange<Int>
    public var columns: ClosedRange<Int>

    public init(table: String, rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        self.table = table
        self.rows = rows
        self.columns = columns
    }

    /// Whether a cell lies in the block. A block is closed over merged
    /// cells (see `RichDocument.cellBlock`), so touching it is being in it.
    public func contains(_ c: CellRef) -> Bool {
        c.table == table && c.intersects(rows: rows, columns: columns)
    }
}

public struct RichSelection: Hashable, Codable, Sendable {
    public var anchor: RichPosition
    public var focus: RichPosition
    /// Set when the selection is whole cells: anchor and focus are then in
    /// the corner cells, and every command works on the block's cells.
    public var block: CellBlock? = nil

    public init(anchor: RichPosition, focus: RichPosition, block: CellBlock? = nil) {
        self.anchor = anchor
        self.focus = focus
        self.block = block
    }

    public init(caret: RichPosition) {
        anchor = caret
        focus = caret
    }

    public var isCollapsed: Bool { anchor == focus }
    public var start: RichPosition { min(anchor, focus) }
    public var end: RichPosition { max(anchor, focus) }
    public var caret: RichPosition { focus }
}

// MARK: - Document

private let _eaLangLock = OfficeLock()
nonisolated(unsafe) private var _eaLangMemo: [String: Bool?] = [:]
/// Whether the XML's w:eastAsia language is zh, ja or ko; nil when it states none.
/// (Memoised: it runs for every character laid out.)
func eastAsianLangIsCJK(_ xml: String) -> Bool? {
    _eaLangLock.lock()
    if let k = _eaLangMemo[xml] { _eaLangLock.unlock(); return k }
    _eaLangLock.unlock()
    var v: Bool? = nil
    if let r = xml.rangeOfSubstring("w:eastAsia=\"") {
        v = ["zh", "ja", "ko"].contains(String(xml[r.upperBound...].prefix(2)).lowercased())
    }
    _eaLangLock.lock()
    if _eaLangMemo.count > 4096 { _eaLangMemo.removeAll() }
    _eaLangMemo[xml] = .some(v)
    _eaLangLock.unlock()
    return v
}

public struct RichDocument: Hashable, Codable, Sendable {
    public var paragraphs: [RichParagraph]
    /// Running header and footer, one line each; `{PAGE}` and `{NUMPAGES}`
    /// are replaced per page. Empty means none.
    public var header: String = ""
    public var footer: String = ""
    /// Column widths in points per table id; a table without an entry gets
    /// equal columns across the content width.
    /// An autofit table's cells' stated widths where they differ from its grid: used when each fits its content.
    public var tableCellColumns: [String: [Double]] = [:]
    public var tableColumns: [String: [Double]] = [:]
    /// Per table id, what the table looks like beyond its cells; a table
    /// without an entry has borders and no header row.
    public var tableStyles: [String: TableStyle] = [:]
    /// The named styles paragraphs refer to.
    public var styles: RichStyleSheet = .word
    /// Per list id, the label format of each level (Word's lvlText and
    /// numFmt); a level without one is "%n." in decimal.
    public var listFormats: [String: [Int: ListLevelFormat]] = [:]
    /// Per list id, the counter it numbers on when that is not its own:
    /// Word's lists that share one w:abstractNum share its numbers, so a
    /// heading style's list and the explicit lists over the same
    /// definition count as one (zh-64044a1d's 二、 after a restart in
    /// another list, not 五、). Absent for the editor's own lists.
    public var listCounterOf: [String: String] = [:]
    /// Per list id, the name of the list style it is (Word's numbering
    /// style, Define New List Style): offered under List Styles in the
    /// Multilevel List menu, saved as a numbering style.
    public var listStyleNames: [String: String] = [:]
    /// Per list id, the levels it restarts the first time it is used, at
    /// these numbers (Word's w:lvlOverride/w:startOverride).
    public var listRestarts: [String: [Int: Int]] = [:]
    /// The file's own numbering.xml text, kept so a save patches it (nsid, tmpl,
    /// tentative, tplc and tab survive) instead of rebuilding it; with the lists
    /// as read, to tell which the user changed.
    public var keptNumberingXML: String? = nil
    public var listFormatsSnapshot: [String: [Int: ListLevelFormat]] = [:]
    public var listRestartsSnapshot: [String: [Int: Int]] = [:]
    /// Parts of the file the editor does not model but a save must keep —
    /// Word's footnotes and endnotes, with their rels and what those
    /// reach — by package path. The body refers into them (`NoteReference`);
    /// the format writer copies them back verbatim.
    public var keptParts: [String: Data] = [:]
    /// Restrict Editing set to "Filling in forms" and enforced (settings' `w:documentProtection w:edit="forms"`, its
    /// `w:enforcement` on): only form fields and content controls take edits, as in Word (W-RV-3).
    public var formsProtected: Bool { protectionKind == "forms" }
    /// The settings' `w:documentProtection` element as written (Restrict Editing), or nil; a save writes it back in
    /// its place in the settings. Read from the file, set by Start Enforcing / Stop Protection.
    public var documentProtection: String?
    /// The kind of editing Restrict Editing allows while it is enforced ("forms", "readOnly", "comments",
    /// "trackedChanges"), or nil when nothing is enforced.
    public var protectionKind: String? {
        guard let element = documentProtection,
              ["1", "true", "on"].contains(where: { element.containsSubstring("w:enforcement=\"\($0)\"") }) else { return nil }
        return Self.protectionAttribute(element, "w:edit").flatMap { $0 == "none" ? nil : $0 }
    }
    /// One attribute's value in a protection element.
    public static func protectionAttribute(_ element: String, _ name: String) -> String? {
        guard let r = element.rangeOfSubstring(" \(name)=\"") else { return nil }
        let tail = element[r.upperBound...]
        guard let end = tail.firstIndex(of: "\"") else { return nil }
        return String(tail[..<end])
    }
    /// Track changes is on (Word's `w:trackRevisions` in the settings): the
    /// editor's own edits are recorded as tracked changes, as Word records them.
    public var trackRevisions = false
    /// The file's character styles, as written, by id: the editor's runs
    /// carry their look themselves, but kept markup (a footnote's mark, a
    /// header's text box) names these and has nothing else to go by.
    public var keptCharacterStyles: [String: String] = [:]
    /// The file's table styles (`w:style` of type table), as written, by id; and per table (by its id in `tableStyles`) the
    /// style it names and its `w:tblLook`: a save puts them back, so the named style survives as a name.
    public var keptTableStyles: [String: String] = [:]
    public var tableStyleIds: [String: String] = [:]
    public var tableLooks: [String: String] = [:]
    /// The fills a table's named style gives its header row and its two row bands, by table id, so that
    /// Table Style Options can redraw them when a switch flips.
    public var tableCondFills: [String: TableCondFills] = [:]

    /// True when the file's default header (or footer) holds more than the
    /// plain line the strip edits: a picture, a table, a text box, a content
    /// control or its own formatting. Saving the strip's text would replace
    /// all of that, so the strip leaves such a part alone.
    public func hasRichHeaderFooter(_ kind: KeptHeaderFooter.Kind) -> Bool {
        guard let k = keptHeaderFooters.first(where: { $0.kind == kind && $0.type == "default" }),
              let data = keptParts[k.part] else { return false }
        let xml = String(decoding: data, as: UTF8.self)
        for marker in ["<w:drawing", "<w:pict", "<w:tbl>", "<w:tbl ", "<w:object", "<w:sdt", "<w:txbxContent", "<w:rPr>", "<w:jc ", "<w:pStyle ", "<w:tabs>", "<w:ind "] {
            if xml.containsSubstring(marker) { return true }
        }
        return false
    }
    /// Those styles' ids by lower-cased name ("hyperlink", "footnote
    /// reference"): where the file has its own, the writer names that one
    /// instead of adding a second style of the same name.
    public var keptCharacterStyleIds: [String: String] = [:]
    /// W-ST-2: the character styles the Styles pane lists (the file's, and those made or changed here), in order.
    public var characterStyles: [RichCharacterStyle] = []
    /// Header and footer parts kept verbatim (in `keptParts`): those with
    /// pictures, tables or text boxes the editor cannot show, and the
    /// first-page and even-page ones. `text` is what the part read as, so
    /// the writer knows whether the editor's `header`/`footer` changed.
    public var keptHeaderFooters: [KeptHeaderFooter] = []
    /// Nested tables kept verbatim, by the id their flattened paragraphs
    /// carry in `keptTable`.
    public var keptTables: [String: KeptTable] = [:]
    /// The file's compatibility settings (Word's `w:compat` block, with
    /// its compatibility mode), written back so Word lays the saved copy
    /// out by the same rules it laid the original out by.
    public var keptCompat: String? = nil
    /// The distance between default tab stops in points when the file
    /// states one (Word's `w:defaultTabStop`; 36pt when nil). Written
    /// back as read; the editor's own tabs still step by 36.
    public var defaultTabStop: Double? = nil
    /// The section's page borders (`w:pgBorders`), kept as written: an
    /// art border is nothing the editor can draw, and bib-chernigovka's
    /// maple-muffins frame on all 16 pages was lost without it.
    public var pageBordersXML: String? = nil
    /// The last section's document grid (`w:docGrid`) as written: the
    /// line pitch a Chinese, Japanese or Korean document's lines snap to,
    /// and its character pitch. Without it Word sets every line of the
    /// copy at its natural height and the pages run short.
    public var docGridXML: String? = nil
    /// That grid's line pitch in points, when lines snap to it (the
    /// grid's type is `lines` or `linesAndChars`): each line of a
    /// paragraph that does not opt out (`w:snapToGrid` off) is then a
    /// whole number of pitches tall. nil lays lines out at their own
    /// height.
    public var lineGridPitch: Double? = nil
    /// What the grid adds to every character's width, in points, where
    /// it is a grid of characters too (type `linesAndChars`, its
    /// `w:charSpace` in 4096ths of a point — negative to fit more to a
    /// line). A run that says `w:snapToGrid` off keeps its own widths.
    public var characterGridSpace: Double? = nil
    /// On a horizontal `snapToChars` grid, the Normal size the cell was counted at: a character is then set on the whole cell, whatever its own size.
    public var characterGridCellBase: Double? = nil
    /// More of the last section kept as written, in schema order: what
    /// stands before the columns (`w:lnNumType`, `w:pgNumType`) and
    /// after them (`w:vAlign`, `w:textDirection`, `w:bidi`,
    /// `w:rtlGutter` — the grid comes last, above).
    public var sectionLeadXML: String? = nil
    /// The last section's page after the user changed it (Page Setup); nil until then, when the layout's own setup is the file's.
    public var lastSectionPage: PageSetup? = nil
    /// The last section's `w:type` (how it starts: "continuous" after
    /// the section before it, or on a new page).
    public var sectionTypeXML: String? = nil
    /// The last section's `w:cols` as written (unequal columns, their
    /// gaps, a line between), and the column count it was read with: it
    /// goes back while the page still has that many columns.
    public var columnsXML: String? = nil
    public var columnsKeptUnder: Int? = nil
    /// The last section's binding gutter in twips (`w:pgMar w:gutter`)
    /// and the settings' `w:mirrorMargins`/`w:gutterAtTop`, with the rest of
    /// Multiple pages (`w:printTwoOnOne`, `w:bookFold*`): the saved file
    /// keeps them, each at its place in the schema.
    public var gutterTwips: Int? = nil
    public var marginSettingsXML: String? = nil
    /// More settings Word lays out by, kept as written, by name:
    /// hyphenation (`w:autoHyphenation`, `w:hyphenationZone`, …),
    /// `w:noPunctuationKerning`, the line-breaking character lists
    /// (`w:noLineBreaksAfter`/`Before`, `w:strictFirstAndLastChars`) and
    /// how page borders meet the header and footer.
    public var keptSettings: [String: String] = [:]
    public var sectionTailXML: String? = nil
    /// The document's languages: the defaults' `w:lang` and the
    /// settings' `w:themeFontLang`. Word chooses the East Asian face and
    /// its line-breaking rules by them.
    public var defaultLangXML: String? = nil
    /// The face the document's Normal style (or its defaults) sets: Word's balloons call it "(Default)".
    public var defaultFontFamily: String? = nil
    /// The size the document's Normal style (or its defaults) sets, in points.
    public var defaultFontSize: Double? = nil
    /// The font table's alternate for each face name (both lower-cased), as Word for Windows reads it for a face it lacks.
    public var fontAlternates: [String: String] = [:]
    /// Whether the file's body text holds Devanagari to Malayalam letters (read from the document part's bytes by the importer).
    public var hasIndicText = false
    /// Whether the first run holding Devanagari names Mangal; Word then draws all Devanagari in Mangal (see the importer).
    public var devanagariFirstRunMangal = false
    /// The font table's charset code for each face name (lower-cased): "80" is the Japanese one, which decides Word's fallback for Arial Unicode MS.
    public var fontCharsets: [String: String] = [:]
    /// Faces (lowercased) whose font-table entry carries the Thaana mark (Unicode-range bit 72, `w:usb2` 0x100): Word sets a run of one in MV Boli whole when the face is missing.
    public var thaanaFaces: Set<String> = []
    /// The font table's Unicode signature (usb0) for each face name (lower-cased); it decides which Windows face draws Bengali for a face Word lacks.
    public var fontUsb0: [String: UInt32] = [:]
    /// Whether that language's East Asian one is mainland Chinese, whose
    /// marks sit in the left half of their em: a closing mark at a
    /// line's end in a table's cell then gives its empty half in every
    /// compatibility mode, where Taiwan's centred marks keep their em
    /// before Word 2013's layout.
    public var marksSitLeft: Bool { defaultLangXML?.containsSubstring("w:eastAsia=\"zh-CN\"") ?? false }
    /// Whether that language is Taiwan's, Hong Kong's or Macau's, whose
    /// "，。、；：！？" stand in the middle of their em: one has no blank
    /// half beside a closing bracket to give.
    public var marksCentred: Bool {
        ["zh-TW", "zh-HK", "zh-MO"].contains { defaultLangXML?.containsSubstring("w:eastAsia=\"\($0)\"") ?? false }
    }
    /// The East Asian language the document's defaults state (for example
    /// "zh-TW"), read from the defaults' w:lang once per call site.
    public var eastAsiaLanguage: String? {
        guard let xml = defaultLangXML else { return nil }
        // Plain ASCII (no CR, where bytes and Characters part ways): the same reading on the bytes. Layout asks this for
        // every span, and the Character scan was 15% of a Chinese document's time.
        let bytes = Array(xml.utf8)
        if !bytes.contains(where: { $0 >= 0x80 || $0 == 0x0D }) {
            let key = Array("w:eastAsia=\"".utf8)
            guard bytes.count >= key.count else { return nil }
            var i = 0
            while i <= bytes.count - key.count {
                if bytes[i] == key[0] && Array(bytes[i ..< i + key.count]) == key {
                    let from = i + key.count
                    guard let q = bytes[from...].firstIndex(of: 0x22) else { return nil }
                    return String(decoding: bytes[from ..< q], as: UTF8.self)
                }
                i += 1
            }
            return nil
        }
        guard let r = xml.rangeOfSubstring("w:eastAsia=\"") else { return nil }
        let rest = xml[r.upperBound...]
        guard let q = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[rest.startIndex..<q])
    }
    /// How much of its em one compressible mark ("，。、" ...) gives at a
    /// line under compat 14 with compressPunctuation, MEASURED from the glyph
    /// advances of Word's prints (lab comma-hang7, 12 pt and 16 pt alike):
    /// zh-TW marks are centred and shrink by a quarter em (9.0 of 12.0,
    /// 12.0 of 16.0); zh-CN and ja-JP marks sit left and shrink by half an
    /// em (6.0 of 12.0, 7.9 of 16.0); with no language or ko-KR they never
    /// shrink (12.0 / 16.0). Any other language is -1: not measured.
    public var markSqueezeEm: Double {
        switch eastAsiaLanguage ?? "" {
        case "zh-TW", "zh-HK", "zh-MO": return 0.25
        case "zh-CN", "ja-JP": return 0.5
        case "", "ko-KR": return 0
        default: return -1  // another language (e.g. en-US): not measured, the older rules stand
        }
    }
    /// Whether Word's East Asian line-breaking rules hold — no closing
    /// mark to start a line nor opening one to end it, and a mark that
    /// may hang past the margin: only where that language is Chinese,
    /// Japanese or Korean. Lab `kc` (Word 16): with the defaults'
    /// `w:eastAsia` en-US, "…abcdefgh)" and "…測試測試測試" leave "，" and
    /// "）" to open the next line, where under zh-CN they stay; and
    /// zh-6600d539 (en-US) starts a line "，針對平臺…" in Word's print.
    /// (Text whose East Asian language nothing states is Word's own
    /// language's, and Word for Windows' — the reference's, en-US — has no
    /// such rules where the settings say `w:doNotUseEastAsianBreakRules`:
    /// zh-55087b5f's "…提高服务水平，促进…", no `w:lang` in its run, its
    /// styles or its defaults, fills its justified line to "平" in Word's
    /// print and opens the next with "，", where ours hung the mark. Its
    /// fellows bear it out: of the 198 files with the switch, those that
    /// state a language score 99.9 and those that do not 98.8.)
    public var eastAsianLineRules: Bool {
        guard let xml = defaultLangXML, let known = eastAsianLangIsCJK(xml) else {
            // (Nor where nothing states a language and the East Asian default face is
            // a Latin one, e.g. Arial: jpn-z18981562 opens lines with "）" and "。".)
            return !(RichTextTheme.wordWindowsPages && (breakRulesOnlyForEastAsian || (eastAsianDefaultFaceIsLatin && !bodyStatesLang)))
        }
        return known
    }
    public var themeFontLangXML: String? = nil
    /// Word sets no automatic space between an ideograph and a digit or Latin
    /// letter in a file that names no compatibility (hangsLatinStops): Word's
    /// prints of lab/autospace (the Pandoc z23845932 package, East Asian
    /// language en-US and ja-JP) are identical, digit and ideograph at their
    /// own widths, so the language is not the condition.
    public var skipsAutoSpace: Bool { hangsLatinStops }
    /// The settings' `w:doNotUseEastAsianBreakRules`: Word's East Asian
    /// line rules hold only for text in an East Asian language (see
    /// `eastAsianLineRules`).
    public var breakRulesOnlyForEastAsian = false
    /// The settings' `w:characterSpacingControl` value when the file
    /// states one ("compressPunctuation" in Chinese documents: Word then
    /// squeezes adjacent full-width punctuation, and lines break later).
    public var characterSpacingControl: String? = nil
    /// Whether lines are set by Word's East Asian rules (the settings'
    /// `w:useFELayout`, which every Chinese, Japanese or Korean Word
    /// writes): a closing mark may hang past the margin rather than
    /// start a line, a line gives up to half an em off its punctuation
    /// where `characterSpacingControl` compresses it, and two marks that
    /// stand together close up where the text kerns.
    public var usesEastAsianLayout = false
    /// A file that names a compatibility mode but no `w:useFELayout` (python-docx style; the defaults state an East Asian language
    /// ja/zh/ko — 0d8cbc, which states none, has no such space): Word still sets the automatic space between ideograph and Latin letter or digit there
    /// (xb jpn-z19126474-754366: "AI エージェント", "2026 年3 月" in its print).
    public var autoSpacesWithoutFELayout = false
    /// The docDefaults' own w:lang names a non-CJK East Asian language (en-US) though Normal may state a CJK one: Word then sets no automatic
    /// ideograph/Latin space without useFELayout (zh-d97c5474: Normal zh-CN over defaults en-US, no gap in Word's print).
    public var defaultsEastAsiaNotCJK = false
    /// Whether the body text holds kana (hiragana or katakana): the text says the
    /// document is Japanese when its language tag does not (en-US on Japanese text).
    public var hasKana = false
    /// `w:doNotExpandShiftReturn`: a line that ends at a manual break is not stretched
    /// (Word stretches it under Thai distributed alignment otherwise; lab thd2 and thd3).
    public var doesNotExpandShiftReturn = false
    /// Settings that name no compatibility at all (an older LibreOffice
    /// export): Word for Windows hangs a line's last "." or "," past the
    /// margin there, in Latin text and set left — fdo63164-1's print.
    public var hangsLatinStops = false
    /// The minorEastAsia theme face as the East Asian default; with East Asian language zh-CN (document.eastAsiaLanguage) it is the pair under which Word (compat 14 and
    /// earlier) lets a Latin line-end stop hang past the margin (lab hang3).
    public var hangsStopsMinorEA = false
    /// The settings' `w:doNotUseIndentAsNumberingTabStop`: a list
    /// label's tab goes to the next tab stop, not to the hanging indent.
    public var indentNotNumberingTabStop = false
    /// Read from a binary .doc (its converted settings say so): a paragraph that states its own left
    /// indent under a numbered level still tabs to the level's indent. Not a .docx rule.
    public var numberTabReachesLevelIndent = false
    /// Widow control holds for no paragraph, whatever each says: Word for
    /// Mac lays out a body whose footer holds a framed paragraph raised
    /// over the footer's top (a page number in a `w:framePr` of negative
    /// `w:y`) so — labs wc2, wc3 (Word 16, mode 14): with it a three-line
    /// paragraph keeps one line at a page's foot, or two; with the footer
    /// gone, its frame gone, or the frame's y 0 or 1, they stay together.
    /// zh-9462c6d6's "（二）促進有線…" parts one and two over pages 1-2.
    public var widowControlSuspended = false
    /// Whether punctuation kerns (the settings lack
    /// `w:noPunctuationKerning`): two marks that stand together close up
    /// only where it does.
    public var kernsPunctuation = true
    /// Word's `w:balanceSingleByteDoubleByteWidth` (most documents from
    /// WPS say it): a space is half an em wide, whatever its face's own
    /// — unless it stands between two Latin words. The spaces that push
    /// a signature across the page are then twice as wide in most faces.
    public var balancesSpaceWidth = false
    /// Whether the defaults' run properties (`w:rPrDefault`) name a Latin
    /// face for East Asian text — Times New Roman in `w:rFonts w:eastAsia`.
    /// Word for Windows then compresses no punctuation, whatever the
    /// languages and `w:characterSpacingControl` say.
    public var eastAsianDefaultFaceIsLatin = false
    /// The defaults' run properties name no East Asian face (no `w:eastAsia`, no `w:eastAsiaTheme`): Word for Windows compresses no pause mark.
    public var eastAsianDefaultFaceUnnamed = false
    /// A run of the body states a language (w:lang).
    public var bodyStatesLang = false
    /// The embedded faces Word for Windows compresses no punctuation in:
    /// those whose "「" is a glyph of no advance — lab tfz (windows-1,
    /// zh-57f1de0d's 方正仿宋_GBK, which Word's subset embedding left with
    /// 「」『』 empty): mending that one advance to 256 alone set "》" and
    /// "：" at 13.33 and took a character more a line; any other table, or
    /// a smaller cmap without 「, compressed too.
    public var uncompressedFaces: Set<String> = []
    /// Word's `w:spaceForUL`: an exact line's text set by its middle
    /// (`w:textAlignment` "center") has its own line centred in the exact
    /// one. Without it the middle stands where the baseline would be.
    public var spacesForUnderline = true
    /// Word's `w:ulTrailSpace`: underlined spaces are underlined at a
    /// line's end too — text, not the blank a line may hang past its
    /// margin. A run of them wraps as characters do.
    public var underlinesTrailingSpaces = false
    /// Word's `w:adjustLineHeightInTable`: a table's text keeps to the
    /// section's line grid as body text does. Without it Word sets a
    /// cell's lines off the grid (zh-117cf7c6's 12pt rows on an 18.25pt
    /// grid are 26.65pt in Word's print, ours two pitches).
    public var adjustsLineHeightInTable = true
    /// Word's `w:noColumnBalance`: the columns of a section a continuous
    /// break ends are not made even; the next section starts under the
    /// longest (LibreOffice's unbalanced-columns-compat).
    public var leavesColumnsUnbalanced = false
    /// `w:suppressTopSpacing` (compat): the first line of a page with an exact line
    /// height stands 0.8 x (height - 12pt) higher (lab stsp, Word for Windows).
    public var suppressesTopSpacing = false
    /// The settings' `compatibilityMode` (15 for Word 2013 on; nil
    /// where they name none, which Word takes for an older one). Below
    /// 15 a line's punctuation hangs and gives in a paragraph set any
    /// way; from 15 on only in a justified one.
    public var compatibilityMode: Int? = nil
    /// `w:suppressBottomSpacing` (compat): the page's last line may hang past the
    /// foot by the height it holds under its text (lab ce-s14).
    public var suppressBottomSpacing = false
    /// `w:doNotBreakWrappedTables`: a table the text wraps round (a floating
    /// one) is not parted over pages, whatever its height.
    public var doNotBreakWrappedTables = false
    /// Word for Windows, in the legacy mode (no `compatibilityMode`) and
    /// with the defaults' East Asian face a Latin theme one
    /// (`w:eastAsiaTheme` minorHAnsi): Han text after a space is one
    /// word to the next space, which goes to the next line whole and is
    /// broken by characters where it fills (Windows labs t167, t167b on
    /// zh-7773163d — its "⚫案例 2：公務人員…" items each break after
    /// "案例 "; with mode 15, or the face minorEastAsia, they fill the
    /// line).
    public var joinsHanAfterSpace = false
    /// Word's `w:useAltKinsokuLineBreakRules`: a closing mark hangs past
    /// the margin by half an em at most, not by all of itself.
    public var hangsHalf = false
    /// Whether `w:mirrorIndents` paragraphs are mirrored on odd pages
    /// (Word's older, flipped reading) — true unless the file's
    /// compatibility settings say `doNotFlipMirrorIndents`, when even
    /// pages are mirrored and odd ones set as written.
    public var flipsMirrorIndents = true
    /// Whether "automatic" paragraph spacing is the web's: 14 points,
    /// and between two paragraphs the larger of the one's space after
    /// and the other's before rather than both, with none before the
    /// document's first. Off (the settings' compatibility switch
    /// `w:doNotUseHTMLParagraphAutoSpacing`), a paragraph marked
    /// automatic has the spacing its own numbers say.
    public var htmlAutoSpacing = true
    /// The space above and below each HTML block a paragraph can name
    /// by `RichParagraphStyle.divId` (Word's web settings, `w:marTop` and
    /// `w:marBottom`), in points: a run of paragraphs of one block takes
    /// its top over the first and its bottom under the last.
    public var divMargins: [String: DivMargins] = [:]
    /// The document background (`w:background`, with its VML fill), kept
    /// as written with the parts it names. Word lays a document with one
    /// out differently — bib-chernigovka's title page sits 18pt lower and
    /// its tables a line further down on every page — so dropping it
    /// moved every page, not just its colour.
    public var backgroundXML: String? = nil
    /// The page colour a plain `w:background w:color` names (0xRRGGBB), which Word for Windows prints.
    public var backgroundColor: UInt32? = nil
    public var backgroundRels: [KeptRel] = []
    /// The file's own ids for styles the sheet knows under ours (its "1"
    /// is our Heading1), for the markup kept verbatim that still names
    /// them: a nested table's heading, a header's paragraphs. The writer
    /// defines each as a style based on ours.
    public var styleAliases: [String: String] = [:]
    /// The file's styles part as read, with `styleFileIds` (the file's id -> ours, for every paragraph style
    /// that maps to one of ours), `styleSource` (ours -> the file id that defined its look) and `styleSnapshot`
    /// (the sheet as read). A save patches only the styles that were created, changed or deleted, so basedOn,
    /// link, latent styles, aliases and rsids survive.
    public var keptStylesXML: String?
    public var styleFileIds: [String: String] = [:]
    public var styleSource: [String: String] = [:]
    public var styleSnapshot: [RichNamedStyle] = []
    /// Font families the file itself named (in its styles or its runs),
    /// written back as named. The editor's own faces are Liberation
    /// Sans/Serif/Mono and export as Arial/Times/Courier — but a file that
    /// says Liberation Serif means it, and Times New Roman's line height
    /// is not the same (table-indent's rows grew a point each).
    public var fileFonts: Set<String> = []
    /// Set by a file reader. A list paragraph the editor made gets Word's
    /// List Paragraph style on save; one read from a file keeps whatever
    /// style the file gave it, none included — bug65649's numbered
    /// headings are plain paragraphs with contextual spacing, and giving
    /// them a style the next paragraph lacked put 10pt back between them.
    public var readFromFile = false
    /// Read from a binary Word 97-2003 file (translated to .docx by the reader): rules fitted to .doc prints only apply to these.
    public var fromBinaryDoc = false
    /// The paragraph the file's document defaults alone describe (what an empty hidden end mark is sized by).
    public var docDefaultParagraph: RichParagraphStyle? = nil
    /// A text box's sub-document of a document read from a file: `readFromFile` itself is not copied there (it would switch on every Word rule in boxes);
    /// only the rules that name it opt in.
    public var fromFileTextBox = false
    /// Set on the sub-document a header or footer file is laid out as (not on cells, notes or text boxes).
    public var isHeaderFooterPart = false
    /// A page header or footer's own document (not a note's, which `isHeaderFooterPart` also marks).
    public var isPageHeaderFooterPart = false
    /// Set on the sub-document a page's HEADER (not footer) is laid out as.
    public var isPageHeaderPart = false
    /// The space after a paragraph and the space before the next are both
    /// there (Word's `w:doNotUseHTMLParagraphAutoSpacing`, in files from
    /// Word 2003 and before). Without it Word keeps the larger of the two
    /// alone, as HTML's margins collapse: 9pt after and 9pt before are 9.
    public var addsParagraphSpacing = false
    /// Word's w:titlePg: the first page uses the "first" header/footer.
    public var titlePage = false
    /// The final section's tracked change of page setup (w:sectPrChange): the old w:sectPr, serialized.
    public var sectionChange: FormatChange? = nil
    /// The kept headers and footers as paragraphs: what the layout draws
    /// on each page while the editor's one-line text for them
    /// (`header`, `footer`) is still the file's.
    public var headerFooters: [RichHeaderFooter] = []
    /// The file's footnotes, by the id the body's marks name
    /// (`NoteReference.id`), read like the body for the layout to set
    /// at the foot of the page each mark lands on; and the separator
    /// Word draws above them (its `w:separator` note's paragraphs). The
    /// file's part is still what a save writes back.
    public var footnotes: [Int: [RichParagraph]] = [:]
    public var footnoteSeparator: [RichParagraph] = []
    /// The file's endnotes, the same way, set after the body's last
    /// paragraph in the order their marks come, under their separator.
    public var endnotes: [Int: [RichParagraph]] = [:]
    public var endnoteSeparator: [RichParagraph] = []
    /// The line Word sets at the top of a page where flowed endnotes go on from the page before.
    public var endnoteContinuation: [RichParagraph] = []
    /// Endnotes set at the end of the section whose marks they are (`w:endnotePr`'s `w:pos` `sectEnd`), not the document's.
    public var endnotesAtSectionEnd = false
    /// The settings' `w:footnotePr` and `w:endnotePr` as the file writes them (where, in what form and from what number
    /// the notes are numbered); nil where the file says none. W-FN-1's Footnote and Endnote dialog edits them.
    public var footnotePropertiesXML: String? = nil
    public var endnotePropertiesXML: String? = nil
    /// The last section's own `w:footnotePr` and `w:endnotePr` (its sectPr's), as written; nil where it states none.
    /// They override the settings' for that section's notes (Footnote and Endnote > Apply changes to: This section).
    public var sectionNotesXML: String? = nil
    /// The number of the first page where the last section says one
    /// (`w:pgNumType w:start`), and how page numbers are written where it
    /// says that (`w:fmt`: "lowerRoman", "numberInDash"…).
    public var pageNumberStart: Int? = nil
    public var pageNumberFormat: String? = nil
    /// The heading level whose number a page number starts with
    /// (`w:pgNumType w:chapStyle`), and what stands between them
    /// (`w:chapSep`: "hyphen", "period", "colon", "emDash", "enDash").
    public var chapterStyle: Int? = nil
    public var chapterSeparator: String? = nil
    /// Word's w:evenAndOddHeaders: even pages use the "even" ones.
    public var evenAndOddHeaders = false
    /// Content types of `keptParts`, by package path, as the file declared
    /// them (a kept part the editor knows nothing about still needs one).
    public var keptPartTypes: [String: String] = [:]
    /// The package's own relationships the editor does not write (core,
    /// extended and custom properties, thumbnail), and the document's to
    /// `customXml` items: kept so a save carries the file's properties and
    /// bound data. Their parts are in `keptParts`.
    public var keptRootRels: [KeptRel] = []
    public var keptCustomXmlRels: [KeptRel] = []
    /// What each control bound to custom XML showed when the file was opened, by "store|path": a save writes an element
    /// back only where its control now shows something else (the XML is never rewritten from cached text).
    public var boundLoaded: [String: String] = [:]

    public static let pageField = "{PAGE}"
    public static let pageCountField = "{NUMPAGES}"

    /// `header`/`footer` with the fields filled in for page `page` (1-based).
    public static func fill(_ template: String, page: Int, pageCount: Int) -> String {
        template.replacingAll(pageField, with: String(page))
            .replacingAll(pageCountField, with: String(pageCount))
    }

    public init(paragraphs: [RichParagraph] = [RichParagraph()]) {
        self.paragraphs = paragraphs.isEmpty ? [RichParagraph()] : paragraphs
    }

    /// Plain text with paragraphs joined by `separator`.
    public init(plainText: String, style: RichParagraphStyle = .body) {
        let lines = plainText.split(separator: "\n", omittingEmptySubsequences: false)
        paragraphs = lines.map { RichParagraph(text: String($0), style: style) }
        if paragraphs.isEmpty { paragraphs = [RichParagraph()] }
    }

    public var isValid: Bool {
        !paragraphs.isEmpty && paragraphs.allSatisfy { $0.isValid }
    }

    public func plainText(separator: String = "\n") -> String {
        paragraphs.map(\.text).joined(separator: separator)
    }

    public var endPosition: RichPosition {
        RichPosition(paragraph: paragraphs.count - 1, offset: paragraphs[paragraphs.count - 1].length)
    }

    public func clamped(_ p: RichPosition) -> RichPosition {
        let para = max(0, min(p.paragraph, paragraphs.count - 1))
        let off = max(0, min(p.offset, paragraphs[para].length))
        return RichPosition(paragraph: para, offset: off)
    }

    /// The text between two positions, as paragraphs (a fragment). The first
    /// and last are partial; a copy-paste of the fragment reproduces the
    /// styles exactly.
    /// The paragraphs a selection covers: a block's cells whole, else the
    /// range from start to end.
    public func paragraphIndices(in selection: RichSelection) -> [Int] {
        if let block = selection.block {
            return paragraphs.indices.filter { paragraphs[$0].cell.map(block.contains) ?? false }
        }
        let a = clamped(selection.start), b = clamped(selection.end)
        return Array(a.paragraph ... b.paragraph)
    }

    /// The block two positions span when both are in cells of one table
    /// and not the same cell; nil otherwise.
    public func cellBlock(from a: RichPosition, to b: RichPosition) -> CellBlock? {
        guard a.paragraph < paragraphs.count, b.paragraph < paragraphs.count,
              let ca = paragraphs[a.paragraph].cell, let cb = paragraphs[b.paragraph].cell,
              ca.table == cb.table, !ca.sameCell(as: cb) else { return nil }
        var rows = min(ca.row, cb.row) ... max(ca.row + ca.rowSpan - 1, cb.row + cb.rowSpan - 1)
        var cols = min(ca.column, cb.column) ... max(ca.column + ca.span - 1, cb.column + cb.span - 1)
        // A merged cell straddling an edge pulls the rectangle out to cover
        // it whole, until nothing straddles: a block is always whole cells.
        let cells = paragraphs(inTable: ca.table).compactMap { paragraphs[$0].cell }
        var grew = true
        while grew {
            grew = false
            for c in cells where c.intersects(rows: rows, columns: cols) {
                let r = min(rows.lowerBound, c.row) ... max(rows.upperBound, c.row + c.rowSpan - 1)
                let k = min(cols.lowerBound, c.column) ... max(cols.upperBound, c.column + c.span - 1)
                if r != rows || k != cols { rows = r; cols = k; grew = true }
            }
        }
        return CellBlock(table: ca.table, rows: rows, columns: cols)
    }

    public func fragment(_ selection: RichSelection) -> [RichParagraph] {
        if selection.block != nil {
            return paragraphIndices(in: selection).map { paragraphs[$0] }
        }
        let a = clamped(selection.start)
        let b = clamped(selection.end)
        if a.paragraph == b.paragraph {
            var p = paragraphs[a.paragraph]
            p.delete(b.offset ..< p.length)
            p.delete(0 ..< a.offset)
            return [p]
        }
        var out: [RichParagraph] = []
        var first = paragraphs[a.paragraph]
        first.delete(0 ..< a.offset)
        out.append(first)
        if b.paragraph - a.paragraph > 1 {
            out.append(contentsOf: paragraphs[(a.paragraph + 1) ..< b.paragraph])
        }
        var last = paragraphs[b.paragraph]
        last.delete(b.offset ..< last.length)
        out.append(last)
        return out
    }

    public func text(in selection: RichSelection) -> String {
        fragment(selection).map(\.text).joined(separator: "\n")
    }

    // MARK: Tables

    /// Column count of `table`, from the cells present.
    public func columnCount(of table: String) -> Int {
        var cols = 0
        for p in paragraphs {
            if let c = p.cell, c.table == table { cols = max(cols, c.column + c.span) }
        }
        return max(1, cols)
    }

    /// Paragraph indices of every cell of `table`, in document order.
    public func paragraphs(inTable table: String) -> [Int] {
        paragraphs.indices.filter { paragraphs[$0].cell?.table == table }
    }

    // MARK: Whole-document counts

    /// Words as Word counts them: runs between spaces, and each East
    /// Asian character one of its own — a Chinese document of 27 pages
    /// is some fifteen thousand words, not the 71 its spaces make
    /// (seen in the status bar, 2026-10-13). The ideographic space is
    /// white space like any.
    /// (A table nested in a cell is body text, as in Word: its cells' words count too.)
    public var wordCount: Int {
        var count = 0
        for p in paragraphs {
            if let inner = p.nestedTableParagraphs { count += RichDocument(paragraphs: inner).wordCount }
            count += Self.words(in: p.text)
        }
        return count
    }

    /// The words of one paragraph's text, as `wordCount` counts them.
    public static func words(in text: String) -> Int {
        var count = 0, inWord = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                inWord = false
            } else if _countsAlone(scalar.value) {
                inWord = false
                count += 1
            } else if !inWord {
                inWord = true
                count += 1
            }
        }
        return count
    }

    private static func _countsAlone(_ u: UInt32) -> Bool {
        switch u {
        case 0x1100 ... 0x11FF, 0x2E80 ... 0x9FFF, 0xAC00 ... 0xD7FF, 0xF900 ... 0xFAFF, 0xFE30 ... 0xFE4F,
             0xFF00 ... 0xFFEF, 0x20000 ... 0x3FFFF: return true
        default: return false
        }
    }

    public var characterCount: Int {
        paragraphs.reduce(0) { $0 + $1.text.count + ($1.nestedTableParagraphs.map { RichDocument(paragraphs: $0).characterCount } ?? 0) }
    }
}

/// `wordCount` and `characterCount` for a document asked after every key: each paragraph's counts are kept with its text
/// and counted again only when the text is another (the status bar's count was a tenth of a 177-page document's keystroke).
public final class RichTextCounts {
    private var texts: [String] = []
    private var words: [Int] = []
    private var characters: [Int] = []
    public init() {}

    public func counts(_ document: RichDocument) -> (words: Int, characters: Int) {
        let n = document.paragraphs.count
        if texts.count != n {
            texts = Array(repeating: "", count: n)
            words = Array(repeating: 0, count: n)
            characters = Array(repeating: 0, count: n)
        }
        var w = 0, c = 0
        for i in 0 ..< n {
            if let inner = document.paragraphs[i].nestedTableParagraphs {
                let d = RichDocument(paragraphs: inner)
                w += d.wordCount; c += d.characterCount
            }
            let text = document.paragraphs[i].text
            if text != texts[i] {
                texts[i] = text
                words[i] = RichDocument.words(in: text)
                characters[i] = text.count
            }
            w += words[i]; c += characters[i]
        }
        return (w, c)
    }
}

extension RichParagraph {
    /// The cells' paragraphs of a table nested in a cell, set as a block (`keptTable` with a growing box), or nil.
    public var nestedTableParagraphs: [RichParagraph]? {
        guard cell != nil, keptTable != nil, let box = image?.textBox, box.growsToFit else { return nil }
        return box.paragraphs
    }
}

/// An HTML block's margins above and below, in points (`RichDocument.divMargins`).
public struct DivMargins: Hashable, Codable, Sendable {
    public var top: Double
    public var bottom: Double
    public init(top: Double, bottom: Double) { self.top = top; self.bottom = bottom }
}


extension Dictionary where Key == String, Value == ImageAttachment {
    /// The images in the order they were made (document order), not the dictionary's: a walk that
    /// shows in the layout must not depend on UUID keys and the process's hash seed.
    public var inOrder: [ImageAttachment] { values.sorted { $0.seq < $1.seq } }
}
