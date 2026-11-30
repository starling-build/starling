// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// RichLayout, part "Span+Frame": the state of one `_spanStyled` call (once its locals), as a class, so its steps can be methods in separate files.
// A pure move: the bodies are as they were; the locals are these fields.

import Flutter
import FlutterSwiftBridge
import Foundation

// The fields are unchecked for exclusive access (`@exclusivity(unchecked)`): they were the call's locals, which Swift
// checks when compiling, at no cost; as class fields every read and write took a runtime check (swift_beginAccess, 4%
// of a Chinese document's layout). The frame lives for one call on one thread and never escapes it.
final class _StyledFrame {
    unowned let rl: RichLayout
    @exclusivity(unchecked) var ctx: _SpanCtx
    let rawText: Substring
    let base: Int
    let next: Character?
    let symbolsShown: Bool
    @exclusivity(unchecked) var run: CharStyle
    let p: RichParagraph
    let index: Int?
    let document: RichDocument
    let textWidth: _SpanWidth
    let lead: Double
    let adjust: [Int: Double]
    let held: Set<Int>
    let fitProbe: Bool
    let autoSpaces: ((Int, Double) -> Void)?
    let capped: (Substring, CharStyle, TextStyle) -> [TextSpan]
    let eaFaceOffset: (Character, Character?, Int, Int) -> Int
    let breaksAtQuotes: Bool
    let fullQuotes: Bool
    let hanJoins: Set<Int>
    let heldSpaces: Set<Int>
    let kinsokuOff: Bool
    let koreanSpaces: Set<Int>
    let koreanTokenJoins: Set<Int>
    let lineSize: (size: Double, blank: Bool)?
    let mixedRubyRaise: Double
    let named: RichNamedStyle?
    let openerBeforeLatin: Bool
    let pausesOpenLines: Bool
    let percentStarts: Bool
    let pitch: Double?
    let plainNoLineRules: Bool
    let raised: [Bool]
    let thaiJoins: Set<Int>
    let thaiParagraph: Bool
    let traditionalLists: Bool
    let vertical: Bool
    let wholeRaised: Bool
    let wideIndicWords: [Range<Int>]
    let windowsCounted: Set<Int>
    let mixedLatinFaces: Bool
    let trailingSpaces: Int
    // (locals)
    @exclusivity(unchecked) var hyphenFace: String? = nil
    @exclusivity(unchecked) var bidiLanguage: String = ""
    @exclusivity(unchecked) var wasRightToLeft: Bool = false
    @exclusivity(unchecked) var moved: String? = nil
    @exclusivity(unchecked) var stackHung: String? = nil
    @exclusivity(unchecked) var hung: String? = nil
    @exclusivity(unchecked) var spaceBeforeDanda: Bool = false
    @exclusivity(unchecked) var text0: Substring!
    @exclusivity(unchecked) var text: Substring!
    @exclusivity(unchecked) var latinFace: RichResolvedFace? = nil
    @exclusivity(unchecked) var highFace: RichResolvedFace? = nil
    @exclusivity(unchecked) var hint: String? = nil
    @exclusivity(unchecked) var eaFaceIsLatin: Bool = false
    @exclusivity(unchecked) var eaNamedNone: Bool = false
    @exclusivity(unchecked) var eaUnnamedLetters: Bool = false
    @exclusivity(unchecked) var hinted: Bool = false
    @exclusivity(unchecked) var hAnsiFace: RichResolvedFace? = nil
    @exclusivity(unchecked) var latinDash: Bool = false
    @exclusivity(unchecked) var eastDash: Bool = false
    @exclusivity(unchecked) var em: Double = 0
    @exclusivity(unchecked) var wScale: Double = 0
    @exclusivity(unchecked) var closes: Bool = false
    @exclusivity(unchecked) var lineRulesOff: Bool = false
    @exclusivity(unchecked) var classed: Bool = false
    @exclusivity(unchecked) var narrowLatinInRTL: Bool = false
    @exclusivity(unchecked) var styles: [Int: TextStyle] = [:]
    @exclusivity(unchecked) var ownGridSay: Bool = false
    @exclusivity(unchecked) var runOffGrid: Bool = false
    @exclusivity(unchecked) var cellFix: Double = 0
    @exclusivity(unchecked) var grid: Double? = nil
    @exclusivity(unchecked) var latinCell: Double? = nil
    @exclusivity(unchecked) var latinGrid: Double? = nil
    @exclusivity(unchecked) var ideographGrid: Double? = nil
    @exclusivity(unchecked) var spacing: Double = 0
    @exclusivity(unchecked) var doubles: Bool = false
    @exclusivity(unchecked) var subsetFace: RichResolvedFace? = nil
    @exclusivity(unchecked) var uncovered: (String, Set<UInt32>)? = nil
    @exclusivity(unchecked) var chain: [(family: String, covers: Set<UInt32>?)]? = nil
    @exclusivity(unchecked) var chainAt: Int? = nil
    @exclusivity(unchecked) var cambriaWidth: Double = 0
    @exclusivity(unchecked) var latinShapes: Bool = false
    @exclusivity(unchecked) var tcFit: Bool = false
    @exclusivity(unchecked) var fitGroup: (points: Double, id: String)? = nil
    @exclusivity(unchecked) var fitPitch: Double? = nil
    @exclusivity(unchecked) var fitBusy: Bool = false
    @exclusivity(unchecked) var plainPiece: Bool = false
    @exclusivity(unchecked) var latinNoScale: Bool = false
    @exclusivity(unchecked) var latinFaceNamed: Bool = false
    @exclusivity(unchecked) var fitNone: Bool = false
    @exclusivity(unchecked) var fitLastSingle: Bool = false
    @exclusivity(unchecked) var fitLastEnd: Int = 0
    @exclusivity(unchecked) var kokilaLatin: Bool = false
    @exclusivity(unchecked) var malgunLatin: Bool = false
    @exclusivity(unchecked) var aumsLatin: Bool = false
    @exclusivity(unchecked) var yuOfMissingHangul: Bool = false
    @exclusivity(unchecked) var aumsYuInIndic: Bool = false
    @exclusivity(unchecked) var aumsSpaces: Bool = false
    @exclusivity(unchecked) var mangalLatinSpace: Bool = false
    @exclusivity(unchecked) var utsaahLatin: Bool = false
    @exclusivity(unchecked) var namedFace: String? = nil
    @exclusivity(unchecked) var namedKalimati: Bool = false
    @exclusivity(unchecked) var indic: (face: String, scale: Double)? = nil
    @exclusivity(unchecked) var complexFaceOfRun: RichResolvedFace? = nil
    @exclusivity(unchecked) var joinedFace: RichResolvedFace? = nil
    @exclusivity(unchecked) var complexSpaceFace: RichResolvedFace? = nil
    @exclusivity(unchecked) var notoStyle: TextStyle? = nil
    @exclusivity(unchecked) var segoeStyle: TextStyle? = nil
    @exclusivity(unchecked) var devanagariStyles: [String: TextStyle?] = [:]
    @exclusivity(unchecked) var spans: [TextSpan] = []
    @exclusivity(unchecked) var start: Substring.Index = "".startIndex
    @exclusivity(unchecked) var current: Int? = nil
    @exclusivity(unchecked) var offset: Int = 0
    @exclusivity(unchecked) var i: Substring.Index = "".startIndex
    @exclusivity(unchecked) var compatJoinerAfter: TextStyle? = nil
    @exclusivity(unchecked) var shownCaps: Bool = false
    @exclusivity(unchecked) var ch: Character! {
        // (Its one scalar, decoded once: the per-character rules ask `ch.isScalar` dozens of times a character.)
        didSet { chScalar = Character._oneScalar(ch) }
    }
    @exclusivity(unchecked) var chScalar: UInt32 = Character._noScalar
    /// `ch.isScalar(u)`, from the scalar decoded when `ch` was set.
    @inline(__always) func chIs(_ u: Unicode.Scalar) -> Bool { Character._scalarIs(chScalar, ch, u) }
    @exclusivity(unchecked) var after: Substring.Index = "".startIndex
    @exclusivity(unchecked) var following: Character? = nil
    @exclusivity(unchecked) var ea: Bool = false
    @exclusivity(unchecked) var kind: Int = 0
    @exclusivity(unchecked) var insideWide: Bool = false
    @exclusivity(unchecked) var myanmarJoin: Bool = false
    @exclusivity(unchecked) var narrowFamily: String? = nil
    @exclusivity(unchecked) var narrowQuotes: Bool = false
    @exclusivity(unchecked) var quote: Bool = false
    @exclusivity(unchecked) var blank: Double = 0
    @exclusivity(unchecked) var blankShown: Double = 0
    @exclusivity(unchecked) var led: Bool = false
    @exclusivity(unchecked) var extra: Double = 0
    @exclusivity(unchecked) var glyphSqueeze: Double = 0   // (and what the squeeze takes off the glyph's own advance, put back as spacing when it is drawn: the fit counts the measured advance)
    @exclusivity(unchecked) var glyphScale: Double = 1   // (Slides: the stand-in glyph drawn at the measured advance, `RichTextTheme.scalesGlyphsToTables`)
    @exclusivity(unchecked) var nbspHAnsi: Bool = false
    @exclusivity(unchecked) var malgunDigit: Bool = false
    @exclusivity(unchecked) var jisLatin1: Bool = false

