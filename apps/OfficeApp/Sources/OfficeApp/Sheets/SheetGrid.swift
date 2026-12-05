// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The grid: one CustomPaint draws the visible window of a sheet — row and
// column headers, gridlines, values, the selection — straight from the
// model, so a screen of cells costs one paint, not thousands of widgets.
// The framework has no 2D viewport, so scrolling is this view's own
// offset, moved by the wheel, the trackpad and the keyboard.
//
// Editing is drawn here too, as Excel has it: typing on a selected cell
// replaces it ("Enter" mode: the arrows commit and move), F2 or a double
// click edits what is there ("Edit" mode: the arrows move the caret).
// One focus node takes every key, so there is no hand-off between a
// grid and an editor widget to get wrong.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// Sizes along one axis: a default, and the rows or columns that differ.
struct GridAxis {
    let def: Double
    /// The indices with their own size, ascending, their sizes, and how far
    /// each one starts from where it would at the default size.
    private let _keys: [Int]
    private let _sizes: [Double]
    private let _shift: [Double]

    init(def: Double, overrides: [Int: Double], hidden: Set<Int> = [], scale: Double) {
        self.def = def * scale
        var all = overrides
        for i in hidden { all[i] = 0 }
        let sorted = all.sorted { $0.key < $1.key }
        _keys = sorted.map(\.key)
        _sizes = sorted.map { $0.value * scale }
        var shift: [Double] = []
        shift.reserveCapacity(sorted.count)
        var acc = 0.0
        for s in _sizes { shift.append(acc); acc += s - self.def }
        _shift = shift
    }

