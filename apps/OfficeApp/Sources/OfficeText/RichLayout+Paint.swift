// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// RichLayout, part "Paint": moved out of RichLayout.swift by test/tools/split-richlayout.py (a pure move, so that
// the parts compile side by side).

import Flutter
import FlutterSwiftBridge
import Foundation

extension RichLayout {

    // MARK: Pictures

    /// Draws an object the layout keeps but cannot draw itself (a chart),
    /// in its box: the attachment, the canvas, the box (px) and pixels per
    /// point; true where it drew it. Process-wide, like
    /// `RichTextTheme.glyphFallback`: an app answers for the kinds of
    /// object it knows.
    public nonisolated(unsafe) static var objectPainter: ((ImageAttachment, any Canvas, Rect, Double) -> Bool)? = nil
    /// Whether `objectPainter` draws an object: one it draws floats and
    /// is wrapped round as a picture is (`_wrapBoxes`).
    public nonisolated(unsafe) static var drawsObject: ((ImageAttachment) -> Bool)? = nil
    /// An object's size laid out again to the width it has (points), where
    /// it is wider than its line and can be: a display equation broken
    /// over lines. nil keeps its own size. `objectPainter` then draws the
    /// form that fits the rectangle it is given.
    public nonisolated(unsafe) static var objectFitter: ((ImageAttachment, Double) -> (width: Double, height: Double, baseline: Double)?)? = nil

    /// What `objectPainter` draws for an object with no picture — or one
    /// whose picture it draws itself (`drawsObject`: a metafile no codec
    /// reads) — in `rect`; true where it drew it.
    func _insetBox(_ image: ImageAttachment, _ box: Rect) -> Rect {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, let inset = image.inset else { return box }
        return Rect.fromLTRB(box.left + box.width * inset.left, box.top + box.height * inset.top,
                             box.right - box.width * inset.right, box.bottom - box.height * inset.bottom)
    }

    func _paintObject(_ image: ImageAttachment, _ rect0: Rect, _ canvas: any Canvas) -> Bool {
        let rect = _insetBox(image, rect0)
        guard theme.wordRules || Self.drawsObject?(image) == true, !image.hasPicture || Self.drawsObject?(image) == true, let paint = Self.objectPainter else { return false }
        canvas.save()
        defer { canvas.restore() }
        return paint(image, canvas, rect, theme.pixelsPerPoint * scale)
    }

    /// Inline pictures in a turned (vertical) cell: Word draws them upright, centred on where the turned line holds them.
    @inline(never)
    func _paintVerticalCellPictures(_ i: Int, _ g: ParagraphGeometry, _ canvas: any Canvas, _ c: _CellGeo, _ origin: Offset, _ document: RichDocument) {
        guard theme.wordRules, i < _inline.count, !_inline[i].isEmpty, let all = g.painter.inlinePlaceholderBoxes else { return }
        for k in 0..<_inline[i].count {
            let image = _inline[i][k]
            guard image.float == nil, let decoded = _decoded[image.id], k < _inlineBoxes[i].count else { continue }
            let slot = _inlineBoxes[i][k]
            guard slot < all.count else { continue }
            let b = all[slot].toRect().shift(origin)
            let cx: Double, cy: Double
            // Word centres the picture on the text's own column (em box), not on the taller placeholder box.
            let doc = document.paragraphs[i]
            let em = _px(doc.runs.last(where: { $0.length > 0 })?.style.fontSize ?? _named(doc, document)?.char.fontSize ?? _normalChar(document)?.fontSize ?? theme.fontSize)
            // The placeholder adds nothing across the line (its box sits on the baseline), so the em column's centre is half an em from it.
            let lift = em / 2
            if c.direction == .up {
                cx = c.colLeft + (b.top + b.bottom) / 2 + lift
                cy = c.rowTop + (c.rowSpan > 1 ? c.turnedPart ?? c.rowHeight : c.ownRowHeight) - (b.left + b.right) / 2
            } else {
                cx = c.colLeft + c.colWidth - (b.top + b.bottom) / 2 + lift
                cy = c.rowTop + (b.left + b.right) / 2
            }
            let w = _px(image.width), h = b.right - b.left
            let rect = Rect.fromLTRB(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2)
            _drawPicture(decoded, image, rect, canvas)
        }
    }

    /// Floating drawings anchored in a vertical-text cell. The turned block returns before the paragraph's
    /// object loop, so these (dx2 729fb556's arrow groups) were never drawn; they sit in page coordinates.
    @inline(never)
    func _paintVerticalCellFloats(_ i: Int, _ g: ParagraphGeometry, _ canvas: any Canvas) {
        guard theme.wordRules, i < _inline.count, !_inline[i].isEmpty else { return }
        for k in _inline[i].indices {
            let image = _inline[i][k]
            guard let float = image.float, !float.takesRoom, _decoded[image.id] == nil, image.textBox == nil,
                  !_behindDrawn.contains("\(image.id)") else { continue }
            // (Kept, as the flow's other floats are, to be drawn in the page's stacking order: `_recordFloat`.)
            if _recordFloat(i, k, image, turned: true) { continue }
            _paintOutline(image, _floatRect(float, image, g, i), canvas)
        }
    }

    /// A kept shape's line or box (`ImageAttachment.outline`), in `rect`
    /// — or what `objectPainter` draws for it, and then true.
    @discardableResult
    func _paintOutline(_ image: ImageAttachment, _ rect: Rect, _ canvas: any Canvas) -> Bool {
        guard theme.wordRules else { return false }
        if image.id == hiddenFrameID { return false }
        let drawn = _paintObject(image, rect, canvas)
        guard let outline = image.outline else { return drawn }
        if outline.kind == .box, let fill = outline.fill {
            let paint = Paint()
            paint.style = .fill
            paint.color = fill
            // (Blurred — `a:blur`, F14's left box: Word's print spreads its
            // edge over the radius either side.)
            if outline.blur > 0 { paint.maskFilter = MaskFilter(blur: .normal, _px(outline.blur) / 2) }
            canvas.drawRect(rect, paint)
            // (An inner shadow, as Slides draws one: the dark beyond the
            // box, moved and blurred, seen only inside it — F14's right
            // box, dark along its bottom and right in Word's print. Its
            // dir 45° is the way the shadow falls inside, so the dark
            // outside comes in from that side: moved against it.)
            if let ish = outline.innerShadow {
                let dx = -_px(ish.dx), dy = -_px(ish.dy)
                let around = Path()
                around.fillType = .evenOdd
                around.addRect(rect.inflate(_px(ish.blur) * 2 + abs(dx) + abs(dy) + 2))
                around.addRect(rect)
                let p = Paint()
                p.style = .fill
                p.isAntiAlias = true
                p.color = ish.color
                if ish.blur > 0 { p.maskFilter = MaskFilter(blur: .normal, _px(ish.blur) / 2) }
                canvas.save()
                canvas.clipRect(rect)
                canvas.translate(dx, dy)
                canvas.drawPath(around, p)
                canvas.restore()
            }
        }
        guard let color = outline.color else { return drawn }
        let stroke = Paint()
        stroke.style = .stroke
        stroke.strokeWidth = max(1, _px(outline.width))
        stroke.color = color
        switch outline.kind {
        case .box: canvas.drawRect(rect, stroke)
        case .line:
            canvas.drawLine(outline.flipped ? rect.bottomLeft : rect.topLeft, outline.flipped ? rect.topRight : rect.bottomRight, stroke)
        }
        return drawn
    }

    /// Whether a picture of the document — the body's, a header's or
    /// footer's, a text box's — is still being decoded: what is painted
    /// before that is a grey box in its place. An export waits on this.
    public var hasPendingImages: Bool {
        !_decoding.isEmpty || _headerFooterCache.values.contains { $0.layout.hasPendingImages }
            || _textBoxCache.values.contains { $0.layout.hasPendingImages }
    }

    /// The pixel sizes (width << 32 | height) of the pictures decoded from a
    /// JPEG, and of those from anything else: Word for Windows marks a JPEG's
    /// picture smooth in its PDF (`/Interpolate true`) and a PNG's not.
    nonisolated(unsafe) public static var jpegSizes: Set<UInt64> = []
    nonisolated(unsafe) public static var otherPictureSizes: Set<UInt64> = []

    /// The document's tiled page background (`w:background` with a VML
    /// `v:fill type="tile"`): the picture and the size one tile is drawn at
    /// (its pixels at the file's own dpi, as Word prints it: bib-chernigovka's
    /// 128 pixel parchment is 122.88pt at 75 dpi), or nil.
    func _pageTileSource(_ document: RichDocument) -> (ImageAttachment, Double, Double)? {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, let xml = document.backgroundXML,
              xml.containsSubstring("type=\"tile\""), let at = xml.rangeOfSubstring("r:id=\"") else { return nil }
        let rest = xml[at.upperBound...]
        guard let q = rest.firstIndex(of: "\"") else { return nil }
        let id = String(rest[..<q])
        guard let rel = document.backgroundRels.first(where: { $0.id == id && !$0.external }),
              let data = document.keptParts["word/" + rel.target] ?? document.keptParts[rel.target], data.count > 24 else { return nil }
        let b = [UInt8](data.prefix(32))
        var dpiX = 96.0, dpiY = 96.0
        // (A JFIF header's density, when it says dots per inch or per centimetre.)
        if b.count >= 18, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF, b[3] == 0xE0, b[6] == 0x4A, b[7] == 0x46 {
            let dx = Double(Int(b[14]) << 8 | Int(b[15])), dy = Double(Int(b[16]) << 8 | Int(b[17]))
            if b[13] == 1, dx > 0, dy > 0 { dpiX = dx; dpiY = dy }
            else if b[13] == 2, dx > 0, dy > 0 { dpiX = dx * 2.54; dpiY = dy * 2.54 }
        }
        // (One attachment for the layout's life: its id is what the decoded picture is kept under.)
        if let kept = _tileSource, kept.0.data == data { return kept }
        let made = (ImageAttachment(data: data, width: 1, height: 1, name: "tile"), dpiX, dpiY)
        _tileSource = made
        return made
    }

    func _paintPageTile(_ p: Int, _ canvas: any Canvas, _ document: RichDocument) {
        if theme.wordRules, RichTextTheme.wordWindowsPages || theme.drawsPageDesign, let c = document.backgroundColor {
            let fill = Paint()
            fill.color = Color(Int64(0xFF000000) | Int64(c))
            fill.style = .fill
            canvas.drawRect(pageRect(p), fill)
        }
        guard let (att, dpiX, dpiY) = _pageTileSource(document) else { return }
        _ensureDecoded(att)
        guard let decoded = _decoded[att.id] else { return }
        let tw = _px(Double(decoded.width) * 72 / dpiX), th = _px(Double(decoded.height) * 72 / dpiY)
        guard tw > 1, th > 1 else { return }
        let page = pageRect(p)
        let src = Rect.fromLTWH(0, 0, Double(decoded.width), Double(decoded.height))
        canvas.save()
        canvas.clipRect(page, clipOp: .intersect, doAntiAlias: false)
        var y = page.top
        while y < page.bottom {
            var x = page.left
            while x < page.right {
                canvas.drawImageRect(decoded, src, Rect.fromLTWH(x, y, tw, th), Paint())
                x += tw
            }
            y += th
        }
        canvas.restore()
    }

    func _ensureDecoded(_ image: ImageAttachment) {
        // (An attachment with no picture in it — a drawn shape kept for
        // the file — is nothing to decode.)
        if _decoded[image.id] != nil || _decoding.contains(image.id) || !image.hasPicture { return }
        _decoding.insert(image.id)
        let id = image.id
        if image.data.isEmpty, let file = image.dataFile {
            // A published page's picture lives in a file next to it: fetch it now that the picture is about to be drawn.
            guard let fetch = Self.pictureFetcher else { _decoding.remove(id); return }
            fetch(file) { [weak self] data in
                guard let self else { return }
                guard let data, !data.isEmpty else { self._decodeMailbox.put(id: id, image: nil, jpeg: false); self.applyDecodedPictures(); return }
                self._decodeBytes([UInt8](data), id: id)
            }
            return
        }
        _decodeBytes([UInt8](image.data), id: id)
    }

    /// Fetches a picture's file by the name `ImageAttachment.dataFile` holds (the reader sets it for a published page).
    /// The callback may come on any thread; nil data is a picture that could not be fetched.
    public nonisolated(unsafe) static var pictureFetcher: ((String, @escaping @Sendable (Data?) -> Void) -> Void)? = nil

    private func _decodeBytes(_ bytes: [UInt8], id: String) {
        let mailbox = _decodeMailbox
        // Off the main queue, and handed over through the mailbox: a picture the main queue is too busy to take
        // (a PDF being written from inside a block of it, which waits for its pictures by spinning the run loop
        // and cannot drain the queue it is running on) is still taken by `applyDecodedPictures`, which that wait
        // calls itself. The screen takes them through the hop below, as before.
        Task.detached(priority: .userInitiated) { [weak self] in
            var decoded: Image? = nil
            do {
                let codec = try await instantiateImageCodec(bytes)
                let frame = try await codec.getNextFrame()
                codec.dispose()
                decoded = frame.image
            } catch {
                if ProcessInfo.processInfo.environment["STARLING_RICHTEXT_PERF"] != nil {
                    FileHandle.standardError.write(Data("image \(id): not decoded: \(error) (\(bytes.count) bytes, \(bytes.prefix(8)))\n".utf8))
                }
                decoded = nil
            }
            mailbox.put(id: id, image: decoded, jpeg: bytes.starts(with: [0xFF, 0xD8]))
            await MainActor.run { self?.applyDecodedPictures() }
        }
    }

    /// Takes the pictures decoded since the last call into the layout (main thread), and those of its headers,
    /// footers and text boxes. The repaint callback fires once if any arrived.
    public func applyDecodedPictures() {
        var arrived = false
        for r in _decodeMailbox.take() {
            _decoding.remove(r.id)
            guard let image = r.image else { continue }
            let key = UInt64(image.width) << 32 | UInt64(image.height)
            if r.jpeg { RichLayout.jpegSizes.insert(key) } else { RichLayout.otherPictureSizes.insert(key) }
            _decoded[r.id] = image
            arrived = true
        }
        for v in _headerFooterCache.values { v.layout.applyDecodedPictures() }
        for v in _textBoxCache.values { v.layout.applyDecodedPictures() }
        if arrived { onNeedsRepaint?() }
    }

    /// The picture's box for paragraph `i` in document space, or nil.
    public func imageRect(_ i: Int) -> Rect? {
        guard i < count, let size = _imageSize[i] else { return nil }
        let g = geometry(i)
        if theme.wordRules, i < _floats.count, let float = _floats[i], !float.takesRoom, i < _floatImages.count, let image = _floatImages[i] {
            return _floatRect(float, image, g, i)
        }
        // (One that takes the room under it, set from the "column" of a table's cell and centred, is
        // centred in the cell: lo-eb12e7d4 p13's second figure, over its cell in Word's print.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, i < _floats.count, let float = _floats[i], float.takesRoom,
           float.horizontalFrom == "column", float.horizontalAlign == "center", i < _cells.count, let d = _cells[i] {
            return Rect.fromLTWH(d.colLeft + (d.colWidth - size.width) / 2, g.inkTop + (i < _imageDrop.count ? _imageDrop[i] : 0), size.width, size.height)
        }
        // (Lower by its line's grid extra, `_layoutParagraph`.)
        // (And in from its left as its paragraph aligns it.)
        return Rect.fromLTWH(g.textLeft + (i < _imageShift.count ? _imageShift[i] : 0), g.inkTop + (i < _imageDrop.count ? _imageDrop[i] : 0),
                             size.width, size.height)
    }

    /// The drawn box of the floating picture `id` anchored in paragraph `i`'s text, in document space, or nil when it is not one
    /// that floats clear of the text or is not drawn.
    public func inlineFloatRect(_ i: Int, id: String) -> Rect? {
        guard theme.wordRules, i < count, i < _inline.count, _painters[i] != nil,
              let image = _inline[i].first(where: { $0.id == id }), let float = image.float, !float.takesRoom else { return nil }
        return _floatRect(float, image, geometry(i), i)
    }

    // MARK: Geometry queries (call ensureLaidOut first)

    public var totalHeight: Double { _flowHeight }

    public func geometry(_ i: Int) -> ParagraphGeometry {
        ParagraphGeometry(painter: _painters[i]!, top: _tops[i], height: _heights[i],
                          textTop: _tops[i] + _spaceBefore[i], inkShift: i < _inkShift.count ? _inkShift[i] : 0,
                          textLeft: _textLeft[i], textWidth: _textWidth[i])
    }

    public func listLabel(_ i: Int, _ document: RichDocument) -> String? {
        if !_listValid || _listLabels.count != document.paragraphs.count { _renumberLists(document) }
        return _listLabels[i]
    }

