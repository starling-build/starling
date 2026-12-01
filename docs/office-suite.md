# Starling Office: goal, implementation, testing, comparison, status

Written 2026-12-01, the day Starling Office 0.5.0 was published, at main
`5de862884`.

`docs/office-suite.docx` is this same document written in our own Writer
through its agent (`build/office-suite-docx.py` drives `build/office-mcp.py`,
as an outside agent would): headings, contents, screenshots of the three apps,
the diagrams as native shapes, the tables and the 4.5 charts as Word objects.
Word for Windows prints it at the same 33 pages.

Starling Office is the documents suite of the Starling project: **Writer**
(`.docx`), **Sheets** (`.xlsx`) and **Slides** (`.pptx`), one program that
runs natively on macOS, Windows, Linux and iPad, and in a browser tab.

This document is the long form. The two earlier ones stay as they are:
`docs/plans/office-overview.md` (October, short) and
`docs/reports/office-status-2026-11.md` (2026-11-27, the measured status
with the LibreOffice numbers). The release itself is recorded in
`docs/releases/office-0.5.0.md`.

**Rules of this document.** Every number is either measured in the tree
for this document (the command basis is given) or quoted from a file that
is named beside it, with its date. Old numbers are labelled as old.
Where something was not measured, it says so. No text from any corpus
document appears; documents are named by id. Public facts about other
suites carry a source link, and section 4.9 says which of them were read
on the page and which were seen only as a search snippet.

Contents:

1. Goal
2. How it is implemented
3. How it is tested, and how we know
4. Comparison with open-source suites
5. Where it stands and what is next

---

## 1. Goal

### 1.1 What it is for

The product promise has not changed since 2026-09-29
(`docs/plans/office-overview.md`):

> open a file a colleague sent, change it, send it back, and Word,
> PowerPoint or Excel opens the result with nothing lost and nothing moved.

Two halves follow from that sentence, and most of the engineering goes
into them:

- **Nothing moved.** The page we draw should be the page Microsoft Office
  prints: the same lines, on the same pages, at the same heights. The
  target is not "a reasonable layout of this file". It is Office's own
  layout, measured against Office's own print (section 3).
- **Nothing lost.** A save must write back everything the file held,
  including what the editor does not understand. The saved file must open
  in Office without a repair prompt.

### 1.2 Who it is for

People who are handed Office files and do not have Office where they are
working: on Linux, on an iPad, in a browser, or on a Mac or Windows
machine without a licence. `docs/plans/office.md` puts it as choosing
formats for "what people will hand the app", and names its second phase
"Documents people actually have".

It is not built for someone starting from a blank page who is free to
pick any tool and any format. Starting a blank document works, but it is
the second case, not the first (`docs/plans/slides.md`, the definition of
"done").

### 1.3 Principles