    /// The first position in `_keys` at or past `i`.
    private func _lower(_ i: Int) -> Int {
        var lo = 0, hi = _keys.count
        while lo < hi { let mid = (lo + hi) / 2; if _keys[mid] < i { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    func size(_ i: Int) -> Double {
        let n = _lower(i)
        return n < _keys.count && _keys[n] == i ? _sizes[n] : def
    }

    /// Distance from index 0's start to index `i`'s start.
    func start(_ i: Int) -> Double {
        let n = _lower(i)
        let extra = n < _keys.count ? _shift[n] : (_keys.isEmpty ? 0 : _shift[n - 1] + _sizes[n - 1] - def)
        return Double(i) * def + extra
    }

    /// The index whose span contains `x` (x ≥ 0). Zero-sized (hidden)
    /// indices contain nothing.
    func index(at x: Double) -> Int {
        // The last override starting at or before x.
        var lo = 0, hi = _keys.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(_keys[mid]) * def + _shift[mid] <= x { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return Int(max(0, x) / def) }
        let n = lo - 1
        let s = Double(_keys[n]) * def + _shift[n]
        if x < s + _sizes[n] { return _keys[n] }
        return _keys[n] + 1 + Int((x - s - _sizes[n]) / def)
    }
}

/// The cell being edited.
struct CellEdit {
    var cell: CellAddress
    var text: [Character]
    var caret: Int
    /// Typing replaced the cell: the arrows commit and move on.
    var enterMode: Bool
    /// Typing replaced the cell: what it held, runs and reading guides, goes.
    var replaced = false
    /// The other end of a selection that runs from here to the caret (nil: none).
    var anchor: Int? = nil

    /// The selected characters, if any.
    var selection: Range<Int>? {
        guard let a = anchor, a != caret else { return nil }
        let lo = min(a, caret, text.count), hi = min(max(a, caret), text.count)
        return lo < hi ? lo ..< hi : nil
    }

    /// Each character's own font (a run's, `text` empty; all nil: the cell's) while the cell holds a rich string or part of
    /// it was formatted here; nil for plain text. Matched to `text` by `syncFormats()`, since every edit changes `text` alone.
    var formats: [RichRun]? = nil
    /// The text `formats` was last matched to.
    var formatsText: [Character] = []

    /// Matches `formats` to an edited `text`: the characters kept before and after the change keep their fonts, and those
    /// typed take the font of the character before them (the first one's, at the start), as Excel's editor does.
    mutating func syncFormats() {
        guard let f = formats, formatsText != text else { return }
        formats = RichRun.remap(f, from: formatsText, to: text)
        formatsText = text
    }

    /// The runs `formats` makes of `text`: characters of one font together; nil when it is all in the cell's own font.
    func runs() -> [RichRun]? {
        guard let f = formats, formatsText == text, text.first != "=" else { return nil }
        return RichRun.runs(of: text, f)
    }

    /// Removes the selection and puts the caret where it was; false if none.
    mutating func deleteSelection() -> Bool {
        defer { anchor = nil }
        guard let r = selection else { return false }
        text.removeSubrange(r)
        caret = r.lowerBound
        return true
    }
}

/// Where a right click landed: the menu differs for headers.
enum GridMenuArea: Equatable { case cells, columns, rows, drawing(Int) }

final class SheetGrid: StatefulWidget {
    let controller: WorkbookController
    let zoom: Double
    /// The editor's text changed (the formula bar mirrors it), or nil when
    /// editing ended.
    let onEditText: (String?) -> Void
    /// A chord the grid does not handle itself (the shell's ⌘S, ⌘O…).
    let onShortcut: (Character, KeyChordTracker) -> Bool
    let onStatus: (String) -> Void
    /// A right click, at a global position, after the selection was
    /// moved under it (when it was not already inside).
    let onContextMenu: (Offset, GridMenuArea) -> Void
    /// A filter dropdown was pressed: where to open its menu (global), and the column.
    /// A filter arrow tapped: where, its column, and the table it belongs to (nil: the sheet's filter).
    let onFilterMenu: (Offset, Int, Int?) -> Void
    /// A validation list's arrow was pressed: where (global), the cell, its choices.
    let onListMenu: (Offset, CellAddress, [String]) -> Void
    /// The Paste Options button was pressed: where to open its menu (global).
    let onPasteOptions: (Offset) -> Void
    /// Two fingers pinch: the factor to multiply the zoom by.
    let onZoom: (Double) -> Void

    init(key: (any Key)? = nil, controller: WorkbookController, zoom: Double,
         onEditText: @escaping (String?) -> Void,
         onShortcut: @escaping (Character, KeyChordTracker) -> Bool,
         onStatus: @escaping (String) -> Void,
         onContextMenu: @escaping (Offset, GridMenuArea) -> Void = { _, _ in },
         onFilterMenu: @escaping (Offset, Int, Int?) -> Void = { _, _, _ in },
         onListMenu: @escaping (Offset, CellAddress, [String]) -> Void = { _, _, _ in },
         onPasteOptions: @escaping (Offset) -> Void = { _ in },
         onZoom: @escaping (Double) -> Void = { _ in }) {
        self.controller = controller
        self.zoom = zoom
        self.onEditText = onEditText
        self.onShortcut = onShortcut
        self.onStatus = onStatus
        self.onContextMenu = onContextMenu
        self.onFilterMenu = onFilterMenu
        self.onListMenu = onListMenu
        self.onPasteOptions = onPasteOptions
        self.onZoom = onZoom
        super.init(key: key)
    }

    override func createState() -> State<StatefulWidget> { SheetGridState() }
}

final class SheetGridState: State<StatefulWidget>, TextInputClient {
    /// Screen pixels (192 dpi) of a wrapped cell's column that Excel does not fit text into:
    /// a fixed part and a share of the column (the text lays out about 1.5% wider than its
    /// whole-pixel advances sum to). Fitted to Excel's print of the wrap-room lab, rows in
    /// columns of 105 to 600 px, whose pad runs 9, 10, 11, 12, 14, 16.5 px, and to
    /// no_drawing_patriarch's 416 px URLs (room 397-402).
    static let screenFitPad = 7.5
    /// The least pad: 52716's rows and CVLKRA-KYC's remarks, in columns of 105-160 px, fit at 11 where the lab's rows fit at 10.
    static let screenFitFloor = 11.0
    static let screenFitShare = 0.0145
    let focus = FocusNode(debugLabel: "sheet grid")
    private let _chords = KeyChordTracker()
    /// Control (or Command) is down now: Ctrl+drag on a sheet tab copies.
    var controlHeld: Bool { _chords.control || _chords.primary }
    /// Ctrl+click (Cmd+click on a Mac) adds a range to the selection, as Excel's.
    private var _addsRange: Bool { _chords.primary && !_chords.shift }
    /// The platform's text-input plugin, for composed input (Chinese…),
    /// dead keys and press-and-hold accents: attached while the grid has
    /// focus. Its edits open the cell as typing does; with it attached the
    /// typed characters arrive from it and `_key` declines them.
    private var _ime: TextInputConnection? = nil
    /// The input method's marked text in the editor, underlined.
    private var _composing: Range<Int>? = nil
    let _repaint = ChangeNotifier()
    private var _painter: _GridPainter! = nil
    private weak var _box: RenderBox?
    private(set) var size = Size.zero
    /// Scroll offset of the cell area, in logical pixels.
    var scrollX = 0.0
    var scrollY = 0.0
    private(set) var edit: CellEdit? = nil {
        didSet {
            if edit == nil, oldValue != nil { _touchEditing = false; _dismissEditMenu() }
            // A font change while characters are selected goes on them alone (Excel's partial formatting).
            if edit == nil { controller.editFont = nil; controller.editStyle = nil }
            else if oldValue == nil {
                controller.editFont = { [weak self] change in self?.formatSelection(change) ?? false }
                controller.editStyle = { [weak self] in self?.selectionStyle() }
            }
        }
    }
    /// The formula-name list (X-CE-1): the highlighted row, and the text it was dismissed for with Escape.
    private var _completeIndex = 0
    private var _completeDismissedFor: String? = nil
    /// The names offered for the word before the caret, nil when none (or Escape closed the list for this text).
    var completion: FormulaHelp.Completion? {
        guard let e = edit, e.selection == nil, String(e.text) != _completeDismissedFor else { return nil }
        return FormulaHelp.completion(e.text, caret: e.caret)
    }
    /// Alt+Down's list of the column's words, and the highlighted one (X-CE-1).
    private var _pick: [String]? = nil
    private var _pickIndex = 0
    /// The rest of a word already in the column that the typed text begins, shown grey after the caret.
    var columnGhost: String? {
        guard let e = edit, e.selection == nil, e.caret == e.text.count else { return nil }
        return controller.columnSuggestion(for: String(e.text), at: e.cell)
    }
    /// A finger is editing the cell: the caret and selection carry handles.
    private var _touchEditing = false
    private var _editMenuUp = false
    private var _editPress = 0
    private var _drag: _Drag? = nil
    /// A finger has touched the grid (or the device is touch-first): the fill handle is drawn as a knob a finger can
    /// take, and the drawing handles reach a finger's width.
    private(set) var _touchSeen = SystemDisplay.current.touchFirst
    /// Touch: the bottom-right grip is the fill handle for the next drag (the menu's Drag to Fill), as on Excel for the
    /// iPad; otherwise a finger's two corner grips stretch the selection.
    private(set) var touchFill = false
    func beginTouchFill() { touchFill = true; _repaint.notifyListeners() }
    /// A finger went down on a drawing that was not selected: the drawing a tap on release would select (a drag
    /// scrolls instead).
    private var _pendingDrawingTap: Int?

    /// Whether a press on a chart or picture starts moving it (or its handle's resize): a mouse always does; a finger
    /// only on one that is already selected, since a finger on any other drawing is trying to scroll the sheet.
    static func drawingPressDrags(touch: Bool, wasSelected: Bool) -> Bool { !touch || wasSelected }
    /// The drawing a finger touched that is not selected, to be picked (not selected alone) when the tap lifts.
    private var _pendingDrawingPick = false
    /// The other selected drawings and where they stood when a move began, so they travel with the one under the pointer.
    private var _groupStart: [(index: Int, anchor: SheetAnchor, frame: (x: Double, y: Double, width: Double, height: Double))] = []
    /// Fingers down, by pointer id, for a pinch; and the last distance between two.
    private var _fingers: [Int: Offset] = [:]
    private var _pinchLast: Double? = nil
    /// A pinch is under way or just ended: the fingers lifting select nothing.
    private var _pinched = false
    /// A finger held on a cell opens the right-click menu (0.5 s, in place); so do two fingers that land and lift in place.
    private var _longGen = 0
    private var _firstDown: (local: Offset, global: Offset)? = nil
    private var _twoTap: (at: Double, local: Offset, global: Offset, distance: Double)? = nil
    private var _lastClick: (cell: CellAddress, at: Double)? = nil
    /// X-OB-1: the shape typed in, and the last press on a shape (two within 0.4 s type in it).
    var _shapeEdit: SheetShapeEdit? = nil
    var _lastShapeClick: (index: Int, at: Double)? = nil
    /// A finger pressed on the shape already selected (alone): if it lifts without moving it, the shape opens for typing.
    private var _tapTypes: Int? = nil
    /// The noted cell under the pointer: its note shows beside it.
    private var _hoverNote: CellAddress? = nil
    /// The last press on a header border (column or row, and which), for
    /// double-click autofit.
    private var _lastBorder: (axis: WorkbookController.Axis, index: Int, at: Double)? = nil
    /// The last press on the fill handle (double-click fills down), and
    /// where this one began: the fill follows the pointer only once it has
    /// moved, since the handle's grip reaches past the selection's edge and
    /// a click there used to fill the next cell over.
    private var _lastFillPress: Double? = nil
    private var _fillFrom: Offset? = nil
    let texts = _TextCache()

    private enum _Drag {
        case cells
        /// Insert → Shapes / Text Box: the frame being drawn, corner to corner (local points).
        case newShape(start: Offset, now: Offset)
        /// A split bar (1 vertical, 2 horizontal, 3 both where they cross) being moved.
        case splitBar(which: Int)
        /// A finger in the open cell editor: where it landed (a character index),
        /// whether it has moved (a drag then selects), and where the caret was.
        case editTouch(index: Int, moved: Bool, caretBefore: Int)
        /// A selection or caret knob under a finger.
        case editHandle
        /// A finger on a plain cell: a drag scrolls the sheet, a tap (no movement) selects.
        case touchScroll(start: Offset, last: Offset, moved: Bool, cell: CellAddress)
        case columns(anchor: Int)
        case rows(anchor: Int)
        case resizeColumn(col: Int, startX: Double, startWidth: Double)
        case resizeRow(row: Int, startY: Double, startHeight: Double)
        /// Page Break Preview: a cut line dragged from `at` to `to` (a row or column index).
        case pageBreak(isRow: Bool, at: Int, to: Int)
        /// The fill handle: the range it would fill so far.
        case fill(target: CellRange)
        /// A finger on a corner grip of the selection: the range runs from `anchor`, the opposite corner, to the finger.
        case selectionGrip(anchor: CellAddress)
        /// Pointing at cells for a formula being typed: where the
        /// reference text starts in the editor, and the anchor cell.
        case point(textStart: Int, anchor: CellAddress)
        /// Moving (handle nil) or resizing a picture or chart: its frame in
        /// points and its anchor when the drag began, and where it began.
        case drawing(index: Int, handle: Int?, frame: (x: Double, y: Double, width: Double, height: Double),
                     anchor: SheetAnchor, start: Offset)
    }
    /// The fill handle's outline while it is dragged.
    private(set) var fillTarget: CellRange? = nil
    /// The cells last copied or cut, framed with dashes until they are
    /// pasted (a cut), Escape is pressed or the sheet is edited, as Excel
    /// frames them: there was no sign of what ⌘V would paste.
    private(set) var marquee: (sheet: Int, range: CellRange)? = nil
    /// The app's own clipboard: exact cells, formulas and formats.
    private static var _clip: WorkbookController.Clip? = nil

    private var _w: SheetGrid { widget as! SheetGrid }
    /// The workbook of a grid that is in no tree: `--sheet-pdf` prints
    /// through the grid's own painter without a window.
    private var _headless: WorkbookController? = nil
    convenience init(headless controller: WorkbookController) {
        self.init()
        _headless = controller
    }
    var controller: WorkbookController { _headless ?? _w.controller }

    /// Logical pixels per point at the current zoom (Excel's 96 dpi).
    var scale: Double { 96.0 / 72.0 * zoom }
    /// Set while a page is printed: one pixel per point (a zoom of 0.75),
    /// and no headers, panes, editor or filter dropdowns.
    var printing = false
    var zoom: Double { printing ? 0.75 : (_headless != nil ? Double(controller.sheet.zoomPercent) / 100 : _w.zoom) }
    var headerWidth: Double { printing ? 0 : outlineWidth + (!controller.sheet.showHeadings ? 0 : 40 + Double(max(0, String(_lastVisibleRow + 1).count - 3)) * 8) * zoom }
    /// The outline gutters, left of the row numbers and above the column
    /// letters: a lane per level, and one more for the last level button.
    var outlineWidth: Double { _gutter(_outline().rowLevel) }
    var outlineHeight: Double { _gutter(_outline().colLevel) }
    private func _gutter(_ levels: Int) -> Double { printing || levels == 0 ? 0 : (Double(levels + 1) * 14 + 4) * zoom }

    private struct _Outline { var rowLevel = 0, colLevel = 0; var rowGroups: [OutlineGroup] = [], colGroups: [OutlineGroup] = [] }
    private var _outlineCache: (sheet: ObjectIdentifier, version: Int, outline: _Outline)? = nil
    private func _outline() -> _Outline {
        let ws = controller.sheet
        let id = ObjectIdentifier(ws)
        if let c = _outlineCache, c.sheet == id, c.version == ws.layoutVersion { return c.outline }
        var o = _Outline()
        o.rowGroups = ws.outlineGroups(.rows)
        o.colGroups = ws.outlineGroups(.cols)
        o.rowLevel = o.rowGroups.map(\.level).max() ?? 0
        o.colLevel = o.colGroups.map(\.level).max() ?? 0
        _outlineCache = (id, ws.layoutVersion, o)
        return o
    }

    /// A point given along the axis (y for rows) and across it (into the gutter).
    private func _at(_ axis: WorkbookController.Axis, along: Double, across: Double) -> Offset {
        axis == .rows ? Offset(across, along) : Offset(along, across)
    }
    private func _start(_ axis: WorkbookController.Axis, _ i: Int) -> Double { axis == .rows ? rowY(i) : colX(i) }
    private func _size(_ axis: WorkbookController.Axis, _ i: Int) -> Double { axis == .rows ? rows.size(i) : cols.size(i) }

    /// A group's +/− box, centred in its level's lane at the summary.
    func outlineBox(_ g: OutlineGroup, _ axis: WorkbookController.Axis = .rows) -> Rect? {
        guard (axis == .rows ? outlineWidth : outlineHeight) > 0, _size(axis, g.summary) > 0 else { return nil }
        let c = _at(axis, along: _start(axis, g.summary) + _size(axis, g.summary) / 2, across: (2 + 14 * Double(g.level - 1) + 7) * zoom)
        return Rect.fromLTWH(c.dx - 5 * zoom, c.dy - 5 * zoom, 10 * zoom, 10 * zoom)
    }

    /// Level button `k` (1-based): the rows' in a line beside the column
    /// letters, the columns' in a stack beside the row numbers.
    func outlineLevelButton(_ k: Int, _ axis: WorkbookController.Axis = .rows) -> Rect {
        let across = (2 + 14 * Double(k - 1) + 1) * zoom
        let along = axis == .rows ? outlineHeight + 4 * zoom : (outlineWidth + headerWidth) / 2 - 6 * zoom
        let o = _at(axis, along: along, across: across)
        return Rect.fromLTWH(o.dx, o.dy, 12 * zoom, 12 * zoom)
    }
    var headerHeight: Double { printing ? 0 : outlineHeight + (controller.sheet.showHeadings ? 20 * zoom : 0) }
    private var _lastVisibleRow = 0

    var cols: GridAxis { _axes().cols }
    var rows: GridAxis { _axes().rows }
    /// The axes, rebuilt only when the sheet's sizes, hidden rows or the zoom change.
    private var _axisCache: (sheet: ObjectIdentifier, version: Int, scale: Double, printing: Bool, rowScale: Double, colMax: Double, wide: Bool, cols: GridAxis, rows: GridAxis)? = nil
    /// The sheet's print scale while it is cut into pages and painted: on
    /// paper each row is a whole number of the printer's dots at that scale
    /// (45544's default rows at 90% are 93 dots, 11.16 pt, where 103 × 0.9
    /// made 11.12 and a row more fitted on its chart's page; 57523's Calibri
    /// 10 rows at 100% are 111 dots, 13.32 pt, not 13.37). 0 — on screen,
    /// or a sheet fitted to its pages, whose scale is not known yet —
    /// leaves the rows as they are.
    var printRowScale = 0.0
    /// A print at a set scale below 100 % (not fitted to pages): the rows a face sets on another screen row (`Face.setScreenRow`) take it.
    var printSetScaled = false
    /// A print at a set scale (not fit to pages), at any scale: `printSetScaled` is its scale below 100.
    var printNoFit = false
    var printPct = 100.0
    /// The widest a column prints, in points before the page's scale: the
    /// page's width between its margins. Excel's print cuts a wider column
    /// down to it, and wraps its text in what is left (a lab of columns of
    /// 92, 100 and 120 Calibri 11 characters, Excel 16, 2026-10-27: each
    /// 511.2 pt between margins of 0.7 in on Letter, 468 between 1 in, the
    /// same lines in all three; FillWithoutColor's User Guide, 96.3
    /// characters, 543 pt in ours). 0 — on screen, or a sheet fitted to its
    /// pages — leaves them as they are.
    var printColumnMax = 0.0
    /// The sheet prints in black and white (`pageSetup@blackAndWhite`): no
    /// fills, its text and rules black.
    var printMono = false
    /// A right-to-left sheet's page band: the columns stand mirrored across it (left edge, width, first column).
    var printMirror: (x: Double, w: Double, c0: Int)? = nil
    /// The page's scale while its cells are painted, 0 otherwise: what
    /// a cell's font is sized for on the printer (`_paintCell`).
    var printTextScale = 0.0

    private func _axes() -> (cols: GridAxis, rows: GridAxis) {
        let ws = controller.sheet
        let id = ObjectIdentifier(ws)
        if let c = _axisCache, c.sheet == id, c.version == ws.layoutVersion, c.scale == scale, c.printing == printing,
           c.rowScale == printRowScale, c.colMax == printColumnMax, c.wide == (!printing && ws.showFormulas) { return (c.cols, c.rows) }
        let cols: GridAxis, rows: GridAxis
        if printing {
            // On paper the sheet has the printer's sizes, not the screen's: a
            // column is its characters in the printer's digits, a row the
            // printer's line or a set height scaled by it (SheetPrintMetrics).
            let book = controller.book
            let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: book.defaultFontSize ?? 11, bold: book.defaultFontBold,
                                         baseColWidth: Double(ws.formatPrAttrs["baseColWidth"] ?? "") ?? 8)
            let widths = Dictionary(uniqueKeysWithValues: ws.colWidths.map { ($0.key, $0.value == 0 ? 0 : m.column(Xlsx._widthChars(ws, $0.key, $0.value))) })
            // (Korean workbooks, whose Normal 맑은 고딕 is a theme font: rows nobody sized print at the stored default plus a quarter point when that is above the Calibri fit, in a sheet where no row stores a height (one that does is refitted whole to the Calibri fit: lab L4; ko-dfeb2506a1 and 25 more) — labs korow3, 17 prints 17.25 and 15 prints 15.25.)
            let ownFace = book.defaultFontOwnName != nil && !ws.customDefaultRowHeight && ws.defaultRowHeightPt > 0 && ws.rowHeights.isEmpty
            let ownRow = ownFace ? max(m.defaultRow, ws.defaultRowHeightPt + 0.25) : m.defaultRow
            let fitted = ws.customDefaultRowHeight || ws.defaultRowHeightPt <= 0 ? m.rowScale : m.defaultRow / ws.defaultRowHeightPt
            // The rows Excel fits again: every one whose height is only a fit
            // — Excel keeps no such height, fitting the row afresh from its
            // fonts (a lab's 30 pt rows of Arial 10 print at 12.36 with
            // customHeight absent, "0" or "false", and 29.04 with "1";
            // bug66675's 18 pt rows of Arial 7 at Calibri 11's 14.52) — and,
            // where the sheet does not set its default height, those nobody
            // sized.
            let refits: (Int) -> Bool = { r in
                ws.fittedRows.contains(r) || (!ws.customDefaultRowHeight && ws.rowHeights[r] == nil)
            }
            // (A sheet the file gives no view prints its set heights halved:
            // `Worksheet.hasView`.)
            // (A face whose set rows stand on another screen row (`Face.setScreenRow`) takes it only in a print at a set scale below 100 %: Excel's 50.1 pt rows print at 28.1 at 58 % in a 新細明體 12 book where the 100 % print's follow the fitted row.)
            // (The 8-dots-a-point grid faces (`setOwnAt100`) take their own set rows in a fitted print too: 돋움 11's 28.5 pt rows
            // print 20.52 pt in ko-b5a9f60a80, fitted at 75 % (its columns 40.5 dots a character, 54's 75 %), 28.5 x 0.96 x 0.75, where
            // the fitted row's 0.988 made 21.12; all 18 fitted 돋움 11 books in the Korean set stood that 3 % tall.)
            let setOwnNow = m.setOwn && (printSetScaled || (printing && m.setOwnAt100))
            let setBase = setOwnNow ? m.setRowScale : m.rowScale
            let setScale = ws.hasView ? setBase : setBase / 2
            var heights = Dictionary(uniqueKeysWithValues: ws.rowHeights.compactMap { (r, h) -> (Int, Double)? in
                let fit = ws.fittedRows.contains(r)
                if fit, h > 0 { return (r, ws.scriptRows.contains(r) ? h * fitted : m.defaultRow) }
                return (r, fit ? h * fitted : (setOwnNow ? SheetPrintMetrics.setRowOwn(h, scale: setScale, printPct: printNoFit ? printPct : 100) : SheetPrintMetrics.setRow(h, scale: setScale)))
            })
            // A row fitted afresh is as tall as its tallest font's line —
            // fitted on the screen, then printed (`fittedRow`) — its empty
            // formatted cells counted, and shorter than the default font's
            // where every font in it is smaller: 57523's unsized rows of
            // Calibri 10 print at 13.32 pt in a Calibri 11 book, whatever
            // the sheet's defaultRowHeight says.
            var lines: [Int: Double] = [:]   // by style
            let calibri11 = (book.defaultFontName ?? "Calibri").lowercased() == "calibri" && (book.defaultFontSize ?? 11) == 11
            func line(_ style: Int) -> Double {
                if let known = lines[style] { return known }
                let l = style == 0 ? ownRow : Self._fittedLine(book.style(style), m, book, hinted: !ws.customDefaultRowHeight && calibri11, otherBook: !ws.customDefaultRowHeight && !calibri11)
                lines[style] = l
                return l
            }
            // The cells it has no record of count too, in the font they
            // would take: the row's style, else their column's — and the
            // default font's where some column has none. 57523's columns
            // are Calibri 10 to the last, so its rows are; bug66675's
            // stop at P, and its rows of Arial 9 print at Calibri 11's
            // 14.52 (made 20 pt, they grow to 25.5).
            var blank = 0.0
            do {
                var covered = 0, next = 0
                for run in ws.colAttrRuns.filter({ $0.attrs["style"] != nil }).sorted(by: { $0.lo < $1.lo }) {
                    blank = max(blank, line(Int(run.attrs["style"] ?? "") ?? 0))
                    let lo = max(run.lo, next)
                    if run.hi >= lo { covered += run.hi - lo + 1; next = run.hi + 1 }
                }
                if covered < CellAddress.maxCols { blank = max(blank, m.defaultRow) }
            }
            // A row the file has no record of: the sheet's default height
            // where it sets one, else fitted as the empty cells in it are,
            // in their columns' fonts — FormulaSheetRange's rows 5-9, under
            // a column of bold Arial 10, print at its 12.72, and
            // NumberFormatTests' gaps under its Lucida Sans Typewriter
            // columns at that face's 13.32.
            // (A default face the print box has installed that the tables lack — Noto Sans 11 stored at 16.5, Roboto 10 at 12.75 — prints its
            // rows at the stored height in the printer's dots: 16.8 and 12.95 in Excel.)
            let installed = !ws.customDefaultRowHeight && ws.defaultRowHeightPt > 0 && SheetPrintMetrics.isInstalledUnmeasured(book.defaultFontName ?? OfficeFonts.defaultFamily)
            let unsized = installed ? SheetPrintMetrics.screenPixelRow(ws.defaultRowHeightPt)
            : ws.customDefaultRowHeight ? SheetPrintMetrics.setRow(ws.defaultRowHeightPt, scale: m.rowScale)
                : (ownFace ? max(blank, ownRow) : blank)
            // A merged cell that wraps is no part of its rows' fit:
            // bug66675's dates of Arial 12, merged across A:D, sit in rows
            // of 14.52, and their rows grow to Arial's 15.24 once Wrap Text
            // is off (Tables' merged titles, which do not wrap, are as
            // tall as their fonts).
            var merged: [Int: [CellRange]] = [:]   // by row
            for g in ws.merges where g.top != g.bottom || g.left != g.right {
                for r in g.top...min(g.bottom, g.top + 1000) { merged[r, default: []].append(g) }
            }
            var fit: [Int: Double] = [:]     // by row
            var fitSize: [Int: Double] = [:] // the size of the font that sets it
            var accounting: [Int: [(Double, Int)]] = [:]
            for (a, cell) in ws.cells where refits(a.row) {
                // (Nor is one merged down over rows, wrapping or not:
                // LIBRE_OFFICE-128382-0's date of Calibri 14 in D22:D23
                // leaves both rows at Calibri 11's 14.52 in Excel's print.)
                // (The cells a one-row merge covers keep their own fonts in a row that stores a fit: ar-175270c37b's B2:R2 titles of B Zar 18
                // are 22.9 in Excel's print, where the merged text alone made them the default 15.3; a row with no stored height stays at the
                // default, as its L8:R8 headers do.)
                if let g = merged[a.row]?.first(where: { $0.contains(a) }),
                   g.top != g.bottom || (a == g.topLeft && book.style(cell.style).wrap) { continue }
                var l = cell.style == 0 && cell.value.isEmpty ? m.defaultRow : line(cell.style)
                // Turned text stands as tall as the text is long, along its angle: Excel fits the row to it (X-AF-1). A row the file
                // fitted (`scriptRows`) keeps that fit, where it is taller.
                let rot = book.style(cell.style).rotation
                if rot != 0, rot != 255, cell.value.isText, !ws.scriptRows.contains(a.row), !merged[a.row, default: []].contains(where: { $0.contains(a) }) {
                    let st = book.style(cell.style)
                    let text = NumberFormat.display(cell.value, st.numberFormat, width: 255).text
                    if !text.isEmpty {
                        let one = texts.painter(text, _textStyle(st, color: nil, ink: Color(0xFF00_0000)), maxWidth: 10_000)
                        let th = Double(rot > 90 ? rot - 90 : rot) * .pi / 180
                        l = max(l, min(409.5, one.width / scale * abs(sin(th)) + one.height / scale * abs(cos(th))))
                    }
                }
                if l > fit[a.row] ?? 0 { fit[a.row] = l; fitSize[a.row] = book.fontSize(book.style(cell.style)) }
                let acc = book.style(cell.style).accounting
                if acc > 0 { accounting[a.row, default: []].append((book.fontSize(book.style(cell.style)), acc)) }
            }
            // An accounting underline stands below the descent, at the foot
            // of the cell, and the row grows to hold it (the underline lab,
            // Excel 16): a 10 pt cell of singleAccounting makes its row
            // 2.28 pt taller in Verdana (2.16 in Arial), a 16 pt one 3.6
            // (3.24); doubleAccounting 1.08 and 2.4 (2.16). Where a larger
            // font sets the row, only what overhangs ITS descent counts:
            // a 10 pt singleAccounting in a plain 16 pt row adds 0.84
            // (0.72), a doubleAccounting none. (48962's rows 10-12.)
            for (r, list) in accounting {
                guard let base = fit[r], let big = fitSize[r] else { continue }
                var extra = 0.0
                for (size, kind) in list {
                    let e = size * (kind == 1 ? 0.22 : 0.13)
                    extra = max(extra, 0.24 * size + e - 0.24 * big)
                }
                fit[r] = base + extra
            }
            for r in Set(fit.keys).union(ws.fittedRows) {
                let floor = ws.rowStyle(r).map(line) ?? blank
                // A row with a medium or thick border at its foot or head
                // (`thickBot`, `thickTop`) is a screen pixel taller for each:
                // Excel_file_with_trash_item's rows of medium borders, written
                // 15.75 for 15, print at 14.88 for 14.52 — 39 of the 192-dpi
                // screen's pixels for 38.
                let thick = ["thickBot", "thickTop"].filter { ["1", "true"].contains(ws.rowAttrs[r]?[$0] ?? "") }.count
                fit[r] = max(fit[r] ?? 0, floor, installed ? unsized : 0) + Double(thick) * 72 / 192 * m.rowScale
            }
            for (r, line) in fit {
                // (A row of super- or subscript keeps the file's fit: `Worksheet.scriptRows`.)
                if heights[r] == 0 { continue }
                if ws.scriptRows.contains(r), let h = heights[r], h >= line { continue }
                if abs(line - unsized) > 0.01 || heights[r] != nil { heights[r] = line }
            }
            let dots = printRowScale * 600 / 72
            func whole(_ h: Double) -> Double { printRowScale == 0 || h <= 0 ? h : (h * dots).rounded() / dots }
            func most(_ w: Double) -> Double { printColumnMax > 0 ? min(w, printColumnMax) : w }
            // (A column in whole printer dots too, each its own: 49609's
            // 8.33 characters of Microsoft Sans Serif 8.25 are 316.67 dots,
            // and its rules in Excel's print stand 317.04 apart.)
            cols = GridAxis(def: most(whole(ws.defaultColWidthChars.map { m.column($0) } ?? m.defaultChars * m.digit)),
                            overrides: widths.mapValues { most(whole($0)) }, hidden: ws.hiddenCols, scale: scale)
            do {
                // And as tall as its wrapped text's lines, in the column's width:
                // so many of its font's fitted lines. (Excel fits a wrapped row
                // afresh too: LIBRE_OFFICE-116306-0's row written 105 pt, seven
                // lines of 15, prints six of Calibri's 14.52, 87.12 pt.)
                for (a, cell) in ws.cells where cell.style != 0 && refits(a.row) && cell.value.isText {
                    guard ws.fittedRows.contains(a.row) || ws.customDefaultRowHeight || ws.fittedRows.isEmpty else { continue }
                    let st = book.style(cell.style)
                    guard st.wrap, !ws.merges.contains(where: { $0.contains(a) }), cols.size(a.col) > 0 else { continue }
                    // (In the column as wide as it is on the screen, where
                    // Excel fits it, narrower than on paper: lo-tdf100034's
                    // note of 127 characters in a column of 106 is two lines
                    // there, its row 30 pt, and one line on the page.)
                    let chars = ws.colWidths[a.col].map { Xlsx._widthChars(ws, a.col, $0) } ?? ws.defaultColWidthChars ?? m.defaultChars
                    // Less the cell's padding, as a General number's room is:
                    // two quarter digits and a pixel of the 192-dpi screen
                    // (CVLKRA-KYC's 7-character remarks break "alphan|umeric"
                    // in Excel's print, 36.0 pt wide where ours was 36.4).
                    let pad = (2 * (m.screenDigit / 4).rounded(.up) + 1) * 72 / 192
                    var width = (m.screenColumn(chars) - pad) * scale
                    guard width > 4 else { continue }
                    let text = NumberFormat.display(cell.value, st.numberFormat, width: 255).text
                    // (An empty string is its font's one line, given above:
                    // measured, it made two, and bug66675's spacer rows of
                    // empty wrapping cells printed nearly twice as tall.)
                    guard !text.isEmpty else { continue }
                    var style = _textStyle(st, color: nil, ink: Color(0xFF00_0000))
                    do {
                        // FIT, not a derived rule: room = column less max(11, 7.5 + 1.45% of the column) px, fitted to the wrap-room lab (5 widths, 105-600 px) and 3 books; see screenFitPad.
                        style.screen = 72 / 192 * scale
                        style.screenEm = (book.fontSize(st) * 192 / 72).rounded()
                        // (Excel's screen sets each character a whole pixel of the face's GDI advance at the screen em: es-944be98d95's
                        // "PLAN AUTOMOTOR ECUATORIANO S.A. PLANAUTOMOTOR" is 770 px of Arial 10, in a room of 769.)
                        var gdiName = book.fontName(st).trimmingWhitespace().lowercased()
                        if GdiAdvances.notInstalled.contains(gdiName) { gdiName = "arial" }
                        // (Only where the dump covers every character of the cell: a string part GDI and part scaled outline sets rows by neither.)
                        let covered = text.unicodeScalars.allSatisfy { $0.value == 10 || $0.value == 13 || GdiAdvances.advance(gdiName, bold: st.bold, em: 27, $0.value) != nil }
                        if !st.italic, covered, GdiAdvances.faces.contains(gdiName) { style.gdi = gdiName }
                        let column = (chars * m.screenDigit).rounded(.down)
                        let dp = Self.screenFitPad, dfl = Self.screenFitFloor, dsh = Self.screenFitShare
                        width = (column - max(dfl, dp + dsh * column)).rounded(.down) * style.screen
                    }
                    // (Line breaks at the end draw nothing but are lines to the
                    // fit: LIBRE_OFFICE-116306-0's rows keep theirs.)
                    let one = texts.painter("X", style).height
                    let trailing = Double(text.reversed().prefix { $0 == "\n" }.count)
                    let wrapped = texts.painter(text, style, maxWidth: width)
                    let lines = wrapped.height + trailing * one
                    // (Text that wraps to one line is its font's line, which the
                    // fonts above have given the row: lo-pivottable_invalid_formats'
                    // wrapping one-line rows print at Arial 10's 12.36, where
                    // this measure made them 12.5 and lost a row a page.)
                    guard lines > one * 1.5 else { continue }
                    // (Counted by its lines, not its height: a line that holds a
                    // full-width bracket stands taller in a fallback face, and
                    // 3.69 lines' height is three lines, not four.)
                    // (Excel's rows stop at 409.5 pt: CVLKRA-KYC's 38-line Remark cell is a row of 409.5 on its page, its text cut there.)
                    var tall = min(409.5, Double(wrapped.computeLineMetrics().count + Int(trailing)) * Self._fittedLine(st, m, book))
                    // (A rich string's lines are each as tall as the tallest run on them: Excel's Tablero row of "% Avance" in
                    // Candara 36 and "(Respecto a meta…)" in 24 is two lines of their own sizes, not three of the cell's.)
                    if let runs = cell.richRuns, case .text(let raw) = cell.value, raw == text,
                       runs.map(\.text).joined() == text, runs.contains(where: { $0.size != nil || $0.fontName != nil }) {
                        var segs: [(String, CellStyle, Double)] = [("", st, Self._fittedLine(st, m, book))]
                        for run in runs {
                            var rs = st
                            if run.bold != nil { rs.bold = run.bold ?? false }
                            if let f = run.fontName { rs.fontName = f }
                            if let z = run.size { rs.fontSize = z }
                            let line = Self._fittedLine(rs, m, book)
                            for (i, part) in run.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                                if i > 0 { segs.append(("", st, Self._fittedLine(st, m, book))) }
                                segs[segs.count - 1].0 += part
                                if line > segs[segs.count - 1].2 || segs[segs.count - 1].0.count == part.count { segs[segs.count - 1].1 = rs; segs[segs.count - 1].2 = max(line, segs[segs.count - 1].0.count == part.count ? line : segs[segs.count - 1].2) }
                            }
                        }
                        var total = 0.0
                        // (A string of one line-run is wrapped as the cell is, by its own mix of faces: en-3cbcd9ce60's bold "Configuration:" + plain
                        // 12 pt text wrapped in the bold face alone took 7 lines for Excel's 6.)
                        if segs.count == 1 { total = Double(wrapped.computeLineMetrics().count + Int(trailing)) * segs[0].2 }
                        else {
                        for (i, seg) in segs.enumerated() {
                            if seg.0.isEmpty { total += seg.2; continue }
                            var ss = _textStyle(seg.1, color: nil, ink: Color(0xFF00_0000))
                            ss.screen = style.screen; ss.screenEm = (book.fontSize(seg.1) * 192 / 72).rounded()
                            total += Double(texts.painter(seg.0, ss, maxWidth: width).computeLineMetrics().count) * seg.2
                        }
                        }
                        tall = min(409.5, total)
                    }
                    // (A row with a thick border at its head or foot is a pixel taller for each, its wrapped lines too: es-478232b76e's
                    // two-line rows, 25.5 + 1.5 = 27 in Excel, were 25.5 and a page held a row too many.)
                    let thick = ["thickBot", "thickTop"].filter { ["1", "true"].contains(ws.rowAttrs[a.row]?[$0] ?? "") }.count
                    let withThick = tall + Double(thick) * 72 / 192 * m.rowScale
                    if withThick > heights[a.row] ?? m.defaultRow { heights[a.row] = withThick }
                }
                // A wrapped, bottom-aligned text of a font smaller than the default's in a
                // merged cell makes its row
                // two screen pixels taller than the default font's line, though
                // the merge is left out of the fit: bug66675's row 12 prints
                // 15.24 for 14.52 (windows lab xl66675: centred or unwrapped
                // it stays 14.52). Only in a merge of one row: fr-84839731a2's
                // A12:B13, merged down, keeps its 9 pt rows in Excel's print.
                for (a, cell) in ws.cells where cell.style != 0 && refits(a.row) && cell.value.isText {
                    guard ws.fittedRows.contains(a.row) || ws.customDefaultRowHeight || ws.fittedRows.isEmpty else { continue }
                    let st = book.style(cell.style)
                    guard st.wrap, st.vAlign == .bottom, Self._fittedLine(st, m, book) < m.defaultRow - 0.01, (st.fontSize ?? 11) < (book.defaultFontSize ?? 11), ws.merges.contains(where: { $0.contains(a) && $0.top == a.row && $0.left == a.col && $0.bottom == $0.top }) else { continue }
                    // (Nor in a row whose own style is of a small font: that is its floor.)
                    if let rs = ws.rowStyle(a.row), Self._fittedLine(book.style(rs), m, book) < m.defaultRow - 0.01 { continue }
                    let up = m.defaultRow + 2 * 72 / 192 * m.rowScale
                    if (heights[a.row] ?? m.defaultRow) < up { heights[a.row] = up }
                }
            }
            // (A default height the sheet sets is a set height: cut down to
            // whole printer dots as any other. picture.xlsx's 14 pt rows are
            // 118 dots, 14.16, in Excel's print; rounded, 119 put its picture's
            // foot 3.4 pt low.)
            // (A row's height is whole dots at 100% (nearest) before it is scaled to the fit: ar-8e69c7a297's
            // B Nazanin 12 rows, 121.18 dots at 100%, are 121 dots, and 83 at 69%, not 84.)
            func wholeRow(_ h: Double) -> Double { whole(h <= 0 ? h : (h * 600 / 72).rounded() * 72 / 600) }
            rows = GridAxis(def: wholeRow(unsized),
                            overrides: heights.mapValues(wholeRow), hidden: ws.filteredRows.union(ws.hiddenRows), scale: scale)
        } else {
            // Show Formulas widens every column to twice its width, as Excel does (until it is switched off).
            let wide = ws.showFormulas ? 2.0 : 1.0
            cols = GridAxis(def: ws.defaultColWidthPt * wide, overrides: wide == 1 ? ws.colWidths : ws.colWidths.mapValues { $0 * wide }, hidden: ws.hiddenCols, scale: scale)
            // A row nobody sized is as tall as its wrapped text, as Excel
            // fits it when Wrap Text goes on or the text changes. It was
            // fitted on paper only: on screen a wrapped cell kept its one
            // line's height and showed the last line of its text alone
            // (seen 2026-10-13).
            var heights = ws.rowHeights
            let book = controller.book
            // Larger type and turned text grow an unsized row the same way
            // (X-AF-1); a row with a set height is never touched.
            let defSize = book.defaultFontSize ?? 11
            let wrapping = Set(book.styles.indices.filter {
                let s = book.styles[$0]
                return s.wrap || (s.fontSize ?? defSize) > defSize + 0.01 || s.rotation != 0
            })
            if !wrapping.isEmpty {
                for (a, cell) in ws.cells where wrapping.contains(cell.style) && ws.rowHeights[a.row] == nil && cell.value.isText {
                    if ws.merges.contains(where: { $0.contains(a) }) { continue }
                    let st = book.style(cell.style)
                    // (Excel keeps the height a file stores for turned text; only rows the app edits are fitted: `Worksheet.scriptRows`.)
                    if st.rotation != 0 && ws.scriptRows.contains(a.row) { continue }
                    let width = cols.size(a.col) - 4 * zoom
                    guard width > 4 else { continue }
                    let text = NumberFormat.display(cell.value, st.numberFormat, width: 255).text
                    let ts = _textStyle(st, color: nil, ink: Color(0xFF00_0000))
                    var tall: Double
                    if st.rotation != 0 && st.rotation != 255 {
                        let one = texts.painter(text, ts, maxWidth: 10_000)
                        let w = one.width / scale, h = one.height / scale
                        let th = Double(st.rotation > 90 ? st.rotation - 90 : st.rotation) * .pi / 180
                        tall = w * abs(sin(th)) + h * abs(cos(th)) + 1.5
                    } else if st.wrap {
                        tall = texts.painter(text, ts, maxWidth: width).height / scale + 1.5
                    } else {
                        tall = texts.painter(text, ts, maxWidth: 10_000).height / scale + 1.5
                    }
                    if tall > ws.defaultRowHeightPt, tall > heights[a.row] ?? 0 { heights[a.row] = tall }
                }
            }
            rows = GridAxis(def: ws.defaultRowHeightPt, overrides: heights, hidden: ws.filteredRows.union(ws.hiddenRows), scale: scale)
        }
        _axisCache = (id, ws.layoutVersion, scale, printing, printRowScale, printColumnMax, !printing && ws.showFormulas, cols, rows)
        return (cols, rows)
    }

    override func initState() {
        super.initState()
        bind(focus)
        _painter = _GridPainter(state: self, repaint: _repaint)
        focus.onKeyData = { [weak self] k in self?._key(k) ?? false }
        focus.onFocusChange = { [weak self] focused in
            guard let self else { return }
            self._chords.reset()
            if focused { self._ime?.attach() } else { self._ime?.detach() }
            self._repaint.notifyListeners()
        }
        if TextInputChannel.enabled { _ime = TextInputConnection(client: self) }
        // The sheet in front now: a change of sheet resets the scroll, and the
        // first notification must not read as one (it reset a scrolled view
        // under the first click).
        _lastSheet = controller.activeSheet
        controller.addListener({ [weak self] in self?._modelChanged() }, owner: self)
        focus.requestFocus()
    }

    override func dispose() {
        _ime?.detach()
        _ime = nil
        controller.removeListeners(owner: self)
        focus.dispose()
        texts.clear()
        for image in _images.values { image.dispose() }
        _images.removeAll()
        super.dispose()
    }

    private var _lastSheet = -1

    private func _modelChanged() {
        if controller.activeSheet != _lastSheet {
            _lastSheet = controller.activeSheet
            scrollX = 0; scrollY = 0
            if edit != nil { cancelEdit() }
        }
        // (Rows fitted to wrapped text follow the text: a cell's value or
        // its style changing is no change of the sheet's sizes.)
        if controller.book.styles.contains(where: { $0.wrap }) { _axisCache = nil }
        if edit == nil { _ime?.setNumber(SheetGridState.takesNumber(controller.sheet.cells[controller.active], book: controller.book)) }
        // A shape that takes text selected: what the keyboard types goes into it, so it is prose (capitals).
        _ime?.setProse(edit == nil && controller.selectedDrawing.map { controller.shapeText($0) != nil } == true)
        _repaint.notifyListeners()
    }

    /// Whether a cell is one a number is typed into, so a touch keyboard opens on its numbers: it holds a number (not a
    /// formula's), or it is empty and formatted for numbers (a format other than General and text).
    static func takesNumber(_ cell: Cell?, book: Workbook) -> Bool {
        guard let cell else { return false }
        if cell.formula != nil { return false }
        if cell.value.number != nil { return true }
        guard cell.value.isEmpty else { return false }
        let f = book.style(cell.style).numberFormat
        return f.lowercased() != "general" && f != "@"
    }

    // MARK: Geometry

    /// Frozen rows and columns: they stay put while the rest scrolls.
    var frozenRows: Int { printing ? 0 : controller.sheet.freezeRows }
    var frozenCols: Int { printing ? 0 : controller.sheet.freezeCols }
    var frozenWidth: Double { cols.start(frozenCols) }
    var frozenHeight: Double { rows.start(frozenRows) }

    // MARK: Split (View > Split)

    /// A split bar's thickness.
    static let splitBar = 5.0
    /// The split bars, from the grid's top-left corner (headers included), in pixels; nil when the window is not split that
    /// way. The file keeps them in twentieths of a point (15 to a pixel), as Excel writes them; a freeze wins over a split.
    var splitX: Double? { _split(controller.sheet.splitPane?["xSplit"]) }
    var splitY: Double? { _split(controller.sheet.splitPane?["ySplit"]) }
    private func _split(_ v: String?) -> Double? {
        guard !printing, frozenRows == 0, frozenCols == 0, let v, let t = Double(v), t > 0 else { return nil }
        return (t / 15).rounded()
    }
    var isSplit: Bool { splitX != nil || splitY != nil }

    /// The pane the keyboard, the selection and `scrollX`/`scrollY` work in: x 1 is right of the vertical bar, y 1 below
    /// the horizontal one. Panes side by side share their rows' scroll, panes one above the other their columns'.
    private(set) var pane = (x: 0, y: 0)
    private var _bandX = [0.0, 0.0], _bandY = [0.0, 0.0]
    private var _splitKey = ""
    /// Painting a pane other than the active one: no editor, no pick list there.
    private var _inactivePane = false

    /// How far the active pane's cells sit right of (and below) the headers.
    var paneOX: Double { pane.x == 1 ? max(0, (splitX ?? 0) + Self.splitBar - headerWidth) : 0 }
    var paneOY: Double { pane.y == 1 ? max(0, (splitY ?? 0) + Self.splitBar - headerHeight) : 0 }
    /// The active pane's right and bottom edges.
    var paneRight: Double { pane.x == 0 ? min(size.width, splitX ?? size.width) : size.width }
    var paneBottom: Double { pane.y == 0 ? min(size.height, splitY ?? size.height) : size.height }

    /// Make pane (x, y) the active one, keeping the scroll of the one left.
    func enterPane(_ x: Int, _ y: Int) {
        _bandX[pane.x] = scrollX; _bandY[pane.y] = scrollY
        pane = (splitX == nil ? 0 : x, splitY == nil ? 0 : y)
        scrollX = _bandX[pane.x]; scrollY = _bandY[pane.y]
    }

    /// The pane under a local point.
    func pane(at p: Offset) -> (x: Int, y: Int) {
        (splitX.map { p.dx >= $0 + Self.splitBar / 2 ? 1 : 0 } ?? 0, splitY.map { p.dy >= $0 + Self.splitBar / 2 ? 1 : 0 } ?? 0)
    }

    /// The split bar under a local point: 0 none, 1 the vertical one, 2 the horizontal one, 3 their crossing.
    func splitBar(at p: Offset) -> Int {
        let v = splitX.map { p.dx >= $0 - 1 && p.dx <= $0 + Self.splitBar + 1 } ?? false
        let h = splitY.map { p.dy >= $0 - 1 && p.dy <= $0 + Self.splitBar + 1 } ?? false
        return (v ? 1 : 0) + (h ? 2 : 0)
    }

    /// The split as the sheet has it now: a sheet opened with one shows each pane where the file left it.
    private func _syncSplit() {
        let ws = controller.sheet
        let key = "\(controller.activeSheet)|" + (ws.splitPane ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        guard key != _splitKey else { return }
        _splitKey = key
        guard isSplit, let attrs = ws.splitPane else { pane = (0, 0); _bandX = [scrollX, 0]; _bandY = [scrollY, 0]; return }
        // The top-left pane starts at the view's own top-left cell, the others at the pane's.
        let first = ws.viewAttrs["topLeftCell"].flatMap { CellAddress($0) } ?? CellAddress(row: 0, col: 0)
        let second = attrs["topLeftCell"].flatMap { CellAddress($0) } ?? first
        _bandX = [cols.start(first.col), cols.start(second.col)]
        _bandY = [rows.start(first.row), rows.start(second.row)]
        let active = attrs["activePane"] ?? "topLeft"
        pane = (splitX != nil && active.hasSuffix("Right") ? 1 : 0, splitY != nil && active.hasPrefix("bottom") ? 1 : 0)
        scrollX = _bandX[pane.x]; scrollY = _bandY[pane.y]
    }

    /// View > Split: split the window above and left of the active cell (at the middle of the view when that is the
    /// top-left cell), or take the split away.
    func toggleSplit() {
        let c = controller
        if isSplit { setSplit(x: nil, y: nil); return }
        let a = c.active
        enterPane(0, 0)
        var x: Double? = a.col > 0 ? colX(a.col) : nil
        var y: Double? = a.row > 0 ? rowY(a.row) : nil
        // Above or left of the view: split at its middle.
        if let v = x, v <= headerWidth || v >= size.width - Self.splitBar { x = nil }
        if let v = y, v <= headerHeight || v >= size.height - Self.splitBar { y = nil }
        if x == nil && y == nil {
            x = ((headerWidth + size.width) / 2).rounded(); y = ((headerHeight + size.height) / 2).rounded()
        }
        // Both sides of a bar show what was there: the far pane starts with the cell that was just past the bar.
        let sx = scrollX, sy = scrollY
        _bandX = [sx, sx + (x.map { $0 - headerWidth } ?? 0)]
        _bandY = [sy, sy + (y.map { $0 - headerHeight } ?? 0)]
        pane = (x != nil && a.col > 0 ? 1 : 0, y != nil && a.row > 0 ? 1 : 0)
        scrollX = _bandX[pane.x]; scrollY = _bandY[pane.y]
        setSplit(x: x, y: y)
    }

    /// Put the bars at these positions (nil takes that bar away), keeping each pane's scroll.
    func setSplit(x: Double?, y: Double?) {
        let c = controller
        let x = x.flatMap { $0 > headerWidth && $0 < size.width - Self.splitBar ? $0.rounded() : nil }
        let y = y.flatMap { $0 > headerHeight && $0 < size.height - Self.splitBar ? $0.rounded() : nil }
        // Leaving the far pane of a bar that goes: its scroll becomes the one that stays.
        _bandX[pane.x] = scrollX; _bandY[pane.y] = scrollY
        if x == nil { _bandX[0] = _bandX[pane.x] }
        if y == nil { _bandY[0] = _bandY[pane.y] }
        let px = x == nil ? 0 : pane.x, py = y == nil ? 0 : pane.y
        c.viewChange {
            if x == nil && y == nil { c.sheet.splitPane = nil; c.sheet.splitSelections = [] }
            else {
                var attrs: [String: String] = [:]
                if let x { attrs["xSplit"] = String(Int(x * 15)) }
                if let y { attrs["ySplit"] = String(Int(y * 15)) }
                let tl = CellAddress(row: y == nil ? 0 : rows.index(at: _bandY[1]), col: x == nil ? 0 : cols.index(at: _bandX[1]))
                attrs["topLeftCell"] = tl.a1
                attrs["activePane"] = (py == 1 ? "bottom" : "top") + (px == 1 ? "Right" : "Left")
                c.sheet.splitPane = attrs
                c.sheet.splitSelections = []
            }
            if x != nil || y != nil { c.sheet.freezeRows = 0; c.sheet.freezeCols = 0 }
        }
        pane = (px, py)
        scrollX = _bandX[px]; scrollY = _bandY[py]
        _splitKey = "\(c.activeSheet)|" + (c.sheet.splitPane ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        _repaint.notifyListeners()
    }

    /// Every pane, each clipped to its own part of the window, then the bars.
    private func _paintPanes(_ canvas: any Canvas, _ size: Size, fluent: FluentThemeData?) {
        _syncSplit()
        guard isSplit else { _paintBody(canvas, size, fluent: fluent); return }
        let sx = splitX, sy = splitY, bar = Self.splitBar
        let saved = pane, lastRow = _lastVisibleRow
        var widest = 0
        for y in (sy == nil ? [0] : [0, 1]) { for x in (sx == nil ? [0] : [0, 1]) {
            enterPane(x, y)
            _inactivePane = (x, y) != saved
            let left = x == 1 ? sx! + bar : 0, top = y == 1 ? sy! + bar : 0
            let right = paneRight, bottom = paneBottom
            guard right > left, bottom > top else { continue }
            canvas.save()
            canvas.clipRect(Rect.fromLTRB(left, top, right, bottom))
            _lastVisibleRow = lastRow
            _paintBody(canvas, Size(right, bottom), fluent: fluent)
            widest = max(widest, _lastVisibleRow)
            canvas.restore()
        } }
        _inactivePane = false
        enterPane(saved.x, saved.y)
        _lastVisibleRow = widest
        let dark = fluent?.brightness == .dark
        let p = Paint()
        p.style = .fill
        p.color = dark ? Color(0xFF4A4A4A) : Color(0xFFD6D6D6)
        if let sx { canvas.drawRect(Rect.fromLTWH(sx, 0, bar, size.height), p) }
        if let sy { canvas.drawRect(Rect.fromLTWH(0, sy, size.width, bar), p) }
    }

    /// The column under a local x (right of the row headers).
    func col(atLocal x: Double) -> Int {
        let ca = cols
        let fw = ca.start(frozenCols)
        let dx = max(0, x - headerWidth - paneOX)
        let c = dx < fw ? ca.index(at: dx) : ca.index(at: fw + scrollX + (dx - fw))
        return min(c, CellAddress.maxCols - 1)
    }

    func row(atLocal y: Double) -> Int {
        let ra = rows
        let fh = ra.start(frozenRows)
        let dy = max(0, y - headerHeight - paneOY)
        let r = dy < fh ? ra.index(at: dy) : ra.index(at: fh + scrollY + (dy - fh))
        return min(r, CellAddress.maxRows - 1)
    }

    /// A column's left edge in local coordinates (frozen ones never move).
    func colX(_ c: Int) -> Double {
        let ca = cols
        if let m = printMirror { return m.x + m.w - (ca.start(c) - ca.start(m.c0)) - ca.size(c) }
        return headerWidth + paneOX + ca.start(c) - (c >= frozenCols ? scrollX : 0)
    }

    func rowY(_ r: Int) -> Double {
        let ra = rows
        return headerHeight + paneOY + ra.start(r) - (r >= frozenRows ? scrollY : 0)
    }

    /// A position inside this view (local) as a cell.
    func cell(atLocal p: Offset) -> CellAddress {
        CellAddress(row: row(atLocal: p.dy), col: col(atLocal: p.dx))
    }

    /// A cell's rectangle in local coordinates.
    func rect(_ a: CellAddress) -> Rect {
        Rect.fromLTWH(colX(a.col), rowY(a.row), cols.size(a.col), rows.size(a.row))
    }

    func rect(_ r: CellRange) -> Rect {
        let a = rect(r.topLeft), b = rect(r.bottomRight)
        return Rect.fromLTRB(min(a.left, b.left), a.top, max(a.right, b.right), b.bottom)
    }

    /// The picture or chart under a local point, topmost first, and which
    /// of the selected one's handles (0 top-left, clockwise to 7 left) it is on.
    private func _drawingHit(_ p: Offset) -> (index: Int, handle: Int?)? {
        guard p.dx >= headerWidth, p.dy >= headerHeight else { return nil }
        let ws = controller.sheet
        if let sel = controller.selectedDrawing, ws.drawings.indices.contains(sel) {
            // (A finger's reach is wider than a pointer's: 22 pt, kept to a quarter of the drawing's short side so that
            // neighbouring handles, half that apart, never share it.)
            let box = drawingRect(ws.drawings[sel].anchor)
            let reach = _touchSeen ? max(6, min(22, min(box.width, box.height) / 4)) : 6
            for (h, q) in _handles(box).enumerated() where (q - p).distance <= reach {
                return (sel, h)
            }
        }
        for i in ws.drawings.indices.reversed() where ws.drawings[i].kind != .other {
            if drawingRect(ws.drawings[i].anchor).contains(p) { return (i, nil) }
        }
        return nil
    }

    private func _handles(_ r: Rect) -> [Offset] {
        let cx = r.center.dx, cy = r.center.dy
        return [Offset(r.left, r.top), Offset(cx, r.top), Offset(r.right, r.top), Offset(r.right, cy),
                Offset(r.right, r.bottom), Offset(cx, r.bottom), Offset(r.left, r.bottom), Offset(r.left, cy)]
    }

    /// A local point as sheet points (its cell's corner and the offset into it).
    private func _sheetPoint(_ p: Offset) -> (x: Double, y: Double) {
        let col = self.col(atLocal: p.dx), row = self.row(atLocal: p.dy)
        return controller.sheet.point(SheetMarker(col: col, colOff: max(0, (p.dx - colX(col)) / scale),
                                                  row: row, rowOff: max(0, (p.dy - rowY(row)) / scale)))
    }

    /// The selected drawing's frame and handles.
    private func _paintDrawingSelection(_ canvas: any Canvas, accent: Color) {
        let ws = controller.sheet
        if case .newShape(let a, let b)? = _drag {
            let p = Paint()
            p.style = .stroke
            p.strokeWidth = 1
            p.color = accent
            canvas.drawRect(Rect.fromLTRB(min(a.dx, b.dx), min(a.dy, b.dy), max(a.dx, b.dx), max(a.dy, b.dy)), p)
        }
        guard !printing, let i = controller.selectedDrawing, ws.drawings.indices.contains(i) else { return }
        let r = drawingRect(ws.drawings[i].anchor)
        let p = Paint()
        p.style = .stroke
        p.strokeWidth = 1
        p.color = accent
        // The others picked along with it: a frame, no handles.
        for j in controller.alsoSelectedDrawings.sorted() where ws.drawings.indices.contains(j) {
            canvas.drawRect(drawingRect(ws.drawings[j].anchor), p)
        }
        canvas.drawRect(r, p)
        let radius = _touchSeen ? 7.0 : 4.0   // (a dot a finger can see under itself)
        for q in _handles(r) {
            p.style = .fill
            p.color = Color(0xFFFFFFFF)
            canvas.drawCircle(q, radius, p)
            p.style = .stroke
            p.color = accent
            canvas.drawCircle(q, radius, p)
        }
    }

    /// Where a drawing's anchor puts it on screen.
    func drawingRect(_ anchor: SheetAnchor) -> Rect {
        // An offset is its points into its cell — never past it (Excel holds
        // a corner inside the cell it names). On paper it is scaled as the
        // screen is: across, by the printer's digit over the 192 dpi
        // screen's (a column's own scale, its padding aside), and down by
        // the row scale — not by its cell's share, a column's padding
        // being the same few pixels at any width. Calibri 11's 47 dots
        // over 15 px is 1.003: chart-treemap's frame 12.75 pt into a 51.13
        // pt column F and 36.75 into M, 318.9 to 700.74 in Excel's print,
        // where a share put ours at 319.66 to 703.18. Calibri 10's 42 over
        // 14 is 0.96: 53568's 3 to 31.8 pt into B, 27.65 pt wide.
        let ws = controller.sheet, ca = cols, ra = rows
        var across = 1.0, down = 1.0
        if printing {
            let book = controller.book
            let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: book.defaultFontSize ?? 11, bold: book.defaultFontBold)
            across = m.digit / (m.screenDigit * 72 / 192)
            down = m.rowScale
        }
        func at(_ m: SheetMarker) -> Offset {
            let w = ws.colWidth(m.col), h = ws.rowHeight(m.row)
            // (On a mirrored page a column's offset runs in from its right edge.)
            let offX = w > 0 ? min(m.colOff * across * scale, ca.size(m.col)) : 0
            return Offset(printMirror != nil ? colX(m.col) + ca.size(m.col) - offX : colX(m.col) + offX,
                          rowY(m.row) + (h > 0 ? min(m.rowOff * down * scale, ra.size(m.row)) : 0))
        }
        switch anchor {
        case .twoCell(let from, let to):
            let a = at(from), b = at(to)
            if printMirror != nil { return Rect.fromLTRB(min(a.dx, b.dx), a.dy, max(a.dx, b.dx), max(a.dy, b.dy)) }
            return Rect.fromLTRB(a.dx, a.dy, max(a.dx, b.dx), max(a.dy, b.dy))
        case .oneCell(let from, let w, let h):
            // (Its size as it says, not scaled as an offset is: scaled,
            // chart-tdf119138's and -tdf100084's charts printed larger
            // than Excel's, lo-tdf139763ShapeAnchor's shapes no longer
            // exact.)
            let a = at(from)
            // (On a mirrored page its near corner is the right one: it runs left.)
            if printMirror != nil { return Rect.fromLTWH(a.dx - w * scale, a.dy, w * scale, h * scale) }
            return Rect.fromLTWH(a.dx, a.dy, w * scale, h * scale)
        case .absolute(let x, let y, let w, let h):
            return Rect.fromLTWH(headerWidth + x * scale - scrollX, headerHeight + y * scale - scrollY, w * scale, h * scale)
        }
    }

    /// A press on a slicer's button, its Clear Filter or its Multi-Select: done, and true; false anywhere else on it.
    private func _pressSlicer(_ d: SheetDrawing, at p: Offset) -> Bool {
        guard case .slicer(let name) = d.kind, let v = controller.book.slicerView(name, on: controller.sheet) else { return false }
        let l = v.layout(in: drawingRect(d.anchor), pt: scale)
        let c = controller
        if let r = l.clear, r.contains(p) { c.clearSlicer(name); return true }
        if let r = l.multi, r.contains(p) {
            if c.slicerMultiSelect.contains(name) { c.slicerMultiSelect.remove(name) } else { c.slicerMultiSelect.insert(name) }
            c._notify(selectionOnly: true)
            return true
        }
        guard let i = l.buttons.firstIndex(where: { $0.contains(p) }) else { return false }
        c.pressSlicer(name, key: v.buttons[i].key, additive: _chords.control || _chords.meta || c.selectMultiple)
        return true
    }

    /// A drawing stands upright on a mirrored screen: it keeps its place, not its handedness.
    func _paintDrawing(_ canvas: any Canvas, _ d: SheetDrawing, chart: Chart?, in r: Rect, theme: DeckTheme, ws: Worksheet? = nil) {
        // (A slicer is drawn upright, its buttons read left to right on a mirrored sheet too.)
        if case .slicer(let name) = d.kind {
            if let ws, var v = controller.book.slicerView(name, on: ws), r.width > 1, r.height > 1 {
                v.controls = !printing
                v.multiSelect = controller.slicerMultiSelect.contains(name)
                v.paint(canvas, in: r, pt: scale, theme: controller.book.themeColors, font: theme.bodyFont)
            }
            return
        }
        guard rtl else { _paintDrawingBody(canvas, d, chart: chart, in: r, theme: theme); return }
        canvas.save()
        canvas.translate(r.center.dx, 0); canvas.scale(-1, 1); canvas.translate(-r.center.dx, 0)
        _paintDrawingBody(canvas, d, chart: chart, in: r, theme: theme)
        canvas.restore()
    }

    func _paintDrawingBody(_ canvas: any Canvas, _ d: SheetDrawing, chart: Chart?, in r: Rect, theme: DeckTheme) {
        // (A straight line along one axis has no extent across it: Excel's 2.25 pt title rule is a shape of zero height.)
        var isLine = false
        if case .shape(let shape) = d.kind, SheetShape.lineGeometries.contains(shape.geometry) { isLine = true }
        guard isLine ? max(r.width, r.height) > 1 : r.width > 1 && r.height > 1 else { return }
        switch d.kind {
        case .other, .slicer: return
        case .ink(let ink):
            for st in ink.scaled(toWidth: r.width / scale, height: r.height / scale) {
                let o = st.offsets
                guard let first = o.first else { continue }
                let paint = Paint()
                paint.style = .stroke
                paint.strokeWidth = max(1, st.width * scale)
                paint.strokeCap = st.highlighter ? .square : .round
                paint.strokeJoin = .round
                paint.isAntiAlias = true
                paint.color = st.color
                let path = Path()
                path.moveTo(r.left + first.dx * scale, r.top + first.dy * scale)
                if o.count == 1 { path.lineTo(r.left + first.dx * scale + 0.01, r.top + first.dy * scale) }
                for q in o.dropFirst() { path.lineTo(r.left + q.dx * scale, r.top + q.dy * scale) }
                canvas.drawPath(path, paint)
            }
        case .shape(var shape):
            if typingIn(d) { shape.paragraphs = [] }   // (the editor draws it)
            shape.paint(canvas, in: shape.unturned(r), pxPerPt: scale, font: OfficeFonts.drawn(theme.bodyFont),
                        lineHeight: SheetPrintMetrics.lineEm(family: theme.bodyFont))
        case .picture(let path, let data):
            // A turned picture: its anchor holds the turned box, its sides
            // swapped between 45° and 135° (lo-twoCellAnchor_editAs_oneCell's
            // at 240°, a 330 by 352 pt box in Excel's print, where ours drew
            // it upright in 218 by 284).
            guard d.rotation != 0 else { _paintPicture(canvas, path, data, in: r, crop: d.crop); return }
            let turn = (d.rotation.truncatingRemainder(dividingBy: 180) + 180).truncatingRemainder(dividingBy: 180)
            let box = turn >= 45 && turn < 135 ? Rect.fromCenter(center: r.center, width: r.height, height: r.width) : r
            canvas.save()
            canvas.translate(r.center.dx, r.center.dy)
            canvas.rotate(d.rotation * .pi / 180)
            canvas.translate(-r.center.dx, -r.center.dy)
            _paintPicture(canvas, path, data, in: box, crop: d.crop)
            canvas.restore()
        case .chart:
            guard let chart else { return }
            // Excel's chart area: its own fill and outline where the chart
            // gives them (chart-tdf161607's grey "Background 2, darker 50%"
            // with a black edge), else the theme's background with a light
            // grey edge.
            let p = Paint()
            p.style = .fill
            if !chart.areaNoFill {
                p.color = chart.areaFill ?? theme.background
                if let g = chart.areaGradient, let shader = SlidePainter.gradientShader(g, r) { p.shader = shader }
                if let ink = chart.areaPattern, ChartPainter._hatch({ let q = Path(); q.addRect(r); return q }(), ink, k: 1, canvas) {
                    // (A pattern-filled chart area, hatched: chart-chart-hatch-fill's.)
                } else {
                    canvas.drawRect(r, p)
                }
                p.shader = nil
            }
            if !chart.areaNoLine {
                p.style = .stroke
                let w = chart.areaLineWidth.map { $0 * scale } ?? 1
                p.strokeWidth = w
                p.color = chart.areaLine ?? Color(0xFFD9D9D9)
                if chart.areaLineCompound {
                    // (Excel's print of a thickThin line: a 0.31 pt hairline at the frame edge and a 0.56 pt one 0.9 pt inside it, chart-external_str_ref.)
                    p.strokeWidth = 0.31 * scale
                    canvas.drawRect(r.deflate(0.155 * scale), p)
                    p.strokeWidth = 0.56 * scale
                    canvas.drawRect(r.deflate(0.9 * scale + 0.28 * scale), p)
                } else {
                    canvas.drawRect(r.deflate(w / 2), p)
                }
            }
            // Excel's chart text is three quarters of PowerPoint's (14pt
            // titles, 9pt labels against 18.6 and 12), the painter's sizes.
            // (A size the chart states is printed as stated: `statedTextScaled`.)
            // A 2007-style chart that says nothing of its text prints it at
            // 10 pt and its title at 18, as PowerPoint does, not three
            // quarters of that (47813, chart-rAngAx, WithChart: 10 pt in
            // Excel's print, ours 7.5).
            var stated = chart.statedTextScaled(by: 4.0 / 3)
            stated.onSheet = true
            // (A bubble whose y is text, a header cell: Excel plots it at 0, as it does a text cell in any chart's values.)
            for j in stated.series.indices {
                guard let zs = stated.series[j].bubbleSizes else { continue }
                for i in stated.series[j].values.indices where stated.series[j].values[i] == nil && (zs[safe: i] ?? nil) != nil { stated.series[j].values[i] = 0 }
            }
            if stated.textSize == nil, stated.plainText || stated.sizeUnstated, !stated.styled2013 {
                stated.textSize = 10 * 4.0 / 3
                if stated.titleSize == nil { stated.titleSize = 18 * 4.0 / 3 }
            }
            // Nothing of it outside its area, as Excel draws none: 45540's
            // pie labels set below the frame printed over the cells there.
            if !chart.series.isEmpty {
                canvas.save()
                canvas.clipRect(r)
                // (Strokes in points on the page: see `PointStrokeCanvas`; markers' size too.)
                ChartPainter.paint(stated, PointStrokeCanvas(canvas), r, pxPerPt: scale * 0.75, theme: theme)
                canvas.restore()
            }
        }
    }

    /// A picture's bytes into `r`: a bitmap through the codec, a metafile
    /// (WMF, EMF — what an embedded object's picture usually is) played.
    func _paintPicture(_ canvas: any Canvas, _ path: String, _ data: Data, in r: Rect, crop: [Double]? = nil) {
        if let played = _metafile(path, data) {
            played.paint(canvas, in: r, image: { self._image($0.id, $0.data) }, font: { OfficeFonts.drawn($0) })
        } else if !Metafile.isMetafile(data), let image = _image(path, data) {
            let w = Double(image.width), h = Double(image.height)
            let src = crop.map { Rect.fromLTRB($0[0] * w, $0[1] * h, w - $0[2] * w, h - $0[3] * h) } ?? Rect.fromLTWH(0, 0, w, h)
            canvas.drawImageRect(image, src, r, Paint())
        }
    }

    /// Embedded objects and controls: each one's picture, or the form
    /// control drawn.
    func _paintObjects(_ canvas: any Canvas, _ ws: Worksheet, clip: Rect) {
        for o in ws.objects where !(printing && o.screenOnly) {
            let r = drawingRect(o.anchor)
            guard r.width > 1, r.height > 1, r.overlaps(clip) else { continue }
            switch o.kind {
            case .preview(let path, let data):
                _paintPicture(canvas, path, data, in: r)
                if o.framed {
                    let rule = Paint()
                    rule.style = .stroke
                    rule.strokeWidth = 0.75 * scale
                    rule.color = Color(0xFF000000)
                    canvas.drawRect(r, rule)
                }
            case .control(let control): control.paint(canvas, in: r, pt: scale)
            }
        }
    }

    /// Metafiles, parsed once each; nil for one that draws nothing read here.
    private var _metafiles: [String: Metafile?] = [:]
    func _metafile(_ key: String, _ data: Data) -> Metafile? {
        guard Metafile.isMetafile(data) else { return nil }
        _ = _imagesOfThisBook()
        _forgetIfChanged(key, data)
        if let known = _metafiles[key] { return known }
        Metafile.textFollowsRecordAdvances = true
        defer { Metafile.textFollowsRecordAdvances = false }
        let played = Metafile(data, id: key)
        _metafiles[key] = .some(played)
        return played
    }

    private var _images: [String: Image] = [:]
    private var _decoding: Set<String> = []
    /// The workbook the cache is of: its keys are part names, and every
    /// workbook has an `xl/media/image1.png`.
    private var _imagesBook: ObjectIdentifier? = nil

    /// The open workbook, with the cache emptied of any other's pictures.
    private func _imagesOfThisBook() -> ObjectIdentifier {
        let book = ObjectIdentifier(controller.book)
        if _imagesBook != book {
            for image in _images.values { image.dispose() }
            _images.removeAll(); _decoding.removeAll(); _metafiles.removeAll(); _imageData.removeAll()
            _imagesBook = book
        }
        return book
    }

    /// The bytes each cached part was decoded from. A part name is not a
    /// picture's identity within one workbook either: insert a picture,
    /// undo, insert another, and the second takes the freed name.
    private var _imageData: [String: Data] = [:]

    /// Drops what is cached under `key` when it was decoded from other bytes.
    private func _forgetIfChanged(_ key: String, _ data: Data) {
        if let known = _imageData[key], known == data { return }
        if _imageData[key] != nil {
            _images.removeValue(forKey: key)?.dispose()
            _metafiles.removeValue(forKey: key)
            _decoding.remove(key)
        }
        _imageData[key] = data
    }

    /// A picture, decoded once; nil (and a repaint later) while it decodes.
    func _image(_ key: String, _ data: Data) -> Image? {
        let book = _imagesOfThisBook()
        _forgetIfChanged(key, data)
        if let image = _images[key] { return image }
        guard !_decoding.contains(key) else { return nil }
        _decoding.insert(key)
        let bytes = [UInt8](data)
        Task { @MainActor [weak self] in
            var decoded: Image? = nil
            if let codec = try? await instantiateImageCodec(bytes) {
                decoded = (try? await codec.getNextFrame())?.image
                codec.dispose()
            }
            guard let self, self.mounted || self._headless != nil, self._imagesBook == book,
                  self._imageData[key] == data else { decoded?.dispose(); return }
            self._decoding.remove(key)
            if let decoded {
                if self._images[key] == nil { self._images[key] = decoded } else { decoded.dispose() }
                self._repaint.notifyListeners()
            }
        }
        return nil
    }

    /// The picture decoded and waited for (an export's way in).
    @MainActor
    func _decodeNow(_ key: String, _ data: Data) async {
        // (The cache is this workbook's from here on: left unclaimed, the
        // first page painted would empty it of what was decoded for it.)
        _ = _imagesOfThisBook()
        _forgetIfChanged(key, data)
        guard _images[key] == nil else { return }
        var decoded: Image? = nil
        if let codec = try? await instantiateImageCodec([UInt8](data)) {
            decoded = (try? await codec.getNextFrame())?.image
            codec.dispose()
        }
        guard let decoded else { return }
        guard _imageData[key] == data else { decoded.dispose(); return }
        if _images[key] == nil { _images[key] = decoded } else { decoded.dispose() }
    }

    /// A local point in global coordinates.
    func global(_ local: Offset) -> Offset { _box?.localToGlobal(_screen(local)) ?? local }

    /// A cell's top-right corner in global coordinates (where a note opens).
    func globalTopRight(of a: CellAddress) -> Offset {
        let r = rect(a)
        let local = _screen(Offset(r.right + 8, r.top))
        return _box?.localToGlobal(local) ?? local
    }

    /// A validation list's arrow: a button just right of the active cell.
    func listButton() -> Rect? {
        let c = controller
        guard !printing, edit == nil, c.selectedDrawing == nil, let rule = c.validation(at: c.active),
              rule.type == "list", rule.arrow else { return nil }
        let r = rect(c.active)
        return Rect.fromLTWH(r.right + 1, r.top, min(16 * zoom, max(10, r.height)), r.height)
    }

    /// Excel's Paste Options button: just below and right of what the last paste filled, until the cells change.
    /// After a fill-handle fill it is the Auto Fill Options button there instead, and after a Flash Fill it sits
    /// beside the first cell filled (X-FI-1).
    func pasteButton() -> Rect? {
        let c = controller
        guard !printing, edit == nil, c.selectedDrawing == nil else { return nil }
        if let l = c.pasteOptions {
            let r = rect(l.range.bottomRight)
            return Rect.fromLTWH(r.right + 2, r.bottom + 2, 24, 20)
        }
        guard let f = c.fillOptions else { return nil }
        if f.how == .flash, let first = f.changed.first {
            let r = rect(first)
            return Rect.fromLTWH(r.right + 2, r.top, 24, 20)
        }
        let r = rect(f.source.union(f.target).bottomRight)
        return Rect.fromLTWH(r.right + 2, r.bottom + 2, 24, 20)
    }

    /// A clipboard with a small arrow after it, as Excel draws the button.
    private func _paintPasteButton(_ canvas: any Canvas, _ b: Rect, ink: Color, dark: Bool) {
        let fill = Paint()
        fill.color = dark ? Color(0xFF3A3A3A) : Color(0xFFF3F3F3)
        canvas.drawRect(b, fill)
        let edge = Paint()
        edge.style = .stroke
        edge.strokeWidth = 1
        edge.color = dark ? Color(0xFF6A6A6A) : Color(0xFFABABAB)
        canvas.drawRect(b.deflate(0.5), edge)
        let line = Paint()
        line.style = .stroke
        line.strokeWidth = 1
        line.color = ink
        let x = b.left.rounded() + 4.5, y = b.top.rounded() + 4.5
        if controller.pasteOptions == nil {
            // Auto Fill Options: a small grid of cells, the lower ones filled.
            canvas.drawRect(Rect.fromLTWH(x, y, 10, 11), line)
            canvas.drawLine(Offset(x, y + 5.5), Offset(x + 10, y + 5.5), line)
            canvas.drawLine(Offset(x + 5, y), Offset(x + 5, y + 11), line)
            fill.color = ink
            canvas.drawRect(Rect.fromLTWH(x, y + 5.5, 10, 5.5), fill)
        } else {
            canvas.drawRect(Rect.fromLTWH(x, y, 10, 12), line)
            canvas.drawRect(Rect.fromLTWH(x + 3, y - 1, 4, 2), line)
        }
        let tri = Path()
        let cx = b.right - 5, cy = b.center.dy
        tri.moveTo(cx - 2.5, cy - 1.5); tri.lineTo(cx + 2.5, cy - 1.5); tri.lineTo(cx, cy + 1.5); tri.close()
        fill.color = ink
        canvas.drawPath(tri, fill)
    }

    /// A filter dropdown: a square in the header cell's bottom-right corner.
    func filterButton(_ a: CellAddress) -> Rect {
        let r = rect(a)
        let side = max(0, min(r.height - 2, 16 * zoom, r.width - 2))
        return Rect.fromLTWH(r.right - side - 1, r.bottom - side - 1, side, side)
    }

    /// Scroll so the cell is fully in view (frozen cells always are).
    func reveal(_ a: CellAddress) {
        let ca = cols, ra = rows
        let fw = ca.start(frozenCols), fh = ra.start(frozenRows)
        let viewW = paneRight - headerWidth - paneOX - fw, viewH = paneBottom - headerHeight - paneOY - fh
        guard viewW > 0, viewH > 0 else { return }
        if a.col >= frozenCols {
            let x0 = ca.start(a.col) - fw, x1 = x0 + ca.size(a.col)
            if x0 < scrollX { scrollX = x0 } else if x1 > scrollX + viewW { scrollX = min(x0, x1 - viewW) }
        }
        if a.row >= frozenRows {
            let y0 = ra.start(a.row) - fh, y1 = y0 + ra.size(a.row)
            if y0 < scrollY { scrollY = y0 } else if y1 > scrollY + viewH { scrollY = min(y0, y1 - viewH) }
        }
        _repaint.notifyListeners()
    }

    private func _scroll(by dx: Double, _ dy: Double) {
        let ca = cols, ra = rows
        scrollX = max(0, scrollX + dx)
        scrollY = max(0, scrollY + dy)
        let maxX = ca.start(CellAddress.maxCols) - ca.start(frozenCols) - (paneRight - headerWidth - paneOX - ca.start(frozenCols))
        let maxY = ra.start(CellAddress.maxRows) - ra.start(frozenRows) - (paneBottom - headerHeight - paneOY - ra.start(frozenRows))
        scrollX = min(scrollX, max(0, maxX))
        scrollY = min(scrollY, max(0, maxY))
        _repaint.notifyListeners()
    }

    // MARK: Editing

    /// Start editing the active cell: with `replace`, typing replaces it
    /// (Enter mode); otherwise the caret goes at the end of what is there.
    func beginEdit(replace: String? = nil) {
        marquee = nil
        let a = controller.active
        // A locked cell on a protected sheet does not open for editing.
        if controller.protection() != nil && controller.isLocked(a) {
            _w.onStatus(WorkbookController.protectedMessage)
            return
        }
        let text = replace ?? controller.input(a)
        var e = CellEdit(cell: a, text: Array(text), caret: text.count, enterMode: replace != nil)
        e.replaced = replace != nil
        // A rich string opens with its runs' fonts (typing over the cell starts it plain).
        if replace == nil, let rich = controller.sheet.cells[a]?.richText, rich.text == text, let runs = rich.runs {
            let f = runs.flatMap { Array(repeating: $0.format, count: $0.text.count) }
            if f.count == e.text.count { e.formats = f; e.formatsText = e.text }
        }
        edit = e
        reveal(a)
        _w.onEditText(text)
        _repaint.notifyListeners()
        _ime?.sync()
        ScreenReader.announce("Editing \(a.a1)")
    }

    /// Put the editor's text into the cell. Returns false if nothing was being edited.
    @discardableResult
    func commitEdit() -> Bool {
        guard let e = edit else { return false }
        edit = nil
        _composing = nil
        _pointRef = nil
        _ime?.sync()
        var text = String(e.text)
        // Excel closes the parentheses a formula left open.
        if text.hasPrefix("=") {
            let open = text.filter { $0 == "(" }.count - text.filter { $0 == ")" }.count
            if open > 0 { text += String(repeating: ")", count: open) }
        }
        // Data validation: an entry its rule objects to raises the rule's alert: Stop (Retry / Cancel)
        // refuses it, Warning (Yes / No / Cancel) and Information (OK / Cancel) let it in when
        // accepted; formulas are not checked. Without a dialog host the style alone decides.
        var verdict: String? = nil
        if text != controller.input(e.cell), !text.hasPrefix("=") {
            let value = text.isEmpty ? CellValue.empty : (InputParser.parse(text)?.value ?? .text(text))
            if let ask = controller.onValidationAlert, let alert = controller.validationAlert(value, at: e.cell) {
                let finish: () -> Void = { [weak self] in self?._finishCommit(e, text) }
                ask(alert) { [weak self] choice in
                    guard let self else { return }
                    switch choice {
                    case .accept: finish()
                    case .retry:
                        self.edit = e
                        self._w.onEditText(String(e.text))
                        self._repaint.notifyListeners()
                        self._ime?.sync()
                    case .cancel:
                        self._w.onEditText(nil)
                        self._repaint.notifyListeners()
                    }
                }
                return true
            }
            if let v = controller.validationVerdict(value, at: e.cell) {
                if v.refused {
                    _w.onStatus(v.message)
                    _w.onEditText(nil)
                    _repaint.notifyListeners()
                    return true
                }
                verdict = v.message
            }
        }
        _finishCommit(e, text, verdict: verdict)
        return true
    }

    /// The part of committing an edit that follows validation: put the text in, widen, report.
    private func _finishCommit(_ e: CellEdit, _ text: String, verdict: String? = nil) {
        var e = e
        e.syncFormats()
        let runs = String(e.text) == text ? e.runs() : nil
        // (An edit keeps the reading guides over the text it left alone; with no editor fonts, the runs are matched to the edit.)
        let given: [RichRun]?? = e.formats != nil && String(e.text) == text ? .some(runs) : nil
        let old = e.replaced ? nil : controller.sheet.cells[e.cell]?.richText
        let rich = old.map { $0.edited(to: text, runs: given) } ?? runs.map { RichText(text: text, runs: $0, xml: nil) }
        let was = controller.sheet.cells[e.cell]?.richText?.runs?.flatMap { Array(repeating: $0.format, count: $0.text.count) }
        // (Unchanged, a rich string keeps the file's own XML.)
        if text != controller.input(e.cell) || e.formats != was {
            controller.setInputs([(e.cell, text)], rich: [e.cell: rich])
            _widenForNumber(e.cell)
            controller.growTable(toInclude: e.cell)
        }
        if let verdict { _w.onStatus(verdict) }
        if let v = controller.sheet.cells[e.cell]?.value, case .text(let s) = v, s.hasPrefix("="), text.hasPrefix("=") {
            _w.onStatus("There's a problem with this formula")
        }
        _w.onEditText(nil)
        _repaint.notifyListeners()
    }

    /// A date or formatted number typed into a column still at its default
    /// width widens the column to show it, as Excel does, rather than
    /// ######## (=TODAY() in a fresh sheet). General numbers shorten
    /// instead, and a column given a width keeps it.
    private func _widenForNumber(_ a: CellAddress) {
        let c = controller, ws = c.sheet
        guard ws.colWidths[a.col] == nil || ws.widenedCols.contains(a.col), let cell = ws.cells[a], case .number = cell.value else { return }
        let st = c.book.style(cell.style)
        guard st.numberFormat != "General", !c.sheet.merges.contains(where: { $0.contains(a) && $0.cols > 1 }) else { return }
        let text = NumberFormat.display(cell.value, st.numberFormat, width: 255).text
        let w = (texts.painter(text, _textStyle(st, color: nil, ink: Color(0xFF00_0000))).width + 4 * zoom) / scale + 1.5
        guard w > ws.colWidth(a.col) else { return }
        ws.colWidths[a.col] = (w * 4).rounded(.up) / 4
        ws.widenedCols.insert(a.col)
    }

    /// A frame of dashes two pixels wide on a light underlay, drawn only
    /// where it is in view (a whole column's frame is a million rows long).
    private func _dashedFrame(_ canvas: any Canvas, _ r: Rect, view: Rect, ink: Color, under: Color?,
                              half: Double = 1, dash: Double = 4, period: Double = 8) {
        let p = Paint()
        p.style = .fill
        func line(_ fixed: Double, _ from: Double, _ to: Double, horizontal: Bool) {
            let lo = horizontal ? view.left : view.top, hi = horizontal ? view.right : view.bottom
            let flo = horizontal ? view.top : view.left, fhi = horizontal ? view.bottom : view.right
            guard fixed >= flo - 1, fixed <= fhi + 1 else { return }
            let a = max(from, lo), b = min(to, hi)
            guard b > a else { return }
            func bar(_ s: Double, _ e: Double) {
                canvas.drawRect(horizontal ? Rect.fromLTRB(s, fixed - half, e, fixed + half) : Rect.fromLTRB(fixed - half, s, fixed + half, e), p)
            }
            if let under { p.color = under; bar(a, b) }
            p.color = ink
            var x = from + ((a - from) / period).rounded(.down) * period
            while x < b { bar(max(x, a), min(x + dash, b)); x += period }
        }
        line(r.top, r.left, r.right, horizontal: true)
        line(r.bottom, r.left, r.right, horizontal: true)
        line(r.left, r.top, r.bottom, horizontal: false)
        line(r.right, r.top, r.bottom, horizontal: false)
    }

    func cancelEdit() {
        guard edit != nil else { return }
        ScreenReader.announce("Edit cancelled")
        edit = nil
        _composing = nil
        _pointRef = nil
        _ime?.sync()
        _w.onEditText(nil)
        _repaint.notifyListeners()
    }

    /// The formula bar changed the text while the cell is being edited.
    func setEditText(_ s: String) {
        if edit == nil { edit = CellEdit(cell: controller.active, text: [], caret: 0, enterMode: false) }
        edit!.text = Array(s)
        edit!.caret = edit!.text.count
        _repaint.notifyListeners()
        _ime?.sync()
    }

    // MARK: Text input (IME)

    /// The editor as the plugin sees it: nothing while no cell is open.
    var textInputValue: TextEditingValue {
        get {
            guard let e = edit else { return TextEditingValue(text: "", selection: TextSelection(offset: 0)) }
            let c = _composing.map { TextRange(start: $0.lowerBound, end: $0.upperBound) } ?? TextRange.empty
            return TextEditingValue(text: String(e.text),
                                    selection: TextSelection(baseOffset: e.selection == nil ? e.caret : e.anchor ?? e.caret, extentOffset: e.caret),
                                    composing: c)
        }
        set {
            if edit == nil {
                // The first character typed opens the cell, replacing it,
                // as it does from the key path.
                if newValue.text.isEmpty { return }
                // A shape that takes text selected: the keyboard's first letters open it, as typed keys do.
                if let d = controller.selectedDrawing, controller.shapeText(d) != nil {
                    _imeTrace("opens shape \(d) for typing")
                    beginShapeEdit(d, typing: newValue.text)
                    return
                }
                // The text a done just committed, coming back from the platform: its stale copy, not typing. It would
                // reopen a cell with it and hide the committed text (iPad, 2026-11-29).
                if let echo = _doneEcho, echo.text == newValue.text, Date().timeIntervalSince1970 - echo.at < 0.5 {
                    _imeTrace("dropped the echo of \(newValue.text.count) characters")
                    return
                }
                _doneEcho = nil
                _imeTrace("opens an edit at \(controller.active)")
                beginEdit(replace: "")
                guard edit != nil else { _ime?.sync(force: true); return }
            }
            var e = edit!
            e.text = Array(newValue.text)
            let sel = newValue.selection
            e.caret = sel.isValid ? min(max(0, sel.extentOffset), e.text.count) : e.text.count
            e.anchor = sel.isValid && !sel.isCollapsed ? min(max(0, sel.baseOffset), e.text.count) : nil
            _dismissEditMenu()
            edit = e
            let c = newValue.composing
            _composing = c.isValid && !c.isCollapsed ? max(0, c.start) ..< min(c.end, e.text.count) : nil
            _pointRef = nil
            _w.onEditText(String(e.text))
            _repaint.notifyListeners()
        }
    }

    /// The on-screen keyboard's return key ("done" on the iPad): what Return does, the cell committed and the next one
    /// down chosen. It comes as the plugin's action, never as a key, so it went nowhere before (iPad, 2026-11-29).
    func textInputPerformAction(_ action: String) {
        guard action == "TextInputAction.done" || action == "TextInputAction.newline" else { return }
        _composing = nil
        let committed = edit.map { String($0.text) }
        _imeTrace("\(action) at \(controller.active), editing \(edit.map { "\($0.cell)" } ?? "nothing")")
        let enter: Int64 = 0x1_0000_000D
        if _keyUnchorded(KeyData(timeStamp: 0, type: .down, physical: enter, logical: enter, character: nil, synthesized: true)) {
            if let committed, !committed.isEmpty { _doneEcho = (committed, Date().timeIntervalSince1970) }
            // A new session, as a number cell's change of keyboard makes: the keyboard's copy of the committed text
            // goes, and with it the late message that reopened the cell and drew it blank (a text cell to a text
            // cell kept the session; iPad, 2026-11-29).
            _ime?.restart()
            _imeTrace("committed; now at \(controller.active), editing \(edit.map { "\($0.cell)" } ?? "nothing")")
            _repaint.notifyListeners()
            DispatchQueue.main.async { [weak self] in
                self?._repaint.notifyListeners()
                PlatformDispatcher.instance.scheduleFrame()
            }
        }
    }

    /// The text a done committed and when, while the platform may still send its stale copy back.
    private var _doneEcho: (text: String, at: Double)? = nil

    /// The keyboard's messages to the grid, on stderr with OFFICE_HOST_LOG set (native only).
    private func _imeTrace(_ s: @autoclosure () -> String) {
        #if !os(WASI)
        guard SheetGridState._imeLog else { return }
        fputs("[sheets-ime] \(Date().timeIntervalSince1970) \(s())\n", stderr)
        #endif
    }
    #if !os(WASI)
    private static let _imeLog = ProcessInfo.processInfo.environment["OFFICE_HOST_LOG"] != nil
    #endif

    /// Insert Symbol: into the cell being edited, or into the active cell (opened for editing at its end).
    func insertSymbol(_ s: String) {
        if edit == nil { beginEdit() }
        _insert(s)
    }

    private func _insert(_ s: String) {
        guard var e = edit else { return }
        let chars = Array(s)
        _ = e.deleteSelection()
        e.text.insert(contentsOf: chars, at: e.caret)
        e.caret += chars.count
        edit = e
        _dismissEditMenu()
        _w.onEditText(String(e.text))
        _repaint.notifyListeners()
    }

    /// An input method's unfinished text (a Pinyin syllable still being chosen) stands as typed: it is already in the
    /// cell's text, so ending the composition is only telling the keyboard it is no longer marked.
    private func _endComposition() {
        guard _composing != nil else { return }
        _composing = nil
        _ime?.sync()
    }

    var isEditing: Bool { edit != nil }

    /// A font change made while characters of the cell being edited are selected: it goes on them alone. False when
    /// none are selected, in a formula, or the change is not to the font (a fill, an alignment), which the cell takes.
    func formatSelection(_ change: (inout CellStyle) -> Void) -> Bool {
        guard var e = edit, let sel = e.selection, e.text.first != "=" else { return false }
        let base = controller.style(at: e.cell)
        e.syncFormats()
        var f = e.formats ?? Array(repeating: RichRun(text: ""), count: e.text.count)
        guard f.count == e.text.count else { return false }
        for i in sel {
            let was = f[i].applied(to: base)
            var now = was
            change(&now)
            guard RichRun.onlyFontDiffers(was, now) else { return false }
            if now != was {
                let old = f[i]
                f[i] = RichRun.font(of: now, book: controller.book)
                f[i].origin = old.origin ?? RichRun.Origin(xml: old.rPr, fontName: old.fontName, color: old.color)
                    ?? (old.format == RichRun(text: "") ? cellFontOrigin(base) : nil)
            }
        }
        e.formats = f
        e.formatsText = e.text
        edit = e
        _repaint.notifyListeners()
        return true
    }

    /// The cell's own `<font>` as the file wrote it, for a character in the cell's font restyled in the editor.
    func cellFontOrigin(_ st: CellStyle) -> RichRun.Origin? {
        let book = controller.book
        guard let b = st.baseXf, b < book.styles.count, let src = book.styleSource, b < src.xfs.count,
              let fid = Int(src.xfs[b].attrs["fontId"] ?? "0"), fid < src.fonts.count else { return nil }
        let was = book.styles[b]
        return RichRun.Origin(xml: src.fonts[fid], fontName: book.fontName(was), color: was.color)
    }

    /// The style the first selected character of the cell being edited shows, nil when none is selected.
    func selectionStyle() -> CellStyle? {
        guard var e = edit, let sel = e.selection else { return nil }
        e.syncFormats()
        let base = controller.style(at: e.cell)
        guard let f = e.formats, sel.lowerBound < f.count else { return base }
        return f[sel.lowerBound].applied(to: base)
    }

    /// Text typed from outside the keyboard (the bar over it): into the cell being edited, at the caret.
    func typeText(_ s: String) {
        guard edit != nil else { return }
        _endComposition()
        _pointRef = nil
        _insert(s)
        _ime?.sync()
    }

    /// F4 from outside the keyboard: the reference at the caret cycles absolute and relative.
    func cycleAbsoluteReference() {
        _endComposition()
        _cycleAbsolute()
        _ime?.sync()
    }

    // MARK: Keys

    /// F4: the reference at the caret cycles A1 → $A$1 → A$1 → $A1 → A1.
    private func _cycleAbsolute() {
        guard var e = edit, e.text.first == "=" else { return }
        let chars = e.text
        // The reference ending at (or containing) the caret.
        var end = e.caret
        while end < chars.count, chars[end].isLetter || chars[end].isNumber || chars[end] == "$" { end += 1 }
        var start = min(e.caret, chars.count)
        while start > 0, chars[start - 1].isLetter || chars[start - 1].isNumber || chars[start - 1] == "$" { start -= 1 }
        let token = String(chars[start ..< end])
        guard let p = CellRefText.parse(Substring(token)), p.rest.isEmpty, let row = p.row, let col = p.col else { return }
        let (colAbs, rowAbs): (Bool, Bool)
        switch (p.colAbs, p.rowAbs) {
        case (false, false): (colAbs, rowAbs) = (true, true)
        case (true, true): (colAbs, rowAbs) = (false, true)
        case (false, true): (colAbs, rowAbs) = (true, false)
        default: (colAbs, rowAbs) = (false, false)
        }
        let next = RefEnd(row: row, col: col, rowAbs: rowAbs, colAbs: colAbs).text
        e.text.replaceSubrange(start ..< end, with: Array(next))
        e.caret = start + next.count
        edit = e
        _w.onEditText(String(e.text))
        _repaint.notifyListeners()
    }

    private func _key(_ k: KeyData) -> Bool {
        if _chords.track(k) { return false }
        guard k.type != .up else { return false }
        // A shape just opened for typing: the keys typed before its editor takes the keyboard are its.
        if let e = _shapeEdit {
            if let t = _chords.typedText(k), !_chords.primary, !_chords.control { e.text.insertText(t); return true }
            if KeyChordTracker.named(k.logical) == .escape { commitShapeEdit(); return true }
        }
        // While an input method composes, every key is its: Enter commits
        // the candidate, Escape cancels, arrows move inside the marked
        // text, Backspace shortens it.
        if _ime?.isComposing == true { return false }
        let handled = _keyUnchorded(k)
        // What the key did to the editor, the plugin hears (a key the
        // plugin had — typed text — it reported itself).
        if handled { _ime?.sync() }
        return handled
    }

    private func _keyUnchorded(_ k: KeyData) -> Bool {
        // A double click is two clicks with nothing between them.
        _lastClick = nil
        let named = KeyChordTracker.named(k.logical)
        let c = controller

        // Alt+Down: the column's words in a list; Up/Down move, Enter or Tab take one, anything else closes it.
        if let list = _pick {
            switch named {
            case .up, .down:
                _pickIndex = ((_pickIndex + (named == .down ? 1 : -1)) % list.count + list.count) % list.count
                _repaint.notifyListeners(); return true
            case .enter, .tab:
                let w = list[min(_pickIndex, list.count - 1)]
                _pick = nil
                if var e = edit {
                    e.text = Array(w); e.caret = e.text.count; e.anchor = nil
                    edit = e; _w.onEditText(w)
                } else {
                    beginEdit(replace: w); _ = commitEdit()
                }
                _repaint.notifyListeners(); return true
            case .escape:
                _pick = nil; _repaint.notifyListeners(); return true
            default:
                _pick = nil
            }
        }
        if named == .down, _chords.alt, !_chords.control, !_chords.shift {
            let words = c.columnWords(at: edit?.cell ?? c.active)
            if !words.isEmpty { _pick = words; _pickIndex = 0; _repaint.notifyListeners() }
            return true
        }

        // ⌃` shows the formulas in the cells, or their results again.
        if edit == nil, _chords.control || _chords.primary, k.logical == 0x60 { c.toggleShowFormulas(); return true }
        // ⌃; today's date, ⌃⇧; the time, typed into the cell as Excel puts
        // them (the editor opens with it, as if typed).
        if _chords.control || _chords.primary, k.logical == 0x3B || k.logical == 0x3A {
            let now = ExcelDate.now()
            let text = _chords.shift || k.logical == 0x3A
                ? NumberFormat.format(now - now.rounded(.down), "h:mm AM/PM").text
                : NumberFormat.format(now.rounded(.down), "m/d/yyyy").text
            if edit != nil { _pointRef = nil; _insert(text) } else { beginEdit(replace: text) }
            return true
        }
        // ⇧Space the selection's whole rows, ⌃Space its whole columns, both
        // the sheet — not a space typed into the cell.
        if edit == nil, k.logical == 0x20, _chords.shift || _chords.control || _chords.primary {
            let sel = c.selection
            let rows = _chords.shift, cols = _chords.control || _chords.primary
            c.select(range: CellRange(top: cols ? 0 : sel.top, left: rows ? 0 : sel.left,
                                      bottom: cols ? CellAddress.maxRows - 1 : sel.bottom,
                                      right: rows ? CellAddress.maxCols - 1 : sel.right),
                     active: c.active)
            return true
        }

        // Ctrl++ and Ctrl+-: insert and delete cells.
        if _chords.primary, edit == nil, k.logical == 0x2D || k.logical == 0x3D || k.logical == 0x2B {
            if _w.onShortcut(k.logical == 0x2D ? "-" : "+", _chords) { return true }
        }
        // Alt+=: AutoSum.
        if _chords.alt, !_chords.primary, edit == nil, k.logical == 0x3D { Ribbon._autoSum(c); return true }
        // Chords first. ⌘/ (the shortcut list) and ⌘1 (Format Cells) are not letters, so the window gets them here.
        if _chords.primary, k.logical == 0x2F || k.logical == 0x31,
           _w.onShortcut(Character(UnicodeScalar(UInt8(k.logical))), _chords) { return true }
        if _chords.primary, let letter = KeyChordTracker.letter(k.logical) {
            switch letter {
            case "z" where edit == nil: _chords.shift ? c.redo() : c.undo(); return true
            case "y" where edit == nil: c.redo(); return true
            case "a" where edit == nil:
                c.select(range: CellRange(top: 0, left: 0, bottom: CellAddress.maxRows - 1, right: CellAddress.maxCols - 1),
                         active: c.active)
                return true
            case "b" where edit?.selection != nil, "i" where edit?.selection != nil, "u" where edit?.selection != nil:
                let key: WritableKeyPath<CellStyle, Bool> = letter == "b" ? \.bold : letter == "i" ? \.italic : \.underline
                _ = c.toggleStyle(key)
                return true
            case "b" where edit == nil: ScreenReader.announce("Bold \(c.toggleStyle(\.bold) ? "on" : "off")"); return true
            case "i" where edit == nil: ScreenReader.announce("Italic \(c.toggleStyle(\.italic) ? "on" : "off")"); return true
            case "u" where edit == nil: ScreenReader.announce("Underline \(c.toggleStyle(\.underline) ? "on" : "off")"); return true
            case "c" where edit == nil: copySelection(cut: false); return true
            case "x" where edit == nil: copySelection(cut: true); return true
            case "d" where edit == nil: c.fillDown(); return true
            case "e" where edit == nil:
                if let m = c.flashFill() { _w.onStatus(m) }
                return true
            case "r" where edit == nil: c.fillRight(); return true
            case "v" where isPasteSpecialChord(control: _chords.control, alt: _chords.alt, meta: _chords.meta) && edit == nil:
                _ = _w.onShortcut("v", _chords)   // the shell opens Paste Special
                return true
            case "v" where _chords.shift && edit == nil:
                paste(PasteSpecial(what: .values))   // Ctrl+Shift+V: values only
                return true
            case "v":
                paste()
                return true
            default:
                if _w.onShortcut(letter, _chords) { return true }
                return false
            }
        }

        if var e = edit {
            // Enter or Tab takes the grey rest of a word from the column, then goes on as usual.
            if (named == .enter || named == .tab), completion == nil, !_chords.alt, !_chords.control, !_chords.shift,
               let g = columnGhost {
                e.text = Array(g); e.caret = e.text.count; e.anchor = nil
                edit = e; _w.onEditText(g)
            }
            switch named {
            case .tab where completion != nil && !_chords.shift:
                if let comp = completion {
                    let name = comp.matches[min(_completeIndex, comp.matches.count - 1)]
                    let r = FormulaHelp.accept(name, in: e.text, from: comp.start, caret: e.caret)
                    e.text = r.text; e.caret = r.caret; e.anchor = nil
                    _completeIndex = 0
                    edit = e; _w.onEditText(String(e.text)); _repaint.notifyListeners()
                }
                return true
            case .up where completion != nil, .down where completion != nil:
                if let comp = completion {
                    let n = comp.matches.count
                    _completeIndex = ((min(_completeIndex, n - 1) + (named == .down ? 1 : -1)) % n + n) % n
                    _repaint.notifyListeners()
                }
                return true
            case .escape where completion != nil:
                _completeDismissedFor = String(e.text); _repaint.notifyListeners(); return true
            case .enter where _chords.alt:
                // Alt+Enter: a line break inside the cell, as Excel's (which
                // turns its Wrap Text on; setInputs does).
                _pointRef = nil; _insert("\n"); return true
            case .enter where (_chords.control || _chords.primary) && _chords.shift:
                // Ctrl+Shift+Enter: an array formula over the selection (one cell when the edit is outside it).
                var text = String(e.text)
                if text.hasPrefix("=") {
                    let open = text.filter { $0 == "(" }.count - text.filter { $0 == ")" }.count
                    if open > 0 { text += String(repeating: ")", count: open) }
                    let sel = c.selection
                    let range = sel.contains(e.cell) ? sel : CellRange(top: e.cell.row, left: e.cell.col, bottom: e.cell.row, right: e.cell.col)
                    cancelEdit()
                    c.setArrayFormula(text, over: range)
                    c.select(range: range, active: CellAddress(row: range.top, col: range.left))
                } else {
                    commitEdit()
                    c.advance(rows: 1, cols: 0)
                }
                reveal(c.active)
                return true
            case .enter where _chords.control || (_chords.primary && !_chords.shift):
                // ⌃↩ / ⌘↩: what was typed goes into every selected cell.
                let text = String(e.text)
                cancelEdit()
                c.fillSelection(with: text)
                return true
            case .function(4):
                _cycleAbsolute()
                return true
            case .enter:
                commitEdit()
                c.advance(rows: _chords.shift ? -1 : 1, cols: 0)
                reveal(c.active)
                return true
            case .tab:
                commitEdit()
                c.advance(rows: 0, cols: _chords.shift ? -1 : 1)
                reveal(c.active)
                return true
            case .escape:
                cancelEdit(); return true
            case .backspace:
                if e.deleteSelection() {} else if e.caret > 0 { e.text.remove(at: e.caret - 1); e.caret -= 1 }
                edit = e; _w.onEditText(String(e.text)); _repaint.notifyListeners(); return true
            case .delete:
                if e.deleteSelection() {} else if e.caret < e.text.count { e.text.remove(at: e.caret) }
                edit = e; _w.onEditText(String(e.text)); _repaint.notifyListeners(); return true
            case .left, .right, .up, .down:
                if e.enterMode && (pointing || _pointRef != nil) {
                    _pointWithArrow(named)
                    return true
                }
                if e.enterMode {
                    commitEdit()
                    _move(named)
                    return true
                }
                if let r = e.selection, named == .left || named == .right {
                    e.caret = named == .left ? r.lowerBound : r.upperBound
                } else {
                    if named == .left { e.caret = max(0, e.caret - 1) }
                    if named == .right { e.caret = min(e.text.count, e.caret + 1) }
                }
                e.anchor = nil
                edit = e; _repaint.notifyListeners(); return true
            case .home: e.caret = 0; e.anchor = nil; edit = e; _repaint.notifyListeners(); return true
            case .end: e.caret = e.text.count; e.anchor = nil; edit = e; _repaint.notifyListeners(); return true
            case .function(2): e.enterMode.toggle(); edit = e; return true
            default:
                if let t = _chords.typedText(k) {
                    // With the text-input plugin connected the characters
                    // arrive from it (composed, accented, or plain);
                    // declining the key is what lets the plugin have it.
                    if _ime?.isAttached == true { return false }
                    _pointRef = nil; _insert(t); return true
                }
                return false
            }
        }

        // A picture or chart selected: Delete removes it, Escape goes back to
        // the cells, and typing does nothing (as Excel).
        if let d = c.selectedDrawing {
            switch named {
            case .delete, .backspace: _ = d; c.deleteSelectedDrawings(); return true
            case .escape: c.select(c.active); return true
            case .left, .right, .up, .down: c.select(c.active)
            // Enter or F2 types in a shape; so does typing, from the end of its text.
            case .enter, .function(2): if beginShapeEdit(d) { return true }
            default:
                if let t = _chords.typedText(k) {
                    if !_chords.primary, !_chords.control { beginShapeEdit(d, typing: t) }
                    return true
                }
            }
        }
        switch named {
        case .left, .right, .up, .down: _move(named); return true
        case .enter:
            c.advance(rows: _chords.shift ? -1 : 1, cols: 0)
            var guardSteps = 10_000
            while rows.size(c.active.row) == 0, c.active.row > 0, guardSteps > 0 {
                c.advance(rows: _chords.shift ? -1 : 1, cols: 0); guardSteps -= 1
            }
            reveal(c.active); return true
        case .tab: c.advance(rows: 0, cols: _chords.shift ? -1 : 1); reveal(c.active); return true
        case .home:
            c.select(CellAddress(row: _chords.primary || _chords.control ? 0 : c.active.row, col: 0), extend: _chords.shift)
            reveal(c.active); return true
        case .end where _chords.primary || _chords.control:
            // ⌃End: the last cell in use — the bottom row and right column
            // that hold anything, as Excel's.
            let last = c.sheet.usedExtent
            c.select(last, extend: _chords.shift)
            reveal(last); return true
        case .pageDown where _chords.control || _chords.primary, .pageUp where _chords.control || _chords.primary:
            // ⌃PgDn / ⌃PgUp: the next or previous sheet shown, as Excel's.
            let sheets = c.book.sheets
            let step = named == .pageDown ? 1 : -1
            var j = c.activeSheet + step
            while sheets.indices.contains(j), sheets[j].hidden { j += step }
            if sheets.indices.contains(j) { c.activeSheet = j }
            return true
        case .pageDown, .pageUp:
            let rowsPerPage = max(1, Int((size.height - headerHeight) / max(1, rows.def)) - 1)
            let d = named == .pageDown ? rowsPerPage : -rowsPerPage
            c.select(CellAddress(row: c.active.row + d, col: c.active.col), extend: _chords.shift)
            scrollY = max(0, scrollY + Double(d) * rows.def)
            reveal(c.active); return true
        case .function(3) where _chords.control || _chords.primary: c.onCommand?(.nameManager); return true
        case .function(3) where _chords.shift: c.onCommand?(.insertFunction); return true
        case .function(2): beginEdit(); return true
        case .delete: marquee = nil; c.clearContents(); return true
        case .backspace: beginEdit(replace: ""); return true
        case .escape:
            // Escape lets go of the copied cells first, as Excel's does.
            if c.painterSource != nil { c.cancelFormatPainter(); return true }
            if c.borderDrawMode != nil { c.borderDrawMode = nil; return true }
            if c.pendingShape != nil {
                c.pendingShape = nil; if case .newShape? = _drag { _drag = nil }
                c.onCommand?(.status("")); _repaint.notifyListeners(); return true
            }
            if marquee != nil { marquee = nil; _repaint.notifyListeners(); return true }
            return _w.onShortcut("\u{1B}", _chords)  // the shell closes its find bar
        default:
            if let t = _chords.typedText(k) {
                if _ime?.isAttached == true { return false }
                beginEdit(replace: t); return true
            }
            return false
        }
    }

    /// An arrow in Point mode: a reference to the cell next to the one
    /// pointed at (or to the edited cell), replacing the last one inserted.
    private var _pointRef: (start: Int, cell: CellAddress)? = nil

    private func _pointWithArrow(_ named: NamedKey) {
        guard var e = edit else { return }
        let (dr, dc): (Int, Int) = named == .up ? (-1, 0) : named == .down ? (1, 0) : named == .left ? (0, -1) : (0, 1)
        let from = _pointRef?.cell ?? e.cell
        let to = CellAddress(row: max(0, from.row + dr), col: max(0, from.col + dc))
        let start = _pointRef?.start ?? e.caret
        e.text.replaceSubrange(start ..< e.caret, with: Array(to.a1))
        e.caret = start + to.a1.count
        edit = e
        _pointRef = (start, to)
        _w.onEditText(String(e.text))
        reveal(to)
    }

    private func _move(_ named: NamedKey) {
        let c = controller
        let (dr, dc): (Int, Int) = named == .up ? (-1, 0) : named == .down ? (1, 0) : named == .left ? (0, -1) : (0, 1)
        let from = _chords.shift ? c._extentEnd : c.active
        var to = CellAddress(row: from.row + dr, col: from.col + dc)
        if _chords.primary || _chords.control { to = c.edge(from: from, rows: dr, cols: dc) }
        // Hidden rows and columns are stepped over.
        let ra = rows, ca = cols
        while dr != 0, to.row > 0, to.row < CellAddress.maxRows - 1, ra.size(to.row) == 0 { to.row += dr }
        while dc != 0, to.col > 0, to.col < CellAddress.maxCols - 1, ca.size(to.col) == 0 { to.col += dc }
        c.select(to, extend: _chords.shift)
        reveal(to)
    }

    // MARK: Clipboard

    /// The selection as tab-separated values, as every spreadsheet reads it.
    func copySelection(cut: Bool = false) {
        let c = controller
        // Excel's words; it copies several ranges only when they line up, which is not done here yet.
        if c.isMultiRange { _w.onStatus("This action won't work on multiple selections."); return }
        let r = c.selection
        let used = c.sheet.usedExtent
        let bottom = min(r.bottom, max(r.top, used.row)), right = min(r.right, max(r.left, used.col))
        var lines: [String] = []
        for row in r.top ... bottom {
            var fields: [String] = []
            for col in r.left ... right {
                let a = CellAddress(row: row, col: col)
                let v = c.sheet.value(a)
                let shown = NumberFormat.display(v, c.style(at: a).numberFormat, width: 255).text
                fields.append(shown.containsSubstring("\t") || shown.containsSubstring("\n")
                              ? "\"" + shown.replacingAll("\"", with: "\"\"") + "\"" : shown)
            }
            lines.append(fields.joined(separator: "\t"))
        }
        let text = lines.joined(separator: "\n") + "\n"
        // Other apps get the table as HTML too: Writer, Mail and Word paste
        // it as a table with its formatting.
        let html = HtmlTable.render(c, r, rows: r.top ... bottom, cols: r.left ... right)
        Clipboard.setData(ClipboardData(text: text, html: html))
        // Inside the app a paste is exact; a cut moves on paste, as Excel's does.
        Self._clip = c.clip(cut: cut, text: text)
        marquee = (c.activeSheet, r)
        _w.onStatus((cut ? "Cut " : "Copied ") + (r.rows > 1 || r.cols > 1 ? r.a1 : r.topLeft.a1) + (cut ? " — paste to move it" : ""))
        _repaint.notifyListeners()
    }

    /// Whether the app's own copy is what the clipboard holds (Paste Special offers every choice then;
    /// text from another app can only be pasted as values).
    static func hasOwnClip(_ text: String?) -> Bool { _clip != nil && _clip?.text == text }

    /// `how` is Paste Special's choice; the default is the ordinary paste.
    func paste(_ how: PasteSpecial = PasteSpecial()) {
        Clipboard.getData(Clipboard.kAll) { [weak self] data in
            let html = data?.html
            // A picture alone (a screenshot, a photo copied in another app): placed at the active cell, as Excel does.
            if let png = data?.png, html == nil, (data?.text ?? "").isEmpty, let px = ImageAttachment.pngPixelSize(png) {
                DispatchQueue.main.async {
                    guard let self, self.mounted, self.edit == nil else { return }
                    self.controller.insertPicture(name: "Picture.png", data: png, width: Double(px.width) * 0.75, height: Double(px.height) * 0.75)
                }
                return
            }
            guard let text = data?.text ?? (html == nil ? nil : ""), !(text.isEmpty && html == nil) else { return }
            DispatchQueue.main.async {
                guard let self, self.mounted else { return }
                if self.edit != nil {
                    self._insert(text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? "")
                    return
                }
                let c = self.controller
                // Our own copy (the system clipboard still holds what we put
                // there): paste the cells themselves.
                if let clip = Self._clip, clip.text == text {
                    c.pasteSpecial(clip, how)
                    if clip.cut, how.isPlain { Self._clip = nil; self.marquee = nil }
                    self.reveal(c.active)
                    return
                }
                // Another app's table, with its formatting.
                // (Text from another app has no formulas, formats or widths: only as values.)
                if how.what != .all && how.what != .values { return }
                if how.isPlain, let html, let table = HtmlTable.parse(html) {
                    c.pasteTable(table)
                    return
                }
                let rows = Csv.parse(text, separator: "\t")
                let origin = c.selection.topLeft
                var items: [(CellAddress, String)] = []
                for (i, row) in rows.enumerated() {
                    for (j, field) in row.enumerated() {
                        items.append((CellAddress(row: origin.row + i, col: origin.col + j), field))
                    }
                }
                guard !items.isEmpty else { return }
                c.setInputs(items)
                let h = rows.count, w = rows.map(\.count).max() ?? 1
                c.select(range: CellRange(top: origin.row, left: origin.col, bottom: origin.row + h - 1, right: origin.col + w - 1),
                         active: origin)
            }
        }
    }

    // MARK: Pointer

    private func _local(_ e: PointerEvent) -> Offset {
        let p = _box?.globalToLocal(e.position) ?? e.position
        return rtl ? Offset(size.width - p.dx, p.dy) : p
    }
    /// A point of the grid's own (unmirrored) layout as a point of the screen.
    func _screen(_ p: Offset) -> Offset { rtl ? Offset(size.width - p.dx, p.dy) : p }

    /// The distance between the first two fingers down, or nil with fewer.
    private func _fingerDistance() -> Double? {
        let pts = _fingers.sorted { $0.key < $1.key }.map(\.value)
        guard pts.count >= 2 else { return nil }
        let dx = pts[0].dx - pts[1].dx, dy = pts[0].dy - pts[1].dy
        return (dx * dx + dy * dy).squareRoot()
    }

    /// A zoom change keeps the cell at the top left of the view where it was.
    override func didUpdateWidget(_ oldWidget: StatefulWidget) {
        super.didUpdateWidget(oldWidget)
        if let old = oldWidget as? SheetGrid, old.zoom > 0, old.zoom != _w.zoom {
            let f = _w.zoom / old.zoom
            scrollX *= f
            scrollY *= f
        }
    }

    // MARK: The Draw tab

    /// The stroke being drawn (local points, the pointer that makes it) and the eraser's pointer and last place.
    private var _inkLive: (pointer: Int, points: [Offset])? = nil
    private var _inkErasing: Int? = nil
    private var _inkEraseLast: Offset? = nil

    /// Whether this pointer draws while a Draw tool is in hand: a pen or the mouse's left button always, a finger when Draw
    /// with Touch is on (otherwise it scrolls the sheet as it always did).
    private func _inkPointer(_ e: PointerEvent) -> Bool {
        guard controller.inkTool != nil, !_inactivePane else { return false }
        switch e.kind {
        case .touch: return controller.inkWithTouch
        case .stylus, .invertedStylus: return true
        default: return e.buttons & 1 != 0
        }
    }

    private func _inkDown(_ e: PointerEvent) -> Bool {
        // A second finger gives the stroke up (a pinch is coming).
        if e.kind == .touch, _inkLive != nil || _inkErasing != nil, _inkLive?.pointer != e.pointer, _inkErasing != e.pointer {
            _inkLive = nil
            if _inkErasing != nil { _inkErasing = nil; controller.endJoinedStructural() }
            _repaint.notifyListeners()
            return true
        }
        guard _inkPointer(e), let tool = controller.inkTool else { return false }
        commitShapeEdit()
        focus.requestFocus()
        let p = _local(e)
        if tool == .eraser {
            controller.beginJoinedStructural()
            _inkEraseLast = nil
            _inkErasing = e.pointer
            _inkEraseAt(p, touch: e.kind == .touch)
        } else {
            // (Only on the cells: the headers' strip is not paper.)
            guard p.dx >= headerWidth, p.dy >= headerHeight else { return true }
            _inkLive = (e.pointer, [p])
            _repaint.notifyListeners()
        }
        return true
    }

    private func _inkMove(_ e: PointerEvent) -> Bool {
        if let live = _inkLive, live.pointer == e.pointer {
            let p = _local(e)
            if let last = live.points.last, (last - p).distance < 1 { return true }
            _inkLive?.points.append(p)
            _repaint.notifyListeners()
            return true
        }
        if _inkErasing == e.pointer {
            _inkEraseAt(_local(e), touch: e.kind == .touch)
            return true
        }
        return _inkLive != nil || _inkErasing != nil
    }

    private func _inkUp(_ e: PointerEvent) -> Bool {
        if _inkErasing == e.pointer {
            _inkErasing = nil
            controller.endJoinedStructural()
            return true
        }
        guard let live = _inkLive, live.pointer == e.pointer else { return _inkLive != nil || _inkErasing != nil }
        _inkLive = nil
        let pts = live.points.map { p -> Offset in let q = _sheetPoint(p); return Offset(q.x, q.y) }
        controller.addInk(points: pts)
        _repaint.notifyListeners()
        return true
    }

    /// The eraser at `local`: every stroke it touches goes, a whole drag as one undo step. A quick drag skips between two
    /// events: every few points of the way is tried, as if it were slow.
    private func _inkEraseAt(_ local: Offset, touch: Bool) {
        let from = _inkEraseLast ?? local
        _inkEraseLast = local
        let steps = max(1, Int(((local - from).distance / (3 * scale)).rounded(.up)))
        var any = false
        for k in 1 ... steps {
            let t = Double(k) / Double(steps)
            let q = _sheetPoint(Offset(from.dx + (local.dx - from.dx) * t, from.dy + (local.dy - from.dy) * t))
            if controller.eraseInk(x: q.x, y: q.y, radius: touch ? 10 : 6) { any = true }
        }
        if any { _repaint.notifyListeners() }
    }

    /// The stroke being drawn, as it will look.
    private func _paintInkLive(_ canvas: any Canvas) {
        guard let live = _inkLive, let first = live.points.first else { return }
        let brush = controller.inkBrush
        let paint = Paint()
        paint.style = .stroke
        paint.strokeWidth = max(1, brush.width * scale)
        paint.strokeCap = brush.highlighter ? .square : .round
        paint.strokeJoin = .round
        paint.isAntiAlias = true
        paint.color = brush.color
        let path = Path()
        path.moveTo(first.dx, first.dy)
        if live.points.count == 1 { path.lineTo(first.dx + 0.01, first.dy) }
        for q in live.points.dropFirst() { path.lineTo(q.dx, q.dy) }
        canvas.drawPath(path, paint)
    }

    private func _down(_ e: PointerEvent) {
        if _inkDown(e) { return }
        // (A press reaching the cells is outside the shape typed in: its text is done.)
        commitShapeEdit()
        focus.requestFocus()
        _pendingDrawingTap = nil
        _pendingDrawingPick = false
        _groupStart = []
        if e.kind == .touch { _touchSeen = true }
        let p = _local(e)
        let c = controller
        if e.kind == .touch {
            _fingers[e.pointer] = e.position
            _longGen += 1
            if _fingers.count >= 2 {
                // A second finger: whatever the first began is abandoned, and the pair pinches.
                _drag = nil
                _pinched = true
                _pinchLast = _fingerDistance()
                if _fingers.count == 2, let first = _firstDown, let d = _pinchLast {
                    _twoTap = (Date().timeIntervalSince1970, first.local, first.global, d)
                } else {
                    _twoTap = nil
                }
                return
            }
            _pinched = false
            _firstDown = (p, e.position)
            _twoTap = nil
        }
        if isSplit {
            // A split bar is taken to be moved; anywhere else, the pane under the pointer becomes the active one.
            let bar = splitBar(at: p)
            if bar != 0, e.buttons & kSecondaryMouseButton == 0 { commitEdit(); _drag = .splitBar(which: bar); return }
            let at = pane(at: p)
            if at != pane { commitEdit(); enterPane(at.x, at.y) }
        }
        if e.kind == .touch, e.buttons & kSecondaryMouseButton == 0, _touchEditDown(p) { return }
        if e.buttons & kSecondaryMouseButton != 0 {
            _secondaryDown(global: e.position, at: p)
            return
        }
        if c.pendingShape != nil, p.dx >= headerWidth, p.dy >= headerHeight {
            commitEdit()
            _drag = .newShape(start: p, now: p)
            return
        }
        // The outline gutters: level buttons and +/− boxes.
        if p.dx < outlineWidth || p.dy < outlineHeight {
            commitEdit()
            let o = _outline()
            for (axis, level, groups) in [(WorkbookController.Axis.rows, o.rowLevel, o.rowGroups), (.cols, o.colLevel, o.colGroups)] where level > 0 {
                if let k = (1 ... level + 1).first(where: { outlineLevelButton($0, axis).inflate(2).contains(p) }) {
                    c.showOutlineLevel(k, axis)
                    return
                }
                if let g = groups.first(where: { outlineBox($0, axis)?.inflate(3).contains(p) ?? false }) {
                    c.toggleGroup(g, axis)
                    return
                }
            }
            return
        }
        // Page Break Preview: a cut line is taken to be moved.
        if c.breakPreview, p.dx >= headerWidth, p.dy >= headerHeight {
            let lines = pageBreakLines()
            if let r = PageBreakLines.grab(lines.rows.map(\.at), at: p.dy, edge: { rowY($0) }) { _drag = .pageBreak(isRow: true, at: r, to: r); return }
            if let k = PageBreakLines.grab(lines.cols.map(\.at), at: p.dx, edge: { colX($0) }) { _drag = .pageBreak(isRow: false, at: k, to: k); return }
        }
        // Column header: select columns, or resize at a border.
        if p.dy < headerHeight && p.dx >= headerWidth {
            let col = self.col(atLocal: p.dx)
            let edgeLeft = colX(col), edgeRight = edgeLeft + cols.size(col)
            let nearRight = col == 0 || abs(p.dx - edgeRight) <= abs(p.dx - edgeLeft)
            let border = nearRight ? col : col - 1
            let reach = _borderReach(touch: e.kind == .touch, selected: _wholeSelected(.cols, border, c.selection), size: cols.size(border))
            if abs(p.dx - (nearRight ? edgeRight : edgeLeft)) <= reach {
                let target = border
                commitEdit()
                if _isBorderDoubleClick(.cols, target) { autofit(.cols, target); return }
                _drag = .resizeColumn(col: target, startX: p.dx, startWidth: cols.size(target))
                if e.kind == .touch { _armHeaderHold(e.position, p, selection: c.selection) }
                return
            }
            commitEdit()
            // Shift extends from the selection's anchor column, as Excel's does.
            let extend = c.extendsSelection(shift: _chords.shift)
            let anchorCol = extend ? c.anchor.col : col
            let colRange = CellRange(top: 0, left: min(anchorCol, col), bottom: CellAddress.maxRows - 1, right: max(anchorCol, col))
            let colActive = extend ? c.active : CellAddress(row: scrollY > 0 ? rows.index(at: scrollY) : 0, col: col)
            if _addsRange && !extend { c.addRange(colRange, active: colActive) } else { c.select(range: colRange, active: colActive) }
            _drag = .columns(anchor: anchorCol)
            if e.kind == .touch { _armHeaderHold(e.position, p, selection: c.selection) }
            return
        }
        if p.dx < headerWidth && p.dy >= headerHeight {
            let row = self.row(atLocal: p.dy)
            // The nearer border, as the column header does: a finger just under a
            // row's bottom border (in the next row) still takes that border.
            let edgeTop = rowY(row), edgeBottom = edgeTop + rows.size(row)
            let nearBottom = row == 0 || abs(p.dy - edgeBottom) <= abs(p.dy - edgeTop)
            let border = nearBottom ? row : row - 1
            let reach = _borderReach(touch: e.kind == .touch, selected: _wholeSelected(.rows, border, c.selection), size: rows.size(border), pointer: 3)
            if abs(p.dy - (nearBottom ? edgeBottom : edgeTop)) <= reach {
                commitEdit()
                if _isBorderDoubleClick(.rows, border) { autofit(.rows, border); return }
                _drag = .resizeRow(row: border, startY: p.dy, startHeight: rows.size(border))
                if e.kind == .touch { _armHeaderHold(e.position, p, selection: c.selection) }
                return
            }
            commitEdit()
            let extendRows = c.extendsSelection(shift: _chords.shift)
            let anchorRow = extendRows ? c.anchor.row : row
            let rowRange = CellRange(top: min(anchorRow, row), left: 0, bottom: max(anchorRow, row), right: CellAddress.maxCols - 1)
            let rowActive = extendRows ? c.active : CellAddress(row: row, col: scrollX > 0 ? cols.index(at: scrollX) : 0)
            if _addsRange && !extendRows { c.addRange(rowRange, active: rowActive) } else { c.select(range: rowRange, active: rowActive) }
            _drag = .rows(anchor: anchorRow)
            if e.kind == .touch { _armHeaderHold(e.position, p, selection: c.selection) }
            return
        }
        if p.dx < headerWidth && p.dy < headerHeight {
            commitEdit()
            c.select(range: CellRange(top: 0, left: 0, bottom: CellAddress.maxRows - 1, right: CellAddress.maxCols - 1), active: c.active)
            return
        }
        // The Paste Options button.
        if let b = pasteButton(), b.contains(p) {
            commitEdit()
            _w.onPasteOptions(_box?.localToGlobal(Offset(b.left, b.bottom)) ?? Offset(b.left, b.bottom))
            return
        }
        // A validation list's arrow.
        if let b = listButton(), b.contains(p), let choices = c.validationChoices(at: c.active) {
            let origin = _box?.localToGlobal(_screen(Offset(b.left - rect(c.active).width, b.bottom))) ?? Offset(b.left, b.bottom)
            _w.onListMenu(origin, c.active, choices)
            return
        }
        // Pictures and charts sit over the cells: they take the press first.
        if let hit = _drawingHit(p) {
            commitEdit()
            // A second press on a shape within 0.4 s types in it (detected by hand: onDoubleTap kills taps on DRM).
            let now = Date().timeIntervalSince1970
            if hit.handle == nil, !_chords.shift, let last = _lastShapeClick, last.index == hit.index, now - last.at < 0.4 {
                _lastShapeClick = nil
                if beginShapeEdit(hit.index) { _drag = nil; return }
            }
            _lastShapeClick = (hit.index, now)
            // A slicer's buttons filter; its caption and frame select and move it like any drawing.
            if hit.handle == nil, !_chords.shift, _pressSlicer(c.sheet.drawings[hit.index], at: p) { return }
            // Picking several: Shift-click, or Select Multiple's tap. A mouse toggles on the press; a finger on one that is not
            // selected still scrolls, and picks it on release if it never moved.
            let picking = (_chords.shift || c.selectMultiple) && c.selectedDrawing != nil && hit.handle == nil
            // (While picking, a finger on a picked one that is not the main one taps to drop it rather than moving the group.)
            let wasSelected = picking ? hit.index == c.selectedDrawing : c.selectedDrawingIndexes.contains(hit.index)
            if picking, e.kind != .touch, _chords.shift || hit.index != c.selectedDrawing {
                c.toggleDrawingPick(hit.index)
                return
            }
            // (A finger's second tap on a selected shape types in it, however slow: a finger has no double click to time.)
            _tapTypes = e.kind == .touch && hit.handle == nil && !picking && c.selectedDrawing == hit.index
                && c.selectedDrawingIndexes.count <= 1 ? hit.index : nil
            if !Self.drawingPressDrags(touch: e.kind == .touch, wasSelected: wasSelected) {
                _pendingDrawingPick = picking
                // A finger on a chart or picture that is not selected scrolls the sheet, as it does anywhere else; a tap
                // (a finger that never moved) selects the drawing instead, on release.
                _pendingDrawingTap = hit.index
                _drag = .touchScroll(start: p, last: p, moved: false, cell: cell(atLocal: p))
                if e.kind == .touch, hit.handle == nil { _armDrawingHold(e.position, p, index: hit.index) }
                return
            }
            c.selectDrawing(hit.index, keepingGroup: true)
            c._notify(selectionOnly: true)
            let ws = c.sheet
            // The others picked move with it (a handle resizes only the one it is on).
            _groupStart = hit.handle == nil
                ? c.selectedDrawingIndexes.filter { $0 != hit.index && ws.drawings.indices.contains($0) }
                    .map { (index: $0, anchor: ws.drawings[$0].anchor, frame: ws.frame(ws.drawings[$0].anchor)) }
                : []
            _drag = .drawing(index: hit.index, handle: hit.handle, frame: ws.frame(ws.drawings[hit.index].anchor),
                             anchor: ws.drawings[hit.index].anchor, start: p)
            if e.kind == .touch, hit.handle == nil { _armDrawingHold(e.position, p, index: hit.index) }
            return
        }
        let a = cell(atLocal: p)
        // A filter's dropdown on its header row.
        if let af = c.sheet.autoFilter, a.row == af.range.top, a.col >= af.range.left, a.col <= af.range.right,
           filterButton(a).inflate(1).contains(p) {
            commitEdit()
            let b = filterButton(a)
            let origin = _box?.localToGlobal(_screen(Offset(b.left, b.bottom))) ?? Offset(b.left, b.bottom)
            _w.onFilterMenu(origin, a.col, nil)
            return
        }
        if let (ti, _) = c.tableFilterButton(at: a), filterButton(a).inflate(1).contains(p) {
            commitEdit()
            let b = filterButton(a)
            let origin = _box?.localToGlobal(_screen(Offset(b.left, b.bottom))) ?? Offset(b.left, b.bottom)
            _w.onFilterMenu(origin, a.col, ti)
            return
        }
        // A finger on a corner grip stretches the selection; the bottom-right one fills only after Drag to Fill.
        let wasTouchFill = touchFill
        touchFill = false
        if e.kind == .touch, edit == nil, !c.isMultiRange, !wasTouchFill,
           let grip = SheetGridState.gripHit(rect(c.selection), p, reach: DisplaySettings.touchTarget / 2) {
            let s = c.selection
            _drag = .selectionGrip(anchor: grip == .topLeft ? CellAddress(row: s.bottom, col: s.right) : CellAddress(row: s.top, col: s.left))
            return
        }
        // The fill handle: the small square at the selection's corner (none on several ranges).
        if edit == nil, !c.isMultiRange, e.kind != .touch || wasTouchFill {
            let sel = rect(c.selection)
            // A finger takes a bigger target than a mouse.
            let reach = e.kind == .touch ? DisplaySettings.touchTarget / 2 : 5.0
            if abs(p.dx - sel.right) <= reach && abs(p.dy - sel.bottom) <= reach {
                let now = Date().timeIntervalSince1970
                if let last = _lastFillPress, now - last < 0.4 {
                    _lastFillPress = nil
                    if !c.autoFillDown() { _w.onStatus("Nothing beside the selection to fill down along") }
                    return
                }
                _lastFillPress = now
                _fillFrom = p
                _drag = .fill(target: c.selection)
                return
            }
        }
        if let ed = edit {
            if ed.cell == a { return }
            // Typing a formula and at a place a reference can go: the click
            // points at the cell (a drag at a range), as Excel's Point mode.
            if pointing || _pointRef != nil {
                var e = edit!
                let start = _pointRef?.start ?? e.caret
                e.text.replaceSubrange(start ..< e.caret, with: Array(a.a1))
                e.caret = start + a.a1.count
                edit = e
                _pointRef = (start, a)
                _w.onEditText(String(e.text))
                _drag = .point(textStart: start, anchor: a)
                _repaint.notifyListeners()
                return
            }
            commitEdit()
        }
        // ⌘-click on a link follows it; a plain click selects, as everywhere.
        if _chords.primary && edit == nil, let link = c.link(at: a) {
            switch link {
            case .url(let u):
                let lower = u.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
                    hostOpenURL?(u)
                    _w.onStatus("Opening \(u)")
                } else {
                    _w.onStatus("Links to \(u) are not opened from here")
                }
            case .place(let p):
                if !c.go(to: p) { _w.onStatus("Reference isn't valid: \(p)") } else { reveal(c.active) }
            }
            return
        }
        // A finger scrolls; it selects only when it lands and lifts in place.
        if e.kind == .touch {
            _drag = .touchScroll(start: p, last: p, moved: false, cell: a)
            let generation = _longGen, global = e.position
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, generation == self._longGen, case .touchScroll(_, _, let moved, _)? = self._drag, !moved else { return }
                // Held in place: the menu a right click opens; lifting afterwards selects nothing more.
                self._drag = nil
                self._secondaryDown(global: global, at: p)
            }
            return
        }
        _cellPress(a)
        _drag = .cells
    }