    /// Index of the paragraph containing document y (clamped to the ends).
    /// Inside a table row this is some member of the row; `paragraphIndex(at:)`
    /// picks the cell by x.
    public func paragraphIndex(atY y: Double) -> Int {
        guard !_rowTops.isEmpty else { return 0 }
        if y < 0 { return 0 }
        var lo = 0
        var hi = _rowTops.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if _rowTops[mid] <= y { lo = mid } else { hi = mid - 1 }
        }
        // The search lands on the last row member with that top; step back
        // to the row's first member so callers see the whole row.
        while lo > 0, let c = _cells[lo], let d = _cells[lo - 1], c.table == d.table, c.row == d.row { lo -= 1 }
        return lo
    }

    /// The paragraph under a document-space point: the row by y, then the
    /// cell by x, then the paragraph within the cell's stack by y.
    public func paragraphIndex(at point: Offset) -> Int {
        let i = paragraphIndex(atY: point.dy)
        guard let c = _cells[i] else { return i }
        var best = i
        var j = i
        var hit = false
        while j < _cells.count, let d = _cells[j], d.table == c.table, d.row == c.row {
            if point.dx >= d.colLeft && point.dx < d.colLeft + d.colWidth {
                // In this column: the paragraph whose block spans y, else the last.
                best = j
                hit = true
                if point.dy < _tops[j] + _heights[j] { return j }
            }
            j += 1
        }
        if !hit {
            // No cell of this row under x: a cell from a row above spans here.
            var k = i - 1
            while k >= 0, let d = _cells[k], d.table == c.table {
                if d.rowSpan > 1, d.row + d.rowSpan > c.row, point.dx >= d.colLeft, point.dx < d.colLeft + d.colWidth {
                    var m = k
                    while m > 0, let e = _cells[m - 1], e.table == d.table, e.row == d.row, e.column == d.column { m -= 1 }
                    var last = m
                    while last + 1 < _cells.count, let e = _cells[last + 1], e.table == d.table, e.row == d.row, e.column == d.column { last += 1 }
                    for q in m ... last where point.dy < _tops[q] + _heights[q] { return q }
                    return last
                }
                k -= 1
            }
        }
        return best
    }

    /// The row's box in document space for a cell paragraph, else nil.
    public func rowRect(_ i: Int) -> Rect? {
        guard i < _cells.count, let c = _cells[i] else { return nil }
        let widths = _columnWidths[c.table] ?? []
        return Rect.fromLTWH(0, c.rowTop, widths.reduce(0, +), c.ownRowHeight)
    }

    /// Paragraphs whose blocks intersect the vertical range.
    public func paragraphs(intersecting top: Double, _ bottom: Double) -> Range<Int> {
        guard !_tops.isEmpty else { return 0 ..< 0 }
        let first = paragraphIndex(atY: top)
        var last = paragraphIndex(atY: bottom)
        while last < _tops.count - 1, let c = _cells[last], let d = _cells[last + 1], c.table == d.table, c.row == d.row { last += 1 }
        if last < _tops.count - 1 { last += 1 }
        return first ..< min(_tops.count, last + 1)
    }

    /// A turned cell's "at least" line: Word puts all of the line's extra height above
    /// the text, which is `_inkShift` where the paragraph is laid out horizontally and
    /// was left out of the turned origin (lab vlab1: atLeast 480 at 12 pt printed the
    /// text 14.55 from the cell's edge, ours 11.38 — the shift is the missing half).
    func _turnedInkShift(_ i: Int, _ document: RichDocument) -> Double {
        let p = document.paragraphs[i]
        guard theme.wordRules, RichTextTheme.wordWindowsPages, p.style.lineHeightIsMinimum,
              p.style.lineHeightPoints != nil, let run = p.runs.first else { return 0 }
        // (The painter centres the extra over its own line; Word puts all of it above, so the
        // other half is half of what "at least" adds to the baseline over the text's own line.)
        let named = _named(p, document)
        let pitch = _offGrid(i, document) ? nil : _grid(i, document).pitch
        let hinted = run.style.fontHint == "eastAsia"
        let ea = p.text.contains { Self.isEastAsian($0, hinted: hinted) }
        var natural = p.style
        natural.lineHeightPoints = nil
        guard let with = theme.baseline(for: run.style, in: p.style, named: named, eastAsian: ea, gridPitch: pitch, centresInLine: document.spacesForUnderline),
              let without = theme.baseline(for: run.style, in: natural, named: named, eastAsian: ea, gridPitch: pitch, centresInLine: document.spacesForUnderline),
              with > without else { return 0 }
        return _px(with - without) / 2
    }

    /// A turned cell's paragraph, laid out in its own horizontal space and
    /// painted turned a quarter about the corner it reads from (see
    /// `_paintParagraph`): where the painter's origin lies in that space,
    /// and the maps between that space and the page's.
    func _turnedFrame(_ i: Int, _ document: RichDocument) -> (origin: Offset, toPage: (Rect) -> Rect, toLocal: (Offset) -> Offset)? {
        guard i >= 0, i < _cells.count, let c = _cells[i], c.vertical, i < document.paragraphs.count else { return nil }
        let height = c.rowSpan > 1 ? c.turnedPart ?? c.rowHeight : c.ownRowHeight
        let short = c.rowSpan > 1 && !c.wrapsPart ? c.rowHeight - height : 0
        let aligned = document.paragraphs[i].style.alignment
        let indent = _px(document.paragraphs[i].style.indentLeft)
        let fromStart = document.paragraphs[i].style.eastAsian["w:jc"] == nil && (aligned == .left || aligned == .justify)
        let along = c.alongStart + indent
            - short * (aligned == .center ? 0.5 : aligned == .right ? 1 : 0)
            - (theme.wordRules && fromStart && c.direction == .down && indent > 0.01 ? min(indent, _px(2.25)) : 0)
        let origin = Offset(along, c.across + _spaceBefore[i] + _turnedInkShift(i, document))
        if c.direction == .up {
            // (x, y) -> (colLeft + y, rowTop + height - x)
            let ox = c.colLeft, oy = c.rowTop + height
            return (origin,
                    { r in Rect.fromLTRB(ox + r.top, oy - r.right, ox + r.bottom, oy - r.left) },
                    { p in Offset(oy - p.dy, p.dx - ox) })
        }
        // (x, y) -> (colLeft + colWidth - y, rowTop + x)
        let ox = c.colLeft + c.colWidth, oy = c.rowTop
        return (origin,
                { r in Rect.fromLTRB(ox - r.bottom, oy + r.left, ox - r.top, oy + r.right) },
                { p in Offset(p.dy - oy, ox - p.dx) })
    }

    /// Caret rectangle in document space.
    public func caretRect(_ pos: RichPosition, _ document: RichDocument) -> Rect {
        let i = max(0, min(pos.paragraph, count - 1))
        if let box = imageRect(i) {
            return Rect.fromLTWH(box.left - 2, box.top, 2, box.height)
        }
        let g = geometry(i)
        let para = document.paragraphs[i]
        let offset = para.text.isEmpty ? 0 : max(0, min(pos.offset, para.length))
        let lineH = g.painter.preferredLineHeight
        let proto = Rect.fromLTWH(0, 0, 2, lineH)
        let map = _map(i)
        var o = g.painter.getOffsetForCaret(TextPosition(offset: map.painter(offset)), proto)
        let h = g.painter.getFullHeightForCaret(TextPosition(offset: map.painter(offset)), proto)
        // A hung first line is set after a box of negative width, so its text starts left of the painter's 0 — and the
        // engine's caret is held at 0 there, every caret of the first word standing at the left indent. Take x from
        // the letter's own box (or the one before it, at the line's end) where the caret was held.
        if o.dx < 0.01, i < _leadWidth.count, _leadWidth[i] < 0, !para.style.rightToLeft {
            let at = map.painter(offset)
            let next = g.painter.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).first
            let prev = at > map.lead ? g.painter.getBoxesForSelection(TextSelection(baseOffset: at - 1, extentOffset: at)).last : nil
            if let b = next, abs(b.top - o.dy) < lineH / 2 || prev == nil { o = Offset(b.left, o.dy) }
            else if let b = prev { o = Offset(b.right, o.dy) }
        }
        if let t = _turnedFrame(i, document) {
            // (A turned cell's caret is a line across its text's run.)
            return t.toPage(Rect.fromLTWH(t.origin.dx + o.dx, t.origin.dy + o.dy, 2, h > 0 ? h : lineH))
        }
        return Rect.fromLTWH(g.textLeft + o.dx, g.inkTop + o.dy, 2, h > 0 ? h : lineH)
    }

    /// Highlight rectangles for a selection, in document space.
    public func selectionRects(_ sel: RichSelection, _ document: RichDocument) -> [Rect] {
        guard !sel.isCollapsed else { return [] }
        if let block = sel.block {
            // Whole cells: each selected cell's box, once per cell.
            var rects: [Rect] = []
            var seen: Set<String> = []
            // One rect per row a cell covers: a rect starting in a row maps
            // through that row's page piece, which ends at the row's bottom.
            var rowGeo: [Int: (top: Double, height: Double)] = [:]
            for i in document.paragraphs.indices {
                if let c = _cells[i], c.table == block.table, c.firstInRow { rowGeo[c.row] = (c.rowTop, c.ownRowHeight) }
            }
            for i in document.paragraphs.indices {
                guard let c = _cells[i], let ref = document.paragraphs[i].cell, block.contains(ref) else { continue }
                let key = "\(c.row),\(c.column)"
                if seen.contains(key) { continue }
                seen.insert(key)
                for r in c.row ..< c.row + c.rowSpan {
                    guard let g = rowGeo[r] else { continue }
                    rects.append(Rect.fromLTWH(c.colLeft, g.top, c.colWidth, g.height))
                }
            }
            return rects
        }
        let a = document.clamped(sel.start)
        let b = document.clamped(sel.end)
        var rects: [Rect] = []
        for i in a.paragraph ... b.paragraph {
            let g = geometry(i)
            let para = document.paragraphs[i]
            let lo = i == a.paragraph ? a.offset : 0
            let hi = i == b.paragraph ? b.offset : para.length
            if let box = imageRect(i) {
                rects.append(box)
                continue
            }
            if para.text.isEmpty || hi <= lo {
                // A selected empty paragraph (or the newline at a paragraph
                // end inside a multi-paragraph selection) shows as a sliver.
                if i != b.paragraph || para.text.isEmpty {
                    let c = caretRect(RichPosition(paragraph: i, offset: lo), document)
                    rects.append(Rect.fromLTWH(c.left, c.top, 6, c.height))
                }
                continue
            }
            // Clamp each box to the paragraph's body. The builder's `.max`
            // boxes overshoot the line grid by the fraction the line height
            // was rounded away (a 28pt line at spacing 1.0 is 37.33px laid
            // out as 37, so the first box starts at -0.33). A rect that
            // starts above its paragraph belongs, by y, to the paragraph
            // before it — canvasRects then clipped it to that paragraph's
            // bottom and the first line of a selection drew as a hairline.
            let bodyHeight = g.painter.height
            let map = _map(i)
            for box in g.painter.getBoxesForSelection(
                TextSelection(baseOffset: map.painter(lo), extentOffset: map.painter(hi)),
                boxHeightStyle: .max) {
                let top = max(0, box.top)
                let bottom = min(bodyHeight, box.bottom)
                guard bottom > top else { continue }
                if let t = _turnedFrame(i, document) {
                    rects.append(t.toPage(Rect.fromLTRB(t.origin.dx + box.left, t.origin.dy + top,
                                                        t.origin.dx + box.right, t.origin.dy + bottom)))
                    continue
                }
                rects.append(Rect.fromLTRB(g.textLeft + box.left, g.inkTop + top,
                                           g.textLeft + box.right, g.inkTop + bottom))
            }
            if _turnedFrame(i, document) != nil { continue }
            if i != b.paragraph, let last = rects.last {
                // Extend past the line end to show the newline is included.
                rects[rects.count - 1] = Rect.fromLTRB(last.left, last.top, last.right + 6, last.bottom)
            }
        }
        return rects
    }

    /// The position nearest a point in document space.
    public func position(at point: Offset, _ document: RichDocument) -> RichPosition {
        guard count > 0 else { return .start }
        let i = paragraphIndex(at: point)
        let g = geometry(i)
        let para = document.paragraphs[i]
        if para.text.isEmpty { return RichPosition(paragraph: i, offset: 0) }
        var local = Offset(point.dx - g.textLeft, min(max(point.dy - g.inkTop, 0), g.painter.height - 0.01))
        if let t = _turnedFrame(i, document) {
            let q = t.toLocal(point)
            local = Offset(q.dx - t.origin.dx, min(max(q.dy - t.origin.dy, 0), g.painter.height - 0.01))
        }
        let tp = g.painter.getPositionForOffset(local)
        // Left of the painter's 0 on a hung first line (its text set after a box of negative width) the engine answers
        // the line's start: find the letter under the point from the letters' own boxes.
        if local.dx < 0, i < _leadWidth.count, _leadWidth[i] < 0, !para.style.rightToLeft, _turnedFrame(i, document) == nil,
           let first = g.painter.computeLineMetrics().first, local.dy < first.height {
            let map = _map(i)
            let end = g.painter.getLineBoundary(TextPosition(offset: map.lead)).end
            var at = map.lead
            while at < end, let b = g.painter.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).first,
                  local.dx >= (b.left + b.right) / 2 {
                at += 1
            }
            return RichPosition(paragraph: i, offset: para.alignedOffset(max(0, min(map.paragraph(at), para.length))))
        }
        return RichPosition(paragraph: i, offset: para.alignedOffset(max(0, min(_map(i).paragraph(tp.offset), para.length))))
    }

    /// Start and end offsets of the visual line holding `pos`.
    public func lineBounds(_ pos: RichPosition, _ document: RichDocument) -> (start: Int, end: Int) {
        let i = max(0, min(pos.paragraph, count - 1))
        let para = document.paragraphs[i]
        if para.text.isEmpty { return (0, 0) }
        let g = geometry(i)
        let map = _map(i)
        let bound = g.painter.getLineBoundary(TextPosition(offset: map.painter(max(0, min(pos.offset, para.length)))))
        let r = (start: map.paragraph(bound.start), end: map.paragraph(bound.end))
        var end = r.end
        // Exclude the soft-wrap space / hard newline at the end of the line
        // so End lands before it, as editors do.
        if end > r.start && end <= para.length && end > 0 {
            let idx = String.Index(utf16Offset: end - 1, in: para.text)
            if idx < para.text.endIndex, para.text[idx].isWhitespace, end < para.length { end -= 1 }
        }
        return (max(0, r.start), max(r.start, min(end, para.length)))
    }

    /// The position one line up or down from `pos`, keeping `x` (document
    /// space) — or nil at the document's top/bottom edge.
    public func verticalNeighbour(of pos: RichPosition, x: Double, down: Bool,
                                  _ document: RichDocument) -> RichPosition? {
        let c = caretRect(pos, document)
        let probeY = down ? c.bottom + 1 : c.top - 1
        if probeY < 0 || probeY >= totalHeight { return nil }
        return position(at: Offset(x, probeY), document)
    }
    func _behindPictures(_ i: Int) -> [ImageAttachment] {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, i < _inline.count, _cells[i] == nil else { return [] }
        return _inline[i].filter { image in
            guard let float = image.float, !float.takesRoom, !float.wraps, !float.bandsPage, _decoded[image.id] != nil else { return false }
            return image.sourceXML?.containsSubstring("behindDoc=\"1\"") == true
        }
    }

    /// Word's box for a bordered paragraph (lab bdr2, bdr3 over Word for
    /// Windows): the shading fills it inside the lines, the lines stand 1.4pt further out than
    /// the text and its space, and a box of joined paragraphs is one, the sides unbroken down it.
    func _boxSpan(_ i: Int, _ g: ParagraphGeometry, _ document: RichDocument) -> (top: Double, bottom: Double, extra: Double)? {
        guard theme.wordRules, RichTextTheme.wordWindowsPages,
              let b = document.paragraphs[i].style.borders, document.paragraphs[i].cell == nil else { return nil }
        let joinPrev = _bordersJoin(i - 1, i, document), joinNext = _bordersJoin(i, i + 1, document)
        let textBottom = g.textTop + g.painter.height
        var top = g.textTop - (joinPrev ? 0 : b.top.map { _px($0.space) } ?? 0)
        var bottom = textBottom + (joinNext ? 0 : b.bottom.map { _px($0.space) } ?? 0)
        if joinNext, i + 1 < count {
            let n = document.paragraphs[i + 1].style
            if !n.pageBreakInline, !n.pageBreakBefore { bottom = max(bottom, geometry(i + 1).textTop) }
        }
        top = min(top, g.textTop) - _droppedBefore(i, document)
        return (top, bottom, _px(1.4))
    }

    /// The space before a paragraph that opens a page the break ending the
    /// paragraph above made goes from the flow at the page's top, but its box stays: the shading
    /// and the sides run up over it (lab bdr3 b3, before 40: the sides start
    /// 40 above the margin, 32.04 against 72; b2, which opens with its own
    /// break, has none of it).
    /// The paragraph above is nothing but the page break (an empty paragraph): Word then treats the
    /// page as opened by flow, the box top 75 against the margin 72 (lab sbox b1e; b1t, with text
    /// above the break, runs up over the dropped space).
    func _afterBareBreak(_ i: Int, _ document: RichDocument) -> Bool {
        guard i > 0, i < document.paragraphs.count else { return false }
        let p = document.paragraphs[i - 1]
        return p.text.isEmpty && p.image == nil && p.cell == nil && p.style.borders == nil
    }

    func _droppedBefore(_ i: Int, _ document: RichDocument) -> Double {
        let st = document.paragraphs[i].style
        guard theme.wordRules, RichTextTheme.wordWindowsPages, (document.compatibilityMode ?? 12) >= 14,
              st.pageBreakBefore, st.breakEndsPrevious, !st.pageBreakInline, i < _spaceBefore.count,
              !_afterBareBreak(i, document) else { return 0 }
        return max(0, _spaceBefore[i])
    }

    func _paintShading(_ i: Int, _ canvas: any Canvas, _ document: RichDocument, part: PagePiece.Part = .all) {
        if _shadingFloats, part != .rules {
            let g = geometry(i)
            for image in _behindPictures(i) {
                guard let float = image.float, let decoded = _decoded[image.id], !_behindDrawn.contains("\(image.id)") else { continue }
                if _verticalPagePicture(i, float, image) {
                    _drawPictureOnVerticalPage(decoded, image, _floatRect(float, image, g, i), canvas)
                } else {
                    _drawPicture(decoded, image, _floatRect(float, image, g, i), canvas)
                }
                _behindDrawn.insert("\(image.id)")
            }
        }
        if part != .rules, let fill = document.paragraphs[i].style.fill, i < count {
            // The paragraph's own shading, text area wide.
            let g = geometry(i)
            let paint = Paint()
            paint.style = .fill
            paint.color = fill
            var height = g.painter.height
            // (Run on over the space to the next paragraph where it has the
            // same shading and edges: Word shades a block of such paragraphs
            // whole, and lo-4dc8da49's blue stands unbroken down the page
            // where ours left a white strip between the lines.)
            if theme.wordRules, RichTextTheme.wordWindowsPages, _cells[i] == nil, i + 1 < count, i + 1 < document.paragraphs.count,
               _cells[i + 1] == nil, document.paragraphs[i + 1].style.fill == fill, document.paragraphs[i + 1].image == nil {
                let n = geometry(i + 1)
                let gap = n.textTop - (g.textTop + g.painter.height)
                if gap > 0.01, gap < _px(36), abs(n.textLeft - g.textLeft) < 0.5, abs(n.textWidth - g.textWidth) < 0.5 { height += gap }
            }
            if _emptyBreakFragment(i, document) {
                canvas.drawRect(Rect.fromLTRB((g.textLeft - _px(1.4)).rounded(), g.textTop.rounded(), (g.textLeft + g.textWidth + _px(1.4)).rounded(), (g.textTop + g.painter.height).rounded()), paint)
            } else             if let box = _boxSpan(i, g, document), let b = document.paragraphs[i].style.borders {
                let l = g.textLeft - (b.left.map { _px($0.space) } ?? 0) - box.extra
                let r = g.textLeft + g.textWidth + (b.right.map { _px($0.space) } ?? 0) + box.extra
                canvas.drawRect(Rect.fromLTRB(l.rounded(), box.top.rounded(), r.rounded(), box.bottom.rounded()), paint)
            } else {
            canvas.drawRect(Rect.fromLTWH(g.textLeft.rounded(), g.textTop.rounded(), g.textWidth.rounded(), height.rounded()), paint)
            }
        }
        if part != .text, let c = _cells[i], c.firstInRow, let ts = document.tableStyles[c.table] {
            // The row's shading, under every cell of the row: the header's,
            // or a band's.
            let header = c.row == 0 && ts.headerRow
            let bodyRow = c.row - (ts.headerRow ? 1 : 0)
            let color: Color? = header ? (ts.headerFill ?? (theme.wordRules ? nil : theme.textColor.withOpacity(0.06)))
                : (bodyRow % 2 == 0 ? ts.bandFill : ts.bandAltFill)
            if let color {
                let fill = Paint()
                fill.style = .fill
                fill.color = color
                let width = (_columnWidths[c.table] ?? []).reduce(0, +)
                let left = c.colLeft - (_columnWidths[c.table] ?? []).prefix(c.column).reduce(0, +)
                // A cell whose own fill is fully transparent says "no fill"
                // (PowerPoint's `a:noFill` on a cell of a banded table): the
                // row's shading stops at its edges rather than showing through.
                var holes: [(Double, Double)] = []
                var j = i
                while j < count, j < document.paragraphs.count, let cj = _cells[j], cj.table == c.table, cj.row == c.row {
                    if let own = document.paragraphs[j].cell?.fill, own.alpha == 0 || (!theme.wordRules && own.a < 0.999) {
                        holes.append((cj.colLeft, cj.colLeft + cj.colWidth))
                    }
                    j += 1
                }
                // Nor over a cell from a row above that spans down into
                // this one with a fill of its own: drawn first, it was
                // covered by this row's band (tdf149785's "Key Functions",
                // a header cell two rows tall).
                var k = i - 1
                // (Back fifty rows at most: a long table stays linear.)
                while k >= 0, let ck = _cells[k], ck.table == c.table, ck.row >= c.row - 50 {
                    if ck.rowSpan > 1, ck.row < c.row, ck.row + ck.rowSpan > c.row,
                       let own = document.paragraphs[k].cell?.fill, own.alpha > 0 {
                        holes.append((ck.colLeft, ck.colLeft + ck.colWidth))
                    }
                    k -= 1
                }
                holes.sort { $0.0 < $1.0 }
                if holes.isEmpty {
                    canvas.drawRect(Rect.fromLTWH(left.rounded(), c.rowTop.rounded(), width.rounded(), c.ownRowHeight.rounded()), fill)
                }
                var from = left
                for (l, r) in holes.isEmpty ? [] : holes + [(left + width, left + width)] {
                    if l > from {
                        canvas.drawRect(Rect.fromLTRB(from.rounded(), c.rowTop.rounded(), l.rounded(),
                                                      (c.rowTop + c.ownRowHeight).rounded()), fill)
                    }
                    from = max(from, r)
                }
            }
        }
        // The cell's own shading, over the row's; every paragraph of the
        // cell paints it (the same rectangle, so no seam).
        // (For a row that parts over two pages, all its cells' with the
        // rules; its members' own pieces are their text alone.)
        var members = part == .text ? i ..< i : i ..< i + 1
        if part == .rules, let c = _cells[i] {
            var j = i
            while j < count, j < document.paragraphs.count, let d = _cells[j], d.table == c.table, d.row == c.row { j += 1 }
            members = i ..< j
        }
        for k in members {
            guard let c = _cells[k], let color = document.paragraphs[k].cell?.fill else { continue }
            let fill = Paint()
            fill.style = .fill
            fill.color = color
            let height = c.rowSpan > 1 ? c.rowHeight : c.ownRowHeight
            canvas.drawRect(Rect.fromLTWH(c.colLeft.rounded(), c.rowTop.rounded(), c.colWidth.rounded(), height.rounded()), fill)
        }
    }

    /// `theme.baselineShift` for paragraph `i`, in pixels of its first
    /// run's size.
    /// How far each line of paragraph `i` is moved (`cellLineShift`), in
    /// layout pixels; empty for a paragraph outside a table, a turned
    /// cell's, or where the theme moves none.
    func _cellLineShifts(_ i: Int, _ g: ParagraphGeometry, _ document: RichDocument) -> [Double] {
        guard let shift = theme.cellLineShift, i < _cells.count, let c = _cells[i], c.direction == .horizontal else { return [] }
        var k = i
        while k > 0, let d = _cells[k - 1], d.table == c.table, d.row == c.row, d.column == c.column { k -= 1 }
        let top = geometry(k).textTop, at = g.inkTop + _baselineShift(i, document), pt = _px(1)
        guard pt > 0 else { return [] }
        return g.painter.computeLineMetrics().map { shift((at + $0.baseline - top) / pt) * pt }
    }

    /// Slides fontAlgn t, ctr or b on a paragraph whose runs differ in face or size (`alignPerRun`): every run of a line stands on its own glyph box
    /// below the line's top (lab mixrun, PowerPoint's print: Arial, Book Antiqua, PMingLiU and DFKai-SB at 35 pt; the Latin run of a line of Chinese
    /// stands 5.5 pt below it with t, the line's height unchanged). The engine's line has one baseline, the lowest of its runs' own, so each run is
    /// drawn again cut to its own width and moved from it to its box. False when the paragraph is not one of these.
    func _paintPerRunBaselines(_ i: Int, _ painter: TextPainter, at: Offset, _ canvas: any Canvas, _ document: RichDocument) -> Bool {
        let p = document.paragraphs[i]
        guard !theme.wordRules, p.style.alignPerRun, p.runs.count > 1 else { return false }
        let named = _named(p, document)
        func sizePt(_ r: CharStyle) -> Double { r.fontSize ?? named?.char.fontSize ?? _normalChar(document)?.fontSize ?? theme.fontSize }
        let count = p.text.utf16.count
        var spans: [(from: Int, to: Int, top: Double, natural: Double)] = []
        var at0 = 0
        for r in p.runs {
            defer { at0 += r.length }
            guard r.length > 0, at0 + r.length <= count, let top = r.style.alignTop, let nat = r.style.alignNatural else { continue }
            let size = sizePt(r.style) * fontScale
            spans.append((at0, at0 + r.length, top * size, nat * size))
        }
        guard spans.count > 1 else { return false }
        let map = _map(i)
        let starts = _lineStarts(painter, map, count: count)
        let lines = painter.computeLineMetrics()
        guard starts.count == lines.count else { return false }
        var painted = false
        for (k, st) in starts.enumerated() {
            let en = k + 1 < starts.count ? starts[k + 1] : count
            let here = spans.filter { $0.from < en && $0.to > st }
            guard let line = here.map({ $0.natural }).max() else { continue }
            let m = lines[k]
            let y = at.dy + m.baseline
            let above = k == 0 ? -1_000_000 : y - (m.baseline - lines[k - 1].baseline) * 3 / 4
            let below = k == lines.count - 1 ? 1_000_000 : y + (lines[k + 1].baseline - m.baseline) / 4
            for sp in here {
                let a = max(sp.from, st), b = min(sp.to, en)
                let boxes = painter.getBoxesForSelection(TextSelection(baseOffset: map.painter(a), extentOffset: map.painter(b)))
                guard let x0 = boxes.map({ $0.left }).min(), let x1 = boxes.map({ $0.right }).max() else { continue }
                let shift = _px(sp.top - line)
                canvas.save()
                canvas.clipRect(Rect.fromLTRB(at.dx + x0 - 0.5, above + shift, at.dx + x1 + 0.5, below + shift))
                canvas.translate(0, shift)
                painter.paint(canvas, at)
                canvas.restore()
                painted = true
            }
        }
        return painted
    }

    /// `painter` drawn at `at` line by line, each moved by its shift and
    /// cut to a band from a quarter of the way past the line above's
    /// baseline to the same past its own (a line outside its band is
    /// left out whole, not drawn under the cut).
    func _paintShiftedLines(_ painter: TextPainter, at: Offset, _ shifts: [Double], _ canvas: any Canvas) {
        let lines = painter.computeLineMetrics()
        for (k, m) in lines.enumerated() where k < shifts.count {
            let y = at.dy + m.baseline
            let above = k == 0 ? -1_000_000 : y - (m.baseline - lines[k - 1].baseline) * 3 / 4
            let below = k == lines.count - 1 ? 1_000_000 : y + (lines[k + 1].baseline - m.baseline) / 4
            canvas.save()
            canvas.clipRect(Rect.fromLTRB(-1_000_000, above + shifts[k], 1_000_000, below + shifts[k]))
            canvas.translate(0, shifts[k])
            painter.paint(canvas, at)
            canvas.restore()
        }
    }

    /// Restore a fixed frame's overflowing indent without moving ink from
    /// a later line. Tight lines can overlap: separate text passes, rather
    /// than clipping the whole paragraph into horizontal bands.
    func _paintFixedBoxFirstLine(_ i: Int, _ painter: TextPainter, at: Offset,
                                         _ shifts: [Double], _ canvas: any Canvas) -> Bool {
        guard i < _boxFirstLineShift.count, _boxFirstLineShift[i] > 0,
              let frame = _fixedTextFrame else { return false }
        let length = painter.plainText.utf16.count
        let end = painter.getLineBoundary(TextPosition(offset: 0)).end
        guard end > 0, end <= length else { return false }
        var first = painter
        var rest: TextPainter?
        if end < length {
            // Keys 0/1 belong to scaled runs. These masks use the same
            // line boundary for the lifetime of this immutable painter.
            guard let onlyFirst = _clearedPainter(painter, [end..<length], key: 2,
                                                  clearBackgroundAndDecoration: true),
                  let onlyRest = _clearedPainter(painter, [0..<end], key: 3,
                                                 clearBackgroundAndDecoration: true) else { return false }
            first = onlyFirst
            rest = onlyRest
        }
        canvas.save()
        // (A turned box is not clipped: zh-b24b396a's "30" labels have the
        // "3" at the indent, past the box's 7.8pt, in the text of Word's
        // print, as the box's own paint does not clip.)
        if !_turnedBox {
            canvas.clipRect(Rect.fromLTRB(frame.left, -1_000_000, frame.right, 1_000_000),
                            clipOp: .intersect, doAntiAlias: false)
        }
        canvas.translate(_boxFirstLineShift[i], shifts.first ?? 0)
        first.paint(canvas, at)
        canvas.restore()
        if let rest {
            if shifts.isEmpty { rest.paint(canvas, at) }
            else { _paintShiftedLines(rest, at: at, shifts, canvas) }
        }
        return true
    }

    /// Where paragraph `i`'s painter is drawn from, down the layout: its
    /// ink top moved by its face's baseline share. (Slides set each line
    /// on PowerPoint's whole points from it.)
    public func drawnTextTop(_ i: Int, _ document: RichDocument) -> Double {
        geometry(i).inkTop + _baselineShift(i, document)
    }

    func _baselineShift(_ i: Int, _ document: RichDocument) -> Double {
        let base = _baselineShiftBase(i, document)
        guard let drop = document.paragraphs[i].style.cellFontAlignDrop, !theme.wordRules else { return base }
        let run = document.paragraphs[i].runs.first
        var size = run?.style.fontSize ?? document.styles.resolve(document.paragraphs[i].style)?.char.fontSize ?? theme.fontSize
        if fontScale != 1 { size = max(1, (size * fontScale).rounded()) }
        return base + drop * _px(size)
    }
    func _baselineShiftBase(_ i: Int, _ document: RichDocument) -> Double {
        guard theme.singleLineHeight != nil else { return 0 }
        let p = document.paragraphs[i]
        guard let run = p.runs.first else { return 0 }
        if let points = p.style.lineHeightPoints, !p.style.lineHeightIsMinimum, let share = theme.exactLineDescentShare {
            // A line of so many points has its baseline a fixed share of
            // it down, whatever the face: the engine's own sets it by the
            // drawn face's share.
            let name = run.style.fontFamily ?? theme.fontFamily
            let family = name.map { theme.fontFamilyResolver?($0) ?? $0 }
            let drawn = theme.descentShare(family: family, bold: run.style.bold, italic: run.style.italic)
            // (A Han run in a face PowerPoint does not have is drawn in Microsoft JhengHei there: 2724 units a line, 521 below.)
            let jheng = p.style.eastAsian["a:missingFaceJhenghei"] == "1" && theme.faceMissingOnWindows?(name ?? "") == true
                && (p.text.unicodeScalars.first.map { $0.value >= 0x4E00 && $0.value <= 0x9FFF } ?? false)
            var below = share
            if let least = theme.exactLineDescentOfSize, points > 0 {
                var size = run.style.fontSize ?? document.styles.resolve(p.style)?.char.fontSize
                    ?? document.styles[RichNamedStyle.normalId]?.char.fontSize ?? theme.fontSize
                if fontScale != 1 { size = max(1, (size * fontScale).rounded()) }
                below = max(share, least * size / points)
                // (PowerPoint for Windows, lab p3ls: up to single's height the
                // line keeps its natural depth below the baseline, so the
                // whole of the spacing lies above; over single it takes
                // 0.255 of the extra and 0.072 of the size besides below, the
                // first baseline never nearer than 0.755 of the size to the
                // line's top. Whatever the size and the face.)
                if let natural = theme.singleLineHeight, theme.exactLinesAsPowerPoint {
                    let single = natural * size
                    // (The foot stands on the face PowerPoint draws; the strut below on the stand-in this engine draws.)
                    let printed = jheng ? 1.2 * size : single
                    let depth = jheng ? 521.0 / 2724 * printed : drawn * single
                    var foot = depth
                    if points > printed { foot += 0.072 * size + 0.255 * (points - printed) }
                    // (Up to single's height the foot is a quarter of the line or the natural depth, whichever is
                    // less: PowerPoint for Windows, lab exactsmall, 44 pt Arial and DFKai-SB in exact lines of 12-30 pt
                    // put the first baseline 0.75 of the line under the top, in either face; lab p3ls at 18-36 pt, the
                    // lines from 0.69 of the size up, where the 0.755-size floor below came from, agrees.)
                    if points <= printed { foot = min(depth, 0.25 * points) } else { foot = min(foot, points + depth - 0.755 * size) }
                    foot -= 0.012 * size
                    // (The line is held by a forced strut set evenly about its face — see `_strut`'s Slides stand-in in the paragraph's
                    // painter — where `drawn` shares the line out by the face's proportions: the difference of the two baselines.)
                    let evenly = (points - single) * (0.5 - drawn)
                    return _px(points * drawn - foot + evenly)
                }
            }
            return _px(points * (drawn - below))
        }
        let k = theme.baselineShift(for: run.style, in: p.style, depth: _mixedFace[i]?.depth)
        guard k != 0 else { return 0 }
        if let mixed = _mixedFace[i] { return k * _px(mixed.size) }
        var size = run.style.fontSize ?? document.styles.resolve(p.style)?.char.fontSize
            ?? document.styles[RichNamedStyle.normalId]?.char.fontSize ?? theme.fontSize
        if fontScale != 1 { size = max(1, (size * fontScale).rounded()) }
        return k * _px(size)
    }

    /// Slides: how much of the last line's foot, over single's, does not count toward the text's height. PowerPoint
    /// (lab verdana-ls, Verdana and Calibri at 18-40 pt, 110%): a line over single has its extra above it, and the
    /// text of a centred or bottom-anchored box stands as if the last line's foot were the single line's own, so
    /// the foot `baselineShift` models is dropped back to the natural depth. In pixels; 0 elsewhere.
    public func trailingExtra(_ document: RichDocument) -> Double {
        guard theme.exactLinesAsPowerPoint, let single = theme.singleLineHeight else { return 0 }
        guard let i = document.paragraphs.lastIndex(where: { !$0.runs.isEmpty }) else { return 0 }
        if document.paragraphs[i].style.lineHeightPoints != nil { return _exactFootExtra(i, document) }
        let p = document.paragraphs[i]
        guard p.style.lineHeightPoints == nil, let run = p.runs.last else { return 0 }
        let multiple = max(0.1, p.style.lineSpacing - theme.lineSpacingReduction)
        guard multiple > 1 else { return 0 }
        let name = run.style.fontFamily ?? theme.fontFamily
        let family = name.map { theme.fontFamilyResolver?($0) ?? $0 }
        let drawn = theme.descentShare(family: family, bold: run.style.bold, italic: run.style.italic)
        let depth = _mixedFace[i]?.depth ?? name.flatMap { theme.ownDescentShare?($0) } ?? drawn
        let natural = single * depth
        let foot = 0.25 * (multiple * single) + max(0.013 - 0.07 * depth, natural - 0.25 * single)
        guard foot > natural else { return 0 }
        var size = run.style.fontSize ?? document.styles.resolve(p.style)?.char.fontSize
            ?? document.styles[RichNamedStyle.normalId]?.char.fontSize ?? theme.fontSize
        if fontScale != 1 { size = max(1, (size * fontScale).rounded()) }
        if let mixed = _mixedFace[i], mixed.size > 0 { size = mixed.size }
        return (foot - natural) * _px(size)
    }

    /// The lines of paragraph `piece.paragraph` that `piece` holds, as a
    /// painter of their own, where they stand below the paragraph's first
    /// line, and whether they begin it — or nil when the piece is the
    /// whole paragraph (or the paragraph is one this does not take
    /// apart: a table cell's, one with a picture in it).
    ///
    /// For PowerPoint's columns. A piece is otherwise the whole paragraph
    /// seen through a window, which is exact while lines keep to their
    /// boxes; at a spacing under single they do not — the next line's
    /// ascenders stand in the last line's box, and showed as a row of
    /// specks under the foot of a column.
    func _linesPainter(_ piece: PagePiece, _ document: RichDocument)
        -> (painter: TextPainter, top: Double, first: Bool, paragraph: RichParagraph)? {
        let i = piece.paragraph
        guard theme.singleLineHeight != nil, _cells[i] == nil, i >= _inline.count || _inline[i].isEmpty else { return nil }
        let g = geometry(i)
        let p = document.paragraphs[i]
        let from = piece.flowTop - g.textTop, to = piece.flowBottom - g.textTop
        let whole = g.painter.height
        guard from > 0.5 || to < whole - 0.5, !p.text.isEmpty else { return nil }
        let start = from <= 0.5 ? 0 : g.painter.getLineBoundary(g.painter.getPositionForOffset(Offset(1, from + 1))).start
        let end = to >= whole - 0.5 ? p.length : g.painter.getLineBoundary(g.painter.getPositionForOffset(Offset(1, to - 1))).end
        guard end > start else { return nil }
        var head = p
        _ = head.split(at: min(end, p.length))
        let lines = start > 0 ? head.split(at: start) : head
        let (span, inline, inserts) = _span(for: lines, at: nil, document, textWidth: g.textWidth)
        // (Only where the painter's text is the paragraph's own, offset
        // for offset: nothing put in for Word's line rules.)
        guard inline.isEmpty, inserts.isEmpty else { return nil }
        var align = Self._textAlign(p.style.alignment)
        if p.style.rightToLeft {
            switch p.style.alignment {
            case .left: align = .right
            case .right: align = .left
            default: break
            }
        }
        let painter = TextPainter(text: span, textAlign: align, textDirection: p.style.rightToLeft ? .rtl : .ltr)
        painter.fractionalLineHeights = g.painter.fractionalLineHeights
        painter.layout(minWidth: g.textWidth, maxWidth: g.textWidth)
        let top = start == 0 ? 0 : g.painter.getOffsetForCaret(TextPosition(offset: start), Rect.zero).dy
        return (painter, top, start == 0, lines)
    }

    /// The raised and lowered runs of `p`, drawn where they belong: each
    /// stretch of one on a line again in its own style, up by three
    /// tenths of the size it was shrunk from, or down by a fifth —
    /// PowerPoint's and Word's superscript and subscript. `painter` is
    /// the paragraph's (or its lines'), painted at `origin`, in which the
    /// runs hold their place unseen.
    /// `leading`: only the stretches that open their line (true), or
    /// only the others (false). Those that open a line are drawn before
    /// it, so a PDF holds them in reading order: Word's print of a note
    /// reads "i Endnote" and ours read "Endnote i" (endnotes,
    /// Bug54849), the mark drawn after its line.
    func _paintScripts(_ p: RichParagraph, _ painter: TextPainter, at origin: Offset,
                               _ canvas: any Canvas, _ document: RichDocument, map: _OffsetMap? = nil, leading: Bool? = nil) {
        guard p.runs.contains(where: { $0.style.script != .normal }) else { return }
        // (Drawn in their line already, shifted: `textStyle`.)
        if theme.wordRules, NativeParagraphBuilder.supportsBaselineShift { return }
        let named = document.styles.resolve(p.style)
        let units = Array(p.text.utf16)
        var pos = 0
        for run in p.runs {
            let from = pos, to = min(units.count, pos + run.length)
            pos += run.length
            guard run.style.script != .normal, to > from else { continue }
            let style = theme.textStyle(for: run.style, in: p.style, backdrop: p.cell?.fill, named: named, normal: document.styles[RichNamedStyle.normalId]?.char, scale: scale, fontScale: fontScale)
            // The size it was shrunk from (the style's is 65% of it).
            var plain = run.style
            plain.script = .normal
            let full = theme.scriptSizeWholeUp || RichTextTheme.wordWindowsPages
                ? theme.textStyle(for: plain, in: p.style, named: named, normal: document.styles[RichNamedStyle.normalId]?.char, scale: scale, fontScale: fontScale).fontSize ?? 0
                : (style.fontSize ?? 0) / 0.65
            // (Measured on PowerPoint's page: 7.0 pt up and 5.0 down at 24 pt.
            // Word raises one further: 3.6pt over 10pt text and 4.08 over
            // 11 and 12pt in its prints — every note mark of endnotes,
            // footnotes, bug65649 and three more, Calibri and Times alike
            // — 0.355 of the size within its 0.24pt raster, where 0.3 set
            // them 0.6pt low.)
            let ratio = full > 0 ? (style.fontSize ?? 0) / full : 0.65
            let up = theme.wordRules ? (ratio < 0.6 ? 1 - ratio : 0.355) : 0.3
            let dy = run.style.script == .superscript ? -up * full : 0.2 * full
            var a = from
            while a < to {
                // To the end of the run or of its line, whichever is first.
                // (The painter's offsets are the paragraph's but for what
                // the layout put in: `map`.)
                let line = painter.getLineBoundary(TextPosition(offset: map?.painter(a) ?? a))
                let b = max(a + 1, min(to, map?.paragraph(line.end) ?? line.end))
                if let leading {
                    // (Opening its line: nothing but spaces before it there.)
                    let lineStart = map?.paragraph(line.start) ?? line.start
                    let opens = (lineStart ..< a).allSatisfy { $0 < units.count && (units[$0] == 0x20 || units[$0] == 0x09) }
                    if opens != leading { a = b; continue }
                }
                let boxes = painter.getBoxesForSelection(TextSelection(baseOffset: map?.painter(a) ?? a,
                                                                       extentOffset: (map?.painter(b - 1) ?? b - 1) + 1))
                if let box = boxes.first {
                    let text = String(decoding: units[a ..< b], as: UTF16.self)
                    // At the face's own height, as the box it stood in unseen
                    // is: the two then share a baseline.
                    // (Its shadow with it: the one held in the line casts none.)
                    var shown = run.style
                    shown.script = .normal
                    let shadows = theme.textStyle(for: shown, in: p.style, backdrop: p.cell?.fill, named: named,
                                                  normal: document.styles[RichNamedStyle.normalId]?.char,
                                                  scale: scale, fontScale: fontScale).shadows
                    let plain = TextStyle(color: style.color, fontSize: style.fontSize, fontWeight: style.fontWeight,
                                          fontStyle: style.fontStyle, letterSpacing: style.letterSpacing,
                                          shadows: shadows,
                                          fontFeatures: style.fontFeatures, decoration: style.decoration,
                                          decorationColor: style.decorationColor, fontFamily: style.fontFamily,
                                          fontFamilyFallback: style.fontFamilyFallback)
                    let tp = TextPainter(text: TextSpan(text: text, style: plain), textDirection: p.style.rightToLeft ? .rtl : .ltr)
                    tp.layout(minWidth: 0, maxWidth: Double.infinity)
                    tp.paint(canvas, Offset(origin.dx + box.toRect().left, origin.dy + box.toRect().top + dy))
                    tp.dispose()
                }
                a = b
            }
        }
    }

    /// One of paragraph `i`'s inline items (`_inline[i][k]`), drawn where its paragraph's paint puts it — or, a floating
    /// object while the flow records them (`_deferredFloats`), kept to be drawn in the page's stacking order.
    @inline(never)
    func _paintInlineItem(_ i: Int, _ k: Int, _ g: ParagraphGeometry, _ all: [TextBox], _ canvas: any Canvas, _ document: RichDocument) {
        if _paintMode == 1, _inline[i][k].float.map({ !$0.takesRoom }) == true { return }
        let slot = _inlineBoxes[i][k]
        guard slot < all.count else { return }
        let box = all[slot]
        let image = _inline[i][k]
        if image.float != nil, image.isHiddenObject { return }
        var rect = box.toRect().shift(Offset(g.textLeft, g.inkTop))
        // (Word's lab tightstep J: a picture anchored in a line above this piece was drawn whole by the piece that holds
        // that line; the piece that goes on, its range over the picture, drew it a second time, 108pt lower.)
        if let from = _pieceContinuesFrom, image.float.map({ !$0.takesRoom }) == true, rect.bottom <= from + 0.5 {
            RuleTrace.hit("word-a-piece-that-goes-on-does-not-draw-a-picture-anchored-above-it-again")
            return
        }
        if let over = _inlineOverflow[image.id], image.float == nil { rect = Rect.fromLTRB(rect.left, rect.top, rect.right + over, rect.bottom) }
        if let real = _pageFill[image.id], image.float == nil {
            let down = _lineCentre[image.id] ?? 0
            rect = Rect.fromLTRB(rect.left, rect.top + down, rect.right, rect.top + down + real)
        }
        if _behindDrawn.contains("\(image.id)") { return }
        if _recordFloat(i, k, image) { return }
        // (An equation on a line the 1.5-spacing rule moved down goes down with the line's text:
        // jpn-z22855378-6fca0f's 'Δx≫σ' stood 9.6pt above its text's baseline.)
        if theme.wordRules, RichTextTheme.wordWindowsPages, image.float == nil,
           let pair = Self._paired(g.painter), image.name == "m:oMath" || pair.objects {
            let raw = Self._rawLineBottoms(g.painter), mid = box.toRect().top + box.toRect().height / 2
            if pair.shifts.count == raw.count, let line = raw.firstIndex(where: { mid < $0 }) {
                rect = rect.shift(Offset(0, pair.shifts[line]))
            }
        }
        if theme.wordRules, let float = image.float, !float.takesRoom {
            // A floating object, from its paragraph by its place:
            // a picture, or a text box's text; one that cannot
            // be drawn is left out.
            if image.textBox?.fitsText == true { _ = _textBox(image, document) }
            rect = _floatRect(float, image, g, i)
            // (Word writes a drop cap's text after the page's body text, so a reader of the page finds
            // it as one run at the end: lo-e6dce9d6's "- – — ".)
            if _dropCapPass == 1, image.isDropCap { return }
            if _decoded[image.id] == nil {
                if _verticalPagePicture(i, float, image) { return }
                _paintOutline(image, rect, canvas)
                if let inside = _textBox(image, document), let text = image.textBox {
                    self._paintTurnedTextBox(inside, text, image, rect, canvas, clips: true)
                }
                return
            }
        }
        // (A flow's drawing in a line, wider than the column, drawn at its own size and scaled down about its corner: see
        // `_paintOwnPicture`.)
        var fitted = false
        if _fitsToColumn(image), _decoded[image.id] == nil, case let natural = _px(image.width), natural > 1, rect.width < natural - 0.5 {
            let k = rect.width / natural
            canvas.save()
            canvas.translate(rect.left, rect.top)
            canvas.scale(k, k)
            rect = Rect.fromLTWH(0, 0, natural, rect.height / k)
            fitted = true
        }
        defer { if fitted { canvas.restore() } }
        let paint = Paint()
        if theme.wordRules, image.float == nil {
            let room = _pictureRoom(image)
            // (Not its left, in a frame placed on the page: the drawing stands at
            // the frame's x, effect extent or none — lab frame.)
            let framedOnPage = document.paragraphs[i].style.frame.map { $0.verticalAnchor == "page" && $0.horizontalAnchor == "page" } ?? false
            rect = Rect.fromLTRB(rect.left + (framedOnPage ? 0 : room.left), rect.top + room.top, rect.right - room.right, rect.bottom - room.bottom)
        }
        if _dropCapPass == 1, image.isDropCap { return }
        if let decoded = _decoded[image.id] {
            let clipped = _clipToCell(i, image, rect, canvas)
            if let f = image.float, _verticalPagePicture(i, f, image) {
                _drawPictureOnVerticalPage(decoded, image, rect, canvas)
            } else {
                _drawPicture(decoded, image, rect, canvas)
            }
            _paintFrame(image, rect, canvas)
            if clipped { canvas.restore() }
        } else if let inside = _textBox(image, document), let text = image.textBox {
            // (A text box in the line keeps its fill and outline as a floating one does:
            // lo-ffef711a's two boxes, red and blue fills, stood bare in ours.)
            if theme.wordRules { _paintOutline(image, rect, canvas) } else { _ = _paintObject(image, rect, canvas) }
            _paintTurnedTextBox(inside, text, image, rect, canvas)
        } else if theme.wordRules, image.name == "checkbox" || image.name == "checkbox-on", let outline = image.outline {
            // (A form's check box: see where it is set. Stroked
            // inside its square, as Word's 0.72 line is; a ticked
            // one crossed corner to corner.)
            let stroke = Paint()
            stroke.style = .stroke
            stroke.strokeWidth = _px(outline.width)
            stroke.color = outline.color ?? theme.textColor
            canvas.drawRect(rect, stroke)
            if image.name == "checkbox-on" {
                canvas.drawLine(rect.topLeft, rect.bottomRight, stroke)
                canvas.drawLine(rect.bottomLeft, rect.topRight, stroke)
            }
        } else if !_paintObject(image, rect, canvas) {
            // (An object in the line that the app draws — chartex's
            // line chart, a space after it — is drawn as one alone in
            // its paragraph is; any other, a grey stand-in.)
            paint.style = .fill
            paint.color = Color(0x22808080)
            canvas.drawRect(rect, paint)
        }
    }

    /// Where the flow's pieces stand while they paint: the piece's clip and its shift, for a
    /// floating object kept back (`_deferredFloats`) to be drawn under them again.
    enum _PieceClip { case rect(Rect), path(Path) }
    struct _DeferredFloat {
        let page: Int, z: Int64, seq: Int, i: Int, k: Int, behind: Bool
        let clip: _PieceClip, dx: Double, dy: Double, columnShift: Double
        /// Anchored in a vertical-text cell: drawn by `_paintVerticalCellFloats`' rule, not as a line's item.
        var turned = false
    }

    /// A floating object's place in its story's stack: its wp:anchor `relativeHeight`, or a VML
    /// shape's `z-index`; 0 without either (it then keeps its place in the text).
    static func _stackHeight(_ image: ImageAttachment) -> Int64 {
        guard let xml = image.sourceXML else { return 0 }
        func number(after key: String) -> Int64? {
            guard let r = xml.rangeOfSubstring(key) else { return nil }
            var n: Int64 = 0, any = false, sign: Int64 = 1
            for c in xml[r.upperBound...] {
                if c == " " && !any { continue }
                if c == "-" && !any { sign = -1; continue }
                guard c.isASCII, let d = c.wholeNumberValue else { break }
                n = n * 10 + Int64(d); any = true
            }
            return any ? sign * n : nil
        }
        return number(after: "relativeHeight=\"") ?? number(after: "z-index:") ?? 0
    }

    /// While the flow records (`_deferredFloats` set), a floating object of paragraph `i` (`k` its
    /// inline item, -1 its own picture) is kept with its piece's frame instead of drawn: Word stacks
    /// the objects that float over the text by their height, whichever paragraph holds them, all
    /// above the story's text (a later paragraph's text never covers an earlier one's object).
    /// True when the caller is not to draw it now.
    func _recordFloat(_ i: Int, _ k: Int, _ image: ImageAttachment, turned: Bool = false) -> Bool {
        let behind = image.sourceXML?.containsSubstring("behindDoc=\"1\"") == true || Self._stackHeight(image) < 0
        // (The pass before the text keeps the objects behind it, and draws nothing.)
        if _behindPass {
            guard _deferredFloats != nil, image.float != nil, behind, let frame = _pieceFrame else { return true }
            _deferredFloats!.append(_DeferredFloat(page: frame.page, z: Self._stackHeight(image), seq: _deferredFloats!.count, i: i, k: k, behind: true,
                                                   clip: frame.clip, dx: frame.dx, dy: frame.dy, columnShift: _floatColumnShift))
            return true
        }
        guard _deferredFloats != nil, theme.wordRules, image.float != nil, let frame = _pieceFrame else { return false }
        // (One behind the text that the pass before it missed is drawn where its paragraph draws it.)
        if behind { return false }
        if _dropCapPass == 1, image.isDropCap { return true }
        _deferredFloats!.append(_DeferredFloat(page: frame.page, z: Self._stackHeight(image), seq: _deferredFloats!.count, i: i, k: k, behind: false,
                                               clip: frame.clip, dx: frame.dx, dy: frame.dy, columnShift: _floatColumnShift, turned: turned))
        return true
    }

    /// The kept floating objects drawn, page by page, lowest first (ties in the text's order).
    /// (With `_keepFloats` set, the objects over the text are handed to it instead: a page's header and footer
    /// share one stack, so their page draws both stories' objects together, by height — lab wob3z2 hfw1/hfw2.)
    func _flushFloats(_ canvas: any Canvas, _ document: RichDocument, front: Bool = false) {
        guard let kept = _deferredFloats else { return }
        _deferredFloats = nil
        if front, let sink = _keepFloats { sink(kept); return }
        for f in kept.sorted(by: { ($0.page, $0.z, $0.seq) < ($1.page, $1.z, $1.seq) }) { _paintKept(f, canvas, document) }
    }

    /// One kept floating object (`_DeferredFloat`), drawn in its piece's frame.
    func _paintKept(_ f: _DeferredFloat, _ canvas: any Canvas, _ document: RichDocument) {
        canvas.save()
        switch f.clip {
        case .rect(let r): canvas.clipRect(r)
        case .path(let p): canvas.clipPath(p, doAntiAlias: false)
        }
        canvas.translate(f.dx, f.dy)
        _floatColumnShift = f.columnShift
        let g = geometry(f.i)
        let image = f.k < 0 ? document.paragraphs[f.i].image : f.k < _inline[f.i].count ? _inline[f.i][f.k] : nil
        if let image, f.behind, _behindDrawn.contains("\(image.id)") { canvas.restore(); return }
        if f.turned {
            if let image, let float = image.float, !image.isHiddenObject { _paintOutline(image, _floatRect(float, image, g, f.i), canvas) }
        } else if f.k < 0 {
            if let image, let box = imageRect(f.i) { _paintOwnPicture(f.i, image, box, canvas, document) }
        } else if let all = g.painter.inlinePlaceholderBoxes {
            _paintInlineItem(f.i, f.k, g, all, canvas, document)
        }
        _floatColumnShift = 0
        if f.behind, let image { _behindDrawn.insert("\(image.id)") }
        canvas.restore()
    }

    /// Whether a flow fits `image` to its column when it is wider (`fitsWideObjects`): not a floating one, a box that grows to
    /// its text, a rule, or an equation (which keeps a baseline of its own).
    func _fitsToColumn(_ image: ImageAttachment) -> Bool {
        fitsWideObjects && image.float == nil && image.textBox?.growsToFit != true && image.name != "hr" && image.baseline == nil
    }

    /// Paragraph `i`'s own picture (or text box) in `box`.
    func _paintOwnPicture(_ i: Int, _ image: ImageAttachment, _ box: Rect, _ canvas: any Canvas, _ document: RichDocument) {
        // (A flow's drawing wider than the column, fitted to it (`fitsWideObjects`): drawn at the size the file gives and scaled
        // down about its corner, so its text and strokes keep their proportions.)
        if _fitsToColumn(image), _decoded[image.id] == nil,
           case let natural = _px(image.width), natural > 1, box.width < natural - 0.5 {
            let k = box.width / natural
            canvas.save()
            canvas.translate(box.left, box.top)
            canvas.scale(k, k)
            _paintOwnPictureAtSize(i, image, Rect.fromLTWH(0, 0, natural, box.height / k), canvas, document)
            canvas.restore()
            return
        }
        _paintOwnPictureAtSize(i, image, box, canvas, document)
    }

    private func _paintOwnPictureAtSize(_ i: Int, _ image: ImageAttachment, _ box: Rect, _ canvas: any Canvas, _ document: RichDocument) {
        // (A floating object the file hides, `wp:docPr hidden="1"` (the Selection Pane's eye), is neither shown nor printed.)
        if image.float != nil, image.isHiddenObject { return }
        let turnedBox = _decoded[image.id] == nil && image.textBox != nil && _horizontalBoxOnVerticalPage(i, image)
        let drawn = _decoded[image.id] == nil && !turnedBox && _paintOutline(image, box, canvas)
        if let decoded = _decoded[image.id] {
            let clipped = _clipToCell(i, image, box, canvas)
            if let f = image.float, _verticalPagePicture(i, f, image) {
                _drawPictureOnVerticalPage(decoded, image, box, canvas)
            } else {
                _drawPicture(decoded, image, box, canvas)
            }
            _paintFrame(image, box, canvas)
            if clipped { canvas.restore() }
        } else if let inside = _textBox(image, document), let text = image.textBox {
            // A text box: its text, set inside it.
            if !_paintHorizontalBoxOnVerticalPage(i, inside, text, image, box, canvas) {
                var textBox = box
                if image.float == nil, let line = _inlineTextClamp(image, i, document) { textBox = Rect.fromLTRB(box.right - _px(line), box.top, box.right, box.bottom) }
                _paintTurnedTextBox(inside, text, image, textBox, canvas)
            }
        } else if !drawn, !(theme.wordRules && image.float.map({ !$0.takesRoom }) == true) {
            // (No stand-in for a floating object the editor cannot
            // draw: it would lie over the text it floats beside.)
            let paint = Paint()
            paint.style = .fill
            paint.color = Color(0x22808080)
            canvas.drawRect(box, paint)
        }
    }

    /// The order a paragraph's anchored objects are painted in: Word stacks them by
    /// wp:anchor relativeHeight, not by where they stand in the text (2263e221: a group
    /// written after a white box, but with the higher relativeHeight, stands over it).
    /// Inline items and objects without a height keep their places.
    @inline(never)
    func _floatPaintOrder(_ i: Int) -> [Int] {
        let items = _inline[i]
        let all = Array(items.indices)
        guard theme.wordRules, RichTextTheme.wordWindowsPages, items.count > 1 else { return all }
        var slots: [Int] = [], heights: [Int: Int64] = [:]
        for k in all {
            guard items[k].float != nil, let xml = items[k].sourceXML,
                  let r = xml.rangeOfSubstring("relativeHeight=\"") else { continue }
            var n: Int64 = 0, any = false
            for c in xml[r.upperBound...] {
                guard let d = c.wholeNumberValue, c.isASCII else { break }
                n = n * 10 + Int64(d); any = true
            }
            if any { slots.append(k); heights[k] = n }
        }
        guard slots.count > 1 else { return all }
        let sorted = slots.sorted { (heights[$0] ?? 0, $0) < (heights[$1] ?? 0, $1) }
        var out = all
        for (slot, k) in zip(slots, sorted) { out[slot] = k }
        return out
    }

    /// A paragraph's drop caps alone, painted in the pass after the page's body.
    func _paintDropCaps(_ i: Int, _ canvas: any Canvas, _ document: RichDocument) {
        guard i < _inline.count, !_inline[i].isEmpty, let all = geometry(i).painter.inlinePlaceholderBoxes else { return }
        let g = geometry(i)
        for k in _inline[i].indices where _inline[i][k].isDropCap {
            let slot = _inlineBoxes[i][k]
            guard slot < all.count else { continue }
            let image = _inline[i][k]
            var rect = all[slot].toRect().shift(Offset(g.textLeft, g.inkTop))
            if let float = image.float, !float.takesRoom { rect = _floatRect(float, image, g, i) }
            else if image.float == nil { continue }
            if _decoded[image.id] != nil { continue }
            if let float = image.float, _verticalPagePicture(i, float, image) { continue }
            _paintOutline(image, rect, canvas)
            if let inside = _textBox(image, document), let text = image.textBox {
                _paintTurnedTextBox(inside, text, image, rect, canvas)
            }
        }
    }

    /// Word for Windows draws the rule under a table cell's closing underlined
    /// spaces, up to the cell's right edge (zh-e61c3dff's form row, "联系方式"
    /// and eight of them: 337-379 in its print; zh-77bd4900's "□其他" and
    /// twelve: 661-709, the rest hanging past the edge unseen). The engine
    /// hangs spaces that end a line and drops their decoration, and making them
    /// take room moved lines in a dozen documents, so the rule is drawn here
    /// over the spaces the line leaves where they are: whole spaces that fit.
    func _paintClosingUnderline(_ i: Int, _ g: ParagraphGeometry, at textAt: Offset, _ canvas: any Canvas, _ document: RichDocument) {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, i < document.paragraphs.count else { return }
        let p = document.paragraphs[i]
        guard p.cell != nil, p.style.alignment == .left, p.text.hasSuffix(" "), p.runs.last?.style.underline == true else { return }
        let units = Array(p.text.utf16)
        var closing = units.count
        while closing > 0, units[closing - 1] == 0x20 { closing -= 1 }
        guard closing > 0 else { return }
        func leafStyle(_ span: InlineSpan, _ inherited: TextStyle?) -> TextStyle? {
            guard let text = span as? TextSpan else { return inherited }
            let own = text.style ?? inherited
            if let children = text.children, let last = children.last { return leafStyle(last, own) }
            return own
        }
        guard let root = g.painter.text, let style = leafStyle(root, nil), style.decoration?.contains(.underline) == true else { return }
        let before = _map(i).painter(closing - 1)
        guard let box = g.painter.getBoxesForSelection(TextSelection(baseOffset: before, extentOffset: before + 1), boxHeightStyle: .max).last else { return }
        let one = TextPainter(text: TextSpan(text: " ", style: style), textDirection: .ltr)
        one.layout(minWidth: 0, maxWidth: 10_000)
        let spaceWidth = one.width
        one.dispose()
        guard spaceWidth > 0.1 else { return }
        let n = min(units.count - closing, Int(((g.textWidth - box.right) / spaceWidth).rounded(.down)))
        guard n > 0 else { return }
        let rule = TextPainter(text: TextSpan(text: String(repeating: " ", count: n) + "\u{2060}", style: style),
                               textDirection: .ltr, strutStyle: g.painter.strutStyle)
        rule.layout(minWidth: 0, maxWidth: 10_000_000)
        rule.paint(canvas, Offset(textAt.dx + box.right, textAt.dy + box.top))
        rule.dispose()
    }

    /// A Symbol-font bullet drawn as "•" by a stand-in: the glyph itself, scaled and moved at paint time (nothing of the
    /// advance or the line changes) so its dot is Symbol's. Word's prints (dx2, 600 bullets at 9 to 14 pt): a round dot
    /// 0.355 em across, its foot 0.099 em above the baseline, its left edge 0.052 em in. The stand-ins': Liberation Sans
    /// 0.271 across, foot 0.188, left 0.042; Liberation Serif 0.240, 0.204, 0.062; Carlito's (Calibri's) is already Word's.
    @inline(never)
    func _paintMarker(_ marker: TextPainter, _ at: Offset, _ p: RichParagraph, _ document: RichDocument, label: String, _ canvas: any Canvas) {
        guard theme.wordRules, label == "\u{2022}" || label == "\u{F0B7}", _levelNumberFonts(p, document).latin?.lowercased() == "symbol",
              let top = marker.text as? TextSpan, let style = top.style ?? (top.children?.first as? TextSpan)?.style, let fs = style.fontSize, fs > 0, let family = style.fontFamily?.lowercased() else {
            marker.paint(canvas, at); return
        }
        guard family.containsSubstring("liberation") else { marker.paint(canvas, at); return }
        RuleTrace.hit("word-symbol-bullet-dot-drawn-in-calibri-shape")
        let dot = TextPainter(text: TextSpan(text: top.text ?? label, style: style.copyWith(fontFamily: "Carlito")), textAlign: .left, textDirection: .ltr, strutStyle: marker.strutStyle)
        dot.layout()
        let down = marker.computeDistanceToActualBaseline(.alphabetic) - dot.computeDistanceToActualBaseline(.alphabetic)
        dot.paint(canvas, Offset(at.dx, at.dy + down))
    }

    func _paintParagraph(_ i: Int, _ canvas: any Canvas, _ document: RichDocument, part: PagePiece.Part = .all,
                                 lines: (painter: TextPainter, top: Double, first: Bool, paragraph: RichParagraph)? = nil) {
        let g = geometry(i)
        if _behindPass {
            // (The pass before the text: only the objects behind it, kept by `_recordFloat`.)
            guard lines?.first ?? true, part != .rules else { return }
            if let image = document.paragraphs[i].image, imageRect(i) != nil { _ = _recordFloat(i, -1, image) }
            if i < _inline.count, !_inline[i].isEmpty, let all = g.painter.inlinePlaceholderBoxes {
                for k in _inline[i].indices { _paintInlineItem(i, k, g, all, canvas, document) }
            }
            return
        }
        if let lines, !lines.first {
            // Lines from inside the paragraph: no marker, no rules — the text alone.
            let at = Offset(g.textLeft, g.textTop + lines.top + _baselineShift(i, document))
            _paintScripts(lines.paragraph, lines.painter, at: at, canvas, document, leading: true)
            _paintShadowPaths(lines.paragraph, lines.painter, at: at, canvas)
            lines.painter.paint(canvas, at)
            _paintScripts(lines.paragraph, lines.painter, at: at, canvas, document, leading: false)
            _paintRuby(lines.paragraph, lines.painter, at: at, canvas, document, index: i)
            _paintOutlineStrokes(lines.paragraph, lines.painter, at: at, canvas)
            _paintOverlay(lines.paragraph, lines.painter, at: at, canvas, document)
            _paintEmphasis(lines.paragraph, lines.painter, at: at, canvas, document, index: i)
            _paintRules(lines.paragraph, lines.painter, at: at, canvas, document)
            return
        }
        if part != .text, let c = _cells[i], c.firstInRow {
            // The table's switch, refined by its own sides and by each
            // cell's: a side a cell states wins, then the table's side
            // for that position (outer or inside), then the switch.
            let ts = document.tableStyles[c.table]
            let tableOn = (ts?.borders ?? true) && !(theme.wordRules && ts?.bordersFromCells == true)
            let te = ts?.edges
            func on(_ cell: Bool?, _ table: Bool?) -> Bool { cell ?? table ?? tableOn }
            let stroke = Paint()
            stroke.style = .stroke
            stroke.strokeWidth = max(1, _px(ts?.borderWidth ?? 0.5).rounded())
            // (Outset rules with the colour left "auto" are grey in Word's print — 9F9F9F, one
            // 0.75pt line between rows — bib-chernigovka's tables; black here was most of its diff.)
            let outsetGrey = theme.wordRules && RichTextTheme.wordWindowsPages && ts?.borderColor == nil && ts?.borderStyle == "outset"
            stroke.color = ts?.borderColor ?? (outsetGrey ? Color(0xFF9F9F9F) : theme.wordRules && RichTextTheme.wordWindowsPages ? Color(0xFF000000) : theme.textColor.withOpacity(0.6))
            // Every line lies inside the row (the paint is clipped to the
            // row's page piece, so a stroke centred on the row's bottom
            // edge lost its outer half and the table's last row had no
            // bottom border). Rows share edges: a row draws its bottom and
            // only the first row its top; columns draw their left and only
            // the last its right. A cell's own edge lines (the file's
            // lnL…lnB) replace the style's rule on that edge: drawn at
            // their width and colour, or not at all.
            let widths = _columnWidths[c.table] ?? []
            let rowTop = c.rowTop.rounded()
            let rowBottom = (c.rowTop + c.ownRowHeight).rounded()
            let tableLeft = (c.colLeft - widths.prefix(c.column).reduce(0, +)).rounded()
            let right = (tableLeft + widths.reduce(0, +)).rounded()
            // Is this the table's last row? (Its bottom is then the outer
            // bottom side, not an inside one.)
            var probe = i
            while probe < _cells.count, let d = _cells[probe], d.table == c.table, d.row == c.row { probe += 1 }
            let lastRow = !(probe < _cells.count && _cells[probe]?.table == c.table)
            // A cell's own line on an edge (the file's lnL…lnB, with its
            // own width and colour) replaces the rule there: drawn centred
            // on the edge, or not at all for a hidden one.
            // (The table's line on that side at its own width: lab `ef2b`
            // (Word 16 Mac), a 2.25pt bottom under 0.5pt sides and inside
            // lines, drawn 0.5 where Word's print has the heavy line.)
            func line(_ own: CellRef.CellLine?, _ ruled: Bool, _ from: Offset, _ to: Offset, inward: Offset, side: String, cell: CellRef? = nil, cellSide: String = "") {
                if let own {
                    guard let color = own.color, own.width > 0 else { return }
                    let p = Paint()
                    p.style = .stroke
                    p.strokeWidth = max(1, _px(own.width))
                    p.color = color
                    var from = from, to = to
                    var clipBottom = rowBottom
                    if theme.wordRules, RichTextTheme.wordWindowsPages, abs(from.dy - to.dy) < 0.01 {
                        // (A cell's own line is the same box as the table's: 0.96 of its width, a horizontal
                        // one hanging below the edge, a vertical one centred.)
                        RuleTrace.hit("word-table-rule-is-a-box-0.96-wide-hanging-below-a-horizontal-edge")
                        from = Offset(from.dx, from.dy + p.strokeWidth / 2)
                        to = Offset(to.dx, to.dy + p.strokeWidth / 2)
                        clipBottom += p.strokeWidth
                    }
                    if theme.wordRules, RichTextTheme.wordWindowsPages { p.strokeWidth *= 0.96 }
                    canvas.save()
                    canvas.clipRect(Rect.fromLTRB(-1e6, rowTop, 1e6, clipBottom))
                    if theme.cellLinesPastCorners, (to - from).distance > 0 {
                        let along = (to - from) * (p.strokeWidth / 2 / (to - from).distance)
                        from = from - along
                        to = to + along
                    }
                    if let dash = own.dash, dash.count >= 2 {
                        // Dashed along the edge, from its start.
                        let length = (to - from).distance
                        let pieces = dash.map { max(0.5, $0 * p.strokeWidth) }
                        var at = 0.0, k = 0
                        while at < length {
                            let end = min(length, at + pieces[k % pieces.count])
                            if k % 2 == 0 { canvas.drawLine(from + (to - from) * (at / length), from + (to - from) * (end / length), p) }
                            at = end
                            k += 1
                        }
                    } else {
                        canvas.drawLine(from, to, p)
                    }
                    canvas.restore()
                } else if ruled {
                    // (A double, or thin-and-thick, rule — the cell's own side over the table's — as its lines:
                    // zh-e51c31a7's 1.5pt double cell sides are two 1.5pt lines in Word's print, one 0.5pt here.)
                    var cellWidth: Double? = nil
                    if theme.wordRules, RichTextTheme.wordWindowsPages, !cellSide.isEmpty {
                        let said = cell.flatMap { Self._cellSide($0.bordersXML, cellSide) ?? Self._cellSide($0.rowBordersXML, cellSide) }
                        let style = said?.style ?? ts?.edgeStyles[side] ?? ts?.borderStyle
                        let width = said?.width ?? ts?.edgeWidths[side] ?? ts?.borderWidth ?? 0.5
                        let parts = Self._ruleLines(style, width)
                        if parts.count > 1, said != nil || ts?.edgeStyles[side] != nil || ts?.borderStyle != nil, side != "insideH", side != "insideV" {
                            RuleTrace.hit("word-table-compound-rule-is-drawn-as-its-lines")
                            let room = _px(Self._ruleRoom(style, width))
                            let centred = side == "insideH" || side == "insideV"
                            let cp = Paint()
                            cp.style = .stroke
                            cp.color = stroke.color
                            canvas.save()
                            canvas.clipRect(Rect.fromLTRB(-1e6, rowTop - (centred ? room : 0), 1e6, rowBottom + (centred ? room : 0)))
                            // (A rule between two cells is one band both cells draw alike: the first part
                            // above or left, the next below or right — zh-8f70b676's thick-and-thin
                            // separators, the thick line over the thin one in Word's print.)
                            let sign: Double = inward.dx + inward.dy > 0 ? 1 : -1
                            // (Each line a box 0.96 of its width, the gaps 0.96 too, from the same outer edge:
                            // zh-e2dc9dce p25's 1.5pt double is 1.44 + 1.44 gap + 1.44 in Word's print.)
                            for part in parts {
                                cp.strokeWidth = _px(part.width) * 0.96
                                // (The lines run from the text outward, so from the table's outer edge inward the first is the farthest:
                                // zh-20c1d74a p28's thickThin bottom is the thin line over the thick one in Word's print.)
                                let dist = centred ? sign * (-room + _px(part.at) * 0.96 + cp.strokeWidth / 2) : room * 0.96 - _px(part.at) * 0.96 - cp.strokeWidth / 2
                                canvas.drawLine(from + inward * dist, to + inward * dist, cp)
                            }
                            canvas.restore()
                            return
                        }
                        // (A single rule the cell states thicker than the table's is that thick: zh-fec5fa30's calendar
                        // cells say 2.25pt, "auto", under a table of 0.5pt, and Word's print has the heavy line.)
                        if let said, said.style == "single", _px(said.width).rounded() > (ts?.edgeWidths[side].map { max(1, _px($0).rounded()) } ?? stroke.strokeWidth) {
                            RuleTrace.hit("word-table-cell-rule-states-its-own-width")
                            cellWidth = max(1, _px(said.width).rounded())
                        }
                    }
                    let p = Paint()
                    p.style = .stroke
                    p.strokeWidth = cellWidth ?? ts?.edgeWidths[side].map { max(1, _px($0).rounded()) } ?? stroke.strokeWidth
                    p.color = stroke.color
                    // (The table's top and bottom lines wholly inside the room
                    // its first and last rows keep for them, as Word draws
                    // them: `ef2b`'s 2.25pt bottom at 782.40-784.56 in Word's
                    // print, under a row ending at 784.55 — centred on the
                    // edge, its lower half was cut off with the row; and
                    // zh-77bd4900's p3 tables open under a 2.16pt line at
                    // 68.64, ours at 67.6.)
                    var into = theme.wordRules && (side == "bottom" || side == "top") ? max(0.5, p.strokeWidth / 2) : 0.5
                    // (As a box: a heavy top line's top on the edge, a heavy bottom line's bottom on it, and one
                    // between rows with its top on the edge. zh-77bd4900 p3's 2.25pt lines: boxes' tops at 68.64,
                    // 104.78, 124.94, 161.06 under edges 68.7, 104.8, 125.0, 161.1.)
                    let heavyBox = theme.wordRules && RichTextTheme.wordWindowsPages && p.strokeWidth >= _px(2) && p.strokeWidth < _px(5)
                    if heavyBox, side == "top" { into = 0 }
                    if heavyBox, side == "bottom" { into = p.strokeWidth * 0.96 }
                    if heavyBox, side == "insideH", inward.dy < 0 {
                        RuleTrace.hit("word-heavy-inside-rule-is-a-box-hanging-below-the-row-edge")
                        canvas.save()
                        canvas.clipRect(Rect.fromLTRB(-1e6, rowTop, 1e6, rowBottom + p.strokeWidth))
                        let q = Offset(0, p.strokeWidth / 2)
                        p.strokeWidth *= 0.96
                        canvas.drawLine(from + q, to + q, p)
                        canvas.restore()
                        return
                    }
                    if theme.wordRules, RichTextTheme.wordWindowsPages, side == "insideH", inward.dy < 0, p.strokeWidth >= _px(2) {
                        // (A heavy rule between two rows is one band centred on their edge, half in each:
                        // lo-5b86b731's 6pt inside rules, 3pt of each under the clip to the row above.)
                        RuleTrace.hit("word-heavy-inside-rule-is-centred-on-the-row-edge")
                        canvas.save()
                        canvas.clipRect(Rect.fromLTRB(-1e6, rowTop, 1e6, rowBottom + p.strokeWidth / 2))
                        canvas.drawLine(from, to, p)
                        canvas.restore()
                        return
                    }
                    var a = from + inward * into, b = to + inward * into
                    if theme.wordRules, RichTextTheme.wordWindowsPages {
                        // (Word's print draws a table rule as a filled box 0.96 of its width: a vertical one
                        // centred on the edge, a horizontal one hanging below it. Measured on zh-ab9cbe66,
                        // zh-5251dd23, zh-e2dc9dce, zh-37b6536f: width 0.48/0.72/0.96/1.44/2.16 for
                        // 0.5/0.75/1/1.5/2.25, a horizontal box's top on our centre line.)
                        RuleTrace.hit("word-table-rule-is-a-box-0.96-wide-hanging-below-a-horizontal-edge")
                        if abs(a.dy - b.dy) < 0.01 {
                            a = Offset(a.dx, a.dy + p.strokeWidth / 2)
                            b = Offset(b.dx, b.dy + p.strokeWidth / 2)
                        }
                        p.strokeWidth *= 0.96
                    }
                    canvas.drawLine(a, b, p)
                }
            }
            // Whether the cell of this row whose left side stands at `x`
            // draws it.
            func leftDrawn(at x: Double) -> Bool {
                var n = i
                while n < _cells.count, let e = _cells[n], e.table == c.table, e.row == c.row {
                    if abs(e.colLeft.rounded() - x) < 1 { return on(e.edges?.left, te?.insideV) }
                    n += 1
                }
                return false
            }
            // A double or thin-and-thick rule a cell states on its top (or
            // its row's does): between two rows it is one band, laid wholly
            // below the row's top — the heavy line first, the thin one under
            // it — as the table's own top edge is. zh-8f70b676's group
            // separators: 138.9-141.0 and 141.7-142.5 under a row ending at
            // 138.8, in Word's print; one 0.75pt line here.
            func bandTop(_ ref: CellRef?) -> (style: String, width: Double)? {
                guard theme.wordRules, RichTextTheme.wordWindowsPages, let ref,
                      let said = Self._cellSide(ref.bordersXML, "top") ?? Self._cellSide(ref.rowBordersXML, "top"),
                      Self._ruleLines(said.style, said.width).count > 1 else { return nil }
                return said
            }
            // (The same for the bottom the row above states: where both rows
            // state a compound rule, Word draws the upper row's, its lines
            // from the text outward — zh-20c1d74a p28's thickThin bottom over
            // a thinThick top is a thin line, then the thick one.)
            func bandBottom(_ ref: CellRef?) -> (style: String, width: Double)? {
                guard theme.wordRules, RichTextTheme.wordWindowsPages, let ref,
                      let said = Self._cellSide(ref.bordersXML, "bottom") ?? Self._cellSide(ref.rowBordersXML, "bottom"),
                      Self._ruleLines(said.style, said.width).count > 1 else { return nil }
                return said
            }
            func bandAbove(_ d: _CellGeo) -> (style: String, width: Double)? {
                var q = i - 1
                while q >= 0, let e = _cells[q], e.table == c.table, e.row >= c.row - 1 {
                    if e.row == c.row - 1, e.colLeft < d.colLeft + d.colWidth - 1, d.colLeft < e.colLeft + e.colWidth - 1,
                       let b = bandBottom(document.paragraphs[q].cell) { return b }
                    q -= 1
                }
                return nil
            }
            func paintEdges(_ d: _CellGeo, ref: CellRef?, bottomHere: Bool, ownTop: Bool) {
                let cellRight = (d.colLeft + d.colWidth).rounded()
                var bandBelow = false
                if bottomHere, !lastRow {
                    var q = probe
                    while q < _cells.count, let e = _cells[q], e.table == c.table, e.row == c.row + 1 {
                        if e.column == d.column, bandTop(document.paragraphs[q].cell) != nil || bandBottom(ref) != nil { bandBelow = true }
                        q += 1
                    }
                }
                if c.row > 0, d.row == c.row, let band = bandAbove(d) ?? bandTop(ref) {
                    RuleTrace.hit("word-table-compound-rule-between-rows-is-one-band-below-the-edge")
                    let cp = Paint()
                    cp.style = .stroke
                    cp.color = stroke.color
                    canvas.save()
                    canvas.clipRect(Rect.fromLTRB(-1e6, rowTop, 1e6, rowBottom))
                    for part in Self._ruleLines(band.style, band.width) {
                        cp.strokeWidth = _px(part.width) * 0.96
                        let y = rowTop + _px(part.at) * 0.96 + cp.strokeWidth / 2
                        canvas.drawLine(Offset(d.colLeft, y), Offset(cellRight, y), cp)
                    }
                    canvas.restore()
                }
                line(d.borders.left, on(d.edges?.left, d.column == 0 ? te?.left : te?.insideV),
                     Offset(d.colLeft, rowTop), Offset(d.colLeft, rowBottom), inward: Offset(1, 0), side: d.column == 0 ? "left" : "insideV", cell: ref, cellSide: "left")
                // The row above drew this cell's top, unless the cell has
                // its own line there (on the first row it covers).
                if (c.row == 0 && d.row == 0) || (ownTop && d.borders.top != nil) {
                    line(d.borders.top, c.row == 0 && d.row == 0 && on(d.edges?.top, te?.top),
                         Offset(d.colLeft, rowTop), Offset(cellRight, rowTop), inward: Offset(0, 1), side: c.row == 0 && d.row == 0 ? "top" : "insideH", cell: ref, cellSide: "top")
                }
                if bottomHere, !bandBelow {
                    // (A merged cell whose own sides state no bottom but whose
                    // last continuation cell does: Word draws that line.
                    // zh-31d580df p27's three merged groups had no rule between.)
                    var said = d.edges?.bottom
                    if said == nil, d.rowSpan > 1, theme.wordRules, let last = ref?.continuationEdges.last, last?.bottom == true {
                        said = true
                        RuleTrace.hit("zh-31d580df-merged-cell-bottom-from-last-continuation")
                    }
                    line(d.borders.bottom, on(said, lastRow ? te?.bottom : te?.insideH),
                         Offset(d.colLeft, rowBottom), Offset(cellRight, rowBottom), inward: Offset(0, -1), side: lastRow ? "bottom" : "insideH", cell: ref, cellSide: "bottom")
                }
                if cellRight >= right - 0.5 {
                    line(d.borders.right, on(d.edges?.right, te?.right),
                         Offset(right, rowTop), Offset(right, rowBottom), inward: Offset(-1, 0), side: "right", cell: ref, cellSide: "right")
                } else if d.borders.right != nil {
                    line(d.borders.right, false, Offset(cellRight, rowTop), Offset(cellRight, rowBottom), inward: Offset(-1, 0), side: "insideV")
                } else if theme.wordRules, d.edges?.right == true, !leftDrawn(at: cellRight) {
                    // (A cell's own right side where the cell beside it
                    // draws no left: Word draws the line either cell
                    // states. zh-91e44bcb's tables give each cell a right
                    // and a bottom and no left or top, and stood without
                    // a line between their columns.)
                    line(nil, true, Offset(cellRight, rowTop), Offset(cellRight, rowBottom), inward: Offset(-1, 0), side: "insideV")
                }
                // A cell's diagonal rules (`w:tl2br`, `w:tr2bl`), corner to
                // corner of the cell as the row stands.
                if theme.wordRules, d.rowSpan == 1 || bottomHere {
                    for (name, down) in [("tl2br", true), ("tr2bl", false)] {
                        guard let side = Self._cellSide(ref?.bordersXML, name) else { continue }
                        let dp = Paint()
                        dp.style = .stroke
                        dp.color = Self._cellSideColor(ref?.bordersXML, name) ?? Color(0xFF000000)
                        dp.strokeWidth = _px(side.width)
                        let top = d.rowSpan == 1 ? rowTop : rowTop - (rowBottom - rowTop) * Double(d.rowSpan - 1)
                        canvas.drawLine(Offset(down ? d.colLeft : cellRight, top), Offset(down ? cellRight : d.colLeft, rowBottom), dp)
                    }
                }
            }
            // Each cell of the row draws its edges; a cell from above that
            // spans into this row draws its left edge here too, and its
            // bottom on its last row.
            var j = i
            var lastColumn = -1
            while j < _cells.count, let d = _cells[j], d.table == c.table, d.row == c.row {
                if d.column != lastColumn {
                    paintEdges(d, ref: document.paragraphs[j].cell, bottomHere: d.rowSpan - 1 <= d.ghostRows, ownTop: true)
                    lastColumn = d.column
                }
                j += 1
            }
            var k = i - 1
            var seen: Set<Int> = []
            while k >= 0, let d = _cells[k], d.table == c.table {
                if d.rowSpan > 1, d.row < c.row, d.row + d.rowSpan > c.row, !seen.contains(d.column) {
                    seen.insert(d.column)
                    paintEdges(d, ref: document.paragraphs[k].cell, bottomHere: d.row + d.rowSpan - 1 <= c.row + c.ghostRows, ownTop: false)
                }
                k -= 1
            }
        }
        if part == .rules { return }
        if theme.wordRules, i < document.paragraphs.count, document.paragraphs[i].style.lineCollapsed, document.paragraphs[i].image == nil { return }
        if _markUnderNestedTable(i, document) { return }
        if let image = document.paragraphs[i].image, let box = imageRect(i) {
            if _recordFloat(i, -1, image) { return }
            if !_behindDrawn.contains("\(image.id)") { _paintOwnPicture(i, image, box, canvas, document) }
            // A list item that is a picture alone has its number too, on
            // the picture's line, at its foot: chartex's third bullet
            // stands beside its chart's lower edge in Word's print, where
            // ours drew none.
            var bare = document.paragraphs[i]
            bare.image = nil
            if theme.wordRules, image.float == nil, let label = listLabel(i, document), let wl = _wordList(bare, document) {
                let marker = _marker(i, bare, document, label: label, strut: nil)
                let at = g.textLeft + _px(wl.first)
                marker.paint(canvas, Offset(wl.format?.justification == "right" ? at - marker.width : at,
                                            box.bottom - marker.computeDistanceToActualBaseline(.alphabetic)))
                marker.dispose()
            }
            return
        }
        if let c = _cells[i], c.vertical, c.direction == .down, document.paragraphs[i].cell?.stackedUpright == true,
           _paintStacked(i, g.painter, c, document, canvas) {
            return
        }
        if let c = _cells[i], c.vertical {
            // The block painted in its own horizontal space, turned a
            // quarter about the cell's corner it reads from: text reading
            // up starts at the bottom-left corner with its lines stacking
            // rightwards, text reading down at the top-right corner with
            // its lines stacking leftwards.
            let height = c.rowSpan > 1 ? c.turnedPart ?? c.rowHeight : c.ownRowHeight
            canvas.save()
            if c.direction == .up {
                canvas.translate(c.colLeft, c.rowTop + height)
                canvas.rotate(-Double.pi / 2)
            } else {
                canvas.translate(c.colLeft + c.colWidth, c.rowTop)
                canvas.rotate(Double.pi / 2)
            }
            // (Laid out along the whole merge, set in its part on the
            // page: what the merge loses past the page's foot comes off
            // as its alignment shares it out.)
            let short = c.rowSpan > 1 && !c.wrapsPart ? c.rowHeight - height : 0
            let aligned = document.paragraphs[i].style.alignment
            // (Its line starts 2.25pt short of its indent in Word's print —
            // lab `tr`: 3.4 under the row's top at ind 113, 17.7 at 400.)
            // (A line set from its start only: not one distributed down
            // the cell — zh-701eda18's "個人申請" stands where it did.)
            // (Nor one with space before it: zh-8f9b19f4's "性别" (ind 154, 208 twips before) and
            // zh-264d7516's "被征地农户人员" (ind 1013, 207 before) start the whole 2.25 down in
            // Word's print, where ours stood 2.1 and 2.4 above it.)
            let indent = _px(document.paragraphs[i].style.indentLeft)
            let fromStart = document.paragraphs[i].style.eastAsian["w:jc"] == nil && (aligned == .left || aligned == .justify)
            // (Not in a Japanese face: dx2 1e0c044f's Yu Mincho "評価規準" and 3ebc3ec5's "保護者の状況…" (ind 113,
            // left) start at the full indent in Word's print, 2.4 and 2.5pt below where this put them; the
            // Chinese labs it was measured on set theirs short.)
            var japaneseFace = false
            func faces(_ span: InlineSpan?, _ inherited: TextStyle?) {
                guard let t = span as? TextSpan, !japaneseFace else { return }
                let own = inherited.map { $0.merge(t.style) } ?? t.style
                if let x = t.text, !x.isEmpty {
                    if Self.isJapaneseFaceName(own?.debugLabel ?? own?.fontFamily ?? "") { japaneseFace = true }
                }
                for child in t.children ?? [] { faces(child, own) }
            }
            faces(g.painter.text, nil)
            let along = c.alongStart + indent
                - short * (aligned == .center ? 0.5 : aligned == .right ? 1 : 0)
                - (theme.wordRules && fromStart && c.direction == .down && indent > 0.01 && !c.wrapsPart && !japaneseFace && !(_spaceBefore[i] > 0.01) ? min(indent, _px(2.25)) : 0)
            let origin = Offset(along, c.across + _spaceBefore[i] + _turnedInkShift(i, document))
            // (Upright ideograph lines run on past the cell's far edge and are cut there, not dropped whole: lab textpitch5, Word's print
            // of 6 East Asian faces at 9 to 16 pt in Rotate Down cells 70 pt tall; Meiryo 16 pt keeps a character of a third line standing 12 pt
            // past the left border, and the text layer holds only what shows.)
            if c.direction == .down, document.paragraphs[i].cell?.uprightIdeographs == true, theme.wordRules, RichTextTheme.wordWindowsPages, c.rowSpan == 1,
               !document.paragraphs[i].text.unicodeScalars.contains(where: { $0.value >= 0x0590 && $0.value < 0x2000 }) {   // measured on ideographs, kana, Hangul and Latin; dx2 79ea8977's Mongolian cells keep their lines
                RuleTrace.hit("upright-cell-lines-are-cut-at-the-cells-far-edge")
                canvas.clipRect(Rect.fromLTRB(-1e5, -1e5, 1e5, c.colWidth))
            }
            if c.direction == .down, document.paragraphs[i].cell?.uprightIdeographs == true,
               _paintUpright(g.painter, at: origin, canvas, distribute: document.paragraphs[i].style.eastAsian["w:jc"] == "distribute", justify: theme.wordRules && aligned == .justify && document.paragraphs[i].style.eastAsian["w:jc"] == nil, mixed: true, centred: aligned == .center, rubyShifts: _rubyColumnShifts(i, document)) {
                canvas.restore()
                _paintVerticalCellPictures(i, g, canvas, c, origin, document)
                _paintVerticalCellFloats(i, g, canvas)
                return
            }
            // (A line whose top (baseline less ascent) falls past the cell's far edge is not drawn: Word's print of a 78pt cell of Calibri 20
            // turned down has three lines, baselines 24.8, 49.8 and 74.8 from the near edge, and not the fourth at 99.8; the
            // padding does not count. Lab textpitch. A line is kept whole or not drawn, never cut through.)
            if theme.wordRules, RichTextTheme.wordWindowsPages, c.rowSpan == 1,
               !document.paragraphs[i].text.unicodeScalars.contains(where: { $0.value >= 0x0590 }) {   // measured on Latin only
                let lines = g.painter.computeLineMetrics()
                let kept = RichLayout.turnedLinesKept(tops: lines.map { origin.dy + $0.baseline - $0.unscaledAscent }, room: c.colWidth)
                if kept < lines.count, kept > 0 {
                    let last = lines[kept - 1]
                    RuleTrace.hit("turned-line-past-the-cell-is-not-drawn")
                    canvas.clipRect(Rect.fromLTRB(-1e5, -1e5, 1e5, origin.dy + last.baseline + last.descent + 0.5))
                }
            }
            if _paintMode != 2 { g.painter.paint(canvas, origin) }
            canvas.restore()
            _paintVerticalCellPictures(i, g, canvas, c, origin, document)
            _paintVerticalCellFloats(i, g, canvas)
            return
        }
        if let b = document.paragraphs[i].style.borders, !_vanishes(document.paragraphs[i], document), !_emptyBreakFragment(i, document) {
            // Word's paragraph borders: each edge a line its `space` away
            // from the text, the horizontal ones spanning the text width
            // (plus the side edges' own gaps).
            let textBottom = g.textTop + g.painter.height
            let leftExt = b.left.map { _px($0.space + $0.width) } ?? 0
            let rightExt = b.right.map { _px($0.space + $0.width) } ?? 0
            let box = _boxSpan(i, g, document)
            let out = box?.extra ?? 0
            let x0 = (g.textLeft - leftExt - out).rounded(), x1 = (g.textLeft + g.textWidth + rightExt + out).rounded()
            func stroke(_ l: BorderLine) -> Paint {
                let p = Paint()
                p.style = .stroke
                p.strokeWidth = max(1, _px(l.width).rounded())
                p.color = l.color ?? (theme.wordRules && RichTextTheme.wordWindowsPages ? Color(0xFF000000) : theme.textColor)
                return p
            }
            // (A compound line's lines from the text outward.)
            func compound(_ l: BorderLine, from inner: Double, outward: Double) {
                for part in Self._ruleLines(l.style, l.width) {
                    let p = stroke(l)
                    p.strokeWidth = _px(part.width)
                    let y = inner + outward * _px(part.at + part.width / 2)
                    canvas.drawLine(Offset(x0, y), Offset(x1, y), p)
                }
            }
            // (Joined to the paragraph above: the box's Inside line stands where a top line would.)
            let joinedAbove = theme.wordRules && _bordersJoin(i - 1, i, document)
            if let l = joinedAbove ? b.between : b.top, l.style != "none" {
                if Self._ruleLines(l.style, l.width).count > 1 {
                    compound(l, from: g.textTop - _px(l.space), outward: -1)
                } else {
                    let y = (g.textTop - _px(l.space) - _px(l.width) / 2).rounded() + 0.5
                    canvas.drawLine(Offset(x0, y), Offset(x1, y), stroke(l))
                }
            }
            if let l = b.bottom, l.style != "none", !(theme.wordRules && _bordersJoin(i, i + 1, document)) {
                if Self._ruleLines(l.style, l.width).count > 1 {
                    compound(l, from: textBottom + _px(l.space), outward: 1)
                } else {
                    let y = (textBottom + _px(l.space) + _px(l.width) / 2).rounded() - 0.5
                    canvas.drawLine(Offset(x0, y), Offset(x1, y), stroke(l))
                }
            }
            var y0 = b.top.map { g.textTop - _px($0.space + Self._ruleRoom($0.style, $0.width)) } ?? g.textTop
            var y1 = b.bottom.map { textBottom + _px($0.space + Self._ruleRoom($0.style, $0.width)) } ?? textBottom
            if let box {
                // (One box: no top line or room under a joined edge, the sides on to the next
                // paragraph's text where it follows on the page.)
                if _bordersJoin(i - 1, i, document) { y0 = b.between.map { g.textTop - _px(2 * $0.space + Self._ruleRoom($0.style, $0.width)) } ?? g.textTop }
                if _bordersJoin(i, i + 1, document) { y1 = box.bottom }
                y0 -= _droppedBefore(i, document)
            }
            if let l = b.left, l.style != "none" {
                let x = (g.textLeft - _px(l.space) - _px(l.width) / 2 - out).rounded() + 0.5
                canvas.drawLine(Offset(x, y0), Offset(x, y1), stroke(l))
            }
            if let l = b.right, l.style != "none" {
                let x = (g.textLeft + g.textWidth + _px(l.space) + _px(l.width) / 2 + out).rounded() - 0.5
                canvas.drawLine(Offset(x, y0), Offset(x, y1), stroke(l))
            }
        }
        // (A cell's line moved, its marker with it.)
        var shifts = lines == nil ? _cellLineShifts(i, g, document) : []
        if shifts.isEmpty, lines == nil, i < _lineLift.count, !_lineLift[i].isEmpty { shifts = _lineLift[i] }
        if shifts.isEmpty, lines == nil, let pair = Self._paired(g.painter) { shifts = pair.shifts }
        if let first = shifts.first { canvas.save(); canvas.translate(0, first) }
        if let label = listLabel(i, document), theme.marksEmptyListItems || !document.paragraphs[i].text.isEmpty {
            let p = document.paragraphs[i]
            if let wl = _wordList(p, document) {
                // As Word sets it: from the first line's offset, or up to
                // it where the level's numbers are set to the right.
                let marker = _marker(i, p, document, label: label, strut: g.painter.strutStyle)
                var at = g.textLeft + _px(wl.first) + (_besideLabelShift[i] ?? 0)
                // (Centred or set right, the number goes with its line:
                // "第一章 总则" is centred whole. The box it stands in
                // is the first thing on that line.)
                if p.style.alignment == .center || p.style.alignment == .right, _lead(i) > 0,
                   let first = g.painter.computeLineMetrics().first {
                    at = g.textLeft + first.left
                }
                // (A right-to-left paragraph's number stands at its right: its right edge
                // is the first line's start, the text's right edge and the hang.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, p.style.rightToLeft, !_mirrored.contains(i) {
                    at = g.textLeft + g.textWidth - _px(wl.first) - marker.width
                    marker.paint(canvas, Offset(at, g.inkTop))
                    marker.dispose()
                } else {
                // (A bullet that would hang wholly left of its table cell is not drawn by Word (a part outside is cut off by the cell): lab bulind, left=0 with the level's hanging in a cell, no bullet in the print; 28c56054.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, p.cell != nil, label == "\u{2022}" || label == "\u{F0B7}", at + marker.width <= g.textLeft - _px(wl.left) + _px(0.01) {
                    RuleTrace.hit("word-cell-bullet-hanging-out-of-the-cell-is-not-drawn")
                } else {
                // (A number stands on its line's baseline, as the text does: hin-z18479909's "1." in Kokila's
                // tall line (Latin digits, no Indic letter) stood 7.8pt below its text, whose line is the
                // Indic face's; the marker's own line has no such depth.)
                var markerDown = 0.0
                // (A Wingdings 2 bullet lowered by its numbering run's `w:position` stands on the text's baseline in a cell too, then lowered:
                // dx2 bea98273's table rows, Word's box 3.0pt under the text, ours 9.1 from its own ascent.)
                let w2LoweredBullet: Bool = p.cell != nil && theme.wordRules && RichTextTheme.wordWindowsPages && document.readFromFile
                    && p.style.lineHeightPoints == nil && p.style.list != nil && _levelNumberFonts(p, document).latin?.lowercased() == "wingdings 2"
                    && (p.style.listId.flatMap({ document.listFormats[$0]?[min(max(0, p.style.listLevel), 8)]?.numberRPrXML })?.rangeOfSubstring("<w:position w:val=\"-") != nil)
                // (A Wingdings bullet whose line is stood on its own ascent over Korean text goes to the text's baseline in a cell too:
                // xd b88f2314 p2 cell paragraphs, Word's box and text on one baseline, ours 1.95pt apart.)
                let wingdingsMalgun: Bool = p.cell != nil && p.style.list != nil && _levelNumberFonts(p, document).latin?.lowercased() == "wingdings" && _wingdingsOverMalgunText(p, document)
                if theme.wordRules, RichTextTheme.wordWindowsPages, p.cell == nil || w2LoweredBullet || wingdingsMalgun {
                    let d = g.painter.computeDistanceToActualBaseline(.alphabetic) - marker.computeDistanceToActualBaseline(.alphabetic)
                    if d < -_px(0.5) { markerDown = d; RuleTrace.hit("word-list-number-on-its-lines-baseline") }
                    // (And down to it when the text's line is the deeper one: xd 55850db1's "क)" over Courier New / Mangal text
                    // stood 3.2pt above its line's baseline; Word's print has label and text on one baseline.)
                    else if d > _px(0.5) { markerDown = d; RuleTrace.hit("word-list-number-down-to-its-lines-baseline") }
                }
                // (A Wingdings 2 bullet's box stands as far under its text's baseline as its numbering run's `w:position` lowers it:
                // lab bea-lab, Word's box 3.0pt under the text at -6 half-points.)
                if theme.wordRules, RichTextTheme.wordWindowsPages, document.readFromFile, p.style.lineHeightPoints == nil, p.style.list != nil,
                   _levelNumberFonts(p, document).latin?.lowercased() == "wingdings 2",
                   let xml = p.style.listId.flatMap({ document.listFormats[$0]?[min(max(0, p.style.listLevel), 8)]?.numberRPrXML }),
                   let pr = xml.rangeOfSubstring("<w:position w:val=\""),
                   let half = Double(xml[pr.upperBound...].prefix { $0 != "\"" }), half < 0 {
                    markerDown += -half / 2 * theme.pixelsPerPoint * scale
                }
                _paintMarker(marker, Offset(wl.format?.justification == "right" ? at - marker.width : at, g.inkTop + markerDown), p, document, label: label, canvas)
                }
                marker.dispose()
                }
            } else {
            var markerChar = theme.markersAtHang ? Self._slidesMarkerChar(p.runs[0].style) : p.runs[0].style
            if let c = p.style.bulletColor { markerChar.color = c }
            if let f = p.style.bulletStandInFamily ?? p.style.bulletFontFamily { markerChar.fontFamily = f }
            let k = (p.style.bulletScale ?? 1) * (p.style.bulletStandInScale ?? 1)
            if k != 1 {
                markerChar.fontSize = (markerChar.fontSize ?? _named(p, document)?.char.fontSize ?? theme.fontSize) * k
            }
            let markerStyle = theme.textStyle(for: markerChar, in: p.style, named: _named(p, document), normal: _normalChar(document), scale: scale, fontScale: fontScale)
            // (On the paragraph's strut, so that the marker's baseline
            // is the text's.)
            let marker = TextPainter(text: TextSpan(text: label, style: markerStyle),
                                     textAlign: .right, textDirection: .ltr, strutStyle: g.painter.strutStyle)
            // (A symbol-face bullet as our own shape, from the face's measured ink box in ems: its left
            // at the advance box's, its baseline the marker's.)
            func paintBullet(_ at: Offset) {
                guard let ink = p.style.bulletInk, ink.count >= 5, !label.isEmpty else { marker.paint(canvas, at); return }
                let size = _px(markerChar.fontSize ?? _named(p, document)?.char.fontSize ?? theme.fontSize) / (p.style.bulletStandInScale ?? 1) * fontScale
                let base = at.dy + marker.computeDistanceToActualBaseline(.alphabetic)
                let r = Rect.fromLTRB(at.dx + ink[1] * size, base - ink[4] * size, at.dx + ink[3] * size, base - ink[2] * size)
                // (The glyph stays in the page's text, unseen, as in PowerPoint's print, where the bullet is a letter of the line.)
                // (The character PowerPoint writes there, so copied text matches its print.)
                let written = ink.count > 5 ? Unicode.Scalar(UInt32(ink[5])).map { String(Character($0)) } ?? label : label
                let unseen = TextPainter(text: TextSpan(text: written, style: markerStyle.copyWith(color: Color(0x01000000), fontSize: size / fontScale, fontWeight: .w400)),
                                         textAlign: .right, textDirection: .ltr, strutStyle: g.painter.strutStyle)
                unseen.textAlign = marker.textAlign
                unseen.layout(minWidth: 0, maxWidth: max(1, marker.width))
                // (Its baseline on the marker's, so the line reads as one line, as in PowerPoint's print.)
                unseen.paint(canvas, Offset(at.dx, at.dy + base - at.dy - unseen.computeDistanceToActualBaseline(.alphabetic)))
                let paint = Paint()
                paint.color = markerStyle.color ?? Color(0xFF000000)
                switch Int(ink[0]) {
                case 0: canvas.drawOval(r, paint)
                case 2:
                    let d = Path()
                    let cx = (r.left + r.right) / 2, cy = (r.top + r.bottom) / 2
                    d.moveTo(cx, r.top); d.lineTo(r.right, cy); d.lineTo(cx, r.bottom); d.lineTo(r.left, cy); d.close()
                    canvas.drawPath(d, paint)
                case 6:
                    // The right-pointing triangle (Wingdings 3 75, 84).
                    let d = Path(), cy = (r.top + r.bottom) / 2
                    d.moveTo(r.left, r.top); d.lineTo(r.right, cy); d.lineTo(r.left, r.bottom); d.close()
                    canvas.drawPath(d, paint)
                case 3:
                    // The arrowhead (Wingdings D8, ➢; PowerPoint's print): the lower half solid, the upper half an outline of the same dart,
                    // its tip at the right middle and its notch 0.35 of the way in.
                    let w = r.right - r.left, cy = (r.top + r.bottom) / 2
                    let notch = r.left + w * 0.351
                    let lower = Path()
                    lower.moveTo(notch, cy); lower.lineTo(r.right, cy); lower.lineTo(r.left, r.bottom); lower.close()
                    canvas.drawPath(lower, paint)
                    let sw = w * 0.065
                    let upper = Path()
                    upper.moveTo(r.left + sw * 0.5, r.top + sw * 0.5); upper.lineTo(r.right - sw * 0.6, cy); upper.lineTo(notch + sw * 0.2, cy); upper.close()
                    paint.style = .stroke
                    paint.strokeWidth = sw
                    paint.strokeJoin = .miter
                    canvas.drawPath(upper, paint)
                case 7:
                    // Four diamonds (Wingdings 76, ❖; PowerPoint's print): each a fifth of the box across, at the four compass points.
                    let w = r.right - r.left, h = r.bottom - r.top
                    for (fx, fy) in [(0.5, 0.204), (0.204, 0.5), (0.796, 0.5), (0.5, 0.796)] {
                        let cx = r.left + w * fx, cy = r.top + h * fy, hx = w * 0.204, hy = h * 0.204
                        let d = Path()
                        d.moveTo(cx, cy - hy); d.lineTo(cx + hx, cy); d.lineTo(cx, cy + hy); d.lineTo(cx - hx, cy); d.close()
                        canvas.drawPath(d, paint)
                    }
                case 5:
                    // The ring (Wingdings A2): a thick round outline, its hole about 0.55 of the ink box (measured on PowerPoint's print).
                    let dia = min(r.right - r.left, r.bottom - r.top), sw = dia * 0.21
                    let ring = Rect.fromLTRB((r.left + r.right) / 2 - dia / 2 + sw / 2, (r.top + r.bottom) / 2 - dia / 2 + sw / 2,
                                             (r.left + r.right) / 2 + dia / 2 - sw / 2, (r.top + r.bottom) / 2 + dia / 2 - sw / 2)
                    paint.style = .stroke
                    paint.strokeWidth = sw
                    canvas.drawOval(ring, paint)
                case 4:
                    // The check mark (Wingdings FC): a short stroke down, a long one up.
                    let d = Path(), w = r.right - r.left, h = r.bottom - r.top
                    d.moveTo(r.left + w * 0.04, r.top + h * 0.58); d.lineTo(r.left + w * 0.34, r.bottom - h * 0.04); d.lineTo(r.right - w * 0.02, r.top + h * 0.02)
                    paint.style = .stroke
                    paint.strokeWidth = max(1, h * 0.16)
                    canvas.drawPath(d, paint)
                case 8:
                    // The shadowed square (Wingdings 71): a square with its top-right and bottom-left corners cut, a window in it.
                    let d = Path(), w = r.right - r.left, h = r.bottom - r.top
                    func pt(_ x: Double, _ y: Double) -> (Double, Double) { (r.left + w * x, r.top + h * y) }
                    var q = pt(0, 0); d.moveTo(q.0, q.1)
                    q = pt(0.89, 0); d.lineTo(q.0, q.1)
                    q = pt(1, 0.11); d.lineTo(q.0, q.1)
                    q = pt(1, 1); d.lineTo(q.0, q.1)
                    q = pt(0.11, 1); d.lineTo(q.0, q.1)
                    q = pt(0, 0.89); d.lineTo(q.0, q.1)
                    d.close()
                    d.moveTo(pt(0.083, 0.073).0, pt(0.083, 0.073).1)
                    d.lineTo(pt(0.80, 0.073).0, pt(0.80, 0.073).1)
                    d.lineTo(pt(0.80, 0.82).0, pt(0.80, 0.82).1)
                    d.lineTo(pt(0.083, 0.82).0, pt(0.083, 0.82).1)
                    d.close()
                    d.fillType = .evenOdd
                    canvas.drawPath(d, paint)
                default: canvas.drawRect(r, paint)
                }
            }
            let slot = _px(theme.listIndent)
            // On the first line's baseline: a marker of another size (a
            // bullet at 80%) has its own, higher or lower than the text's.
            func top() -> Double {
                g.textTop + _baselineShift(i, document) + g.painter.computeDistanceToActualBaseline(.alphabetic)
                    - marker.computeDistanceToActualBaseline(.alphabetic)
                    - (p.style.bulletStandInRaise ?? 0) * (markerChar.fontSize ?? theme.fontSize) * theme.pixelsPerPoint * scale
            }
            if !theme.markersAtHang, let own = _listIndents(p, document), own.hanging > 0 {
                // Where the file hangs it: the number starts that far
                // back from the text, as Word sets it.
                marker.textAlign = .left
                marker.layout(minWidth: 0, maxWidth: max(1, slot * 8))
                let hang = g.textLeft - _px(own.hanging)
                paintBullet( Offset(min(hang, g.textLeft - marker.width), top()))
            } else if theme.markersAtHang {
                // At the hang, and never over the text — or, with no hang at
                // all, at the first line's start, the text after it (its
                // lead, above).
                marker.layout(minWidth: 0, maxWidth: max(1, slot * 4))
                let hang = g.textLeft - slot + _px(p.style.firstLineIndent)
                if p.style.bulletAtEnd {
                    // Mirrored: the text's right edge, the hang's distance out.
                    marker.textAlign = .left
                    marker.layout(minWidth: 0, maxWidth: max(1, slot * 4))
                    paintBullet( Offset(g.textLeft + g.textWidth + (g.textLeft - hang) - marker.width, top()))
                } else if hang >= g.textLeft - 0.01, !p.text.isEmpty {
                    marker.textAlign = .left
                    marker.layout(minWidth: 0, maxWidth: max(1, slot * 4))
                    paintBullet( Offset(hang, top()))
                } else {
                    // On the first line's baseline, as PowerPoint sets it: from
                    // the line's top, a bullet at 80% stood four points high
                    // (45541's), and a stand-in face's glyph more.
                    // (A hanging bullet of a centred or right paragraph goes with its line, the text's start less
                    // the hang: lo-tdf128550's four items, `marL` 40.5pt over `indent` -40.5pt, centred in a
                    // 824pt box, have PowerPoint's bullet at 440.4, 40.5 before the text at 480.9; ours stood
                    // at the box's edge, 104.)
                    var along = 0.0
                    if p.style.alignment == .center || p.style.alignment == .right, let first = g.painter.computeLineMetrics().first { along = first.left }
                    // (A justified paragraph whose first line holds nothing but a line break, or spaces then one, has that line, the
                    // bullet and nothing, centred as a whole in PowerPoint: espt ab07bcf5 slide 13's "\v" and " \v" first lines have
                    // the bullet at 448.1 in a 27.5 to 886.8 box: the 18pt hang-and-bullet slot, centred.)
                    else if p.style.alignment == .justify, let nl = p.text.firstIndex(of: "\n"), !p.text[..<nl].contains(where: { $0 != " " }),
                            hang < g.textLeft - 0.01 {
                        along = g.textWidth / 2
                        RuleTrace.hit("slide-justified-break-only-first-line-is-centred")
                    }
                    // (A bullet wider than its hang stays at the hang, the text pushed past it: `lead`.)
                    let wide = marker.width > g.textLeft - hang + 0.01
                    paintBullet( Offset((wide ? hang : min(hang, g.textLeft - marker.width - 4)) + along, top()))
                }
            } else if theme.wordRules, !document.readFromFile {
                // No level of its own yet: where the file it is saved to
                // will hang it, half the indent back from the text.
                marker.textAlign = .left
                marker.layout(minWidth: 0, maxWidth: max(1, slot * 8))
                paintBullet( Offset(min(g.textLeft - slot / 2, g.textLeft - marker.width), top()))
            } else {
                marker.layout(minWidth: slot - 8, maxWidth: slot - 8)
                paintBullet( Offset(g.textLeft - slot, g.inkTop))
            }
            marker.dispose()
            }
        }
        if !shifts.isEmpty { canvas.restore() }
        let textAt = Offset(g.textLeft, g.inkTop + _baselineShift(i, document))
        func drawLeader(_ leader: (offset: Int, fill: String)) {
            let p = document.paragraphs[i]
            let named = _named(p, document)
            let map = _map(i)
            do {
                                guard var box = g.painter.getBoxesForSelection(
                    TextSelection(baseOffset: map.painter(leader.offset), extentOffset: map.painter(leader.offset) + 1), boxHeightStyle: .max).first,
                      box.right - box.left > 1 else { return }
                // (A tab that opens its paragraph has the engine's box only on the last few points before its stop: the leader
                // fills the whole way from where the first line starts. dx2 23a514e6's tab-only paragraph with a dot leader
                // stop, a full row of dots in Word's print, ours one dot at the stop.)
                if theme.wordRules, leader.offset == 0, box.left > max(0, _px(p.style.firstLineIndent)) + 1 {
                    box = TextBox(fromLTRBD: max(0, _px(p.style.firstLineIndent)), box.top, box.right, box.bottom, box.direction)
                }
                var at = 0
                var run = p.runs[0].style
                for r in p.runs { if leader.offset < at + r.length { run = r.style; break }; at += r.length }
                let style = theme.textStyle(for: run, in: p.style, backdrop: p.cell?.fill, named: named, normal: _normalChar(document), scale: scale, fontScale: fontScale,
                                            gridPitch: _offGrid(i, document) ? nil : _grid(i, document).pitch)
                let one = TextPainter(text: TextSpan(text: leader.fill, style: style), textDirection: .ltr)
                one.layout(minWidth: 0, maxWidth: 10_000)
                var n = Int(((box.right - box.left) / max(0.5, one.width)).rounded(.down))
                // (Word's leader marks stand on a grid of whole 600 dpi pixels counted from the page's left edge, not packed
                // against the right tab: 99a68284 dots every 2.76 pt at 11 pt, 7de651e7 every 3.00 pt, both at multiples of the
                // pitch; the line keeps the dots between the text and the number that fit the grid.)
                if RichTextTheme.wordWindowsPages, leader.fill.count == 1, one.width > 0.5 {
                    let px = _px(72.0 / 600.0)
                    // (the advance is taken at a whole-pixel em: 14 pt is 117 px, not 116.67; zh-06c46ba9 Calibri 14 dots every 3.60 pt)
                    let emPx = max(1.0, ((style.fontSize ?? 0) / px).rounded())
                    let pitch = max(px, ((style.fontSize ?? 0) > 0 ? one.width / style.fontSize! * emPx : one.width / px).rounded() * px)
                    let origin = _px(_setup(ofParagraph: i).marginLeft)
                    let left = origin + g.textLeft + box.left, right = origin + g.textLeft + box.right
                    let first = (left / pitch - 1e-6).rounded(.up)
                    let count = Int(((right - first * pitch) / pitch + 1e-6).rounded(.down))
                    let oneWidth = one.width
                    one.dispose()
                    guard count > 0 else { return }
                    let spaced = style.copyWith(letterSpacing: pitch - oneWidth + (style.letterSpacing ?? 0))
                    let grid = TextPainter(text: TextSpan(text: String(repeating: leader.fill, count: count), style: spaced),
                                           textDirection: .ltr, strutStyle: g.painter.strutStyle)
                    grid.layout(minWidth: 0, maxWidth: 10_000_000)
                    grid.paint(canvas, Offset(first * pitch - origin, g.inkTop + box.top))
                    grid.dispose()
                    return
                }
                one.dispose()
                guard n > 0 else { return }
                let fill = TextPainter(text: TextSpan(text: String(repeating: leader.fill, count: n), style: style),
                                       textDirection: .ltr, strutStyle: g.painter.strutStyle)
                fill.layout(minWidth: 0, maxWidth: 10_000_000)
                fill.paint(canvas, Offset(g.textLeft + box.right - fill.width, g.inkTop + box.top))
                fill.dispose()
            }
        }
        var leadersPainted = false
        _paintScripts(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, document,
                      map: lines == nil ? _map(i) : nil, leading: true)
        // (A cell of an exact row too short to show any of its first line's capitals draws no text: Word leaves
        // the line out of its print, where the clip alone kept it in ours, unseen. dx4j-d5b6ee0cfa's 1-twip row;
        // lab row1, 20pt Calibri: rows of 0.05-5pt carry no line in Word's print, 7pt (0.5pt of capitals) its first.)
        let hiddenByExactRow: Bool = {
            guard theme.wordRules, lines == nil, let c = _cells[i], c.rowSpan == 1,
                  document.tableStyles[c.table]?.rowsExactHeight.contains(c.row) == true,
                  let first = g.painter.computeLineMetrics().first else { return false }
            let p = document.paragraphs[i]
            let family = p.runs.first(where: { $0.length > 0 })?.style.fontFamily ?? _named(p, document)?.char.fontFamily ?? theme.fontFamily
            guard let cap = theme.capOverWinAscent?(family) else { return false }
            return textAt.dy + first.baseline - first.ascent * cap >= c.rowTop + c.ownRowHeight
        }()
        if _paintMode == 2 {
            // (The pictures-only pass of a parted paragraph draws no text: its window is the pictures', and a vertical
            // column's lines under one were drawn a second time over the first — ja-b852b9029c page 1.)
        } else if hiddenByExactRow {
            RuleTrace.hit("word-exact-row-too-short-for-capitals-draws-no-text")
        } else if let lines {
            lines.painter.paint(canvas, textAt)
        } else if !_paintScaled(i, g, canvas, document) {
            if _paintFixedBoxFirstLine(i, g.painter, at: textAt, shifts, canvas) {
                // The first line and the remaining text were painted separately.
            } else if shifts.isEmpty, i < _leaders.count, _leaders[i].count == 1,
               let box = g.painter.getBoxesForSelection(
                    TextSelection(baseOffset: _map(i).painter(_leaders[i][0].offset), extentOffset: _map(i).painter(_leaders[i][0].offset) + 1),
                    boxHeightStyle: .max).first, box.right - box.left > 1 {
                // In reading order: what comes before the tab, its dots,
                // then the rest, so the text a reader takes from the page
                // runs as it reads rather than leaving the dots at the end.
                let far = 1e7, top = textAt.dy + box.top, bottom = textAt.dy + box.bottom
                for (k, clip) in [Rect.fromLTRB(-far, -far, far, top),
                                  Rect.fromLTRB(-far, top, textAt.dx + box.left, bottom)].enumerated() {
                    canvas.save(); canvas.clipRect(clip, clipOp: .intersect, doAntiAlias: false)
                    g.painter.paint(canvas, textAt); canvas.restore()
                    if k == 1 { drawLeader(_leaders[i][0]) }
                }
                for clip in [Rect.fromLTRB(textAt.dx + box.right, top, far, bottom), Rect.fromLTRB(-far, bottom, far, far)] {
                    canvas.save(); canvas.clipRect(clip, clipOp: .intersect, doAntiAlias: false)
                    g.painter.paint(canvas, textAt); canvas.restore()
                }
                leadersPainted = true
            } else if shifts.isEmpty, let shift = _unseenShift[i], case let length = g.painter.plainText.utf16.count,
                      case let end = g.painter.getLineBoundary(TextPosition(offset: 0)).end, end > 0, end < length,
                      let onlyFirst = _clearedPainter(g.painter, [end..<length], key: 4, clearBackgroundAndDecoration: true),
                      let onlyRest = _clearedPainter(g.painter, [0..<end], key: 5, clearBackgroundAndDecoration: true) {
                // (A first line held past the cell by its indent: only it stands where Word's does,
                // the lines after it at the paragraph's own place.)
                onlyFirst.paint(canvas, Offset(textAt.dx + shift, textAt.dy))
                onlyRest.paint(canvas, textAt)
            } else if shifts.isEmpty, _verticalBody(i) || uprightIdeographs, _paintUpright(g.painter, at: textAt, canvas, mixed: true, rubyShifts: _rubyColumnShifts(i, document), baselineShift: _baselineShift(i, document)) {
                // (A vertical section's lines: each ideograph upright down its column, as Word prints them.)
            } else if shifts.isEmpty, sidewaysDigits, !uprightIdeographs, _paintSidewaysDigits(g.painter, at: textAt, canvas) {
                // (A sideways eaVert column: its runs of digits upright, the rest turned with the column.)
            } else if shifts.isEmpty { if _paintMode != 2 { _paintShadowPaths(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, map: lines == nil ? _map(i) : nil); if !_paintPerRunBaselines(i, g.painter, at: textAt, canvas, document) { g.painter.paint(canvas, _unseenShift[i].map { Offset(textAt.dx + $0, textAt.dy) } ?? textAt) } } } else { _paintShiftedLines(g.painter, at: textAt, shifts, canvas) }
        }
        _paintScripts(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, document,
                      map: lines == nil ? _map(i) : nil, leading: false)
        _paintRuby(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, document,
                   map: lines == nil ? _map(i) : nil, index: i)
        _paintOutlineStrokes(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas,
                             map: lines == nil ? _map(i) : nil)
        _paintOverlay(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, document,
                      map: lines == nil ? _map(i) : nil)
        _paintEmphasis(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, document,
                       map: lines == nil ? _map(i) : nil, index: i)
        _paintRules(lines?.paragraph ?? document.paragraphs[i], lines?.painter ?? g.painter, at: textAt, canvas, document,
                    map: lines == nil ? _map(i) : nil)
        if lines == nil { _paintClosingUnderline(i, g, at: textAt, canvas, document) }
        if !leadersPainted, i < _leaders.count, !_leaders[i].isEmpty {
            // A leader fills its tab: the character over and over, up to
            // the text the tab leads to.
            for leader in _leaders[i] { drawLeader(leader) }
        }
        if i < _inline.count, !_inline[i].isEmpty, let all = g.painter.inlinePlaceholderBoxes {
            for k in _floatPaintOrder(i) {
                _paintInlineItem(i, k, g, all, canvas, document)
            }
        }
        _paintSpelling(i, g, canvas, document)
        if theme.showMarks, !document.paragraphs[i].isImage {
            let end = caretRect(RichPosition(paragraph: i, offset: document.paragraphs[i].length), document)
            let style = theme.textStyle(for: CharStyle(color: theme.textColor.withOpacity(0.45)),
                                        in: document.paragraphs[i].style, scale: scale)
            let mark = TextPainter(text: TextSpan(text: document.paragraphs[i].cell == nil ? "\u{00B6}" : "\u{00A4}", style: style),
                                   textAlign: .left, textDirection: .ltr)
            mark.layout(minWidth: 0, maxWidth: 40)
            mark.paint(canvas, Offset(end.left + 1, end.top + (end.height - mark.height) / 2))
            mark.dispose()
        }
    }
}