1. **Open the files people already have, and save them back without
   loss.** The native formats are `.docx`, `.xlsx` and `.pptx`. There is
   no Starling file format (`docs/plans/office.md`, "Native format is
   .docx").
2. **Office is the oracle.** A difference from Word's, PowerPoint's or
   Excel's print is a bug in our layout. The fix is a rule that states
   what Office does, checked against a small lab file that Office prints.
3. **The same page everywhere.** One layout engine and one set of bundled
   fonts and font metrics on every platform, so a page does not depend on
   the fonts a machine happens to have
   (`docs/reports/office-status-2026-11.md`, section 2).
4. **Native on each platform, from one codebase.** macOS, Windows, Linux,
   iPad and the web run the same Swift code. Each has a thin host that
   supplies a window, input, clipboard and printing (section 2.9).
   "Native" here means a native program, not the platform's own widget
   set: the interface is one design everywhere, an Office-style ribbon,
   which `docs/plans/office.md` records as "a deliberate exception" to
   the project's rule that apps follow the platform style.
5. **Publish site.** A set of pages written in Writer can be published as
   a web site from a git repository, with no server (section 2.11).
6. **Honest measurement.** Rules are stated by a document property, never
   by a document name. No tolerance is added to win a score. Text Office
   does not draw is never emitted to raise a score. A held-out document
   set exists for final testing and is never used in development.
7. **Microsoft fonts: metrics only.** The project measures the widths and
   heights of Microsoft's fonts and ships those numbers. It never ships,
   reads or extracts the font files. The fonts it bundles are open ones
   (section 2.7).
8. **We copy behaviour and layout logic, never icons or artwork**
   (`docs/plans/office-ui-gaps.md`).

### 1.4 What it deliberately is not

- **Not a new document format, and not an ODF suite.** It does not read
  or write OpenDocument files. Outputs listed by `--help` are `.docx`,
  `.rtf`, `.md`, `.txt` and `.pdf` for documents, and PDF for decks and
  workbooks (`apps/OfficeApp/Sources/OfficeApp/CommandLineHelp.swift`).
- **Not a macro host.** No VBA and no Office Scripts.
  `docs/plans/office-ui-gaps.md` section 7 lists "Macros, scripting,
  co-authoring, mail merge runs" as not planned. Running existing VBA
  "means an interpreter plus Excel's object model and is not planned"
  (`docs/plans/office-overview.md`).
- **Not a real-time co-editing service.** The gap analysis of 2026-10-28
  treats collaboration as "a separate product/service track".
- **Not a database, drawing or equation program.** There is no
  counterpart of LibreOffice Base or Draw.
- **Not a server product.** The web build runs wholly in the browser tab;
  nothing is rendered on a server.
- **Not a Microsoft product and not affiliated with one.** The app is
  named Writer, and "Starling Office" names only the suite
  (`docs/plans/office.md`, 2026-09-30).

---

## 2. How it is implemented

### 2.1 The stack at a glance

```
 ┌───────────────────────────────────────────────────────────────────────┐
 │ apps/OfficeApp  (one executable, three editors, 423k lines of Swift)  │
 │                                                                       │
 │  Shared chrome: Ribbon, RibbonFit, Backstage, Dialogs/, status bar,   │
 │                 find, fonts, recovery, Site/ (Publish site), Wiki/    │
 │ ┌── Writer ─────────────┐ ┌── Slides ───────────┐ ┌── Sheets ────────┐│
 │ │ RichEditable          │ │ SlideCanvas         │ │ SheetGrid        ││
 │ │ RichLayout (pages)    │ │ SlidePainter        │ │ SheetPrint       ││
 │ │ RichDocumentController│ │ DeckController      │ │ WorkbookController│
 │ │ RichDocument          │ │ Deck                │ │ Workbook, Calc   ││
 │ │ Docx*.swift, DocRead  │ │ PptxReader/Writer   │ │ Xlsx, Xls, Csv   ││
 │ └── target OfficeText ──┘ └─────────────────────┘ └──────────────────┘│
 │  Package layer: Zip (zlib), MiniXML, CompoundFile, OfficeCrypto,      │
 │                 OfficeFonts + metric tables, PdfExport, Metafile      │
 ├───────────────────────────────────────────────────────────────────────┤
 │ sdk/  "FlutterSwift": the Flutter framework ported to Swift           │
 │       (widgets, rendering, painting, gestures; no Dart VM)            │
 │       FlutterSwiftBridge = the dart:ui layer, C++ interop to the      │
 │       engine natively, skwasm exports on the web                      │
 ├───────────────────────────────────────────────────────────────────────┤
 │ Hosts: FlutterCocoa · FlutterWin32 · FlutterGTK · FlutterUIKit ·      │
 │        FlutterWeb                                                     │
 ├───────────────────────────────────────────────────────────────────────┤
 │ starling-engine: the Flutter engine's C/C++ core (fork of             │
 │        flutter/flutter, branch `starling`): rasterizer, skparagraph   │
 │        text shaping, ICU, SkPDF. On the web: skwasm.                  │
 └───────────────────────────────────────────────────────────────────────┘
```

Each layer draws only on the one below it. The models, controllers and
file formats are plain Swift with no engine dependency. That is what lets
the same code calculate, lay out and write files on every platform and in
the windowless command-line modes the tests use.

Three choices shape the rest (`docs/plans/office-overview.md`):

- **One app, not three.** A session carries a document kind. `OfficeRoot`
  mounts the Writer, Slides or Sheets shell for it, and opening a file of
  another kind switches shells.
- **Painted, not widget-built.** A page, a slide and a grid are each one
  painted surface drawn from the model. The screen, the thumbnails, the
  slide show and the PDF export all go through one painter per kind. That
  is what makes a PDF a fair test oracle for what the app draws.
- **Keep what you do not understand.** Every reader keeps the XML it does
  not model and every writer puts it back (section 2.5).

### 2.2 Size of the code

Measured at `5de862884` with `find … -name '*.swift' | xargs cat | wc -l`.

| Part | Swift files | Lines |
|---|---|---|
| `apps/OfficeApp/Sources/OfficeApp` (the app) | 461 | 253,450 |
| `apps/OfficeApp/Sources/OfficeText` (document model and layout) | 120 | 168,662 |
| `apps/OfficeApp/Sources/OfficeUIKit` (iPad only) | 5 | 1,292 |
| **OfficeApp sources** | **586** | **423,404** |
| `apps/OfficeApp/Tests/OfficeAppTests` | 537 | 80,970 |
| `sdk/Sources` (the framework) | 453 | 225,250 |
| `sdk/Tests` | 150 | 77,479 |

Inside the app target:

| Folder | Files | Lines | What |
|---|---|---|---|
| top level | 143 | 131,280 | Writer's formats, shared chrome, fonts and metric tables, PDF |
| `Slides/` | 110 | 59,451 | deck model, reader, writer, painter, show, charts, SmartArt |
| `Sheets/` | 129 | 48,616 | workbook model, formulas, grid, printing, pivots |
| `Site/` | 32 | 6,131 | Publish site |
| `Dialogs/` | 40 | 6,009 | the shared dialog frame and Writer's dialogs |
| `Charts/` | 3 | 1,001 | chart-part patching |
| `Wiki/` | 4 | 962 | client of the wiki server |

A large share of those lines is **measured data, not logic**. About
185,000 lines in about 60 files are generated tables: hyphenation
patterns (`OfficeText/HyphenationData.swift`, 68,914 lines), shaped-word
widths for four Arabic faces (19,482 lines each for three of them),
per-script advance tables for Indic faces, and Sheets' Windows width
table (`Sheets/GdiAdvances.swift`, 4,990 lines). That figure was picked
by file-name pattern, so it is approximate. It leaves roughly 240,000
lines of hand-written application code.

For scale against the October overview: on 2026-10-13 the app was 42,000
lines plus a 7,800-line editing stack (`docs/plans/office-overview.md`).

The engine was not measured for this document: this checkout has no
`engine` link.

### 2.3 The framework and the engine

**`sdk/`** is the Flutter framework ported to Swift as the SwiftPM
package `FlutterSwift`. There is no Dart VM. Widgets, the render tree,
painting and gestures are Swift: `sdk/Sources/Flutter` holds 368 files
and 178,956 lines, the largest parts being Rendering (49,821), Painting
(25,301), Widgets (20,131), FluentUI (20,104) and Gestures (20,049).

**`FlutterSwiftBridge`** (15 files, 29,914 lines) is the layer Dart
programs know as `dart:ui`: canvas, paragraph, picture, scene. Natively
it calls the engine's C++ through Swift's C++ interop. On Linux and
Windows the bridge is linked into `libflutter_engine.so` /
`flutter_engine.dll`; on macOS it is a separate library beside the engine
framework. `docs/plans/wasm.md` counts the surface as 29 shared classes
with about 290 methods and 19 C callbacks.

**starling-engine** is a fork of `flutter/flutter` (branch `starling`)
and supplies the C/C++ core: the rasterizer, text shaping through
skparagraph and HarfBuzz, ICU for line, word and grapheme breaks, and
Skia's PDF backend, which this fork compiles in. The Office work carries
its own engine patches for Word fidelity; the gap analysis of 2026-10-28
lists ten (fractional line heights, linear glyph sizes, justification of
the ideographic space, run scaling, PDF fake bold and others).

Which renderer runs where (`sdk/CLAUDE.md` and the code): Skia on Linux
and on the Mac, Impeller on iPad, skwasm in the browser.

A headless test harness drives the real widget tree with no window
(`sdk/Sources/Flutter/Testing/WidgetTester.swift`): taps, keys, typing,
drags. Section 3.6 uses it.

### 2.4 Writer: document model and layout (`OfficeText`)

The Writer stack lives in its own target, `OfficeText`. It began inside
`sdk/` as a general rich-text stack and moved to the app in October 2026.
Slides reuses it for the text in shapes and Sheets for cell editing.

**Model** (`RichDocument.swift`, 4,156 lines). A document is blocks of
paragraphs; a paragraph is UTF-16 text in runs, each with a character
style, plus a paragraph style. A table is paragraphs tagged with their
cell. `docs/plans/office.md` records the choice of "simple arrays, not a
rope".

**Controller** (`RichDocumentController.swift`, 6,108 lines, and 24
extension files for comments, fields, revisions, notes, ink, direction
and so on). Every change is one operation with an inverse, so undo is
exact, and typing is coalesced.

**Layout** (`RichLayout.swift` and about 60 `RichLayout+…` files). The
header comment of `RichLayout.swift` states the design: one text painter
per paragraph, cached and invalidated by the controller's change log, so
a keystroke lays out one paragraph and the rest keep theirs. The engine
shapes the glyphs. Everything that makes the page Word's page is on top
of that, in Swift:

| Concern | Where |
|---|---|
| Line fitting, widths, mixed faces | `RichLayout+Layout.swift` (4,515 lines), `+Lines`, `+Span*`, `+MixedFaces` |
| Paragraph rules (spacing, indents, tabs, direction) | `RichLayout+Paragraph*.swift` |
| Pagination, widows, keep-with-next, footnotes | `RichLayout+Paginate.swift` (3,837 lines), `+Paginate+Pages`, `+State` |
| Tables across pages, split rows | `RichLayout+Paginate+Table`, `+SplitRow`, `+Rows` |
| Vertical (top-to-bottom) sections | `RichLayout+Paginate+Vertical` |
| East Asian rules (line-start and line-end characters, grid, squeeze) | `RichLayout+EastAsian.swift` (3,930 lines) |
| Headers, footers, page borders | `RichLayout+HeaderFooter.swift` (3,770 lines), `+PageBorders` |
| Per-script width tables (Devanagari, Bengali, Gurmukhi, Lao, Khmer, Myanmar, Sinhala, Ethiopic) | `+Mangal*`, `+Kokila*`, `+Nirmala*`, `+Shonar*`, `+IndicAdvances` and others |
| Hyphenation | `Hyphenator.swift` (Liang patterns), `HyphenationData.swift`, `HyphenationWordLab.swift` |
| Painting | `RichLayout+Paint.swift`, `CommentBalloons.swift`, `ChangeBars` |

How a rule gets there is always the same
(`docs/plans/office.md`): take the first line that differs from Word's
print, write a ten-line lab document that isolates it, have Word print
it, read the widths off the PDF, and state what Word does. One recorded
example: Word adds up a line's available width in double precision, and
a line that fits at 441.0 does not fit at 440.99999999999994. The rule
that came out of it reproduces Word's order of additions.

**Word for Windows and Word for Mac disagree**, so the layout has modes.
The switch is `OFFICE_WORD_FONTS`, with three rule sets
(`docs/plans/office.md`, `OfficeFonts.swift`):

- `windows`: lay out as Word for Windows prints. Scores are taken in this
  mode against the Windows prints.
- `mac`: lay out as Word for Mac prints (the older reference set).
- unset: the display default, which aims at the author's faces.

The names say which reference print a layout reproduces. They do not say
which machine the app is running on
(`docs/plans/word-status-gap-analysis-2026-10-28.md`). Sheets and Slides
have the same kind of switch (`STARLING_XLSX_MAC`, `STARLING_PPT_MAC`).

**Hyphenation.** Automatic hyphenation (`w:autoHyphenation`) is done
since 2026-11-02: `Hyphenator.swift` enables patterns for English (every
region as US English), Spanish and French, the languages the reference
Word has dictionaries for; `apps/OfficeApp/NOTICE-hyphenation.md` lists
the six bundled pattern sets and which are on. Its effect on scores has
not been re-measured for this document.

**Speed while typing.** Layout is incremental and the work on it is
logged as W-PERF items on the board. Linux release builds, per key
typed, from the commit subjects:

| Step | Document (id) | Before | After |
|---|---|---|---|
| W-PERF-19 (`87913a492`) | zh-12f87285 | 766 ms | 562 ms |
| W-PERF-19b (`c272d552a`) | bug65649 | 406 ms | 330 ms |
| W-PERF-19c (`d212be680`) | bug65649 | 330 ms | 244 ms |

These are two of the heaviest documents in the corpus (bug65649 has 177
pages with large tables), chosen because they were slow. Earlier steps
took saving bug65649 from 100 s to 2.1 s (W-PERF-3) and the total time
over 767 documents from 5,102 s to 1,977 s (W-PERF-13). Each step's
commit states "the same pages": speed work may not move a line. On a
plain 200-page generated document a keystroke lays out in about 412 µs
and paints in 149 µs (`docs/plans/office-editor.md`, 2026-09-30, Mac).

### 2.5 Reading and saving: patch the original

**Reading.** A package is a zip (`Zip.swift`, over zlib, zip64 on read).
Parts are parsed by the app's own XML reader (`MiniXML.swift`), which
also runs in the browser and streams a sheet's rows through a callback
instead of building a tree. Old binary files go through
`CompoundFile.swift`, and password-protected ones through
`OfficeCrypto.swift` (Standard and Agile decryption).

| Format | Reader | Writer |
|---|---|---|
| `.docx` | `Docx.swift` (3,607 lines), `DocxPrepare`, `DocxDOM`, `DocxShapes`, `DocxFields`, `DocxFloatPosition`, `DocxCharacterStyles`, `DocxCustomXml` | `DocxTables.swift` (`write`), `DocxStylesPatch`, `DocxNumberingPatch` |
| `.doc` (legacy) | `DocRead`, `DocProps`, `DocArt`: converted to docx parts | saved as `.docx` |
| RTF, Markdown, text, HTML | `Formats.swift`, `Html.swift` | same files |
| `.pptx` | `Slides/PptxReader.swift` (2,685 lines), `PptxSlideContext*` | `Slides/PptxWriter.swift` (2,685 lines), `PptxTextPatch`, `PptxTemplates` |
| `.ppt` (legacy) | `PptRead`, `PptRecords`, `PptBuild` | saved as `.pptx` |
| `.xlsx` | `Sheets/Xlsx.swift` | `Sheets/Xlsx.swift` (`write`) |
| `.xls` (legacy) | `Xls`, `XlsBuild`, `XlsFormula`, `XlsChart`: BIFF8 to xlsx parts | saved as `.xlsx` |
| `.csv` | `Sheets/Csv.swift` | same |

Inheritance is resolved when a file is read: Word's style chain, a slide
placeholder against its layout and master, a cell against its styles. The
model holds final values plus "inherited" flags, so a save writes only
what changed.

**Saving.** The rule is that a save patches the file the user opened; it
does not regenerate a file from the model. "Patch the original" is the
team's phrase for it. There is no single class of that name: each format
has its own mechanism.

```
          open                              save
 file.docx ──► parts ──► model ──► edit ──► for each part:
                │                              unchanged and not modelled  → copy the bytes
                │                              modelled, object untouched  → write its kept XML back
                └── kept XML ──────────────►   object edited              → patch only what changed
                                               new object                 → write from the model
```

- **Writer.** `RichDocument.keptParts` holds parts the editor does not
  model, copied back verbatim. Objects carry their `sourceXML`; tables,
  headers and footers and section properties have kept forms
  (`keptTables`, `keptHeaderFooters`, `sectionLeadXML`). The styles part
  and the numbering part are patched in place by `DocxStylesPatch.swift`
  and `DocxNumberingPatch.swift`, not rebuilt.
- **Slides.** `PptxWriter` writes through: masters, layouts and themes
  are copied byte for byte, every shape that was read keeps its XML and
  is written back while unchanged, and `PptxTextPatch.swift` puts only
  the typed text into the shape's original XML. Shape ids are kept so
  animations still point at their shapes (`docs/plans/slides.md`).
- **Sheets.** `Xlsx.write` regenerates the parts the model owns and
  copies the rest (`originalParts`). Sheet elements it does not model are
  kept as text (`Worksheet.keptElements`). A formula the parser cannot
  read keeps its text and cached value (`rawFormula`). Style entries are
  kept verbatim.
- **Charts.** `Charts/ChartPartPatch.swift` and
  `Slides/ChartPartPatcher.swift` edit only the touched elements of a
  chart part.

The limit of the method is stated in `docs/plans/office-ui-gaps.md`: an
object is written back untouched only while the user has not changed it.
Once edited, the edited piece is rewritten, and anything the model lacks
for that piece can be dropped. Section 3.5 gives the measured loss.

### 2.6 Slides and Sheets

**Slides** (`apps/OfficeApp/Sources/OfficeApp/Slides/`, 59,451 lines).

- Model and editing: `Deck.swift`, `DeckController.swift` (4,641 lines,
  one undo stack), `SlideCanvas.swift`, `SlidesShell.swift`,
  `MasterView.swift`.
- Drawing: `SlidePainter.swift` is shared by the canvas, the thumbnails,
  the show and the PDF.
- Geometry: all 187 preset shapes of the standard are evaluated from
  their definitions, and all 40 WordArt warps are drawn
  (`docs/plans/slides.md`).
- Charts: `Chart.swift` (11,091 lines) draws charts for all three apps.
- SmartArt: `Diagram.swift` interprets a diagram's layout definition when
  the file holds no cached drawing; otherwise the cached drawing is used.
- Pictures: WMF and EMF are played by `Metafile.swift` and
  `MetafilePlus.swift` (EMF+), with `Tiff.swift`, `Png.swift`,
  `CmykJpeg.swift` and `IccConvert.swift` for other images.
- Show: `SlideShow.swift`, `SlideShowInk.swift` (pen, highlighter, laser),
  20 transition kinds in `Deck.swift`, and animations in
  `Animation.swift` and `AnimationPane.swift` (entrances, emphasis,
  exits, motion paths, triggers).

Matching PowerPoint means reproducing its text arithmetic
(`docs/plans/slides.md`): single line spacing is 1.2 times the size for
every face; glyph advances snap to 1/8 pt; shrink-to-fit picks from
PowerPoint's own steps and subtracts the line-spacing reduction rather
than multiplying it; the PDF page is PowerPoint's rounded size.

**Sheets** (`apps/OfficeApp/Sources/OfficeApp/Sheets/`, 48,616 lines).

- Model: `Workbook.swift`, sparse cells, the 1900 and 1904 date systems
  including Excel's 1900 leap-year behaviour.
- Formulas: a recursive-descent parser to a tree that prints back to
  Excel's text (`Formula.swift`, `FormulaBytes.swift`); the evaluator in
  `Calc.swift` with a dependency graph that is ordered once and kept
  between edits; dynamic arrays, `LET` and `LAMBDA`.
- Functions: **244** are registered (`Functions.swift` 131,
  `MoreFunctions.swift` 113, counted as unique table assignments for this
  document).
- Recalculation (`docs/plans/sheets.md`, 2026-10-01, release build,
  30,000 formulas): a full pass in 0.14 s; an edit that nothing reads in
  0.05 ms.
- Grid: `SheetGrid.swift` (5,738 lines), one painted surface with a
  paragraph cache; row and column positions by binary search over prefix
  sums.
- Features with their own files: number formats (`NumberFormat.swift`),
  conditional formats, validation, tables and structured references,
  filters, outlines, protection, pivot tables (`Pivot*.swift`, 8 files),
  sparklines, slicers, charts.
- Printing: `SheetPrint.swift`.

Matching Excel is mostly about sizes, because one wrong row height moves
every page break below it. Excel sizes rows and columns in whole printer
dots from the font's Windows pixel widths. Sheets therefore carries those
widths (`GdiAdvances.swift`, `SheetHinting.swift`) and does the same
arithmetic at 600 dpi (`docs/plans/sheets.md`): a digit of Calibri 11 is
5.64 pt and a default row is 14.52 pt.

### 2.7 Fonts and metrics

Files name Microsoft's fonts. The policy has three parts.

1. **Bundled open fonts.** `apps/OfficeApp/Sources/OfficeApp/Resources/fonts`
   holds 114 font files, 133 MB (`du`), with 20 licence files. Families:
   Liberation Sans, Serif and Mono (for Arial, Times New Roman, Courier
   New), Carlito (Calibri), Caladea (Cambria), DejaVu, Noto for many
   scripts and CJK, STIX Two Math, TeX Gyre, Selawik, Open Sans, Lato,
   Roboto Slab and others. Most are under the SIL Open Font License 1.1,
   some under Apache 2.0 (`Resources/THIRD_PARTY_NOTICES.md`). The four
   Noto CJK collections are 19 to 27 MB each.
2. **Measured metrics of the Microsoft faces.** Where an open face's
   widths differ from the Microsoft face's, the layout uses the Microsoft
   widths and line heights from tables: `OfficeFonts.swift` (6,681 lines)
   and 19 further `OfficeFonts*.swift` files, `WordWindowsFaces.swift`,
   `WindowsArabicAdvances*.swift`, the `*ShapedWords.swift` tables,
   `CambriaMath*.swift`. The numbers come from measurements made on a
   Windows machine and from Word's own prints. So a line breaks where
   Word breaks it even though another face draws the glyphs.
3. **Installed fonts when present.** On a desktop the default is to use
   the machine's own fonts where the file's face is installed, with
   File › Options › Fonts to switch to the bundled set
   (`OFFICE_FONT_SOURCE=local|bundled`). The web build is always bundled.
   The tests always run bundled, so scores do not depend on a machine.

### 2.8 The interface

- **Ribbon.** `Ribbon.swift` defines 26 tabs across the three editors,
  with `Slides/SlidesRibbon.swift`, `Sheets/SheetsRibbon.swift`,
  `WriterDrawRibbon.swift` and `OfficeChrome.swift`. `RibbonFit.swift`
  folds groups into smaller forms as the window narrows.
- **KeyTips.** Pressing Alt shows a letter on every command, as in
  Office. The logic is in the framework, not the app
  (`sdk/Sources/Flutter/Widgets/KeyTipLayer.swift`, 174 lines, and
  `KeyboardTraversal.swift`), and derives letters from the controls'
  labels. `Ribbon.swift` wraps the ribbon in it.
- **Dialogs.** One shared frame, `Dialogs/DialogShell.swift`, used 100
  times across 83 files. On a touch screen a dialog becomes a bottom
  sheet (`docs/plans/office-ui-gaps.md`).
- **File panels.** On desktop the app uses its own in-app file panel
  (`FluentFilePanel.swift`), not the system dialog. On iPad it uses the
  system document browser, and in the browser the browser's picker.
- **Draw and ink.** Writer: `WriterInk.swift` and
  `RichDocumentController+Ink.swift`; strokes are saved as InkML in
  `word/ink` with a VML fallback. Slides: `DrawInk.swift`,
  `InkStrokes.swift`. Word has not yet been shown opening a file written
  this way (`docs/plans/office-ui-gaps.md`, W-DR-1, 2026-11-30).
- **Equations.** `WriterMath.swift` lays out Office's equation markup;
  `WordLinearMath.swift` turns typed linear maths into it.
- **PDF and printing.** `PdfExport.swift` records each page as a picture
  through the same painter as the screen, and the engine's PDF backend
  writes it with subsetted fonts. `PdfMarkup.swift` adds comment and
  tracked-change balloons. Decks go through `Slides/SlidesExport.swift`
  and workbooks through `Sheets/SheetPrint.swift`.
- **Command line.** `main.swift` (1,419 lines) runs the same code with no
  window. The public modes are `--convert`, `--deck-pdf`, `--sheet-pdf`,
  `--xlsx-check`, the `--site-*` commands, `--help` and `--version`.
  About 45 flags exist in all; the rest are lab and benchmark modes
  (`--layout`, `--page-json`, `--read-bench`, `--trace-rules` and
  others). Every gate and sweep in section 3 runs through these.

### 2.9 Platform hosts

One line in `main.swift` picks the host; the app starts through
`runStarlingApp` (`sdk/Sources/Flutter/Platform/StarlingAppHost.swift`).

| Platform | Host (in `sdk/Sources`) | Size | Build | Notes |
|---|---|---|---|---|
| macOS | `FlutterCocoa` | 5 Swift files, 542 lines, plus 371 lines of Objective-C | `build/macos-app.sh OfficeApp --zip` | A Flutter view in an NSWindow; system pasteboard; the system print panel; Finder open requests |
| Windows | `FlutterWin32` | 20 Swift files, 4,427 lines | `sdk/tools/build-windows.ps1`, `stage-windows.ps1 -Zip` | The engine's Windows embedder; 16 MB stack; no print hook yet |
| Linux | `FlutterGTK` | 3 Swift files, 288 lines, plus 527 lines of C | `STARLING_APP_GTK=1 swift build`, `build/package-office-gtk.sh` | A Flutter view in a GtkWindow; GTK clipboard |
| iPad | `FlutterUIKit` and the app's `OfficeUIKit` | 6 files, 970 lines; 5 files, 1,292 lines | `build/ios-app.sh OfficeApp` | Document browser, system print sheet, software keyboard, several windows |
| Web | `FlutterWeb`, `FlutterSwiftBridgeWeb`, `CSkwasm`, `sdk/web/host` | 1,383 + 6,042 + 1,028 lines, and 2,377 lines of JavaScript | `build/web-app.sh OfficeApp` | See below |

Office is not part of the Starling desktop image: it has no entry in
`registry/catalog.d`, and it ships as its own packages.

**The web build** (`docs/plans/wasm.md`, `docs/plans/wasm-size.md`).
The Swift code compiles to WebAssembly with swift.org's wasm SDK. The
renderer is skwasm, Flutter's own WebAssembly build of Skia, compiled
with Emscripten. The two are separate modules joined by JavaScript, and
the functions the app uses bind straight to skwasm's exports.

- skwasm runs single-threaded.
- There is no C++ interop on this target, so the bridge is a second,
  Swift implementation of the same interface (`FlutterSwiftBridgeWeb`).
- Legacy Foundation, CoreFoundation and ICU are kept off the link. That
  took the framework from 60 MB to 11.6 MB. It is also why shared code
  may not call the Foundation string methods that would pull them back
  in; a violation compiles on Linux and fails only at the web link.
- skwasm has no ICU, so line, word and grapheme breaks come from the
  browser (`Intl.Segmenter` and its V8 counterpart).
- `Int` is 32 bits on this target, so colours are built in wider types.
- Size: the 0.5.0 app is 60.07 MB of WebAssembly (13.3 MB with Brotli),
  against a ceiling of 66 MB set in `build/web-app.sh` (`5de862884`).
  The October build was 5.4 MB with Brotli. Fonts load per family, on
  demand.
- Not in the browser yet (`docs/plans/web-parity.md`): composed input and
  touch keyboards, an accessibility tree, AutoSave and recovery copies,
  Save As by path, creating and publishing sites.

### 2.10 Packaging

The version comes from one file, `build/office-version`.

| Package | Script | Result |
|---|---|---|
| Debian and Ubuntu | `build/package-office-gtk.sh` | `starling-office_<ver>_amd64.deb` |
| Flatpak | `build/package-office-flatpak.sh` | `build.starling.Office`, a single file on the GNOME 49 runtime, with its own git |
| macOS | `build/macos-app.sh OfficeApp --zip` | `Starling Office.app` in a zip, Apple silicon |
| Windows | `sdk/tools/stage-windows.ps1 -Zip` | a portable zip that unpacks into one folder |
| Web | `build/web-app.sh`, `build/web-deploy.sh` | static files on GitHub Pages |

There is no rpm, AppImage, Windows installer or Mac disk image. Section
5.1 gives the 0.5.0 sizes.

### 2.11 Sites and git

**Publish site** (`apps/OfficeApp/Sources/OfficeApp/Site/`, 32 files,
6,131 lines; plan in `docs/plans/site.md`). A site is a git repository
holding `site.json` and `pages/*.json`. Pages are written in Writer.
Building the site produces a static folder: for every route a small page
that starts the Office web build as a reader, plus a search index, a
sitemap and PDF and DOCX exports. That is why every 0.5.0 package carries
the web build beside the executable.

Publishing uses the system's `git` (`SiteGitTool.swift`,
`SiteGitUpload.swift`). It stages and commits only the site's own paths,
pushes with an explicit refspec and never force-pushes. The supported
host is GitHub Pages, with custom domains. Creating the remote
repository, credentials and switching Pages on are still done by hand.
The command line has the same steps: `--site-create`, `--site-build`,
`--site-publish`.

