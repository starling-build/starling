import Foundation
import Flutter
import FlutterSwiftBridge
import OfficeText

/// Lays a Writer document out and paints its pages the way the window does
/// (`RichLayout.paint` with a white paper behind each page), headless. Used by
/// `--paint-pages` and by the agent session's `render`, which keep the
/// pictures as PNGs (`png(page:scale:)`).
///
/// One painter per state of the document: the layout is built once in `init`,
/// and every page is painted once there too, because a page's first paint asks
/// for what it shows on the second (headers, text boxes).
final class PagePainter {
    let document: RichDocument
    let layout: RichLayout

    init(document: RichDocument, setup: PageSetup, theme: RichTextTheme) {
        self.document = document
        layout = RichLayout(theme: theme, paragraphCount: document.paragraphs.count)
        layout.pageSetup = setup
        layout.width = setup.columnWidth * theme.pixelsPerPoint
        layout.ensureLaidOut(document)
        for p in 0 ..< layout.pageCount { picture(page: p).dispose() }
        // The pictures that paint asked for are decoded off to the side and painted as grey boxes until they arrive:
        // wait for them as a PDF export does (turning the main run loop, at most 8 s), so a page shows its pictures.
        #if !os(WASI)
        let deadline = Date().addingTimeInterval(8)
        while layout.hasPendingImages, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            layout.applyDecodedPictures()
        }
        #endif
    }

    var pageCount: Int { layout.pageCount }

    /// Page `page` (0-based) painted at 1 logical pixel per layout pixel, origin at the page's top left.
    func picture(page: Int) -> any Picture {
        let rect = layout.pageRect(page)
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, rect.width, rect.height))
        canvas.translate(0, -rect.top)
        layout.paint(canvas, visible: rect, document: document, selection: nil, caret: nil,
                     pageBackground: { _, r in
                         let paper = Paint()
                         paper.color = Color(0xFFFFFFFF)
                         paper.style = .fill
                         canvas.drawRect(r, paper)
                     })
        return recorder.endRecording()
    }

    /// The pixel size `png(page:scale:)` gives for `page`.
    func pixelSize(page: Int, scale: Double) -> (width: Int, height: Int) {
        let rect = layout.pageRect(page)
        return (Int((rect.width * scale).rounded()), Int((rect.height * scale).rounded()))
    }

    /// Page `page` (0-based) as an image, `scale` image pixels per layout pixel; nil when the page does not exist or
    /// the image cannot be made. The caller disposes it.
    func image(page: Int, scale: Double) -> FlutterSwiftBridge.Image? {
        guard page >= 0, page < pageCount, scale > 0 else { return nil }
        let (w, h) = pixelSize(page: page, scale: scale)
        guard w > 0, h > 0 else { return nil }
        let source = picture(page: page)
        defer { source.dispose() }
        let recorder = NativePictureRecorder()
        let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, Double(w), Double(h)))
        canvas.scale(scale, scale)
        canvas.drawPicture(source)
        let scaled = recorder.endRecording()
        defer { scaled.dispose() }
        return scaled.toImageSync(width: w, height: h)
    }

    /// Page `page` (0-based) as PNG bytes (see `image(page:scale:)`).
    func png(page: Int, scale: Double) -> Data? {
        guard let image = image(page: page, scale: scale) else { return nil }
        defer { image.dispose() }
        guard let bytes = try? image.toByteData(format: .png), bytes.count > 8 else { return nil }
        return bytes
    }
}