    /// How far from a header border a press still takes it to resize. A
    /// finger gets half a touch target on the border of a header that is
    /// already selected (as Excel on the iPad resizes only a selected column
    /// or row), never more than half the header, so the header's middle
    /// still selects; anywhere else a finger reaches no further than a pointer.
    enum Grip { case topLeft, bottomRight }
    /// Which corner grip of a selection's frame a finger at `p` is on: the nearer one within `reach` of the point.
    static func gripHit(_ r: Rect, _ p: Offset, reach: Double) -> Grip? {
        let tl = (p - Offset(r.left, r.top)).distance, br = (p - Offset(r.right, r.bottom)).distance
        if br <= reach && br <= tl { return .bottomRight }
        return tl <= reach ? .topLeft : nil
    }
    func _borderReach(touch: Bool, selected: Bool, size: Double, pointer: Double = 4) -> Double {
        guard touch, selected else { return pointer }
        return max(pointer, min(DisplaySettings.touchTarget / 2, size / 2))
    }
    /// Whether whole columns (or rows) are selected and include `index`.
    func _wholeSelected(_ axis: WorkbookController.Axis, _ index: Int, _ r: CellRange) -> Bool {
        axis == .cols ? r.top == 0 && r.bottom == CellAddress.maxRows - 1 && (r.left...r.right).contains(index)
                      : r.left == 0 && r.right == CellAddress.maxCols - 1 && (r.top...r.bottom).contains(index)
    }
    /// A finger held in place on a chart or picture opens its menu (Duplicate, Delete, Change Chart), as a right click on it does.
    /// One that has dragged (the drawing moved, or the sheet scrolled under it) or lifted (`_longGen` changed) is not holding.
    private func _armDrawingHold(_ global: Offset, _ p: Offset, index: Int) {
        let generation = _longGen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, generation == self._longGen else { return }
            let drawings = self.controller.sheet.drawings
            switch self._drag {
            case .touchScroll(_, _, let moved, _)?:
                guard !moved, self._pendingDrawingTap == index else { return }
            case .drawing(let i, let handle, _, let old, _)?:
                guard i == index, handle == nil, drawings.indices.contains(i), drawings[i].anchor == old else { return }
            default: return
            }
            self._drag = nil
            self._pendingDrawingTap = nil
            self._secondaryDown(global: global, at: p)
        }
    }

    /// A finger held in place on a row or column header opens the header's menu, as a right click on it does. A finger that
    /// has dragged (the selection moved on, or the border it took has moved) or lifted (`_longGen` changed) is not holding.
    /// On a selected header the border's reach can cover the whole header, so a finger held still on a border counts too
    /// (iPad, 2026-11-29: a long press on a selected row's header showed no menu).
    private func _armHeaderHold(_ global: Offset, _ p: Offset, selection: CellRange) {
        let generation = _longGen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, generation == self._longGen, self.controller.selection == selection else { return }
            switch self._drag {
            case .columns?, .rows?: break
            // A finger wobbles: a border moved less than a few points was held, and goes back where it was.
            case .resizeColumn(let col, _, let w)?:
                guard abs(self.cols.size(col) - w) <= 4 else { return }
                if self.cols.size(col) != w { self.controller.sheet.colWidths[col] = w / self.scale }
            case .resizeRow(let row, _, let h)?:
                guard abs(self.rows.size(row) - h) <= 4 else { return }
                if self.rows.size(row) != h { self.controller.sheet.rowHeights[row] = h / self.scale }
            default: return
            }
            self._drag = nil
            self._secondaryDown(global: global, at: p)
        }
    }

    /// A press on cell `a`: a second one within 0.4 s edits it, else it selects.
    private func _cellPress(_ a: CellAddress) {
        let c = controller
        // Double click, detected by hand (onDoubleTap kills taps on DRM).
        let now = Date().timeIntervalSince1970
        if let last = _lastClick, last.cell == a, now - last.at < 0.4 {
            _lastClick = nil
            c.select(a)
            beginEdit()
            return
        }
        _lastClick = (a, now)
        if _addsRange { c.addRange(CellRange(a)); return }
        c.select(a, extend: c.extendsSelection(shift: _chords.shift))
    }

    private func _isBorderDoubleClick(_ axis: WorkbookController.Axis, _ index: Int) -> Bool {
        let now = Date().timeIntervalSince1970
        if let last = _lastBorder, last.axis == axis, last.index == index, now - last.at < 0.4 {
            _lastBorder = nil
            return true
        }
        _lastBorder = (axis, index, now)
        return false
    }

    /// A right click: inside the selection it keeps it (Excel acts on the
    /// whole selection); outside, it selects what is under the pointer
    /// first. Headers select whole rows or columns.
    private func _secondaryDown(global: Offset, at p: Offset) {
        let c = controller
        commitEdit()
        _lastClick = nil
        let sel = c.selection
        let wholeCols = sel.top == 0 && sel.bottom == CellAddress.maxRows - 1
        let wholeRows = sel.left == 0 && sel.right == CellAddress.maxCols - 1
        if p.dx < outlineWidth || p.dy < outlineHeight { return }
        if p.dy < headerHeight && p.dx >= headerWidth {
            let col = self.col(atLocal: p.dx)
            if !(wholeCols && col >= sel.left && col <= sel.right) {
                c.select(range: CellRange(top: 0, left: col, bottom: CellAddress.maxRows - 1, right: col),
                         active: CellAddress(row: scrollY > 0 ? rows.index(at: scrollY) : 0, col: col))
            }
            _w.onContextMenu(global, .columns)
            return
        }
        if p.dx < headerWidth && p.dy >= headerHeight {
            let row = self.row(atLocal: p.dy)
            if !(wholeRows && row >= sel.top && row <= sel.bottom) {
                c.select(range: CellRange(top: row, left: 0, bottom: row, right: CellAddress.maxCols - 1),
                         active: CellAddress(row: row, col: scrollX > 0 ? cols.index(at: scrollX) : 0))
            }
            _w.onContextMenu(global, .rows)
            return
        }
        guard p.dx >= headerWidth && p.dy >= headerHeight else { return }
        if let hit = _drawingHit(p) {
            c.selectDrawing(hit.index, keepingGroup: true)
            c._notify(selectionOnly: true)
            _w.onContextMenu(global, .drawing(hit.index))
            return
        }
        let a = cell(atLocal: p)
        if !sel.contains(a) { c.select(a) }
        _w.onContextMenu(global, wholeCols && sel.contains(a) ? .columns : wholeRows && sel.contains(a) ? .rows : .cells)
    }

    // MARK: Autofit

    /// Double-click on a header border: the column as wide as its widest
    /// value, or the row as tall as its tallest — for every selected
    /// whole column (row) when the one clicked is among them, as Excel.
    func autofit(_ axis: WorkbookController.Axis, _ index: Int) {
        let c = controller
        let sel = c.selection
        var targets = [index]
        if axis == .cols, sel.top == 0, sel.bottom == CellAddress.maxRows - 1, index >= sel.left, index <= sel.right {
            targets = Array(sel.left ... sel.right)
        }
        if axis == .rows, sel.left == 0, sel.right == CellAddress.maxCols - 1, index >= sel.top, index <= sel.bottom {
            targets = Array(sel.top ... sel.bottom)
        }
        let want = Set(targets)
        let ws = c.sheet
        // Cells under a merge are not measured (Excel ignores them too).
        let merged = ws.merges.filter { $0.rows > 1 || $0.cols > 1 }
        var best: [Int: Double] = [:]
        for (a, cell) in ws.cells where want.contains(axis == .cols ? a.col : a.row) && !cell.value.isEmpty {
            if merged.contains(where: { $0.contains(a) }) { continue }
            let st = c.book.style(cell.style)
            let tstyle = _textStyle(st, color: nil, ink: Color(0xFF00_0000))
            let size = c.book.fontSize(st)
            if axis == .cols {
                if st.wrap && cell.value.isText { continue }
                // The full text: autofit is how long numbers stop being ####.
                let text = NumberFormat.display(cell.value, st.numberFormat, width: 255).text
                let w = (texts.painter(text, tstyle).width + 4 * zoom) / scale + 1.5
                best[a.col] = max(best[a.col] ?? 0, w)
            } else {
                // Calibri 11 is 15pt in Excel; other sizes scale with it.
                var lines = 1.0
                if st.wrap && cell.value.isText {
                    let text = NumberFormat.display(cell.value, st.numberFormat, width: 255).text
                    let width = cols.size(a.col) - 4 * zoom
                    let tp = texts.painter(text, tstyle, maxWidth: max(1, width))
                    let one = texts.painter("X", tstyle).height
                    lines = max(1, (tp.height / max(1, one)).rounded())
                }
                best[a.row] = max(best[a.row] ?? 0, lines * size * 15 / 11)
            }
        }
        c.structural {
            for t in targets {
                if axis == .cols {
                    // An empty column goes back to the sheet's default width.
                    if let w = best[t] { ws.colWidths[t] = (w * 4).rounded(.up) / 4 } else { ws.colWidths[t] = nil }
                    ws.widenedCols.remove(t)
                } else {
                    if let h = best[t] { ws.rowHeights[t] = (h * 4).rounded(.up) / 4 } else { ws.rowHeights[t] = nil }
                }
            }
        }
        _repaint.notifyListeners()
    }

    private func _move(_ e: PointerEvent) {
        if _inkMove(e) { return }
        if e.kind == .touch, _fingers[e.pointer] != nil {
            _fingers[e.pointer] = e.position
            if _pinched {
                if _fingers.count >= 2, let last = _pinchLast, last > 0, let now = _fingerDistance(), now > 0 {
                    let f = now / last
                    if abs(f - 1) > 0.002 { _w.onZoom(f); _pinchLast = now }
                    if let two = _twoTap, abs(now - two.distance) > 12 { _twoTap = nil }
                }
                return
            }
        }
        guard let d = _drag else { return }
        let p = _local(e)
        if case .splitBar(let which) = d {
            setSplit(x: which & 1 != 0 ? p.dx - Self.splitBar / 2 : splitX, y: which & 2 != 0 ? p.dy - Self.splitBar / 2 : splitY)
            return
        }
        let c = controller
        switch d {
        case .splitBar: return
        case .editTouch(let index, let moved, let before):
            guard var ed = edit else { return }
            let m = _editorMetrics(ed)
            let at = _editIndex(atX: p.dx, m)
            let far = moved || at != index
            if far {
                ed.anchor = index
                ed.caret = at
                edit = ed
                _dismissEditMenu()
                _w.onEditText(String(ed.text))
                _ime?.sync()
                _repaint.notifyListeners()
            }
            _drag = .editTouch(index: index, moved: far, caretBefore: before)
        case .editHandle:
            guard var ed = edit else { return }
            ed.caret = _editIndex(atX: p.dx, _editorMetrics(ed))
            edit = ed
            _dismissEditMenu()
            _ime?.sync()
            _repaint.notifyListeners()
        case .touchScroll(let start, let last, let moved, let cell):
            let far = moved || abs(p.dx - start.dx) > 8 || abs(p.dy - start.dy) > 8
            if far { _scroll(by: last.dx - p.dx, last.dy - p.dy) }
            _drag = .touchScroll(start: start, last: p, moved: far, cell: cell)
        case .cells:
            let a = cell(atLocal: p)
            if a != c._extentEnd { c.select(a, extend: true); _autoScroll(p) }
        case .selectionGrip(let anchor):
            let r = CellRange(anchor, cell(atLocal: p))
            if r != c.selection {
                c.select(range: r, active: r.contains(c.active) ? c.active : CellAddress(row: r.top, col: r.left))
                _autoScroll(p)
            }
        case .columns(let anchor):
            let col = self.col(atLocal: p.dx)
            c.select(range: CellRange(top: 0, left: min(anchor, col), bottom: CellAddress.maxRows - 1, right: max(anchor, col)),
                     active: c.active, keepingOthers: true)
        case .rows(let anchor):
            let row = self.row(atLocal: p.dy)
            c.select(range: CellRange(top: min(anchor, row), left: 0, bottom: max(anchor, row), right: CellAddress.maxCols - 1),
                     active: c.active, keepingOthers: true)
        case .newShape(let start, _):
            _drag = .newShape(start: start, now: p)
            _repaint.notifyListeners()
        case .drawing(let index, let handle, let f, _, let start):
            let dx = (p.dx - start.dx) / scale, dy = (p.dy - start.dy) / scale
            var x = f.x, y = f.y, r = f.x + f.width, b = f.y + f.height
            if let h = handle {
                if [0, 6, 7].contains(h) { x = min(r - 8, x + dx) }
                if [2, 3, 4].contains(h) { r = max(x + 8, r + dx) }
                if [0, 1, 2].contains(h) { y = min(b - 8, y + dy) }
                if [4, 5, 6].contains(h) { b = max(y + 8, b + dy) }
            } else {
                x += dx; y += dy; r += dx; b += dy
                if x < 0 { r -= x; x = 0 }
                if y < 0 { b -= y; y = 0 }
            }
            let ws = c.sheet
            if handle == nil {
                for g in _groupStart where ws.drawings.indices.contains(g.index) {
                    ws.drawings[g.index].anchor = ws.anchor(x: max(0, g.frame.x + dx), y: max(0, g.frame.y + dy), width: g.frame.width, height: g.frame.height)
                }
            }
            if ws.drawings.indices.contains(index) {
                // Live, without an undo step per pixel: committed on release.
                ws.drawings[index].anchor = ws.anchor(x: x, y: y, width: r - x, height: b - y)
                _repaint.notifyListeners()
            }
        case .resizeColumn(let col, let startX, let startWidth):
            let w = max(0, startWidth + p.dx - startX)
            // Live, without an undo step per pixel: the model is set on release.
            c.sheet.colWidths[col] = w / scale
            _repaint.notifyListeners()
        case .pageBreak(let isRow, let at, _):
            let to = isRow ? PageBreakLines.nearestEdge(index: row(atLocal: p.dy), pos: p.dy, start: rowY, size: { rows.size($0) })
                           : PageBreakLines.nearestEdge(index: col(atLocal: p.dx), pos: p.dx, start: colX, size: { cols.size($0) })
            _drag = .pageBreak(isRow: isRow, at: at, to: to)
            _repaint.notifyListeners()
        case .resizeRow(let row, let startY, let startHeight):
            let h = max(0, startHeight + p.dy - startY)
            c.sheet.rowHeights[row] = h / scale
            _repaint.notifyListeners()
        case .fill:
            if let from = _fillFrom {
                guard (p.dx - from.dx) * (p.dx - from.dx) + (p.dy - from.dy) * (p.dy - from.dy) >= 16 else { return }
                _fillFrom = nil
            }
            // Down/up or across, whichever the pointer has gone further in.
            let sel = c.selection
            let a = cell(atLocal: p)
            let dRow = a.row > sel.bottom ? a.row - sel.bottom : (a.row < sel.top ? a.row - sel.top : 0)
            let dCol = a.col > sel.right ? a.col - sel.right : (a.col < sel.left ? a.col - sel.left : 0)
            var t = sel
            if abs(dRow) >= abs(dCol) {
                if dRow > 0 { t.bottom = a.row } else if dRow < 0 { t.top = a.row }
            } else {
                if dCol > 0 { t.right = a.col } else if dCol < 0 { t.left = a.col }
            }
            _drag = .fill(target: t)
            fillTarget = t
            _autoScroll(p)
            _repaint.notifyListeners()
        case .point(let start, let anchor):
            guard var e = edit else { return }
            let a = cell(atLocal: p)
            let ref = a == anchor ? anchor.a1 : CellRange(anchor, a).a1
            e.text.replaceSubrange(start ..< e.caret, with: Array(ref))
            e.caret = start + ref.count
            edit = e
            _w.onEditText(String(e.text))
            _repaint.notifyListeners()
        }
    }

    /// Whether a click (or an arrow) should insert a reference: a formula
    /// is being typed and the caret follows an operator, "(" or ",".
    var pointing: Bool {
        guard let e = edit, e.text.first == "=", e.caret == e.text.count else { return false }
        guard let last = e.text.last else { return false }
        return "=(,+-*/^&<>:;".contains(last)
    }

    private func _up(_ e: PointerEvent) {
        if _inkUp(e) { return }
        if e.kind == .touch, _fingers[e.pointer] != nil {
            _fingers[e.pointer] = nil
            _longGen += 1
            if _pinched {
                _pinchLast = _fingers.count >= 2 ? _fingerDistance() : nil
                if _fingers.isEmpty {
                    _pinched = false
                    // Two fingers down and up in place: a tap with two fingers, the right-click menu.
                    if let two = _twoTap, Date().timeIntervalSince1970 - two.at < 0.6 {
                        _twoTap = nil
                        _secondaryDown(global: two.global, at: two.local)
                    }
                    _twoTap = nil
                }
                _drag = nil
                return
            }
        }
        _move(e)
        if case .touchScroll(_, _, let moved, let cell)? = _drag, !moved {
            if let i = _pendingDrawingTap, controller.sheet.drawings.indices.contains(i) {
                if _pendingDrawingPick { controller.toggleDrawingPick(i) } else {
                    controller.selectDrawing(i)
                    controller._notify(selectionOnly: true)
                }
            } else {
                _cellPress(cell)
            }
        }
        _pendingDrawingTap = nil
        _pendingDrawingPick = false
        if case .editTouch(_, let moved, let before)? = _drag, let ed = edit {
            // A tap on the caret where it already was brings the menu; one that
            // moved it, or a drag that selected, shows it over the selection.
            if moved || before == ed.caret { _showEditMenu() }
        }
        if case .editHandle? = _drag { _showEditMenu() }
        if case .newShape(let start, let now)? = _drag, let (preset, textBox) = controller.pendingShape {
            let a = _sheetPoint(start), b = _sheetPoint(now)
            var x = min(a.x, b.x), y = min(a.y, b.y), w = abs(b.x - a.x), h = abs(b.y - a.y)
            if w < 4 && h < 4 {
                // A tap: Excel's default size, at the tap.
                (x, y) = (a.x, a.y)
                (w, h) = textBox ? (144, 36) : (72, 72)
            }
            controller.insertShape(preset, textBox: textBox, x: x, y: y, width: w, height: h)
            controller.onCommand?(.status(""))      // ("Drag on the sheet to draw…" is done with)
            _drag = nil
            _repaint.notifyListeners()
            return
        }
        if case .drawing(let index, _, _, let old, _)? = _drag {
            let ws = controller.sheet
            if ws.drawings.indices.contains(index) {
                let f = ws.frame(ws.drawings[index].anchor)
                if _groupStart.isEmpty {
                    controller.setDrawingFrame(index, x: f.x, y: f.y, width: f.width, height: f.height, from: old)
                } else {
                    controller.setDrawingFrames(([(index: index, anchor: old)] + _groupStart.map { (index: $0.index, anchor: $0.anchor) }).map {
                        let g = ws.frame(ws.drawings[$0.index].anchor)
                        return (index: $0.index, x: g.x, y: g.y, width: g.width, height: g.height, from: $0.anchor)
                    })
                    controller.selectedDrawing = index
                }
            }
            _groupStart = []
            let tapped = _tapTypes == index && ws.drawings.indices.contains(index) && ws.drawings[index].anchor == old
            _tapTypes = nil
            if tapped, controller.shapeText(index) != nil {
                _drag = nil
                beginShapeEdit(index)
                return
            }
        }
        switch _drag {
        case .cells?, .columns?, .rows?:
            if controller.painterSource != nil { controller.applyFormatPainter() }
            else if let mode = controller.borderDrawMode {
                // A stroke is not half a double click: the next one draws again, it does not open the cell.
                controller.drawBorders(on: controller.selection, mode: mode); _lastClick = nil
            }
        default: break
        }
        if case .fill(let target)? = _drag {
            fillTarget = nil
            if target != controller.selection { controller.fillSeries(to: target) }
        }
        if case .resizeColumn(let col, _, let startWidth)? = _drag {
            controller.setColumnWidth(col, controller.sheet.colWidth(col), from: startWidth / scale)
        }
        if case .pageBreak(let isRow, let at, let to)? = _drag {
            controller.moveBreak(isRow: isRow, from: at, to: to)
            _repaint.notifyListeners()
        }
        if case .resizeRow(let row, _, let startHeight)? = _drag {
            controller.setRowHeight(row, controller.sheet.rowHeight(row), from: startHeight / scale)
        }
        _drag = nil
    }

    private func _autoScroll(_ p: Offset) {
        var dx = 0.0, dy = 0.0
        if p.dx > paneRight - 8 { dx = cols.def }
        if p.dx < headerWidth + paneOX + 8, scrollX > 0 { dx = -cols.def }
        if p.dy > paneBottom - 8 { dy = rows.def }
        if p.dy < headerHeight + paneOY + 8, scrollY > 0 { dy = -rows.def }
        if dx != 0 || dy != 0 { _scroll(by: dx, dy) }
    }

    private func _hover(_ e: PointerEvent) {
        let p = _local(e)
        var hit: CellAddress? = nil
        if p.dx >= headerWidth, p.dy >= headerHeight, !controller.sheet.notes.isEmpty {
            let a = cell(atLocal: p)
            if controller.sheet.notes.contains(where: { $0.at == a }) { hit = a }
        }
        if hit != _hoverNote { _hoverNote = hit; _repaint.notifyListeners() }
    }

    /// The notes on screen: every one shown for good (Show/Hide Note, or all of them with Show All Notes) whose cell is in
    /// view, then the hovered cell's on top.
    private func _paintNote(_ canvas: any Canvas, ink: Color) {
        guard !printing else { return }
        // (A finger cannot hover: once one has touched the grid, the active cell's note is the one shown, as a tap on
        // the cell selects it, and it goes when another cell is selected.)
        let touched = _touchSeen && controller.sheet.notes.contains(where: { $0.at == controller.active }) ? controller.active : nil
        let hover = _hoverNote ?? touched
        let all = controller.book.showComments == "commIndAndComment"
        for note in controller.sheet.notes {
            guard let a = note.at, a != hover, all || note.shown else { continue }
            let r = rect(a)
            guard r.right > headerWidth, r.bottom > headerHeight, r.left < size.width, r.top < size.height else { continue }
            _paintNoteBox(canvas, note, r)
        }
        guard let a = hover, let note = controller.sheet.notes.first(where: { $0.at == a }) else { return }
        _paintNoteBox(canvas, note, rect(a))
    }

    /// One note: a pale yellow box to the right of its cell `r`, author first.
    private func _paintNoteBox(_ canvas: any Canvas, _ note: SheetNote, _ r: Rect) {
        if let t = note.thread, t.top != nil { _paintCommentCard(canvas, t, r); return }
        let width = 200 * zoom, pad = 6 * zoom
        let body = GridTextStyle(family: OfficeFonts.drawn("Segoe UI"), size: 12 * zoom, color: Int64(0xFF00_0000))
        var head = body
        head.bold = true
        // A threaded comment's legacy copy starts with Excel's own banner; show the words.
        var text = note.text
        if let range = text.findRange(of: "Comment:\n") ?? text.findRange(of: "Comment:\r\n") {
            text = String(text[range.upperBound...])
        }
        // Excel writes the author into the note itself ("Ada:" then a line
        // break): that first line is the bold heading, not a second one.
        var heading = note.author.isEmpty ? nil : note.author + ":"
        if let h = heading, text.hasPrefix(h) {
            text = String(text.dropFirst(h.count))
        } else if !note.author.isEmpty {
            heading = nil
            if let nl = text.firstIndex(of: "\n"), text[..<nl].hasSuffix(":") {
                heading = String(text[..<nl]); text = String(text[text.index(after: nl)...])
            } else {
                heading = note.author + ":"
            }
        }
        // A threaded comment shows as its thread (the people's names), never as its legacy note ("tc={id}").
        if let t = note.thread { (heading, text) = controller.threadCard(t) }
        let author = heading.map { texts.painter($0, head, maxWidth: width - pad * 2) }
        let tp = texts.painter(text.trimmingWhitespace(), body, maxWidth: width - pad * 2)
        let height = pad * 2 + (author?.height ?? 0) + tp.height
        var box = Rect.fromLTWH(r.right + 8 * zoom, r.top, width, height)
        if box.right > size.width { box = Rect.fromLTWH(max(headerWidth, r.left - 8 * zoom - width), r.top, width, height) }
        if box.bottom > size.height { box = box.translate(0, size.height - box.bottom) }
        let p = Paint()
        p.style = .fill
        p.color = Color(0xFFFFFFE1)
        canvas.drawRect(box, p)
        p.style = .stroke
        p.strokeWidth = 1
        p.color = Color(0xFF7F7F7F)
        canvas.drawRect(box.deflate(0.5), p)
        canvas.drawLine(Offset(r.right - 1, r.top + 1), Offset(box.left, box.top + 6 * zoom), p)
        var y = box.top + pad
        if let author { _put(author, Offset(box.left + pad, y), canvas); y += author.height }
        _put(tp, Offset(box.left + pad, y), canvas)
    }

    /// A threaded comment: a white card to the right of its cell `r`, each comment under its person (a round badge with
    /// their initials, the name in bold, when it was written), the replies below the first. A resolved thread says so.
    private func _paintCommentCard(_ canvas: any Canvas, _ t: SheetThread, _ r: Rect) {
        let width = 248 * zoom, pad = 10 * zoom, badge = 24 * zoom, gap = 8 * zoom
        let ink = Int64(0xFF24_2424), grey = Int64(0xFF61_6161)
        let body = GridTextStyle(family: OfficeFonts.drawn("Segoe UI"), size: 12 * zoom, color: ink)
        var name = body
        name.bold = true
        let small = GridTextStyle(family: OfficeFonts.drawn("Segoe UI"), size: 10 * zoom, color: grey)
        var initialsStyle = small
        initialsStyle.bold = true
        initialsStyle.color = Int64(0xFFFF_FFFF)
        let textWidth = width - pad * 2, nameWidth = textWidth - badge - gap
        struct Entry { let who: String; let name: TextPainter; let when: TextPainter?; let text: TextPainter; let badge: TextPainter; let colour: Int64 }
        let entries: [Entry] = t.comments.map { c in
            let who = controller.personName(c.personId)
            let shown = who.isEmpty ? "Unknown" : who
            return Entry(who: shown,
                         name: texts.painter(shown, name, maxWidth: nameWidth),
                         when: Self.commentWhen(c.dT).map { texts.painter($0, small, maxWidth: nameWidth) },
                         text: texts.painter(c.text.trimmingWhitespace(), body, maxWidth: textWidth),
                         badge: texts.painter(SlideComments.initials(shown), initialsStyle, maxWidth: badge),
                         colour: Self.badgeColour(c.personId.isEmpty ? shown : c.personId))
        }
        let resolved = t.resolved ? texts.painter("Resolved", small, maxWidth: textWidth) : nil
        func headHeight(_ e: Entry) -> Double { max(badge, e.name.height + (e.when?.height ?? 0)) }
        var height = pad * 2 + (resolved.map { $0.height + gap } ?? 0)
        for (i, e) in entries.enumerated() { height += headHeight(e) + 4 * zoom + e.text.height + (i > 0 ? gap * 2 + 1 : 0) }
        var box = Rect.fromLTWH(r.right + 8 * zoom, r.top, width, height)
        if box.right > size.width { box = Rect.fromLTWH(max(headerWidth, r.left - 8 * zoom - width), r.top, width, height) }
        if box.bottom > size.height { box = box.translate(0, size.height - box.bottom) }
        let radius = Radius(circular: 4 * zoom)
        let p = Paint()
        p.style = .fill
        p.color = Color(Int64(0x1F00_0000))
        canvas.drawRRect(RRect(fromRectAndRadius: box.translate(0, 2 * zoom), radius), p)
        p.color = Color(Int64(0xFFFF_FFFF))
        canvas.drawRRect(RRect(fromRectAndRadius: box, radius), p)
        p.style = .stroke
        p.strokeWidth = 1
        p.color = Color(Int64(0xFFD1_D1D1))
        canvas.drawRRect(RRect(fromRectAndRadius: box.deflate(0.5), radius), p)
        var y = box.top + pad
        let x = box.left + pad
        if let resolved { _put(resolved, Offset(x, y), canvas); y += resolved.height + gap }
        for (i, e) in entries.enumerated() {
            if i > 0 {
                y += gap
                p.style = .stroke
                p.color = Color(Int64(0xFFE0_E0E0))
                canvas.drawLine(Offset(x, y + 0.5), Offset(box.right - pad, y + 0.5), p)
                y += 1 + gap
            }
            p.style = .fill
            p.color = Color(e.colour)
            canvas.drawCircle(Offset(x + badge / 2, y + badge / 2), badge / 2, p)
            _put(e.badge, Offset((x + (badge - e.badge.width) / 2).rounded(), (y + (badge - e.badge.height) / 2).rounded()), canvas)
            let hh = headHeight(e)
            var ny = y + (hh - e.name.height - (e.when?.height ?? 0)) / 2
            _put(e.name, Offset(x + badge + gap, ny), canvas)
            ny += e.name.height
            if let when = e.when { _put(when, Offset(x + badge + gap, ny), canvas) }
            y += hh + 4 * zoom
            _put(e.text, Offset(x, y), canvas)
            y += e.text.height
        }
    }

    /// When a comment was written, as the card shows it: `2020-04-06 13:40` from Excel's `2020-04-06T13:40:03.06`.
    static func commentWhen(_ dT: String) -> String? {
        let parts = dT.split(separator: "T", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 10 else { return nil }
        return String(parts[0]) + " " + String(parts[1].prefix(5))
    }

    /// A person's badge colour: one of a few, the same for the same person every time (not Swift's per-process hash).
    static func badgeColour(_ key: String) -> Int64 {
        let palette: [Int64] = [0xFF8A_3FC7, 0xFF0F_6CBD, 0xFF10_7C10, 0xFFC5_0F1F, 0xFFCA_5010, 0xFF00_7A7A, 0xFF5C_2E91, 0xFF98_6F0B]
        var h: UInt32 = 2166136261
        for b in key.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return palette[Int(h % UInt32(palette.count))]
    }

    /// Circle Invalid Data: a red ellipse round every cell that breaks its rule.
    private func _paintCircles(_ canvas: any Canvas) {
        let c = controller
        guard c.circlesOn, !printing else { return }
        let p = Paint()
        p.style = .stroke
        p.strokeWidth = 2
        p.color = Color(0xFFD13438)
        for a in c.invalidCells() {
            let r = rect(a)
            guard r.bottom > headerHeight, r.right > headerWidth, r.width > 0 else { continue }
            canvas.drawOval(r.inflate(2 * zoom), p)
        }
    }

    /// The active cell's validation input message: a pale yellow box
    /// under it, title in bold, as Excel shows it until the selection moves.
    private func _paintPrompt(_ canvas: any Canvas) {
        let c = controller
        guard !printing, edit == nil, c.selectedDrawing == nil, let prompt = c.validationPrompt(at: c.active) else { return }
        let r = rect(c.active)
        guard r.bottom > headerHeight, r.right > headerWidth else { return }
        let width = 200 * zoom, pad = 6 * zoom
        let body = GridTextStyle(family: OfficeFonts.drawn("Segoe UI"), size: 12 * zoom, color: Int64(0xFF00_0000))
        var head = body
        head.bold = true
        let title = prompt.title.isEmpty ? nil : texts.painter(prompt.title, head, maxWidth: width - pad * 2)
        let tp = prompt.text.isEmpty ? nil : texts.painter(prompt.text, body, maxWidth: width - pad * 2)
        let height = pad * 2 + (title?.height ?? 0) + (tp?.height ?? 0) + (title != nil && tp != nil ? 2 * zoom : 0)
        var box = Rect.fromLTWH(r.left + 12 * zoom, r.bottom + 4 * zoom, width, height)
        if box.right > size.width { box = box.translate(size.width - box.right, 0) }
        if box.bottom > size.height { box = Rect.fromLTWH(box.left, r.top - 4 * zoom - height, width, height) }
        let p = Paint()
        p.style = .fill
        p.color = Color(0xFFFFFFE1)
        canvas.drawRect(box, p)
        p.style = .stroke
        p.strokeWidth = 1
        p.color = Color(0xFF7F7F7F)
        canvas.drawRect(box.deflate(0.5), p)
        var y = box.top + pad
        if let title { _put(title, Offset(box.left + pad, y), canvas); y += title.height + 2 * zoom }
        if let tp { _put(tp, Offset(box.left + pad, y), canvas) }
    }

    private func _signal(_ e: PointerSignalEvent) {
        guard let s = e as? PointerScrollEvent else { return }
        // The wheel scrolls the pane under the pointer; the active pane stays the active one.
        if isSplit {
            let at = pane(at: _local(s)), was = pane
            if at != was {
                enterPane(at.x, at.y)
                defer { enterPane(was.x, was.y) }
                if _chords.shift && s.scrollDelta.dx == 0 { _scroll(by: s.scrollDelta.dy, 0) }
                else { _scroll(by: s.scrollDelta.dx, s.scrollDelta.dy) }
                return
            }
        }
        // Shift turns the wheel sideways, as everywhere on the desktop.
        if _chords.shift && s.scrollDelta.dx == 0 { _scroll(by: s.scrollDelta.dy, 0) }
        else { _scroll(by: s.scrollDelta.dx, s.scrollDelta.dy) }
    }

    private func _pan(_ e: PointerPanZoomUpdateEvent) {
        _scroll(by: -e.panDelta.dx, -e.panDelta.dy)
    }

    // MARK: Build

    override func build(_ context: any BuildContext) -> Widget {
        _painter.fluent = FluentTheme.of(context)
        return SizeReporter(onSize: { [weak self] s in
            guard let self, self.mounted, s != self.size else { return }
            // The grid got shorter while a cell is typed in (the iPad's on-screen keyboard rose): keep the cell in sight.
            // A cell chosen by finger counts: the keyboard rises with the tap, before anything is typed.
            let shrank = s.height < self.size.height - 0.5 && (self.isEditing || self._touchSeen || self._shapeEdit != nil)
            self.size = s
            if shrank {
                // (Typing in a shape: the shape kept in sight, not the cell under it.)
                if self._shapeEdit != nil { self.revealShapeEdit() } else { self.reveal(self.controller.active) }
            }
            self._repaint.notifyListeners()
        }, onBox: { [weak self] box in self?._box = box }, child: Stack(children: [Positioned(left: 0, top: 0, right: 0, bottom: 0, child: Listener(
            onPointerDown: { [weak self] e in self?._down(e) },
            onPointerMove: { [weak self] e in self?._move(e) },
            onPointerUp: { [weak self] e in self?._up(e) },
            onPointerHover: { [weak self] e in self?._hover(e) },
            onPointerPanZoomUpdate: { [weak self] e in self?._pan(e) },
            onPointerSignal: { [weak self] e in self?._signal(e) },
            behavior: .opaque,
            child: AnimatedBuilder(animation: _repaint, builder: { [unowned self] _, child in
                // The screen reader's view of the cells is rebuilt only when what it shows changed (not on every repaint).
                let key = "\(self.controller.revision)|\(self.controller.activeSheet)|\(self.scrollX)|\(self.scrollY)|\(self.size.width)x\(self.size.height)|\(self.controller.active.a1)|\(self.controller.selection.a1)|\(self.zoom)"
                if let c = self._a11y, c.key == key { return c.widget }
                let w = SheetsAccessibility.wrap(child!, controller: self.controller,
                    visible: { [unowned self] a in
                        let r = self.rect(self.controller.sheet.merges.first { $0.topLeft == a } ?? CellRange(a))
                        return r.width > 0 && r.height > 0 && r.right > self.headerWidth && r.bottom > self.headerHeight
                            && r.left < self.size.width && r.top < self.size.height
                    },
                    frame: { [unowned self] r in self.rect(r) })
                self._a11y = (key, w)
                return w
            }, child: ClipRect(child: CustomPaint(painter: _painter, child: SizedBox(expand: ())))))),
            // A shape typed in: the editor over its text box (X-OB-1).
            AnimatedBuilder(animation: _repaint, builder: { [unowned self] _, _ in self.shapeEditor() }, child: nil),
        ]))
    }

    private var _a11y: (key: String, widget: Widget)? = nil

    // MARK: Paint

    /// The first screen of the active sheet through the window's own
    /// painter, with no window (`--read-bench`): at the printing scale,
    /// since the zoom is the widget's.
    func paintFirstScreen(_ size: Size) {
        printing = true
        defer { printing = false }
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, size.width, size.height))
        paint(canvas, size, fluent: nil)
        _ = recorder.endRecording()
    }

    fileprivate func paint(_ canvas: any Canvas, _ size: Size, fluent: FluentThemeData?) {
        guard rtl else { _paintPanes(canvas, size, fluent: fluent); return }
        canvas.save()
        canvas.translate(size.width, 0)
        canvas.scale(-1, 1)
        _paintPanes(canvas, size, fluent: fluent)
        canvas.restore()
    }

    private func _paintBody(_ canvas: any Canvas, _ size: Size, fluent: FluentThemeData?) {
        let c = controller
        let ws = c.sheet
        let book = c.book
        let dark = fluent?.brightness == .dark
        let ink = dark ? Color(0xFFF0F0F0) : Color(0xFF1B1B1B)
        let paper = dark ? Color(0xFF1F1F1F) : Color(0xFFFFFFFF)
        let gridColor = dark ? Color(0xFF3A3A3A) : Color(0xFFE1E1E1)
        let headerFill = dark ? Color(0xFF2B2B2B) : Color(0xFFF5F5F5)
        let headerInk = dark ? Color(0xFFC8C8C8) : Color(0xFF616161)
        let accent = fluent?.accentColor.defaultBrushFor(fluent?.brightness ?? .light) ?? Color(0xFF217346)
        let ca = cols, ra = rows
        let hw = headerWidth, hh = headerHeight
        let fc = frozenCols, fr = frozenRows
        let fw = ca.start(fc), fh = ra.start(fr)
        let colors = _Colors(ink: ink, paper: paper, grid: gridColor, showGrid: ws.showGridlines)

        let p = Paint()
        p.style = .fill
        p.color = paper
        canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), p)

        // What is in view: the frozen rows/columns, then the scrolled ones.
        var frozenC: [Int] = [], scrolledC: [Int] = []
        for col in 0 ..< fc where colX(col) < size.width { frozenC.append(col) }
        var col = ca.index(at: fw + scrollX)
        while col < CellAddress.maxCols, colX(col) < size.width { if ca.size(col) > 0 { scrolledC.append(col) }; col += 1 }
        var frozenR: [Int] = [], scrolledR: [Int] = []
        for row in 0 ..< fr where rowY(row) < size.height { frozenR.append(row) }
        var row = ra.index(at: fh + scrollY)
        while row < CellAddress.maxRows, rowY(row) < size.height { if ra.size(row) > 0 { scrolledR.append(row) }; row += 1 }
        _lastVisibleRow = scrolledR.last ?? frozenR.last ?? 0
        let allC = frozenC + scrolledC, allR = frozenR + scrolledR

        // Merged areas in view: the top-left cell draws over the whole.
        var covered: Set<CellAddress> = []
        var merges: [CellRange] = []
        if let r0 = allR.first, let r1 = allR.max(), let c0 = allC.first, let c1 = allC.max() {
            let view = CellRange(top: r0, left: c0, bottom: r1, right: c1)
            for m in ws.merges where m.intersects(view) && m.area <= 100_000 {
                merges.append(m)
                for rr in m.top ... m.bottom { for cc in m.left ... m.right where !(rr == m.top && cc == m.left) {
                    covered.insert(CellAddress(row: rr, col: cc))
                } }
            }
        }

        let regions: [([Int], [Int], Rect)] = [
            (scrolledR, scrolledC, Rect.fromLTRB(hw + fw, hh + fh, size.width, size.height)),
            (frozenR, scrolledC, Rect.fromLTRB(hw + fw, hh, size.width, hh + fh)),
            (scrolledR, frozenC, Rect.fromLTRB(hw, hh + fh, hw + fw, size.height)),
            (frozenR, frozenC, Rect.fromLTRB(hw, hh, hw + fw, hh + fh)),
        ]
        for (rs, cs, clip) in regions where !rs.isEmpty && !cs.isEmpty && clip.width > 0 && clip.height > 0 {
            canvas.save()
            canvas.clipRect(clip)
            _paintRegion(canvas, rows: rs, cols: cs, clip: clip, ws: ws, book: book, merges: merges, covered: covered, colors: colors)
            canvas.restore()
        }
        canvas.save()
        canvas.clipRect(Rect.fromLTRB(hw, hh, size.width, size.height))
        // Selection.
        let sel = c.selection
        let editing = edit?.cell
        if c.isMultiRange {
            // Several ranges (Ctrl+click): each tinted, no frame or fill handle round any; the
            // active cell keeps its own background and a thin frame, as Excel draws them.
            p.color = accent.withAlpha(36)
            for r in c.selectedRanges { canvas.drawRect(rect(r), p) }
            let act = merges.first { $0.contains(c.active) }.map { rect($0) } ?? rect(c.active)
            p.color = book.style(ws.cells[c.active]?.style ?? 0).fill.map { Color(Int64(0xFF00_0000) | Int64($0)) } ?? paper
            canvas.drawRect(act.deflate(1), p)
            if let cell = ws.cells[c.active], !cell.value.isEmpty, c.active != editing {
                _paintCell(canvas, c.active, cell, in: act, spill: false, ws: ws, book: book, ink: ink)
            }
            let frame = Paint()
            frame.style = .stroke
            frame.strokeWidth = 1
            frame.color = accent
            canvas.drawRect(Rect.fromLTRB(act.left.rounded() + 0.5, act.top.rounded() + 0.5, act.right.rounded() - 0.5, act.bottom.rounded() - 0.5), frame)
        } else {
            let r = rect(sel)
            // A merged area is one cell: no tint for it alone.
            if !sel.isSingle && !ws.merges.contains(sel) {
                p.color = accent.withAlpha(36)
                canvas.drawRect(r, p)
                // The active cell keeps its own background inside the tint.
                let act = merges.first { $0.contains(c.active) }.map { rect($0) } ?? rect(c.active)
                p.color = book.style(ws.cells[c.active]?.style ?? 0).fill.map { Color(Int64(0xFF00_0000) | Int64($0)) } ?? paper
                canvas.drawRect(act.deflate(1), p)
                if let cell = ws.cells[c.active], !cell.value.isEmpty, c.active != editing {
                    _paintCell(canvas, c.active, cell, in: act, spill: false, ws: ws, book: book, ink: ink)
                }
            }
            let frame = Paint()
            frame.style = .stroke
            frame.strokeWidth = 2
            frame.color = accent
            canvas.drawRect(Rect.fromLTRB(r.left.rounded(), r.top.rounded(), r.right.rounded() - 1, r.bottom.rounded() - 1), frame)
            // A finger's grips: round ones at two corners that stretch the selection, or after Drag to Fill a square
            // fill handle at the bottom right.
            if _touchSeen && touchFill {
                let k = Offset(r.right.rounded() - 1, r.bottom.rounded() - 1)
                p.color = paper
                canvas.drawRect(Rect.fromCenter(center: k, width: 16, height: 16), p)
                p.color = accent
                canvas.drawRect(Rect.fromCenter(center: k, width: 12, height: 12), p)
            } else if _touchSeen {
                for k in [Offset(r.left.rounded(), r.top.rounded()), Offset(r.right.rounded() - 1, r.bottom.rounded() - 1)] {
                    p.color = accent
                    canvas.drawCircle(k, 8, p)
                    p.color = paper
                    canvas.drawCircle(k, 5.5, p)
                }
            } else {
                p.color = accent
                canvas.drawRect(Rect.fromLTWH(r.right.rounded() - 4, r.bottom.rounded() - 4, 6, 6), p)
                p.color = paper
                canvas.drawRect(Rect.fromLTWH(r.right.rounded() - 5, r.bottom.rounded() - 5, 1, 7), p)
                canvas.drawRect(Rect.fromLTWH(r.right.rounded() - 5, r.bottom.rounded() - 5, 7, 1), p)
            }
        }
        // The fill handle's target.
        if let t = fillTarget {
            let outline = Paint()
            outline.style = .stroke
            outline.strokeWidth = 1
            outline.color = dark ? Color(0xFFBDBDBD) : Color(0xFF616161)
            let r = rect(t)
            canvas.drawRect(Rect.fromLTRB(r.left.rounded() + 0.5, r.top.rounded() + 0.5, r.right.rounded() - 0.5, r.bottom.rounded() - 0.5), outline)
        }
        // The print area's frame: Excel's thin grey dashes round each area in Normal view.
        if !printing, !controller.breakPreview {
            let pen = dark ? Color(0xFFA0A0A0) : Color(0xFF7F7F7F)
            for a in SheetPrintLayout.printNames(controller.book, sheet: controller.activeSheet).areas {
                let r = rect(a)
                _dashedFrame(canvas, Rect.fromLTRB(r.left.rounded(), r.top.rounded(), r.right.rounded() - 1, r.bottom.rounded() - 1),
                             view: Rect.fromLTRB(hw, hh, size.width, size.height), ink: pen, under: nil, half: 0.5, dash: 3, period: 6)
            }
        }
        // The copied cells' dashed frame.
        if let m = marquee, m.sheet == controller.activeSheet {
            let r = rect(m.range)
            _dashedFrame(canvas, Rect.fromLTRB(r.left.rounded(), r.top.rounded(), r.right.rounded() - 1, r.bottom.rounded() - 1),
                         view: Rect.fromLTRB(hw, hh, size.width, size.height), ink: accent, under: paper)
        }
        // Pictures and charts float over the cells and their selection, pane by pane.
        if !ws.drawings.isEmpty || !ws.objects.isEmpty {
            let charts = ws.drawings.map { d -> Chart? in
                if case .chart(let sc) = d.kind { return controller.liveChart(sc) }
                return nil
            }
            for (rs, cs, clip) in regions where !rs.isEmpty && !cs.isEmpty && clip.width > 0 && clip.height > 0 {
                canvas.save()
                canvas.clipRect(clip)
                for (i, d) in ws.drawings.enumerated() {
                    let r = drawingRect(d.anchor)
                    guard r.overlaps(clip), !d.hidden, !(printing && d.screenOnly) else { continue }
                    _paintDrawing(canvas, d, chart: charts[i], in: r, theme: book.chartTheme, ws: ws)
                }
                _paintObjects(canvas, ws, clip: clip)
                canvas.restore()
            }
        }

        // The active cell in a spill: the whole spilled range outlined, as Excel does.
        if !ws.spilled.isEmpty || ws.cells[c.active]?.spillRange != nil {
            let act = c.active
            let spill = ws.cells[act]?.spillRange
                ?? ws.cells.values.lazy.compactMap(\.spillRange).first { $0.contains(act) }
            if let spill {
                let r = rect(spill)
                let edge = Paint()
                edge.style = .stroke
                edge.strokeWidth = 1
                edge.color = Color(0xFF2F6FDF)
                canvas.drawRect(Rect.fromLTRB(r.left.rounded() + 0.5, r.top.rounded() + 0.5, r.right.rounded() - 0.5, r.bottom.rounded() - 0.5), edge)
            }
        }
        _paintDrawingSelection(canvas, accent: accent)
        _paintInkLive(canvas)
        if let b = listButton() {
            p.color = dark ? Color(0xFF3A3A3A) : Color(0xFFF3F3F3)
            canvas.drawRect(b, p)
            let edge = Paint()
            edge.style = .stroke
            edge.strokeWidth = 1
            edge.color = dark ? Color(0xFF6A6A6A) : Color(0xFFABABAB)
            canvas.drawRect(b.deflate(0.5), edge)
            let tri = Path()
            let cx = b.center.dx, cy = b.center.dy, u = b.width / 16
            tri.moveTo(cx - 4 * u, cy - 2 * u); tri.lineTo(cx + 4 * u, cy - 2 * u); tri.lineTo(cx, cy + 2.5 * u); tri.close()
            p.color = ink
            canvas.drawPath(tri, p)
        }
        if let b = pasteButton() { _paintPasteButton(canvas, b, ink: ink, dark: dark) }
        _paintNote(canvas, ink: ink)
        _paintPrompt(canvas)
        _paintCircles(canvas)
        // The freeze lines.
        let freeze = Paint()
        freeze.style = .stroke
        freeze.strokeWidth = 1
        freeze.color = dark ? Color(0xFF8A8A8A) : Color(0xFF9E9E9E)
        if fc > 0 { canvas.drawLine(Offset((hw + fw).rounded() - 0.5, hh), Offset((hw + fw).rounded() - 0.5, size.height), freeze) }
        if fr > 0 { canvas.drawLine(Offset(hw, (hh + fh).rounded() - 0.5), Offset(size.width, (hh + fh).rounded() - 0.5), freeze) }
        if c.breakPreview { paintPageBreaks(canvas, size, dragging: { if case .pageBreak(let r, let a, let t)? = _drag { return (r, a, t) } else { return nil } }()) }
        // The editor (in the active pane only, when the window is split).
        if let e = edit, !_inactivePane {
            _paintEditor(canvas, e, ink: ink, paper: paper, accent: accent, size: size)
            if editLoupeShown { _paintEditLoupe(canvas, e, ink: ink, paper: paper, accent: accent, size: size) }
        }
        if let list = _pick, !_inactivePane { _paintPickList(canvas, list, ink: ink, paper: paper, accent: accent, size: size) }
        canvas.restore()

        // Headers.
        let line = Paint()
        line.style = .stroke
        line.strokeWidth = 1
        line.color = gridColor
        p.color = headerFill
        canvas.drawRect(Rect.fromLTWH(0, 0, size.width, hh), p)
        canvas.drawRect(Rect.fromLTWH(0, 0, hw, size.height), p)
        let headStyle = GridTextStyle(family: SelawikFontName.regular, size: 11 * zoom, color: Int64(headerInk.value))
        let headStrong = GridTextStyle(family: SelawikFontName.regular, size: 11 * zoom, bold: true, color: Int64(accent.value))
        let headFiltered = GridTextStyle(family: SelawikFontName.regular, size: 11 * zoom, color: Int64(0xFF2F6FDF))
        let headings = ws.showHeadings
        let filterActive = ws.autoFilter?.isActive ?? false
        let wholeCols = sel.top == 0 && sel.bottom == CellAddress.maxRows - 1
        let wholeRows = sel.left == 0 && sel.right == CellAddress.maxCols - 1
        canvas.save()
        canvas.clipRect(Rect.fromLTRB(hw, 0, size.width, hh))
        for col in (headings ? allC : []) {
            let x0 = colX(col), x1 = x0 + ca.size(col)
            if fc > 0 && col >= fc && x0 < hw + fw { continue }
            let on = col >= sel.left && col <= sel.right
            if on {
                p.color = wholeCols ? accent.withAlpha(60) : (dark ? Color(0xFF3A3A3A) : Color(0xFFE0E0E0))
                canvas.drawRect(Rect.fromLTRB(x0, outlineHeight, x1, hh), p)
                p.color = accent
                canvas.drawRect(Rect.fromLTRB(x0, hh - 2, x1, hh), p)
            }
            let tp = texts.painter(CellAddress.columnName(col), on ? headStrong : headStyle)
            if x1 - x0 > tp.width + 2 {
                _put(tp, Offset(((x0 + x1) / 2 - tp.width / 2).rounded(), (outlineHeight + (hh - outlineHeight - tp.height) / 2).rounded()), canvas)
            }
            canvas.drawLine(Offset(x1.rounded() - 0.5, outlineHeight), Offset(x1.rounded() - 0.5, hh), line)
        }
        _paintOutline(canvas, size, .cols, ink: headerInk, line: dark ? Color(0xFF6A6A6A) : Color(0xFF9E9E9E), paper: paper)
        canvas.restore()
        canvas.save()
        canvas.clipRect(Rect.fromLTRB(0, hh, hw, size.height))
        for row in (headings ? allR : []) {
            let y0 = rowY(row), y1 = y0 + ra.size(row)
            if fr > 0 && row >= fr && y0 < hh + fh { continue }
            let on = row >= sel.top && row <= sel.bottom
            if on {
                p.color = wholeRows ? accent.withAlpha(60) : (dark ? Color(0xFF3A3A3A) : Color(0xFFE0E0E0))
                canvas.drawRect(Rect.fromLTRB(outlineWidth, y0, hw, y1), p)
                p.color = accent
                canvas.drawRect(Rect.fromLTRB(hw - 2, y0, hw, y1), p)
            }
            // A filtered table's row numbers are blue, as Excel shows that rows are hidden.
            let filtered = filterActive && row > ws.autoFilter!.range.top && row <= ws.autoFilter!.range.bottom
            let tp = texts.painter(String(row + 1), on ? headStrong : filtered ? headFiltered : headStyle)
            if y1 - y0 > tp.height - 2 {
                _put(tp, Offset((hw - 6 - tp.width).rounded(), ((y0 + y1) / 2 - tp.height / 2).rounded()), canvas)
            }
            canvas.drawLine(Offset(outlineWidth, y1.rounded() - 0.5), Offset(hw, y1.rounded() - 0.5), line)
        }
        _paintOutline(canvas, size, .rows, ink: headerInk, line: dark ? Color(0xFF6A6A6A) : Color(0xFF9E9E9E), paper: paper)
        canvas.restore()
        line.color = dark ? Color(0xFF4A4A4A) : Color(0xFFC8C8C8)
        canvas.drawLine(Offset(0, hh - 0.5), Offset(size.width, hh - 0.5), line)
        canvas.drawLine(Offset(hw - 0.5, 0), Offset(hw - 0.5, size.height), line)
        let o = _outline()
        if outlineWidth > 0 { canvas.drawLine(Offset(outlineWidth - 0.5, 0), Offset(outlineWidth - 0.5, size.height), line) }
        if outlineHeight > 0 { canvas.drawLine(Offset(0, outlineHeight - 0.5), Offset(size.width, outlineHeight - 0.5), line) }
        let box = Paint()
        box.style = .stroke
        box.strokeWidth = 1
        box.color = headerInk
        for (axis, level) in [(WorkbookController.Axis.rows, o.rowLevel), (.cols, o.colLevel)] where level > 0 {
            for k in 1 ... level + 1 {
                let b = outlineLevelButton(k, axis)
                canvas.drawRect(Rect.fromLTRB(b.left.rounded() + 0.5, b.top.rounded() + 0.5, b.right.rounded() - 0.5, b.bottom.rounded() - 0.5), box)
                let tp = texts.painter("\(k)", GridTextStyle(family: SelawikFontName.regular, size: 9 * zoom, color: Int64(headerInk.value)))
                _put(tp, Offset((b.center.dx - tp.width / 2).rounded(), (b.center.dy - tp.height / 2).rounded()), canvas)
            }
        }
        // The corner: a triangle that selects everything.
        guard headings else { return }
        p.color = dark ? Color(0xFF5A5A5A) : Color(0xFFBDBDBD)
        let path = Path()
        path.moveTo(hw - 4, hh - 14 * zoom)
        path.lineTo(hw - 4, hh - 4)
        path.lineTo(hw - 14 * zoom, hh - 4)
        path.close()
        canvas.drawPath(path, p)
    }

    /// A gutter's brackets: a line beside each open group, ending in a tick
    /// at its far end, and the +/− box at its summary row (column).
    private func _paintOutline(_ canvas: any Canvas, _ size: Size, _ axis: WorkbookController.Axis, ink: Color, line: Color, paper: Color) {
        let groups = axis == .rows ? _outline().rowGroups : _outline().colGroups
        guard !groups.isEmpty, (axis == .rows ? outlineWidth : outlineHeight) > 0 else { return }
        let ws = controller.sheet
        // The span of the axis the gutter covers.
        let lo = axis == .rows ? headerHeight : headerWidth
        let hi = axis == .rows ? size.height : size.width
        let stroke = Paint()
        stroke.style = .stroke
        stroke.strokeWidth = 1
        stroke.color = line
        let fill = Paint()
        fill.style = .fill
        fill.color = paper
        func seg(_ a0: Double, _ c0: Double, _ a1: Double, _ c1: Double) {
            canvas.drawLine(_at(axis, along: a0, across: c0), _at(axis, along: a1, across: c1), stroke)
        }
        for g in groups {
            guard let b = outlineBox(g, axis) else { continue }
            let (bLo, bHi) = axis == .rows ? (b.top, b.bottom) : (b.left, b.right)
            let lane = (axis == .rows ? b.center.dx : b.center.dy).rounded() + 0.5
            let collapsed = ws.isCollapsed(g, axis)
            if !collapsed {
                let first = _start(axis, g.span.lowerBound) + 2 * zoom
                let last = _start(axis, g.span.upperBound) + _size(axis, g.span.upperBound) - 2 * zoom
                if last > lo && first < hi {
                    let after = g.summary > g.span.upperBound
                    // The bracket runs from the far end of the span to the box.
                    let far = after ? first : last
                    seg(after ? bLo : bHi, lane, after ? max(far, lo) : min(far, hi), lane)
                    if far > lo && far < hi { seg(far.rounded() + 0.5, lane, far.rounded() + 0.5, lane + 4 * zoom) }
                }
            }
            guard bHi > lo, bLo < hi else { continue }
            let r = Rect.fromLTRB(b.left.rounded() + 0.5, b.top.rounded() + 0.5, b.right.rounded() - 0.5, b.bottom.rounded() - 0.5)
            canvas.drawRect(r, fill)
            canvas.drawRect(r, stroke)
            stroke.color = ink
            canvas.drawLine(Offset(r.left + 2 * zoom, r.center.dy), Offset(r.right - 2 * zoom, r.center.dy), stroke)
            if collapsed { canvas.drawLine(Offset(r.center.dx, r.top + 2 * zoom), Offset(r.center.dx, r.bottom - 2 * zoom), stroke) }
            stroke.color = line
        }
    }

    /// Fills, in reading order, each run of one colour along a row drawn as
    /// one rect: cell by cell, anti-aliasing leaves a pale seam at every
    /// edge between two (lo-pivottable_invalid_formats' table header),
    /// and Excel's page has a rect per run. A run continues down the rows
    /// it spans alike, as one rect too (54288's grey blocks, one rect each
    /// in Excel's print, showed a seam under every row of ours).
    private func _fillRuns(_ canvas: any Canvas, _ p: Paint, _ fills: [(Rect, UInt32)]) {
        var runs: [(Rect, UInt32)] = []
        var open: [String: Int] = [:]   // left, right and colour → the run whose foot is open
        var i = 0
        while i < fills.count {
            var r = fills[i].0
            let f = fills[i].1
            var j = i + 1
            while j < fills.count, fills[j].1 == f, fills[j].0.top == r.top, fills[j].0.bottom == r.bottom,
                  abs(fills[j].0.left - r.right) < 0.01 {
                r = Rect.fromLTRB(r.left, r.top, fills[j].0.right, r.bottom)
                j += 1
            }
            let key = "\((r.left * 100).rounded()) \((r.right * 100).rounded()) \(f)"
            if let k = open[key], abs(runs[k].0.bottom - r.top) < 0.01 {
                runs[k].0 = Rect.fromLTRB(r.left, runs[k].0.top, r.right, r.bottom)
            } else {
                open[key] = runs.count
                runs.append((r, f))
            }
            i = j
        }
        for (r, f) in runs {
            p.color = Color(Int64(0xFF00_0000) | Int64(f))
            canvas.drawRect(r, p)
        }
    }

    struct _Colors {
        let ink: Color, paper: Color, grid: Color
        let showGrid: Bool
    }

    /// One pane of the grid: the given rows and columns, already clipped.
    func _paintRegion(_ canvas: any Canvas, rows rs: [Int], cols cs: [Int], clip: Rect,
                              ws: Worksheet, book: Workbook, merges: [CellRange], covered: Set<CellAddress>, colors: _Colors) {
        let ca = cols, ra = rows
        let p = Paint()
        p.style = .fill
        let editing = printing ? nil : edit?.cell
        let mono = printing && printMono
        // Styled cells, looked up by position: what is on screen, not what is in the sheet.
        var styled: [(CellAddress, CellStyle)] = []
        for row in rs { for col in cs {
            let a = CellAddress(row: row, col: col)
            if let cell = ws.cells[a], cell.style != 0 { styled.append((a, book.style(cell.style))) }
        } }
        // A formatted column's or row's fill, under its cells' own.
        if !ws.colAttrRuns.isEmpty || !ws.rowAttrs.isEmpty {
            for col in cs {
                guard !mono, let st = ws.colStyle(col), let f = book.style(st).fill else { continue }
                p.color = Color(Int64(0xFF00_0000) | Int64(f))
                canvas.drawRect(Rect.fromLTRB(colX(col), clip.top, colX(col) + ca.size(col), clip.bottom), p)
            }
            for row in rs {
                guard !mono, let st = ws.rowStyle(row), let f = book.style(st).fill else { continue }
                p.color = Color(Int64(0xFF00_0000) | Int64(f))
                canvas.drawRect(Rect.fromLTRB(clip.left, rowY(row), clip.right, rowY(row) + ra.size(row)), p)
            }
        }
        // Tables' built-in styles, under everything the cells set themselves.
        var tableLooks: [CellAddress: TableCellLook] = [:]
        if !ws.tables.isEmpty || !ws.pivots.isEmpty, let r0 = rs.first, let r1 = rs.last, let c0 = cs.first, let c1 = cs.last {
            let view = CellRange(top: min(r0, r1), left: min(c0, c1), bottom: max(r0, r1), right: max(c0, c1))
            for pv in ws.pivots where pv.ref.intersects(view) {
                for row in rs where row >= pv.ref.top && row <= pv.ref.bottom {
                    for col in cs where col >= pv.ref.left && col <= pv.ref.right {
                        let a = CellAddress(row: row, col: col)
                        if let look = PivotStyles.look(pv, a, theme: book.themeColors) { tableLooks[a] = look }
                    }
                }
            }
            for t in ws.tables where t.ref.intersects(view) {
                for row in rs where row >= t.ref.top && row <= t.ref.bottom {
                    for col in cs where col >= t.ref.left && col <= t.ref.right {
                        let a = CellAddress(row: row, col: col)
                        if let look = TableStyles.look(t, a, theme: book.themeColors, book: book) { tableLooks[a] = look }
                    }
                }
            }
            if !mono {
                _fillRuns(canvas, p, rs.flatMap { row in cs.compactMap { col in
                    let a = CellAddress(row: row, col: col)
                    return tableLooks[a]?.fill.map { (rect(a), $0) }
                } })
            }
        }
        if !mono {
            _fillRuns(canvas, p, styled.compactMap { a, st in
                guard !covered.contains(a), let f = st.fill, printing || st.pattern == nil else { return nil }
                return (merges.first { $0.topLeft == a }.map { rect($0) } ?? rect(a), f)
            })
            // On screen a pattern shows its pixels; on paper (600 dots an inch) the colour they average to.
            if !printing {
                for (a, st) in styled {
                    guard !covered.contains(a), let pt = st.pattern else { continue }
                    CellPatterns.paint(canvas, pt, in: merges.first { $0.topLeft == a }.map { rect($0) } ?? rect(a))
                }
            }
        }
        // Conditional formats: fills over the cells' own, bars and fonts below.
        var looks: [CellAddress: CFLook] = [:]
        if let cf = controller.conditionalFormats() {
            for row in rs { for col in cs {
                let a = CellAddress(row: row, col: col)
                if !covered.contains(a), let look = cf.look(a) { looks[a] = look }
            } }
        }
        for (a, look) in looks.sorted(by: { $0.key < $1.key }) {
            guard !mono, let f = look.dxf.fill ?? look.fill else { continue }
            p.color = Color(Int64(0xFF00_0000) | Int64(f))
            canvas.drawRect(merges.first { $0.topLeft == a }.map { rect($0) } ?? rect(a), p)
        }
        // Gridlines, then merged areas painted over the lines inside them.
        if colors.showGrid {
            let line = Paint()
            line.style = .stroke
            // (On paper one printer dot, as Excel prints them: 0.12 pt.)
            line.strokeWidth = printing ? 72.0 / 600 : 1
            line.color = colors.grid
            // A text that runs over its neighbours runs over the lines between
            // them too: no gridline is drawn through it.
            var crossed: [Int: Set<Int>] = [:]   // column → the rows whose right edge a text crosses
            let shown = Set(rs)
            for (a, cell) in ws.cells where cell.value.isText && shown.contains(a.row) {
                guard let reach = textReach(a, cell, ws: ws, book: book) else { continue }
                for col in reach.lowerBound ..< reach.upperBound { crossed[col, default: []].insert(a.row) }
            }
            for col in cs {
                let x = printing ? colX(col) + ca.size(col) : (colX(col) + ca.size(col)).rounded() - 0.5
                guard let rows = crossed[col] else {
                    canvas.drawLine(Offset(x, clip.top), Offset(x, clip.bottom), line)
                    continue
                }
                for row in rs where !rows.contains(row) {
                    canvas.drawLine(Offset(x, rowY(row)), Offset(x, rowY(row) + ra.size(row)), line)
                }
            }
            for row in rs {
                let y = printing ? rowY(row) + ra.size(row) : (rowY(row) + ra.size(row)).rounded() - 0.5
                canvas.drawLine(Offset(clip.left, y), Offset(clip.right, y), line)
            }
        }
        for m in merges {
            let r = rect(m)
            let st = book.style(ws.cells[m.topLeft]?.style ?? 0)
            // (Paper over paper hides nothing where no gridline runs and no cell inside has a fill or a border of its own, nor its row or column: Excel's print draws no such rectangle.)
            if printing, !colors.showGrid, (mono || st.fill == nil), m.area <= 400,
               !(m.left ... m.right).contains(where: { c in ws.colStyle(c).map { book.style($0).fill != nil } ?? false }),
               !(m.top ... m.bottom).contains(where: { r in ws.rowStyle(r).map { book.style($0).fill != nil } ?? false }),
               !(m.top ... m.bottom).contains(where: { row in (m.left ... m.right).contains { col in
                   ws.cells[CellAddress(row: row, col: col)].map { let q = book.style($0.style); return q.fill != nil || q.borders != CellStyle.Borders() } ?? false } }) { continue }
            p.color = (mono ? nil : st.fill).map { Color(Int64(0xFF00_0000) | Int64($0)) } ?? colors.paper
            let inner = Rect.fromLTRB(r.left + 0.5, r.top + 0.5, r.right - 1, r.bottom - 1)
            if !printing, let pt = st.pattern { CellPatterns.paint(canvas, pt, in: inner) } else { canvas.drawRect(inner, p) }
        }
        // Tables' lines, over the gridlines.
        if !tableLooks.isEmpty {
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = printing ? 0.96 : 1
            for (a, look) in tableLooks.sorted(by: { $0.key < $1.key }) {
                let r = rect(a)
                // (On paper where the cell's edge is, as cell borders are:
                // a page has no pixels to round to.)
                let l = printing ? r.left : r.left.rounded() - 0.5, rr = printing ? r.right : r.right.rounded() - 0.5
                let t = printing ? r.top : r.top.rounded() - 0.5, b = printing ? r.bottom : r.bottom.rounded() - 0.5
                // Medium and thick as cell borders are (2 and 3 lines' worth); a double one two thin lines, the second inward.
                func draw(_ c: UInt32?, _ side: Character, _ a: Offset, _ z: Offset, inward: Offset) {
                    guard let c else { return }
                    line.color = Color(Int64(0xFF00_0000) | Int64(c))
                    let w = look.weights[side] ?? 1
                    line.strokeWidth = Double(w == 4 ? 1 : w) * (printing ? 0.96 : 1)
                    canvas.drawLine(a, z, line)
                    if w == 4 { canvas.drawLine(a + inward * 2, z + inward * 2, line) }
                }
                // A border the cell (or its neighbour across that edge) sets itself wins over the style's line, as
                // the cell's own format wins over the table's (ja-c016a9edc0: hair lines under a Medium 4 header, no light rule).
                func own(_ dr: Int, _ dc: Int) -> CellStyle.Borders {
                    let n = CellAddress(row: a.row + dr, col: a.col + dc)
                    return n.row >= 0 && n.col >= 0 ? ws.cells[n].map { book.style($0.style).borders } ?? CellStyle.Borders() : CellStyle.Borders()
                }
                let mine = own(0, 0)
                draw(mine.bottom || own(1, 0).top ? nil : look.bottom, "b", Offset(l, b), Offset(rr, b), inward: Offset(0, -1))
                draw(mine.top || own(-1, 0).bottom ? nil : look.top, "t", Offset(l, t), Offset(rr, t), inward: Offset(0, 1))
                draw(mine.left || own(0, -1).right ? nil : look.left, "l", Offset(l, t), Offset(l, b), inward: Offset(1, 0))
                draw(mine.right || own(0, 1).left ? nil : look.right, "r", Offset(rr, t), Offset(rr, b), inward: Offset(-1, 0))
            }
        }
        // Data bars, under the values.
        for (a, look) in looks.sorted(by: { $0.key < $1.key }) {
            guard let bar = look.bar else { continue }
            let r = rect(a)
            let inset = 2 * zoom
            p.color = Color(Int64(0xFF00_0000) | Int64(bar.color))
            canvas.drawRect(Rect.fromLTWH(r.left + inset, r.top + inset, max(0, (r.width - 2 * inset) * bar.fraction),
                                          max(0, r.height - 2 * inset - 1)), p)
        }
        // Icon sets, at the cell's left edge.
        for (a, look) in looks.sorted(by: { $0.key < $1.key }) {
            guard let icon = look.icon else { continue }
            let r = rect(a)
            let side = min(r.height - 4 * zoom, 12 * zoom)
            guard side > 3 else { continue }
            IconSets.paint(icon.set, icon.index, canvas, in: Rect.fromLTWH(r.left + 3 * zoom, r.center.dy - side / 2, side, side))
        }
        // Sparklines, in the cells that have one.
        if controller.sheet.keptElements.contains(where: { $0.name == "extLst" }), !controller.sparklineGroups().isEmpty {
            for row in rs { for col in cs {
                let a = CellAddress(row: row, col: col)
                guard !covered.contains(a), let look = controller.sparklineLook(a) else { continue }
                Sparklines.paint(look, canvas, in: rect(a), zoom: zoom)
            } }
        }
        // Values.
        for row in rs { for col in cs {
            let a = CellAddress(row: row, col: col)
            // A dynamic array's spilled value shows in an otherwise empty cell, in that cell's format.
            var spilledCell: Cell? = nil
            if let v = ws.spilled[a], ws.cells[a].map({ $0.value.isEmpty && $0.formula == nil }) ?? true {
                var c = ws.cells[a] ?? Cell(input: "")
                c.value = v
                spilledCell = c
            }
            guard a != editing, !covered.contains(a), let cell = spilledCell ?? ws.cells[a], !cell.value.isEmpty else { continue }
            if let icon = looks[a]?.icon, !icon.showValue { continue }   // "Show Icon Only"
            if cell.value == .number(0), ws.viewAttrs["showZeros"] == "0" { continue }   // the sheet hides zeros
            var cf = looks[a]?.dxf
            if let tl = tableLooks[a] {
                // The table's font where the cell sets none of its own.
                let own = book.style(cell.style)
                var d = cf ?? DxfStyle()
                if d.bold == nil, tl.bold, !own.bold { d.bold = true }
                if d.color == nil, own.color == nil { d.color = tl.color }
                cf = d
            }
            // The fill the text sits on: a rule's, else the cell's own (read in _paintCell), else its table's stripe or header,
            // so automatic text over a pale table fill is dark in the dark theme too.
            let under = Self.fillUnderText(rule: looks[a]?.dxf.fill ?? looks[a]?.fill, own: book.style(cell.style).fill, table: tableLooks[a]?.fill)
            if let m = merges.first(where: { $0.topLeft == a }) {
                _paintCell(canvas, a, cell, in: rect(m), spill: false, ws: ws, book: book, ink: colors.ink, cf: cf, under: mono ? nil : under)
            } else {
                _paintCell(canvas, a, cell, in: rect(a), spill: true, ws: ws, book: book, ink: colors.ink, cf: cf, under: mono ? nil : under)
            }
        } }
        // Notes and comments: a triangle in the cell's top-right corner.
        if !ws.notes.isEmpty && !printing {
            let tri = Paint()
            tri.style = .fill
            let rows = Set(rs), cols = Set(cs)
            for n in ws.notes {
                guard let a = n.at, rows.contains(a.row), cols.contains(a.col) else { continue }
                // A threaded comment's mark is purple, a note's red, so the two read apart at a glance.
                tri.color = Color(n.thread?.top != nil ? Int64(0xFF8A_3FC7) : Int64(0xFFD0_0000))
                let r = merges.first { $0.topLeft == a }.map { rect($0) } ?? rect(a)
                let k = 5 * zoom
                let path = Path()
                path.moveTo(r.right - k - 1, r.top)
                path.lineTo(r.right - 1, r.top)
                path.lineTo(r.right - 1, r.top + k)
                path.close()
                canvas.drawPath(path, tri)
            }
        }
        // Merged areas whose top-left is out of this pane still draw their text.
        for m in merges where !(rs.contains(m.top) && cs.contains(m.left)) {
            if let cell = ws.cells[m.topLeft], !cell.value.isEmpty, m.topLeft != editing {
                _paintCell(canvas, m.topLeft, cell, in: rect(m), spill: false, ws: ws, book: book, ink: colors.ink)
            }
        }
        // A long text left of the pane still spills into it — on paper from
        // as far back as a text runs (lo-cell-value's crosses ten pages).
        if let first = cs.first, first > 0 {
            for row in rs {
                var col = first - 1
                while col >= max(0, first - (printing ? 255 : 8)) {
                    let a = CellAddress(row: row, col: col)
                    if let cell = ws.cells[a], !cell.value.isEmpty {
                        // (A merged area's text is its own, drawn above clipped to the area: it never runs on.)
                        if cell.value.isText && !covered.contains(a) && !merges.contains(where: { $0.topLeft == a }) {
                            _paintCell(canvas, a, cell, in: rect(a), spill: true, ws: ws, book: book, ink: colors.ink)
                        }
                        break
                    }
                    col -= 1
                }
            }
        }
        // Borders.
        let border = Paint()
        border.style = .stroke
        border.strokeWidth = 1
        border.color = colors.ink
        for (a, st) in styled {
            let b = st.borders
            guard b.top || b.left || b.bottom || b.right else { continue }
            let r = rect(a)
            let l = printing ? r.left : r.left.rounded() - 0.5, rr = printing ? r.right : r.right.rounded() - 0.5
            let t = printing ? r.top : r.top.rounded() - 0.5, bt = printing ? r.bottom : r.bottom.rounded() - 0.5
            /// One side as the file drew it: thicker, doubled, dashed or dotted.
            func line(_ side: String, _ a: Offset, _ z: Offset, inward: Offset) {
                let kind = b.kinds[side] ?? "thin"
                border.color = (printing && printMono ? nil : b.colors[side]).map { Color(Int64(0xFF00_0000) | Int64($0)) } ?? colors.ink
                // (On paper 8, 16 and 24 printer dots, as Excel prints them.)
                border.strokeWidth = (kind == "medium" || kind.hasPrefix("medium") ? 2 : kind == "thick" ? 3 : 1) * (printing ? 0.96 : 1)
                // A hair line is one printer dot on paper, solid (54206's
                // grid of them, 0.12 pt in Excel's print, where ours drew
                // 0.96 at half strength); a faint pixel on a screen.
                if kind == "hair" {
                    if printing { border.strokeWidth = 72.0 / 600 } else { border.color = border.color.withAlpha(140) }
                }
                if kind == "double" {
                    canvas.drawLine(a, z, border)
                    canvas.drawLine(a + inward * 2, z + inward * 2, border)
                    return
                }
                if printing, let pattern = Self._printDashes[kind.hasPrefix("slant") ? "mediumDashDot" : kind] {
                    // On paper Excel's own runs, on and off in printer dots
                    // (lo-cell-borders' lab of every kind, measured at 600 dpi).
                    if kind.hasPrefix("slant") { border.strokeWidth = 2 * 0.96 }
                    let length = (z - a).distance
                    guard length > 0 else { return }
                    let step = (z - a) / length
                    var at = 0.0, i = 0
                    while at < length {
                        let run = pattern[i % pattern.count] * 72 / 600
                        if i % 2 == 0 { canvas.drawLine(a + step * at, a + step * min(length, at + run), border) }
                        at += run; i += 1
                    }
                    return
                }
                if kind.containsSubstring("ash") || kind.containsSubstring("otted") {
                    // Dashes and dots, drawn as short runs along the side.
                    let dash = kind.containsSubstring("otted") ? 1.0 : 3.0, gap = kind.containsSubstring("otted") ? 2.0 : 2.0
                    let length = (z - a).distance
                    guard length > 0 else { return }
                    let step = (z - a) / length
                    var at = 0.0
                    while at < length {
                        canvas.drawLine(a + step * at, a + step * min(length, at + dash), border)
                        at += dash + gap
                    }
                    return
                }
                canvas.drawLine(a, z, border)
            }
            // Inside a merged area there are no cells to rule between: a side
            // draws only where it is the area's own edge.
            let m = merges.isEmpty ? nil : merges.first { $0.contains(a) }
            if b.top, m.map({ $0.top == a.row }) ?? true { line("top", Offset(l, t), Offset(rr, t), inward: Offset(0, 1)) }
            if b.bottom, m.map({ $0.bottom == a.row }) ?? true { line("bottom", Offset(l, bt), Offset(rr, bt), inward: Offset(0, -1)) }
            // (A mirrored page has the area's last column on its left.)
            let flip = printMirror != nil
            if b.left, m.map({ (flip ? $0.right : $0.left) == a.col }) ?? true { line("left", Offset(l, t), Offset(l, bt), inward: Offset(1, 0)) }
            if b.right, m.map({ (flip ? $0.left : $0.right) == a.col }) ?? true { line("right", Offset(rr, t), Offset(rr, bt), inward: Offset(-1, 0)) }
        }
        // Filter dropdowns: ▾, or a funnel on a column that filters.
        // The sheet's filter, then each table's own (its header row, when its part has an autoFilter).
        var arrows: [(row: Int, cols: ClosedRange<Int>, on: (Int) -> Bool, hidden: (Int) -> Bool)] = []
        if let af = ws.autoFilter {
            arrows.append((af.range.top, af.range.left ... af.range.right, { af.columns[$0] != nil || af.rules[$0] != nil }, { _ in false }))
        }
        for t in ws.tables where t.headerRow && t.filterButtons {
            arrows.append((t.ref.top, t.ref.left ... t.ref.right, { t.filters[$0 - t.ref.left] != nil || t.rules[$0 - t.ref.left] != nil },
                           { t.hiddenButtons.contains($0 - t.ref.left) }))
        }
        for af in arrows where !printing && rs.contains(af.row) {
            for col in cs where af.cols.contains(col) && !af.hidden(col) {
                let b = filterButton(CellAddress(row: af.row, col: col))
                guard b.width >= 6 else { continue }
                let box = Rect.fromLTRB(b.left.rounded() + 0.5, b.top.rounded() + 0.5, b.right.rounded() - 0.5, b.bottom.rounded() - 0.5)
                p.color = colors.paper
                canvas.drawRect(box, p)
                border.color = colors.grid.withAlpha(255)
                canvas.drawRect(box, border)
                let cx = box.center.dx, cy = box.center.dy, u = box.width / 16
                let glyph = Path()
                p.color = colors.ink
                if af.on(col) {
                    // A funnel: a wide triangle over a short stem.
                    glyph.moveTo(cx - 5 * u, cy - 4 * u)
                    glyph.lineTo(cx + 5 * u, cy - 4 * u)
                    glyph.lineTo(cx + 1 * u, cy + 0.5 * u)
                    glyph.lineTo(cx + 1 * u, cy + 4.5 * u)
                    glyph.lineTo(cx - 1 * u, cy + 3.5 * u)
                    glyph.lineTo(cx - 1 * u, cy + 0.5 * u)
                } else {
                    glyph.moveTo(cx - 4 * u, cy - 2 * u)
                    glyph.lineTo(cx + 4 * u, cy - 2 * u)
                    glyph.lineTo(cx, cy + 2.5 * u)
                }
                glyph.close()
                canvas.drawPath(glyph, p)
            }
        }
    }

    /// Excel lays cells out with hinted, whole-pixel glyphs: a Calibri 11
    /// digit is exactly 7 px at 96 dpi, the unit column widths are defined
    /// in. Carlito's unhinted digit is 7.43 px, so text drawn at the
    /// nominal size runs ~6% wider than Excel's and a number that fits
    /// there shows #### here. Cell text is drawn at the size that makes a
    /// digit 7 px.
    static let excelTextScale = 7.0 / 7.43

    /// The text style a cell draws with.
    /// The room a printed wrapped line has: on the print grid, the column's whole dots less 3 + 23.5 x the print scale
    /// (lab col-wrap, Excel prints at 100/90/83/66/50/40%, Calibri 11 and Arial 10: the margin that breaks 7 and 8 digits per
    /// column is 26.5-27+, 22.5-25.5, 22.5-23.4, 17.5-18.4, 14.5-15, 12.5-13.4 dots; 354 columns, 27 mismatches with 26 x scale, 6 with this); the row's
    /// HEIGHT stays the screen-grid fit.
    /// An indent takes its width off the room (Excel's 4-step indent in Times 12 wraps 43 pt in: en-6fc78951d5).
    func wrapRoom(_ width: Double, _ less: Double, indent: Double = 0) -> Double {
        guard printing, printTextScale > 0, printRowScale > 0 else { return max(1, width - less - indent) }
        let dpu = printTextScale / scale * 600 / 72
        return max(1, (((width - indent) * dpu + 1e-6 - (3 + 23.5 * printRowScale)).rounded(.down)) / dpu)
    }
    /// The automatic text colour over a cell's fill: black over a light fill
    /// when the theme's ink is light too, else the theme's ink.
    /// The fill automatic text is read against, beyond the cell's own (which `_paintCell` reads itself): a conditional rule's,
    /// else the table's, unless the cell sets its own fill.
    static func fillUnderText(rule: UInt32?, own: UInt32?, table: UInt32?) -> UInt32? { rule ?? (own == nil ? table : nil) }

    static func autoInk(over fill: UInt32?, ink: Color) -> Color {
        func light(_ v: UInt32) -> Bool {
            let r = Double((v >> 16) & 0xFF), g = Double((v >> 8) & 0xFF), b = Double(v & 0xFF)
            return 0.299 * r + 0.587 * g + 0.114 * b > 140
        }
        guard let f = fill, light(f & 0xFF_FFFF), light(UInt32(truncatingIfNeeded: ink.value) & 0xFF_FFFF) else { return ink }
        return Color(0xFF00_0000)
    }

    func _textStyle(_ st: CellStyle, color: UInt32?, ink: Color) -> GridTextStyle {
        let c = printing && printMono ? Int64(0xFF00_0000) : (color ?? st.color).map { Int64(0xFF00_0000) | Int64($0) } ?? Int64(ink.value)
        let book = controller.book
        // (On a page, its printer dots and its face's hinted widths:
        // Arial's and Times' in their clones, which have their advances,
        // and those of the faces Windows draws in their own files — Arial's
        // for a face it has no file for, which it draws in Arial.)
        let dots = printing && printTextScale > 0 ? printTextScale / scale * 600 / 72 : 0
        let face = OfficeFonts.sheetFace(book.fontName(st))
        var hint = ""
        var gdi = ""
        if dots > 0 {
            var name = book.fontName(st).trimmingWhitespace().lowercased()
            var gdiName = name == "宋体" ? "simsun" : name == "微软雅黑" ? "microsoft yahei" : name
            // Faces the print box has no file for are drawn in Arial (GDI selects Arial for them).
            if GdiAdvances.notInstalled.contains(gdiName) { gdiName = "arial" }
            if !st.italic, GdiAdvances.faces.contains(gdiName) { gdi = gdiName }
            if face == "Arial" { name = "arial" }
            let key = name + (st.bold ? " bold" : "") + (st.italic ? " italic" : "")
            if SheetHinting.has(key), name == "arial" || name == "times new roman" || OfficeFonts.sheetFaceIsOwn(name) { hint = key }
        }
        // (On a page Excel scales the size in whole twips, then draws it at
        // whole dots: 11 pt at 66% is 145 twips, 60 dots, not 60.5 dots.)
        var size = book.fontSize(st) * scale * (printing ? 1 : Self.excelTextScale)
        if dots > 0 {
            let twips = (book.fontSize(st) * 20 * printTextScale + 0.5 + 1e-9).rounded(.down)
            let em = (twips * 600 / 1440 + 0.5 + 1e-9).rounded(.down)
            if em > 0, em != (size * dots).rounded() { size = em / dots }
        }
        var style = GridTextStyle(family: face,
                             size: size, bold: st.bold, italic: st.italic,
                             underline: st.underline, strike: st.strike, color: c, dots: dots, hint: hint)
        style.gdi = gdi
        style.doubleUnderline = st.underline && (st.doubleUnderline || st.accounting == 2)
        style.accounting = st.underline && st.accounting > 0
        let lower = book.fontName(st).trimmingWhitespace().lowercased()
        if printing { style.myanmar = true; style.kannada = true }
        if printing, face == OfficeFonts.sans || face == "Arial" || lower == "calibri" { style.arabicArial = true }
        if lower == "aptos narrow" || lower == "arial narrow" || OfficeFonts.tabledNames.contains(lower) { style.own = lower }
        if ["ms pmincho", "ｍｓ ｐ明朝"].contains(lower) { style.own = "ms pmincho" } else if ["ms pgothic", "ｍｓ ｐゴシック"].contains(lower) { style.own = "ms pgothic" }
        if st.underline || st.strike, let m = RichTextTheme.ruleMetrics(book.fontName(st), bold: st.bold, italic: st.italic) {
            style.rule = [m.up, m.ut, m.sp, m.st]
        }
        return style
    }

    /// An underline and a strike, drawn at the place and thickness of the face the cell names (its post table),
    /// a rule a line, as Slides draws them: the stand-in's own is Carlito's 1.04 pt, 0.1 pt under the baseline,
    /// where Excel's Calibri 11 is 0.72 pt, 1.2 pt under.
    /// Whether the screen is mirrored (a right-to-left sheet): the canvas is flipped, so text and pictures are turned back upright.
    var rtl: Bool { !printing && controller.sheet.rightToLeft }

    /// Paints text (and its rules) upright inside a mirrored canvas.
    func _put(_ tp: TextPainter, _ o: Offset, _ canvas: any Canvas, rules: GridTextStyle? = nil, span: (Double, Double)? = nil) {
        if rtl {
            canvas.save()
            let cx = o.dx + tp.width / 2
            canvas.translate(cx, 0); canvas.scale(-1, 1); canvas.translate(-cx, 0)
        }
        tp.paint(canvas, o)
        if let rules { _drawRules(tp, rules, at: o, canvas, span: rtl ? nil : span) }
        if rtl { canvas.restore() }
    }

    func _drawRules(_ tp: TextPainter, _ s: GridTextStyle, at o: Offset, _ canvas: any Canvas, span: (Double, Double)? = nil) {
        guard let m = s.rule, s.underline || s.strike else { return }
        let paint = Paint()
        paint.style = .fill
        paint.color = Color(s.color)
        let lines = tp.computeLineMetrics()
        guard let first = lines.first?.baseline else { return }
        let base = tp.computeDistanceToActualBaseline(.alphabetic)
        // The glyphs stand on the actual baseline rounded to a whole unit (Calibri 9 to 28 in a
        // sheet print: 9, 10, 10, 11, 13 ... 27 under the text's top, where the actual baseline is
        // 8.57, 9.52, 10.47, 11.43, 13.33 ... 26.66), so the rules hang from that: Excel's Calibri 11
        // single underline is 1.2 pt under the glyphs (post table 1.25), ours stood 2.15.
        for line in lines where line.width > 0 {
            let glyph = o.dy + (base + line.baseline - first).rounded()
            if s.underline {
                for r in GridTextStyle.underlineRects(s, glyph: glyph, descent: line.descent, left: o.dx + line.left, width: line.width, span: span) {
                    canvas.drawRect(r, paint)
                }
            }
            if s.strike {
                canvas.drawRect(Rect.fromLTWH(o.dx + line.left, glyph - m[2] * s.size, line.width, m[3] * s.size), paint)
            }
        }
    }

    private func _paintCell(_ canvas: any Canvas, _ a: CellAddress, _ cell: Cell, in r: Rect, spill: Bool,
                            ws: Worksheet, book: Workbook, ink: Color, cf: DxfStyle? = nil, under: UInt32? = nil) {
        var st = book.style(cell.style)
        // Automatic text over a fill is dark where the fill is light, as
        // Excel draws it, whatever the theme (the dark theme's pale ink on a
        // pale conditional-format fill was all but invisible).
        let ink = Self.autoInk(over: under ?? st.fill, ink: ink)
        if let d = cf {
            // A conditional format's font settings over the cell's own.
            if let v = d.bold { st.bold = v }
            if let v = d.italic { st.italic = v }
            if let v = d.underline { st.underline = v }
            if let v = d.strike { st.strike = v }
            if let v = d.color { st.color = v }
            // (And its number format: lo-new_cond_format_test's top three
            // in 0.00, "2.00" where the rest show "2".)
            if let v = d.numberFormat { st.numberFormat = v }
        }
        let ca = cols
        // Center Across Selection: the text is centred over the cell and the empty cells after it that are formatted the
        // same way, not in its own cell alone.
        var r = r
        if spill, st.centerAcross, !st.wrap, st.hAlign == .center, !rtl, !(printing && printMirror != nil) {
            var col = a.col + 1
            while col < CellAddress.maxCols, col - a.col <= 255 {
                let n = CellAddress(row: a.row, col: col)
                guard ws.cells[n]?.value.isEmpty ?? true, ws.cells[n].map({ book.style($0.style).centerAcross }) ?? false else { break }
                r = Rect.fromLTRB(r.left, r.top, r.right + ca.size(col), r.bottom)
                col += 1
            }
        }
        let left = r.left, right = r.right, top = r.top, bottom = r.bottom
        let width = right - left
        guard width > 2 else { return }
        // How many characters the cell holds, which a General number is
        // rounded to: its width in the default font's digits, less the
        // column's padding — on paper the printer's digits (lo-Sparklines'
        // 8.43-character columns print 3.337809 and -6.10523, eight
        // characters, where the screen's 7 px a digit made room for nine).
        let chars: Int
        if printing {
            let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: book.defaultFontSize ?? 11, bold: book.defaultFontBold)
            let padding = (2 * (m.screenDigit / 4).rounded(.up) + 1) / m.screenDigit
            chars = max(1, Int(width / m.digit - padding + 1e-6))
        } else {
            chars = max(1, Int(width / (7 * zoom)))
        }
        var (text, color) = NumberFormat.display(cell.value, st.numberFormat, width: chars, pads: true)
        if ws.showFormulas, cell.formula != nil { text = cell.input }   // Ctrl+`: the formula, not its result
        if cell.value.isText, !st.wrap { text = Self.shown(text) }
        var style = _textStyle(st, color: color, ink: ink)
        // Pads before the text (`_W0`, Accounting's `_(@_)`) are a gap of
        // their characters' width ahead of it. (Spaced out as `_TextCache`
        // spaces the rest, the text after them was drawn half the spacing
        // late: the pad lab's `_W0` stood 3.6 pt right of Excel's.)
        var lead = 0.0
        while text.first == NumberFormat.padMark, let x = text.dropFirst().first {
            lead += texts.painter(String(x), style).width
            text = String(text.dropFirst(2))
        }
        if st.rotation == 90 || st.rotation == 180 {
            _paintTurned(canvas, text, style, st, up: st.rotation == 90, in: r, book: book)
            return
        }
        var align = st.hAlign
        if align == .general {
            switch cell.value {
            // (A number in a cell formatted Text stands at the left, as its
            // text would: lo-tdf153767's postal codes.)
            case .number: align = NumberFormat.isText(st.numberFormat) ? .left : .right
            case .bool, .error: align = .center
            // (Text in a right-to-left sheet stands where its own direction starts: Excel's print of a mirrored sheet
            // put Latin text at the cell's left edge and Hebrew or Arabic at its right.)
            default: align = ((printing && printMirror != nil) || rtl) && _cellIsRTL(st, text) ? .right : .left
            }
        }
        // (On a mirrored screen the canvas is flipped: what stands at the cell's visual left is at its logical right.)
        if rtl { if align == .left { align = .right } else if align == .right { align = .left } }
        let pad = 2 * zoom   // Excel's cell margin
        let wrapLess = 0.15 * zoom
        // Wrapped text: lines within the cell's width, never spilling.
        let wraps = st.wrap && cell.value.isText
        let lineAlign: TextAlign = align == .center ? .center : align == .right ? .right : st.justify && wraps ? .justify : .left
        style.rtl = cell.value.isText && _cellIsRTL(st, text)
        // An indent: so many three-space steps of the workbook's default
        // font, in from the side the text is aligned to (a lab of indents 1-4
        // in Calibri 11, Arial 10 and Times 9: 7.56, 8.28 and 6.84 pt a step). A wrapped line has that much less room.
        var inset = 0.0
        if st.indent > 0, st.hAlign == .left || st.hAlign == .right {
            let base = _textStyle(book.style(0), color: nil, ink: ink)
            inset = Double(st.indent) * max(0, texts.painter("X   X", base).width - texts.painter("XX", base).width)
        }
        var tp = texts.painter(text, style, maxWidth: wraps ? wrapRoom(width, pad * 2 + wrapLess, indent: inset) : .infinity, align: wraps ? lineAlign : .left)
        // A wrapped rich string: its runs' own fonts on the lines the paragraph's wrap gives.
        var richParts: [(text: String, style: GridTextStyle)] = [], richLns: [[(String, GridTextStyle)]] = []
        if wraps, !style.rtl, let rr = cell.richRuns, case .text(let raw) = cell.value, raw == text, rr.map(\.text).joined() == text,
           rr.count > 1, !rr.contains(where: { $0.script != 0 }), !text.contains(NumberFormat.padMark), lineAlign != .justify {
            let parts = rr.map { run -> (text: String, style: GridTextStyle) in
                var rs = st
                if run.bold != nil {
                    rs.bold = run.bold ?? false; rs.italic = run.italic ?? false
                    rs.underline = run.underline ?? false; rs.strike = run.strike ?? false
                }
                if let f = run.fontName { rs.fontName = f }
                if let z = run.size { rs.fontSize = z }
                if let c = run.color { rs.color = c }
                var gs = _textStyle(rs, color: color, ink: ink)
                gs.rtl = style.rtl
                return (run.text, gs)
            }
            richParts = parts
            let room = wrapRoom(width, pad * 2 + wrapLess, indent: inset)
            let ls = texts.richLines(text, runs: parts, maxWidth: room)
            richLns = ls
            tp = texts.richLine(ls.enumerated().flatMap { i, l in (i > 0 ? [("\n", parts[0].style)] : []) + l }, align: lineAlign, maxWidth: room)
        }
        // Shrink to fit: text or a number too wide for its cell is drawn in a
        // smaller size that fits it on one line (a wrapped cell wraps instead; stacked
        // text, rotation 255, keeps its size: Excel's print of ja-d1991e42bf).
        if st.shrink, !st.wrap, st.rotation == 0, richLns.isEmpty {
            let room = width - pad * 2 - inset
            if room > 0, lead + tp.width > room {
                let k = room / (lead + tp.width)
                style.size = max(1, style.size * k)
                lead *= k
                tp = texts.painter(text, style)
            }
        }
        // A number too wide for its cell is ####, never cut.
        if case .number = cell.value, lead + tp.width > width - pad * 2 {
            let hashes = max(1, Int((width - pad * 2) / max(1, texts.painter("#", style).width)))
            text = String(repeating: "#", count: hashes)
            color = nil
            lead = 0
            tp = texts.painter(text, style)
        }
        // An indent: so many three-space steps of the workbook's default
        // font, in from the side the text is aligned to (a lab of indents 1-4
        // in Calibri 11, Arial 10 and Times 9: 7.56, 8.28 and 6.84 pt a step).
        // Text spills over empty neighbours, as far as it reaches from its
        // indent (chart-tdf140489's "Deferred Tax", in two steps from A1's
        // edge, was cut at the last column its width alone needed).
        var clipLeft = left, clipRight = right
        if spill && cell.value.isText && tp.width > width - pad * 2 && !wraps {
            // (A mirrored page has the next column on its left: the neighbour on the page's right side is the column before.)
            let flip = printing && printMirror != nil
            let sr = flip ? -1 : 1   // columns step to the page's right
            func empty(_ c: Int) -> Bool { c >= 0 && c < CellAddress.maxCols && (ws.cells[CellAddress(row: a.row, col: c)]?.value.isEmpty ?? true) }
            func toRight(_ lim: (Double) -> Bool) {
                var col = a.col + sr
                while empty(col), lim(clipRight), abs(col - a.col) <= (printing ? 255 : 30) { clipRight += ca.size(col); col += sr }
            }
            func toLeft(_ lim: (Double) -> Bool) {
                var col = a.col - sr
                while empty(col), lim(clipLeft) { clipLeft -= ca.size(col); col -= sr }
            }
            if align == .left || align == .general {
                toRight { $0 - left < tp.width + pad * 2 + inset }
            } else if align == .right {
                toLeft { right - $0 < tp.width + pad * 2 + inset }
            } else if align == .center {
                // Centred, half of what it lacks to each side, as far as
                // that side's neighbours are empty (lo-tdf171828's I14 runs
                // over H and J).
                let side = (tp.width + pad * 2 - width) / 2
                toLeft { left - $0 < side }
                toRight { $0 - right < side }
            }
        }
        // On paper the text stands in from its side half a point and a
        // quarter of its font's digit (the gridline lab, Excel 16: five
        // faces at ten sizes, 1.50 pt for Calibri 8 to 4.26 for Verdana 24,
        // within a printer dot), where ours stood a flat 1.5. (Wrapping
        // keeps the cell's margin `pad`: its widths are Excel's.) The
        // right side the same: a lab of right-aligned 3750 had measured it
        // 0.34 to 0.43 under the left, against cells that stood 0.48 left
        // of Excel's (SheetPrint's inset) — with the cells in place,
        // bug62181's right-aligned numbers stood 0.45 right of Excel's.
        // (Four printer dots more at the left, whatever the scale: the cells' first rule now stands where Excel's does, not four dots right of it — the column lab's text starts 20 18 17 14 12 10 dots in at six scales, 4 + 16 x scale.)
        let fixed4 = printing && printTextScale > 0 ? 4 * 72 / 600 * scale / printTextScale : 0
        let rightMargin0 = printing
            ? 0.48 + SheetPrintMetrics.of(family: book.fontName(st), size: book.fontSize(st), bold: st.bold).digit / 4
            : pad
        let margin = rightMargin0 + fixed4
        // (Right-aligned text stands 12 12 11 10 8 7 dots in at the six scales: 4 + 8 x scale, 8 x scale dots under the left's.)
        let rightMargin = printing && printTextScale > 0 ? rightMargin0 - 0.96 * scale + fixed4 : rightMargin0
        // And centred text four printer dots right of the middle: 0.45 pt
        // on the median in Excel's prints of 56 workbooks, merged or not, at
        // page scales 53% to 100% alike, and of a General TRUE or #N/A in 27
        // of 30. (lo-ceiling-floor's stood in the middle — and its
        // right-aligned numbers 0.33 right of Excel's: its columns, open.)
        let centre = printing && printTextScale > 0 ? 4 * 72 / 600 * scale / printTextScale : 0
        let tx: Double
        switch align {
        case .right: tx = right - rightMargin - inset - tp.width
        case .center: tx = left + (width - lead - tp.width) / 2 + lead + centre
        default: tx = left + margin + inset + lead
        }
        // On paper a merged area centres its text four printer dots higher
        // than a lone cell does: Tables' "PRSI Liability" over its "GROSS",
        // simple-monthly-budget's "Balance", style-alternate-content's
        // labels, 0.48 pt in Excel's prints at 80% and at 100%. (A merge
        // set at its foot stands where a lone cell's text does.)
        let lift = printing && !spill && printTextScale > 0 ? 4 * 72 / 600 * scale / printTextScale : 0
        let ty: Double
        switch st.vAlign {
        case .top: ty = printing ? _printTop(st, book, ws, row: a.row, tp, top: top, bottom: bottom, .top) : top + 1
        case .center: ty = (printing ? _printTop(st, book, ws, row: a.row, tp, top: top, bottom: bottom, .center) : top + (bottom - top - tp.height) / 2) - lift
        case .bottom: ty = printing ? _footTop(st, book, ws, row: a.row, tp, bottom: bottom) : bottom - tp.height - 1
        }
        canvas.save()
        canvas.clipRect(Rect.fromLTRB(clipLeft + 1, top, clipRight - 1, bottom))
        // (Whole pixels on a screen; on paper a page has no pixels, and a
        // row's rounding would show as uneven lines of text.)
        func at(_ x: Double) -> Offset { printing ? Offset(x, ty) : Offset(x.rounded(), ty.rounded()) }
        // A format that fills its cell (`*x`) spans it, whatever the
        // alignment: what is before the fill at the left, what is after it
        // at the right, the character repeated between — Accounting's "$"
        // at the cell's left edge and its number at the right, where ours
        // were side by side (LIBRE_OFFICE-128382-0).
        if !wraps, tp.width <= width - pad * 2, let parts = NumberFormat.fillParts(cell.value, st.numberFormat, width: chars, pads: true) {
            let lp = texts.painter(parts.left, style), rp = texts.painter(parts.right, style)
            let x0 = left + margin + lp.width, x1 = right - rightMargin - rp.width
            if parts.fill != " ", x1 > x0 {
                let one = texts.painter(String(parts.fill), style).width
                if one > 0 {
                    let fp = texts.painter(String(repeating: String(parts.fill), count: Int((x1 - x0) / one)), style)
                    _put(fp, at(x1 - fp.width), canvas)
                }
            }
            _put(lp, at(left + margin), canvas)
            _put(rp, at(x1), canvas)
            canvas.restore()
            return
        }
        // Wrapped lines on paper are their font's fitted line apart, the
        // line a row of it is fitted to, not the face's own: Arial 10's
        // 12.36 pt (lo-tdf159581_optimalRowHeight, ours 11.0), Calibri
        // 11's 14.52 (52716, ours 13.0), in Excel's prints of 26
        // workbooks. The line the alignment holds — the last at the foot,
        // the first at the head, the middle in the centre — stands where
        // one line would (52716's last lines with their rows' numbers).
        if printing && wraps {
            let lines = richLns.isEmpty ? texts._breakLines(NumberFormat.unpad(text), style, wrapRoom(width, pad * 2 + wrapLess, indent: inset))
                .split(separator: "\n", omittingEmptySubsequences: false) : richLns.map { Substring($0.map(\.0).joined()) }
            if lines.count > 1 {
                let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: book.defaultFontSize ?? 11, bold: book.defaultFontBold)
                // The face's own printed line in dots (57523's Calibri Bold 10 header: 109 dots, 13.08 pt, where the screen
                // pixels scaled by the book's default font made 13.37).
                let pitch0 = (st.fontName == nil && st.fontSize == nil && st.bold == book.defaultFontBold ? m.defaultRow
                    : SheetPrintMetrics.of(family: book.fontName(st), size: book.fontSize(st), bold: st.bold).defaultRow) * scale
                let dotum = Self._dotumLike(book.fontName(st))
                let pitch = dotum ? book.fontSize(st) * scale + 1.2 * scale : pitch0
                let ref = texts.painter(Self._wrapPlacer(lines, family: book.fontName(st)), style)
                let one = ref.height, n = Double(lines.count - 1)
                let y0: Double
                switch st.vAlign {
                case .top: y0 = _printTop(st, book, ws, row: a.row, ref, top: top, bottom: bottom, .top)
                case .center:
                    // (Text taller than the longest row Excel has (409.5 pt) starts at the row's head, not centred past it; a text only a little over its row stays centred, 49273: CVLKRA-KYC's 38 lines in a row of 409.5 pt, Excel's first at the row's top + 0.8 pt.)
                    let over = n * pitch + one > 409.5 * scale
                    y0 = over ? _printTop(st, book, ws, row: a.row, ref, top: top, bottom: bottom, .top)
                        : _printTop(st, book, ws, row: a.row, ref, top: top, bottom: bottom, .center) - n / 2 * pitch - lift
                case .bottom: y0 = _footTop(st, book, ws, row: a.row, ref, bottom: bottom) - n * pitch
                }
                let xBase = ref.computeDistanceToActualBaseline(.alphabetic).rounded()
                let hardEnds = st.justify ? texts._paragraphEnds(text, style, max(1, width - pad * 2 - wrapLess)) : []
                for (i, line) in lines.enumerated() {
                    let lp = !richLns.isEmpty ? texts.richLine(richLns[i], align: .left, maxWidth: .infinity) : st.justify && wraps && i < lines.count - 1 && !hardEnds.contains(i) ? texts.painter(String(line), style, maxWidth: max(1, width - pad * 2 - wrapLess), align: .justify, spreadLast: true) : texts.painter(String(line), style)
                    let x: Double
                    switch align {
                    case .right: x = right - rightMargin - inset - lp.width
                    case .center: x = left + (width - lead - lp.width) / 2 + lead + centre
                    default: x = left + margin + inset + lead
                    }
                    // (A Dotum/Gulim cell's lines all stand on the baseline its first does, whatever fallback face draws a later one; the other CJK faces' wrapped lines, zh-1de4da4caa's, stand where their own painter puts them.)
                    let drop = dotum ? xBase - lp.computeDistanceToActualBaseline(.alphabetic).rounded() : 0
                    lp.paint(canvas, Offset(x, y0 + drop + Double(i) * pitch))
                    _drawRules(lp, style, at: Offset(x, y0 + Double(i) * pitch), canvas)
                }
                canvas.restore()
                return
            }
        }
        // A rich string on one line: run by run, each in its own font, on
        // the line's baseline. A raised or lowered run is two thirds of its
        // size, raised half its em — 45540_classic_Header's "Number of
        // Hires⁽¹⁾", Arial Bold 10 at 90%: 6.0 pt on the page, 37 dots of 75
        // up. (Lowered: its face's 0.14 em, not yet seen in a print.) A cell
        // whose font is raised is one such run, and so is a run with no font
        // of its own in it (the same workbook's "⁽¹⁾  Eleven students…").
        let runs: [RichRun]? = {
            if let r = cell.richRuns, case .text(let raw) = cell.value, raw == text, r.map(\.text).joined() == text { return r }
            return st.script != 0 ? [RichRun(text: text)] : nil
        }()
        if let runs, lead == 0, !text.isEmpty, !text.containsSubstring("\n") {
            let plain = texts.painter(text, style)
            if !wraps || plain.width <= width - pad * 2 {
                let line: Double
                switch lineAlign {
                case .center: line = tx + (tp.width - plain.width) / 2
                case .right: line = tx + tp.width - plain.width
                default: line = tx
                }
                let base = ty + plain.computeDistanceToActualBaseline(.alphabetic)
                let parts = runs.map { run -> (TextPainter, Double, GridTextStyle) in
                    var rs = st
                    if run.bold != nil {
                        rs.bold = run.bold ?? false; rs.italic = run.italic ?? false
                        rs.underline = run.underline ?? false; rs.strike = run.strike ?? false
                    }
                    if let f = run.fontName { rs.fontName = f }
                    if let z = run.size { rs.fontSize = z }
                    if let c = run.color { rs.color = c }
                    var s = _textStyle(rs, color: color, ink: ink)
                    let em = s.size, script = run.bold == nil ? st.script : run.script
                    if script != 0 { s.size = em * 2 / 3 }
                    let rp = texts.painter(run.text, s)
                    let shift = script > 0 ? em / 2 : script < 0 ? -em * 0.14 : 0
                    return (rp, base - rp.computeDistanceToActualBaseline(.alphabetic) - shift, s)
                }
                let total = parts.reduce(0) { $0 + $1.0.width }
                var x: Double
                switch align {
                case .center: x = line + (plain.width - total) / 2
                case .right: x = line + plain.width - total
                default: x = line
                }
                for (rp, y, rstyle) in parts {
                    let o = printing ? Offset(x, y) : Offset(x.rounded(), y.rounded())
                    _put(rp, o, canvas, rules: rstyle)
                    x += rp.width
                }
                canvas.restore()
                return
            }
        }
        // An accounting underline under text runs across the cell's text room, as Excel's (the
        // underline lab: 52.80-100.94 in a column whose right-aligned number ends at 100.10); a
        // number's stays under the number.
        var span: (Double, Double)? = nil
        if style.accounting { if case .number = cell.value {} else { span = (left + margin + inset, right - rightMargin - inset) } }
        _put(tp, at(tx), canvas, rules: style, span: span)
        canvas.restore()
    }

    /// A cell's font's line on paper, in points: the row Excel fits to
    /// it in this workbook (`m`, the metrics of its default font).
    /// (Bold counts where the face's bold has a line of its own, though the
    /// style names neither face nor size: FormulaSheetRange's bold Arial 10
    /// labels fit its rows at 35 screen pixels, 12.72 pt, not Arial's 12.36.)
    static func _fittedLine(_ st: CellStyle, _ m: SheetPrintMetrics, _ book: Workbook, hinted: Bool = false, otherBook: Bool = false) -> Double {
        st.fontName == nil && st.fontSize == nil && st.bold == book.defaultFontBold ? m.defaultRow
            : m.fittedRow(SheetPrintMetrics.of(family: book.fontName(st), size: book.fontSize(st), bold: st.bold, hinted: hinted, otherBook: otherBook))
    }

    /// On paper, where a line of text set at a cell's foot has its top:
    /// Excel stands it in a box its font's fitted line high, the baseline
    /// that face's ascent down from the box's head and the box on the
    /// foot — or the box of the font the row's empty cells take, where
    /// that is the taller below its baseline: the row's style, else their
    /// columns', else the default font (as a row is fitted). So the
    /// baseline is no part of the face's own descent: in the baseline lab
    /// (Excel 16, set rows of 20 and 30 pt) it stood 4.02 above the foot
    /// for every face of 8 to 11 pt in a Calibri 11 book (Calibri 12:
    /// 4.5, 14: 4.98, 18: 6.3), and 3.42, 3.18, 3.06 and 2.82 in books of
    /// Calibri 9, Arial 10, Verdana 10 and Microsoft Sans Serif 8.25 —
    /// fitted line less ascent, to within 0.15 — where ours stood its
    /// descent and a pixel above it, 3.0 for most faces of 8 to 10 pt,
    /// 2.0 for Microsoft Sans Serif. bug62181's Arial 9, in rows styled
    /// Arial 9 in an Arial 10 book, stand at Arial 9's 3.1, not 3.31.
    func _footTop(_ st: CellStyle, _ book: Workbook, _ ws: Worksheet, row: Int, _ tp: TextPainter, bottom: Double) -> Double {
        _printTop(st, book, ws, row: row, tp, top: bottom, bottom: bottom, .bottom)
    }

    /// 돋움/굴림 (Dotum/Gulim): wrapped lines step size + 1.2 pt on paper and stand on one baseline.
    static func _dotumLike(_ family: String) -> Bool {
        ["돋움", "굴림", "dotum", "gulim"].contains(family.trimmingWhitespace().lowercased())
    }

    /// The text whose painter places a printed wrapped cell's lines: a
    /// Dotum/Gulim cell's first line, so a centred pair stands about where
    /// that line would alone (ko-fb58b17f97: 162.4 and 169.6 about 166.0 in
    /// Excel's print); other faces' "X".
    static func _wrapPlacer(_ lines: [Substring], family: String) -> String {
        _dotumLike(family) && !lines.isEmpty ? String(lines[0]) : "X"
    }

    /// Where a line of text has its top on paper, by the vertical
    /// alignment, from the same box as `_footTop`'s (the fitted line, the
    /// baseline K over its foot). Set at the head, the box stands four
    /// printer dots under the row's top; centred, four dots under the
    /// middle: in the alignment lab (Arial 10, Calibri 11 and 9,
    /// Microsoft Sans Serif 8.25 books; rows of 30, 20 and their fit) a
    /// head's baseline stood F − K + 0.48 under the row's top and a
    /// centre's (H − F)/2 + F − K + 0.48, all to within 0.06 — where ours
    /// stood a point and the rounded ascent down, up to 1 pt low.
    func _printTop(_ st: CellStyle, _ book: Workbook, _ ws: Worksheet, row: Int, _ tp: TextPainter,
                   top: Double, bottom: Double, _ align: CellStyle.VAlign) -> Double {
        let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: book.defaultFontSize ?? 11, bold: book.defaultFontBold)
        // A style's fitted line less its face's ascent, the ascent taken up
        // to whole dots of the printer's 600 dpi: the face's own ascent
        // where it is known, the painter's where not. (Uncut, the corpus's
        // Calibri 11 text stood 0.11 high in Excel's prints of 118
        // workbooks and its Arial 10 0.15 high in 40; cut, 3.96 and 3.24.)
        // (And the ascent so cut: the box's part over its baseline.)
        func box(_ s: CellStyle, _ p: @autoclosure () -> TextPainter) -> (below: Double, above: Double) {
            let a = SheetPrintMetrics.printAscent(family: book.fontName(s)).map { $0 * book.fontSize(s) }
                ?? p().computeDistanceToActualBaseline(.alphabetic) / scale
            let up = (a * 600 / 72).rounded(.up) * 72 / 600
            return ((Self._fittedLine(s, m, book) - up) * scale, up * scale)
        }
        func box(_ style: Int) -> (below: Double, above: Double) {
            let s = book.style(style)
            return box(s, texts.painter("X", _textStyle(s, color: nil, ink: Color(0xFF00_0000))))
        }
        func most(_ a: (below: Double, above: Double), _ b: (below: Double, above: Double)) -> (below: Double, above: Double) {
            (max(a.below, b.below), max(a.above, b.above))
        }
        var empty: (below: Double, above: Double)
        if let rs = ws.rowStyle(row) {
            empty = box(rs)
        } else {
            empty = (-.infinity, -.infinity)
            var covered = 0, next = 0
            for run in ws.colAttrRuns.filter({ $0.attrs["style"] != nil }).sorted(by: { $0.lo < $1.lo }) {
                empty = most(empty, box(Int(run.attrs["style"] ?? "") ?? 0))
                let lo = max(run.lo, next)
                if run.hi >= lo { covered += run.hi - lo + 1; next = run.hi + 1 }
            }
            if covered < CellAddress.maxCols { empty = most(empty, box(0)) }
        }
        let own = box(st, tp), k = most(own, empty).below
        let dots4 = 4 * 72 / 600 * scale / (printTextScale > 0 ? printTextScale : 1)
        let baseline: Double
        switch align {
        // (A head's box is the cell's own: a Lucida Sans Typewriter cell set
        // at its head stands 10.02 under the top in a Verdana book, with or
        // without Verdana beside it, where Verdana's stand 10.38.)
        case .top: baseline = top + dots4 + own.above
        // A middle is the font's own: its ascent and descent (Windows'),
        // each up to whole dots, about the middle — whatever the row's
        // other fonts or the book's. Calibri 11 centred in a row of Calibri
        // 30, by row style, column style or an empty cell, stands where it
        // does alone in Excel's print; Calibri 8, 14 and 20, Arial 8,
        // Verdana 10 and Lucida Sans Typewriter 10, in Calibri 11 and
        // Verdana 10 books, as the default fonts of four books, stand
        // within 0.07 of that less 0.06 (labs of 39, 30 and 20 pt rows,
        // Excel 16 at 100%, 2026-10-27; the corpus's references, at 200%,
        // put Calibri 11 at 3.78, Arial 10 at 3.48, as so rounded).
        // FillWithoutColor's centred notice, in a row styled Calibri 30,
        // stood 6 pt low by the row's box.
        case .center:
            let size = book.fontSize(st)
            if let a = SheetPrintMetrics.printAscent(family: book.fontName(st)), let d = SheetPrintMetrics.printDescent(family: book.fontName(st)) {
                func dots(_ v: Double) -> Double { (v * size * 600 / 72 - 1e-6).rounded(.up) * 72 / 600 }
                baseline = (top + bottom) / 2 + (dots(a) - dots(d)) / 2 * scale
            } else {
                baseline = (top + bottom) / 2 + (own.above - own.below) / 2 + dots4
            }
        case .bottom: baseline = bottom - k
        }
        // (The painter draws its baseline its ascent down to the whole
        // point, 10 for Calibri 11's 10.47, whatever it reports.)
        return baseline - tp.computeDistanceToActualBaseline(.alphabetic).rounded()
    }

    /// Text turned a quarter: up (`textRotation` 90, read from the foot)
    /// or down (180, from the head). It is laid out as level text in the
    /// cell turned on its side: its lines run along the cell's height,
    /// placed along it by the vertical alignment, and the horizontal
    /// alignment stacks them across. lo-tdf119292's A1, left and wrapped,
    /// goes up from the foot at the left; its C1, right and top, down from
    /// the head at the right; both are cut at the far side, a line and a
    /// half each. General text stands at its foot side (47737's headings,
    /// at the right).
    private func _paintTurned(_ canvas: any Canvas, _ text: String, _ style: GridTextStyle, _ st: CellStyle,
                              up: Bool, in r: Rect, book: Workbook) {
        guard !text.isEmpty else { return }
        let pad = 2 * zoom
        let long = r.height, across = r.width
        let along: TextAlign
        switch st.vAlign {
        case .center: along = .center
        case .bottom: along = up ? .left : .right
        case .top: along = up ? .right : .left
        }
        // (Wrapped a little shorter than level text: LIBRE_OFFICE-128382-0's
        // 72.6 pt merge wraps "and a vertical", 67.2 pt, and not
        // "(B15:E19) and", 69.4.)
        let broken = st.wrap ? texts._breakLines(NumberFormat.unpad(text), style, max(1, long - pad * 2 - 1.25 * scale)) : text
        let lines = broken.split(separator: "\n", omittingEmptySubsequences: false).map { texts.painter(String($0), style) }
        // Each line its font's fitted line on paper, as Excel spaces them
        // (15.6 pt for 128382's Calibri Bold 12, where a layout's is 13).
        let one = lines.first?.height ?? 0
        let pitch: Double
        if printing {
            let book = controller.book
            let m = SheetPrintMetrics.of(family: book.defaultFontName ?? OfficeFonts.defaultFamily, size: book.defaultFontSize ?? 11, bold: book.defaultFontBold)
            pitch = max(one, m.fittedRow(SheetPrintMetrics.of(family: book.fontName(st), size: book.fontSize(st), bold: st.bold)) * scale)
        } else {
            pitch = one
        }
        let margin = printing
            ? 0.48 + SheetPrintMetrics.of(family: book.fontName(st), size: book.fontSize(st), bold: st.bold).digit / 4
            : pad
        // Across: the side the glyphs' tops face (the left going up, the
        // right going down) is the turned cell's head.
        let thick = Double(lines.count) * pitch
        let y0: Double
        switch st.hAlign {
        case .center: y0 = (across - thick) / 2
        case .left where up, .right where !up: y0 = 1
        default: y0 = across - thick - 1
        }
        canvas.save()
        canvas.clipRect(r)
        if up {
            canvas.translate(r.left, r.bottom)
            canvas.rotate(-.pi / 2)
        } else {
            canvas.translate(r.right, r.top)
            canvas.rotate(.pi / 2)
        }
        for (i, tp) in lines.enumerated() {
            let x: Double
            switch along {
            case .center: x = (long - tp.width) / 2
            case .right: x = long - margin - tp.width
            default: x = margin
            }
            // (A line stands at the foot of its pitch.)
            tp.paint(canvas, Offset(x, y0 + Double(i + 1) * pitch - tp.height))
        }
        canvas.restore()
    }

    /// What a cell shows of its text when it is not wrapped: the first 1,024
    /// characters, as Excel's grid does (the formula bar has the rest).
    /// lo-cell-value's 2,472 run over ten printed pages to the 1,024th and
    /// stop there. A wrapped cell prints all of it (ar-d7e763fe3f A5:J5).
    static func shown(_ text: String) -> String {
        text.count > 1024 ? String(text.prefix(1024)) : text
    }

    /// A dashed or dotted border's runs on paper, on and off, in printer
    /// dots from the side's start: dotted 4 and 4, dashed 24 and 8, a
    /// dash 72, a dot 24 and the gaps 24 (lo-cell-borders in Excel's print).
    static let _printDashes: [String: [Double]] = [
        "dotted": [4, 4], "dashed": [24, 8], "dashDot": [24, 24, 72, 24], "dashDotDot": [24, 24, 72, 24, 24, 24],
        "mediumDashed": [72, 24], "mediumDashDot": [24, 24, 72, 24], "mediumDashDotDot": [24, 24, 72, 24, 24, 24],
    ]

    /// The columns a text too long for its cell runs over, as `_paintCell`
    /// lets it: empty neighbours to the right of left-aligned text, to the
    /// left of right-aligned, to both sides of centred. Nil when it stays
    /// in its own cell.
    func textReach(_ a: CellAddress, _ cell: Cell, ws: Worksheet, book: Workbook) -> ClosedRange<Int>? {
        // (Printing asks again for every cell, for each sheet's used area and each job's pages: the same
        // answer while the widths stand.)
        guard printing else { return _textReach(a, cell, ws: ws, book: book) }
        let key = _ReachKey(sheet: ObjectIdentifier(ws), addr: a, colMax: printColumnMax, zoom: zoom)
        if let known = _reachMemo[key] { return known }
        let found = _textReach(a, cell, ws: ws, book: book)
        _reachMemo[key] = .some(found)
        return found
    }

    private struct _ReachKey: Hashable { let sheet: ObjectIdentifier; let addr: CellAddress; let colMax: Double; let zoom: Double }
    private var _reachMemo: [_ReachKey: ClosedRange<Int>?] = [:]
    func _clearReachMemo() { _reachMemo.removeAll() }

    private func _textReach(_ a: CellAddress, _ cell: Cell, ws: Worksheet, book: Workbook) -> ClosedRange<Int>? {
        guard case .text(let raw) = cell.value else { return nil }
        let st = book.style(cell.style)
        let ca = cols
        let width = ca.size(a.col)
        // (Cheaply first: no glyph is half as wide again as its size, so a
        // text that short fits. This was a fifth — the narrowest a glyph is,
        // the wrong bound — and let only text five times too long run over:
        // NumberFormatTests' "Improper Fractions" in column D printed no
        // column E, where Excel prints five pages of it.)
        guard width > 0, !st.wrap, st.rotation != 90, st.rotation != 180, Double(raw.count) * book.fontSize(st) * scale * 1.5 > width else { return nil }
        // (A text with no empty neighbour on the side it runs over stays in its cell, however long: no need to measure it.)
        let leftFree = a.col > 0 && (ws.cells[CellAddress(row: a.row, col: a.col - 1)]?.value.isEmpty ?? true)
        let rightFree = a.col < CellAddress.maxCols - 1 && (ws.cells[CellAddress(row: a.row, col: a.col + 1)]?.value.isEmpty ?? true)
        switch st.hAlign {
        case .center: if !leftFree && !rightFree { return nil }
        case .right: if !leftFree { return nil }
        default: if !rightFree { return nil }
        }
        if ws.merges.contains(where: { $0.contains(a) }) { return nil }
        let text = Self.shown(NumberFormat.display(cell.value, st.numberFormat, width: 255).text)
        var need = texts.painter(text, _textStyle(st, color: nil, ink: Color(0xFF00_0000))).width + 4 * zoom
        if st.indent > 0, st.hAlign == .left || st.hAlign == .right {
            let base = _textStyle(book.style(0), color: nil, ink: Color(0xFF00_0000))
            need += Double(st.indent) * max(0, texts.painter("X   X", base).width - texts.painter("XX", base).width)
        }
        guard need > width else { return nil }
        var have = width, lo = a.col, hi = a.col
        if st.hAlign == .center {
            let side = (need - width) / 2
            var l = 0.0, r = 0.0
            while lo > 0, l < side, ws.cells[CellAddress(row: a.row, col: lo - 1)]?.value.isEmpty ?? true {
                lo -= 1; l += ca.size(lo)
            }
            while hi < CellAddress.maxCols - 1, hi < a.col + 255, r < side,
                  ws.cells[CellAddress(row: a.row, col: hi + 1)]?.value.isEmpty ?? true {
                hi += 1; r += ca.size(hi)
            }
        } else if st.hAlign == .right {
            while lo > 0, have < need, ws.cells[CellAddress(row: a.row, col: lo - 1)]?.value.isEmpty ?? true {
                lo -= 1; have += ca.size(lo)
            }
        } else {
            while hi < CellAddress.maxCols - 1, hi < a.col + 255, have < need,
                  ws.cells[CellAddress(row: a.row, col: hi + 1)]?.value.isEmpty ?? true {
                hi += 1; have += ca.size(hi)
            }
        }
        return lo == hi ? nil : lo ... hi
    }

    private func _paintEditor(_ canvas: any Canvas, _ e: CellEdit, ink: Color, paper: Color, accent: Color, size: Size) {
        let r = rect(e.cell)
        let st = controller.style(at: e.cell)
        var style = _textStyle(st, color: nil, ink: ink)
        if e.text.first == "=" { style.family = OfficeFonts.drawn("Calibri") }
        let text = String(e.text)
        var e = e
        e.syncFormats()
        // A rich string: each run in its own font, laid side by side.
        let runs = e.runs()
        let runStyles = runs?.map { _textStyle($0.applied(to: st), color: nil, ink: ink) }
        func xAt(_ i: Int) -> Double {
            guard i > 0 else { return 0 }
            guard let runs, let runStyles else { return texts.painter(String(e.text[0 ..< i]), style).width }
            var x = 0.0, at = 0
            for (r, rs) in zip(runs, runStyles) {
                let n = r.text.count
                if at + n >= i { return x + texts.painter(String(r.text.prefix(i - at)), rs).width }
                x += texts.painter(r.text, rs).width; at += n
            }
            return x
        }
        var tp = texts.painter(text.isEmpty ? " " : text, style)
        if let runs, let runStyles {
            let tallest = zip(runs, runStyles).map { texts.painter($0.0.text, $0.1) }.max { $0.height < $1.height }
            if let t = tallest, t.height > tp.height { tp = t }
        }
        let fullWidth = runs == nil ? tp.width : xAt(e.text.count)
        let pad = 2 * zoom
        // The editor grows to the right to show what is typed, as Excel's does.
        let w = max(r.width, min(size.width - r.left - 2, fullWidth + pad * 2 + 4))
        let box = Rect.fromLTWH(r.left, r.top, w, r.height)
        let p = Paint()
        p.style = .fill
        p.color = paper
        canvas.drawRect(box, p)
        let frame = Paint()
        frame.style = .stroke
        frame.strokeWidth = 2
        frame.color = accent
        canvas.drawRect(Rect.fromLTRB(box.left.rounded(), box.top.rounded(), box.right.rounded() - 1, box.bottom.rounded() - 1), frame)
        let ty = box.bottom - tp.height - 1
        let refs = FormulaHelp.references(e.text)
        canvas.save()
        canvas.clipRect(box.deflate(1))
        if let r = e.selection {
            let x0 = xAt(r.lowerBound), x1 = xAt(r.upperBound)
            p.color = accent.withAlpha(90)
            canvas.drawRect(Rect.fromLTWH(box.left + pad + x0, ty, x1 - x0, tp.height), p)
        }
        if let runs, let runStyles {
            var x = 0.0
            for (r, rs) in zip(runs, runStyles) {
                let piece = texts.painter(r.text, rs)
                _put(piece, Offset((box.left + pad + x).rounded(), (ty + tp.height - piece.height).rounded()), canvas)
                x += piece.width
            }
        } else if refs.isEmpty {
            if !text.isEmpty { _put(tp, Offset(box.left + pad, ty.rounded()), canvas) }
        } else {
            // Each reference in its own colour, the rest in the cell's ink.
            var at = 0
            func piece(_ a: Int, _ b: Int, _ color: Int64?) {
                guard b > a else { return }
                var st = style
                if let color { st.color = color }
                let x = a == 0 ? 0 : texts.painter(String(e.text[0 ..< a]), style).width
                _put(texts.painter(String(e.text[a ..< b]), st), Offset((box.left + pad + x).rounded(), ty.rounded()), canvas)
            }
            for r in refs { piece(at, r.range.lowerBound, nil); piece(r.range.lowerBound, r.range.upperBound, Int64(r.color)); at = r.range.upperBound }
            piece(at, e.text.count, nil)
        }
        // The input method's marked text, underlined.
        if let c = _composing, c.upperBound <= e.text.count, c.lowerBound < c.upperBound {
            let x0 = xAt(c.lowerBound), x1 = xAt(c.upperBound)
            p.color = ink
            canvas.drawRect(Rect.fromLTWH(box.left + pad + x0, ty + tp.height - 1, x1 - x0, 1), p)
        }
        // The caret.
        let before = xAt(min(e.caret, e.text.count))
        p.color = ink
        canvas.drawRect(Rect.fromLTWH((box.left + pad + before).rounded(), ty + 1, 1.5, max(1, tp.height - 2)), p)
        canvas.restore()
        if let g = columnGhost, g.count > e.text.count {
            var gs = style; gs.color = 0xFF8C8C8C
            let rest = String(g.dropFirst(e.text.count))
            _put(texts.painter(rest, gs), Offset((box.left + pad + fullWidth).rounded(), ty.rounded()), canvas)
        }
        _paintFormulaHelp(canvas, e, refs: refs, box: box, style: style, ink: ink, paper: paper, accent: accent, size: size)
        // A finger's handles: one knob on a caret, one at each end of a selection.
        if _touchEditing {
            p.color = accent
            for k in _editKnobs(e, box: box, pad: pad, style: style, bottom: ty + tp.height) {
                canvas.drawCircle(k, Self.knobRadius, p)
            }
        }
        // Where the caret is, for the input method's candidate window.
        if let ime = _ime, ime.isAttached, let rb = _box ?? (context?.findRenderObject() as? RenderBox) {
            ime.setCaretRect(Rect.fromLTWH(box.left + pad + before, ty, 1.5, tp.height),
                             editableSize: size, transform: TextInputChannel.windowTransform(of: rb))
        }
    }
}

