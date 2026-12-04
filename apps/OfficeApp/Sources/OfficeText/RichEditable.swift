// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// RichEditable: the editing widget. A Listener over a CustomPaint whose
// painter repaints on a Listenable, so a keystroke goes controller →
// layout (one paragraph) → repaint, with no widget rebuild in between.
// Scrolling is the widget's own (`scrollY` + wheel), as the Text Editor and
// TerminalView do it: a Scrollable would repaint through a layer offset and
// never re-invoke the painter, so visible-range culling could not follow it.
//
// Keyboard input comes as raw KeyData through a FocusNode and is normalised
// by KeyChordTracker, so the same chords work on the DRM shell (keysyms)
// and every windowed host (Flutter ids). Timers use DispatchQueue with a
// generation token — Foundation.Timer never fires on the DRM embedder.

import Flutter
import FlutterSwiftBridge
import Foundation

public final class RichEditable: StatefulWidget {
    public let controller: RichDocumentController
    public let theme: RichTextTheme
    /// Space around the content column, in logical pixels.
    public let padding: EdgeInsets
    public let focusNode: FocusNode?
    public let autofocus: Bool
    public let backgroundColor: Color?
    /// The shape being typed into: its own frame is drawn by the editor over it, so the page leaves its frame out.
    public let hiddenFrameID: String?
    /// Zoom, 1.0 = 100%.
    public let zoom: Double
    /// Paginate onto paper of this size; nil is a continuous column.
    public let pageSetup: PageSetup?
    /// Paper colour in paged mode.
    public let pageColor: Color
    /// Called after each paint with the caret rectangle in the widget's
    /// coordinates (nil when unfocused) — the IME candidate-panel anchor.
    public let onCaretRect: ((Rect?) -> Void)?
    /// Called after a paint whenever (caret page, page count) changed —
    /// 1-based, for a status bar.
    public let onPageInfo: ((Int, Int) -> Void)?
    /// Called once the first layout is complete (after each load, in the slices the opening is laid out in): the
    /// layout, for what needs the finished pages (a site's contents with page numbers) and is not worth a layout of
    /// its own.
    public let onLaidOut: ((RichLayout) -> Void)?
    /// Consulted before the editor's own chords for every key-down with
    /// the platform's accelerator held; return true to claim it (an app's
    /// ⌘S, ⌘O, ⌘F). Also sees Escape.
    public let onShortcut: ((KeyData, KeyModifiers) -> Bool)?
    /// Slides' border pen and eraser: when set, a mouse press (and a drag) near a table cell's edge calls it with the cell
    /// (table, row, column) and the side, instead of placing the caret.
    public let onCellEdge: ((String, Int, Int, CellSide) -> Void)?
    /// True when a pen stroke starts, false when it ends (so the host can make the whole stroke one undo step).
    public let onCellEdgeStroke: ((Bool) -> Void)?
    /// Writer's Draw Table: when set, a drag calls it with the cell it began in (nil outside a table) and the drag's
    /// size in flow pixels, instead of selecting.
    public let onDrawTable: ((DrawCell?, Double, Double) -> Void)?
    /// The link under the pointer, or nil as it leaves one — for a status bar.
    public let onLinkHover: ((String?) -> Void)?
    /// ⌘-click on a link. Nil opens it through the host.
    public let onLinkActivate: ((String) -> Void)?
    /// Reading, a finger tapped a picture (not a link): the published reader opens it full-screen. Touch only.
    public let onPictureActivate: ((ImageAttachment) -> Void)?
    /// Whether ⌘ (Ctrl off the Mac) is held where this editor's own keys cannot see it: a slide's text that is not open for
    /// typing yet, whose ⌘-click still follows a link (PowerPoint's).
    public let linkChordHeld: (() -> Bool)?
    /// A click in a note on the page, or a double-click on a note's mark: the note and its box in window coordinates.
    public let onNoteActivate: ((NoteReference, Rect) -> Void)?
    /// A click on a comment's balloon in the markup area: the comment's id and the balloon in window coordinates.
    public let onCommentActivate: ((String, Rect) -> Void)?
    /// A pointer selection gesture ended (click, drag, double or triple click)
    /// — when Word's Format Painter applies (a bare click may leave no selection).
    public let onSelectionGestureEnd: (() -> Void)?
    /// A double-click in a page's header or footer band (edit that part in the strip).
    public let onHeaderFooterEdit: ((KeptHeaderFooter.Kind) -> Void)?
    /// Checks paragraphs as they are shown and underlines misspellings.
    public let spellChecker: RichSpellChecker?
    /// A right click, with the pointer's position in global coordinates.
    /// The caret has moved there unless the click was inside the selection.
    public let onContextMenu: ((Offset) -> Void)?
    /// A click on a drop-down (legacy field, list or combo box control): its paragraph, the drop-down, and the global
    /// point under its left end where its list opens. Without it a click there places the caret.
    public let onDropDown: ((Int, RichDropDown, Offset) -> Void)?
    /// A finger's selection or caret wants the system edit menu: the rect to
    /// point at in global coordinates, or nil to take the menu away.
    public let onTouchMenu: ((Rect?) -> Void)?
    /// The Paste Options button after a paste was clicked, or Ctrl was tapped alone while it shows: the host
    /// opens its menu at this global point (the button's bottom left). Nil draws no button.
    public let onPasteOptions: ((Offset) -> Void)?
    /// False pins the text at the top and draws no scroll thumb: a slide's
    /// text box, whose text overflows its frame rather than scrolling.
    public let scrolls: Bool
    /// Two fingers pinched or spread: the factor to multiply the zoom by (the host changes `zoom`; the view keeps the
    /// point between the fingers where it was). Nil: a pinch does nothing. Touch only.
    public let onPinch: ((Double) -> Void)?
    /// Ctrl or Cmd held while the wheel turns: the vertical delta (the page does not scroll). Nil: the wheel scrolls as ever.
    public let onWheelZoom: ((Double) -> Void)?
    /// The page's horizontal scroll changed (a page wider than the view, zoomed in): where it is now, in pixels.
    /// The reader scrolled: how far down the view now is (reported after the frame, like `onScrollX`).
    public let onScrollY: ((Double) -> Void)?
    public let onScrollX: ((Double) -> Void)?
    /// A click (no drag) on a selected plain text box: its paragraph index, inline id and drawn rect in this widget's coordinates.
    public let onTextBoxEnter: ((Int, String?, Rect) -> Void)?
    /// W-TB-5: a click in a table nested in a cell (Word puts the caret in the inner cell at once): the block's paragraph
    /// index, its drawn rect and the click point, both in this widget's coordinates, and the page's layout of its text
    /// (`RichLayout.boxFrame`) for the editor to lay it out the same way.
    public let onNestedTableEnter: ((Int, Rect, Offset, (layout: RichLayout, document: RichDocument)?) -> Void)?
    /// The layout of a box's text on the page (`RichLayout.boxFrame`): this editor sets its text at that width, by its rules.
    public let boxRules: RichLayout?
    /// W-TB-5: in the editor of a table nested in a cell, an arrow key (no Shift) that would go past the table's first
    /// (`false`) or last (`true`) caret position: the host leaves the table for the outer cell, as Word does. True if it did.
    public let onArrowOut: ((Bool) -> Bool)?
    /// W-TB-5: Left or Right put the caret on a table nested in a cell: the host opens it with the caret at its last
    /// (Left) or first (Right, `true`) position. Paragraph index, drawn rect and the page's layout of its text, as `onNestedTableEnter`.
    public let onNestedTableEdge: ((Int, Rect, Bool, (layout: RichLayout, document: RichDocument)?) -> Void)?
    /// A point in this widget's coordinates where the caret goes once the text is laid out (the click that opened it).
    public let caretAt: Offset?
    /// Reported after a paint whenever the selected picture's drawn rect moved (scroll, zoom, layout): lets an editor laid
    /// over a text box follow it. Nil when no picture is selected.
    public let onBoxRect: ((Rect?) -> Void)?
    /// Reported after a paint whenever the height of the laid-out text (logical pixels, no padding) changed: lets the box
    /// holding this editor grow with what is typed.
    public let onContentHeight: ((Double) -> Void)?

    public init(key: (any Key)? = nil, controller: RichDocumentController,
                theme: RichTextTheme = RichTextTheme(),
                padding: EdgeInsets = EdgeInsets(left: 24, top: 24, right: 24, bottom: 24),
                focusNode: FocusNode? = nil, autofocus: Bool = true,
                backgroundColor: Color? = nil, hiddenFrameID: String? = nil, zoom: Double = 1.0,
                pageSetup: PageSetup? = nil, pageColor: Color = Color(0xFFFFFFFF),
                onCaretRect: ((Rect?) -> Void)? = nil,
                onPageInfo: ((Int, Int) -> Void)? = nil,
                onLaidOut: ((RichLayout) -> Void)? = nil,
                onShortcut: ((KeyData, KeyModifiers) -> Bool)? = nil,
                onCellEdge: ((String, Int, Int, CellSide) -> Void)? = nil,
                onCellEdgeStroke: ((Bool) -> Void)? = nil,
                onDrawTable: ((DrawCell?, Double, Double) -> Void)? = nil,
                onLinkHover: ((String?) -> Void)? = nil,
                onLinkActivate: ((String) -> Void)? = nil,
                onPictureActivate: ((ImageAttachment) -> Void)? = nil,
                linkChordHeld: (() -> Bool)? = nil,
                onNoteActivate: ((NoteReference, Rect) -> Void)? = nil,
                onCommentActivate: ((String, Rect) -> Void)? = nil,
                onSelectionGestureEnd: (() -> Void)? = nil,
                onHeaderFooterEdit: ((KeptHeaderFooter.Kind) -> Void)? = nil,
                onContextMenu: ((Offset) -> Void)? = nil,
                onDropDown: ((Int, RichDropDown, Offset) -> Void)? = nil,
                onTouchMenu: ((Rect?) -> Void)? = nil,
                onPasteOptions: ((Offset) -> Void)? = nil,
                spellChecker: RichSpellChecker? = nil,
                scrolls: Bool = true,
                onPinch: ((Double) -> Void)? = nil,
                onWheelZoom: ((Double) -> Void)? = nil,
                onScrollY: ((Double) -> Void)? = nil,
                onScrollX: ((Double) -> Void)? = nil,
                onTextBoxEnter: ((Int, String?, Rect) -> Void)? = nil,
                onBoxRect: ((Rect?) -> Void)? = nil,
                onContentHeight: ((Double) -> Void)? = nil,
                onNestedTableEnter: ((Int, Rect, Offset, (layout: RichLayout, document: RichDocument)?) -> Void)? = nil,
                caretAt: Offset? = nil,
                boxRules: RichLayout? = nil,
                onArrowOut: ((Bool) -> Bool)? = nil,
                onNestedTableEdge: ((Int, Rect, Bool, (layout: RichLayout, document: RichDocument)?) -> Void)? = nil) {
        self.onArrowOut = onArrowOut
        self.onNestedTableEdge = onNestedTableEdge
        self.onContentHeight = onContentHeight
        self.boxRules = boxRules
        self.onNestedTableEnter = onNestedTableEnter
        self.caretAt = caretAt
        self.onTextBoxEnter = onTextBoxEnter
        self.onBoxRect = onBoxRect
        self.controller = controller
        self.theme = theme
        self.padding = padding
        self.focusNode = focusNode
        self.autofocus = autofocus
        self.backgroundColor = backgroundColor
        self.hiddenFrameID = hiddenFrameID
        self.zoom = zoom
        self.pageSetup = pageSetup
        self.pageColor = pageColor
        self.onCaretRect = onCaretRect
        self.onPageInfo = onPageInfo
        self.onLaidOut = onLaidOut
        self.onShortcut = onShortcut
        self.onCellEdge = onCellEdge
        self.onCellEdgeStroke = onCellEdgeStroke
        self.onDrawTable = onDrawTable
        self.onLinkHover = onLinkHover
        self.onLinkActivate = onLinkActivate
        self.onPictureActivate = onPictureActivate
        self.linkChordHeld = linkChordHeld
        self.onNoteActivate = onNoteActivate
        self.onCommentActivate = onCommentActivate
        self.onSelectionGestureEnd = onSelectionGestureEnd
        self.onHeaderFooterEdit = onHeaderFooterEdit
        self.onContextMenu = onContextMenu
        self.onDropDown = onDropDown
        self.onTouchMenu = onTouchMenu
        self.onPasteOptions = onPasteOptions
        self.spellChecker = spellChecker
        self.scrolls = scrolls
        self.onPinch = onPinch
        self.onWheelZoom = onWheelZoom
        self.onScrollY = onScrollY
        self.onScrollX = onScrollX
        super.init(key: key)
    }

    public override func createState() -> State<StatefulWidget> {
        return RichEditableState()
    }
}

public final class RichEditableState: State<StatefulWidget> {
    private let _leakProbe = LeakProbe("RichEditableState")
    private var _ownedFocus: FocusNode?
    private var _focus: FocusNode!
    private let _chords = KeyChordTracker()
    private var _layoutStore: RichLayout!
    /// The layout, settled: anything that reads it (print, find, a page count, hit-testing, a caret moved by the
    /// layout...) sees every cell a key left to settle set first (W-PERF-20). Only the key's own pass, the paint and
    /// the caret's reveal read it while cells are left (`_interim`), and they read nothing past the screen.
    private var _layout: RichLayout! {
        get {
            if _interim == 0, let l = _layoutStore, l.isDeferred { _settleLayout() }
            return _layoutStore
        }
        set { _layoutStore = newValue }
    }
    private var _interim = 0
    private var _settleScheduled = false
    /// Off: every key sets every cell at once (tests compare).
    public var defersCells = true
    /// The editor's layout, for tests: as the key left it, cells and all.
    public var _layoutForTests: RichLayout { _layoutStore }
    private let _repaint = ChangeNotifier()
    private var _painter: _RichEditablePainter!
    private var _controller: RichDocumentController!
    /// What the editor lays out and draws: the document, or in Show Markup > Original its old formatting (same text,
    /// same positions).
    private var _shownDocument: RichDocument {
        // (Opening a long document: the first `_openLimit` paragraphs, the prefix the layout holds so far.)
        if let limit = _openLimit {
            if let c = _openPrefix, c.limit == limit, c.loads == _controller.loads { return c.doc }
            var doc = _controller.document
            doc.paragraphs = Array(doc.paragraphs[..<min(limit, doc.paragraphs.count)])
            _openPrefix = (limit, _controller.loads, doc)
            return doc
        }
        return _layoutStore?.theme.markup == .original ? _controller.originalDocument : _controller.document
    }

    /// Progressive opening: a long document (paged, or a flow) is laid out and paginated a prefix at a time, each prefix the one
    /// before and the paragraphs appended to it, so its first pages are on screen (and final) while the rest is still
    /// being set. `_openLimit` is how many paragraphs the layout holds (nil: all of them, the ordinary way); the
    /// prefix's end is a place the flow can be cut (`_openCut`). The last append makes the layout a whole document's,
    /// the one a single pass makes.
    private var _openLimit: Int? = nil
    private var _openPrefix: (limit: Int, loads: Int, doc: RichDocument)? = nil
    private var _openTried = false
    private var _openFull = 0
    /// Nanoseconds a paragraph took to set and place in the last chunk.
    private var _openPace = 300_000.0
    /// Fewer paragraphs than this open in one piece.
    nonisolated(unsafe) static var progressiveMinimum = 240

    // Viewport state.
    private var _scrollY = 0.0
    /// How far a page wider than the view (zoomed in) is scrolled sideways; `_maxScrollX` is how far it can be, and
    /// `_originBaseX` where the pages' left edge sits at no scroll (both as last painted).
    private var _scrollX = 0.0
    /// How far the page could pan sideways at the last layout: a page that BECOMES wider than the view (or was
    /// sitting centred when the range changed) is shown centred, as a narrower one is.
    private var _lastMaxScrollX = 0.0
    private var _maxScrollX = 0.0
    private var _originBaseX = 0.0
    private var _reportedScrollY = 0.0
    private var _reportedScrollX = 0.0
    /// A finger scrolling: where it took the page sideways from.
    private var _touchX: (start: Double, scrollStart: Double)? = nil
    /// The fingers down now (local), by pointer, and the pair's last distance and midpoint while two are pinching.
    private var _fingerNow: [Int: Offset] = [:]
    private var _pinch: (distance: Double, mid: Offset)? = nil
    /// The point of the content under the fingers after the zoom changed (new zoom's canvas coordinates) and where the
    /// fingers are: the next paint scrolls so the point is under them.
    private var _anchor: (canvas: Offset, mid: Offset)? = nil
    /// Ctrl is down with no other key since: a tap opens Paste Options.
    private var _ctrlTap = false
    /// A Shift pressed with only Ctrl held, until another key comes: which one (true for the right Shift).
    private var _directionShift: Bool?
    private var _viewport = Size.zero
    /// Where the canvas's left edge sits in the widget (pages are centred).
    private var _originX = 0.0
    /// The comment balloons as last painted (canvas coordinates), for the pointer.
    private var _balloons: [CommentMargin.Balloon] = []
    private var _lastPageInfo = (0, 0)
    private var _stickyX: Double?

    // Caret blink.
    private var _caretVisible = true
    /// The document's first layout is still running, a slice a frame (see `_syncLayoutSliced`): the page shows
    /// "Opening…" until it is complete. Public for tests and the host's open timing.
    public private(set) var opening = true
    private var _laidOutReported: (loads: Int, paged: Bool)? = nil
    /// Still opening, or waiting for a file the window is about to read into it: what a screenshot waits out.
    public var busyOpening: Bool { opening || _controller?.awaitingLoad == true }
    /// The controller's `loads` this editor has seen: a newer one (a file opened into the same editor) opens again.
    private var _seenLoads = 0
    private var _blinkGeneration = 0

    // Mouse.
    private var _dragging = false
    /// A finger on the document: it scrolls, and a tap places the caret
    /// on lift. (A mouse drag selects; a finger drag that selected could
    /// never scroll a page on a phone.)
    private var _touchScroll: (startY: Double, scrollStart: Double, lastY: Double, lastTime: Double, velocity: Double, moved: Bool)? = nil
    /// Shift-arrow style selection in progress (ends when Shift is released).
    private var _kbSelecting = false
    /// A picture-handle drag: which handle (0–7, clockwise from top-left),
    /// where it started, the picture's size then, and the live size.
    private var _handleDrag: (index: Int, handle: Int, start: Offset, size: Size, inline: String?)? = nil
    private var _dragSize: Size? = nil
    /// The rotate knob's drag: the object, its centre on screen, the pointer's angle at the press and the turn it had.
    private var _rotateDrag: (index: Int, center: Offset, startAngle: Double, base: Double)? = nil
    private var _dragTurn: Double? = nil
    /// Two fingers turning the selected floating object: the object and its centre on screen, its turn when they came
    /// down, the fingers' last angle and the turn they have swept since, and whether it has begun (past `twistStart`).
    private var _twist: (index: Int, center: Offset, base: Double, last: Double, total: Double, began: Bool)? = nil
    /// How many degrees the fingers must turn before it is a twist and not a pinch that wobbled.
    static let twistStart = 6.0
    /// A floating picture dragged by its body: which one, where the press was, and the live offset.
    private var _lastBoxRect: Rect?
    private var _lastContentHeight = -1.0
    private var _caretAtPlaced = false
    private var _moveDrag: (index: Int, inline: String?, start: Offset)? = nil
    private var _moveDelta: Offset? = nil
    /// A table dragged by its move handle: which one, where the press was, and the live offset (nil until it moves).
    private var _tableDrag: (table: String, start: Offset)? = nil
    private var _tableDragDelta: Offset? = nil
    /// A shape waiting from Insert > Shapes, pressed on the page: where the press was and where the mouse is now.
    private var _shapeDraw: (start: Offset, now: Offset)? = nil
    /// The Draw tab: the stroke being drawn (canvas points) and the pointer drawing it, and whether the eraser is down.
    private var _inkLive: (pointer: Int, points: [Offset])? = nil
    private var _inkErasing: (pointer: Int, hitAny: Bool)? = nil
    private var _inkEraseLast: Offset? = nil
    // Touch selection: a long press selects the word under the finger, a double
    // tap does too, and a selection shows a handle at each end to drag.
    private var _touchMode = false
    /// A picture's sizing handles are drawn and hit at a finger's size on a touch-first device (an iPad) whatever
    /// last touched them, and anywhere once a finger has.
    private var _fingerHandles: Bool { _touchMode || SystemDisplay.current.touchFirst }
    private var _selHandle: (fixed: RichPosition?, grabDY: Double, moved: Bool)? = nil
    /// A knob under the caret to drag it, after a finger placed it.
    private var _caretHandleShown = false
    /// Where the finger is while a handle is dragged: the magnifier follows it.
    private var _loupeAt: Offset? = nil
    static let loupeRadius = 52.0
    static let loupeZoom = 1.6
    private var _longPressGen = 0
    private var _longPressed = false
    /// A long press on the selected object opened its menu: the finger's lift does nothing more.
    private var _objectHeld = false
    /// Fingers down, by pointer id (view coordinates too, for where the menu goes). Two fingers that land and lift
    /// together without moving are a tap with two fingers: the right-click menu, as a long press opens it.
    private var _fingers: [Int: (local: Offset, global: Offset)] = [:]
    private var _twoFinger: (at: Double, local: Offset, global: Offset)? = nil
    private var _twoFingerActive = false
    private var _lastTap: (at: Double, pos: Offset) = (0, Offset(-100, -100))
    static let knobRadius = 7.0