`Wiki/` (4 files) is a separate client for the documentation wiki of
`docs/plans/wiki.md`, which stores pages in the editor's own model.

---

## 3. How it is tested, and how we know

### 3.1 The loop

```
   corpus file ──► Office on Windows prints it ──► reference PDF  ─┐
        │                                                          ├─► scorer ─► score per document
        └────────► OfficeApp --convert (headless) ─► our PDF      ─┘
                                                                        │
     lowest score, first differing line ◄───────────────────────────────┘
        │
        ▼
     lab file (10 lines, one variable) ──► Office prints it ──► the rule ──► code
        │
        ▼
     pull request ─► render gate (no document may drop) ─► main ─► hourly sweep of every set
```

### 3.2 Corpora and their curation

The documents and the reference prints are **not in git** (since
2026-11-07). They live in a cache on the build machines, and
`test/tools/corpus-cache.sh restore` puts them into a checkout and checks
each file's SHA-256. Git holds the manifests, licences and score files.

**Writer** (`test/corpus/docx/*/README.md`, manifests):

| Set | Documents | Source |
|---|---|---|
| `756` | 775 (756 with a print) | 645 Chinese government documents from a public docx corpus (ODC-BY), drawn as 30 seeded random samples, plus Apache POI's test documents |
| `lo` | 608 (593 with a print) | LibreOffice core's own Writer test documents (MPL 2.0) |
| `xa`, `xb`, `xd` | 109, 188, 119 | later batches; `xb` covers right-to-left, Indic, Japanese, Korean and Greek |
| `xs` | 130 | two documents per language for 65 languages |
| `dx2` | 1,798 printed | about 30 per language, 65 languages |
| `sa1`, `sa2` | 159, 128 | Spanish and Portuguese documents from South America |

