#!/usr/bin/env python3
"""office-suite-docx.py — author docs/office-suite.docx from docs/office-suite.md through Writer's agent, over MCP.

Every edit goes through build/office-mcp.py (the MCP server around `OfficeApp --agent`), as an outside agent would
drive it: no XML is written here. The Markdown is read for its words only; the document's shape is Writer's own:
heading styles, a table of contents, real tables, native diagrams and charts, screenshots of the apps from the
agent's uishot op, captions, and page numbers in the footer.

    python3 build/office-suite-docx.py [--out docs/office-suite.docx] [--pdf out.pdf] [--render DIR] [--shots DIR]

Needs the pair env (source ~/bin/office-env.sh) so pages lay out with the right fonts and line breaks.
"""

import argparse
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from office_mcp_client import OfficeMCP  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXAMPLES = os.path.join(REPO, "web", "office", "examples")
TEXT_WIDTH = 468  # letter, 1 inch margins
CODE_FONT = "Consolas"

# ---------------------------------------------------------------- Markdown, read for its words


def parse_blocks(lines):
    """Blocks: (kind, payload). kinds: h (level, text), p (text), quote (text), ul ([items]), ol ([items]),
    table ([[cells]]), code (text), hr."""
    blocks, i, n = [], 0, len(lines)
    while i < n:
        line = lines[i]
        s = line.strip()
        if not s:
            i += 1
            continue
        if s.startswith("```"):
            j = i + 1
            while j < n and not lines[j].strip().startswith("```"):
                j += 1
            blocks.append(("code", "\n".join(lines[i + 1:j])))
            i = j + 1
            continue
        m = re.match(r"(#+)\s+(.*)", s)
        if m:
            blocks.append(("h", (len(m.group(1)), m.group(2))))
            i += 1
            continue
        if s == "---":
            blocks.append(("hr", None))
            i += 1
            continue
        if s.startswith("|"):
            rows = []
            while i < n and lines[i].strip().startswith("|"):
                row = lines[i].strip()
                if not re.fullmatch(r"\|[-:| ]+\|", row):
                    rows.append([c.strip() for c in split_row(row)])
                i += 1
            blocks.append(("table", rows))
            continue
        if s.startswith(">"):
            text = []
            while i < n and lines[i].strip().startswith(">"):
                text.append(lines[i].strip()[1:].strip())
                i += 1
            blocks.append(("quote", " ".join(text)))
            continue
        lm = re.match(r"(\s*)([-*]|\d+\.)\s+(.*)", line)
        if lm:
            kind = "ul" if lm.group(2) in "-*" else "ol"
            items = []
            while i < n:
                lm = re.match(r"(\s*)([-*]|\d+\.)\s+(.*)", lines[i])
                if not lm or ("ul" if lm.group(2) in "-*" else "ol") != kind:
                    break
                item = [lm.group(3).strip()]
                i += 1
                while i < n and lines[i].strip() and lines[i].startswith(" ") and not re.match(r"\s*([-*]|\d+\.)\s", lines[i]):
                    item.append(lines[i].strip())
                    i += 1
                items.append(" ".join(item))
                if i < n and not lines[i].strip() and i + 1 < n and re.match(r"(\s*)([-*]|\d+\.)\s+", lines[i + 1]):
                    i += 1  # a blank line between items of one list
            blocks.append((kind, items))
            continue
        text = [s]
        i += 1
        while i < n and lines[i].strip() and not re.match(r"\s*(#|```|\||>|[-*]\s|\d+\.\s)", lines[i]) and lines[i].strip() != "---":
            text.append(lines[i].strip())
            i += 1
        blocks.append(("p", " ".join(text)))
    return blocks


def split_row(row):
    """Cells of a table row; a | inside `code` stays in its cell."""
    cells, cur, code = [], "", False
    for ch in row.strip()[1:-1]:
        if ch == "`":
            code = not code
        if ch == "|" and not code:
            cells.append(cur)
            cur = ""
        else:
            cur += ch
    cells.append(cur)
    return cells


INLINE = re.compile(r"(\*\*(?P<b>.+?)\*\*)|(`(?P<c>[^`]+)`)|(\[(?P<lt>[^\]]+)\]\((?P<lu>[^)]+)\))|((?<![\w*])\*(?P<i>[^*\s][^*]*?)\*(?![\w*]))")