    /// The handle under a hovering pointer, for its cursor.
    private var _hoverHandle: Int? = nil
    private var _hoverOverImage = false
    private var _hoverLink: String? = nil
    /// The platform text-input connection (IME), when enabled.
    private var _textInput: RichTextInputConnection? = nil
    /// A column-border drag: the table, the column whose right edge moves,
    /// the pointer's start x (points), and the widths at the start.
    private var _columnDrag: (table: String, column: Int, startX: Double, widths: [Double])? = nil
    private var _columnDragWidths: [Double]? = nil
    private var _hoverColumnBorder = false
    /// A row's bottom border being dragged: the table and row, the pointer's start y and the row's height (points), and
    /// the table's edges relative to the pointer's x; `_rowDragHeight` is the height it would take now.
    private var _rowDrag: (table: String, row: Int, startY: Double, height: Double, canvasY: Double, left: Double, right: Double, canvasX: Double)? = nil
    private var _rowDragHeight: Double? = nil
    private var _hoverRowBorder = false
    /// The table the pointer is over (its move handle shows), and whether it is on that handle.
    private var _hoverTable: String? = nil
    private var _hoverTableHandle = false
    /// A press inside the selection: a drag of the selected text once the
    /// pointer moves, a click that collapses the selection if it does not.
    private var _textDrag: (start: Offset, active: Bool)? = nil
    private var _edgeStroke: String? = nil
    private var _edgeDragging = false
    private var _drawFrom: (local: Offset, cell: DrawCell?)? = nil
    private var _edgeLast: Offset? = nil
    /// The pen along a move: sampled every few pixels so a fast drag cannot step over an edge.
    private func _edgeToolAlong(_ to: Offset) {
        if let from = _edgeLast {
            let dx = to.dx - from.dx, dy = to.dy - from.dy
            let n = max(1, Int((dx * dx + dy * dy).squareRoot() / 4))
            for i in 1 ... n { _ = _edgeTool(Offset(from.dx + dx * Double(i) / Double(n), from.dy + dy * Double(i) / Double(n))) }
        } else { _ = _edgeTool(to) }
        _edgeLast = to
    }
    /// The pen or eraser at a point; true when an edge was near enough to take it.
    private func _edgeTool(_ local: Offset) -> Bool {
        guard let tool = _w.onCellEdge, _layout.width > 0, _layout.count > 0 else { return false }
        _syncLayoutIfNeeded()
                guard let e = _layout.cellEdge(at: _layout.flowPoint(_canvasPoint(local)), tolerance: 8, _shownDocument) else { return false }
        let key = "\(e.table).\(e.row).\(e.column).\(e.side)"
        if key != _edgeStroke { _edgeStroke = key; tool(e.table, e.row, e.column, e.side) }
        return true
    }
    /// Where the dragged text would land, painted as a second caret.
    private var _dropPosition: RichPosition? = nil
    /// A spell-check pass is scheduled (one at a time, after an idle).
    private var _spellScheduled = false
    /// Trackpad scrolling: the last pan's velocity (px per frame) and the
    /// generation of the momentum run, so a new touch cancels the old one.
    private var _panVelocity = 0.0
    private var _panLastTime: Duration? = nil
    private var _momentumGeneration = 0
    /// A drag begun by a double or triple click: the unit first selected,
    /// and whether the units are paragraphs (else words).
    private var _unitDrag: (origin: RichSelection, paragraphs: Bool)? = nil
    static let handleSize = 8.0
    /// The handle's drawn size once a finger has touched the editor.
    static let touchHandleSize = 14.0
    private var _clickStreak = 0
    private var _lastClickAt = 0.0
    private var _lastClickPos = Offset.zero

    private var _w: RichEditable { widget as! RichEditable }

    /// `STARLING_RICHTEXT_PERF=1` prints per-change layout and paint times
    /// to stderr (raw write: print() is block-buffered through pipes).
    private static let _perf = ProcessInfo.processInfo.environment["STARLING_RICHTEXT_PERF"] != nil
    private var _lastLayoutMicros = 0

    private static func _log(_ line: String) {
        let s = line + "\n"
        FileHandle.standardError.write(Data(s.utf8))
    }

    /// Current scroll offset in logical pixels; settable for a ruler or a
    /// scrollbar that lives outside the widget.
    public var scrollY: Double {
        get { _scrollY }
        set {
            _scrollY = newValue
            _clampScroll()
            _repaint.notifyListeners()
        }
    }

    public var contentHeight: Double {
        // (While cells settle, the last settled height: the scrollbar never shows an interim length.)
        (_layoutStore.map { $0.isDeferred ? $0.settledCanvasHeight : $0.canvasSize.height } ?? 0) + _w.padding.top + _w.padding.bottom
    }

    /// Pages in the current layout (1 when continuous).
    public var pageCount: Int { _layout?.pageCount ?? 1 }

    /// Pictures asked for by a paint and still being decoded off to the side (painted as grey boxes meanwhile);
    /// `applyDecodedPictures` takes in those that arrived. A headless screenshot waits on these.
    public var hasPendingPictures: Bool { _layoutStore?.hasPendingImages ?? false }
    public func applyDecodedPictures() { _layoutStore?.applyDecodedPictures() }

    /// The page the caret is on, 1-based.
    public var caretPage: Int {
        guard let layout = _layout, layout.isPaged, layout.width > 0 else { return 1 }
        let r = layout.canvasCaretRect(_controller.caret, _shownDocument)
        return layout.page(atCanvasY: r.top) + 1
    }

    /// The page (from 1) at the top of the view — a third of the way
    /// down it, so a page's tail at the top does not name the page.
    public var visiblePage: Int {
        guard let layout = _layout, layout.isPaged, layout.width > 0 else { return 1 }
        return layout.page(atCanvasY: _scrollY - _w.padding.top + _viewport.height / 3) + 1
    }

    public var viewportSize: Size { _viewport }

    /// The paragraph at the top of the view (0 before layout, or at the
    /// document's start): where a reader is, for a history entry that
    /// brings them back here.
    public var topParagraph: Int {
        guard let layout = _layout, layout.width > 0 else { return 0 }
        let canvasY = _scrollY - _w.padding.top + 1
        guard canvasY > 0 else { return 0 }
        // The first column of the page under the view's top edge, when paged.
        let y = layout.isPaged ? layout.flowPoint(Offset(0, canvasY)).dy : canvasY
        return layout.paragraphIndex(atY: y)
    }

    public var focusNode: FocusNode { _focus }

    // MARK: Lifecycle

    public override func initState() {
        super.initState()
        _controller = _w.controller
        _seenLoads = _controller.loads
        if let node = _w.focusNode {
            _focus = node
        } else {
            _ownedFocus = FocusNode(debugLabel: "RichEditable")
            _focus = _ownedFocus
        }
        bind(_focus)
        _focus.onKeyData = { [weak self] keyData in
            return self?._handleKey(keyData) ?? false
        }
        _focus.onFocusChange = { [weak self] focused in
            guard let self else { return }
            if !focused { self._chords.reset() }
            if focused { self._textInput?.attach() } else { self._textInput?.detach() }
            // A phone has to be asked for its keyboard (see TextBox) — unless the
            // platform's text-input view has the editor, which raises its own.
            if focused, !self._controller.readOnly, self._textInput?.isAttached != true { SoftKeyboard.show() }
            self._caretVisible = true
            self._restartBlink()
            self._repaint.notifyListeners()
        }
        _layout = RichLayout(theme: _w.theme, paragraphCount: _shownDocument.paragraphs.count)
        _controller.rowHeightProbe = { [weak self] i in self?._rowHeightPoints(i) }
        _controller.cellWidthProbe = { [weak self] i in self?._cellWidthPoints(i) }
        _controller.pictureSpotProbe = { [weak self] i, id in self?._pictureSpot(i, id) }
        _controller.pictureCornerProbe = { [weak self] i, id in self?._pictureCorner(i, id) }
        _layout.scale = _w.zoom
        _layout.pageSetup = _w.pageSetup
        _layout.fitsWideObjects = _w.pageSetup == nil
        _layout.onNeedsRepaint = { [weak self] in self?._repaint.notifyListeners() }
        _layout.spellChecker = _w.spellChecker
        _painter = _RichEditablePainter(state: self, repaint: _repaint)
        // Under an owner, not bare: a bare removeListener takes the most
        // recently added one, and when this editor is remounted (its
        // ancestor moved into a Stack — Office's Backstage opening and
        // closing) the new state subscribes BEFORE the old one is disposed.
        // The old state's dispose then took the new state's listener, and
        // the page stopped following the document: typing changed the text
        // and the word count, and nothing was redrawn.
        _controller.addListener({ [weak self] in self?._onControllerChanged() }, owner: self)
        SystemFontsNotifier.shared.addListener({ [weak self] in
            guard let self else { return }
            SiteTiming.mark("fonts-changed opening=\(self.opening) limit=\(String(describing: self._openLimit)) count=\(self._layout.count) families=\(SystemFontsNotifier.shared.changedFamilies.map { $0.joined(separator: "|") } ?? "-")")
            // (A face the document does not draw — the reader's own header has one of its own — changes no line of it:
            // setting the opening prefix again for it threw away seconds of a phone's layout.)
            if let arrived = SystemFontsNotifier.shared.changedFamilies,
               !Self.documentDraws(self._controller.document, families: arrived, theme: self._layout.theme) { return }
            // (A prefix being opened is set again, and only as far as the reader has got: a screen and a half past what is on
            // view. The rest comes back as the opening goes on, a slice a frame.)
            if let limit = self._openLimit, self._layout.count > 0 {
                let seen = self._layout.paragraphIndex(atY: self._scrollY + self._viewport.height * 2.5)
                let doc = self._controller.document
                let keep = Self._openCut(doc, max(14, seen + 1))
                if keep < limit {
                    self._layout.invalidateForFonts()
                    self._openLimit = keep
                    self._openPrefix = nil
                    self._openLast = nil
                    self._layout.apply([.all], paragraphCount: keep)
                    self._repaint.notifyListeners()
                    return
                }
            }
            // (While the first layout is still running its slices set what a face changed again, a slice a frame: a
            // whole-document pass here took 23 s of a phone's browser with no JIT, with the page blank throughout.)
            if self.opening {
                self._layout.invalidateForFonts()
            } else {
                // (After it, only the paragraphs that use what arrived are set again, a few a frame and those nearest the
                // screen first; the rest keep the lines they have, drawn as before, until their turn.)
                self._layout.forgetNestedLayouts()
                self._queueFontRelay(families: SystemFontsNotifier.shared.changedFamilies)
            }
            self._repaint.notifyListeners()
        }, owner: self)
        if RichTextInputConnection.enabled { _textInput = RichTextInputConnection(controller: _controller) }
        if _w.autofocus { _focus.requestFocus() }
        _restartBlink()
    }

    /// A row's laid-out height in points: the layout's is in pixels at the zoom (Slides' Table Size read 29 for a 30 pt
    /// row on a slide drawn at 98.5%, and grew the table too little).
    private func _cellWidthPoints(_ i: Int) -> Double? {
        guard let layout = _layout, i < layout._cells.count, let c = layout._cells[i] else { return nil }
        return max(0, c.colWidth - c.pad.left - c.pad.right) / (layout.theme.pixelsPerPoint * layout.scale)
    }

    private func _rowHeightPoints(_ i: Int) -> Double? {
        guard let layout = _layout, let h = layout.rowRect(i)?.height else { return nil }
        return h / (layout.theme.pixelsPerPoint * layout.scale)
    }

    public override func didUpdateWidget(_ oldWidget: StatefulWidget) {
        super.didUpdateWidget(oldWidget)
        let old = oldWidget as! RichEditable
        if old.caretAt != _w.caretAt || old.controller !== _w.controller { _caretAtPlaced = false }
        if old.controller !== _w.controller {
            old.controller.removeListeners(owner: self)
            _controller = _w.controller
            _controller.addListener({ [weak self] in self?._onControllerChanged() }, owner: self)
            _controller.rowHeightProbe = { [weak self] i in self?._rowHeightPoints(i) }
            _controller.cellWidthProbe = { [weak self] i in self?._cellWidthPoints(i) }
            _controller.pictureSpotProbe = { [weak self] i, id in self?._pictureSpot(i, id) }
            _controller.pictureCornerProbe = { [weak self] i, id in self?._pictureCorner(i, id) }
            _layout = RichLayout(theme: _w.theme, paragraphCount: _shownDocument.paragraphs.count)
            _layout.onNeedsRepaint = { [weak self] in self?._repaint.notifyListeners() }
            // The platform text-input connection holds its controller unowned: let go of the old one while the old
            // widget still keeps it alive, and connect the new one. Kept, the next focus synced a freed controller
            // (Slide Master swaps controllers; one click on the master title crashed on iPad and Mac).
            if let input = _textInput {
                let wasAttached = input.isAttached
                input.detach()
                _textInput = RichTextInputConnection(controller: _controller)
                if wasAttached { _textInput?.attach() }
            }
            opening = true
            _openTried = false
            _seenLoads = _controller.loads
        } else if old.theme !== _w.theme {
            _layout = RichLayout(theme: _w.theme, paragraphCount: _shownDocument.paragraphs.count)
            _layout.onNeedsRepaint = { [weak self] in self?._repaint.notifyListeners() }
        }
        if _layout.scale != _w.zoom {
            if old.zoom > 0, _w.zoom > 0, let mid = _pinch?.mid {
                // The zoom moved under a pinch: the point between the fingers stays between them.
                let r = _w.zoom / old.zoom
                if let a = _anchor {
                    _anchor = (Offset(a.canvas.dx * r, a.canvas.dy * r), mid)
                } else {
                    _anchor = (Offset(PinchView.canvas(mid: mid.dx, start: _originBaseX, scroll: _scrollX) * r,
                                      PinchView.canvas(mid: mid.dy, start: _w.padding.top, scroll: _scrollY) * r), mid)
                }
            }
            _layout.scale = _w.zoom
        }
        if _layout.spellChecker !== _w.spellChecker { _layout.spellChecker = _w.spellChecker }
        if _layout.pageSetup != _w.pageSetup { _layout.pageSetup = _w.pageSetup }
        _layout.fitsWideObjects = _w.pageSetup == nil
        _repaint.notifyListeners()
    }

    public override func dispose() {
        _blinkGeneration += 1
        SystemFontsNotifier.shared.removeListeners(owner: self)
        _controller.removeListeners(owner: self)
        _textInput?.detach()
        _ownedFocus?.dispose()
        super.dispose()
    }

    // MARK: Controller → layout

    private func _onControllerChanged() {
        // (While opening, the next slice takes the change: a full pass here would undo the slicing.)
        if _controller.loads != _seenLoads { _seenLoads = _controller.loads; _fontRelay = []; opening = true; _openTried = false; _openLimit = nil; _openPrefix = nil }
        if opening { _repaint.notifyListeners(); _textInput?.sync(); return }
        let t0 = Self._perf ? DispatchTime.now().uptimeNanoseconds : 0
        _interim += 1
        _setDeferPage()
        _syncLayout()
        if Self._perf { _lastLayoutMicros = Int((DispatchTime.now().uptimeNanoseconds - t0) / 1000) }
        _ensureCaretVisible()
        _interim -= 1
        _scheduleSettle()
        _caretVisible = true
        _restartBlink()
        _repaint.notifyListeners()
        _textInput?.sync()
    }

    /// The first two fingers down: their distance apart and the midpoint (local), or nil with fewer.
    private func _pinchPair() -> (distance: Double, mid: Offset)? {
        let pts = _fingerNow.sorted { $0.key < $1.key }.map(\.value)
        guard pts.count >= 2 else { return nil }
        let dx = pts[0].dx - pts[1].dx, dy = pts[0].dy - pts[1].dy
        return ((dx * dx + dy * dy).squareRoot(), Offset((pts[0].dx + pts[1].dx) / 2, (pts[0].dy + pts[1].dy) / 2))
    }

    /// The angle of the line from the first finger to the second, in radians (nil with fewer than two).
    private func _fingerAngle() -> Double? {
        let pts = _fingerNow.sorted { $0.key < $1.key }.map(\.value)
        guard pts.count >= 2 else { return nil }
        return atan2(pts[1].dy - pts[0].dy, pts[1].dx - pts[0].dx)
    }

    /// Two fingers have just come down with a floating object selected: a twist may begin.
    private func _armTwist() {
        guard _twist == nil, let knob = _rotateKnob(), let angle = _fingerAngle() else { return }
        _twist = (knob.index, knob.rect.center, _controller.objectRotation(at: knob.index), angle, 0, false)
    }

    /// The fingers moved: add the turn since last time (the short way round); once it passes `twistStart` the object
    /// turns with them, a whole degree at a time. True while it is a twist, so the page neither zooms nor pans.
    private func _updateTwist() -> Bool {
        guard var t = _twist, let angle = _fingerAngle() else { return false }
        var d = (angle - t.last) * 180 / Double.pi
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        t.total += d
        t.last = angle
        if !t.began, abs(t.total) > Self.twistStart { t.began = true }
        _twist = t
        guard t.began else { return false }
        var turn = (t.base + t.total).truncatingRemainder(dividingBy: 360)
        if turn < 0 { turn += 360 }
        turn = turn.rounded()
        _rotateDrag = (t.index, t.center, 0, t.base)
        _dragTurn = turn >= 360 ? turn - 360 : turn
        _repaint.notifyListeners()
        return true
    }

    /// A finger lifted: a twist that began is committed as one undo step; one that never did is dropped.
    private func _endTwist() {
        guard let t = _twist else { return }
        _twist = nil
        guard t.began, let drag = _rotateDrag else { return }
        let turn = _dragTurn ?? drag.base
        _rotateDrag = nil
        _dragTurn = nil
        _controller.setRotation(at: drag.index, degrees: turn)
        _repaint.notifyListeners()
    }

    /// One frame of a progressive opening: the prefix is laid out and paginated, and extended by what fits the frame's
    /// time. True when there is something to show: the pages are final but the last (three pages at least, or the whole).
    private func _syncLayoutProgressive(_ drained: [RichChange], starting: Bool) -> Bool {
        var limit = _openLimit!
        if starting {
            _layout.sectionDocument = _controller.document
            _layout.apply([.all], paragraphCount: limit)
        } else if !drained.isEmpty {
            var keep: [RichChange] = []
            var abandon = false
            for change in drained {
                switch change {
                case .changed(let i): if i < limit { keep.append(change) }
                // (Paragraphs appended past the prefix are paragraphs it will reach.)
                case .inserted(let at, _): if at < limit { abandon = true }
                default: abandon = true
                }
            }
            if abandon {
                // An edit during the opening: back to the whole document, laid out in slices.
                _layout.provisionalFrom = nil
                _layout.sectionDocument = nil
                _openLimit = nil
                _openPrefix = nil
                _layout.apply([.all], paragraphCount: _shownDocument.paragraphs.count)
                return _syncLayoutSliced()
            }
            if !keep.isEmpty { _layout.apply(keep, paragraphCount: limit) }
        }
        let started = Self.openingNow()
        let budget = _openingBudget()
        while true {
            let t0 = Self.openingNow()
            let before = limit
            _layout.ensureLaidOut(_shownDocument)
            let full = _controller.document.paragraphs.count
            let spent = Double(Self.openingNow() - t0)
            if before > 0 { _openPace = max(20_000, 0.5 * _openPace + 0.5 * spent / Double(max(1, limit - (_openLast ?? 0)))) }
            _openLast = limit
            if limit >= full, _controller.pageCountText != nil {
                // Caught up with the parts that are here; more are coming. What is laid out is drawn, and the next part
                // (the controller's notification) comes back through here.
                _openLimit = limit
                if _layout.isPaged { _layout.provisionalFrom = _layout.provisionalPage }
                _openDrawn = true
                richEditablePartialFrames += 1
                SiteTiming.mark("partial-frame-caught-up limit=\(limit)")
                return true
            }
            if limit >= full {
                SiteTiming.mark("progressive-done paragraphs=\(limit)")
                _openLimit = nil
                _openPrefix = nil
                _openLast = nil
                _layout.provisionalFrom = nil
                _layout.sectionDocument = nil
                opening = false
                _ensureCaretVisible()
                return true
            }
            let used = Self.openingNow() - started
            // (Pages are drawn when the first is final: the prefix's last paragraph begins on a page two on from it.)
            // (A flow has no pages: it is drawn once the prefix is a screen and a half tall; only its last paragraph can
            // still change, and it is painted as it stands.)
            // (The first draw of a flow waits for one screen of text, no more: where a paragraph takes a tenth of a second to
            // set, the screen and a half before it was another second of nothing.)
            let flowNeed = _openDrawn ? max(_viewport.height, 700) * 1.5 : max(_viewport.height, 200) * 1.1
            let ready = _layout.isPaged ? _layout.provisionalPage >= 1 : _layout.canvasSize.height >= flowNeed
            if used >= budget, ready { break }
            // The next chunk: what the rest of the frame's time sets, or the next screenful when the frame has none left.
            let left = used >= budget ? 0.0 : Double(budget - used)
            // (A frame with time in it takes what fits, two paragraphs at least: at a paragraph a tenth of a second it is
            // 16 of them that fill two seconds of a page nobody can scroll.)
            let count = max(left > 0 ? 2 : 16, min(max(48, limit), Int(left / _openPace)))
            let next = Self._openCut(_controller.document, limit + count)
            _openLimit = next
            _layout.apply([.inserted(at: limit, count: next - limit), .changed(limit - 1)], paragraphCount: next)
            limit = next
        }
        if _layout.isPaged { _layout.provisionalFrom = _layout.provisionalPage }
        _openDrawn = true
        richEditablePartialFrames += 1
        SiteTiming.mark("partial-frame limit=\(limit) pages=\(_layout.pageCount)")
        DispatchQueue.main.async { [weak self] in self?._repaint.notifyListeners() }
        return true
    }
    private var _openLast: Int? = nil
    /// When the user last scrolled, tapped or typed (uptime ns): the opening gives frames back for a while after.
    var _openInputAt: UInt64 = 0
    /// What a frame of the opening may spend setting more paragraphs: short until the first screen is drawn (it comes
    /// at once), long while nobody is touching the page (fewer repaints, so the whole opens sooner), short again the
    /// moment someone is (the page stays under the finger).
    /// The clock the opening's frame budget and input quiet period read (nanoseconds). A test replaces it, so what a
    /// frame fits and whether the user is still touching the page do not depend on how fast the machine is.
    nonisolated(unsafe) static var openingClock: () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
    static func openingNow() -> UInt64 { openingClock() }
    nonisolated(unsafe) static var openingFrame: UInt64 = 40_000_000
    nonisolated(unsafe) static var openingFrameIdle: UInt64 = 100_000_000
    nonisolated(unsafe) static var openingInputQuiet: UInt64 = 400_000_000
    func _openingBudget(now: UInt64 = RichEditableState.openingNow()) -> UInt64 {
        guard _openDrawn, now &- _openInputAt >= Self.openingInputQuiet || _openInputAt == 0 else { return Self.openingFrame }
        return Self.openingFrameIdle
    }
    private var _openDrawn = false
    private func _noteOpeningInput() {
        if _openLimit != nil { _openInputAt = Self.openingNow() }
    }

    /// Paragraphs whose face arrived after the opening and that are still to be set again, farthest from the screen last.
    private var _fontRelay: [Int] = []
    private var _fontRelayBatch = 1
    /// The most paragraphs one frame sets again for an arrived face (a test narrows it).
    nonisolated(unsafe) static var fontRelayMaxBatch = 64
    var fontRelayPending: Int { _fontRelay.count }