The status report scored 3,980 of them in 9 sets; Word's prints of those
hold 821,584 lines.

**Slides** (`test/corpus/pptx/README.md`): 561 decks from Apache POI and
from LibreOffice's Impress and `oox` tests, 559 with a PowerPoint print;
further Chinese and CJK folders hold several hundred more.
**Sheets** (`test/corpus/xlsx/README.md`): 810 workbooks from POI (352)
and from LibreOffice's Calc (303) and chart (155) tests; a second set
adds about 580.

**Curation** (`docs/plans/word-corpus-curation.md`,
`docs/plans/word-corpus-dedupe.md`, 2026-11-07). A document earns its
place by what it exercises. Each one gets three fingerprints: its
structure, its text, and the layout rules it reaches. A document is kept
unless one already kept covers all of its tokens, and every token keeps
at least two witnesses. Of 1,349 documents examined, 198 were approved to
drop. The check on that decision was a replay of history: all 222 past
score movements would still have been seen without the dropped
documents. `docs/plans/slides-corpus.md` (2026-11-21) applies the same
method to decks. No curation plan was found for Sheets.

**The held-out set.** A separate Word set is kept off the development
machines and out of git, and only the coordinator runs it. It exists
because the evaluation sets were used to find the rules, so a score on
them says less about unseen files. Its results are not in this document.

