// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

/// A deck to PDF: one page per slide (hidden ones left out, as a printed
/// show would), each drawn by SlidePainter into a recorded picture scaled so
/// the page is the slide's own size in PDF points.
enum SlidesPdf {
    /// What a print makes of the chosen slides, as PowerPoint's Print Layout lists them: the slides, a notes page
    /// for each, the outline (titles and body text), or handouts of 1, 2, 3, 4, 6 or 9 slides to a page, the
    /// 4, 6 and 9 in rows (horizontal) or in columns (vertical).
    enum Output: Equatable {
        case slides, notes, outline
        case handouts(Int, vertical: Bool)

        /// The Print dialog's list, in PowerPoint's order and words.
        static let choices: [(label: String, output: Output)] = [
            ("Full Page Slides", .slides), ("Notes Pages", .notes), ("Outline", .outline),
            ("Handouts: 1 Slide", .handouts(1, vertical: false)), ("Handouts: 2 Slides", .handouts(2, vertical: false)),
            ("Handouts: 3 Slides", .handouts(3, vertical: false)),
            ("Handouts: 4 Slides Horizontal", .handouts(4, vertical: false)), ("Handouts: 4 Slides Vertical", .handouts(4, vertical: true)),
            ("Handouts: 6 Slides Horizontal", .handouts(6, vertical: false)), ("Handouts: 6 Slides Vertical", .handouts(6, vertical: true)),
            ("Handouts: 9 Slides Horizontal", .handouts(9, vertical: false)), ("Handouts: 9 Slides Vertical", .handouts(9, vertical: true)),
        ]
    }

    /// The handout slots on a `page`, as PowerPoint prints them (test/lab/print1): the rows split the band
    /// from 46.875 to 673.125 pt evenly with each slide centred in its row; one column is 480 pt wide at
    /// 30 pt, two are 221.4 pt at 37.8 and 280.8, three 140.4 pt at 37.8, 199.8 and 361.8 (a 21.6 pt gap).
    /// Rows fill first, or with `vertical` columns; three to a page sit in the left column, the note lines
    /// in the right.
    static func handoutSlots(_ count: Int, vertical: Bool, page: Size, slide: Size) -> [Rect] {
        let (cols, rows): (Int, Int) = switch count {
        case 1: (1, 1)
        case 2: (1, 2)
        case 3: (2, 3)
        case 4: (2, 2)
        case 6: (2, 3)
        default: (3, 3)
        }
        let top = 46.875 * page.height / 720, band = page.height - 2 * top
        let margin = cols == 1 ? 30.0 : 37.8, gap = 21.6
        let cw = (page.width - 2 * margin - Double(cols - 1) * gap) / Double(cols)
        let ch = band / Double(rows)
        let k = min(cw / slide.width, ch / slide.height)
        let w = slide.width * k, h = slide.height * k
        var out: [Rect] = []
        for i in 0 ..< count {
            let (c, r) = count == 3 ? (0, i) : vertical ? (i / rows, i % rows) : (i % cols, i / cols)
            let x = margin + Double(c) * (cw + gap) + (cw - w) / 2, y = top + Double(r) * ch + (ch - h) / 2
            out.append(Rect.fromLTWH(x, y, w, h))
        }
        return out
    }

    /// The note lines beside a three-to-a-page slot: seven black 0.96 pt rules 17.76 pt apart from the slot's
    /// top, across the right column (PowerPoint's, test/lab/print1/word-win/h3.pdf).
    static func handoutLines(_ slot: Rect, page: Size) -> [(Offset, Offset)] {
        let x0 = page.width - 37.8 - 221.4, x1 = page.width - 37.8
        return (1 ... 7).map { k in
            let y = slot.top + 17.76 * Double(k)
            return (Offset(x0, y), Offset(x1, y))
        }
    }

    /// The notes on paper: the notes pane's face and size, in the document's text colour, never the UI's
    /// (a dark theme draws the pane's text near-white, which on paper vanishes).
    static func paperTheme(_ ui: RichTextTheme, _ theme: DeckTheme) -> RichTextTheme {
        let t = RichTextTheme(fontFamily: ui.fontFamily, fontSize: ui.fontSize, textColor: theme.text, caretColor: theme.text,
                              linkColor: theme.hlink, headingColor: nil)
        t.fontFamilyResolver = ui.fontFamilyResolver
        return t
    }