// MARK: Formula help (X-CE-1)

extension SheetGridState {
    /// Alt+Down's list, under the cell being edited or the active one.
    fileprivate func _paintPickList(_ canvas: any Canvas, _ list: [String], ink: Color, paper: Color, accent: Color, size: Size) {
        let cell = edit?.cell ?? controller.active
        let r = rect(cell)
        var plain = _textStyle(controller.style(at: cell), color: nil, ink: ink)
        plain.color = 0xFF000000
        let painters = list.map { texts.painter($0, plain) }
        let rowH = (painters.first?.height ?? 14) + 4
        let w = max(r.width, (painters.map(\.width).max() ?? 40) + 16)
        let x = min(r.left, max(0, size.width - w - 2))
        let shown = min(list.count, 10)
        let list0 = Rect.fromLTWH(x, r.bottom + 1, w, rowH * Double(shown))
        let first = max(0, min(_pickIndex - shown + 1, list.count - shown))
        let fill = Paint(), line = Paint()
        fill.style = .fill; fill.color = paper
        canvas.drawRect(list0, fill)
        line.style = .stroke; line.strokeWidth = 1; line.color = Color(0xFF9E9E9E)
        canvas.drawRect(list0, line)
        for i in 0 ..< shown {
            let k = first + i
            let row = Rect.fromLTWH(x, list0.top + rowH * Double(i), w, rowH)
            var st = plain
            if k == _pickIndex { fill.color = accent; canvas.drawRect(row, fill); st.color = 0xFFFFFFFF }
            _put(texts.painter(list[k], st), Offset(x + 8, row.top + 2), canvas)
        }
    }
}