extension RichLayout {
    /// A picture set from the page or its margins, with offsets and no alignment, in a vertical section: Word reads the offsets on
    /// the paper (x across, y down) and keeps the picture upright, while the layout works on the page turned a quarter
    /// (ja-b852b9029c's 289 by 546pt picture, 4.5pt and 135.75pt in from the margins, stands upright at the page's left in Word's
    /// print; ours stood turned and in from the wrong edge).
    @inline(never)
    func _verticalPagePicture(_ i: Int, _ float: ImageFloat, _ image: ImageAttachment) -> Bool {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, !floatsFrames, _verticalBody(i),
              float.wraps, !float.takesRoom, !float.bandsPage, float.wrapSide == nil, image.width > 0, image.height > 0,
              image.textBox != nil || image.hasPicture || image.outline != nil, abs(image.rotation.truncatingRemainder(dividingBy: 180)) < 0.01,
              float.horizontalFrom == "margin" || float.horizontalFrom == "page",
              float.verticalFrom == "margin" || float.verticalFrom == "page",
              i >= _cells.count || _cells[i] == nil,
              i < _pieceStart.count, _pieceStart[i] < _allPieces.count else { return false }
        return true
    }

    /// The turned layout's box for such a picture (pixels, flow coordinates), its width the paper's height and its height the
    /// paper's width.
    @inline(never)
    func _verticalPagePictureRect(_ i: Int, _ float: ImageFloat, _ image: ImageAttachment) -> Rect {
        let setup = _setup(ofParagraph: i)
        // (The setup is the turned page: its height is the paper's width, its left margin the paper's top, its top margin the
        // paper's right, its bottom margin the paper's left.)
        let paperW = setup.height
        let paperLeft = setup.marginBottom, paperTop = setup.marginLeft
        let pw = image.width, ph = image.height
        let (x0, y0) = _verticalFloatPaperOrigin(float, image, setup)
        let pc = _allPieces[_pieceStart[i]]
        let layoutTop = paperW - (x0 + pw) - setup.marginTop
        return Rect.fromLTWH(_px(y0 - paperTop), pc.flowTop - pc.pageY + _px(layoutTop), _px(ph), _px(pw))
    }