    /// The notes master's slide image and body frames, from the deck's notes master when it has them, or
    /// the 7.5 x 10 in page's defaults (the master this app writes).
    static func notesFrames(_ deck: DeckController) -> (image: Rect, body: Rect) {
        var image = Rect.fromLTWH(54, 90, 432, 243), body = Rect.fromLTWH(54, 346.5, 432, 283.5)
        guard let package = deck.package,
              let name = package.parts.keys.sorted().first(where: { $0.hasPrefix("ppt/notesMasters/") && $0.hasSuffix(".xml") }),
              let data = package.parts[name], let tree = MiniXML.parse(Array(data)) else { return (image, body) }
        for sp in tree.descendants("p:sp") {
            guard let type = sp.descendant("p:ph")?["type"], let xfrm = sp.first("p:spPr")?.first("a:xfrm"),
                  let off = xfrm.first("a:off"), let ext = xfrm.first("a:ext"),
                  let x = Double(off["x"] ?? ""), let y = Double(off["y"] ?? ""),
                  let cx = Double(ext["cx"] ?? ""), let cy = Double(ext["cy"] ?? "") else { continue }
            let r = Rect.fromLTWH(x / 12700, y / 12700, cx / 12700, cy / 12700)
            if type == "sldImg" { image = r } else if type == "body" { body = r }
        }
        return (image, body)
    }

