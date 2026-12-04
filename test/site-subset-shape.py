#!/usr/bin/env python3
"""A cut face must shape as the whole one does (R-WEB-9).

usage: site-subset-shape.py FULL CUT SOURCE...   (SOURCE: .docx, or HTML / text)

Compares the line metrics, then shapes every paragraph of every source with both
faces and compares each glyph's outline, cluster, advance and offset. Characters
the whole face has and the cut one left out go to the whole face at run time, so
they are split out of the run. Exits 1 on any difference or if nothing was shaped.
Needs fontTools and uharfbuzz. Run with python3 -I.
"""
import html
import io
import re
import sys
import zipfile

import uharfbuzz as hb
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.ttLib import TTFont


class Face:
    def __init__(self, path):
        with open(path, "rb") as file:
            data = file.read()
        self.tt = TTFont(io.BytesIO(data))
        self.font = hb.Font(hb.Face(data))
        self.cmap = set(self.tt.getBestCmap())
        self.glyphs = self.tt.getGlyphSet()
        self.outlines = {}

    def metrics(self):
        head, hhea, os2 = self.tt["head"], self.tt["hhea"], self.tt["OS/2"]
        return (head.unitsPerEm, hhea.ascent, hhea.descent, hhea.lineGap, os2.sTypoAscender,
                os2.sTypoDescender, os2.sTypoLineGap, os2.usWinAscent, os2.usWinDescent)

    def outline(self, glyph):
        # By glyph number, not name: a subset renumbers, so only the drawing can be compared.
        if glyph not in self.outlines:
            pen = DecomposingRecordingPen(self.glyphs)
            self.glyphs[self.tt.getGlyphName(glyph)].draw(pen)
            self.outlines[glyph] = repr(pen.value)
        return self.outlines[glyph]

    def shape(self, text):
        buffer = hb.Buffer()
        buffer.add_str(text)
        buffer.guess_segment_properties()
        hb.shape(self.font, buffer)
        return [(self.outline(i.codepoint), i.cluster, p.x_advance, p.y_advance, p.x_offset, p.y_offset)
                for i, p in zip(buffer.glyph_infos, buffer.glyph_positions)]


def paragraphs(path):
    if path.endswith(".docx"):
        with zipfile.ZipFile(path) as package:
            xml = package.read("word/document.xml").decode("utf-8", "replace")
        texts = ("".join(html.unescape(t) for t in re.findall(r"<w:t(?: [^>]*)?>([^<]*)</w:t>", p))
                 for p in xml.split("</w:p>"))
    else:
        with open(path, encoding="utf-8") as file:
            texts = html.unescape(re.sub(r"<[^>]+>", "\n", file.read())).split("\n")
    return [t for t in texts if t.strip()]


def main(arguments):
    if len(arguments) < 3:
        sys.exit(__doc__)
    full, cut = Face(arguments[0]), Face(arguments[1])
    metrics_same = full.metrics() == cut.metrics()
    left_out = full.cmap - cut.cmap
    runs = differ = split = 0
    for source in arguments[2:]:
        for text in paragraphs(source):
            parts = [text]
            missing = {c for c in text if ord(c) in left_out}
            if missing:
                split += 1
                parts = re.split("[%s]" % re.escape("".join(missing)), text)
            for part in filter(None, parts):
                runs += 1
                if full.shape(part) != cut.shape(part):
                    differ += 1
                    if differ <= 5:
                        print("differs:", ascii(part[:80]))
    print("metrics same", metrics_same, "runs", runs, "differ", differ,
          "paragraphs with a character left to the whole face", split)
    sys.exit(0 if metrics_same and runs and not differ else 1)


if __name__ == "__main__":
    main(sys.argv[1:])