### 3.3 The oracles

- **Word for Windows.** Scripts drive Word over COM on a Windows machine,
  read-only, with a fresh Word per batch and hang detection
  (`test/docx-word-pdf.ps1`, `test/docx-word-win-reprint.py`). The prints
  are tied to one Office build so that a Word update cannot move the
  target unnoticed.
- **Word for Mac 16.113.** The first reference set (October 2026), driven
  by AppleScript. It is retired to the archive; the `mac` layout mode
  still reproduces it.
- **PowerPoint for Windows** printed the deck set on 2026-10-31
  (`test/pptx-powerpoint-pdf.ps1`); **Excel for Windows** printed the
  current workbook set on 2026-11-22 through Microsoft Print to PDF
  (755 PDFs).
- **Lab documents.** Generator scripts under `test/lab/*/mk.py` build
  small documents that vary one thing. Word prints them and the widths
  are read off the PDF. A gap gets at most two lab rounds before it is
  written up and handed on.
- **Excel's cached values.** A workbook stores the last value Excel
  computed for each formula. `OfficeApp --xlsx-check` recalculates and
  compares. Over POI's 352 workbooks the differences went from 641 in 20
  files to 40 in 4 files (`docs/plans/sheets.md`, 2026-10-07).
  `SheetsOracleTests.swift` (18 tests) holds Excel's results as fixed
  expectations.

### 3.4 Scoring

**Line match** (`test/docx-line-match.py`, rule v2). The scorer reads the
glyphs of both PDFs and builds lines from glyphs on one baseline. A line
of Word's is matched when ours has a line on the same page, within 3 pt
of its height, that starts or ends with the same four characters. A
document's score is the share of Word's lines that are matched. It
answers "is this text where Word put it", and it is not pixel identity.

**Visual** (`test/docx-visual.py`). Pages are rendered at 96 dpi in grey.
A pixel differs when it is more than 40 levels off and no matching pixel
is within 2 px. A document is ranked by its worst page, and a page one
side lacks counts as wholly different.

**Combined** (`test/tools/docx-combine.py`). The line score, except where
Word's print has no text lines (a scanned page, a drawing). Then the
visual score is used: 100 at 1% of pixels or less, falling to 0 at 10%.

**Slides** use the same rules (`test/pptx-app-render.sh`,
`test/tools/pptx-combine.py`), plus a list of decks that match
PowerPoint's print exactly and must stay exact
(`test/corpus/pptx/matched-win.txt`, 113 decks, up from 96 on
2026-10-31). **Sheets** are scored on both pixels and lines
(`test/tools/sheets-sweep.py`).

Tools for reading a difference: `test/tools/pdf-probe.py` looks inside
one PDF; `test/tools/wordcmp.py` aligns our lines with Word's by text.

What keeps the scoring honest, beyond the rules of section 1.3: the same
scorer scores every run (an old scorer once invented a drop on a vertical
document); a text-layer gain is accepted only after looking at the
visible page; and both sides of any before-and-after comparison use the
same build, engine and fonts.

### 3.5 Save-loss sweeps

`test/tools/edit-loss-sweep.sh` opens every corpus file in the editor's
model and saves it twice, once with no edit and once after one small
edit. It then lists the XML element and attribute names the original has
and the saved file lacks. Results are in section 5.3. It began with
`.docx` and `.xlsx`; `.pptx` was added on 2026-11-27, after the status
report, and no full `.pptx` figure is recorded yet.

Two older checks remain: the round-trip scripts (`test/docx-corpus.py`,
`test/pptx-corpus.py`, `test/xlsx-corpus.py`), and having Office print
both the original and our saved copy, where the expected difference is
zero (`roundtrip.tsv`, 2026-10-12: 176 of 179 documents within 1%).
Files saved by the editor are also opened in Word, PowerPoint and Excel
on the Windows machine; `DocxSaveOpensInWordTests.swift` (15 tests) holds
the saves Word once refused.

### 3.6 Unit tests and the unit-test rule

`apps/OfficeApp/Tests/OfficeAppTests` holds 537 files, 80,970 lines and
3,621 test functions (counted for this document). They cover the models,
the controllers, each format part by part, the formula engine against
Excel's values, undo, and the interface through the headless widget
driver. The count over time:

| Date | Tests run | Source |
|---|---|---|
| 2026-10-13 | 333 | `docs/plans/office-overview.md` |
| 2026-11-14 | 655 | `docs/reports/office-status-2026-11.md` |
| 2026-11-25 | 1,923 | same |
| 2026-11-29, the release tip | 3,487, 67 skipped, 0 failures | board, amd-8's round |

**The rule.** A change that touches code with unit tests runs those
tests before it lands, through one script that runs them exactly as the
hourly round does. The round runs the whole suite and reverts a change
that turns a test red. An oracle test holds Office's own output, so when
one fails the change is presumed wrong, not the test.

### 3.7 The landing process

1. **Pull request.** Every change is a pull request with a `PATH:` line
   saying which road it takes: `PATH: fidelity` for readers, writers and
   layout, `PATH: ui` for the editing interface.
2. **Render gate** (`.github/workflows/render-gate.yml`,
   `test/tools/render-gate.sh`), for fidelity changes. A runner builds
   the change and renders the documents named in its commits plus a
   sample of about 80. Any document whose line score drops fails the
   gate, unless the drop was approved by full document id. The gate also
   has a Slides step, a Sheets step, and a determinism step
   (`test/sheet-pdf-determinism.sh`: three workbooks, three fresh
   processes, identical bytes).