    init(_ rl: RichLayout, _ ctx: _SpanCtx, _ rawText: Substring, _ run: CharStyle, base: Int, next: Character?, symbolsShown: Bool) {
        self.rl = rl; self.theme = rl.theme; self.ctx = ctx; self.rawText = rawText; self.run = run; self.base = base; self.next = next; self.symbolsShown = symbolsShown
        self.p = ctx.p
        self.index = ctx.index
        self.document = ctx.document
        self.textWidth = ctx.textWidth
        self.lead = ctx.lead
        self.adjust = ctx.adjust
        self.held = ctx.held
        self.fitProbe = ctx.fitProbe
        self.autoSpaces = ctx.autoSpaces
        self.capped = ctx.capped
        self.eaFaceOffset = ctx.eaFaceOffset
        self.breaksAtQuotes = ctx.breaksAtQuotes
        self.fullQuotes = ctx.fullQuotes
        self.hanJoins = ctx.hanJoins
        self.heldSpaces = ctx.heldSpaces
        self.kinsokuOff = ctx.kinsokuOff
        self.koreanSpaces = ctx.koreanSpaces
        self.koreanTokenJoins = ctx.koreanTokenJoins
        self.lineSize = ctx.lineSize
        self.mixedRubyRaise = ctx.mixedRubyRaise
        self.named = ctx.named
        self.openerBeforeLatin = ctx.openerBeforeLatin
        self.pausesOpenLines = ctx.pausesOpenLines
        self.percentStarts = ctx.percentStarts
        self.pitch = ctx.pitch
        self.plainNoLineRules = ctx.plainNoLineRules
        self.raised = ctx.raised
        self.thaiJoins = ctx.thaiJoins
        self.thaiParagraph = ctx.thaiParagraph
        self.traditionalLists = ctx.traditionalLists
        self.vertical = ctx.vertical
        self.wholeRaised = ctx.wholeRaised
        self.wideIndicWords = ctx.wideIndicWords
        self.windowsCounted = ctx.windowsCounted
        self.mixedLatinFaces = ctx.mixedLatinFaces
        self.trailingSpaces = ctx.trailingSpaces
    }
    // (Held, not read through `rl` at each use: `rl` is unowned and the theme's count is kept in a side table, so
    // each read took the slow retain and release, 6% of laying out bug65649.)
    let theme: RichTextTheme
    func eastAsianFaceIsLatin(atOffset o: Int) -> Bool { ctx.eastAsianFaceIsLatin(o) }
    func runHinted(atOffset o: Int) -> Bool { ctx.runHinted(o) }
    var paragraphLatinOwner: String? { ctx.paragraphLatinOwnerFn() }
    // forwarders to RichLayout
    func _spanStyled(_ ctx: inout _SpanCtx, _ rawText: Substring, _ run: CharStyle, at base: Int = 0, next: Character? = nil, symbolsShown: Bool = false) -> [TextSpan] { rl._spanStyled(&ctx, rawText, run, at: base, next: next, symbolsShown: symbolsShown) }
    func _normalChar(_ document: RichDocument) -> CharStyle? { rl._normalChar(document) }
    func _glyphWidth(_ style: TextStyle, _ ch: Character) -> Double { rl._glyphWidth(style, ch) }
    func _px(_ points: Double) -> Double { rl._px(points) }
    func _px(_ points: _SpanWidth) -> _SpanWidth { rl._px(points) }
    func _indicSpaceStyle(base: TextStyle, spaceEm: Double, unit: Double, glyph: String = " ") -> TextStyle { rl._indicSpaceStyle(base: base, spaceEm: spaceEm, unit: unit, glyph: glyph) }
    func _lineJoiner(_ run: CharStyle, _ named: RichNamedStyle?, _ own: TextStyle, _ paragraph: RichParagraphStyle, _ pitch: Double?, _ scale: Double, ascent ems: Double, descent emsDown: Double, spacing: Bool = true, belowOnly: Bool = false, evenExtra: Bool = false) -> TextStyle? { rl._lineJoiner(run, named, own, paragraph, pitch, scale, ascent: ems, descent: emsDown, spacing: spacing, belowOnly: belowOnly, evenExtra: evenExtra) }
    func _clusterFitted(_ w: Substring, base: TextStyle, authored: Double, table: [String: Double], flatScale: Double, conjunctRatio: Double? = 0.85, block: UInt32 = 0x900, lowVowelsZero: Bool = false, spaceMarks: Bool = false) -> (style: TextStyle, flat: TextStyle)? { rl._clusterFitted(w, base: base, authored: authored, table: table, flatScale: flatScale, conjunctRatio: conjunctRatio, block: block, lowVowelsZero: lowVowelsZero, spaceMarks: spaceMarks) }
    func _wordWidth(_ style: TextStyle, _ word: String) -> Double { rl._wordWidth(style, word) }
    func _verticalBody(_ i: Int) -> Bool { rl._verticalBody(i) }
    func _spaceWidth(_ style: TextStyle) -> Double { rl._spaceWidth(style) }
    func _asciiRunInMissingBengaliFace(_ run: CharStyle, _ named: RichNamedStyle?, _ document: RichDocument, _ text: Substring, _ paragraphText: String) -> Bool { rl._asciiRunInMissingBengaliFace(run, named, document, text, paragraphText) }
    func _shonarSpaced(_ w: Substring, base: TextStyle, authored: Double) -> TextStyle? { rl._shonarSpaced(w, base: base, authored: authored) }
    func _isSolaimanLipi(_ run: CharStyle, _ named: RichNamedStyle?, _ document: RichDocument) -> Bool { rl._isSolaimanLipi(run, named, document) }
    func _grid(_ i: Int?, _ document: RichDocument) -> (pitch: Double?, chars: Double?) { rl._grid(i, document) }
    func _yuLatinOfMissingHangulFace(_ run: CharStyle, _ named: RichNamedStyle?, _ document: RichDocument) -> Bool { rl._yuLatinOfMissingHangulFace(run, named, document) }
    func _shonarLatinRunFace(_ run: CharStyle, _ named: RichNamedStyle?, _ document: RichDocument, _ paragraphText: String) -> String? { rl._shonarLatinRunFace(run, named, document, paragraphText) }
    func _pairAdvance(_ style: TextStyle, _ ch: Character, _ next: Character) -> Double { rl._pairAdvance(style, ch, next) }
    func _bareAdvance(_ style: TextStyle, _ ch: Character) -> Double { rl._bareAdvance(style, ch) }
    func _pairKern(_ style: TextStyle, _ ch: Character, _ next: Character) -> Double { rl._pairKern(style, ch, next) }
    var _narrowQuoteMemo: [String: Bool] { get { rl._narrowQuoteMemo } set { rl._narrowQuoteMemo = newValue } _modify { yield &rl._narrowQuoteMemo } }
    func _namedMetricFace(_ run: CharStyle, _ named: RichNamedStyle?, _ document: RichDocument, _ text: Substring) -> String? { rl._namedMetricFace(run, named, document, text) }
    func _kokilaLatinStyle(_ seg: Substring, base: TextStyle, px: Double) -> TextStyle { rl._kokilaLatinStyle(seg, base: base, px: px) }
    var _hyphenShown: [Int: Set<Int>] { get { rl._hyphenShown } set { rl._hyphenShown = newValue } _modify { yield &rl._hyphenShown } }
    var _hyphenPoints: [Int: Set<Int>] { get { rl._hyphenPoints } set { rl._hyphenPoints = newValue } _modify { yield &rl._hyphenPoints } }
    func _gridCellBase(_ i: Int?, _ document: RichDocument) -> Double? { rl._gridCellBase(i, document) }
    var _yuEndKern: [Int: [Int: Double]] { get { rl._yuEndKern } set { rl._yuEndKern = newValue } _modify { yield &rl._yuEndKern } }
    var _topLiftBig: Double? { get { rl._topLiftBig } set { rl._topLiftBig = newValue } _modify { yield &rl._topLiftBig } }
    var _vrubyPlain: (ascent: Double, descent: Double, size: Double)? { get { rl._vrubyPlain } set { rl._vrubyPlain = newValue } _modify { yield &rl._vrubyPlain } }
    var _trailCut: [Int: Int] { get { rl._trailCut } set { rl._trailCut = newValue } _modify { yield &rl._trailCut } }
    func _tamilVijaya(_ cs: String?, _ named: RichNamedStyle?, _ document: RichDocument) -> Bool { rl._tamilVijaya(cs, named, document) }
    func _segoeJoiner(_ run: CharStyle, _ named: RichNamedStyle?, _ own: TextStyle, _ paragraph: RichParagraphStyle, _ pitch: Double?, _ scale: Double) -> TextStyle? { rl._segoeJoiner(run, named, own, paragraph, pitch, scale) }
    func _rubyShiftApplies(_ p: RichParagraph, named: RichNamedStyle?, ruby: CharStyle, pitch: Double?) -> Bool { rl._rubyShiftApplies(p, named: named, ruby: ruby, pitch: pitch) }
    func _notoJoiner(_ noto: CharStyle, _ notoStyle: TextStyle, _ run: CharStyle, _ named: RichNamedStyle?, _ own: TextStyle, _ paragraph: RichParagraphStyle, _ pitch: Double?, _ scale: Double) -> TextStyle? { rl._notoJoiner(noto, notoStyle, run, named, own, paragraph, pitch, scale) }
    func _malgunAlternate(_ family: String?, _ document: RichDocument) -> Bool { rl._malgunAlternate(family, document) }
    func _listIndents(_ p: RichParagraph, _ document: RichDocument) -> (left: Double, hanging: Double)? { rl._listIndents(p, document) }
    func _jisLatin1Symbol(_ ch: Character, theme: RichTextTheme, run: CharStyle, named: RichNamedStyle?, document: RichDocument, hint: String?) -> Bool { rl._jisLatin1Symbol(ch, theme: theme, run: run, named: named, document: document, hint: hint) }
    var _hanChunks: [Int: Set<Int>] { get { rl._hanChunks } set { rl._hanChunks = newValue } _modify { yield &rl._hanChunks } }
    func _glyphCount(_ style: TextStyle, _ ch: Character) -> Int { rl._glyphCount(style, ch) }
    func _closesUpMarks(_ run: CharStyle, _ named: RichNamedStyle?, _ document: RichDocument) -> Bool { rl._closesUpMarks(run, named, document) }
    func gridPitchIsNil(_ pitch: Double?) -> Bool { rl.gridPitchIsNil(pitch) }
    var scale: Double { get { rl.scale } set { rl.scale = newValue } _modify { yield &rl.scale } }
    var fontScale: Double { get { rl.fontScale } set { rl.fontScale = newValue } _modify { yield &rl.fontScale } }

}