    /// Whether `p` may be drawn in a face of `families` (lowercased): by name, by inheriting the document's, or, when it is
    /// not known which arrived (`nil`), by any text a fallback face may supply. Conservative: when unsure, yes.
    private func _usesFace(_ p: RichParagraph, _ families: Set<String>?) -> Bool {
        guard let families else { return p.text.unicodeScalars.contains { $0.value >= 0x80 } }
        if p.image != nil || p.cell != nil || p.style.list != nil { return true }
        let resolver = _layout.theme.fontFamilyResolver
        func hit(_ name: String?) -> Bool {
            guard let name else { return false }
            return families.contains(name.lowercased()) || families.contains((resolver?(name) ?? name).lowercased())
        }
        for run in p.runs {
            let s = run.style
            guard s.fontFamily != nil else { return true }
            if hit(s.fontFamily) || hit(s.complexFontFamily) || hit(s.eastAsiaFontFamily) { return true }
        }
        return false
    }

    /// Whether any text of `doc` is set in one of `families`, by its name or the one it is drawn under: the theme's
    /// face, a run's, a list marker's, a note's. Content whose faces are not on its runs (a text box, an equation)
    /// counts as drawing any.
    static func documentDraws(_ doc: RichDocument, families: [String], theme: RichTextTheme) -> Bool {
        let names = Set(families.map { $0.lowercased() })
        let resolver = theme.fontFamilyResolver
        func hit(_ name: String?) -> Bool {
            guard let name, !name.isEmpty else { return false }
            return names.contains(name.lowercased()) || names.contains((resolver?(name) ?? name).lowercased())
        }
        if hit(theme.fontFamily) || hit(doc.defaultFontFamily) { return true }
        func draws(_ p: RichParagraph) -> Bool {
            if let image = p.image, image.textBox != nil || image.mathSize > 0 { return true }
            if hit(p.style.bulletFontFamily) || hit(p.style.bulletStandInFamily) { return true }
            return p.runs.contains { run in
                let s = run.style
                return hit(s.fontFamily) || hit(s.complexFontFamily) || hit(s.eastAsiaFontFamily)
                    || hit(s.hAnsiFontFamily) || hit(s.symbolFont)
            }
        }
        if doc.paragraphs.contains(where: draws) { return true }
        if doc.footnotes.values.contains(where: { $0.contains(where: draws) }) { return true }
        if doc.endnotes.values.contains(where: { $0.contains(where: draws) }) { return true }
        // (A list level's marker names its face in the level's run properties, kept as the file's XML.)
        for levels in doc.listFormats.values {
            for level in levels.values {
                guard let xml = level.numberRPrXML?.lowercased() else { continue }
                if names.contains(where: { xml.containsSubstring("\"" + $0 + "\"") }) { return true }
            }
        }
        return false
    }

    private func _queueFontRelay(families: [String]?) {
        let doc = _controller.document
        guard _layout.count == doc.paragraphs.count else { _layout.invalidateAll(); return }
        let names = families.map { Set($0.map { $0.lowercased() }) }
        let around = _layout.count > 0 ? _layout.paragraphIndex(atY: _scrollY + _viewport.height / 2) : 0
        var pending = Set(_fontRelay)
        for i in doc.paragraphs.indices where _usesFace(doc.paragraphs[i], names) { pending.insert(i) }
        _fontRelay = pending.sorted { abs($0 - around) < abs($1 - around) || (abs($0 - around) == abs($1 - around) && $0 < $1) }
    }

    /// One frame's share of the paragraphs a face arrived for, within the frame's budget; true while some are left.
    private func _relayFontBatch() {
        guard !_fontRelay.isEmpty, _layout.width > 0 else { return }
        let n = _shownDocument.paragraphs.count
        let k = min(_fontRelay.count, max(1, min(_fontRelayBatch, Self.fontRelayMaxBatch)))
        let batch = _fontRelay.prefix(k).filter { $0 < n }
        _fontRelay.removeFirst(k)
        let t0 = Self.openingNow()
        _layout.apply(batch.map { .changed($0) }, paragraphCount: n)
        _syncLayout()
        let spent = max(1, Double(Self.openingNow() - t0))
        // The next frame takes as many as fit the budget at the rate this one went.
        _fontRelayBatch = max(1, min(Self.fontRelayMaxBatch, Int(Double(k) * Double(Self.openingFrame) / spent)))
        if !_fontRelay.isEmpty { DispatchQueue.main.async { [weak self] in self?._repaint.notifyListeners() } }
    }

    private func _syncLayout() {
        _layout.pageCountText = _controller.pageCountText
        let changes = _controller.drainChanges()
        if !changes.isEmpty {
            _layout.apply(changes, paragraphCount: _shownDocument.paragraphs.count)
        }
        if _layout.width > 0 { _layout.ensureLaidOut(_shownDocument) }
    }

    private func _clampScroll() {
        let maxY = _w.scrolls ? max(0, contentHeight - _viewport.height) : 0
        _scrollY = max(0, min(_scrollY, maxY))
        _scrollX = PinchView.clamped(_scrollX, range: _maxScrollX)
    }

    /// The last page on screen, for the layout to leave cells past (W-PERF-20); none while opening or unseen.
    private func _setDeferPage() {
        guard let l = _layoutStore else { return }
        guard defersCells, l.isPaged, _viewport.height > 0, l.width > 0, l.count > 0 else { l.deferPastPage = nil; return }
        l.deferPastPage = l.page(atCanvasY: _scrollY - _w.padding.top + _viewport.height)
    }

    /// Set the cells a key left, all of them now.
    private func _settleLayout() {
        guard let l = _layoutStore, l.isDeferred else { return }
        _interim += 1
        defer { _interim -= 1 }
        _syncLayout()
        l.settle(_shownDocument)
    }