extension SheetGridState {
    fileprivate func _paintFormulaHelp(_ canvas: any Canvas, _ e: CellEdit, refs: [FormulaHelp.Reference], box: Rect,
                                       style: GridTextStyle, ink: Color, paper: Color, accent: Color, size: Size) {
        // A border on the grid round each reference, in the colour of its text.
        let sheetName = controller.sheet.name.lowercased()
        for r in refs where r.sheet == nil || r.sheet!.lowercased() == sheetName {
            let b = Paint()
            b.style = .stroke; b.strokeWidth = 2; b.color = Color(r.color)
            canvas.drawRect(rect(r.cells).deflate(1), b)
        }
        let fill = Paint(), line = Paint()
        fill.style = .fill
        line.style = .stroke; line.strokeWidth = 1; line.color = Color(0xFF9E9E9E)
        var below = box.bottom + 2
        // The names that continue what is typed.
        if let comp = completion {
            let idx = min(_completeIndex, comp.matches.count - 1)
            var plain = style; plain.family = OfficeFonts.drawn("Calibri")
            let painters = comp.matches.map { texts.painter($0, plain) }
            let rowH = (painters.first?.height ?? 14) + 4
            let w = (painters.map(\.width).max() ?? 40) + 16
            let x = min(box.left, max(0, size.width - w - 2))
            let list = Rect.fromLTWH(x, below, w, rowH * Double(painters.count))
            fill.color = paper; canvas.drawRect(list, fill); canvas.drawRect(list, line)
            for (i, tp) in painters.enumerated() {
                let row = Rect.fromLTWH(x, below + rowH * Double(i), w, rowH)
                if i == idx { fill.color = accent; canvas.drawRect(row, fill) }
                var st = plain; st.color = i == idx ? 0xFFFFFFFF : Int64(0xFF000000)
                _put(texts.painter(comp.matches[i], st), Offset(x + 8, row.top + 2), canvas)
                _ = tp
            }
            below = list.bottom + 2
        }
        // The arguments of the function the caret is in.
        if let h = FormulaHelp.hint(e.text, caret: e.caret) {
            var plain = style; plain.family = OfficeFonts.drawn("Calibri"); plain.color = 0xFF000000
            var bold = plain; bold.bold = true
            let head = h.name + "(", tail = ")"
            var parts: [(String, GridTextStyle)] = [(head, plain)]
            for (i, a) in h.signature.enumerated() {
                if i > 0 { parts.append((", ", plain)) }
                parts.append((a, i == h.index ? bold : plain))
            }
            parts.append((tail, plain))
            let painters = parts.map { texts.painter($0.0, $0.1) }
            let w = painters.map(\.width).reduce(0, +) + 12, hgt = (painters.first?.height ?? 14) + 6
            let x = min(box.left, max(0, size.width - w - 2))
            var y = box.top - hgt - 2
            if y < 0 { y = comp0Bottom(below, box) }
            let tip = Rect.fromLTWH(x, y, w, hgt)
            fill.color = Color(0xFFFFFFE1); canvas.drawRect(tip, fill); canvas.drawRect(tip, line)
            var px = x + 6
            for tp in painters { _put(tp, Offset(px, y + 3), canvas); px += tp.width }
        }
    }