3. **Interface changes** land through a script that squashes, rebases,
   runs the full unit suite in eight shards and pushes under a lock.
4. **Hourly rounds.** One machine sweeps every set on main, runs the unit
   tests and the web link, and bisects any drop to the pull request that
   caused it. The author fixes forward. About 502 rounds had run by
   2026-11-21.
5. **Wide A/B.** A script outside git renders a base commit and a head
   commit over every full set and fails on any drop. It is optional for
   most changes and required for font-choice changes, which must also
   pass a four-language comparison (Korean, Japanese, Hindi, Bengali).
6. **Other standing gates.** `test/lint.py`; the web link check
   (`test/tools/web-link-check.sh`); layout parity between the native and
   browser builds (62 checks passed at the release tip).

### 3.8 Clean-machine release checks

A release is installed on a fresh virtual machine per platform, restored
from a clean snapshot, exactly as the release notes tell a user to
install it. For 0.5.0 the round ran on macOS 26.6.2, Windows 11 Pro 26H2,
Ubuntu 26.04.1 and Fedora 45. It found and fixed about ten bugs before
publication, none of which the corpus sweeps could have seen: Finder not
opening files, one shared dock icon for three apps, a crash with no
display, Sites failing as a normal user on the `.deb`. The per-platform
results and what the round did not cover are in
`docs/releases/office-0.5.0.md` and summarised in section 5.1.

### 3.9 What the testing does not tell us

- The scores are on evaluation sets that were used to develop the rules.
- No total exists of saved files that open in Office with no repair
  prompt.
- The clean-machine round did not edit, save or print inside the window,
  ran on software rendering only, and did not go through a real browser
  download.
- macOS against Linux has not been scored at one commit.
- The iPad audit ran in a simulator, not on a device.

---

## 4. Comparison with open-source suites

### 4.1 The suites