    /// Set the cells a key left a slice at a time between frames, and repaint once they are: the status bar's page
    /// count and the scrollbar show the settled layout's again.
    private func _scheduleSettle() {
        guard let l = _layoutStore, l.isDeferred, !_settleScheduled else { return }
        _settleScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self._settleScheduled = false
            guard let l = self._layoutStore, l.isDeferred, !self.opening else { return }
            self._interim += 1
            self._syncLayout()
            let done = l.settleStep(self._shownDocument, until: DispatchTime.now().uptimeNanoseconds + 8_000_000)
            self._interim -= 1
            if done { self._repaint.notifyListeners() } else { self._scheduleSettle() }
        }
    }

    private func _ensureCaretVisible() {
        guard _viewport.height > 0, _layout.width > 0 else { return }
        // (A caret at or past the cells left to settle: they are set first.)
        if let l = _layoutStore, l.isDeferred, _controller.caret.paragraph >= l.deferGuardParagraph { _settleLayout() }
        let c = _layout.canvasCaretRect(_controller.caret, _shownDocument)
        let top = c.top + _w.padding.top
        let bottom = c.bottom + _w.padding.top
        let margin = 8.0
        let placement = _controller.pendingReveal
        _controller.pendingReveal = .visible
        if placement == .top {
            _scrollY = max(0, top - margin)
            _clampScroll()
            return
        }
        if top < _scrollY + margin {
            // (To the document's start is to the top of its first page,
            // margin and all, as ⌘↑ leaves a view in Word — not to the
            // first line with the paper above it cut off.)
            let atStart = _controller.caret.paragraph == 0 && _controller.caret.offset == 0
            _scrollY = atStart ? 0 : max(0, top - margin)
        } else if bottom > _scrollY + _viewport.height - margin {
            _scrollY = bottom - _viewport.height + margin
        }
        if _maxScrollX > 0 {
            // A page wider than the view: the caret's column comes into view too.
            let x = c.left + _originBaseX
            if x - _scrollX < margin { _scrollX = x - margin }
            else if x - _scrollX > _viewport.width - margin { _scrollX = x - _viewport.width + margin }
        }
        _clampScroll()
    }

    /// Scroll so the caret is visible; public for toolbars that move it.
    public func revealCaret() {
        _ensureCaretVisible()
        _repaint.notifyListeners()
    }

    // MARK: Blink

    private func _restartBlink() {
        _blinkGeneration += 1
        let gen = _blinkGeneration
        _scheduleBlink(gen)
    }

    private func _scheduleBlink(_ gen: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(530)) { [weak self] in
            guard let self, self._blinkGeneration == gen else { return }
            guard self._focus.hasFocus else { return }
            self._caretVisible.toggle()
            self._repaint.notifyListeners()
            self._scheduleBlink(gen)
        }
    }

    // MARK: Keyboard

    private func _handleKey(_ keyData: KeyData) -> Bool {
        _noteOpeningInput()
        _caretHandleShown = false
        let shiftWas = _chords.shift
        // Ctrl pressed and let go alone while the Paste Options button shows opens its menu, as in Word.
        if KeyChordTracker.named(keyData.logical) == .control {
            if keyData.type == .down { _ctrlTap = _chords.modifiers.isEmpty }
            else if keyData.type == .up, _ctrlTap { _ctrlTap = false; _openPasteOptions() }
        } else if keyData.type == .down {
            _ctrlTap = false
        }
        // Ctrl+Right Shift / Ctrl+Left Shift, let go with no other key between: Word's Right-to-Left /
        // Left-to-Right Text Direction for the selected paragraphs (W-PA-5).
        if KeyChordTracker.named(keyData.logical) == .shift {
            let right = keyData.logical == 0xFFE2 || keyData.logical == 0x2_0000_0103
            if keyData.type == .down { _directionShift = _chords.modifiers == .control ? right : nil }
            else if keyData.type == .up, let r = _directionShift, r == right, _chords.modifiers.contains(.control) {
                _directionShift = nil
                _controller.setParagraphDirection(rightToLeft: r)
            }
        } else if keyData.type == .down {
            _directionShift = nil
        }
        defer { _controller.heldModifiers = _chords.modifiers }
        if _chords.track(keyData) {
            // Shift let go after a keyboard selection: that selection has
            // ended, which is when the Format Painter applies.
            if shiftWas, !_chords.shift, _kbSelecting {
                _kbSelecting = false
                if _controller.hasSelection { _w.onSelectionGestureEnd?() }
            }
            // A modifier alone: the pointer over a link changes shape with ⌘.
            if _hoverLink != nil || _textDrag?.active == true { setState {} }
            return false
        }
        guard keyData.type == .down || keyData.type == .repeat else { return false }
        let c = _controller!
        // While an input method composes, every key is its: Enter commits
        // the candidate, Escape cancels, arrows move inside the marked text,
        // Backspace shortens it. Taking Enter here split the paragraph with
        // "zhong wen" still underlined (seen 2026-10-13 with Pinyin).
        if _textInput?.isAttached == true, c.composingRange != nil { return false }
        let shift = _chords.shift
        let key = KeyChordTracker.named(keyData.logical)
        if shift, key != nil, key != .escape { _kbSelecting = true }
        // (The function keys go to the app with any modifiers: Shift+F9 and Alt+F9 show field codes, as F9 updates.)
        var function = false
        if case .function = key { function = true }
        if key == .escape, c.selectingObjects { c.selectingObjects = false; return true }
        if let onShortcut = _w.onShortcut, _chords.primary || key == .escape || function,
           onShortcut(keyData, _chords.modifiers) {
            return true
        }
        var keepStickyX = false
        let plainArrow = !shift && !_chords.word && !_chords.primary && !_chords.alt && (key == .left || key == .right || key == .up || key == .down)
        if plainArrow, let out = _w.onArrowOut, _arrowLeavesDocument(key), out(key == .right || key == .down) { _stickyX = nil; return true }
        let before = c.caret.paragraph
        // A selected floating picture is nudged by the arrows, as Word moves it, one undo step a press; one in line with the text
        // is a character, and the arrows move the caret past it.
        if plainArrow, let at = c.selectedImageIndex ?? c.selectedInlineImage?.paragraph,
           c.movePicture(at: at, inline: c.selectedImageIndex == nil ? c.selectedInlineImage?.id : nil,
                         dx: key == .left ? -Self.nudgeStep : key == .right ? Self.nudgeStep : 0,
                         dy: key == .up ? -Self.nudgeStep : key == .down ? Self.nudgeStep : 0) {
            _repaint.notifyListeners()
            return true
        }

        switch key {
        case .left:
            if _chords.word { c.moveLeftShown(extend: shift, byWord: true) }
            else if _chords.primary && KeyModifiers.primary == .meta { _moveLineEdge(home: true, extend: shift) }
            else { c.moveLeftShown(extend: shift) }
        case .right:
            if _chords.word { c.moveRightShown(extend: shift, byWord: true) }
            else if _chords.primary && KeyModifiers.primary == .meta { _moveLineEdge(home: false, extend: shift) }
            else { c.moveRightShown(extend: shift) }
        case .up:
            keepStickyX = true
            // (To the document's start or end shows it, whether or not
            // the caret was there already and the view elsewhere.)
            if _chords.primary && KeyModifiers.primary == .meta { c.moveToDocumentStart(extend: shift); revealCaret() }
            else if _chords.alt { c.moveToParagraphStart(extend: shift) }
            else { _moveVertical(down: false, extend: shift) }
        case .down:
            keepStickyX = true
            if _chords.primary && KeyModifiers.primary == .meta { c.moveToDocumentEnd(extend: shift); revealCaret() }
            else if _chords.alt { c.moveToParagraphEnd(extend: shift) }
            else { _moveVertical(down: true, extend: shift) }
        case .home:
            if _chords.control { c.moveToDocumentStart(extend: shift) }
            else { _moveLineEdge(home: true, extend: shift) }
        case .end:
            if _chords.control { c.moveToDocumentEnd(extend: shift) }
            else { _moveLineEdge(home: false, extend: shift) }
        case .pageUp:
            keepStickyX = true
            _movePage(down: false, extend: shift)
        case .pageDown:
            keepStickyX = true
            _movePage(down: true, extend: shift)
        case .backspace where c.groupChild != nil && c.editGroupChild(.delete): break   // a picked child of a group goes
        case .delete where c.groupChild != nil && c.editGroupChild(.delete): break
        case .backspace:
            if _chords.word { c.deleteWordBackward() }
            else if _chords.primary && KeyModifiers.primary == .meta { _deleteToLineStart() }
            else { c.deleteBackward() }
        case .delete:
            if _chords.word { c.deleteWordForward() } else { c.deleteForward() }
        case .enter:
            // ⇧⏎ is a line break inside the paragraph; Ctrl+⏎ a page break and Ctrl+⇧+⏎ a column break, as in Word.
            if _chords.primary { if shift { c.insertColumnBreak() } else { c.insertPageBreak() } }
            else if shift { c.insertLineBreak() } else { c.insertParagraphBreak() }
        case .tab:
            // (A form protected for filling in: Tab and ⇧Tab go to the next and previous field, as in Word.)
            if c.document.formsProtected { c.selectAdjacentFormField(forward: !shift) }
            else if c.isInCell { c.moveToAdjacentCell(forward: !shift) }
            // (At the start of a list item Tab is the item's level, as in
            // Word and as the welcome page says — it typed a tab
            // character after the bullet instead: seen 2026-10-13.)
            else if shift { c.indent(-1) }
            else if c.hasSelection || (c.currentParagraphStyle.list != nil && c.caret.offset == 0) { c.indent(1) }
            else { c.insertText("\t") }
        case .escape:
            if c.hasSelection { c.moveTo(c.caret, extend: false) } else { return false }
        default:
            if _chords.primary, !_chords.alt, let letter = KeyChordTracker.letter(keyData.logical) {
                switch letter {
                case "a": c.selectAll()
                case "c": _copy()
                case "x": _cut()
                // (⇧⌘V is the Format Painter's paste, handled by the shell; plain paste is ⌥⌘V: W-P0-5. ⌃⌘V on the
                // Mac is Paste Special, also the shell's: W-ED-1.)
                case "v": if shift || (KeyModifiers.primary == .meta && _chords.control) { return false } else { _paste() }
                case "z": if shift { c.redo() } else { c.undo() }
                case "y": c.redo()
                // A button click announces through its own action; a shortcut says the new state here.
                case "b": ScreenReader.announce("Bold \(c.toggleBold() ? "on" : "off")")
                case "i": ScreenReader.announce("Italic \(c.toggleItalic() ? "on" : "off")")
                case "u": ScreenReader.announce("Underline \(c.toggleUnderline() ? "on" : "off")")
                default: return false
                }
            } else if let text = _chords.typedText(keyData) {
                // With the text-input plugin connected the characters
                // arrive from it (composed, accented, or plain); declining
                // the key here is what lets the plugin have it.
                if _textInput?.isAttached == true { return false }
                c.insertTyped(text)
            } else {
                return false
            }
        }
        if plainArrow, let t = c.selectedImageIndex ?? (c.hasSelection ? nil : c.caret.paragraph), t != before { _enterNestedByArrow(t, from: key) }
        if !keepStickyX { _stickyX = nil }
        return true
    }

    /// Whether the arrow `key` would take the caret past the document's first or last position (its first or last line for Up and Down).
    private func _arrowLeavesDocument(_ key: NamedKey) -> Bool {
        let c = _controller!
        if c.hasSelection { return false }
        switch key {
        case .left: return c.caret == .start
        case .right: return c.caret == _shownDocument.endPosition
        case .up, .down:
            _syncLayoutIfNeeded()
            let x = _stickyX ?? _layout.caretRect(c.caret, _shownDocument).left
            return _layout.verticalNeighbour(of: c.caret, x: x, down: key == .down, _shownDocument) == nil
        default: return false
        }
    }

    /// W-TB-5: an arrow that put the caret on a table nested in a cell goes on into it, as in Word: into its first cell
    /// coming from above or the left, its last cell from below or the right (Up and Down keep the caret's column).
    private func _enterNestedByArrow(_ i: Int, from key: NamedKey) {
        guard !_controller.readOnly, let enter = _w.onNestedTableEnter, i < _shownDocument.paragraphs.count,
              _shownDocument.paragraphs[i].isImage, _controller.isNestedTable(at: i) else { return }
        _syncLayoutIfNeeded()
        guard let r = imageRectOnScreen(i) else { return }
        if key == .left || key == .right {
            _w.onNestedTableEdge?(i, r, key == .right, _nestedFrame(i))
            return
        }
        let x = min(max(_stickyX ?? r.left + 1, r.left + 1), r.right - 1)
        enter(i, r, Offset(x, key == .down ? r.top + 1 : r.bottom - 1), _nestedFrame(i))
    }

    private func _moveLineEdge(home: Bool, extend: Bool) {
        _syncLayoutIfNeeded()
        let pos = _controller.caret
        let (start, end) = _layout.lineBounds(pos, _shownDocument)
        _controller.moveTo(RichPosition(paragraph: pos.paragraph, offset: home ? start : end), extend: extend)
    }

    /// ⌘⌫ on the Mac: the line's text before the caret goes.
    private func _deleteToLineStart() {
        _syncLayoutIfNeeded()
        let pos = _controller.caret
        let (start, _) = _layout.lineBounds(pos, _shownDocument)
        _controller.deleteBackward(toOffset: start)
    }

    private func _moveVertical(down: Bool, extend: Bool) {
        _syncLayoutIfNeeded()
        let pos = _controller.caret
        let rect = _layout.caretRect(pos, _shownDocument)
        let x = _stickyX ?? rect.left
        _stickyX = x
        if let next = _layout.verticalNeighbour(of: pos, x: x, down: down, _shownDocument) {
            _controller.moveTo(next, extend: extend)
        } else {
            _controller.moveTo(down ? _shownDocument.endPosition : .start, extend: extend)
        }
    }

    private func _movePage(down: Bool, extend: Bool) {
        _syncLayoutIfNeeded()
        let pos = _controller.caret
        let rect = _layout.caretRect(pos, _shownDocument)
        let x = _stickyX ?? rect.left
        _stickyX = x
        let step = max(40, _viewport.height - _w.padding.top - _w.padding.bottom) * 0.9
        let y = down ? rect.bottom + step : rect.top - step
        if y < 0 {
            _controller.moveTo(.start, extend: extend)
        } else if y >= _layout.totalHeight {
            _controller.moveTo(_shownDocument.endPosition, extend: extend)
        } else {
            _controller.moveTo(_layout.position(at: Offset(x, y), _shownDocument), extend: extend)
        }
        _scrollY += down ? step : -step
        _clampScroll()
        // (The view goes a screenful on only as far as the caret can
        // follow: on a page whose text ends near its top, Page Down left
        // the caret behind and showed the blank paper under it — seen
        // 2026-10-13 with two one-page documents.)
        _ensureCaretVisible()
    }

    /// The first layout, in slices of about 40 ms, one a frame, so the window answers while a long document opens
    /// (bug65649's paragraphs took 15 s in one piece, and the iPad showed the previous document all that time).
    /// True once complete; until then the next frame is asked for here.
    /// Where a prefix of `k` paragraphs may end: not inside a table or a frame, and not after a paragraph kept with the
    /// next (the layout of what follows can move what is before them), so the pages the prefix holds are the pages the
    /// whole document makes, bar its last.
    static func _openCut(_ doc: RichDocument, _ k: Int) -> Int {
        let ps = doc.paragraphs
        var k = max(1, min(k, ps.count))
        while k < ps.count {
            let a = ps[k - 1], b = ps[k]
            if a.cell != nil || a.style.keepNext || (a.style.frame != nil && b.style.frame != nil) { k += 1 } else { break }
        }
        return k
    }

    private func _syncLayoutSliced() -> Bool {
        SiteTiming.mark("sliced limit=\(String(describing: _openLimit)) tried=\(_openTried) width=\(_layout.width) docs=\(_controller.document.paragraphs.count) expected=\(_controller.paragraphsExpected) paged=\(_w.pageSetup != nil)")
        _layout.pageCountText = _controller.pageCountText
        var changes = _controller.drainChanges()
        var starting = false
        if _openLimit == nil, !_openTried, _layout.width > 0 {
            _openTried = true
            let doc = _controller.document
            // (A page that arrives in parts counts the parts still to come: its head alone may be a screen or two.)
            let expected = max(doc.paragraphs.count, _controller.paragraphsExpected)
            // (Whatever the change log holds, starting sets the prefix again from nothing: a part of a streamed page may
            // arrive before the first frame after the load, as it does where the frames are slow, and `extend` logs an
            // insertion and a change.)
            if expected >= Self.progressiveMinimum, _layout.theme.markup != .original {
                _openFull = expected
                // (A flow's first screen is a dozen paragraphs; a page's first sheet takes forty.)
                _openLimit = Self._openCut(doc, _w.pageSetup == nil ? 14 : 40)
                _openDrawn = false
                _openInputAt = 0
                starting = true
            }
        }
        if _openLimit != nil { return _syncLayoutProgressive(changes, starting: starting) }
        if !changes.isEmpty { _layout.apply(changes, paragraphCount: _shownDocument.paragraphs.count) }
        guard _layout.width > 0 else { return true }
        if _layout.ensureLaidOut(_shownDocument, until: DispatchTime.now().uptimeNanoseconds + 40_000_000) {
            opening = false
            // What a change would have done, held back while opening: the caret into view.
            _ensureCaretVisible()
            return true
        }
        DispatchQueue.main.async { [weak self] in self?._repaint.notifyListeners() }
        return false
    }

    /// The page while the first layout runs: blank paper the width of the first page and how far the layout is.
    private func _paintOpening(_ canvas: any Canvas, _ size: Size, fraction: Double) {
        if let bg = _w.backgroundColor {
            let paint = Paint()
            paint.color = bg
            paint.style = .fill
            canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint)
        }
        let px = _layout.theme.pixelsPerPoint * _layout.scale
        let setup = _w.pageSetup
        let pageW = min(size.width, setup.map { $0.width * px } ?? size.width)
        let pageH = setup.map { $0.height * px } ?? size.height
        let left = ((size.width - pageW) / 2).rounded()
        let paper = Paint()
        paper.color = _w.pageColor
        paper.style = .fill
        canvas.drawRect(Rect.fromLTWH(left, _w.padding.top, pageW, pageH), paper)
        let percent = Int((fraction * 100).rounded(.down))
        let tp = TextPainter(text: TextSpan(text: "Opening… \(percent)%", style: TextStyle(color: Color(0xFF6B6B6B), fontSize: 12 * px)),
                             textDirection: .ltr)
        tp.layout(minWidth: 0, maxWidth: pageW)
        tp.paint(canvas, Offset(left + (pageW - tp.width) / 2, _w.padding.top + min(pageH, size.height) / 3))
    }

    private func _syncLayoutIfNeeded() {
        if _controller.hasPendingChanges || _layout.count != _shownDocument.paragraphs.count {
            _syncLayout()
        }
        if _layout.width > 0 { _layout.ensureLaidOut(_shownDocument) }
    }

    /// The misspelled word under the caret, once its paragraph was checked.
    public func misspelling(at pos: RichPosition) -> Range<Int>? {
        _layout.misspelling(at: pos, _shownDocument)
    }

    // MARK: Clipboard

    private func _copy() {
        if let data = _controller.copySelectionData() {
            Clipboard.setData(data)
        }
    }

    private func _cut() {
        if let data = _controller.cutSelectionData() {
            Clipboard.setData(data)
        }
    }

    /// ⌘⇧V: the clipboard's text, in the style at the caret.
    private func _pastePlain() {
        Clipboard.getData(Clipboard.kTextPlain) { [weak self] data in
            guard let self, let text = data?.text, !text.isEmpty else { return }
            DispatchQueue.main.async {
                self._controller.insertText(text.replacingAll("\r\n", with: "\n"))
            }
        }
    }

    public func pastePlain() { _pastePlain() }
    public func paste() { _paste() }
    public func copy() { _copy() }
    public func cut() { _cut() }

    private func _paste() {
        Clipboard.getData(Clipboard.kAll) { [weak self] data in
            guard let self, let data, !data.isEmpty else { return }
            let c = self._controller!, before = c.revision
            if data.rtf != nil || data.html != nil || data.png != nil {
                c.paste(data: data)
                c.notePaste(data, mode: .keepSource, revisionBefore: before)
                return
            }
            guard let text = data.text, !text.isEmpty else { return }
            DispatchQueue.main.async {
                let before = c.revision
                c.paste(text: text.replacingAll("\r\n", with: "\n"))
                c.notePaste(data, mode: .keepSource, revisionBefore: before)
            }
        }
    }

    // MARK: Pointer

    /// The Paste Options button in canvas coordinates: just below and after the end of the last paste, as Word
    /// puts it; nil while there is none to show.
    private func _pasteButtonRect() -> Rect? {
        guard _w.onPasteOptions != nil, let p = _controller.pasteOptions, _layout.count > p.end.paragraph,
              p.end.paragraph < _shownDocument.paragraphs.count else { return nil }
        let r = _layout.canvasCaretRect(p.end, _shownDocument)
        return Rect.fromLTWH(r.right + 4, r.bottom + 2, 30, 20)
    }

    /// Opens the Paste Options menu under the button.
    private func _openPasteOptions() {
        guard let open = _w.onPasteOptions, let b = _pasteButtonRect(), let box = context?.findRenderObject() as? RenderBox else { return }
        open(box.localToGlobal(Offset(b.left + _originX, b.bottom + _w.padding.top - _scrollY)))
    }

    private func _balloon(at local: Offset) -> CommentMargin.Balloon? {
        let p = _canvasPoint(local)
        return _balloons.first { $0.rect.contains(p) }
    }

    /// The comment balloons as last painted, in window coordinates (for tests).
    public var commentBalloonsForTesting: [(id: String, rect: Rect)] {
        let at = (context?.findRenderObject() as? RenderBox)?.localToGlobal(Offset.zero) ?? Offset.zero
        return _balloons.map { ($0.id, $0.rect.shift(Offset(_originX + at.dx, _w.padding.top - _scrollY + at.dy))) }
    }

    /// Select Objects' box being dragged, from the press to the pointer, in canvas points.
    private var _marquee: (from: Offset, to: Offset)?

    /// The floating objects (picture paragraphs) Select Objects takes for a box from `a` to `b` (canvas points): every
    /// one drawn wholly inside it, or for a click (a box under 4 points across) the frontmost one drawn under the point.
    func objectsForMarquee(from a: Offset, to b: Offset) -> [(index: Int, id: String?)] {
        _syncLayoutIfNeeded()
        let doc = _controller.document
        // Every floating object as drawn: a picture paragraph, or a picture set in a line of text that floats clear of it
        // (several can be anchored in one paragraph).
        var drawn: [(o: (index: Int, id: String?), rect: Rect, z: Int64)] = []
        for i in doc.paragraphs.indices {
            let p = doc.paragraphs[i]
            if let image = p.image, image.float != nil, !image.isHiddenObject, let flow = _layout.imageRect(i), let c = _layout.floatCanvasRect(i, flow) {
                drawn.append(((i, nil), c, Self._stackKey(image)))
            }
            for (_, id) in _controller.inlineImageOffsets(in: i) {
                guard let image = p.inlineImages[id], image.float != nil, !image.isHiddenObject, let r = _layout.inlineFloatRect(i, id: id),
                      let c = _layout.floatCanvasRect(i, r) else { continue }
                drawn.append(((i, id), c, Self._stackKey(image)))
            }
        }
        let box = Rect.fromLTRB(min(a.dx, b.dx), min(a.dy, b.dy), max(a.dx, b.dx), max(a.dy, b.dy))
        if box.width < 4, box.height < 4 {
            // A click: the frontmost one under it.
            let front = drawn.filter { $0.rect.contains(a) }.max { $0.z < $1.z }
            return front.map { [$0.o] } ?? []
        }
        return drawn.filter { box.left <= $0.rect.left && box.top <= $0.rect.top && $0.rect.right <= box.right && $0.rect.bottom <= box.bottom }.map(\.o)
    }

    private func _canvasPoint(_ local: Offset) -> Offset {
        Offset(local.dx - _originX, local.dy + _scrollY - _w.padding.top)
    }

    /// For tests: the layout it draws, and a point of that drawing back in the editable's own coordinates.
    var layoutForTesting: RichLayout { _layout }
    public func localPointForTesting(canvas c: Offset) -> Offset { Offset(c.dx + _originX, c.dy - _scrollY + _w.padding.top) }

    /// The two ends of a touch selection as caret boxes in the editable's own
    /// coordinates; nil unless the last touch was a finger and text is selected.
    private func _selectionEnds() -> (start: Rect, end: Rect)? {
        guard _touchMode, _focus.hasFocus, _layout.width > 0, _layout.count > 0 else { return nil }
        let sel = _controller.selection
        guard !sel.isCollapsed, sel.block == nil, _controller.selectedImageIndex == nil else { return nil }
        _syncLayoutIfNeeded()
        func box(_ p: RichPosition) -> Rect {
            let c = _layout.canvasCaretRect(p, _shownDocument)
            return Rect.fromLTWH(c.left + _originX, c.top + _w.padding.top - _scrollY, max(c.width, 2), c.height)
        }
        return (box(sel.start), box(sel.end))
    }

    /// The caret's box when its knob is showing (a finger placed it).
    private func _caretHandleBox() -> Rect? {
        guard _touchMode, _caretHandleShown, _focus.hasFocus, !_controller.readOnly, _layout.width > 0, _layout.count > 0 else { return nil }
        let sel = _controller.selection
        guard sel.isCollapsed, sel.block == nil, _controller.selectedImageIndex == nil else { return nil }
        _syncLayoutIfNeeded()
        let c = _layout.canvasCaretRect(sel.focus, _shownDocument)
        return Rect.fromLTWH(c.left + _originX, c.top + _w.padding.top - _scrollY, max(c.width, 2), c.height)
    }

    private func _caretHandleHit(_ p: Offset) -> Bool {
        guard let r = _caretHandleBox() else { return false }
        let c = Offset(r.left, r.bottom + Self.knobRadius)
        return abs(p.dx - c.dx) <= 22 && p.dy >= r.top && p.dy <= c.dy + 22
    }

    /// Which end a finger at `p` is holding: 0 the start, 1 the end. The
    /// reach is a fingertip, below the caret where the knob hangs.
    private func _selectionHandleHit(_ p: Offset) -> Int? {
        guard let ends = _selectionEnds() else { return nil }
        var best: (k: Int, d: Double)? = nil
        for (k, r) in [ends.start, ends.end].enumerated() {
            let c = Offset(r.left, r.bottom + Self.knobRadius)
            guard abs(p.dx - c.dx) <= 22, p.dy >= r.top, p.dy <= c.dy + 22 else { continue }
            let d = abs(p.dx - c.dx) + abs(p.dy - c.dy)
            if best == nil || d < best!.d { best = (k, d) }
        }
        return best?.k
    }

    /// Asks the host for the edit menu at the selection (or the caret), or
    /// takes it away. The rect is clipped to what is on screen.
    private func _touchMenu(_ show: Bool) {
        guard let callback = _w.onTouchMenu else { return }
        let r = show ? _touchMenuRect() : nil
        _menuAt = r
        callback(r)
    }

    /// Where the edit menu is (in the window), while it is up: a view that moves the editor under it (a slide panned
    /// above the keyboard as it rises) moves the menu with it, or it is left floating where the caret was (iPad, 2026-11-29).
    private var _menuAt: Rect?
    private var _menuFollowQueued = false

    private func _menuFollow() {
        guard _menuAt != nil, !_menuFollowQueued else { return }
        _menuFollowQueued = true
        FrameCallbackScheduler.shared.addPostFrameCallback { [weak self] _ in
            guard let self else { return }
            self._menuFollowQueued = false
            guard self.mounted, let was = self._menuAt, let callback = self._w.onTouchMenu else { return }
            let now = self._touchMenuRect()
            if let now, abs(now.left - was.left) < 0.5, abs(now.top - was.top) < 0.5,
               abs(now.width - was.width) < 0.5, abs(now.height - was.height) < 0.5 { return }
            self._menuAt = now
            callback(now)
        }
    }

    /// The selection's (or the caret's) rect in the window, clipped to the editor's view; nil when none of it shows.
    private func _touchMenuRect() -> Rect? {
        guard _layout.width > 0, _layout.count > 0, let box = context?.findRenderObject() as? RenderBox, box.hasSize else { return nil }
        _syncLayoutIfNeeded()
        let sel = _controller.selection
        var rects = sel.isCollapsed ? [] : _layout.canvasSelectionRects(sel, _shownDocument)
        if rects.isEmpty { rects = [_layout.canvasCaretRect(sel.focus, _shownDocument)] }
        var r = rects[0]
        for q in rects.dropFirst() { r = Rect.fromLTRB(min(r.left, q.left), min(r.top, q.top), max(r.right, q.right), max(r.bottom, q.bottom)) }
        let local = Rect.fromLTWH(r.left + _originX, r.top + _w.padding.top - _scrollY, max(r.width, 2), r.height)
        let view = Rect.fromLTWH(0, 0, _viewport.width, _viewport.height)
        let l = max(local.left, view.left), t = max(local.top, view.top)
        let rr = min(local.right, view.right), b = min(local.bottom, view.bottom)
        guard rr > l, b > t else { return nil }
        let o = box.localToGlobal(Offset(l, t))
        return Rect.fromLTWH(o.dx, o.dy, rr - l, b - t)
    }

    /// A finger held still on text: the word under it is selected.
    private func _longPress(_ generation: Int, _ at: Offset, _ global: Offset) {
        guard generation == _longPressGen, let t = _touchScroll, !t.moved, _layout.width > 0 else { return }
        _longPressed = true
        _focus.requestFocus()
        _textInput?.show()
        _syncLayoutIfNeeded()
        // An object under the finger (a picture, shape, text box, chart, WordArt or SmartArt) is selected, as a tap selects it,
        // and its menu opens (Wrap Text, order, edit); elsewhere the word is.
        let pos = _layout.canvasPosition(at: _canvasPoint(at), _shownDocument)
        if let hit = _inlineImage(at: at) {
            _controller.selectInlineImage(in: hit.paragraph, id: hit.id)
        } else if let i = _floatingImage(at: at), _controller.pictureWrap(at: i)?.behind != true {
            _controller.selectImage(at: i)
        } else if pos.paragraph < _controller.document.paragraphs.count, _controller.document.paragraphs[pos.paragraph].isImage {
            _controller.selectImage(at: pos.paragraph)   // one standing in its own paragraph
        } else {
            _controller.selectWord(at: pos)
        }
        _caretHandleShown = false
        if _controller.hasSelection { _w.onSelectionGestureEnd?() }
        _repaint.notifyListeners()
        // The same menu a right click opens (text, a table cell, a picture); a host without one gets the edit menu.
        if let menu = _w.onContextMenu { menu(global) } else { _touchMenu(true) }
    }

    /// A finger held still on the selected object: the move it began is let go (the object stays where it was) and the
    /// object's menu opens, as a long press elsewhere opens it. A finger that has travelled is moving the object.
    private func _objectHold(_ generation: Int, _ global: Offset) {
        guard generation == _longPressGen, _moveDrag != nil, _dropPosition == nil else { return }
        let d = _moveDelta ?? Offset(0, 0)
        guard abs(d.dx) <= Self.holdSlop, abs(d.dy) <= Self.holdSlop else { return }
        _moveDrag = nil
        _moveDelta = nil
        _objectHeld = true
        _repaint.notifyListeners()
        if let menu = _w.onContextMenu { menu(global) } else { _touchMenu(true) }
    }

    /// How far a held finger may drift and still be a long press, in points (as Slides' TouchMenuTrigger).
    static let holdSlop = 8.0

    /// The right-click menu at `global` for what is under `local`: inside the selection it is about the selection,
    /// elsewhere the caret goes there first, as Word does.
    private func _openContextMenu(local: Offset, global: Offset) {
        _focus.requestFocus()
        if _layout.width > 0 {
            _syncLayoutIfNeeded()
            let pos = _layout.canvasPosition(at: _canvasPoint(local), _shownDocument)
            if !_controller.hasSelection || pos < _controller.selection.start || pos > _controller.selection.end {
                _controller.moveTo(pos, extend: false)
                if let hit = _inlineImage(at: local) { _controller.selectInlineImage(in: hit.paragraph, id: hit.id) }
            }
        }
        _w.onContextMenu?(global)
    }

    /// The selected picture's box in the editable's own coordinates, with
    /// the live drag size when one is under way.
    /// The floating picture at paragraph `i` (or its inline picture `id`) as drawn: its top and its paragraph's top, in points
    /// from the top of the page it is on (`RichDocumentController.setPictureMovesWithText`).
    private func _pictureSpot(_ i: Int, _ id: String?) -> (Double, Double)? {
        if _layout.width > 0 { _syncLayoutIfNeeded() }
        guard _layout.width > 0, i < _layout.count,
              let flow = id.map({ _layout.inlineFloatRect(i, id: $0) }) ?? _layout.imageRect(i),
              let picture = _layout.floatCanvasRect(i, flow),
              let paragraph = _layout.canvasRects(Rect.fromLTWH(0, _layout.geometry(i).textTop, 1, 0)).first else { return nil }
        let pt = _layout.theme.pixelsPerPoint * _layout.scale
        let page = _layout.pageRect(_layout.page(atCanvasY: picture.top)).top
        return ((picture.top - page) / pt, (paragraph.top - page) / pt)
    }

    private func _pictureCorner(_ i: Int, _ id: String?) -> (x: Double, y: Double)? {
        if _layout.width > 0 { _syncLayoutIfNeeded() }
        guard _layout.width > 0, _layout.pageSetup != nil, i < _layout.count,
              let flow = id.map({ _layout.inlineFloatRect(i, id: $0) }) ?? _layout.imageRect(i),
              let picture = _layout.floatCanvasRect(i, flow) else { return nil }
        let pt = _layout.theme.pixelsPerPoint * _layout.scale
        let page = _layout.pageRect(_layout.page(atCanvasY: picture.top))
        return ((picture.left - page.left) / pt, (picture.top - page.top) / pt)
    }

    /// How far one arrow press nudges a selected floating picture, in points.
    static let nudgeStep = 1.0

    private func _selectedImageBox(group: Bool = false) -> (index: Int, rect: Rect, inline: String?)? {
        if _layout.width > 0 { _syncLayoutIfNeeded() }
        guard _layout.width > 0 else { return nil }
        var canvas: Rect
        var index: Int
        var inline: String? = nil
        if let i = _controller.selectedImageIndex, let flow = _layout.imageRect(i), let c = _layout.floatCanvasRect(i, flow) {
            canvas = c; index = i
        } else if let hit = _controller.selectedInlineImage,
                  let c = _layout.inlineFloatRect(hit.paragraph, id: hit.id).flatMap({ _layout.floatCanvasRect(hit.paragraph, $0) })
                      ?? _layout.canvasSelectionRects(_controller.selection, _shownDocument).first {
            // (A picture set in a line of text: the box its character takes; one that floats, the box it is drawn in. Its
            // character has no box of its own then, so the float's is asked first: selobj's floats drew no frame.)
            canvas = c
            index = hit.paragraph; inline = hit.id
        } else { return nil }
        var rect = Rect.fromLTWH(canvas.left + _originX, canvas.top + _w.padding.top - _scrollY,
                                 canvas.width, canvas.height)
        if !group, inline == nil, let k = _controller.groupChild, let boxes = _controller.groupChildBoxes(at: index), boxes.indices.contains(k) {
            // A picked child of a group: its own box (handles, drag and size follow it, not the group).
            let pt = _layout.theme.pixelsPerPoint * _layout.scale, c = boxes[k]
            rect = Rect.fromLTWH(rect.left + c.left * pt, rect.top + c.top * pt, c.width * pt, c.height * pt)
        }
        if let d = _dragSize, !(group && _controller.groupChild != nil) { rect = Rect.fromLTWH(rect.left, rect.top, d.width, d.height) }
        if let d = _moveDelta, !(group && _controller.groupChild != nil) { rect = rect.shift(d) }
        return (index, rect, inline)
    }

    /// The boxes (editable coordinates) that draw a frame and eight handles: the selected picture's, then every object
    /// picked with it, floats set in a line of text included.
    func _framedObjects() -> [Rect] {
        var framed: [Rect] = []
        if let box = _selectedImageBox() { framed.append(box.rect) }
        guard !_controller.shapePicks.isEmpty else { return framed }
        for o in _controller.pickedObjects.dropFirst() {
            guard let flow = o.id.map({ _layout.inlineFloatRect(o.index, id: $0) }) ?? _layout.imageRect(o.index),
                  let c = _layout.floatCanvasRect(o.index, flow) else { continue }
            framed.append(Rect.fromLTWH(c.left + _originX, c.top + _w.padding.top - _scrollY, c.width, c.height))
        }
        return framed
    }

    /// The page's layout of the nested table at paragraph `i` (`RichLayout.boxFrame`).
    func _nestedFrame(_ i: Int) -> (layout: RichLayout, document: RichDocument)? {
        guard i < _shownDocument.paragraphs.count, let image = _shownDocument.paragraphs[i].image else { return nil }
        return _layout.boxFrame(of: image, _shownDocument)
    }

    /// The table nested in a cell under the point (editable coordinates) that opens for typing: its paragraph and drawn rect.
    private func _nestedTable(at local: Offset) -> (Int, Rect)? {
        guard _layout.width > 0 else { return nil }
        let doc = _shownDocument
        for i in doc.paragraphs.indices where doc.paragraphs[i].keptTable != nil && doc.paragraphs[i].isImage {
            if let r = imageRectOnScreen(i), r.contains(local), _controller.isNestedTable(at: i) { return (i, r) }
        }
        return nil
    }

    /// The floating picture of its own paragraph under the point (editable coordinates), if any: it is drawn away from
    /// its paragraph, so a press there lands on other text; the paragraph's index.
    private func _floatingImage(at local: Offset) -> Int? {
        guard _layout.width > 0 else { return nil }
        _syncLayoutIfNeeded()
        let canvasPoint = _canvasPoint(local)
        let doc = _shownDocument
        // (The one on top where they overlap: the highest in the stack, then the latest in the text — the paint's order.)
        var best: (z: Int64, i: Int)? = nil
        for i in doc.paragraphs.indices where doc.paragraphs[i].isImage && _controller.pictureWrap(at: i) != nil {
            guard let image = doc.paragraphs[i].image, !image.isHiddenObject, let flow = _layout.imageRect(i),
                  _layout.floatCanvasRect(i, flow)?.contains(canvasPoint) == true else { continue }
            let z = Self._stackKey(image)
            if best.map({ (z, i) > ($0.z, $0.i) }) ?? true { best = (z, i) }
        }
        return best?.i
    }

    /// The picture under a point (editable coordinates), one the reader can open: in line, floating or on a line of its own.
    func _picture(at local: Offset) -> ImageAttachment? {
        guard _layout.width > 0, _layout.count > 0 else { return nil }
        _syncLayoutIfNeeded()
        let doc = _shownDocument
        func openable(_ image: ImageAttachment) -> Bool {
            // (A drawing or a chart has no bytes of its own, only its markup: the layout draws it, its own text too.)
            !image.isHiddenObject && image.name != "table" && (image.hasPicture || image.sourceXML != nil)
        }
        if let k = _floatingImage(at: local), let image = doc.paragraphs[k].image, openable(image) { return image }
        if let hit = _inlineImage(at: local), let image = doc.paragraphs[hit.paragraph].inlineImages[hit.id], openable(image) { return image }
        let canvasPoint = _canvasPoint(local)
        let pos = _layout.canvasPosition(at: canvasPoint, doc)
        guard doc.paragraphs.indices.contains(pos.paragraph), let image = doc.paragraphs[pos.paragraph].image, openable(image),
              _controller.pictureWrap(at: pos.paragraph) == nil, let rect = _layout.imageRect(pos.paragraph),
              rect.contains(_layout.flowPoint(canvasPoint)) else { return nil }
        return image
    }

    /// Where a floating object stands in the paint's stack: behind-text ones under all others, then by height.
    static func _stackKey(_ image: ImageAttachment) -> Int64 {
        let z = RichLayout._stackHeight(image)
        let behind = image.sourceXML?.containsSubstring("behindDoc=\"1\"") == true || z < 0
        return behind ? z - (1 << 40) : z
    }

    /// The picture set in a line of text under the point (editable coordinates), if any.
    private func _inlineImage(at local: Offset) -> (paragraph: Int, id: String)? {
        guard _layout.width > 0 else { return nil }
        let doc = _shownDocument
        let pos = _layout.canvasPosition(at: _canvasPoint(local), doc)
        let canvasPoint = _canvasPoint(local)
        // A picture that floats clear of the text is hit where it is drawn, not at its anchor mark.
        // (The one on top where they overlap, as `_floatingImage` picks; one of those over it wins.)
        var best: (z: Int64, k: Int, n: Int, id: String)? = nil, n = 0
        for (k, p) in doc.paragraphs.enumerated() where !p.inlineImages.isEmpty {
            for (_, id) in _controller.inlineImageOffsets(in: k) where p.inlineImages[id]?.float != nil {
                n += 1
                guard let image = p.inlineImages[id], !image.isHiddenObject, let r = _layout.inlineFloatRect(k, id: id), _layout.floatCanvasRect(k, r)?.contains(canvasPoint) == true else { continue }
                let z = Self._stackKey(image)
                if best.map({ (z, k, n) > ($0.z, $0.k, $0.n) }) ?? true { best = (z, k, n, id) }
            }
        }
        if let best {
            if let own = _floatingImage(at: local), let image = doc.paragraphs[own].image, (Self._stackKey(image), own) > (best.z, best.k) { return nil }
            return (best.k, best.id)
        }
        for (offset, id) in _controller.inlineImageOffsets(in: pos.paragraph) where abs(offset - pos.offset) <= 1 {
            let sel = RichSelection(anchor: RichPosition(paragraph: pos.paragraph, offset: offset),
                                    focus: RichPosition(paragraph: pos.paragraph, offset: offset + 1))
            if _layout.canvasSelectionRects(sel, doc).contains(where: { $0.contains(canvasPoint) }) { return (pos.paragraph, id) }
        }
        return nil
    }

    /// Handle centres, clockwise from the top-left corner: 0 TL, 1 T, 2 TR,
    /// 3 R, 4 BR, 5 B, 6 BL, 7 L.
    private static func _handles(_ r: Rect) -> [Offset] {
        [Offset(r.left, r.top), Offset(r.center.dx, r.top), Offset(r.right, r.top), Offset(r.right, r.center.dy),
         Offset(r.right, r.bottom), Offset(r.center.dx, r.bottom), Offset(r.left, r.bottom), Offset(r.left, r.center.dy)]
    }

    /// The selected floating object's turn (radians, clockwise): its frame, handles and knob turn with it, as in Word.
    private func _frameTurn() -> Double {
        guard let i = _controller.selectedImageIndex, _controller.groupChild == nil,
              _controller.document.paragraphs.indices.contains(i), _controller.document.paragraphs[i].image?.float != nil else { return 0 }
        return _controller.objectRotation(at: i) * Double.pi / 180
    }

    /// `p` turned back about `c` by `a`: where it falls in an object's unturned frame.
    static func _unturn(_ p: Offset, about c: Offset, _ a: Double) -> Offset {
        guard a != 0 else { return p }
        let x = p.dx - c.dx, y = p.dy - c.dy
        return Offset(c.dx + x * cos(a) + y * sin(a), c.dy - x * sin(a) + y * cos(a))
    }

    /// The selected floating object's rotate knob, above its top edge as in Word: further up for a finger, so its reach
    /// stays clear of the top-middle size handle's. Nil for an object in line with the text (it turns by quarters only)
    /// and for a group's picked child.
    private func _rotateKnob() -> (center: Offset, index: Int, rect: Rect)? {
        guard !_controller.readOnly, let box = _selectedImageBox(), box.inline == nil, _controller.groupChild == nil,
              _controller.document.paragraphs.indices.contains(box.index),
              let image = _controller.document.paragraphs[box.index].image, image.float != nil,
              // (A chart's or diagram's frame has no rotate handle in Word.)
              !(image.sourceXML.map { $0.containsSubstring("drawingml/2006/chart") || $0.containsSubstring("drawingml/2006/diagram") } ?? false)
        else { return nil }
        return (Offset(box.rect.center.dx, box.rect.top - (_fingerHandles ? Self.touchKnobLift : Self.knobLift)), box.index, box.rect)
    }

    private func _rotateKnobHit(_ p: Offset) -> (center: Offset, index: Int, rect: Rect)? {
        guard let knob = _rotateKnob() else { return nil }
        let p = Self._unturn(p, about: knob.rect.center, _frameTurn())
        let reach = _fingerHandles ? DisplaySettings.touchTarget / 2 : Self.handleSize
        return abs(p.dx - knob.center.dx) <= reach && abs(p.dy - knob.center.dy) <= reach ? knob : nil
    }

    private func _beginRotate(_ knob: (center: Offset, index: Int, rect: Rect), _ p: Offset) {
        let c = knob.rect.center
        _rotateDrag = (knob.index, c, atan2(p.dy - c.dy, p.dx - c.dx), _controller.objectRotation(at: knob.index))
        _dragTurn = _rotateDrag?.base
        _dragging = false
    }

    /// The knob's turn for the pointer at `p`: the angle swept about the centre, in whole degrees (Shift: steps of 15, as Word).
    private func _turn(_ drag: (index: Int, center: Offset, startAngle: Double, base: Double), _ p: Offset) -> Double {
        let swept = (atan2(p.dy - drag.center.dy, p.dx - drag.center.dx) - drag.startAngle) * 180 / Double.pi
        var t = (drag.base + swept).truncatingRemainder(dividingBy: 360)
        if t < 0 { t += 360 }
        t = _chords.shift ? (t / 15).rounded() * 15 : t.rounded()
        return t >= 360 ? t - 360 : t
    }

    static let knobLift = 22.0
    static let touchKnobLift = DisplaySettings.touchTarget

    private func _handleHit(_ p: Offset, _ rect: Rect) -> Int? {
        // A finger's hit box is the shared touch target (44 pt, as Slides' handles), kept to half the picture's short
        // side so that neighbouring handles (half that apart) never share it and a small picture stays movable.
        let reach = _fingerHandles ? max(Self.handleSize, min(DisplaySettings.touchTarget, min(rect.width, rect.height) / 2) / 2) : Self.handleSize
        // (Every caller asks about the selected object's box: a turned object's handles turn with it.)
        let p = Self._unturn(p, about: rect.center, _frameTurn())
        for (k, c) in Self._handles(rect).enumerated() where abs(p.dx - c.dx) <= reach && abs(p.dy - c.dy) <= reach {
            return k
        }
        return nil
    }

    /// `_hoverHandle`'s value over the rotate knob.
    static let rotateHandle = 8

    private static func _cursor(forHandle k: Int) -> MouseCursor {
        switch k {
        case rotateHandle: return SystemMouseCursors.grab
        case 0, 4: return SystemMouseCursors.resizeUpLeftDownRight
        case 2, 6: return SystemMouseCursors.resizeUpRightDownLeft
        case 1, 5: return SystemMouseCursors.resizeUpDown
        default: return SystemMouseCursors.resizeLeftRight
        }
    }

    /// The check box under `local`: a content control's (paragraph, control id) or a legacy form field's (paragraph, nil,
    /// glyph offset). The point is over the glyph itself.
    private func _checkBox(at local: Offset) -> (paragraph: Int, id: Int?, offset: Int)? {
        guard _layout.width > 0, _layout.count > 0 else { return nil }
        _syncLayoutIfNeeded()
        let doc = _shownDocument
        let flow = _layout.flowPoint(_canvasPoint(local))
        let pos = _layout.canvasPosition(at: _canvasPoint(local), doc)
        guard pos.paragraph < doc.paragraphs.count, !doc.paragraphs[pos.paragraph].isImage else { return nil }
        for box in doc.paragraphs[pos.paragraph].checkBoxes {
            let l = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: box.range.lowerBound), doc)
            let r = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: box.range.upperBound), doc)
            if Self._over(flow, l, r) { return (pos.paragraph, box.id, box.range.lowerBound) }
        }
        for box in doc.paragraphs[pos.paragraph].formCheckBoxes {
            let l = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: box.offset), doc)
            let r = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: box.offset + 1), doc)
            if Self._over(flow, l, r) { return (pos.paragraph, nil, box.offset) }
        }
        return nil
    }

    /// Whether a flow point is over the text between two caret rects of one line: across, between them; down, the line's
    /// height. (Not one caret's: a legacy box's glyph is hidden behind its drawn square, and its caret is 0.1pt tall, so a
    /// click anywhere but that sliver missed the box.)
    static func _over(_ flow: Offset, _ l: Rect, _ r: Rect) -> Bool {
        flow.dx >= min(l.left, r.left) - 1 && flow.dx <= max(l.left, r.left) + 1
            && flow.dy >= min(l.top, r.top) && flow.dy <= max(l.top + l.height, r.top + r.height)
    }

    /// The drop-down under `local`, with the point (local) under its left end where its list opens.
    private func _dropDown(at local: Offset) -> (paragraph: Int, dropDown: RichDropDown, below: Offset)? {
        guard _w.onDropDown != nil, _layout.width > 0, _layout.count > 0 else { return nil }
        _syncLayoutIfNeeded()
        let doc = _shownDocument
        let flow = _layout.flowPoint(_canvasPoint(local))
        let pos = _layout.canvasPosition(at: _canvasPoint(local), doc)
        guard pos.paragraph < doc.paragraphs.count, !doc.paragraphs[pos.paragraph].isImage else { return nil }
        for d in doc.paragraphs[pos.paragraph].dropDowns where !d.entries.isEmpty || d.date != nil {
            let l = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: d.range.lowerBound), doc)
            let r = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: d.range.upperBound), doc)
            guard Self._over(flow, l, r) else { continue }
            let below = caretRectOnScreen(RichPosition(paragraph: pos.paragraph, offset: d.range.lowerBound))
                .map { Offset($0.left, $0.top + $0.height) } ?? local
            return (pos.paragraph, d, below)
        }
        return nil
    }

    /// Selects the placeholder of the text control under `local`, if the point is over one; whether it did.
    private func _selectPlaceholder(at local: Offset) -> Bool {
        guard _layout.width > 0, _layout.count > 0 else { return false }
        _syncLayoutIfNeeded()
        let doc = _shownDocument
        let flow = _layout.flowPoint(_canvasPoint(local))
        let pos = _layout.canvasPosition(at: _canvasPoint(local), doc)
        guard pos.paragraph < doc.paragraphs.count, !doc.paragraphs[pos.paragraph].isImage,
              let r = _controller.placeholderControl(at: pos) else { return false }
        let l = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: r.lowerBound), doc)
        let h = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: r.upperBound), doc)
        guard Self._over(flow, l, h) else { return false }
        _controller.selection = RichSelection(anchor: RichPosition(paragraph: pos.paragraph, offset: r.lowerBound),
                                              focus: RichPosition(paragraph: pos.paragraph, offset: r.upperBound))
        return true
    }

    private func _toggle(_ box: (paragraph: Int, id: Int?, offset: Int)) {
        if let id = box.id { _controller.toggleCheckBox(in: box.paragraph, control: id) }
        else { _controller.toggleFormCheckBox(in: box.paragraph, at: box.offset) }
        // (Under forms protection the box clicked is then the field Tab goes on from, as in Word.)
        if _controller.document.formsProtected {
            let i = box.paragraph, p = _controller.document.paragraphs[i]
            let r = box.id.flatMap { id in p.checkBoxes.first(where: { $0.id == id })?.range } ?? box.offset ..< box.offset + 1
            _controller.selection = RichSelection(anchor: RichPosition(paragraph: i, offset: r.lowerBound),
                                                  focus: RichPosition(paragraph: i, offset: r.upperBound))
        }
    }

    /// The note on the page under a point (its box in the editable's coordinates), if the page has painted one there.
    private func _noteBox(at local: Offset) -> (NoteReference, Rect)? {
        guard _w.onNoteActivate != nil, _layout.width > 0 else { return nil }
        let p = _canvasPoint(local)
        for (id, r) in _layout.noteRects where r.contains(p) {
            return (NoteReference(kind: .footnote, id: id), Rect.fromLTWH(r.left + _originX, r.top + _w.padding.top - _scrollY, r.width, r.height))
        }
        return nil
    }

    /// The note whose mark is at a body position, with the mark's box.
    private func _noteMark(at pos: RichPosition) -> NoteReference? {
        let doc = _shownDocument
        guard pos.paragraph < doc.paragraphs.count, !doc.paragraphs[pos.paragraph].isImage else { return nil }
        let para = doc.paragraphs[pos.paragraph]
        for o in [pos.offset, pos.offset - 1] where o >= 0 && o < para.length {
            if let n = para.style(at: o + 1).note { return n }
        }
        return nil
    }

    /// The link at a point in the editable, if the text there carries one.
    private func _link(at local: Offset) -> String? {
        guard _layout.width > 0, _layout.count > 0 else { return nil }
        _syncLayoutIfNeeded()
        let pos = _layout.canvasPosition(at: _canvasPoint(local), _shownDocument)
        let para = _shownDocument.paragraphs[pos.paragraph]
        guard !para.isImage, pos.offset < para.length else { return nil }
        // Only when the point is actually on the line's text, not past its end.
        let rect = _layout.caretRect(pos, _shownDocument)
        let (_, lineEnd) = _layout.lineBounds(pos, _shownDocument)
        let endRect = _layout.caretRect(RichPosition(paragraph: pos.paragraph, offset: lineEnd), _shownDocument)
        // Caret rectangles use text-flow coordinates; the canvas also
        // includes page margins and the column's horizontal offset.
        let x = _layout.flowPoint(_canvasPoint(local)).dx
        guard x <= endRect.left, x >= rect.left - 2 || pos.offset > 0 else { return nil }
        return para.style(at: pos.offset + 1).link
    }

    /// The table whose move handle is under a point of the editable, if any.
    private func _tableHandle(at local: Offset) -> String? {
        guard _layout.width > 0, _layout.count > 0 else { return nil }
        let canvas = _canvasPoint(local)
        if let t = _hoverTable, _layout.tableHandleRect(of: t)?.contains(canvas) == true { return t }
        // The handle stands above and left of the table's corner: look for the table just below and right of the point.
        let pt = _layout.theme.pixelsPerPoint * _layout.scale
        guard let t = _layout.table(at: _layout.flowPoint(Offset(canvas.dx + 11 * pt, canvas.dy + 11 * pt))) else { return nil }
        return _layout.tableHandleRect(of: t)?.contains(canvas) == true ? t : nil
    }

    /// A table's move handle in the editable's own coordinates (tests drive a click on it).
    func tableHandleRect(of table: String) -> Rect? {
        _syncLayoutIfNeeded()
        return _layout.tableHandleRect(of: table).map { $0.shift(Offset(_originX, _w.padding.top - _scrollY)) }
    }

    /// Paragraph `i`'s picture or block in the editable's own coordinates (tests drive a click on it).
    /// The caret's box at `pos` in this widget's own coordinates (tests click a character through it).
    func caretRectOnScreen(_ pos: RichPosition) -> Rect? {
        _syncLayoutIfNeeded()
        guard let c = _layout.canvasRects(_layout.caretRect(pos, _shownDocument)).first else { return nil }
        return Rect.fromLTWH(c.left + _originX, c.top + _w.padding.top - _scrollY, c.width, c.height)
    }

    /// Whether a point in this widget's own coordinates is on a table's column border, where a press starts a
    /// column resize (tests find the border through it). Reads the layout as it stands, laying nothing out.
    func isColumnBorder(at local: Offset) -> Bool {
        _layout.width > 0 && _layout.columnBorder(at: _layout.flowPoint(_canvasPoint(local))) != nil
    }

    func imageRectOnScreen(_ i: Int) -> Rect? {
        _syncLayoutIfNeeded()
        guard let flow = _layout.imageRect(i), let c = _layout.floatCanvasRect(i, flow) else { return nil }
        return Rect.fromLTWH(c.left + _originX, c.top + _w.padding.top - _scrollY, c.width, c.height)
    }

    private func _pointerHover(_ event: PointerEvent) {
        if _layout.width > 0, _layout.count > 0 {
            let onHandle = _tableHandle(at: event.localPosition)
            let table = onHandle ?? _layout.table(at: _layout.flowPoint(_canvasPoint(event.localPosition)))
            if table != _hoverTable || (onHandle != nil) != _hoverTableHandle {
                let repaint = table != _hoverTable
                setState { _hoverTable = table; _hoverTableHandle = onHandle != nil }
                if repaint { _repaint.notifyListeners() }
            }
        }
        var handle: Int? = nil
        var overImage = false
        if _rotateKnobHit(event.localPosition) != nil {
            handle = Self.rotateHandle
        } else if let box = _selectedImageBox() {
            handle = _handleHit(event.localPosition, box.rect)
            overImage = handle == nil && box.rect.contains(event.localPosition)
        }
        let border = handle == nil && !overImage && _layout.width > 0
            && _layout.columnBorder(at: _layout.flowPoint(_canvasPoint(event.localPosition))) != nil
        if border != _hoverColumnBorder { setState { _hoverColumnBorder = border } }
        let rowEdge = handle == nil && !overImage && !border && _layout.width > 0
            && _layout.rowBorder(at: _layout.flowPoint(_canvasPoint(event.localPosition))) != nil
        if rowEdge != _hoverRowBorder { setState { _hoverRowBorder = rowEdge } }
        let link = handle == nil && !overImage && !border && !rowEdge ? _link(at: event.localPosition) : nil
        let linkChanged = (link != nil) != (_hoverLink != nil)
        if link != _hoverLink {
            _hoverLink = link
            _w.onLinkHover?(link)
        }
        // Rebuild only when the cursor would change; a hover is a stream.
        if handle != _hoverHandle || overImage != _hoverOverImage || linkChanged {
            setState { _hoverHandle = handle; _hoverOverImage = overImage }
        }
    }

    // MARK: The Draw tab

    /// Whether this pointer draws while a Draw tool is in hand: a pen or the mouse's left button always, a finger when
    /// Draw with Touch is on (otherwise it scrolls the page as it always did).
    private func _inkPointer(_ event: PointerEvent) -> Bool {
        guard _controller.inkTool != nil, !_controller.readOnly, _layout.width > 0 else { return false }
        switch event.kind {
        case .touch: return _controller.inkWithTouch
        case .stylus, .invertedStylus: return true
        default: return event.buttons & 1 != 0
        }
    }

    private func _inkDown(_ event: PointerEvent) -> Bool {
        // A second finger gives the stroke up (it was a pinch coming).
        if event.kind == .touch, _inkLive != nil || _inkErasing != nil, _inkLive?.pointer != event.pointer {
            _inkLive = nil
            if _inkErasing != nil { _inkErasing = nil; _controller.endJoinedEdits() }
            _repaint.notifyListeners()
            return true
        }
        guard _inkPointer(event), let tool = _controller.inkTool else { return false }
        _focus.requestFocus()
        _syncLayoutIfNeeded()
        if tool == .eraser {
            _controller.beginJoinedEdits()
            _inkEraseLast = nil
            _inkErasing = (event.pointer, false)
            _inkEraseAt(event.localPosition, touch: event.kind == .touch)
        } else {
            _inkLive = (event.pointer, [_canvasPoint(event.localPosition)])
            _repaint.notifyListeners()
        }
        return true
    }

    private func _inkMove(_ event: PointerEvent) -> Bool {
        if let live = _inkLive, live.pointer == event.pointer {
            let p = _canvasPoint(event.localPosition)
            if let last = live.points.last, (last - p).distance < 1 { return true }
            _inkLive?.points.append(p)
            _repaint.notifyListeners()
            return true
        }
        if let e = _inkErasing, e.pointer == event.pointer {
            _inkEraseAt(event.localPosition, touch: event.kind == .touch)
            return true
        }
        return _inkLive != nil || _inkErasing != nil
    }

    private func _inkUp(_ event: PointerEvent) -> Bool {
        if let e = _inkErasing, e.pointer == event.pointer {
            _inkErasing = nil
            _controller.endJoinedEdits()
            return true
        }
        guard let live = _inkLive, live.pointer == event.pointer else { return _inkLive != nil || _inkErasing != nil }
        _inkLive = nil
        _syncLayoutIfNeeded()
        let pt = _layout.theme.pixelsPerPoint * _layout.scale
        let first = live.points[0]
        let origin = _layout.pageRect(_layout.page(atCanvasY: first.dy))
        var pts: [Double] = []
        for p in live.points { pts.append((p.dx - origin.left) / pt); pts.append((p.dy - origin.top) / pt) }
        if pts.count == 2 { pts += pts }   // a tap is a dot
        let hi = _controller.inkTool == .highlighter
        _controller.addInk(page: pts, color: hi ? Color(Int64(0x80000000) | Int64(_controller.inkColor.toARGB32() & 0xFFFFFF)) : _controller.inkColor,
                           width: hi ? _controller.highlighterWeight : _controller.penWeight, highlighter: hi,
                           at: _layout.canvasPosition(at: first, _shownDocument))
        _repaint.notifyListeners()
        return true
    }

    /// The eraser at `local`: every ink object whose stroke it touches is taken out, all of a drag as one undo step.
    private func _inkEraseAt(_ local: Offset, touch: Bool) {
        _syncLayoutIfNeeded()
        let p = _canvasPoint(local)
        let pt = _layout.theme.pixelsPerPoint * _layout.scale
        // A quick drag skips over strokes between two events: every few points of the way is tried, as if it were slow.
        let from = _inkEraseLast ?? p
        _inkEraseLast = p
        let steps = max(1, Int(((p - from).distance / (3 * pt)).rounded(.up)))
        var hits: [(paragraph: Int, id: String)] = []
        for k in 1 ... steps {
            let t = Double(k) / Double(steps)
            _inkHits(Offset(from.dx + (p.dx - from.dx) * t, from.dy + (p.dy - from.dy) * t), pt: pt, touch: touch, into: &hits)
        }
        if !hits.isEmpty, _controller.removeInk(hits) { _inkErasing?.hitAny = true; _syncLayoutIfNeeded(); _repaint.notifyListeners() }
    }

    private func _inkHits(_ p: Offset, pt: Double, touch: Bool, into hits: inout [(paragraph: Int, id: String)]) {
        for o in _controller.inkObjects() {
            guard let strokes = o.image.ink, let flow = _layout.inlineFloatRect(o.paragraph, id: o.id),
                  let box = _layout.floatCanvasRect(o.paragraph, flow), box.width > 0, box.height > 0 else { continue }
            // Where the eraser is on the object, in the object's own points (it may have been resized).
            let x = (p.dx - box.left) / pt * (o.image.width / (box.width / pt))
            let y = (p.dy - box.top) / pt * (o.image.height / (box.height / pt))
            if !hits.contains(where: { $0.id == o.id }), strokes.contains(where: { $0.touches(x: x, y: y, radius: touch ? 10 : 6) }) { hits.append((o.paragraph, o.id)) }
        }
    }

    /// A cancelled pointer (the window lost the pointer mid-press) ends
    /// every drag; nothing from it may hijack the next gesture.
    private func _pointerCancel(_ event: PointerEvent) {
        if _inkLive?.pointer == event.pointer { _inkLive = nil; _repaint.notifyListeners() }
        if _inkErasing?.pointer == event.pointer { _inkErasing = nil; _controller.endJoinedEdits() }
        _fingers[event.pointer] = nil
        _fingerNow[event.pointer] = nil
        if _fingerNow.count < 2 { _pinch = nil }
        _twist = nil
        if _fingers.isEmpty { _twoFingerActive = false }
        _twoFinger = nil
        let hadDrop = _dropPosition != nil || _columnDragWidths != nil || _rowDragHeight != nil || _dragSize != nil || _dragTurn != nil
        _dragging = false
        _touchScroll = nil
        _selHandle = nil
        _loupeAt = nil
        _longPressed = false
        _objectHeld = false
        _longPressGen += 1
        _unitDrag = nil
        _textDrag = nil
        _dropPosition = nil
        _handleDrag = nil
        _dragSize = nil
        _rotateDrag = nil
        _dragTurn = nil
        _moveDrag = nil
        _moveDelta = nil
        _tableDrag = nil
        _tableDragDelta = nil
        if let drag = _columnDrag {
            _columnDrag = nil
            _columnDragWidths = nil
            _layout.previewColumns(drag.table, nil, _shownDocument)
        }
        if _rowDrag != nil { _rowDrag = nil; _rowDragHeight = nil; _repaint.notifyListeners() }
        if hadDrop { _repaint.notifyListeners() }
    }

    private func _pointerDown(_ event: PointerEvent) {
        _noteOpeningInput()
        if let b = _pasteButtonRect(), b.contains(_canvasPoint(event.localPosition)) {
            _openPasteOptions()
            return
        }
        if _inkDown(event) { return }
        // A comment's card in the margin opens it for editing (left button or a finger).
        if event.kind == .touch || event.buttons & 1 != 0, !_chords.shift,
           let activate = _w.onCommentActivate, let b = _balloon(at: event.localPosition) {
            activate(b.id, Rect.fromLTWH(b.rect.left + _originX + event.position.dx - event.localPosition.dx,
                                         b.rect.top + _w.padding.top - _scrollY + event.position.dy - event.localPosition.dy,
                                         b.rect.width, b.rect.height))
            return
        }
        if _controller.selectingObjects, event.kind == .touch || event.buttons & 1 != 0 {
            let p = _canvasPoint(event.localPosition)
            _marquee = (p, p)
            _repaint.notifyListeners()
            return
        }
        _textDrag = nil
        _dropPosition = nil
        _touchMode = event.kind == .touch
        if _w.onDrawTable != nil, event.kind == .touch || event.buttons & 1 != 0 {
            _syncLayoutIfNeeded()
            _drawFrom = (event.localPosition, _layout.cellContaining(_layout.flowPoint(_canvasPoint(event.localPosition))))
            return
        }
        // The border pen or eraser: a press draws, whatever the pointer (a finger included).
        if _w.onCellEdge != nil, event.kind == .touch || event.buttons & 1 != 0 {
            _edgeStroke = nil
            _edgeLast = nil
            _w.onCellEdgeStroke?(true)
            _edgeToolAlong(event.localPosition)
            _edgeDragging = true
            return
        }
        // Insert > Shapes: the drag draws the shape, by mouse or by finger (a finger otherwise scrolls).
        if _controller.pendingShape != nil, !_controller.readOnly, event.kind == .touch || event.buttons & 1 != 0, _layout.width > 0 {
            _focus.requestFocus()
            _shapeDraw = (event.localPosition, event.localPosition)
            _dragging = false
            return
        }
        if event.kind == .touch {
            _momentumGeneration += 1   // a glide in progress stops under it
            _touchMenu(false)
            _fingers[event.pointer] = (event.localPosition, event.position)
            _fingerNow[event.pointer] = event.localPosition
            if _fingers.count >= 2 {
                _touchX = nil
                if _fingerNow.count >= 2, let pair = _pinchPair() { _pinch = pair; _armTwist() }
                // A second finger: what the first began (a scroll, a long press) is abandoned; if both lift in place
                // soon, it was a two-finger tap.
                _longPressGen += 1
                _touchScroll = nil
                _selHandle = nil
                _dragging = false
                _longPressed = false
                if _fingers.count == 2, !_twoFingerActive, let first = _fingers.first(where: { $0.key != event.pointer })?.value {
                    _twoFinger = (Date().timeIntervalSince1970, first.local, first.global)
                } else {
                    _twoFinger = nil
                }
                _twoFingerActive = true
                return
            }
            if let k = _selectionHandleHit(event.localPosition), let ends = _selectionEnds() {
                // A selection handle: the far end stays, the finger moves this one.
                let sel = _controller.selection
                let grabbed = k == 0 ? ends.start : ends.end
                _selHandle = (k == 0 ? sel.end : sel.start, event.localPosition.dy - (grabbed.top + grabbed.height / 2), false)
                _touchScroll = nil
                _dragging = false
                return
            }
            if _caretHandleHit(event.localPosition), let box = _caretHandleBox() {
                // The caret's own knob: the finger moves the caret.
                _selHandle = (nil, event.localPosition.dy - (box.top + box.height / 2), false)
                _touchScroll = nil
                _dragging = false
                return
            }
            if let knob = _rotateKnobHit(event.localPosition) {
                // The rotate knob: the finger turns the object about its centre.
                _beginRotate(knob, event.localPosition)
                _touchScroll = nil
                return
            }
            if let box = _selectedImageBox(), let k = _handleHit(event.localPosition, box.rect) {
                // A selected picture's size handle: the finger resizes it, as a mouse does.
                _handleDrag = (box.index, k, event.localPosition, box.rect.size, box.inline)
                _dragSize = box.rect.size
                _touchScroll = nil
                _dragging = false
                return
            }
            if let box = _selectedImageBox(group: true), box.rect.contains(Self._unturn(event.localPosition, about: box.rect.center, _frameTurn())),
               (_controller.pictureWrap(at: box.index, inline: box.inline) != nil || _controller.isInText(at: box.index, inline: box.inline)) {
                // The body of a selected floating picture: the finger moves it, as a mouse does (a tap that does not travel
                // is still a tap: a text box opens for editing).
                _moveDrag = (box.index, box.inline, event.localPosition)
                _moveDelta = Offset(0, 0)
                _touchScroll = nil
                _dragging = false
                // Held still, it is a long press: its menu, as on one not yet selected.
                _longPressGen += 1
                let generation = _longPressGen, downGlobal = event.position
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?._objectHold(generation, downGlobal) }
                return
            }
            // A finger scrolls; whether it was a tap (or a long press) is known later.
            _longPressed = false
            _longPressGen += 1
            let generation = _longPressGen, downAt = event.localPosition
            let downGlobal = event.position
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?._longPress(generation, downAt, downGlobal) }
            _touchScroll = (event.localPosition.dy, _scrollY, event.localPosition.dy, Date().timeIntervalSince1970, 0, false)
            _touchX = (event.localPosition.dx, _scrollX)
            _dragging = false
            return
        }
        if event.buttons & kSecondaryButton != 0 {
            // The event's position is already the view's: the menu goes there.
            _openContextMenu(local: event.localPosition, global: event.position)
            return
        }
        // ⌘-click follows a link while editing, as Word does; reading, a
        // plain click does, as a page does.
        if _chords.primary || _controller.readOnly || (_w.linkChordHeld?() ?? false), let link = _link(at: event.localPosition) {
            if let activate = _w.onLinkActivate { activate(link) } else { hostOpenURL?(link) }
            return
        }
        // A click on a check box control flips it, as Word does.
        if !_controller.readOnly, !_chords.shift, let box = _checkBox(at: event.localPosition) {
            _focus.requestFocus()
            _toggle(box)
            return
        }
        // A click on a drop-down opens its list, as Word's does.
        if !_controller.readOnly, !_chords.shift, !_chords.primary, let d = _dropDown(at: event.localPosition) {
            _focus.requestFocus()
            let shift = Offset(event.position.dx - event.localPosition.dx, event.position.dy - event.localPosition.dy)
            _w.onDropDown?(d.paragraph, d.dropDown, Offset(d.below.dx + shift.dx, d.below.dy + shift.dy))
            return
        }
        // A click on a text control's placeholder selects all of it, so typing replaces it, as in Word.
        if !_controller.readOnly, !_chords.shift, !_chords.primary, event.buttons & 1 != 0, _selectPlaceholder(at: event.localPosition) {
            _focus.requestFocus()
            return
        }
        if _chords.primary, !_chords.shift, event.buttons & 1 != 0, _layout.width > 0 {
            // ⌘-click selects the sentence, as in Word.
            _focus.requestFocus()
            _syncLayoutIfNeeded()
            _controller.selectSentence(at: _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument))
            if _controller.hasSelection { _w.onSelectionGestureEnd?() }
            return
        }

        if _chords.shift || _controller.selectMultiple, !_controller.readOnly, event.buttons & 1 != 0, _controller.selectedImageIndex != nil, let hit = _floatingImage(at: event.localPosition),
           hit != _controller.selectedImageIndex {
            // Shift-click on another floating shape: picks it along with the selected one, to group them.
            _focus.requestFocus()
            _controller.toggleShapePick(at: hit)
            return
        }

        if event.buttons & 1 != 0, let knob = _rotateKnobHit(event.localPosition) {
            _beginRotate(knob, event.localPosition)
            return
        }
        if let box = _selectedImageBox(group: true), _handleHit(event.localPosition, _selectedImageBox()?.rect ?? box.rect) == nil,
           box.rect.contains(Self._unturn(event.localPosition, about: box.rect.center, _frameTurn())),
           (_controller.pictureWrap(at: box.index, inline: box.inline) != nil || _controller.isInText(at: box.index, inline: box.inline)) {
            // The body of a selected floating picture: pressed and dragged, it moves.
            _moveDrag = (box.index, box.inline, event.localPosition)
            _moveDelta = Offset(0, 0)
            _dragging = false
            return
        }
        if let box = _selectedImageBox(), let k = _handleHit(event.localPosition, box.rect) {
            _handleDrag = (box.index, k, event.localPosition, box.rect.size, box.inline)
            _dragSize = box.rect.size
            _dragging = false
            return
        }
        if event.buttons & 1 != 0, let table = _tableHandle(at: event.localPosition) {
            // Word's table move handle: a click selects the whole table, a drag moves it (an inline table floats).
            _focus.requestFocus()
            _tableDrag = (table, event.localPosition)
            _tableDragDelta = nil
            return
        }
        if _layout.width > 0, let border = _layout.columnBorder(at: _layout.flowPoint(_canvasPoint(event.localPosition))),
           let widths = _layout.columnWidths(of: border.table) {
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            _columnDrag = (border.table, border.column, event.localPosition.dx / pt, widths)
            _dragging = false
            return
        }
        if _layout.width > 0, let edge = _layout.rowBorder(at: _layout.flowPoint(_canvasPoint(event.localPosition))) {
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            let canvas = _canvasPoint(event.localPosition)
            _rowDrag = (edge.table, edge.row, event.localPosition.dy / pt, edge.height, canvas.dy, edge.left, edge.right, canvas.dx)
            _rowDragHeight = edge.height
            _dragging = false
            return
        }
        _focus.requestFocus()
        _textInput?.show()
        guard event.buttons & 1 != 0 else { return }
        _syncLayoutIfNeeded()
        guard _layout.width > 0 else { return }
        if !_controller.readOnly, !_chords.shift, let (n, box) = _noteBox(at: event.localPosition) {
            _w.onNoteActivate?(n, box.shift( Offset(event.position.dx - event.localPosition.dx, event.position.dy - event.localPosition.dy)))
            return
        }
        let now = Date().timeIntervalSince1970
        let near = abs(event.localPosition.dx - _lastClickPos.dx) < 6
            && abs(event.localPosition.dy - _lastClickPos.dy) < 6
        _clickStreak = (now - _lastClickAt < 0.45 && near) ? _clickStreak + 1 : 1
        _lastClickAt = now
        _lastClickPos = event.localPosition
        let pos = _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument)
        _stickyX = nil
        switch _clickStreak {
        case 1:
            let sel = _controller.selection
            if !_chords.shift, _controller.hasSelection, sel.block == nil,
               pos > sel.start, pos < sel.end, _controller.selectedImageIndex == nil, _controller.selectedInlineImage == nil {
                // Pressing on selected text starts a drag of it, not a new
                // selection; the caret moves only if the press stays put.
                _textDrag = (event.localPosition, false)
                _dragging = false
                return
            }
            if !_chords.shift, !_controller.readOnly, let enter = _w.onNestedTableEnter, let (i, r) = _nestedTable(at: event.localPosition) {
                // W-TB-5: a click in a table nested in a cell types in the inner cell under it, as Word does.
                _dragging = false
                enter(i, r, event.localPosition, _nestedFrame(i))
                return
            }
            _dragging = true
            _controller.moveTo(pos, extend: _chords.shift)
            // A click on a picture set in a line of text selects it (with its handles), as on a picture of its own.
            if !_chords.shift, let hit = _inlineImage(at: event.localPosition) {
                _controller.selectInlineImage(in: hit.paragraph, id: hit.id)
                _dragging = false
            } else if !_chords.shift, let i = _floatingImage(at: event.localPosition), _controller.pictureWrap(at: i)?.behind != true {
                // A box or picture floating over the text (as boxes from an opened file do) is hit where it is drawn,
                // not through to the line under it, as a tap does. One behind the text leaves the click to the words.
                _controller.selectImage(at: i)
                _dragging = false
            }
        case 2:
            if !_controller.readOnly, let activate = _w.onNoteActivate, let n = _noteMark(at: pos) {
                _dragging = false
                let r = _layout.noteRects[n.id] ?? _layout.caretRect(pos, _shownDocument)
                activate(n, Rect.fromLTWH(r.left + _originX + event.position.dx - event.localPosition.dx, r.top + _w.padding.top - _scrollY + event.position.dy - event.localPosition.dy,
                                          max(r.width, 200), max(r.height, 20)))
                return
            }
            if let edit = _w.onHeaderFooterEdit,
               let kind = _layout.headerFooterZone(atCanvas: _canvasPoint(event.localPosition), _shownDocument) {
                _dragging = false
                edit(kind)
                return
            }
            _controller.selectWord(at: pos)
            _dragging = true
            _unitDrag = (_controller.selection, false)
        default:
            _controller.selectParagraph(at: pos)
            _dragging = true
            _unitDrag = (_controller.selection, true)
        }
    }

    private func _pointerMove(_ event: PointerEvent) {
        _noteOpeningInput()
        if _inkMove(event) { return }
        if _drawFrom != nil { return }
        if let m = _marquee {
            _marquee = (m.from, _canvasPoint(event.localPosition))
            _repaint.notifyListeners()
            return
        }
        if _edgeDragging, _w.onCellEdge != nil { _edgeToolAlong(event.localPosition); return }
        if _shapeDraw != nil {
            _shapeDraw?.now = event.localPosition
            return
        }
        if event.kind == .touch, _twoFingerActive {
            _fingerNow[event.pointer] = event.localPosition
            if _twist != nil, _updateTwist() {
                // Turning the selected object: the page stays where it is.
                _twoFinger = nil
                _pinch = _pinchPair()
                return
            }
            if let last = _pinch, let now = _pinchPair() {
                // Two fingers: the page follows their midpoint, and spreading or pinching them zooms it.
                _momentumGeneration += 1
                let before = (_scrollX, _scrollY)
                _scrollX += last.mid.dx - now.mid.dx
                _scrollY += last.mid.dy - now.mid.dy
                _clampScroll()
                if before != (_scrollX, _scrollY) { _repaint.notifyListeners() }
                // (A pinch too slow to count yet keeps its first distance, so it adds up.)
                _pinch = (last.distance, now.mid)
                if last.distance > 0, now.distance > 0, let zoom = _w.onPinch, abs(now.distance / last.distance - 1) > 0.004 {
                    _pinch = now
                    zoom(now.distance / last.distance)
                } else if _w.onPinch == nil {
                    _pinch = now
                }
            }
            // Two fingers are down: a tap only while neither travels.
            if let start = _fingers[event.pointer]?.local,
               abs(event.localPosition.dx - start.dx) > 12 || abs(event.localPosition.dy - start.dy) > 12 {
                _twoFinger = nil
            }
            return
        }
        if let h = _selHandle, _layout.width > 0 {
            // The finger holds the knob below the line; the position is the line it is on.
            let y = event.localPosition.dy
            if y < 30 { _scrollY -= 12 } else if y > _viewport.height - 30 { _scrollY += 12 }
            _clampScroll()
            let pos = _layout.canvasPosition(at: _canvasPoint(Offset(event.localPosition.dx, y - h.grabDY)), _shownDocument)
            if let fixed = h.fixed {
                _controller.selection = RichSelection(anchor: fixed, focus: pos)
            } else {
                _controller.moveTo(pos, extend: false)
            }
            _selHandle?.moved = true
            _loupeAt = event.localPosition
            _repaint.notifyListeners()
            return
        }
        if var t = _touchScroll {
            if _longPressed { return }   // held to select: the finger no longer scrolls
            let y = event.localPosition.dy
            let now = Date().timeIntervalSince1970
            let x = event.localPosition.dx
            if !t.moved, abs(y - t.startY) > 8 || (_maxScrollX > 0 && _touchX.map { abs(x - $0.start) > 8 } == true) {
                // Past the tap slop: the scroll starts from here, no jump.
                t.moved = true
                t.startY = y
                t.scrollStart = _scrollY
                _touchX = (x, _scrollX)
            }
            if t.moved, _maxScrollX > 0, let tx = _touchX {
                let beforeX = _scrollX
                _scrollX = tx.scrollStart - (x - tx.start)
                _clampScroll()
                if _scrollX != beforeX { _repaint.notifyListeners() }
            }
            if t.moved {
                let before = _scrollY
                _scrollY = t.scrollStart - (y - t.startY)
                _clampScroll()
                let dt = max(0.001, now - t.lastTime)
                let perFrame = -(y - t.lastY) / dt * 0.016
                t.velocity = t.velocity * 0.4 + perFrame * 0.6
                if _scrollY != before { _repaint.notifyListeners() }
            }
            t.lastY = y
            t.lastTime = now
            _touchScroll = t
            return
        }
        if let drag = _textDrag {
            guard event.buttons & 1 != 0, _layout.width > 0 else { return }
            if !drag.active {
                let moved = abs(event.localPosition.dx - drag.start.dx) > 4 || abs(event.localPosition.dy - drag.start.dy) > 4
                guard moved else { return }
                setState { _textDrag = (drag.start, true) }   // the cursor changes
            }
            let y = event.localPosition.dy
            if y < 0 { _scrollY -= min(40, -y) } else if y > _viewport.height { _scrollY += min(40, y - _viewport.height) }
            _clampScroll()
            let pos = _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument)
            if pos != _dropPosition {
                _dropPosition = pos
                _repaint.notifyListeners()
            }
            return
        }
        if let drag = _columnDrag {
            // The dragged edge moves; the next column gives or takes the
            // difference so the table keeps its width, the last column
            // just grows or shrinks. Nothing narrower than 12pt.
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            var dx = event.localPosition.dx / pt - drag.startX
            var w = drag.widths
            let k = drag.column
            let hasNext = k + 1 < w.count
            dx = max(dx, 12 - w[k])
            if hasNext { dx = min(dx, w[k + 1] - 12) }
            else { dx = min(dx, _layout.width / pt - w.reduce(0, +)) }
            w[k] += dx
            if hasNext { w[k + 1] -= dx }
            _columnDragWidths = w
            _layout.previewColumns(drag.table, w, _shownDocument)
            _repaint.notifyListeners()
            return
        }
        if let drag = _tableDrag {
            let d = Offset(event.localPosition.dx - drag.start.dx, event.localPosition.dy - drag.start.dy)
            if _tableDragDelta != nil || abs(d.dx) > 4 || abs(d.dy) > 4 {
                _tableDragDelta = d
                _repaint.notifyListeners()
            }
            return
        }
        if let drag = _moveDrag {
            // (A drawing In Line with Text, or a picture alone in its paragraph, stands in the text: dragged, it moves in the
            // text, to the caret shown where it would drop, as Word moves it; pressed without moving, it is only clicked.)
            if _controller.isInText(at: drag.index, inline: drag.inline) {
                let moved = abs(event.localPosition.dx - drag.start.dx) > 4 || abs(event.localPosition.dy - drag.start.dy) > 4
                guard moved || _dropPosition != nil, _layout.width > 0 else { return }
                let pos = _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument)
                if pos != _dropPosition {
                    _dropPosition = pos
                    _repaint.notifyListeners()
                }
                return
            }
            _moveDelta = Offset(event.localPosition.dx - drag.start.dx, event.localPosition.dy - drag.start.dy)
            _repaint.notifyListeners()
            return
        }
        if let drag = _rowDrag {
            // The row's bottom border follows the pointer; a guide line shows where it will land. Never under 6 pt.
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            _rowDragHeight = max(6, drag.height + event.localPosition.dy / pt - drag.startY)
            _repaint.notifyListeners()
            return
        }
        if let drag = _rotateDrag {
            _dragTurn = _turn(drag, event.localPosition)
            _repaint.notifyListeners()
            return
        }
        if let drag = _handleDrag {
            // Never below 8px, never wider than the column. (A turned object's handle is dragged along its own axes.)
            let q = Self._unturn(event.localPosition, about: drag.start, _frameTurn())
            let dx = q.dx - drag.start.dx
            let dy = q.dy - drag.start.dy
            let resized = PictureResize.size(from: drag.size, handle: drag.handle, dx: dx, dy: dy,
                                             keepAspect: _controller.pictureAspectLock, maxWidth: _layout.width)
            let (w, h) = (resized.width, resized.height)
            _dragSize = Size(w.rounded(), h.rounded())
            _repaint.notifyListeners()
            return
        }
        guard _dragging, event.buttons & 1 != 0, _layout.width > 0 else { return }
        // Autoscroll when dragging past the edges.
        let y = event.localPosition.dy
        if y < 0 { _scrollY -= min(40, -y) } else if y > _viewport.height { _scrollY += min(40, y - _viewport.height) }
        _clampScroll()
        let pos = _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument)
        if let unit = _unitDrag {
            _controller.extendSelection(to: pos, byParagraph: unit.paragraphs, from: unit.origin)
        } else {
            _controller.moveTo(pos, extend: true)
        }
    }

    /// Where a table dragged by its move handle by `d` (canvas pixels) stands, as Word sets it: measured from the
    /// column and its paragraph, keeping the rest of the old position (distances from text, overlap).
    func tablePositionAfterDrag(_ table: String, by d: Offset) -> String {
        let style = _controller.document.tableStyles[table]
        let pt = _layout.theme.pixelsPerPoint * _layout.scale
        var p = TablePosition(xml: style?.keptPosition) ?? TablePosition()
        // A place given as a distance keeps what it is measured from and moves by the drag; one given by an align
        // (or an inline table) becomes a distance from the column and the paragraph.
        if p.horizontalAlign != nil || style?.keptPosition == nil {
            p.horizontalAlign = nil
            p.horizontalFrom = .column
            p.x = style?.floatX != nil && (style?.floatXAnchor ?? "text") == "text" ? style!.floatX! : (_layout.tableOrigin(of: table)?.dx ?? 0) / pt
        }
        if p.verticalAlign != nil || style?.keptPosition == nil {
            p.verticalAlign = nil
            p.verticalFrom = .paragraph
            p.y = 0
        }
        p.x = ((p.x + d.dx / pt) * 20).rounded() / 20
        p.y = ((p.y + d.dy / pt) * 20).rounded() / 20
        return p.xml
    }

    private func _pointerUp(_ event: PointerEvent) {
        if _inkUp(event) { return }
        if let m = _marquee {
            _marquee = nil
            let picked = objectsForMarquee(from: m.from, to: _canvasPoint(event.localPosition))
            if !picked.isEmpty { _controller.pickObjects(picked) }
            _repaint.notifyListeners()
            return
        }
        if let d = _drawFrom {
            _drawFrom = nil
            _w.onDrawTable?(d.cell, event.localPosition.dx - d.local.dx, event.localPosition.dy - d.local.dy)
            return
        }
        if _edgeDragging { _edgeDragging = false; _edgeStroke = nil; _edgeLast = nil; _w.onCellEdgeStroke?(false); return }
        if event.kind == .touch {
            _fingers[event.pointer] = nil
            _fingerNow[event.pointer] = nil
            if _fingerNow.count < 2 { _pinch = nil; _endTwist() }
            if _objectHeld { _objectHeld = false; return }
            if _twoFingerActive {
                if _fingers.isEmpty {
                    _twoFingerActive = false
                    if let two = _twoFinger, Date().timeIntervalSince1970 - two.at < 0.6 {
                        _twoFinger = nil
                        _openContextMenu(local: two.local, global: two.global)
                    }
                    _twoFinger = nil
                }
                return
            }
        }
        if let h = _selHandle {
            _selHandle = nil
            _loupeAt = nil
            _w.onSelectionGestureEnd?()
            _repaint.notifyListeners()
            // A dragged caret just stays; a tap on its knob, or a range handle, asks for the menu.
            if h.fixed != nil || !h.moved { _touchMenu(true) }
            return
        }
        if let t = _touchScroll {
            _touchScroll = nil
            _longPressGen += 1
            if _longPressed { _longPressed = false; return }
            if t.moved {
                if abs(t.velocity) > 1 {
                    _momentumGeneration += 1
                    _glide(_momentumGeneration, velocity: t.velocity)
                }
            } else if _layout.width > 0 {
                // A tap: reading, a link opens; editing, the caret goes there (a finger cannot hover, so the link
                // card the caret under a link raises is how it is opened, edited or removed), as a click does.
                if _controller.readOnly, let link = _link(at: event.localPosition) {
                    if let activate = _w.onLinkActivate { activate(link) } else { hostOpenURL?(link) }
                    return
                }
                if _controller.readOnly, let open = _w.onPictureActivate, let image = _picture(at: event.localPosition) {
                    open(image)
                    return
                }
                if !_controller.readOnly, let box = _checkBox(at: event.localPosition) {
                    _focus.requestFocus()
                    _toggle(box)
                    return
                }
                if !_controller.readOnly, let d = _dropDown(at: event.localPosition) {
                    _focus.requestFocus()
                    let shift = Offset(event.position.dx - event.localPosition.dx, event.position.dy - event.localPosition.dy)
                    _w.onDropDown?(d.paragraph, d.dropDown, Offset(d.below.dx + shift.dx, d.below.dy + shift.dy))
                    return
                }
                if !_controller.readOnly, _selectPlaceholder(at: event.localPosition) {
                    _focus.requestFocus()
                    return
                }
                _syncLayoutIfNeeded()
                if !_controller.readOnly, let (n, box) = _noteBox(at: event.localPosition) {
                    _w.onNoteActivate?(n, box.shift(Offset(event.position.dx - event.localPosition.dx, event.position.dy - event.localPosition.dy)))
                    return
                }
                if _controller.selectMultiple, !_controller.readOnly, _controller.selectedImageIndex != nil,
                   let hit = _floatingImage(at: event.localPosition), hit != _controller.selectedImageIndex {
                    // Select Multiple: a tap on another floating shape picks it along with the selected one (or drops it again).
                    _focus.requestFocus()
                    _controller.toggleShapePick(at: hit)
                    return
                }
                _focus.requestFocus()
                _textInput?.show()
                let pos = _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument)
                let now = Date().timeIntervalSince1970
                let again = now - _lastTap.at < 0.4
                    && abs(event.localPosition.dx - _lastTap.pos.dx) < 24 && abs(event.localPosition.dy - _lastTap.pos.dy) < 24
                if again {
                    // A second tap in the same place: the word.
                    _lastTap = (0, Offset(-100, -100))
                    _controller.selectWord(at: pos)
                    if _controller.hasSelection { _w.onSelectionGestureEnd?() }
                    _touchMenu(true)
                } else {
                    _lastTap = (now, event.localPosition)
                    // A tap on the caret itself asks for the menu, as on iOS text.
                    let onCaret = _controller.selection.isCollapsed && _controller.caret == pos
                    _controller.moveTo(pos, extend: false)
                    _caretHandleShown = true
                    // A tap on a picture set in a line of text, or floating clear of it, selects it (with its handles),
                    // as a click does.
                    if let hit = _inlineImage(at: event.localPosition) {
                        _controller.selectInlineImage(in: hit.paragraph, id: hit.id)
                        _caretHandleShown = false
                    } else if let i = _floatingImage(at: event.localPosition) {
                        _controller.selectImage(at: i)
                        _caretHandleShown = false
                    }
                    if onCaret { _touchMenu(true) }
                }
            }
            return
        }
        if let drag = _textDrag {
            _textDrag = nil
            _dropPosition = nil
            if _layout.width > 0 {
                if drag.active {
                    let pos = _layout.canvasPosition(at: _canvasPoint(event.localPosition), _shownDocument)
                    _controller.moveSelection(to: pos, copy: _chords.alt)
                    setState {}   // back to the I-beam
                } else {
                    _controller.moveTo(_layout.canvasPosition(at: _canvasPoint(drag.start), _shownDocument), extend: false)
                }
            }
            _repaint.notifyListeners()
            return
        }
        let wasDragging = _dragging
        _dragging = false
        _unitDrag = nil
        if wasDragging { _w.onSelectionGestureEnd?() }   // a bare click too: the painter paints its word
        if let drag = _columnDrag {
            _columnDrag = nil
            let final = _columnDragWidths
            _columnDragWidths = nil
            _layout.previewColumns(drag.table, nil, _shownDocument)
            if let final, final != drag.widths {
                _controller.setTableColumnWidths(drag.table, final)
            } else {
                // No edit follows to re-lay the table out: do it now, or a
                // hover before the next paint finds no painters.
                _syncLayoutIfNeeded()
            }
            _repaint.notifyListeners()
            return
        }

        if let draw = _shapeDraw {
            _shapeDraw = nil
            _syncLayoutIfNeeded()
            let a = _canvasPoint(draw.start), b = _canvasPoint(draw.now)
            let page = _layout.page(atCanvasY: a.dy), origin = _layout.pageRect(page)
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            // A bare click makes the usual size with its top left corner at the click; a drag makes the box it covers.
            let dragged = abs(b.dx - a.dx) >= 4 * pt && abs(b.dy - a.dy) >= 4 * pt
            let w = dragged ? abs(b.dx - a.dx) / pt : 96, h = dragged ? abs(b.dy - a.dy) / pt : 72
            let x = (min(a.dx, b.dx) - origin.left) / pt, y = (min(a.dy, b.dy) - origin.top) / pt
            _controller.placePendingShape(x: max(0, x.rounded()), y: max(0, y.rounded()), width: w.rounded(), height: h.rounded(),
                                          at: _layout.canvasPosition(at: a, _shownDocument))
            _repaint.notifyListeners()
            return
        }
        if let drag = _moveDrag, let drop = _dropPosition {
            // A drawing dragged in the text stands where it was dropped.
            _moveDrag = nil
            _moveDelta = nil
            _dropPosition = nil
            if let id = drag.inline {
                _controller.moveInlinePicture(in: drag.index, id: id, to: drop)
            } else {
                _controller.movePictureParagraph(at: drag.index, to: drop)
            }
            _repaint.notifyListeners()
            return
        }
        if let drag = _tableDrag {
            let d = _tableDragDelta
            _tableDrag = nil
            _tableDragDelta = nil
            if let d { _controller.setTablePosition(of: drag.table, tablePositionAfterDrag(drag.table, by: d)) }
            else { _controller.selectTable(drag.table) }
            _repaint.notifyListeners()
            return
        }
        if let drag = _moveDrag {
            let d = _moveDelta ?? Offset(0, 0)
            _moveDrag = nil
            let box = _selectedImageBox(group: true)
            _moveDelta = nil
            let childRect = _controller.groupChild != nil ? _selectedImageBox()?.rect : nil
            if d.dx == 0, d.dy == 0, drag.inline == nil, childRect == nil, let box, let click = _controller.onSelectedObjectClick {
                // A click or tap that stays put on the selected object: the host may take it into a part of it (a SmartArt node).
                let pt = _layout.theme.pixelsPerPoint * _layout.scale
                if click(drag.index, Offset((drag.start.dx - box.rect.left) / pt, (drag.start.dy - box.rect.top) / pt)) {
                    _repaint.notifyListeners()
                    return
                }
            }
            if d.dx == 0, d.dy == 0, drag.inline == nil, let cr = childRect, cr.contains(drag.start), let enter = _w.onTextBoxEnter,
               _controller.groupChildTextDocument() != nil {
                enter(drag.index, nil, cr)   // a second click on the picked child types into it
                return
            }
            if d.dx == 0, d.dy == 0, let box, drag.inline == nil, _controller.groupChildBoxes(at: drag.index) != nil {
                // A click on the selected group goes into it: the child under the point is picked.
                let pt = _layout.theme.pixelsPerPoint * _layout.scale
                _controller.pickGroupChild(at: drag.index, point: Offset((drag.start.dx - box.rect.left) / pt, (drag.start.dy - box.rect.top) / pt))
                _repaint.notifyListeners()
                return
            }
            if d.dx == 0, d.dy == 0, box != nil, _w.onTextBoxEnter != nil, _controller.textBoxDocument(at: drag.index, inline: drag.inline) == nil {
                _controller.giveShapeText(at: drag.index, inline: drag.inline)   // a plain shape takes text when entered
            }
            if d.dx == 0, d.dy == 0, let box, drag.inline == nil, let enter = _w.onNestedTableEnter, _controller.isNestedTable(at: drag.index) {
                enter(drag.index, box.rect, drag.start, _nestedFrame(drag.index))   // (a nested table picked as an object: the caret goes where clicked)
                return
            }
            if d.dx == 0, d.dy == 0, let box, let enter = _w.onTextBoxEnter, _controller.textBoxDocument(at: drag.index, inline: drag.inline) != nil {
                enter(drag.index, drag.inline, box.rect)
                return
            }
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            if drag.inline == nil, _controller.groupChild != nil, childRect?.contains(drag.start) == true {
                // A child of the group is picked: it moves, the group's other children stay.
                if d.dx != 0 || d.dy != 0 { _controller.editGroupChild(.move(dx: Int((d.dx / pt * 12700).rounded()), dy: Int((d.dy / pt * 12700).rounded()))) }
                _repaint.notifyListeners()
                return
            }
            _controller.movePicture(at: drag.index, inline: drag.inline, dx: (d.dx / pt).rounded(), dy: (d.dy / pt).rounded())
            _repaint.notifyListeners()
            return
        }
        if let drag = _rowDrag {
            _rowDrag = nil
            let final = _rowDragHeight
            _rowDragHeight = nil
            if let final, abs(final - drag.height) >= 0.5 { _controller.setRowHeight(table: drag.table, row: drag.row, points: final) }
            _repaint.notifyListeners()
            return
        }
        if let drag = _rotateDrag {
            let turn = _dragTurn ?? drag.base
            _rotateDrag = nil
            _dragTurn = nil
            _controller.setRotation(at: drag.index, degrees: turn)
            _repaint.notifyListeners()
            return
        }
        if let drag = _handleDrag, let size = _dragSize {
            _handleDrag = nil
            _dragSize = nil
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            if drag.inline == nil, _controller.groupChild != nil {
                _controller.editGroupChild(.resize(cx: Int((size.width / pt * 12700).rounded()), cy: Int((size.height / pt * 12700).rounded())))
            } else if let id = drag.inline {
                _controller.setInlineImageSize(in: drag.index, id: id, width: size.width / pt, height: size.height / pt)
            } else {
                _controller.setImageSize(at: drag.index, width: size.width / pt, height: size.height / pt)
            }
            _repaint.notifyListeners()
        }
    }

    private func _pointerSignal(_ event: PointerSignalEvent) {
        _noteOpeningInput()
        guard let scroll = event as? PointerScrollEvent else { return }
        if let zoom = _w.onWheelZoom, _chords.control || _chords.meta {
            zoom(scroll.scrollDelta.dy)
            return
        }
        _momentumGeneration += 1   // a wheel tick ends any trackpad glide
        let before = (_scrollX, _scrollY)
        _scrollY += scroll.scrollDelta.dy
        _scrollX += scroll.scrollDelta.dx
        _clampScroll()
        if before != (_scrollX, _scrollY) { _repaint.notifyListeners() }
    }

    // A trackpad scrolls as a pan gesture on macOS (the embedder sends
    // pan-zoom events for anything with a phase, and drops the system's
    // momentum events for the framework to make its own), so the content
    // follows the fingers here and glides on after they lift.
    private func _panZoomStart(_ event: PointerPanZoomStartEvent) {
        _momentumGeneration += 1
        _panVelocity = 0
        _panLastTime = event.timeStamp
    }

    private func _panZoomUpdate(_ event: PointerPanZoomUpdateEvent) {
        _noteOpeningInput()
        let before = (_scrollX, _scrollY)
        _scrollY -= event.panDelta.dy
        _scrollX -= event.panDelta.dx
        _clampScroll()
        if let last = _panLastTime {
            let dt = max(1, Double((event.timeStamp - last).components.attoseconds) / 1e15)   // ms
            let perFrame = -event.panDelta.dy / dt * 16
            _panVelocity = _panVelocity * 0.4 + perFrame * 0.6
        }
        _panLastTime = event.timeStamp
        if before != (_scrollX, _scrollY) { _repaint.notifyListeners() }
    }

    private func _panZoomEnd(_ event: PointerPanZoomEndEvent) {
        _panLastTime = nil
        guard abs(_panVelocity) > 1 else { return }
        _momentumGeneration += 1
        _glide(_momentumGeneration, velocity: _panVelocity)
    }

    private func _glide(_ gen: Int, velocity: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
            guard let self, self._momentumGeneration == gen else { return }
            let before = self._scrollY
            self._scrollY += velocity
            self._clampScroll()
            if self._scrollY == before { return }   // hit an end
            self._repaint.notifyListeners()
            let next = velocity * 0.95
            if abs(next) > 0.5 { self._glide(gen, velocity: next) }
        }
    }

    // MARK: Paint

    fileprivate func _paint(_ canvas: any Canvas, _ size: Size) {
        // (The paint reads the layout as the key left it; the pass sets the cells left first wherever the screen
        // reaches within a page of them — a scroll after a key — so nothing on screen is interim.)
        _interim += 1
        defer { _interim -= 1 }
        let t0 = Self._perf ? DispatchTime.now().uptimeNanoseconds : 0
        defer {
            if Self._perf {
                let micros = Int((DispatchTime.now().uptimeNanoseconds - t0) / 1000)
                Self._log("richtext: layout \(_lastLayoutMicros)us paint \(micros)us paragraphs \(_layout.count) height \(Int(_layout.totalHeight))")
                _lastLayoutMicros = 0
            }
        }
        // The view got shorter while typing (the iPad's on-screen keyboard rose): keep the caret in sight.
        let shrank = size.height < _viewport.height - 0.5 && _focus.hasFocus && !_controller.readOnly
        _viewport = size
        let pad = _w.padding
        let contentWidth: Double
        if let setup = _w.pageSetup {
            contentWidth = max(1, setup.columnWidth * _layout.theme.pixelsPerPoint * _layout.scale)
        } else {
            contentWidth = max(1, size.width - pad.left - pad.right)
        }
        if let rules = _w.boxRules {
            _layout.adoptBoxRules(from: rules)
        } else if _layout.width != contentWidth {
            _layout.width = contentWidth
        }
        _layout.hiddenFrameID = _w.hiddenFrameID
        if _controller.awaitingLoad {
            _paintOpening(canvas, size, fraction: 0)
            return
        }
        if opening, !_syncLayoutSliced() {
            _paintOpening(canvas, size, fraction: _openLimit.map { Double($0) / Double(max(1, _openFull)) } ?? _layout.laidOutFraction)
            return
        }
        // (Opening a long document a prefix at a time, the pages are drawn from what is laid out so far.)
        if _openLimit == nil {
            _setDeferPage()
            _syncLayout()
            _relayFontBatch()
        }
        // The finished layout, once for each load and each paging of it (a site's contents take their page numbers).
        if let done = _w.onLaidOut, !opening, !_layout.isDeferred, _laidOutReported?.loads != _controller.loads || _laidOutReported?.paged != _layout.isPaged {
            _laidOutReported = (_controller.loads, _layout.isPaged)
            let layout: RichLayout = _layout
            DispatchQueue.main.async { done(layout) }
        }
        let canvasW = _layout.canvasSize.width
        // (Word's markup area: with comments to show, the pages move left to leave their balloons a strip.)
        let threads = _w.pageSetup != nil && _layout.theme.markup == .all && _layout.theme.showComments
            && _shownDocument.keptParts[RichDocumentController.commentsPart] != nil ? _controller.commentThreads() : []
        let marginW = threads.isEmpty ? 0 : CommentMargin.width(_layout)
        _originBaseX = _w.pageSetup == nil ? pad.left : max(pad.left, ((size.width - canvasW - marginW) / 2).rounded())
        // A page wider than the view (zoomed in) pans sideways; pages that fit stay centred.
        _maxScrollX = _w.pageSetup == nil || !_w.scrolls
            ? 0 : PinchView.range(extent: canvasW + marginW, gutter: pad.left, viewport: size.width)
        // (Only for a host that scales the page itself — the Sites reader, which passes onWheelZoom — so the other apps' sideways scroll is untouched.)
        if _w.onWheelZoom != nil, _maxScrollX > 0, _anchor == nil,
           _lastMaxScrollX == 0 || abs(_scrollX - _lastMaxScrollX / 2) < 1 { _scrollX = _maxScrollX / 2 }
        _lastMaxScrollX = _maxScrollX
        if let a = _anchor {
            // The zoom changed under a pinch: scroll so the point that was between the fingers still is.
            _anchor = nil
            _scrollY = PinchView.scroll(canvas: a.canvas.dy, mid: a.mid.dy, start: pad.top)
            _scrollX = PinchView.scroll(canvas: a.canvas.dx, mid: a.mid.dx, start: _originBaseX)
        }
        _clampScroll()
        if shrank { _ensureCaretVisible() }
        if let l = _layoutStore, l.isDeferred, size.height > 0,
           l.page(atCanvasY: _scrollY - pad.top + size.height) >= l.deferGuardPage - 1 {
            _settleLayout()
        }
        _originX = _originBaseX - (_maxScrollX > 0 ? _scrollX : 0)
        if _scrollY != _reportedScrollY {
            _reportedScrollY = _scrollY
            let y = _scrollY
            FrameCallbackScheduler.shared.addPostFrameCallback { [weak self] _ in self?._w.onScrollY?(y) }
        }
        if _scrollX != _reportedScrollX {
            _reportedScrollX = _scrollX
            let x = _scrollX
            FrameCallbackScheduler.shared.addPostFrameCallback { [weak self] _ in self?._w.onScrollX?(x) }
        }

        if let bg = _w.backgroundColor {
            let paint = Paint()
            paint.color = bg
            paint.style = .fill
            canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint)
        }
        canvas.save()
        canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height))
        canvas.translate(_originX, pad.top - _scrollY)
        let visible = Rect.fromLTWH(-_originX, _scrollY - pad.top, size.width, size.height)
        let focused = _focus.hasFocus
        let caretRect = _layout.count > _controller.caret.paragraph ? _layout.canvasCaretRect(_controller.caret, _shownDocument) : nil
        let pageColor = _w.pageColor
        let pageBackground: (Int, Rect) -> Void = { _, rect in
            let shadow = Paint()
            shadow.color = Color(0x22000000)
            shadow.style = .fill
            canvas.drawRect(rect.shift(Offset(0, 2)).inflate(1), shadow)
            let paper = Paint()
            paper.color = pageColor
            paper.style = .fill
            canvas.drawRect(rect, paper)
        }
        // The Navigation pane's search hits, washed yellow (only on the document being edited, not the Original markup).
        _layout.highlightHits = _layout.theme.markup == .original ? [] : _controller.highlightedHits
        _layout.paint(canvas, visible: visible, document: _shownDocument,
                      selection: _controller.selection,
                      caret: (focused && _caretVisible && _controller.showsCaret) ? caretRect : nil,
                      pageBackground: pageBackground)
        // A caret inside a field shades the field gray, as Word does.
        if focused, let field = _controller.fieldRangeAtCaret() {
            let shade = Paint()
            shade.style = .fill
            shade.color = Color(0x30808080)
            for r in _layout.canvasSelectionRects(field, _shownDocument) { canvas.drawRect(r, shade) }
        }
        // Paragraphs shown for the first time get checked after an idle,
        // not in the paint: NSSpellChecker takes milliseconds on a bad one.
        if !_layout.pendingSpellChecks.isEmpty, !_spellScheduled {
            _spellScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self else { return }
                self._spellScheduled = false
                if self._layout.runSpellChecks(self._shownDocument) { self._repaint.notifyListeners() }
            }
        }
        // Where dragged text will drop: a caret that follows the pointer.
        if let drop = _dropPosition, _layout.count > drop.paragraph {
            let r = _layout.canvasCaretRect(drop, _shownDocument)
            let paint = Paint()
            paint.style = .fill
            paint.color = _layout.theme.caretColor
            canvas.drawRRect(RRect(fromRectAndRadius: r, Radius(circular: 1)), paint)
        }
        // A row border being dragged: a guide line where the row's bottom will land.
        if let drag = _rowDrag, let h = _rowDragHeight {
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            let y = drag.canvasY + (h - drag.height) * pt
            let guide = Paint()
            guide.style = .stroke
            guide.strokeWidth = 1
            guide.color = _layout.theme.caretColor
            canvas.drawLine(Offset(drag.canvasX + drag.left, y), Offset(drag.canvasX + drag.right, y), guide)
        }
        // A table on the move: its outline where it would drop.
        if let drag = _tableDrag, let d = _tableDragDelta, let o = _layout.tableOrigin(of: drag.table),
           let widths = _layout.columnWidths(of: drag.table) {
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            let rows = _layout.canvasRects(Rect.fromLTWH(o.dx, o.dy, widths.reduce(0, +) * pt, 1))
            if let r = rows.first {
                let h = _layout.tableHeight(of: drag.table) ?? 20 * pt
                let ink = Paint()
                ink.style = .stroke
                ink.strokeWidth = 1
                ink.color = Color(0xFF606060)
                canvas.drawRect(Rect.fromLTWH(r.left + d.dx, r.top + d.dy, r.width, h), ink)
            }
        }
        // The move handle of the table under the pointer: a box with a four-way arrow outside its top-left corner.
        if let t = _hoverTable, let r = _layout.tableHandleRect(of: t) {
            let fill = Paint()
            fill.style = .fill
            fill.color = Color(0xFFFFFFFF)
            canvas.drawRect(r, fill)
            let ink = Paint()
            ink.style = .stroke
            ink.strokeWidth = 1
            ink.color = Color(0xFF606060)
            canvas.drawRect(r, ink)
            let c = r.center, a = r.width * 0.34, h = r.width * 0.12
            canvas.drawLine(Offset(c.dx - a, c.dy), Offset(c.dx + a, c.dy), ink)
            canvas.drawLine(Offset(c.dx, c.dy - a), Offset(c.dx, c.dy + a), ink)
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                let tip = Offset(c.dx + dx * a, c.dy + dy * a)
                canvas.drawLine(tip, Offset(tip.dx - dx * h - dy * h, tip.dy - dy * h - dx * h), ink)
                canvas.drawLine(tip, Offset(tip.dx - dx * h + dy * h, tip.dy - dy * h + dx * h), ink)
            }
        }
        // Comments: the shaded text, and its balloon beside the page joined to it by a dashed line.
        _balloons = threads.isEmpty ? [] : CommentMargin.layout(threads, layout: _layout, document: _shownDocument, left: canvasW)
        if !_balloons.isEmpty {
            CommentMargin.paint(_balloons, canvas: canvas, visible: visible, pageRight: canvasW,
                                current: _controller.currentComment().map { c in _controller.commentRoot(c.id) },
                                px: _layout.theme.pixelsPerPoint * _layout.scale)
        }
        // Tracked changes: a change bar beside each changed line, as Word draws it.
        let bars = _layout.canvasChangeBars(_shownDocument, visible: visible)
        if !bars.isEmpty {
            let bar = Paint()
            bar.style = .fill
            // (Simple Markup's bars are red, as Word's: the only sign of a change left on the page.)
            bar.color = _layout.theme.markup == .simple ? Color(0xFFC00000) : _layout.theme.textColor
            for r in bars { canvas.drawRect(r, bar) }
        }
        // An IME's uncommitted text: a line under the composing range.
        if let composing = _controller.composingRange, _layout.count > composing.paragraph {
            let sel = RichSelection(anchor: RichPosition(paragraph: composing.paragraph, offset: composing.range.lowerBound),
                                    focus: RichPosition(paragraph: composing.paragraph, offset: composing.range.upperBound))
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = 1
            line.color = _layout.theme.textColor
            for r in _layout.canvasSelectionRects(sel, _shownDocument) {
                canvas.drawLine(Offset(r.left, r.bottom - 1.5), Offset(r.right, r.bottom - 1.5), line)
            }
        }
        // The Paste Options button after a paste: a clipboard and a chevron in a small framed box.
        if let b = _pasteButtonRect() {
            let fill = Paint(); fill.style = .fill; fill.color = Color(0xFFFFFFFF)
            let edge = Paint(); edge.style = .stroke; edge.strokeWidth = 1; edge.color = Color(0xFF8A8886)
            canvas.drawRRect(RRect(fromRectAndRadius: b, Radius(circular: 2)), fill)
            canvas.drawRRect(RRect(fromRectAndRadius: b, Radius(circular: 2)), edge)
            let ink = Paint(); ink.style = .stroke; ink.strokeWidth = 1.2; ink.color = Color(0xFF323130)
            let board = Rect.fromLTWH(b.left + 5, b.top + 4, 11, 13)
            canvas.drawRRect(RRect(fromRectAndRadius: board, Radius(circular: 1.5)), ink)
            let clip = Paint(); clip.style = .fill; clip.color = Color(0xFF323130)
            canvas.drawRect(Rect.fromLTWH(board.left + 3, board.top - 1.5, 5, 3), clip)
            canvas.drawLine(Offset(b.right - 10, b.top + 9), Offset(b.right - 7, b.top + 12), ink)
            canvas.drawLine(Offset(b.right - 7, b.top + 12), Offset(b.right - 4, b.top + 9), ink)
        }
        canvas.restore()
        // The input method's candidate window follows the caret: the
        // plugin gets the caret's box in the editable's own coordinates and
        // the editable's transform to the view (without them it answers
        // the window with a zero rect, which puts the candidates at the
        // screen's bottom-left corner).
        if let input = _textInput, input.isAttached, let c = caretRect,
           let box = context?.findRenderObject() as? RenderBox {
            input.setCaretRect(Rect.fromLTWH(c.left + _originX, c.top + pad.top - _scrollY, c.width, c.height),
                               editableSize: size, transform: TextInputChannel.windowTransform(of: box))
        }

        // A selected picture: its outline and eight handles; so has every other object picked with it.
        let turn = focused && _selectedImageBox() != nil ? _frameTurn() : 0
        for (k, r) in (focused ? _framedObjects() : []).enumerated() {
            // (The selected object's frame first: turned with it, about its centre.)
            let turned = k == 0 && turn != 0
            if turned { canvas.save(); canvas.translate(r.center.dx, r.center.dy); canvas.rotate(turn); canvas.translate(-r.center.dx, -r.center.dy) }
            defer { if turned { canvas.restore() } }
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = 1
            line.color = _layout.theme.selectionColor.withOpacity(1)
            canvas.drawRect(Rect.fromLTRB(r.left.rounded() + 0.5, r.top.rounded() + 0.5,
                                          r.right.rounded() - 0.5, r.bottom.rounded() - 0.5), line)
            let fill = Paint()
            fill.style = .fill
            fill.color = Color(0xFFFFFFFF)
            // A finger's handles are drawn bigger too (the hit area is already up to 44 pt wide, see _handleHit).
            let size = _fingerHandles ? Self.touchHandleSize : Self.handleSize
            let half = size / 2
            for c in Self._handles(r) {
                let h = Rect.fromLTWH(c.dx - half, c.dy - half, size, size)
                canvas.drawRect(h, fill)
                canvas.drawRect(h, line)
            }
        }
        if focused, let knob = _rotateKnob() {
            // The rotate knob on its stalk; while it is dragged, the object's outline at the new turn.
            if turn != 0 { canvas.save(); canvas.translate(knob.rect.center.dx, knob.rect.center.dy); canvas.rotate(turn); canvas.translate(-knob.rect.center.dx, -knob.rect.center.dy) }
            defer { if turn != 0 { canvas.restore() } }
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = 1
            line.color = _layout.theme.selectionColor.withOpacity(1)
            canvas.drawLine(Offset(knob.center.dx, knob.rect.top), knob.center, line)
            let fill = Paint()
            fill.style = .fill
            fill.color = Color(0xFFFFFFFF)
            let radius = (_fingerHandles ? Self.touchHandleSize : Self.handleSize) * 0.65
            canvas.drawCircle(knob.center, radius, fill)
            canvas.drawCircle(knob.center, radius, line)
            if let turn = _dragTurn, let drag = _rotateDrag {
                let a = (turn - drag.base) * Double.pi / 180, c = knob.rect.center
                let corners = [Offset(knob.rect.left, knob.rect.top), Offset(knob.rect.right, knob.rect.top),
                               Offset(knob.rect.right, knob.rect.bottom), Offset(knob.rect.left, knob.rect.bottom)].map { p in
                    Offset(c.dx + (p.dx - c.dx) * cos(a) - (p.dy - c.dy) * sin(a), c.dy + (p.dx - c.dx) * sin(a) + (p.dy - c.dy) * cos(a))
                }
                let outline = Path()
                outline.moveTo(corners[0].dx, corners[0].dy)
                for p in corners.dropFirst() { outline.lineTo(p.dx, p.dy) }
                outline.close()
                canvas.drawPath(outline, line)
            }
        }

        // The child picked inside a selected group: its own outline.
        if focused, let box = _selectedImageBox(group: true), let k = _controller.groupChild, let boxes = _controller.groupChildBoxes(at: box.index), boxes.indices.contains(k) {
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            let c = boxes[k]
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = 1.5
            line.color = _layout.theme.selectionColor.withOpacity(1)
            let m = _moveDelta ?? Offset(0, 0)
            canvas.drawRect(Rect.fromLTWH(box.rect.left + c.left * pt + m.dx, box.rect.top + c.top * pt + m.dy, c.width * pt, c.height * pt), line)
        }

        // Select Objects' box while it is dragged: a thin outline over a light wash.
        if let m = _marquee {
            let r = Rect.fromLTRB(min(m.from.dx, m.to.dx) + _originX, min(m.from.dy, m.to.dy) + _w.padding.top - _scrollY,
                                  max(m.from.dx, m.to.dx) + _originX, max(m.from.dy, m.to.dy) + _w.padding.top - _scrollY)
            let wash = Paint()
            wash.style = .fill
            wash.color = _layout.theme.selectionColor.withOpacity(0.15)
            canvas.drawRect(r, wash)
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = 1
            line.color = _layout.theme.selectionColor.withOpacity(1)
            canvas.drawRect(r, line)
        }

        // The Draw tab's stroke while it is being drawn.
        if let live = _inkLive, let first = live.points.first {
            let pt = _layout.theme.pixelsPerPoint * _layout.scale
            let hi = _controller.inkTool == .highlighter
            let line = Paint()
            line.style = .stroke
            line.strokeWidth = (hi ? _controller.highlighterWeight : _controller.penWeight) * pt
            line.strokeCap = hi ? .square : .round
            line.strokeJoin = .round
            line.isAntiAlias = true
            line.color = hi ? Color(Int64(0x80000000) | Int64(_controller.inkColor.toARGB32() & 0xFFFFFF)) : _controller.inkColor
            let path = Path()
            func at(_ o: Offset) -> Offset { Offset(o.dx + _originX, o.dy + _w.padding.top - _scrollY) }
            path.moveTo(at(first).dx, at(first).dy)
            if live.points.count == 1 { path.lineTo(at(first).dx + 0.01, at(first).dy) }
            for o in live.points.dropFirst() { path.lineTo(at(o).dx, at(o).dy) }
            canvas.drawPath(path, line)
        }

        // A placed caret: a knob under it, to drag.
        if let r = _caretHandleBox() {
            let fill = Paint()
            fill.style = .fill
            fill.color = _layout.theme.selectionColor.withOpacity(1)
            let rim = Paint()
            rim.style = .stroke
            rim.strokeWidth = 1.5
            rim.color = Color(0xFFFFFFFF)
            let k = Self.knobRadius
            let knob = RRect(fromRectAndRadius: Rect.fromLTWH(r.left + r.width / 2 - k, r.bottom, k * 2, k * 2), Radius(circular: k))
            canvas.drawRRect(knob, fill)
            canvas.drawRRect(knob, rim)
        }

        // A touch selection: a stem and a knob at each end, to drag.
        if let ends = _selectionEnds() {
            let fill = Paint()
            fill.style = .fill
            fill.color = _layout.theme.selectionColor.withOpacity(1)
            let rim = Paint()
            rim.style = .stroke
            rim.strokeWidth = 1.5
            rim.color = Color(0xFFFFFFFF)
            let k = Self.knobRadius
            for r in [ends.start, ends.end] {
                canvas.drawRect(Rect.fromLTWH(r.left - 1, r.top, 2, r.height), fill)
                let knob = RRect(fromRectAndRadius: Rect.fromLTWH(r.left - k, r.bottom, k * 2, k * 2), Radius(circular: k))
                canvas.drawRRect(knob, fill)
                canvas.drawRRect(knob, rim)
            }
        }

        // The magnifier over a dragged handle: the same text again, larger, in a
        // circle above the line (below it when the line is at the top edge).
        if let finger = _loupeAt, _selHandle != nil, size.width > 0, _layout.count > 0 {
            let r = Self.loupeRadius, z = Self.loupeZoom
            // What it shows: the caret being dragged, in view coordinates.
            let cb = _layout.canvasCaretRect(_controller.caret, _shownDocument)
            let src = Offset(cb.left + _originX, cb.top + cb.height / 2 + pad.top - _scrollY)
            let cx = min(max(finger.dx, r + 4), size.width - r - 4)
            var cy = src.dy - r - 46
            if cy - r < 4 { cy = src.dy + r + 70 }
            let circle = RRect(fromRectAndRadius: Rect.fromLTWH(cx - r, cy - r, r * 2, r * 2), Radius(circular: r))
            let shade = Paint()
            shade.style = .fill
            shade.color = Color(0x30000000)
            canvas.drawCircle(Offset(cx, cy + 2), r + 1, shade)
            canvas.save()
            canvas.clipRRect(circle)
            let back = Paint()
            back.style = .fill
            back.color = _w.backgroundColor ?? Color(0xFFFFFFFF)
            canvas.drawRect(Rect.fromLTWH(cx - r, cy - r, r * 2, r * 2), back)
            canvas.translate(cx, cy)
            canvas.scale(z, z)
            canvas.translate(-src.dx, -src.dy)
            canvas.translate(_originX, pad.top - _scrollY)
            let half = r / z
            let around = Rect.fromLTWH(src.dx - _originX - half, src.dy - pad.top + _scrollY - half, half * 2, half * 2)
            _layout.paint(canvas, visible: around, document: _shownDocument,
                          selection: _controller.selection, caret: nil, pageBackground: pageBackground)
            canvas.restore()
            let rim = Paint()
            rim.style = .stroke
            rim.strokeWidth = 2
            rim.color = _layout.theme.selectionColor.withOpacity(1)
            canvas.drawCircle(Offset(cx, cy), r, rim)
        }

        // Scrollbar thumb.
        let total = contentHeight
        if _w.scrolls, total > size.height + 1 {
            let trackH = size.height - 4
            let thumbH = max(24, trackH * size.height / total)
            let thumbY = 2 + (trackH - thumbH) * (_scrollY / max(1, total - size.height))
            let paint = Paint()
            paint.color = Color(0x40808080)
            paint.style = .fill
            canvas.drawRRect(RRect(fromRectAndRadius: Rect.fromLTWH(size.width - 8, thumbY, 6, thumbH),
                                   Radius(circular: 3)), paint)
        }

        if let p = _w.caretAt, !_caretAtPlaced {
            // (After the paint: the click that opened this editor puts the caret where it landed.)
            _caretAtPlaced = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self._layout.width > 0 else { return }
                self._syncLayoutIfNeeded()
                self._controller.moveTo(self._layout.canvasPosition(at: self._canvasPoint(p), self._shownDocument), extend: false)
                self._repaint.notifyListeners()
            }
        }
        if let report = _w.onContentHeight {
            let h = _layout.settledTotalHeight
            if h != _lastContentHeight {
                _lastContentHeight = h
                DispatchQueue.main.async { report(h) }
            }
        }
        if let follow = _w.onBoxRect {
            let r = _selectedImageBox()?.rect
            if r != _lastBoxRect {
                _lastBoxRect = r
                DispatchQueue.main.async { follow(r) }
            }
        }
        if let info = _w.onPageInfo {
            // Editing, the caret's page, as Word's status bar; reading, the
            // page at the top of the view, which is what scrolling changes.
            // (While cells settle, the last settled count: never an interim one.)
            let now = (_controller.readOnly ? visiblePage : caretPage, _layoutStore.pageCountPending || _openLimit != nil ? 0 : _layoutStore.settledPageCount)   // (0: still counting)
            if now != _lastPageInfo {
                _lastPageInfo = now
                DispatchQueue.main.async { info(now.0, now.1) }
            }
        }
        if let report = _w.onCaretRect {
            if focused, let c = caretRect {
                report(Rect.fromLTWH(c.left + _originX, c.top + pad.top - _scrollY, c.width, c.height))
            } else {
                report(nil)
            }
        }
    }

    // MARK: Build

    public override func build(_ context: any BuildContext) -> Widget {
        _menuFollow()
        // An I-beam everywhere in the editor, as Word shows over the page —
        // except an arrow over a selected picture and resize cursors on
        // its handles.
        let cursor: MouseCursor
        if _textDrag?.active == true { cursor = _chords.alt ? SystemMouseCursors.copy : SystemMouseCursors.grabbing }
        else if _rotateDrag != nil { cursor = SystemMouseCursors.grabbing }
        else if let k = _hoverHandle ?? _handleDrag?.handle { cursor = Self._cursor(forHandle: k) }
        else if _hoverColumnBorder || _columnDrag != nil { cursor = SystemMouseCursors.resizeColumn }
        else if _hoverRowBorder || _rowDrag != nil { cursor = SystemMouseCursors.resizeRow }
        else if _hoverTableHandle { cursor = SystemMouseCursors.move }
        else if _controller.selectingObjects { cursor = SystemMouseCursors.basic }
        else if _hoverOverImage { cursor = SystemMouseCursors.basic }
        else if _hoverLink != nil && _chords.primary { cursor = SystemMouseCursors.click }
        else { cursor = SystemMouseCursors.text }
        return MouseRegion(onExit: { [weak self] _ in
            guard let self, self._hoverLink != nil || self._hoverHandle != nil || self._hoverOverImage || self._hoverColumnBorder || self._hoverRowBorder || self._hoverTable != nil else { return }
            self._hoverLink = nil
            self._w.onLinkHover?(nil)
            let repaint = self._hoverTable != nil
            self.setState { self._hoverHandle = nil; self._hoverOverImage = false; self._hoverColumnBorder = false; self._hoverRowBorder = false; self._hoverTable = nil; self._hoverTableHandle = false }
            if repaint { self._repaint.notifyListeners() }
        }, cursor: cursor, child: Listener(
            onPointerDown: { [weak self] e in self?._pointerDown(e) },
            onPointerMove: { [weak self] e in self?._pointerMove(e) },
            onPointerUp: { [weak self] e in self?._pointerUp(e) },
            onPointerHover: { [weak self] e in self?._pointerHover(e) },
            onPointerCancel: { [weak self] e in self?._pointerCancel(e) },
            onPointerPanZoomStart: { [weak self] e in self?._panZoomStart(e) },
            onPointerPanZoomUpdate: { [weak self] e in self?._panZoomUpdate(e) },
            onPointerPanZoomEnd: { [weak self] e in self?._panZoomEnd(e) },
            onPointerSignal: { [weak self] e in self?._pointerSignal(e) },
            behavior: .opaque,
            child: CustomPaint(painter: _painter, child: SizedBox(expand: ()))
        ))
    }
}

private final class _RichEditablePainter: CustomPainter {
    unowned let state: RichEditableState

    init(state: RichEditableState, repaint: any Listenable) {
        self.state = state
        super.init(repaint: repaint)
    }

    override func paint(_ canvas: any Canvas, _ size: Size) {
        state._paint(canvas, size)
    }

    override func shouldRepaint(_ oldDelegate: CustomPainter) -> Bool {
        return true
    }
}

/// Frames drawn from a prefix while a document was still opening (a test's proof that the opening was progressive).
nonisolated(unsafe) var richEditablePartialFrames = 0