    fileprivate func comp0Bottom(_ below: Double, _ box: Rect) -> Double { below }
}

// MARK: A finger in the cell editor

extension SheetGridState {
    static var knobRadius: Double { 7 }

    /// The open editor's box, text inset, style and the line's top and height.
    fileprivate struct EditorMetrics {
        var box: Rect
        var pad: Double
        var style: GridTextStyle
        var top: Double
        var height: Double
    }

    fileprivate func _editorMetrics(_ e: CellEdit) -> EditorMetrics {
        let r = rect(e.cell)
        let st = controller.style(at: e.cell)
        var style = _textStyle(st, color: nil, ink: Color(0xFF000000))
        if e.text.first == "=" { style.family = OfficeFonts.drawn("Calibri") }
        let text = String(e.text)
        let tp = texts.painter(text.isEmpty ? " " : text, style)
        let pad = 2 * zoom
        let w = max(r.width, min(size.width - r.left - 2, _textWidth(e, e.text.count, style) + pad * 2 + 4))
        let box = Rect.fromLTWH(r.left, r.top, w, r.height)
        return EditorMetrics(box: box, pad: pad, style: style, top: (box.bottom - tp.height - 1).rounded(), height: tp.height)
    }

    /// How far the first `upTo` characters of an edit reach: in a rich cell each run is measured in its own font, as the
    /// editor draws it (a click, a knob or the edit menu measured the whole text in the cell's font and, with mixed
    /// sizes, landed a character or more away from what was drawn).
    func _textWidth(_ e: CellEdit, _ upTo: Int, _ style: GridTextStyle) -> Double {
        guard upTo > 0 else { return 0 }
        let upTo = min(upTo, e.text.count)
        var e = e
        e.syncFormats()
        guard let runs = e.runs() else { return texts.painter(String(e.text[0 ..< upTo]), style).width }
        let st = controller.style(at: e.cell)
        var x = 0.0, at = 0
        for r in runs {
            let rs = _textStyle(r.applied(to: st), color: nil, ink: Color(0xFF000000))
            let n = r.text.count
            if at + n >= upTo { return x + texts.painter(String(r.text.prefix(upTo - at)), rs).width }
            x += texts.painter(r.text, rs).width; at += n
        }
        return x
    }