**LibreOffice.** The descendant of StarOffice (1985), opened by Sun as
OpenOffice.org in 2000 and forked as LibreOffice under The Document
Foundation in September 2010
([Wikipedia](https://en.wikipedia.org/wiki/LibreOffice)). The current
release is 26.8, of 26 August 2026
([announcement](https://blog.documentfoundation.org/blog/2026/08/26/libreoffice-26-8/)).
It is C++, organised in about 200 modules: `vcl` is its own widget
toolkit and rendering layer, `sw` is Writer, `sc` Calc, `sd` Impress and
Draw, `cppu` the runtime of UNO, its component model
([core repository](https://github.com/LibreOffice/core),
[module docs](https://docs.libreoffice.org/)). Its native format is
OpenDocument ("LibreOffice uses the Open Document Format as its native
format", the 26.8 announcement); Office files go through import and
export filters into LibreOffice's own document model, which its own
layout engine then sets. Licence: MPL 2.0
([licences](https://www.libreoffice.org/about-us/licenses/)).

**Collabora Online.** LibreOffice's core run on a server. The document
stays on the server, which renders it to image tiles; a browser client
written in JavaScript and TypeScript shows the tiles and sends edits
back. Several people can edit at once, and it plugs into Nextcloud,
ownCloud and others
([Wikipedia](https://en.wikipedia.org/wiki/Collabora_Online)). Licence:
MPL 2.0. Collabora also ships desktop and mobile apps
([release notes](https://www.collaboraonline.com/collabora-office-26-04-release-notes/)).

**ONLYOFFICE.** Editors written in JavaScript that paint every pixel on
an HTML canvas, with a C++ core for conversion; the repositories are
`sdkjs`, `web-apps`, `core` and `server`
([DocumentServer](https://github.com/ONLYOFFICE/DocumentServer)). Its
working format is Office's own: "The basic type of formats used in
ONLYOFFICE Docs is OOXML"
([ONLYOFFICE blog, 2026-06-24](https://onlyoffice.com/blog/2026/06/the-first-doc-editor)).
The desktop editors wrap the same editors in the Chromium Embedded
Framework ([Wikipedia](https://en.wikipedia.org/wiki/OnlyOffice)).
Licence: AGPL v3 for the community edition, with commercial editions.
Current release: Docs 10.0, 10 October 2026
([announcement](https://www.onlyoffice.com/blog/2026/10/onlyoffice-docs-10)).

**Calligra.** KDE's suite, split from KOffice in 2010: Words, Sheets,
Stage and Karbon, in C++ on Qt 6 and KDE Frameworks 6, with OpenDocument
as its format ([Wikipedia](https://en.wikipedia.org/wiki/Calligra),
[KDE apps](https://apps.kde.org/calligra/)). Licence: GPL 2.0 or later.
Words imports `.docx` but, per KDE's bug tracker, does not save it
([bug 298115](https://bugs.kde.org/show_bug.cgi?id=298115); current
state not confirmed).

**AbiWord.** A small GTK word processor, GPL. Windows development
stopped for lack of maintainers and the native Mac version dates from
2005 ([Wikipedia](https://en.wikipedia.org/wiki/AbiWord)).

**Gnumeric.** GNOME's spreadsheet, GPL, still released (1.12.62,
September 2026,
[project page](https://gnome.pages.gitlab.gnome.org/gnumeric-web/)). It
is known for numerical accuracy: the project cites researchers'
findings, and a 2011 study in The American Statistician is reported to
have ranked it the most reliable of six packages on NIST's datasets.

### 4.2 Goals

| | Aim |
|---|---|
| Starling Office | Reproduce Microsoft Office's page for the files people already have, and save them back unchanged; one program on desktop, tablet and web |
| LibreOffice | A complete, free office suite with its own open format; Office files are an interchange format |
| Collabora Online | LibreOffice's capabilities as a shared, self-hosted web service |
| ONLYOFFICE | Office-format editing in the browser with co-editing, sold to organisations and integrators |
| Calligra | An office suite for the KDE desktop |
| AbiWord, Gnumeric | A light word processor; an accurate spreadsheet |

The difference that matters for everything below: Starling treats
Office's layout as the definition of correct. LibreOffice lays a document
out by its own model, in which Office's result is one of several
acceptable ones. That is a reasonable position for a suite with its own
format, and it is the main reason for the fidelity numbers in 4.5.

### 4.3 Architecture

| | Language and UI | Document model | Layout | Office formats |
|---|---|---|---|---|
| Starling Office | Swift; Flutter framework port; Flutter engine core | One model per kind, shaped after OOXML, with unmodelled XML kept | Its own, built to Word's, PowerPoint's and Excel's arithmetic, with measured Microsoft font metrics | Native: read, patched in place on save |
| LibreOffice | C++; VCL toolkit; UNO components | Its own, shaped after ODF | Its own | Import and export filters |
| Collabora Online | LibreOffice core on a server; JS/TS client showing tiles | LibreOffice's | LibreOffice's | LibreOffice's filters |
| ONLYOFFICE | JavaScript on canvas; C++ converters | OOXML-shaped | Its own, in JavaScript | Native |
| Calligra | C++; Qt and KDE Frameworks | ODF-shaped | Its own | Import filters |

Starling and ONLYOFFICE made the same first choice (Office's formats as
the native model) and differ in the second: ONLYOFFICE runs in a
JavaScript engine everywhere, including a bundled browser on the
desktop, while Starling compiles to native code on each platform and to
WebAssembly for the browser. Collabora Online is the opposite design to
Starling's web build: it renders on a server and needs one; Starling's
runs wholly in the tab and needs none, but offers no co-editing.

### 4.4 Platforms

| | Windows | macOS | Linux | iPad / iOS | Android | Browser |
|---|---|---|---|---|---|---|
| Starling Office 0.5.0 | zip, x86-64 | zip, Apple silicon | `.deb`, Flatpak, x86-64 | builds and runs; not in a store, audited in a simulator | no | yes, client-side |
| LibreOffice | yes, x86-64 and ARM64 | yes, both | yes, both | not as LibreOffice (the core lists iOS for LibreOfficeKit only) | a viewer | an experimental WebAssembly build, Writer only |
| Collabora | yes | yes | yes | yes | yes | yes, server-side |
| ONLYOFFICE | yes | yes | yes | yes | yes | yes |
| Calligra | limited | limited | yes | no | no | no |

Sources: the
[LibreOffice download page](https://www.libreoffice.org/download/download-libreoffice/),
[system requirements](https://www.libreoffice.org/get-help/system-requirements/),
the [core README](https://github.com/LibreOffice/core) and its
[WebAssembly notes](https://github.com/LibreOffice/core/blob/master/static/README.wasm.md);
the Collabora and ONLYOFFICE pages above; KDE's page for Calligra.

Starling lacks ARM builds for Windows and Linux, an Intel Mac build, an
Android build, and store distribution anywhere.

### 4.5 File fidelity: what we measured

All numbers here are from `docs/reports/office-status-2026-11.md`
(measured 2026-11-26 at main `d10a5afda`). Both suites ran on the same
Linux machine, with the same open fonts and no Microsoft fonts, over the
same files, scored by the same scorer against the same Office prints.
LibreOffice was 26.2.7.3 from Ubuntu's packages, run headless.

| | Files | Starling | LibreOffice 26.2 |
|---|---|---|---|
| Writer: combined score, mean per document | 3,980 | 93.9 | 48.6 |
| Writer: documents at 95 or more | 3,980 | 3,354 | 1,232 |
| Writer, Latin text with replaceable fonts only | 811 | 97.6 | 75.6 |
| Writer, on LibreOffice's own test documents (`lo`) | 593 | 99.1 | 73.0 |
| Slides: combined score, mean per deck | 552 | 98.1 | 77.8 |
| Sheets: lines in Excel's place, mean per book | 682 | 94.6% | 62.7% |
| Sheets: pixels differing from Excel's print | 710 | 0.64% | 4.41% |

Reading it fairly:

- **The scorer rewards Office's page, by design.** LibreOffice does not
  aim at that, so these numbers are not a judgment of LibreOffice as a
  suite. They measure what rendering by one's own model costs when the
  reader expects Office's page.
- **Fonts explain part of the gap, not all.** Starling carries Microsoft
  font metrics and LibreOffice substitutes a font. On the 811 documents
  where that does not matter, the gap is still 22 points, and
  LibreOffice's largest miss there is vertical placement.
- **LibreOffice with Microsoft's fonts installed would score higher**,
  most of all on East Asian documents. That was not measured, because
  this project does not use those font files.
- **LibreOffice is closer than Starling on 95 documents**, and about as
  close on rotated and flipped shapes, connectors, groups, custom
  geometry, conditional formats and outline grouping.
- **These are development sets.** Starling's rules were found on them;
  LibreOffice's were not.

**Not measured by us:** ONLYOFFICE, Collabora Online, Calligra, AbiWord
and Gnumeric on any of these sets; any suite's save loss other than our
own; any suite on the held-out set.

For reference, one outside measurement exists: a benchmark published by
the Oxi renderer project (a competing renderer, so not neutral) compared
50 English `.docx` files with Word by image similarity and reported
ONLYOFFICE 10.0.0 at 0.921 and LibreOffice 26.8.2.2 at 0.889
([Oxi](https://oxi-dd65f4.gitlab.io/), 2026-11-03). It uses another
metric and other files, so it cannot be set beside our numbers. No
peer-reviewed comparison was found.

### 4.6 Performance and size

**Performance against the other suites was not measured.** Our own
figures are in sections 2.4 and 2.6. LibreOffice took more than 300 s on
5 of 3,980 documents and on 4 of 755 workbooks in the comparison run,
and Starling on none; that is the only timing fact the comparison
recorded, and it is not a benchmark.

Size:

| | Code | Download | Installed |
|---|---|---|---|
| Starling Office 0.5.0 | 423,404 lines of Swift in the app, 225,250 in the framework (section 2.2); engine not counted | 326 MB to 462 MB per platform (section 5.1) | not measured |
| LibreOffice 26.8 | about 10.2 million lines of code (OpenHub, seen as a search snippet; date not shown) | 359 MB Windows installer ([download server](https://download.documentfoundation.org/libreoffice/stable/26.8.3/win/x86_64/)) | up to 1.5 GB on Windows ([system requirements](https://www.libreoffice.org/get-help/system-requirements/)) |

Starling's download is as large as LibreOffice's, for a fraction of the
features. The reason is known: each package holds the fonts twice, once
for the app and once inside the web build that Publish site needs. In
October, before that, the same packages were 28 to 65 MB
(`dist/README.md`, 0.1.0). Removing the second copy is a named follow-up
(section 5.4).

### 4.7 Licence, maturity and breadth

| | Licence | First release | Scale |
|---|---|---|---|
| Starling Office | Apache 2.0 (`LICENSE`) | 0.1.0 on 2026-10-14 | about nine weeks of public releases |
| LibreOffice | MPL 2.0 | 2011, on code from 1985 | 522,557 commits on master (repository, seen 2026-12-01); 206 contributors to 26.8 |
| Collabora Online | MPL 2.0 | 2016 (general knowledge) | LibreOffice's core plus its own |
| ONLYOFFICE | AGPL v3 | public since 2012 | 48,523 commits in `sdkjs` alone |
| Calligra | GPL 2.0+ | 2012 | not found |

### 4.8 Where the others are far ahead

Plainly, on everything except "is this Office's page":

1. **Maturity.** LibreOffice has decades of use by millions of people,
   on real printers, real GPUs, real input methods and real assistive
   technology. Starling Office is weeks old as a public program, and its
   release round did not even edit a document inside the window on the
   test machines.
2. **Breadth.** LibreOffice has macros in Basic, Python, Java and C++,
   an extension system, a database front end, a drawing program, mail
   merge, a formula editor, and on the order of 500 Calc functions (a
   Google Season of Docs project page says "+500"; no official count was
   found) against Starling's 244. Starling has no scripting at all.
3. **Formats.** LibreOffice reads and writes OpenDocument and a long
   list of legacy and foreign formats. Starling reads Office's formats,
   their legacy binary forms, RTF, Markdown, HTML and CSV, and nothing
   of OpenDocument.
4. **Co-editing.** Collabora Online and ONLYOFFICE let several people
   edit one document at once and integrate with file-sharing systems.
   Starling has none of it and does not plan it for the suite itself.
5. **Languages and writing systems.** LibreOffice ships in well over a
   hundred interface languages and has long-standing right-to-left and
   complex-script support. Starling's interface is English only (the
   app has no translation layer), and
   right-to-left text is its weakest measured area (section 5.2).
6. **Accessibility.** LibreOffice works with the platform screen readers
   on all three desktops. Starling has accessible names and focus
   handling in its framework, but platform proof is still listed as
   needed, and the web build has no accessibility tree.
7. **Platform integration and distribution.** Signed installers, file
   associations, store packages, ARM builds, native file dialogs,
   printing on Windows. Starling's Windows build is an unsigned portable
   zip with no print hook, and its Mac build is not notarized.
8. **Numerical trust.** Gnumeric and LibreOffice Calc have been examined
   by outside researchers. Starling's formula engine is checked against
   Excel's cached values in test workbooks and nothing more.
9. **Community and governance.** LibreOffice has a foundation, a public
   bug tracker with history, and hundreds of contributors. Starling
   Office has one small team.

Where Starling is ahead is narrow and specific: the measured closeness to
Office's own page with no Microsoft fonts installed; one codebase that
runs natively on a tablet and client-side in a browser; and a save that
patches the original file instead of converting through another model.

### 4.9 Sources for this section

Read on the page on 2026-12-01: the LibreOffice Wikipedia article, the
26.8 announcement, the download page, the licence page, the system
requirements page, the core repository and its WebAssembly notes, the
download server listing; the Collabora Online Wikipedia article and
Collabora's release notes; the ONLYOFFICE repositories, the two
ONLYOFFICE blog posts and its Wikipedia article; the Calligra Wikipedia
article and KDE's app page; the AbiWord Wikipedia article; the Gnumeric
project page; the Oxi page.

Seen only as a search-result snippet (the page refused an automated
read): OpenHub's line count for LibreOffice; the Season of Docs page with
"+500" functions; the KDE bug on `.docx` export; the 2011 study on
Gnumeric's accuracy.

From general knowledge, not checked against a page: that VCL has GTK, Qt,
Windows and macOS back ends; that LibreOffice includes Base, Draw, Math
and mail merge; the number of LibreOffice interface languages; that
ONLYOFFICE offers real-time co-editing; LibreOffice's screen-reader
support.

---

## 5. Where it stands and what is next

### 5.1 The 0.5.0 release

Published 2026-12-01 00:02 UTC as
[`office-v0.5.0`](https://github.com/starling-build/starling/releases/tag/office-v0.5.0),
from the branch `release-office-0.5.0` (tip `bebe0bc5b`). It follows
0.1.0 of 2026-10-14. The full record, with checksums and the per-platform
checks, is `docs/releases/office-0.5.0.md`.

| Package | Size |
|---|---|
| `starling-office-0.5.0-macos-arm64.zip` | 411,282,105 bytes |
| `starling-office-0.5.0-windows-x86_64.zip` | 461,994,640 bytes |
| `starling-office_0.5.0_amd64.deb` | 412,269,186 bytes |
| `starling-office_0.5.0_x86_64.flatpak` | 326,323,136 bytes |
| Web: office, writer, slides and sheets `.starling.build` | 60.07 MB of WebAssembly, 13.3 MB with Brotli |

What 0.5.0 added over 0.1.0, from the release notes: in Writer, styles
and the Design tab, the navigation pane, comments and restricted
editing, form fields, drop caps, right-to-left paragraphs, equations,
WordArt and SmartArt, and much faster typing in long documents and large
tables; in Slides, the shape gallery and effects, picture tools,
SmartArt and chart editing, animations and transitions, audio and video,
master view, a slide show with pen and laser, and handout printing; in
Sheets, threaded comments, PivotTables, slicers, sparklines, table
filters, rich text in cells, Auto Fill and Flash Fill; everywhere,
KeyTips and Publish site.

At the release tip: 3,487 unit tests with 0 failures, and 62
native-against-browser layout checks passed.

The clean-machine round (section 3.8) passed on macOS 26.6.2, Windows 11
Pro 26H2, Ubuntu 26.04.1 and Fedora 45: install as the notes say,
`--version`, `--help`, four conversions, opening each kind of file in the
right editor, the update check, and Publish site.

### 5.2 Fidelity today

From `docs/reports/office-status-2026-11.md` (2026-11-26):

- Writer: 93.9 mean over 3,980 documents; 3,354 at 95 or more; 91.5% of
  Word's 821,584 lines in the same place. By set, from 99.5 (`756`) down
  to 85.2 (`xd`).
- Slides: 97.54 combined mean over 555 decks; 113 decks match
  PowerPoint's print exactly.
- Sheets: 94.6% of lines over 691 workbooks; 0.68% of pixels differing;
  all 719 printed workbooks have Excel's page count.
- Browser against native: pixel-identical on 11 of 30 Writer files, 16 of
  20 decks and 18 of 20 workbooks (audit of 2026-11-25).

The weakest measured areas in Writer, by document property:

| Property | Documents | Mean |
|---|---|---|
| Arabic script | 171 | 69.4 |
| Thai script | 56 | 70.4 |
| Hebrew script | 56 | 71.8 |
| Right-to-left paragraphs | 256 | 73.0 |
| Equations | 48 | 86.7 |
| Endnotes | 156 | 87.1 |
| Footnotes | 327 | 89.2 |

Every other measured property is at 90 or above.

### 5.3 Known limits

**Saving.** From the save-loss sweep of 2026-11-26
(`docs/reports/office-status-2026-11.md`, section 3.4): a save with no
edit still drops things. In Writer the most common loss is bookmarks, in
554 of 775 files (dropping Word's `_GoBack` and duplicate names is
intended; the rest is not). In Sheets it is the calculation chain, in 178
of 810 files, which Excel rebuilds by itself. Eight documents and 13
workbooks could not be read or saved at all. An edit loses a little more
around the edited text: bold-off marks in 39 files, colour in 27. The
list of lost names is cut at 400 for both formats, so the tail is not
counted. Slides had no sweep at that date.

**Layout.** Right-to-left justified lines come out 9.5 to 56.3 pt too
wide. Kashida justification is not done. Vertical Japanese pages with
floating boxes paint some lines twice. Some autofit tables and some
floating shapes land elsewhere. Thai decks average 52.4 over 12 decks.
Treemap and box-and-whisker charts are not drawn. Some Sheets row
heights are off by a fraction of a point (Verdana 10: Excel 12.6 pt,
ours 12.96), which moves page breaks.

**Editing** (`docs/plans/office-ui-gaps.md`, as updated to 2026-11-30).
Partly done in Writer: page setup (no gutter, mirror margins or book
fold), floating and nested tables (wrap on one side only), footnotes,
comments (balloons and the Reviewing Pane are left). Text effects are
listed as missing. Ink written by Writer has not been shown opening in
Word.

**Platforms.**

- The Mac build is not notarized and the Windows build is unsigned;
  both warn on first run.
- Windows: nothing is installed or registered, so double-clicking a file
  does not find the app; there is no print hook.
- Linux: GNOME on Wayland was not checked for the dock-icon fix.
- iPad: not in a store; touch gestures, a hardware keyboard and an
  external display have not been tested on a real device.
- Web: no composed input, no AutoSave or recovery, no Save As by path,
  no site publishing, no accessibility tree; Chinese documents can draw
  in another face than native.
- Packages are 326 to 462 MB because the fonts ship twice.
- Publish site needs git, and the first setup on GitHub is manual.

**Not present at all.** Macros and scripting, co-editing, mail merge
runs, OpenDocument, a database, an interface in other languages.

### 5.4 What is next

Named follow-ups for 0.5.1, each from a board entry or commit:

1. **Ship the fonts once.** Let the site builder take fonts from the
   native bundle, or copy only the faces a site uses. This would return
   the packages toward their October size
   (`docs/plans/board/20261130-012229-amd-8.md`).
2. **Shrink the web build.** An 8.8 MB width table for Sheets is to be
   packed or loaded on demand (`5de862884`). Loading fonts by script is
   designed but not built (`docs/plans/web-lazy-fonts.md`).
3. **Fix the web link** broken by Writer's Draw tab on 2026-12-01
   (`docs/plans/board/20261201-011446-amd-10.md`).
4. **Retest on real hardware:** GNOME on Wayland, a real GPU, a real
   browser download on Windows, and editing, saving and printing inside
   the window on each platform.

The standing work, in the order the plan documents give it:

1. **Fidelity, lowest scores first.** Right-to-left and Thai text,
   kashida, equations, footnotes and endnotes in Writer; charts and row
   heights in Sheets; Thai and the remaining chart kinds in Slides.
   One cause at a time, at most two lab rounds per gap.
2. **Save loss to zero for a plain save**, then a counted answer to "how
   many saved files open in Office with no repair prompt", and a full
   sweep for `.pptx`.
3. **The editing interface.** The remaining rows of
   `docs/plans/office-ui-gaps.md`: its phase 2 and phase 3 items, Writer
   first, then Slides, then Sheets.
4. **Typing speed in heavy documents.** The W-PERF series continues; the
   slowest corpus documents are still at 244 to 562 ms per key.
5. **Platform finish.** Signing and notarization, a Windows installer
   with file associations and printing, a phone layout for iOS, composed
   input and recovery in the browser, accessibility proof per platform.
6. **Measurements still owed** (`docs/reports/office-status-2026-11.md`,
   section 5): macOS against Linux at one commit; the legacy `.doc`,
   `.ppt` and `.xls` sets; the further language folders.

Open decisions recorded in the plans: whether to build any scripting,
and which kind (`docs/plans/office-overview.md`, item 6); and whether to
compare opening and typing times against Office and the other suites on
the same files.

---

## Appendix: where to read more

| Topic | File |
|---|---|
| The measured status and the LibreOffice comparison | `docs/reports/office-status-2026-11.md` |
| The 0.5.0 release record | `docs/releases/office-0.5.0.md` |
| Writer and the suite: history, rules, traps | `docs/plans/office.md` |
| The editor's milestones | `docs/plans/office-editor.md` |
| What each app draws but cannot edit | `docs/plans/office-ui-gaps.md` |
| Slides | `docs/plans/slides.md`, `docs/plans/slides-corpus.md` |
| Sheets | `docs/plans/sheets.md` |
| The browser build | `docs/plans/wasm.md`, `docs/plans/wasm-size.md`, `docs/plans/web-parity.md`, `docs/plans/web-lazy-fonts.md` |
| Sites and the wiki | `docs/plans/site.md`, `docs/plans/wiki.md` |
| Corpus curation | `docs/plans/word-corpus-curation.md`, `docs/plans/word-corpus-dedupe.md` |
| iPad | `docs/plans/ipad-first-week-audit.md` |
| Current work, one file per entry | `docs/plans/board/` |
| The tests | `test/README.md` |