    /// Draws, on every page, the pictures of `_verticalPagePicture` that stand on it, upright on the paper: the picture lies over
    /// columns other than the one its paragraph is set in, so it is not drawn with that paragraph (whose piece is clipped to its own
    /// column).
    @inline(never)
    func _paintVerticalPictures(_ p: Int, _ canvas: any Canvas, _ document: RichDocument) {
        guard theme.wordRules, RichTextTheme.wordWindowsPages, _columns >= 1, p * _columns < _pages.count else { return }
        var seen = Set<String>()
        var order: [Int] = []
        for c in 0 ..< _columns where p * _columns + c < _pages.count {
            for piece in _pages[p * _columns + c] where !order.contains(piece.paragraph) { order.append(piece.paragraph) }
        }
        // (A box seeded on this page stays on it even when its paragraph's lines all went to the next page: no gap beside the floats
        // took a whole line, so the paragraph began later, and the box did not vanish with it.)
        if let seeds = _verticalSeeds[p], !seeds.isEmpty {
            for k in 0 ..< min(count, document.paragraphs.count) where !order.contains(k) {
                let held = (k < _floatImages.count ? [_floatImages[k]].compactMap { $0 } : []) + (k < _inline.count ? _inline[k] : [])
                if held.contains(where: { image in seeds.contains { $0.id == image.id } }) { order.append(k) }
            }
        }
        do {
            for i in order {
                guard i >= 0, i < count, i < document.paragraphs.count else { continue }
                var own: [ImageAttachment] = []
                if i < _floatImages.count, let image = _floatImages[i] { own.append(image) }
                if i < _inline.count { own += _inline[i] }
                for image in own where !seen.contains(image.id) {
                    guard let float = image.float, _verticalPagePicture(i, float, image) else { continue }
                    let decoded = _decoded[image.id]
                    if decoded == nil, image.textBox == nil, image.outline == nil { continue }
                    // (Only on the page the layout seeded it on: the page its anchor falls on.)
                    if let seeds = _verticalSeeds[p], !seeds.contains(where: { $0.id == image.id }) { continue }
                    seen.insert(image.id)
                    let setup = pageSetup(forPage: p)
                    let paperW = setup.height
                    let (x0, y0) = _verticalFloatPaperOrigin(float, image, setup)
                    let page = pageRect(p)
                    let top = page.top + (p < _pageInsetTop.count ? _pageInsetTop[p] : _px(setup.marginTop)) + _px(paperW - (x0 + image.width) - setup.marginTop)
                    let left = _px(y0)
                    let box = Rect.fromLTWH(left, top, _px(image.height), _px(image.width))
                    canvas.save()
                    canvas.translate(box.left, box.bottom)
                    canvas.rotate(-Double.pi / 2)
                    let local = Rect.fromLTWH(0, 0, box.height, box.width)
                    if let decoded {
                        _drawPicture(decoded, image, local, canvas)
                    } else {
                        _paintOutline(image, local, canvas)
                        if let inside = _textBox(image, document), let text = image.textBox { _paintTurnedTextBox(inside, text, image, local, canvas, clips: true) }
                    }
                    canvas.restore()
                }
            }
        }
    }