def inline(text):
    """Plain text and its spans [(start, end, kind, url)] in UTF-16 units; kinds bold, code, italic, link.
    Bold may hold code and links ("**`OfficeText`**"), so its inside is parsed again."""
    out, spans, pos = "", [], 0
    for m in INLINE.finditer(text):
        out += text[pos:m.start()]
        start = u16(out)
        if m.group("b") is not None:
            inner, inner_spans = inline(m.group("b"))
            spans += [(start + a, start + b, k, u) for a, b, k, u in inner_spans]
            out += inner
            spans.append((start, u16(out), "bold", None))
        elif m.group("c") is not None:
            out += m.group("c")
            spans.append((start, u16(out), "code", None))
        elif m.group("lt") is not None:
            out += m.group("lt")
            spans.append((start, u16(out), "link", m.group("lu")))
        else:
            out += m.group("i")
            spans.append((start, u16(out), "italic", None))
        pos = m.end()
    out += text[pos:]
    return out, spans


def column_widths(rows, spans_of):
    """Column widths for a table, as AutoFit to contents would choose them: each column wants its longest cell on one
    line and needs its longest word; the text width is shared out by want once every column has its need.
    Widths are estimates (Calibri 11 pt at about 5.6 pt a character, code at 5.8), plus the cell's padding."""
    pad = 11.0
    want, need = [0.0] * len(rows[0]), [0.0] * len(rows[0])
    for ri, row in enumerate(rows):
        for ci, text in enumerate(row):
            code = sum(b - a for a, b, k, _ in spans_of.get((ri, ci), []) if k == "code")
            width = (len(text) - code) * 5.6 + code * 5.8 + (0.6 * len(text) if ri == 0 or ci == 0 else 0)  # (bold)
            want[ci] = max(want[ci], width + pad)
            # (A line can break after a hyphen, as Word breaks build/package-office-gtk.sh.)
            longest = max((len(w) for w in re.split(r"\s+|(?<=-)", text)), default=0)
            per = 5.3 if code * 2 > len(text) else 6.2  # (code is Consolas 9.5 pt, about 5.2 pt a character)
            need[ci] = max(need[ci], min(longest * per + pad, TEXT_WIDTH / 2))
    if sum(want) <= TEXT_WIDTH:
        return [round(w, 1) for w in want]
    if sum(need) >= TEXT_WIDTH:
        return [round(TEXT_WIDTH * n / sum(need), 1) for n in need]
    # Shared by want, then each column short of its need raised to it, from the others' surplus (a column of long
    # prose keeps its share; one long word does not take the table).
    fixed = {}
    while True:
        free = TEXT_WIDTH - sum(fixed.values())
        rest = [i for i in range(len(want)) if i not in fixed]
        total = sum(want[i] for i in rest)
        out = {i: free * want[i] / total for i in rest}
        short = [i for i in rest if out[i] < need[i]]
        if not short:
            break
        for i in short:
            fixed[i] = need[i]
    out.update(fixed)
    return [round(out[i], 1) for i in range(len(want))]


def u16(s):
    return len(s.encode("utf-16-le")) // 2


# ---------------------------------------------------------------- the native pictures


