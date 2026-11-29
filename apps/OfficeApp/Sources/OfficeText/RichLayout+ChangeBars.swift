import Flutter
import FlutterSwiftBridge

extension RichLayout {
    /// The editor's change bars: a short upright line in the left margin beside every line that holds a tracked
    /// change (inserted or deleted text, a formatting change, an inserted paragraph mark or changed paragraph
    /// formatting), as Word shows them on screen. Screen only: the PDF's markup draws its own.
    public func canvasChangeBars(_ document: RichDocument, visible: Rect) -> [Rect] {
        var spans: [Rect] = []
        // (Word draws them in All and Simple Markup; No Markup and Original show the text alone.)
        guard theme.markup == .all || theme.markup == .simple else { return [] }
        let n = min(count, document.paragraphs.count)
        // (Only the paragraphs on the pages in view can put a bar in view: typing in a long document draws these
        // on every key, and walking every paragraph's selection rects cost more than the rest of the paint.)
        for i in _changeBarCandidates(n, visible: visible) {
            let p = document.paragraphs[i]
            var ranges: [Range<Int>] = []
            if p.style.markRevision != nil || p.style.propertyChange != nil {
                ranges.append(0 ..< p.text.utf16.count)
            }
            var at = 0
            for run in p.runs {
                if run.style.revision != nil || run.style.formatChange != nil {
                    if let last = ranges.last, last.upperBound >= at { ranges[ranges.count - 1] = last.lowerBound ..< max(last.upperBound, at + run.length) }
                    else { ranges.append(at ..< at + run.length) }
                }
                at += run.length
            }
            for r in ranges {
                let a = RichPosition(paragraph: i, offset: r.lowerBound), b = RichPosition(paragraph: i, offset: r.upperBound)
                var rects = r.isEmpty ? [] : canvasSelectionRects(RichSelection(anchor: a, focus: b), document)
                if rects.isEmpty { rects = [canvasCaretRect(a, document)] }
                for rect in rects where rect.bottom >= visible.top && rect.top <= visible.bottom {
                    spans.append(_changeBar(beside: rect))
                }
            }
        }
        return spans
    }

    /// The paragraphs with a piece on a page that meets `visible` (paged), or whose blocks meet it (one long sheet).
    func _changeBarCandidates(_ n: Int, visible: Rect) -> Range<Int> {
        guard n > 0 else { return 0 ..< 0 }
        if isPaged {
            guard !_pages.isEmpty else { return 0 ..< n }
            let first = page(atCanvasY: visible.top), last = page(atCanvasY: visible.bottom)
            var lo = Int.max, hi = Int.min
            if first <= last {
                for p in first ... last {
                    for column in 0 ..< _columns {
                        let slot = p * _columns + column
                        guard _pages.indices.contains(slot) else { continue }
                        for piece in _pages[slot] { lo = min(lo, piece.paragraph); hi = max(hi, piece.paragraph) }
                    }
                }
            }
            guard lo <= hi else { return 0 ..< 0 }
            return max(0, lo) ..< min(n, hi + 1)
        }
        let r = paragraphs(intersecting: visible.top, visible.bottom)
        return min(n, r.lowerBound) ..< min(n, r.upperBound)
    }

    private func _changeBar(beside line: Rect) -> Rect {
        let w = max(1, _px(0.75))
        var x = 2.0
        if isPaged {
            let pg = self.page(atCanvasY: line.center.dy)
            x = pageRect(pg).left + _pxMarginLeft(pg) - _px(9)
        }
        return Rect.fromLTWH(x, line.top, w, line.height)
    }
}