    /// (The pictures `_paintVerticalPictures` draws are skipped where their paragraph is painted.)
    func _drawPictureOnVerticalPage(_ decoded: Image, _ image: ImageAttachment, _ box: Rect, _ canvas: any Canvas) {}
}

extension RichLayout {
    /// A horizontal text box anchored in a vertical section: the page is laid out turned a quarter, so the box is
    /// stood back up on the paper (`_verticalBody`).
    @inline(never)
    func _horizontalBoxOnVerticalPage(_ i: Int, _ image: ImageAttachment) -> Bool {
        guard theme.wordRules, _verticalBody(i) else { return false }
        guard let f = image.float, !f.takesRoom, f.horizontalFrom == "column", f.horizontalAlign == nil,
              f.verticalFrom == "margin" || f.verticalFrom == "paragraph",
              i < _pieceStart.count, _pieceStart[i] < _allPieces.count else { return false }
        return true
    }

    func _paintHorizontalBoxOnVerticalPage(_ i: Int, _ inside: _HeaderFooter, _ text: RichTextBox, _ image: ImageAttachment, _ box: Rect, _ canvas: any Canvas) -> Bool {
        guard _horizontalBoxOnVerticalPage(i, image), text.textDirection == .horizontal, let f = image.float else { return false }
        let pc = _allPieces[_pieceStart[i]]
        let setup = _setup(ofParagraph: i)
        let page = pageRect(pc.page)
        let ppx = theme.pixelsPerPoint * scale
        // (Paper points: x runs from the left edge, y from the top; the layout's y is the paper's x turned.)
        let w = box.width / ppx, h = box.height / ppx
        let lineRight = setup.height - (setup.marginTop + pc.pageY / ppx)
        let px0 = lineRight + f.x
        let top = setup.marginLeft
        var py0 = top + f.y
        if f.verticalFrom == "margin" {
            switch f.verticalAlign {
            case "center": py0 = top + (setup.contentWidth - h) / 2 + f.y
            case "bottom": py0 = top + setup.contentWidth - h + f.y
            default: break
            }
        }
        // (The canvas here is cut to the page, in layout orientation: its clip's corner is the page's origin.)
        let base = canvas.getLocalClipBounds()
        guard abs(base.width - setup.width * ppx) < 2, abs(base.height - setup.height * ppx) < 2 else { return false }
        canvas.save()
        canvas.translate(py0 * ppx + base.left, (setup.height - px0) * ppx + base.top)
        canvas.rotate(-Double.pi / 2)
        _ = _paintOutline(image, Rect.fromLTWH(0, 0, w * ppx, h * ppx), canvas)
        _paintTurnedTextBox(inside, text, image, Rect.fromLTWH(0, 0, w * ppx, h * ppx), canvas, clips: false)
        canvas.restore()
        return true
    }
}