def stack_diagram():
    """2.1's stack: the app's parts on the framework, the hosts and the engine, each drawing on the one below."""
    dark, mid, light, pale = "1F3864", "2E5597", "DCE6F2", "F3F6FB"
    w = TEXT_WIDTH
    col = (w - 2 * 8 - 2 * 10) / 3
    nodes = [
        {"id": "app", "text": "", "x": 0, "y": 0, "w": w, "h": 262, "fill": pale, "line": mid, "shape": "rect"},
        {"id": "apptitle", "text": "apps/OfficeApp (one executable, three editors, 423k lines of Swift)",
         "x": 8, "y": 8, "w": w - 16, "h": 26, "fill": dark, "line": "none", "color": "FFFFFF", "size": 10, "bold": True},
        {"id": "chrome", "text": "Shared chrome: Ribbon, RibbonFit, Backstage, Dialogs/, status bar,\nfind, fonts, recovery, Site/ (Publish site), Wiki/",
         "x": 8, "y": 42, "w": w - 16, "h": 38, "fill": light, "line": mid, "size": 9},
    ]
    editors = [
        ("writer", "Writer (target OfficeText)\nRichEditable\nRichLayout (pages)\nRichDocumentController\nRichDocument\nDocx*.swift, DocRead"),
        ("slides", "Slides\nSlideCanvas\nSlidePainter\nDeckController\nDeck\nPptxReader/Writer"),
        ("sheets", "Sheets\nSheetGrid\nSheetPrint\nWorkbookController\nWorkbook, Calc\nXlsx, Xls, Csv"),
    ]
    for k, (key, text) in enumerate(editors):
        nodes.append({"id": key, "text": text, "x": 8 + 10 + k * (col + 10) - 10 + (0 if k == 0 else 0), "y": 88,
                      "w": col, "h": 112, "fill": "FFFFFF", "line": mid, "size": 9})
    nodes += [
        {"id": "pkg", "text": "Package layer: Zip (zlib), MiniXML, CompoundFile, OfficeCrypto,\nOfficeFonts + metric tables, PdfExport, Metafile",
         "x": 8, "y": 208, "w": w - 16, "h": 44, "fill": light, "line": mid, "size": 9},
        {"id": "sdk", "text": "sdk/ \"FlutterSwift\": the Flutter framework ported to Swift\n(widgets, rendering, painting, gestures; no Dart VM)\n"
                              "FlutterSwiftBridge = the dart:ui layer, C++ interop to the engine natively, skwasm exports on the web",
         "x": 0, "y": 284, "w": w, "h": 58, "fill": light, "line": mid, "size": 9},
        {"id": "hosts", "text": "Hosts: FlutterCocoa · FlutterWin32 · FlutterGTK · FlutterUIKit · FlutterWeb",
         "x": 0, "y": 364, "w": w, "h": 30, "fill": light, "line": mid, "size": 9},
        {"id": "engine", "text": "starling-engine: the Flutter engine's C/C++ core (fork of flutter/flutter, branch starling):\n"
                                 "rasterizer, skparagraph text shaping, ICU, SkPDF. On the web: skwasm.",
         "x": 0, "y": 416, "w": w, "h": 44, "fill": dark, "line": "none", "color": "FFFFFF", "size": 9},
    ]
    links = [{"from": "app", "to": "sdk", "arrow": True, "color": mid},
             {"from": "sdk", "to": "hosts", "arrow": True, "color": mid},
             {"from": "hosts", "to": "engine", "arrow": True, "color": mid}]
    return nodes, links


def save_diagram():
    """2.5's open and save: a save patches the file it opened, part by part."""
    mid, light = "2E5597", "DCE6F2"
    box = {"fill": light, "line": mid, "size": 9}
    w4 = (TEXT_WIDTH - 3 * 12) / 4
    nodes = [
        {"id": "lopen", "text": "open", "x": 0, "y": 0, "w": 90, "h": 18, "fill": "none", "line": "none", "size": 9, "bold": True},
        dict(box, id="file", text="file.docx", x=0, y=22, w=90, h=32),
        dict(box, id="parts", text="parts", x=126, y=22, w=90, h=32),
        dict(box, id="model", text="model", x=252, y=22, w=90, h=32),
        dict(box, id="edit", text="edit", x=378, y=22, w=90, h=32),
        dict(box, id="kept", text="kept XML", x=126, y=96, w=90, h=32),
        dict(box, id="each", text="save: for each part", x=252, y=96, w=216, h=32, bold=True),
    ]
    outcomes = ["unchanged and not modelled\n→ copy the bytes", "modelled, object untouched\n→ write its kept XML back",
                "object edited\n→ patch only what changed", "new object\n→ write from the model"]
    for k, t in enumerate(outcomes):
        nodes.append(dict(box, id=f"o{k}", text=t, x=k * (w4 + 12), y=176, w=w4, h=44, fill="FFFFFF", size=8))
    links = [{"from": "file", "to": "parts", "arrow": True}, {"from": "parts", "to": "model", "arrow": True},
             {"from": "model", "to": "edit", "arrow": True}, {"from": "edit", "to": "each", "arrow": True},
             {"from": "parts", "to": "kept", "arrow": True}, {"from": "kept", "to": "each", "arrow": True}]
    links += [{"from": "each", "to": f"o{k}", "arrow": True} for k in range(4)]
    for link in links:
        link["color"] = mid
    return nodes, links