    /// The character boundary nearest `x` (grid coordinates).
    fileprivate func _editIndex(atX x: Double, _ m: EditorMetrics) -> Int {
        guard let e = edit, !e.text.isEmpty else { return 0 }
        let local = x - m.box.left - m.pad
        var lo = 0, hi = e.text.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if _textWidth(e, mid, m.style) < local { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(_textWidth(e, lo - 1, m.style) - local) < abs(_textWidth(e, lo, m.style) - local) { lo -= 1 }
        return lo
    }

    /// Knob centres: one at a caret, two (start, end) at a selection.
    /// A finger is placing the caret or dragging a handle in the open cell: the magnifier shows.
    var editLoupeShown: Bool {
        guard _touchEditing else { return false }
        switch _drag {
        case .editHandle?: return true
        case .editTouch(_, let moved, _)?: return moved
        default: return false
        }
    }

    /// The magnifier over a dragged caret or handle: the editor again, larger, in a circle above the cell (below it when
    /// the cell is at the top edge), centred on the caret, so the text under a fingertip can be read and aimed at.
    private func _paintEditLoupe(_ canvas: any Canvas, _ e: CellEdit, ink: Color, paper: Color, accent: Color, size: Size) {
        let m = _editorMetrics(e)
        let r = Self.loupeRadius, z = Self.loupeZoom
        let src = Offset(m.box.left + m.pad + _textWidth(e, e.caret, m.style), m.top + m.height / 2)
        let cx = min(max(src.dx, r + 4), max(r + 4, size.width - r - 4))
        var cy = m.box.top - r - 24
        if cy - r < 4 { cy = m.box.bottom + r + 60 }
        let circle = RRect(fromRectAndRadius: Rect.fromLTWH(cx - r, cy - r, r * 2, r * 2), Radius(circular: r))
        let shade = Paint()
        shade.style = .fill
        shade.color = Color(0x30000000)
        canvas.drawCircle(Offset(cx, cy + 2), r + 1, shade)
        canvas.save()
        canvas.clipRRect(circle)
        let back = Paint()
        back.style = .fill
        back.color = paper
        canvas.drawRect(Rect.fromLTWH(cx - r, cy - r, r * 2, r * 2), back)
        canvas.translate(cx, cy)
        canvas.scale(z, z)
        canvas.translate(-src.dx, -src.dy)
        _paintEditor(canvas, e, ink: ink, paper: paper, accent: accent, size: size)
        canvas.restore()
        let ring = Paint()
        ring.style = .stroke
        ring.strokeWidth = 1.5
        ring.color = accent
        canvas.drawCircle(Offset(cx, cy), r, ring)
    }

    static let loupeRadius = 52.0
    static let loupeZoom = 1.6

    fileprivate func _editKnobs(_ e: CellEdit, box: Rect, pad: Double, style: GridTextStyle, bottom: Double) -> [Offset] {
        let y = max(bottom, box.bottom - 2) + Self.knobRadius
        if let r = e.selection {
            return [Offset(box.left + pad + _textWidth(e, r.lowerBound, style), y),
                    Offset(box.left + pad + _textWidth(e, r.upperBound, style), y)]
        }
        return [Offset(box.left + pad + _textWidth(e, e.caret, style), y)]
    }

    /// A touch while a cell is open. True when it landed in the editor or on a
    /// knob (the grid's own handling is then skipped); false to fall through
    /// to committing and selecting what is under the finger.
    fileprivate func _touchEditDown(_ p: Offset) -> Bool {
        guard var e = edit, !pointing, _pointRef == nil else { return false }
        let m = _editorMetrics(e)
        if _touchEditing {
            let knobs = _editKnobs(e, box: m.box, pad: m.pad, style: m.style, bottom: m.top + m.height)
            for (i, k) in knobs.enumerated() where abs(p.dx - k.dx) <= 22 && abs(p.dy - k.dy) <= 22 {
                if let r = e.selection {
                    e.anchor = i == 0 ? r.upperBound : r.lowerBound
                    e.caret = i == 0 ? r.lowerBound : r.upperBound
                    edit = e
                }
                _dismissEditMenu()
                _drag = .editHandle
                return true
            }
        }
        guard m.box.contains(p) else { return false }
        let index = _editIndex(atX: p.dx, m)
        let before = e.caret
        e.caret = index
        e.anchor = nil
        edit = e
        _touchEditing = true
        _dismissEditMenu()
        _drag = .editTouch(index: index, moved: false, caretBefore: before)
        _w.onEditText(String(e.text))
        _ime?.sync()
        _repaint.notifyListeners()
        // A finger held still on the text selects the word under it.
        _editPress += 1
        let gen = _editPress
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, gen == self._editPress, case .editTouch(_, false, _)? = self._drag,
                  var ed = self.edit else { return }
            func word(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" }
            var lo = min(ed.caret, ed.text.count), hi = lo
            while lo > 0, word(ed.text[lo - 1]) { lo -= 1 }
            while hi < ed.text.count, word(ed.text[hi]) { hi += 1 }
            if lo == hi, ed.caret < ed.text.count { hi = ed.caret + 1 }
            if lo == hi, ed.caret > 0 { lo = ed.caret - 1 }
            guard lo < hi else { return }
            ed.anchor = lo
            ed.caret = hi
            self.edit = ed
            self._drag = .editTouch(index: lo, moved: true, caretBefore: hi)
            self._ime?.sync()
            self._repaint.notifyListeners()
            self._showEditMenu()
        }
        return true
    }

    fileprivate func _dismissEditMenu() {
        guard _editMenuUp else { return }
        _editMenuUp = false
        officeScene.editMenuDismissed?()
    }

    private func _editChanged() {
        guard let e = edit else { return }
        _w.onEditText(String(e.text))
        _ime?.sync()
        _repaint.notifyListeners()
    }

    /// The host's edit menu over the editor's selection or caret.
    fileprivate func _showEditMenu() {
        guard let show = officeScene.editMenuRequested, let e = edit,
              let rb = _box ?? (context?.findRenderObject() as? RenderBox) else { return }
        let m = _editorMetrics(e)
        let lo = e.selection?.lowerBound ?? e.caret, hi = e.selection?.upperBound ?? e.caret
        let x0 = m.box.left + m.pad + _textWidth(e, lo, m.style)
        let x1 = m.box.left + m.pad + _textWidth(e, hi, m.style)
        let o = rb.localToGlobal(Offset(x0, m.box.top))
        var items: [OfficeHost.EditMenuItem] = []
        if let r = e.selection {
            items.append(.init(title: "Cut", symbol: "scissors") { [weak self] in
                guard let self, var ed = self.edit, let r = ed.selection else { return }
                Clipboard.setData(ClipboardData(text: String(ed.text[r])))
                _ = ed.deleteSelection()
                self.edit = ed
                self._editChanged()
            })
            items.append(.init(title: "Copy", symbol: "doc.on.doc") { [weak self] in
                guard let self, let ed = self.edit, let r = ed.selection else { return }
                Clipboard.setData(ClipboardData(text: String(ed.text[r])))
            })
            _ = r
        } else if !e.text.isEmpty {
            items.append(.init(title: "Select", symbol: "character.cursor.ibeam") { [weak self] in
                guard let self, var ed = self.edit, !ed.text.isEmpty else { return }
                let i = min(ed.caret, ed.text.count - 1)
                func word(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" }
                var a = i, b = i + 1
                if word(ed.text[i]) {
                    while a > 0, word(ed.text[a - 1]) { a -= 1 }
                    while b < ed.text.count, word(ed.text[b]) { b += 1 }
                }
                ed.anchor = a
                ed.caret = b
                self.edit = ed
                self._editChanged()
                self._showEditMenu()
            })
        }
        items.append(.init(title: "Paste", symbol: "doc.on.clipboard") { [weak self] in
            Clipboard.getData(Clipboard.kTextPlain) { data in
                guard let self, let t = data?.text, !t.isEmpty else { return }
                DispatchQueue.main.async {
                    let one = t.replacingAll("\r\n", with: " ").replacingAll("\n", with: " ")
                    self._insert(one)
                }
            }
        })
        items.append(.init(title: "Select All", symbol: "selection.pin.in.out") { [weak self] in
            guard let self, var ed = self.edit else { return }
            ed.anchor = 0
            ed.caret = ed.text.count
            self.edit = ed
            self._editChanged()
            self._showEditMenu()
        })
        _editMenuUp = true
        show(o.dx, o.dy, max(x1 - x0, 2), m.box.height, items,
             e.selection.map { String(e.text[$0]) })
    }
}

private final class _GridPainter: CustomPainter {
    unowned let state: SheetGridState
    var fluent: FluentThemeData? = nil

    init(state: SheetGridState, repaint: any Listenable) {
        self.state = state
        super.init(repaint: repaint)
    }

    override func paint(_ canvas: any Canvas, _ size: Size) {
        state.paint(canvas, size, fluent: fluent)
    }

    override func shouldRepaint(_ oldDelegate: CustomPainter) -> Bool { true }
}

/// A cell's font, hashable, so laid-out text can be cached by it.
struct GridTextStyle: Hashable {
    /// The paragraph runs right to left (a cell's reading order: see `CellStyle.readingOrder`).
    var rtl = false
    var family: String
    var size: Double
    var bold = false
    var italic = false
    var underline = false
    /// Two underlines (Double, or Double Accounting), the second a gap of one line's thickness below the first.
    var doubleUnderline = false
    /// An accounting underline (single or double): drawn at the descent, across the cell for text.
    var accounting = false
    var strike = false
    /// The face's rule table (position, thickness, strike position, thickness, em) where the cell draws its own
    /// underline and strike (`_drawRules`), the named face's as Slides does; nil leaves them to the engine.
    var rule: [Double]? = nil
    var color: Int64
    /// On a page, the printer's dots in a unit of its layout; 0 on a
    /// screen. Excel prints a font a whole number of 600-dpi dots an em
    /// (Calibri 11 at 11.04 pt, 92 dots; Arial and Times 10 at 9.96, 83)
    /// and each character a whole number of dots on from the last: Lucida
    /// Sans Typewriter 10 steps 50 dots, its 0.6 em of 83 being 49.8, and
    /// Verdana's digits 53 (52.77). `_TextCache` sets each character so.
    var dots = 0.0
    /// The face whose hinted widths it is set to (`SheetHinting`), where
    /// what draws it has that face's advances; "" for none.
    var hint = ""
    /// The face (lower case) whose GDI advances at the print's whole em (`GdiAdvances`) set each
    /// character it lists, as Excel's print does; "" for none.
    var gdi = ""
    /// The face whose own widths it is set to, where Excel's face has none
    /// in the stand-in that draws it ("aptos narrow", lower case); "" for none.
    var own = ""
    /// Whether Excel draws this cell's Arabic letters in Arial (its face is Arial, or one Excel lacks): at Arial's advances.
    var arabicArial = false
    /// Whether the print draws this cell's Myanmar letters in Myanmar Text (Excel links to it from any face): at its advances.
    var myanmar = false
    /// Likewise Kannada (Nirmala UI): at the cluster advances read from Excel's print.
    var kannada = false
    /// The screen's pixels an em, where the text is fitted as Excel's
    /// screen does: each character a whole pixel wide; 0 for none.
    var screen = 0.0
    /// The screen's pixels an em of it (the font size rounded), where `screen` is a pixel.
    var screenEm = 0.0

    /// The underline rules of a line whose glyphs stand on `glyph` (Excel's, the underline lab, Calibri 11
    /// and 20): a single at the face's post-table place; a double's first rule one rule-width over it and a
    /// clear gap of one rule between; an accounting rule at the face's descent under the baseline (3.0 and
    /// 5.4 pt), across `span` (the cell's text room, for text) or else under the text (a number).
    static func underlineRects(_ s: GridTextStyle, glyph: Double, descent: Double, left: Double, width: Double, span: (Double, Double)?) -> [Rect] {
        guard let m = s.rule else { return [] }
        let t = m[1] * s.size
        let y = s.accounting ? glyph + descent : glyph - m[0] * s.size - (s.doubleUnderline ? t : 0)
        let x0 = s.accounting ? (span?.0 ?? left) : left
        let w = s.accounting ? (span.map { $0.1 - $0.0 } ?? width) : width
        var out = [Rect.fromLTWH(x0, y, w, t)]
        if s.doubleUnderline { out.append(Rect.fromLTWH(x0, y + 2 * t, w, t)) }
        return out
    }

    var flutter: Flutter.TextStyle {
        var decorations: [TextDecoration] = []
        if rule == nil, underline { decorations.append(.underline) }
        if rule == nil, strike { decorations.append(.lineThrough) }
        // Unkerned, as Excel sets a cell: kerned, Calibri's "UPDATE" fit
        // a line of CVLKRA's Remarks column that Excel's (36.3 pt, the
        // column less 3) is 0.3 pt too narrow for, and wraps as "UPDAT".
        // And letter by letter: Excel draws no ligature, where Carlito
        // joined lo-forum-mso-de-104083's "Werkauftrag" at "ft" and
        // "Position" at "ti".
        return Flutter.TextStyle(color: Color(color), fontSize: size,
                                 fontWeight: bold ? .bold : .normal, fontStyle: italic ? .italic : .normal,
                                 fontFeatures: [FontFeature("kern", 0), FontFeature("liga", 0), FontFeature("clig", 0)],
                                 decoration: decorations.isEmpty ? TextDecoration.none : TextDecoration.combine(decorations),
                                 decorationStyle: rule == nil && underline && doubleUnderline ? .double : nil,
                                 fontFamily: family, fontFamilyFallback: RichTextTheme.glyphFallback)
    }
}

/// A cell's paragraph direction: its reading order, or with "context" (0) the first strong letter of its text.
func _cellIsRTL(_ st: CellStyle, _ text: String) -> Bool {
    if st.readingOrder != 0 { return st.readingOrder == 2 }
    for u in text.unicodeScalars {
        let v = u.value
        if (0x590 ... 0x8FF).contains(v) || (0xFB1D ... 0xFDFF).contains(v) || (0xFE70 ... 0xFEFF).contains(v) { return true }
        if u.properties.isAlphabetic { return false }
    }
    return false
}

/// Laid-out text for the grid, kept across frames: a screen of cells
/// repaints on every scroll, and laying out the same strings again each
/// time is most of the cost. Evicted wholesale when it grows large.
final class _TextCache {
    private struct Key: Hashable {
        let text: String
        let style: GridTextStyle
        let width: Int   // the wrap width in whole pixels; -1 for none
        let align: TextAlign
        let spreadLast: Bool
    }
    private var _cache: [Key: TextPainter] = [:]

    /// `align` matters only to wrapped text: it is how its lines sit
    /// against each other inside the paragraph.
    func painter(_ text: String, _ style: GridTextStyle, maxWidth: Double = .infinity, align: TextAlign = .left, spreadLast: Bool = false) -> TextPainter {
        let k = Key(text: text, style: style, width: maxWidth.isFinite ? Int(maxWidth) : -1, align: align, spreadLast: spreadLast)
        if let tp = _cache[k] { return tp }
        // Evict without dispose(): a caller still holds painters it took a moment
        // ago (a wide number's ### re-lays out after fetching its first one), and
        // a disposed painter traps on .width.
        if _cache.count > 4000 { _cache.removeAll(); _widths.removeAll() }
        let lines = maxWidth.isFinite ? _breakLines(NumberFormat.unpad(text), style, maxWidth) : text
        var span = _span(lines, style)
        // Justified: each line but the last is spread to the full width by its spaces, as Excel prints it.
        if align == .justify, maxWidth.isFinite, !lines.contains(NumberFormat.padMark) {
            let rows = lines.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let space = _measure("a a", style) - _measure("aa", style)
            let own = _spaces(lines, style)
            let ends = spreadLast ? Set<Int>() : _paragraphEnds(text, style, maxWidth)
            var kids: [InlineSpan] = []
            for (i, row) in rows.enumerated() {
                let gaps = row.reduce(0) { $0 + ($1 == " " ? 1 : 0) }
                let last = (i == rows.count - 1 && !spreadLast) || (maxWidth.isFinite && !spreadLast && ends.contains(i))
                // (The line as it is set: the sum of its letters' advances when they are set one by one.)
                let natural = own ? row.reduce(0.0) { $0 + _advance($1, $1 == " " ? space : _measure(String($1), style), style) } : _measure(row, style)
                let extra = !last && gaps > 0 && row.last != " " ? max(0, maxWidth - natural) / Double(gaps) : 0
                if own {
                    let cs = Array(row)
                    for (j, ch) in cs.enumerated() {
                        let nat = ch == " " ? space : _measure(String(ch), style)
                        // (The spread rides on the letter before each space: the engine ignores a space's own spacing.)
                        let a = _advance(ch, nat, style) + (j + 1 < cs.count && cs[j + 1] == " " ? extra : 0)
                        kids.append(TextSpan(text: String(ch), style: a == nat ? style.flutter : style.flutter.copyWith(letterSpacing: a - nat)))
                    }
                } else {
                    kids.append(TextSpan(text: row, style: extra > 0 ? style.flutter.copyWith(wordSpacing: extra) : style.flutter))
                }
                if i < rows.count - 1 { kids.append(TextSpan(text: "\n", style: style.flutter)) }
            }
            span = TextSpan(children: kids)
        }
        let tp = TextPainter(text: span, textAlign: align == .justify ? .left : align, textDirection: style.rtl ? .rtl : .ltr)
        tp.layout(minWidth: 0, maxWidth: style.screen > 0 || spreadLast ? .infinity : maxWidth)
        _cache[k] = tp
        return tp
    }

    /// A wrapped rich string's lines, broken as the run that holds most of it sets them: each line as runs of text, each in its
    /// own font (Excel wraps the whole string at once, so a bold heading in a plain paragraph is wrapped by the paragraph's face).
    func richLines(_ text: String, runs: [(text: String, style: GridTextStyle)], maxWidth: Double) -> [[(String, GridTextStyle)]] {
        var main = 0
        for (i, r) in runs.enumerated() where r.text.count > runs[main].text.count { main = i }
        var which: [Int] = []
        for (i, r) in runs.enumerated() { which += Array(repeating: i, count: r.text.count) }
        let plain = NumberFormat.unpad(text)
        let lines = _breakLines(plain, runs[main].style, maxWidth, runs: plain.count == which.count ? which.map { ($0, runs[$0].style) } : nil)
        let orig = Array(text)
        var p = 0, cur = 0
        var out: [[(String, Int)]] = [[]]
        func put(_ c: Character, _ k: Int) {
            if let l = out[out.count - 1].last, l.1 == k { out[out.count - 1][out[out.count - 1].count - 1].0.append(c) } else { out[out.count - 1].append((String(c), k)) }
        }
        for c in lines {
            if c == "\n" {
                if p < orig.count, orig[p] == "\n" || orig[p] == " " { cur = which[p]; p += 1 }
                out.append([])
            } else {
                while p < orig.count, orig[p] == " ", c != " " { p += 1 }
                if p < orig.count { cur = which[p]; p += 1 }
                put(c, cur)
            }
        }
        return out.map { $0.map { ($0.0, runs[$0.1].style) } }
    }

    /// One line of runs, set.
    func richLine(_ pieces: [(String, GridTextStyle)], align: TextAlign, maxWidth: Double) -> TextPainter {
        let first = pieces.first?.1
        let tp = TextPainter(text: TextSpan(children: pieces.map { _span($0.0, $0.1) }),
                             textAlign: align == .justify ? .left : align, textDirection: first?.rtl == true ? .rtl : .ltr)
        tp.layout(minWidth: 0, maxWidth: first?.screen ?? 0 > 0 ? .infinity : maxWidth)
        return tp
    }

    /// The text as one span, or as runs where a format pads it (`_x`, as
    /// `NumberFormat` marks it): each pad a space spaced out to x's width,
    /// blank on the page and nothing in its text but the space.
    private func _span(_ text: String, _ style: GridTextStyle) -> TextSpan {
        guard text.contains(NumberFormat.padMark) else {
            if let arabic = _arabicSpans(text, style) { return TextSpan(children: arabic) }
            return _spaces(text, style) ? TextSpan(children: _spaced(text, style)) : TextSpan(text: text, style: style.flutter)
        }
        // (A lone space measures as its advance only between letters.)
        let space = _measure("a a", style) - _measure("aa", style)
        var spans: [InlineSpan] = [], run = "", padding = false
        for ch in text {
            if padding {
                if !run.isEmpty { spans += _spaced(run, style); run = "" }
                spans.append(TextSpan(text: " ", style: style.flutter.copyWith(letterSpacing: _width(String(ch), style) - space)))
                padding = false
            } else if ch == NumberFormat.padMark {
                padding = true
            } else {
                run.append(ch)
            }
        }
        if !run.isEmpty { spans += _spaced(run, style) }
        return TextSpan(children: spans)
    }

    /// The face's own widths, where its stand-in has other ones: Verdana's,
    /// drawn in DejaVu Sans (a few per cent wider in its letters, narrower
    /// in its space — the format tests' lines ran past Excel's), in ems.
    private static let _eastAsianTables: [String: [UInt32: Double]] = [
        "ms pmincho": SlideEastAsianWidths.parse(SlideEastAsianWidths.msPMincho.regular.other),
        "ms pgothic": SlideEastAsianWidths.parse(SlideEastAsianWidths.msPGothic.regular.other)]
    private func _own(_ ch: Character, _ style: GridTextStyle) -> Double? {
        // A Hangul syllable is a whole em in Excel's Malgun Gothic and Dotum (style-alternate-content's
        // four-syllable "전화번호" at 11pt is 44.2 pt); the stand-in that draws it sets it 0.92.
        if ch.unicodeScalars.count == 1, let h = ch.unicodeScalars.first?.value, (0xAC00 ... 0xD7A3).contains(h) { return 1.0 }
        // MS PMincho and MS PGothic are proportional in Excel's print (full-width brackets half an em, "１" 0.62), as
        // their measured tables have them; the stand-in sets every ideograph-block character a whole em.
        if style.own == "ms pmincho" || style.own == "ms pgothic", ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value {
            if v < 0x80 {
                // (Latin letters keep their stand-in widths; the figures and their marks take the face's own, by which a number's fit in its cell is judged.)
                guard (v >= 0x30 && v <= 0x39) || "(),.-+%/: ".unicodeScalars.contains(where: { $0.value == v }) else { return nil }
                let t = style.own == "ms pmincho" ? SlideEastAsianWidths.msPMincho.regular.ascii : SlideEastAsianWidths.msPGothic.regular.ascii
                return t.indices.contains(Int(v) - 32) ? t[Int(v) - 32] : nil
            }
            return Self._eastAsianTables[style.own]?[v]
        }
        if style.own == "aptos narrow", ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value, v >= 0x20, v <= 0x7E {
            return (style.bold ? OfficeFonts.aptosNarrowBoldAdvances : OfficeFonts.aptosNarrowAdvances)[Int(v - 0x20)]
        }
        // Arial Narrow has no free clone: the sans stand-in draws it, set at Arial Narrow's own advances (the Word tables).
        if style.own == "arial narrow", ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value, v >= 0x20, v <= 0x7E {
            return (style.bold ? OfficeFonts.arialNarrowBoldAdvances : OfficeFonts.arialNarrowAdvances)[Int(v - 0x20)]
        }
        if OfficeFonts.tabledNames.contains(style.own), ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value,
           let face = OfficeFonts.tabledFaceCached(style.own) {
            // (Word's table for the face, as its print set it: bold, italic and bold italic its own.)
            let table = style.italic ? (style.bold ? (face.boldItalicAdvances ?? face.italicAdvances) : face.italicAdvances) : nil
            let t = table ?? (style.bold ? face.boldAdvances : face.advances)
            if v >= 0x20, v <= 0x7E, let t, t.count > Int(v - 0x20) { return t[Int(v - 0x20)] }
            return (style.bold ? face.boldOtherAdvances ?? face.otherAdvances : face.otherAdvances)?[v]
        }
        guard style.family == OfficeFonts.verdana, ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value else { return nil }
        if v >= 0x20, v <= 0x7E { return (style.bold ? OfficeFonts.verdanaBoldAdvances : OfficeFonts.verdanaAdvances)[Int(v - 0x20)] }
        return (style.bold ? OfficeFonts.verdanaBoldOtherAdvances : OfficeFonts.verdanaOtherAdvances)[v]
    }
    /// Whether `run` is set character by character: in a face with its
    /// own widths, or on a page (`GridTextStyle.dots`) — save where its
    /// script joins or stacks its letters, which only the whole run shapes.
    private func _spaces(_ run: String, _ style: GridTextStyle) -> Bool {
        guard style.family == OfficeFonts.verdana || style.own == "aptos narrow" || style.own == "arial narrow" || OfficeFonts.tabledNames.contains(style.own) || style.own == "ms pmincho" || style.own == "ms pgothic" || style.dots > 0 else { return false }
        return !run.unicodeScalars.contains { v in
            let x = v.value
            return (0x0300 ... 0x036F).contains(x) || (0x0590 ... 0x0DFF).contains(x) || (0x0E00 ... 0x0FFF).contains(x)
                || (0x1000 ... 0x109F).contains(x) || (0x1780 ... 0x17FF).contains(x) || (0x200C ... 0x200F).contains(x)
                || (0xFB1D ... 0xFDFF).contains(x) || (0xFE70 ... 0xFEFF).contains(x)
        }
    }

    /// One character's advance as set: its face's own, or the stand-in's
    /// (`natural`); on a page, at the font's whole dots an em, to the
    /// whole dot, or its face's hinted width there.
    private func _advance(_ ch: Character, _ natural: Double, _ style: GridTextStyle) -> Double {
        let a = _own(ch, style).map { $0 * style.size } ?? natural
        guard style.dots > 0, style.size > 0 else { return a }
        // (A font of exactly half a dot goes to the even dot: Calibri 11
        // at 66 % is 60.5 dots and Excel's print sets it in 60 — 7.2 pt,
        // digits 3.60 — where 61 put CVLKRA-KYC's "01/01/2" in a line of
        // 36 pt it breaks.)
        let exact = (style.size * style.dots * 1e6).rounded() / 1e6
        let em = exact.rounded(.toNearestOrEven)
        if !style.gdi.isEmpty, ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value,
           let g = GdiAdvances.advance(style.gdi, bold: style.bold, em: Int(em), v) {
            return Double(g) / style.dots
        }
        let hinted = style.hint.isEmpty ? 0 : SheetHinting.departure(style.hint, em: Int(em), ch)
        return ((a / style.size * em).rounded() + Double(hinted)) / style.dots
    }

    /// A run as spans, each character spaced out (or in) to its advance.
    private func _spaced(_ run: String, _ style: GridTextStyle) -> [InlineSpan] {
        guard _spaces(run, style) else { return [TextSpan(text: run, style: style.flutter)] }
        // (A lone space measures as its advance only between letters.)
        let space = _measure("a a", style) - _measure("aa", style)
        return run.map { ch -> InlineSpan in
            let natural = ch == " " ? space : _measure(String(ch), style)
            let a = _advance(ch, natural, style)
            return TextSpan(text: String(ch), style: a == natural ? style.flutter : style.flutter.copyWith(letterSpacing: a - natural))
        }
    }

    /// The indices of the lines `_breakLines` makes that end a paragraph (the cell text's own line breaks): a justified cell leaves these unspread.
    func _paragraphEnds(_ text: String, _ style: GridTextStyle, _ maxWidth: Double) -> Set<Int> {
        var ends = Set<Int>(), n = 0
        for par in NumberFormat.unpad(text).split(separator: "\n", omittingEmptySubsequences: false) {
            n += _breakLines(String(par), style, maxWidth).split(separator: "\n", omittingEmptySubsequences: false).count
            ends.insert(n - 1)
        }
        return ends
    }

    /// Wrapped text broken where Excel breaks it: a word that does not
    /// fit goes to the next line whole, and only a word longer than a
    /// line is cut, at the last character that fits, its rest going on
    /// the next line with what follows ("updatin" / "g the"). Left to
    /// the paragraph, a long word was cut wherever the line it met
    /// stopped — "are upd" / "ating" — and CVLKRA's narrow Remarks
    /// column wrapped to other lines and other heights than Excel's.
    func _breakLines(_ text: String, _ style: GridTextStyle, _ maxWidth: Double, runs: [(Int, GridTextStyle)]? = nil) -> String {
        // (A rich string's pieces are measured each in its own run's font: `runs` holds, per character of `text`, its run's style.)
        func W(_ s: Substring) -> Double {
            guard let runs, runs.count == text.count, !s.isEmpty else { return _width(String(s), style) }
            var at = text.distance(from: text.startIndex, to: s.startIndex)
            var total = 0.0, cur = ""
            var st = runs[at]
            for c in s {
                if runs[at].0 != st.0 { total += _width(cur, st.1); cur = ""; st = runs[at] }
                cur.append(c); at += 1
            }
            return total + _width(cur, st.1)
        }
        func sepW(_ piece: Substring) -> Double {
            guard let runs, runs.count == text.count else { return _width(" ", style) }
            let at = text.distance(from: text.startIndex, to: piece.startIndex)
            return _width(" ", runs[max(0, at - 1)].1)
        }
        var out: [String] = []
        // (On the grid of whole dots or pixels the widths are whole counts times the unit: compare the counts, so a line exactly
        // the room is not lost to a float tie. CVLKRA-KYC's "same as" is 198 dots in a room of 198, as Excel sets it on one line.)
        func le(_ a: Double, _ b: Double) -> Bool { style.screen > 0 ? (a / style.screen).rounded() <= (b / style.screen).rounded() : a <= b }
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            // The places a line may end: at a space, and after a hyphen
            // ("Non-" / "Individual").
            var pieces: [(sep: String, text: Substring)] = []
            for (i, word) in paragraph.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
                var rest = word, first = true
                repeat {
                    var end = rest.endIndex
                    if let h = rest.firstIndex(of: "-"), rest.index(after: h) < rest.endIndex { end = rest.index(after: h) }
                    pieces.append((first && i > 0 ? " " : "", rest[..<end]))
                    rest = rest[end...]; first = false
                } while !rest.isEmpty
            }
            var line = "", lineWidth = 0.0
            // A hyphen a line ends on hangs past the room: the piece fits when
            // everything before its hyphen does (52716's "holz@zv.uni-").
            func hangFits(_ text: String, _ used: Double) -> Bool {
                guard text.hasSuffix("-"), text.count > 1 else { return false }
                return le(used + _width(String(text.dropLast()), style), maxWidth)
            }
            // (Spaces where a line breaks are not carried to the next: chart-
            // tdf159450's "Lion …… dd …… XYZ" starts its second line at XYZ.)
            var broken = false
            for (k, piece) in pieces.enumerated() {
                if broken && line.isEmpty {
                    if piece.text.isEmpty { continue }
                } else if k > 0 {
                    let w = (piece.sep.isEmpty ? 0 : sepW(piece.text)) + W(piece.text)
                    if le(lineWidth + w, maxWidth) || hangFits(piece.sep + piece.text, lineWidth) { line += piece.sep + piece.text; lineWidth += w; continue }
                    if !line.isEmpty { out.append(line) }
                    line = ""; lineWidth = 0; broken = true
                    if piece.text.isEmpty { continue }
                }
                var rest = piece.text
                while !rest.isEmpty {
                    let w = W(rest)
                    if le(lineWidth + w, maxWidth) || hangFits(String(rest), lineWidth) { line += rest; lineWidth += w; break }
                    if !line.isEmpty { out.append(line); line = ""; lineWidth = 0; continue }
                    // Longer than a line: as many characters as fit, one at least.
                    var cut = rest.index(after: rest.startIndex)
                    while cut < rest.endIndex {
                        let next = rest.index(after: cut)
                        // (A hyphen the line ends on hangs past the room as a
                        // trailing space does: 52716's "ders@rz.uni-" is 153.7
                        // of the screen's 151 px and stands on one line in
                        // Excel's print, where "christian.and" at 154.5 does not.)
                        if !le(W(rest[..<next]), maxWidth),
                           !(rest[cut] == "-" && le(_width(String(rest[..<cut]), style), maxWidth)) { break }
                        cut = next
                    }
                    out.append(String(rest[..<cut])); rest = rest[cut...]
                }
            }
            out.append(line)
        }
        // (A line break at the end makes no line: lo-tdf118668's
        // "41.49618,52.892124⏎" stands at the foot of its cell in Excel's
        // print, where an empty last line held it a line up.)
        while out.count > 1, out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    private var _widths: [Key: Double] = [:]
    /// The width `s` is set to: each character's advance, where it is
    /// set character by character.
    private func _width(_ s: String, _ style: GridTextStyle) -> Double {
        if style.screen > 0 {
            // (Screen fit: each character a whole pixel of the 192-dpi screen,
            // `screen` the layout units of one.)
            if let parts = _arabicParts(s, style) {
                // (An Arabic word is one shaped width, not its letters' isolated forms: a whole pixel count of its own.)
                return parts.reduce(0) { $0 + ($1.ems.map { ($0 * style.screenEm).rounded() * style.screen } ?? _width($1.text, { var p = style; p.arabicArial = false; p.myanmar = false; p.kannada = false; return p }())) }
            }
            var plain = style; plain.screen = 0
            let space = s.containsSubstring(" ") ? _measure("a a", plain) - _measure("aa", plain) : 0
            // (Arial Narrow has no clone: its own advances, as the page sets it, not the stand-in's wider ones.)
            let narrow = style.own == "arial narrow"
            return s.reduce(0) { sum, ch in
                if !style.gdi.isEmpty, ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value,
                   let g = GdiAdvances.advance(style.gdi, bold: style.bold, em: Int(style.screenEm), v) { return sum + Double(g) * style.screen }
                return sum + ((ch == " " ? space : (narrow ? _own(ch, plain).map { $0 * style.size } : nil) ?? _measure(String(ch), plain)) / style.size * style.screenEm).rounded() * style.screen
            }
        }
        if let parts = _arabicParts(s, style) {
            var plain = style; plain.arabicArial = false; plain.myanmar = false; plain.kannada = false
            return parts.reduce(0) { $0 + ($1.ems.map { $0 * style.size } ?? _width($1.text, plain)) }
        }
        guard _spaces(s, style) else { return _measure(s, style) }
        let space = s.containsSubstring(" ") ? _measure("a a", style) - _measure("aa", style) : 0
        return s.reduce(0) { $0 + _advance($1, $1 == " " ? space : _measure(String($1), style), style) }
    }

    /// A text split into its stretches of Arabic-script letters (with their width in Arial's own advances, ems) and the rest, where
    /// the style is one Excel draws in Arial (`GridTextStyle.arabicArial`); nil where there is no Arabic letter to set so. A joined
    /// word is wider in the stand-in's Arabic (DejaVu) than in Arial's.
    private func _arabicParts(_ s: String, _ style: GridTextStyle) -> [(text: String, ems: Double?)]? {
        func isMy(_ v: UInt32) -> Bool { v >= 0x1000 && v <= 0x109F }
        let arab = style.arabicArial && s.unicodeScalars.contains(where: { ArabicRunWidth.isArabic($0.value) })
        let my = style.myanmar && s.unicodeScalars.contains(where: { isMy($0.value) })
        let kn = style.kannada && s.unicodeScalars.contains(where: { IndicAdvances.isIndic($0.value) })
        guard arab || my || kn else { return nil }
        let table = style.bold ? WindowsArabicAdvances.arialBold : WindowsArabicAdvances.arial
        let myTable = style.bold ? MyanmarAdvances.bold : MyanmarAdvances.regular
        var parts: [(text: String, ems: Double?)] = []
        var run = "", other = "", runKind = 0
        func close() {
            guard !run.isEmpty else { return }
            let sc = run.unicodeScalars.map { $0.value }
            let ems: Double?
            switch runKind {
            case 1: ems = sc.allSatisfy { myTable[$0] != nil } ? sc.reduce(0.0) { $0 + (myTable[$1] ?? 0) } : nil
            case 2: ems = IndicAdvances.ems(run, bold: style.bold)
            default: ems = ArabicRunWidth.ems(sc, advances: table)
            }
            parts.append((run, ems)); run = ""
        }
        for ch in s {
            let a = arab && ch.unicodeScalars.allSatisfy { ArabicRunWidth.isArabic($0.value) && $0.value != 0x200C }
            let m = my && ch.unicodeScalars.allSatisfy { isMy($0.value) }
            let k = kn && ch.unicodeScalars.allSatisfy { IndicAdvances.isIndic($0.value) }
            if a || m || k {
                if !other.isEmpty { parts.append((other, nil)); other = "" }
                let kind = k ? 2 : (m ? 1 : 0)
                if !run.isEmpty && runKind != kind { close() }
                runKind = kind
                run.append(ch)
            } else {
                close(); other.append(ch)
            }
        }
        close()
        if !other.isEmpty { parts.append((other, nil)) }
        return parts
    }

    /// The spans of such a text: each Arabic word stretched or squeezed (a horizontal scale of its glyphs) to Arial's width of it.
    private func _arabicSpans(_ s: String, _ style: GridTextStyle) -> [InlineSpan]? {
        guard let parts = _arabicParts(s, style) else { return nil }
        var plain = style; plain.arabicArial = false; plain.myanmar = false; plain.kannada = false
        var spans: [InlineSpan] = []
        for p in parts {
            if let ems = p.ems {
                let have = _measure(p.text, plain)
                spans.append(TextSpan(text: p.text, style: have > 0.01 ? plain.flutter.copyWith(scaleX: ems * style.size / have) : plain.flutter))
            } else {
                spans += _spaced(p.text, plain)
            }
        }
        return spans
    }
    /// The stand-in's own width of `s`.
    private func _measure(_ s: String, _ style: GridTextStyle) -> Double {
        let k = Key(text: s, style: style, width: -1, align: .left, spreadLast: false)
        if let w = _widths[k] { return w }
        if _widths.count > 20000 { _widths.removeAll() }
        let tp = TextPainter(text: TextSpan(text: s, style: style.flutter), textDirection: .ltr)
        tp.layout()
        let w = tp.width
        tp.dispose()
        _widths[k] = w
        return w
    }

    func clear() {
        for tp in _cache.values { tp.dispose() }
        _cache.removeAll()
        _widths.removeAll()
    }
}