    /// Today as the handout and outline pages' header shows it (11/28/2026).
    static func headerDate(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.month ?? 1)/\(c.day ?? 1)/\(c.year ?? 2000)"
    }

    /// One line of black text at `x` (or ending there, `right`) on `baseline`.
    static func text(_ canvas: NativeCanvas, _ s: String, family: String, size: Double, bold: Bool, x: Double, baseline: Double,
                     right: Bool = false) {
        guard !s.isEmpty else { return }
        let tp = TextPainter(text: TextSpan(text: s, style: Flutter.TextStyle(color: Color(0xFF00_0000), fontSize: size,
                                                                               fontWeight: bold ? .bold : .normal, fontFamily: family)),
                             textDirection: .ltr)
        tp.layout()
        tp.paint(canvas, Offset(right ? x - tp.width : x, baseline - tp.computeDistanceToActualBaseline(.alphabetic)))
        tp.dispose()
    }

    /// The handout and outline pages' header and footer: today's date at the top right and the page number at
    /// the bottom right, Aptos 12, both ending 7.3 pt in from the edge (baselines 14.6 and 713.2 on 720).
    static func headerFooter(_ canvas: NativeCanvas, page: Int, width: Double, height: Double) {
        let family = OfficeFonts.substitute("Aptos"), right = width - 7.3
        text(canvas, headerDate(), family: family, size: 12, bold: false, x: right, baseline: 14.6, right: true)
        text(canvas, "\(page)", family: family, size: 12, bold: false, x: right, baseline: height - 6.8, right: true)
    }

    /// Every picture the slides draw (backgrounds, shapes, the layout's and master's, picture fills and
    /// bullets), to be decoded before a page records them.
    static func pictures(of slides: [Slide]) -> [ImageAttachment] {
        var images: [ImageAttachment] = []
        for slide in slides {
            if let i = slide.background?.image { images.append(i) }
            if let i = slide.inheritedBackground?.image { images.append(i) }
            // (The layout's and master's shapes too, picture fills and all:
            // ArtisticEffectSample's layout logo is a box filled with one.)
            for s in slide.decorations + slide.shapes {
                if let i = s.picture { images.append(i) }
                if let i = s.fillStyle?.image { images.append(i) }
                for look in s.runLooks.joined() { if let i = look.fill?.image { images.append(i) } }
                // Picture bullets, drawn by the slide in their markers' place.
                for p in s.text?.document.paragraphs ?? [] { if let i = p.style.bulletPicture { images.append(i) } }
                for sub in s.rendered {
                    if let i = sub.picture { images.append(i) }
                    if let i = sub.fillStyle?.image { images.append(i) }
                }
            }
        }
        return images
    }

    /// File > Export as pictures: every slide (hidden ones too, as PowerPoint exports them) as SlideN.PNG or
    /// SlideN.JPG, each handed to `save` (name and bytes), at 220 pixels an inch (a 13.333 in slide is 2933 x 1650). Returns how many
    /// were written.
    ///
    /// Where the host has `rasterize`, each slide is drawn from its PDF page instead: under Impeller (iPadOS) a
    /// recorded picture's pixels cannot be read back, and the export wrote nothing.
    @MainActor
    static func writePictures(_ deck: DeckController, cache: SlideTextCache, jpeg: Bool,
                              rasterize: ((Data, Int, Int) -> [UInt8]?)? = hostRasterize,
                              save: (String, Data) -> Bool) async -> Int {
        await cache.preload(pictures(of: deck.slides))
        let size = deck.slideSize
        let (w, h) = pictureSize(size)
        var written = 0
        for (i, slide) in deck.slides.enumerated() {
            if let rasterize {
                guard let px = await pagePixels(deck, cache: cache, slide: i + 1, rasterize: rasterize, width: w, height: h),
                      px.count >= w * h * 4 else { continue }
                let data = jpeg ? JpegEncoder.encode(px, width: w, height: h, quality: 90) : MediaPoster.encode(px, width: w, height: h)
                if save("Slide\(i + 1)." + (jpeg ? "JPG" : "PNG"), data) { written += 1 }
                continue
            }
            let recorder = NativePictureRecorder()
            let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, Double(w), Double(h)))
            let painter = SlidePainter(slide: slide, theme: deck.theme, slideSize: size, revision: deck.revision, cache: cache,
                                       placeholders: false)
            painter.paint(canvas, Size(Double(w), Double(h)))
            guard let image = recorder.endRecording().toImageSync(width: w, height: h) else { continue }
            let raw = try? image.toByteData(format: .rawStraightRgba)
            image.dispose()
            guard let raw, raw.count >= w * h * 4 else { continue }
            let px = [UInt8](raw)
            let data = jpeg ? JpegEncoder.encode(px, width: w, height: h, quality: 90) : MediaPoster.encode(px, width: w, height: h)
            if save("Slide\(i + 1)." + (jpeg ? "JPG" : "PNG"), data) { written += 1 }
        }
        return written
    }

    /// The host's PDF rasteriser: a one-page PDF and a size in pixels, giving straight RGBA (iOS sets it).
    nonisolated(unsafe) static var hostRasterize: ((Data, Int, Int) -> [UInt8]?)? = nil

    /// Slide `n` (1-based) as a page of the printed slides, drawn by `rasterize`.
    @MainActor
    static func pagePixels(_ deck: DeckController, cache: SlideTextCache, slide n: Int,
                           rasterize: (Data, Int, Int) -> [UInt8]?, width: Int, height: Int) async -> [UInt8]? {
        #if os(WASI)
        let path = "/print/slide-picture.pdf"
        #else
        let path = NSTemporaryDirectory() + "slide-picture-\(ProcessInfo.processInfo.processIdentifier).pdf"
        #endif
        defer { try? FileManager.default.removeItem(atPath: path) }
        var pdf: Data? = nil
        guard await write(deck, cache: cache, to: path, title: "", slides: [n], hidden: true, deliver: { pdf = $0 }),
              let pdf else { return nil }
        return rasterize(pdf, width, height)
    }

    /// A slide's picture size in pixels: 220 an inch, rounded.
    static func pictureSize(_ slide: Size) -> (Int, Int) {
        (Int((slide.width * 220 / 72).rounded()), Int((slide.height * 220 / 72).rounded()))
    }

    // On the main actor: after its first await a nonisolated async function resumes on a worker thread with a
    // 512 KB stack, and laying a slide out at twenty pixels a point overflowed it (a SIGBUS in the print test).
    @MainActor
    static func write(_ deck: DeckController, cache: SlideTextCache, to path: String, title: String,
                      slides only: [Int]? = nil, output: Output = .slides, hidden: Bool = false, notesTheme: RichTextTheme? = nil,
                      deliver: ((Data) -> Void)? = nil) async -> Bool {
        // Pictures decode off the paint path; every one is waited for
        // first, or the page would record the grey placeholder.
        // Hidden slides print only when asked (PowerPoint's Print Hidden Slides), in every layout.
        let chosen: [Slide] = (only.map { $0.filter { deck.slides.indices.contains($0 - 1) }.map { deck.slides[$0 - 1] } } ?? deck.slides)
            .filter { hidden || !$0.hidden }
        await cache.preload(pictures(of: chosen))
        let size = deck.slideSize
        var pages: [PdfDocument.Page] = []
        // (A text shadow's blur is in the PDF's units, points; see below.)
        RichTextTheme.shadowBlurDeviceScale = 1 / 20.0
        defer { RichTextTheme.shadowBlurDeviceScale = nil }
        RichTextTheme.shadowsAsPaths = true
        defer { RichTextTheme.shadowsAsPaths = false }
        func draw(_ slide: Slide, _ canvas: NativeCanvas, scale: Double) {
            let painter = SlidePainter(slide: slide, theme: deck.theme, slideSize: size, revision: deck.revision, cache: cache,
                                       placeholders: false)
            // Laid out at twenty pixels a point and scaled back: the engine
            // sets a line on whole pixels, and at one a point a 12.8 pt
            // line is 13 — a third of a line astray by the foot of a body.
            // (At four, 12.6 was 12.5, and sixteen lines ended 1.6 pt high.)
            let k = 20.0
            canvas.scale(scale / k, scale / k)
            painter.paint(canvas, Size(size.width * k, size.height * k))
        }
        switch output {
        case .slides:
            for slide in chosen {
                let recorder = NativePictureRecorder()
                let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, size.width, size.height))
                draw(slide, canvas, scale: 1)
                pages.append(PdfDocument.Page(picture: recorder.endRecording(), width: size.width, height: size.height))
            }
        case .notes:
            // A notes page (7.5 x 10 in): the slide and its notes in the notes master's frames, no header.
            let pw = 540.0, ph = 720.0
            let frames = notesFrames(deck)
            for slide in chosen {
                let recorder = NativePictureRecorder()
                let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, pw, ph))
                let k = min(frames.image.width / size.width, frames.image.height / size.height)
                canvas.save()
                canvas.translate(frames.image.left + (frames.image.width - size.width * k) / 2,
                                 frames.image.top + (frames.image.height - size.height * k) / 2)
                draw(slide, canvas, scale: k)
                canvas.restore()
                if let ui = notesTheme, !slide.notes.document.paragraphs.allSatisfy({ $0.text.isEmpty }) {
                    let box = SlideShape(id: 1, name: "Notes", kind: .textBox, frame: frames.body, text: slide.notes,
                                         textTheme: paperTheme(ui, deck.theme))
                    SlidePainter.paintShape(box, canvas, pxPerPt: 1, cache: cache, theme: deck.theme, text: true, placeholders: false)
                }
                pages.append(PdfDocument.Page(picture: recorder.endRecording(), width: pw, height: ph))
            }
        case .outline:
            // The outline (PowerPoint's, test/lab/print1/word-win/outline.pdf): each slide's number in Segoe UI 9
            // at 69.3 pt and its title in Segoe UI 10 bold at 94.3 on one baseline, its body lines below, 16 pt
            // to the first and 14.6 between, 19.9 on to the next title; the first title's baseline at 77.4.
            let pw = 540.0, ph = 720.0
            let family = OfficeFonts.substitute("Segoe UI")
            let first = 77.4, bottom = ph - 46.875
            var recorder = NativePictureRecorder()
            var canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, pw, ph))
            var y = first
            var started = false
            func finish() {
                headerFooter(canvas, page: pages.count + 1, width: pw, height: ph)
                pages.append(PdfDocument.Page(picture: recorder.endRecording(), width: pw, height: ph))
                recorder = NativePictureRecorder()
                canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, pw, ph))
                y = first
                started = false
            }
            for slide in chosen {
                guard let n = deck.slides.firstIndex(where: { $0 === slide }) else { continue }
                let entry = DeckController.outlineEntry(slide)
                if started { y += 19.9 }
                if y > bottom { finish() }
                text(canvas, "\(n + 1)", family: family, size: 9, bold: false, x: 69.3, baseline: y)
                text(canvas, entry.title, family: family, size: 9.96, bold: true, x: 94.3, baseline: y)
                started = true
                for (i, line) in entry.body.enumerated() {
                    y += i == 0 ? 16 : 14.6
                    if y > bottom { finish(); started = true }
                    text(canvas, line.text, family: family, size: 9.96, bold: false, x: 94.3 + Double(max(0, line.level - 1)) * 18, baseline: y)
                }
            }
            headerFooter(canvas, page: pages.count + 1, width: pw, height: ph)
            pages.append(PdfDocument.Page(picture: recorder.endRecording(), width: pw, height: ph))
        case .handouts(let count, let vertical):
            // Handouts: `count` slides to a page in their slots, unframed (PowerPoint's Frame Slides is off),
            // three to a page with note lines beside them; the date at the top and the page number at the foot.
            let pw = 540.0, ph = 720.0
            let slots = handoutSlots(count, vertical: vertical, page: Size(pw, ph), slide: size)
            let rule = Paint()
            rule.style = .stroke
            rule.strokeWidth = 0.96
            rule.color = Color(0xFF00_0000)
            let white = Paint()
            white.color = Color(0xFFFF_FFFF)
            for start in stride(from: 0, to: chosen.count, by: count) {
                let recorder = NativePictureRecorder()
                let canvas = NativeCanvas(recorder: recorder, cullRect: Rect.fromLTWH(0, 0, pw, ph))
                for (n, slide) in chosen[start ..< min(start + count, chosen.count)].enumerated() {
                    let r = slots[n]
                    canvas.drawRect(r, white)
                    canvas.save()
                    canvas.translate(r.left, r.top)
                    draw(slide, canvas, scale: r.width / size.width)
                    canvas.restore()
                    if count == 3 {
                        for (a, b) in handoutLines(r, page: Size(pw, ph)) { canvas.drawLine(a, b, rule) }
                    }
                }
                headerFooter(canvas, page: pages.count + 1, width: pw, height: ph)
                pages.append(PdfDocument.Page(picture: recorder.endRecording(), width: pw, height: ph))
            }
        }
        return PdfDocument.write(to: path, pages: pages, title: title, author: PdfExport.authorName(), rewrite: { data in
            let smooth = smoothPictures(data)
            // (Only a page of the slide's own size: notes, outline and handout pages are the paper's.)
            let exact = output == .slides ? exactPageSize(smooth ?? data, width: size.width, height: size.height) : nil
            return exact ?? smooth
        }, deliver: deliver)
    }

    /// The PDF with every picture that came from a JPEG marked
    /// `/Interpolate true`, as PowerPoint for Windows marks them (a picture
    /// from a PNG it marks false: lo-tdf146223's 2-pixel background is four
    /// blocks there, tdf93830's 16-pixel icon too): a viewer then smooths it. Nil when the file
    /// is not laid out as the PDF backend writes it — one classic
    /// cross-reference table — and is left as it is.
    static func smoothPictures(_ data: Data, jpeg jpegSizes: Set<UInt64> = SlideTextCache.jpegSizes, otherSizes: Set<UInt64> = []) -> Data? {
        let bytes = [UInt8](data)
        let mark = Array("/Subtype /Image".utf8), add = Array("\n/Interpolate true".utf8)
        // (Not the soft mask of a grey picture: PowerPoint leaves such a
        // mask unmarked, so an enlarged grey icon's edge stays sharp
        // where its shades blend — lo-narration-non-media-shape's and
        // oox-graphic-stroke's 64-pixel grey-and-alpha logos — and marks
        // a colour picture's, tdf93830's 16-pixel icons.)
        var masks: Set<Int> = []
        let smask = Array("/SMask ".utf8)
        func number(after k0: Int) -> Int? {
            var k = k0, n = 0, digits = 0
            while k < bytes.count, (0x30 ... 0x39).contains(bytes[k]) { n = n * 10 + Int(bytes[k] - 0x30); k += 1; digits += 1 }
            return digits > 0 ? n : nil
        }
        func value(_ key: String, in dict: ArraySlice<UInt8>) -> Int? {
            let k = Array(key.utf8)
            guard let r = _find(k, in: Array(dict), from: 0) else { return nil }
            return number(after: dict.startIndex + r + k.count)
        }
        var j = 0
        while let r = _find(smask, in: bytes, from: j) {
            j = r + smask.count
            guard let mask = number(after: j) else { continue }
            // The picture's own dictionary and stream: grey when every
            // pixel's three values are one.
            guard let open = (0 ..< r).reversed().first(where: { bytes[$0] == 0x3C && bytes[$0 + 1] == 0x3C }),
                  let close = _find(Array(">>".utf8), in: bytes, from: r) else { continue }
            let dict = bytes[open ..< close]
            guard let w = value("/Width ", in: dict), let h = value("/Height ", in: dict),
                  let length = value("/Length ", in: dict),
                  let start = _find(Array("stream\n".utf8), in: bytes, from: close).map({ $0 + 7 }),
                  start + length <= bytes.count, length > 2, w > 0, h > 0, w * h <= 4_000_000 else { continue }
            guard let pixels = try? Zip.inflate(Data(bytes[(start + 2) ..< (start + length)]), expected: w * h * 3),
                  pixels.count >= w * h * 3 else { continue }
            let grey = pixels.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
                for i in 0 ..< w * h where b[i * 3] != b[i * 3 + 1] || b[i * 3] != b[i * 3 + 2] { return false }
                return true
            }
            if grey { masks.insert(mask) }
        }
        /// The number of the object a byte offset lies in ("N 0 obj" before it).
        func object(before offset: Int) -> Int? {
            let obj = Array(" 0 obj".utf8)
            var k = offset - obj.count
            while k > 0 {
                if bytes[k] == 0x20, Array(bytes[k ..< k + obj.count]) == obj {
                    var b = k - 1, n = 0, scale = 1
                    while b >= 0, (0x30 ... 0x39).contains(bytes[b]) { n += Int(bytes[b] - 0x30) * scale; scale *= 10; b -= 1 }
                    return scale > 1 ? n : nil
                }
                k -= 1
            }
            return nil
        }
        var at: [Int] = []  // where each mark ends
        var i = 0
        let jpeg = jpegSizes
        while let r = _find(mark, in: bytes, from: i) {
            // (A picture with an alpha channel is not the JPEG: PowerPoint
            // writes one made so as false.)
            if let open = (0 ..< r).reversed().first(where: { bytes[$0] == 0x3C && bytes[$0 + 1] == 0x3C }),
               let close = _find(Array(">>".utf8), in: bytes, from: r),
               let w = value("/Width ", in: bytes[open ..< close]), let h = value("/Height ", in: bytes[open ..< close]),
               !jpeg.contains(UInt64(w) << 32 | UInt64(h)) || (_find(smask, in: Array(bytes[open ..< close]), from: 0) != nil && !SlideTextCache.alphaSmooth.contains(UInt64(w) << 32 | UInt64(h)))
                || (otherSizes.contains(UInt64(w) << 32 | UInt64(h)) && !_isGrey(bytes, dict: bytes[open ..< close], close: close, value: { value($0, in: $1) })) {
                i = r + mark.count
                continue
            }
            if masks.isEmpty || object(before: r).map({ !masks.contains($0) }) ?? true { at.append(r + mark.count) }
            i = r + mark.count
        }
        guard !at.isEmpty, let sx = _find(Array("startxref\n".utf8), in: bytes, from: max(0, bytes.count - 64)),
              let end = bytes[(sx + 10)...].firstIndex(of: 0x0A), let table = Int(String(decoding: bytes[(sx + 10) ..< end], as: UTF8.self)),
              table > at.last!, table + 5 < bytes.count, Array(bytes[table ..< table + 5]) == Array("xref\n".utf8)
        else { return nil }
        func moved(_ offset: Int) -> Int { offset + add.count * at.filter { $0 <= offset }.count }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + add.count * at.count)
        var from = 0
        for a in at { out += bytes[from ..< a]; out += add; from = a }
        out += bytes[from ..< table]
        // The table: "0 N" then N twenty-byte entries, offsets moved.
        var lines = String(decoding: bytes[table ..< sx], as: UTF8.self).components(separatedBy: "\n")
        guard lines.count > 2, lines[0] == "xref" else { return nil }
        for k in 2 ..< lines.count {
            let f = lines[k].split(separator: " ")
            guard f.count == 3, f[2] == "n", let o = Int(f[0]) else { continue }
            let digits = String(moved(o))
            lines[k] = String(repeating: "0", count: max(0, 10 - digits.count)) + digits + " \(f[1]) n "
        }
        out += Array(lines.joined(separator: "\n").utf8)
        out += Array("startxref\n\(moved(table))\n%%EOF\n".utf8)
        return Data(out)
    }

    /// The PDF with every page's size as PowerPoint writes it: the slide's size
    /// in twelfths of a point of 1/600 inch (round(EMU / 1524) x 0.12 pt:
    /// 10077450 EMU is 793.56 pt, where Skia writes the whole point, 794).
    /// A page of another size is scored stretched against PowerPoint's, and a
    /// tiled background drifts across it. Nil when nothing changes or the file
    /// is not one classic cross-reference table.
    static func exactPageSize(_ data: Data, width: Double, height: Double) -> Data? {
        func units(_ pt: Double) -> Double { (pt * 12700 / 1524).rounded() * 0.12 }
        func text(_ v: Double) -> String {
            var t = String(Int((v * 100).rounded()))
            while t.count < 3 { t = "0" + t }
            let whole = String(t.dropLast(2)), frac = String(t.suffix(2))
            return frac == "00" ? whole : frac.hasSuffix("0") ? "\(whole).\(frac.prefix(1))" : "\(whole).\(frac)"
        }
        let bytes = [UInt8](data)
        let key = Array("/MediaBox [0 0 ".utf8)
        // (Skia lays a page's content from its foot, upward from the whole-point
        // height it wrote; the top edge stays there and the foot moves up.)
        var spans: [(Int, Int, [UInt8])] = []
        var i = 0
        while let r = _find(key, in: bytes, from: i) {
            guard let close = bytes[r...].firstIndex(of: 0x5D) else { return nil }
            let old = String(decoding: bytes[(r + key.count) ..< close], as: UTF8.self).split(separator: " ").compactMap { Double($0) }
            guard old.count == 2 else { return nil }
            let h = units(height)
            let new = Array("/MediaBox [0 \(text(old[1] - h)) \(text(units(width))) \(text(old[1]))]".utf8)
            if Array(bytes[r ... close]) != new { spans.append((r, close + 1, new)) }
            i = close + 1
        }
        guard !spans.isEmpty, let sx = _find(Array("startxref\n".utf8), in: bytes, from: max(0, bytes.count - 64)),
              let end = bytes[(sx + 10)...].firstIndex(of: 0x0A), let table = Int(String(decoding: bytes[(sx + 10) ..< end], as: UTF8.self)),
              table > spans.last!.1, table + 5 < bytes.count, Array(bytes[table ..< table + 5]) == Array("xref\n".utf8)
        else { return nil }
        func moved(_ offset: Int) -> Int {
            offset + spans.filter { $0.1 <= offset }.reduce(0) { $0 + $1.2.count - ($1.1 - $1.0) }
        }
        var out: [UInt8] = []
        var from = 0
        for (a, b, new) in spans { out += bytes[from ..< a]; out += new; from = b }
        out += bytes[from ..< table]
        var lines = String(decoding: bytes[table ..< sx], as: UTF8.self).components(separatedBy: "\n")
        guard lines.count > 2, lines[0] == "xref" else { return nil }
        for k in 2 ..< lines.count {
            let f = lines[k].split(separator: " ")
            guard f.count == 3, f[2] == "n", let o = Int(f[0]) else { continue }
            let digits = String(moved(o))
            lines[k] = String(repeating: "0", count: max(0, 10 - digits.count)) + digits + " \(f[1]) n "
        }
        out += Array(lines.joined(separator: "\n").utf8)
        out += Array("startxref\n\(moved(table))\n%%EOF\n".utf8)
        return Data(out)
    }

    /// Whether the picture whose dictionary is `dict` holds only grey pixels
    /// (a JPEG of one component, as Skia writes it: three equal channels).
    private static func _isGrey(_ bytes: [UInt8], dict: ArraySlice<UInt8>, close: Int, value: (String, ArraySlice<UInt8>) -> Int?) -> Bool {
        guard let w = value("/Width ", dict), let h = value("/Height ", dict), let length = value("/Length ", dict),
              let start = _find(Array("stream\n".utf8), in: bytes, from: close).map({ $0 + 7 }),
              start + length <= bytes.count, length > 2, w > 0, h > 0, w * h <= 4_000_000,
              let pixels = try? Zip.inflate(Data(bytes[(start + 2) ..< (start + length)]), expected: w * h * 3),
              pixels.count >= w * h * 3 else { return false }
        return pixels.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Bool in
            for i in 0 ..< w * h where b[i * 3] != b[i * 3 + 1] || b[i * 3] != b[i * 3 + 2] { return false }
            return true
        }
    }

    private static func _find(_ needle: [UInt8], in hay: [UInt8], from: Int) -> Int? {
        guard needle.count <= hay.count else { return nil }
        var i = from
        while i + needle.count <= hay.count {
            if hay[i] == needle[0], Array(hay[i ..< i + needle.count]) == needle { return i }
            i += 1
        }
        return nil
    }
}

extension SlideTextCache {
    /// Decode every picture now, so a synchronous paint finds them all.
    @MainActor
    func preload(_ images: [ImageAttachment]) async {
        // A metafile's own bitmaps are what there is to decode of it.
        let images = images.flatMap { metafile($0)?.bitmaps ?? [$0] }
        for image in images { await decodeNow(image) }
    }
}