def loop_diagram():
    """3.1's loop: print, convert, score, then the lab, the rule, the code and the landing."""
    mid, light, dark = "2E5597", "DCE6F2", "1F3864"
    box = {"fill": light, "line": mid, "size": 8}
    nodes = [
        dict(box, id="corpus", text="corpus file", x=0, y=40, w=70, h=36, fill=dark, line="none", color="FFFFFF", bold=True),
        dict(box, id="print", text="Office on Windows\nprints it", x=98, y=0, w=104, h=36),
        dict(box, id="convert", text="OfficeApp --convert\n(headless)", x=98, y=80, w=104, h=36),
        dict(box, id="ref", text="reference PDF", x=226, y=0, w=80, h=36),
        dict(box, id="ours", text="our PDF", x=226, y=80, w=80, h=36),
        dict(box, id="scorer", text="scorer", x=330, y=40, w=54, h=36, fill=dark, line="none", color="FFFFFF", bold=True),
        dict(box, id="score", text="score per\ndocument", x=406, y=40, w=62, h=36),
        dict(box, id="lowest", text="lowest score,\nfirst differing line", x=0, y=156, w=96, h=36),
        dict(box, id="lab", text="lab file (10 lines,\none variable)", x=120, y=156, w=96, h=36),
        dict(box, id="oprint", text="Office prints it", x=240, y=156, w=76, h=36),
        dict(box, id="rule", text="the rule", x=338, y=156, w=52, h=36),
        dict(box, id="code", text="code", x=412, y=156, w=56, h=36),
        dict(box, id="pr", text="pull request", x=0, y=236, w=80, h=36),
        dict(box, id="gate", text="render gate\n(no document may drop)", x=102, y=236, w=118, h=36),
        dict(box, id="main", text="main", x=242, y=236, w=56, h=36),
        dict(box, id="sweep", text="hourly sweep of every set", x=320, y=236, w=148, h=36, fill=dark, line="none", color="FFFFFF"),
    ]
    a = {"arrow": True, "color": mid}
    links = [dict(a, **{"from": "corpus", "to": "print", "elbow": True, "fromSide": "r", "toSide": "l"}),
             dict(a, **{"from": "corpus", "to": "convert", "elbow": True, "fromSide": "r", "toSide": "l"}),
             dict(a, **{"from": "print", "to": "ref"}), dict(a, **{"from": "convert", "to": "ours"}),
             dict(a, **{"from": "ref", "to": "scorer", "elbow": True, "fromSide": "r", "toSide": "l"}),
             dict(a, **{"from": "ours", "to": "scorer", "elbow": True, "fromSide": "r", "toSide": "l"}),
             dict(a, **{"from": "scorer", "to": "score"}),
             dict(a, **{"from": "score", "to": "lowest", "elbow": True, "fromSide": "b", "toSide": "t"}),
             dict(a, **{"from": "lowest", "to": "lab"}), dict(a, **{"from": "lab", "to": "oprint"}),
             dict(a, **{"from": "oprint", "to": "rule"}), dict(a, **{"from": "rule", "to": "code"}),
             dict(a, **{"from": "code", "to": "pr", "elbow": True, "fromSide": "b", "toSide": "t"}),
             dict(a, **{"from": "pr", "to": "gate"}), dict(a, **{"from": "gate", "to": "main"}),
             dict(a, **{"from": "main", "to": "sweep"})]
    return nodes, links


DIAGRAMS = {"2.1": (stack_diagram, "The stack at a glance: each layer draws only on the one below it"),
            "2.5": (save_diagram, "Open and save: a save patches the file the user opened"),
            "3.1": (loop_diagram, "The loop: from a corpus file to a rule in the code, and back through the gate")}

# ---------------------------------------------------------------- the build