extension RichLayout {
    /// A Windows Japanese face, by name: the MS, Yu, Meiryo and HG families, in Latin or Japanese spelling. The name is folded
    /// first (full-width Latin to ASCII, lower case), so "ＭＳ 明朝" and "MS Mincho" are one face.
    static func isJapaneseFaceName(_ name: String) -> Bool {
        var f = ""
        for u in name.unicodeScalars {
            if u.value >= 0xFF01 && u.value <= 0xFF5E, let h = Unicode.Scalar(u.value - 0xFEE0) { f.unicodeScalars.append(h) }
            else if u.value == 0x3000 { f += " " }
            else { f.unicodeScalars.append(u) }
        }
        f = f.lowercased()
        if f.hasPrefix("hg") { return true }
        if f.hasPrefix("ms ") { return ["mincho", "gothic", "明朝", "ゴシック", "ui"].contains { f.containsSubstring($0) } }
        return ["meiryo", "メイリオ", "yu mincho", "yu gothic", "游"].contains { f.containsSubstring($0) }
    }
}

extension RichLayout {
    /// How many of a turned cell's lines are drawn: a line is dropped when its TOP (baseline minus ascent, measured from
    /// the near edge) falls past the cell's far edge. Word's prints: Calibri 20 in a 78 pt cell keeps baselines 24.8, 49.8,
    /// 74.8 and drops 99.8 (top 84.8); Calibri 13 at double spacing keeps a third baseline 4.9 pt past the edge (top 70.9);
    /// labs textpitch and textpitch4 (6 faces: baselines up to 5.9 past the edge were all drawn).
    static func turnedLinesKept(tops: [Double], room: Double) -> Int {
        tops.prefix { $0 <= room + 0.01 }.count
    }
}