class Builder:
    def __init__(self, mcp, shots):
        self.m = mcp
        self.shots = shots
        self.figures = 0
        self.spans = []          # (para, spans) to format once the text is in
        self.cell_spans = []     # (table, row, col, spans)
        self.section = ""        # the "2.1"-style number of the heading we are under
        self.tabled = False
        self.listed = False      # the last paragraph was a list item: the next one is taken out of the list

    # -- typing

    def para(self, text, style="Normal", item=False):
        plain, spans = inline(text)
        r = self.m.call("text", at="end", text=plain, style=style, newParagraph=True)
        if spans:
            self.spans.append((r["para"], spans))
        if not item:
            self.plain(r["para"])
        if self.tabled:
            # (A table style sets its cells' spacing after to 0, so the text after a table sits on its bottom line.)
            self.m.call("paragraph", at={"para": r["para"]}, spaceBefore=10)
            self.tabled = False
        return r["para"]

    def plain(self, para):
        """A new paragraph takes the list of the one before it (as Enter does): after a list, take it out."""
        if self.listed:
            self.m.call("list", at={"para": para}, kind="none")
            self.listed = False

    def fmt(self, para, a, b, **f):
        self.m.call("batch", ops=[{"op": "select", "from": {"para": para, "offset": a}, "to": {"para": para, "offset": b}},
                                  dict(f, op="format")])

    def apply_spans(self):
        """The bold, code, italic and link runs, one batch per paragraph (the text never moves, so the ids hold)."""
        cells = {}
        if self.cell_spans:
            for p in self.m.call("dump", full=True)["paragraphs"]:
                c = p.get("cell")
                if c:
                    cells.setdefault((c.get("table"), c.get("row"), c.get("col")), p["para"])
        todo = list(self.spans)
        for table, row, col, spans in self.cell_spans:
            para = cells.get((table, row, col))
            if para is None:
                print(f"no paragraph for cell {table} {row},{col}", file=sys.stderr)
                continue
            todo.append((para, spans))
        for para, spans in todo:
            ops = []
            for a, b, kind, url in spans:
                ops.append({"op": "select", "from": {"para": para, "offset": a}, "to": {"para": para, "offset": b}})
                if kind == "bold":
                    ops.append({"op": "format", "bold": True})
                elif kind == "italic":
                    ops.append({"op": "format", "italic": True})
                elif kind == "code":
                    ops.append({"op": "format", "font": CODE_FONT, "size": 9.5})
                elif kind == "link":
                    ops.append({"op": "link", "address": url})
            self.m.call("batch", ops=ops)

    # -- objects

    def figure(self, path, title, width=TEXT_WIDTH):
        r = self.m.call("picture", at="end", path=path, width=width, alt=title)
        self.object_para(r["para"])
        self.caption(r["para"], title)

    def object_para(self, para):
        """A picture or drawing stands in a Normal paragraph kept with its caption. (After a bullet, the picture lands
        in the empty bullet paragraph the one before it left, as Enter makes one: take the list and its style off.)"""
        self.m.call("batch", ops=[{"op": "select", "from": {"para": para, "offset": 0}, "to": {"para": para, "offset": 0}},
                                  {"op": "list", "kind": "none"}, {"op": "style", "style": "Normal"},
                                  {"op": "paragraph", "keepNext": True}])
        self.listed = False

    def caption(self, para, title):
        self.figures += 1
        self.m.call("caption", at={"para": para}, title=": " + title)
        # (The caption paragraph comes after the object: the next text goes to the end.)

    def shot(self, name, **spec):
        out = os.path.join(self.shots, name + ".png")
        self.m.call("uishot", out=out, **spec)
        return out

    def diagram(self, key):
        make, title = DIAGRAMS[key]
        nodes, links = make()
        r = self.m.call("diagram", at="end", nodes=nodes, links=links)
        self.object_para(r["para"])
        self.caption(r["para"], title)

    def table(self, rows):
        header = rows[0]
        plain = []
        later = []
        for ri, row in enumerate(rows):
            out = []
            for ci, cell in enumerate(row):
                text, spans = inline(cell)
                if ri == 0:
                    spans = [s for s in spans if s[2] != "bold"]
                out.append(text)
                if spans:
                    later.append((ri, ci, spans))
            plain.append(out)
        self.m.call("select", at="end")
        widths = column_widths(plain, {(ri, ci): sp for ri, ci, sp in later})
        r = self.m.call("table", rows=len(plain), columns=len(header), cells=plain, header=True,
                        style="Grid Table 4 - Accent 1", fit="contents", widths=widths)
        self.tabled = True
        key = r.get("table")
        self.cell_spans += [(key, ri, ci, spans) for ri, ci, spans in later]
        return r

    # -- the special places

    def after_heading(self, number):
        s = self.shots
        if number == "2.4":
            path = self.shot("writer", app="writer", open=os.path.join(EXAMPLES, "garden-brief.docx"))
            self.figure(path, "Writer with a document open (the garden brief, one of the app's own examples)")
        elif number == "2.6":
            path = self.shot("slides", app="slides", open=os.path.join(EXAMPLES, "garden-presentation.pptx"))
            self.figure(path, "Slides with a deck open: thumbnails, the slide, and the notes")

    def before_para(self, number, text):
        """A picture placed ahead of the paragraph that starts on its subject."""
        if number == "2.6" and text.startswith("**Sheets** ("):
            path = self.shot("sheets", app="sheets", open=os.path.join(EXAMPLES, "garden-budget.xlsx"))
            self.figure(path, "Sheets with a workbook open: a table, data bars and a chart")

    def after_bullet(self, number, text):
        """Pictures for the bullets that talk about a part of the interface (2.8)."""
        brief = os.path.join(EXAMPLES, "garden-brief.docx")
        if number != "2.8":
            return
        if text.startswith("**Ribbon.**"):
            path = self.shot("ribbon-home", app="writer", open=brief, crop=[0, 52, 1280, 148], scale=2)
            self.figure(path, "Writer's ribbon, Home tab")
            path = self.shot("ribbon-insert", app="writer", open=brief, steps=[{"tap": "Insert"}], crop=[0, 52, 1280, 148], scale=2)
            self.figure(path, "The Insert tab")
            path = self.shot("ribbon-slides", app="slides", open=os.path.join(EXAMPLES, "garden-presentation.pptx"),
                             crop=[0, 52, 1280, 148], scale=2)
            self.figure(path, "Slides' ribbon, Home tab")
        elif text.startswith("**KeyTips.**"):
            path = self.shot("keytips", app="writer", open=brief, steps=[{"press": "alt"}], crop=[0, 52, 1280, 148], scale=2)
            self.figure(path, "KeyTips: Alt shows a letter on every tab")
        elif text.startswith("**Dialogs.**"):
            path = self.shot("font-dialog", app="writer", open=brief, steps=[{"tip": "Font… (⌘D)"}],
                             crop=[370, 92, 540, 616], scale=2)
            self.figure(path, "The Font dialog, in the shared dialog frame", width=270)

    def after_table(self, number):
        if number != "4.5":
            return
        # The numbers exactly as in the table above (docs/reports/office-status-2026-11.md, 2026-11-26).
        r = self.m.call("chart", at="end", type="bar", title="Mean score: Starling against LibreOffice 26.2",
                        categories=["Writer: combined score, mean per document", "Writer, Latin text with replaceable fonts only",
                                    "Writer, on LibreOffice's own test documents (lo)", "Slides: combined score, mean per deck",
                                    "Sheets: lines in Excel's place, mean per book (%)"],
                        series=[{"name": "Starling", "values": [93.9, 97.6, 99.1, 98.1, 94.6]},
                                {"name": "LibreOffice 26.2", "values": [48.6, 75.6, 73.0, 77.8, 62.7]}],
                        yTitle="score (higher is closer to Office's page)", yMin=0, yMax=110, legend=True, labels=True, labelFormat="0.0",
                        width=TEXT_WIDTH, height=380)
        self.caption(r["para"], "File fidelity scores, per row of the table above (higher is better)")
        r = self.m.call("chart", at="end", type="column", title="Writer: documents at 95 or more (of 3,980)",
                        categories=["Starling", "LibreOffice 26.2"], series=[{"name": "Documents", "values": [3354, 1232]}],
                        legend=False, labels=True, width=TEXT_WIDTH, height=200)
        self.caption(r["para"], "Writer documents scoring 95 or more (higher is better)")
        r = self.m.call("chart", at="end", type="column", title="Sheets: pixels differing from Excel's print (%)",
                        categories=["Starling", "LibreOffice 26.2"], series=[{"name": "Pixels differing (%)", "values": [0.64, 4.41]}],
                        legend=False, labels=True, width=TEXT_WIDTH, height=200)
        self.caption(r["para"], "Sheets pixels differing from Excel's print (lower is better)")

    # -- the whole document

    def build(self, blocks):
        m = self.m
        m.call("pageSetup", size="letter", marginTop=72, marginBottom=72, marginLeft=72, marginRight=72)
        title = blocks[0][1][1]
        head, _, tail = title.partition(": ")
        first = m.call("text", at="start", text=head, style="Title")["para"]
        m.call("paragraph", at={"para": first}, spaceBefore=160)
        self.para(tail[:1].upper() + tail[1:], style="Subtitle")
        k = 1
        # The front matter: the paragraphs up to the Contents list, which the real table of contents replaces.
        while blocks[k][0] == "p" and not blocks[k][1].startswith("Contents"):
            p = self.para(blocks[k][1])
            if k == 2:
                m.call("paragraph", at={"para": p}, pageBreakBefore=True)
            k += 1
        k += 1  # "Contents:"
        if blocks[k][0] == "ol":
            k += 1
        if blocks[k][0] == "hr":
            k += 1
        p = self.para("Contents", style="Subtitle")
        m.call("paragraph", at={"para": p}, spaceBefore=18)
        contents = p
        number = ""
        for kind, payload in blocks[k:]:
            if kind == "h":
                level, text = payload
                plain = text.replace("`", "")
                style = "Heading 1" if level <= 2 else "Heading 2"
                if level == 2 and plain.startswith("Appendix"):
                    style = "Heading 1"
                p = m.call("text", at="end", text=plain, style=style, newParagraph=True)["para"]
                self.plain(p)
                if style == "Heading 1":
                    m.call("paragraph", at={"para": p}, pageBreakBefore=True)
                nm = re.match(r"(\d+\.\d+)\s", plain)
                number = nm.group(1) if nm else ""
                self.after_heading(number)
            elif kind == "p":
                self.before_para(number, payload)
                self.para(payload)
            elif kind == "quote":
                self.para(payload, style="Quote")
            elif kind in ("ul", "ol"):
                for item in payload:
                    p = self.para(item, item=True)
                    self.listed = True
                    m.call("list", at={"para": p}, kind="bullet" if kind == "ul" else "numbered")
                    self.after_bullet(number, item)
            elif kind == "table":
                self.table(payload)
                self.after_table(number)
            elif kind == "code":
                if number in DIAGRAMS:
                    self.diagram(number)
                else:
                    p = None
                    for line in payload.split("\n"):
                        p = m.call("text", at="end", text=line, style="Code", newParagraph=True)["para"]
                        self.plain(p)
            elif kind == "hr":
                pass
        self.apply_spans()
        m.call("toc", at={"para": contents}, levels=2)
        m.call("headerFooter", header="Starling Office: goal, implementation, testing, comparison, status",
               footer="Page {PAGE} of {NUMPAGES}", firstPage=True)
        m.call("updateToc")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--md", default=os.path.join(REPO, "docs", "office-suite.md"))
    ap.add_argument("--out", default=os.path.join(REPO, "docs", "office-suite.docx"))
    ap.add_argument("--pdf")
    ap.add_argument("--render")
    ap.add_argument("--shots", default="/data/s/amd-2/suite/shots")
    ap.add_argument("--app")
    a = ap.parse_args()
    os.makedirs(a.shots, exist_ok=True)
    with open(a.md, encoding="utf-8") as f:
        blocks = parse_blocks(f.read().split("\n"))
    m = OfficeMCP(app=a.app)
    try:
        b = Builder(m, a.shots)
        b.build(blocks)
        m.call("save", path=a.out, **({"pdf": a.pdf} if a.pdf else {}))
        info = m.call("info")
        print(f"{a.out}: {info['pageCount']} pages, {info['wordCount']} words, {b.figures} captions, {m.calls} tool calls")
        if a.render:
            os.makedirs(a.render, exist_ok=True)
            r = m.call("render", dir=a.render, scale=1)
            print(f"rendered {len(r['files'])} pages to {a.render}")
    finally:
        m.close()


if __name__ == "__main__":
    main()
