# Writer agent API: agents author real documents (DOCS-2)

Goal: an agent writes a Writer document (.docx) through our own model and
commands, looks at the rendered pages, and saves .docx plus PDF that Word
opens the same. Documents are first-class; Markdown is not the output.
First real use: `docs/office-suite.md` re-authored as a .docx with app
screenshots and native diagrams.

Rule for the whole design: **a command is a thin call to what the ribbon or
a dialog already calls.** No second document writer, no XML templating in
the agent layer. Paths below are under `apps/OfficeApp/Sources/`.

## 1. Operations, mapped onto existing code

All calls are on `RichDocumentController` (`OfficeText/`, "c" below) unless
a helper is named. Every one is already undoable through the controller.

| Command | Existing function it calls |
|---|---|
| `text` (insert, with optional style) | `c.insertText`, `c.insertParagraphBreak`, `c.insertLineBreak` |
| `style` (Heading 1, Caption, Normal...) | `c.setNamedStyle(id)`; `c.applyCharacterStyle(id)` |
| `format` (bold, size, colour, font) | `c.setCharFormat`, `c.toggleBold/Italic/Underline`, `c.setFontSize`, `c.setFontFamily`, `c.setTextColor` |
| `paragraph` (align, spacing, indent) | `c.setParagraphFormat`, `c.setAlignment`, `c.setParagraphSpacing`, `c.setIndents` |
| `list` | `c.setListFormat`, `c.applyListStyle`, `c.setListLevel` |
| `link` | `c.applyHyperlink(address:target:text:tip:)` |
| `picture` (PNG/JPEG file) | `c.insertImage(ImageAttachment)`; then `c.setImageSize`, `c.setImageAltText`, `c.setPictureWrap` |
| `caption` | `c.insertCaption(label:title:place:excludeLabel:chapter:)` (`+References.swift`) |
| `table` | `c.insertTable(rows:columns:fit:textWidth:)`, `c.moveToAdjacentCell`, `c.insertRow/insertColumn`, `c.mergeCells`, `c.applyTableStyle`, `c.setCellShading`, `c.setRepeatedHeaderRows` |
| `chart` (native, with data) | `WordChartInsert.insert(type, into: c)`, then `WordChartEdit.set(chart, of:in:)` for series, title, axes |
| `shape`, `textbox` | `TextBoxInsert.makeShape(preset:width:height:number:page:)` / `TextBoxInsert.make(text:)` then `c.insertImage`; `c.setShapeFill`, `c.setShapeOutline`, `c.setTextBoxText` (exactly what `Ribbon.swift:756-768` does) |
| `smartart` | `WordSmartArt.insert(layout, into: c)`, then `editSelectedSmartArt`, `setSmartArtColors/Style/Layout` (`WordSmartArt.swift`) |
| `toc` | `c.insertTableOfContents(options, width:pageOf:)`, `c.updateTableOfContents(pagesOnly:...)` |
| `fields` (page numbers, refs) | `c.insertField`, `c.updateFields(pageOf:pageCount:)`, `c.insertCrossReference` |
| `pageSetup` (size, margins, orientation) | `c.setPageSetup(new, lastSetup:paragraph:)`; `c.insertSectionBreak`, `c.insertPageBreak` |
| `headerFooter` | `c.setHeaderFooter(header:footer:)` |
| `bookmark` | `c.addBookmark(name)`, `c.goToBookmark(name)` |
| `note`, `comment` | `c.insertNote(kind)`, `c.setNoteText`; `c.addComment(text)` |
| `find` | `c.findAll(pattern)`; `c.replaceText(in:range:with:)` |
| `delete` | `c.deleteSelection`, `c.deleteHeadingSection`, `c.deleteTable` |
| `undo` / `redo` | `c.undo()`, `c.redo()` |
| `open` / `save` | `OfficeFormats.read(path)`, `OfficeFormats.write(doc, to:pageSetup:)`, `PdfExport.write(...)` (what `--convert` calls in `main.swift`) |

New model code needed (small, each with a test):

1. **Table cell addressing.** The controller works on "the cell the caret
   is in"; there is no public "go to table T, row r, column c". Add one
   function that returns the `RichPosition` of a cell's first paragraph.
2. **Picture from a file path.** Build an `ImageAttachment` from PNG/JPEG
   bytes with the size from `ImageAttachment.pngPixelSize` (the file
   panel path does this inside UI code today; lift it out).
3. **Chart data in one call.** A helper that takes categories + series and
   builds the `Chart` passed to `WordChartEdit.set`.
4. **PNG out of the page paint** (section 3).

Everything else is wiring.

## 2. Addressing

A place is never a raw paragraph index in the wire protocol: indexes shift
on every insert.

- **Paragraph id (primary).** `RichParagraph.id` is already the stable
  identity: Word's `w14:paraId`, kept across edits (a split keeps the id on
  the head, a join keeps the head's), assigned by
  `RichDocument.assignParagraphIDs`, and written back to the .docx. The
  session calls `assignParagraphIDs` on open and after each command, and
  prints ids as 8 hex digits: `"p:3F2A91C0"`.
- **Anchor forms** accepted wherever a command takes `at`:
  `{"para":"3F2A91C0"}` (start), `{"para":..., "offset":n}` (UTF-16),
  `{"para":..., "end":true}`, `{"bookmark":"name"}` (via `bookmarkEntries()`),
  `{"heading":"exact heading text"}` (via `outlineHeadings()`),
  `{"table":"<keptTable id>","row":r,"col":c}`, `"start"`, `"end"`.
  A range is `{"from":anchor,"to":anchor}`.
- **Cursor.** The session keeps the controller's own `selection`. A command
  with no `at` acts at the cursor, so "append, append, append" needs no
  addresses. A command with `at` resolves it to a `RichPosition` and calls
  `c.moveTo(_:extend:)` first.
- **Objects** (pictures, charts, shapes, SmartArt) are named by the id the
  model already uses: paragraph id plus the inline id, the pair
  `selectImage(at:)` / `selectInlineImage(in:id:)` take.
- **Every result returns the ids it made** (`{"ok":true,"para":"...","object":"..."}`)
  so the agent never has to guess. An unknown or stale id is an error
  result, never a silent fallback to the cursor.

## 3. Reading back

- **`outline`**: headings from `c.outlineHeadings()` (level, text, para id)
  plus page number per heading from the layout.
- **`dump`** (range or whole): per paragraph: id, style, first 80
  characters, list level, and the objects in it (kind, name, size).
  Tables as table id, rows x columns, cell text. Bookmarks from
  `bookmarkEntries()`, floating objects from `c.floatingObjects`.
- **`render`**: pages to PNG. `--paint-pages` in `main.swift` already lays
  the document out and paints each page through `RichLayout.paint` into a
  `NativePictureRecorder`, exactly as the window does, then throws the
  picture away. The new code keeps it: `recorder.endRecording()
  .toImageSync(width:height:)` then `toByteData(format: .png)` (the pair
  `PictureOrientation.swift:91-93` already uses), written to
  `<dir>/page-N.png`. Lift the loop out of `main.swift` into one function
  `PagePainter.png(document:setup:page:scale:)` used by both `--paint-pages
  --png <dir>` and the session. `render` takes `pages` (list or range) and
  `scale` (default 1.5), and returns the file paths and `pageCount`.
  **To verify first (task 1):** that `toImageSync` produces pixels in the
  headless process on Linux with no GPU surface. If it does not, fall back
  to `PdfExport.write` plus a PDF rasteriser for this one command, and say
  so in the result.
- **`info`**: page count, word count, page setup, styles available
  (so the agent uses real style ids).

## 4. Transport, in phases

**(a) Headless JSON-lines session.** `OfficeApp --agent [file.docx]`. One
JSON object per stdin line, one per stdout line, in order:

    {"id":1,"op":"text","text":"Starling Office","style":"Title"}
    {"id":1,"ok":true,"para":"3F2A91C0"}
    {"id":2,"op":"render","pages":[1],"dir":"/tmp/x"}
    {"id":2,"ok":true,"pageCount":1,"files":["/tmp/x/page-1.png"]}
    {"id":3,"op":"save","path":"out.docx","pdf":"out.pdf"}

The core is one type, `AgentSession` (new file `OfficeApp/AgentSession.swift`):
it owns a `RichDocumentController`, a `RichLayout` and the page setup, and
has one entry `handle(_ line: String) -> String`. `main.swift` only loops
stdin through it. Unit tests call `handle` directly, so no process and no
pipe are needed. Errors are `{"id":n,"ok":false,"error":"..."}` and never
end the session. `batch` takes a list of ops and is one undo step. Shared
code rules apply (no `.contains("literal")`, no `String(format:)`); the
stdin loop itself is native-only.

**(b) MCP server.** A small stdio wrapper (script under `test/tools/` or
`build/`) that starts `OfficeApp --agent` and exposes each op as a tool
with a JSON schema generated from one table in `AgentSession` (the same
table `--agent --help` prints). `render` returns the PNGs as image
content so Claude Code sees the pages directly. No logic lives in the
wrapper.

**(c) Inside the running app.** The same `AgentSession.handle`, bound to
the open window's `session.controller` instead of a private one, reached
over a local socket. Edits then show live and share the user's undo
stack. Needs a decision on consent and on what happens to the user's
selection; not designed here.

## 5. Screenshots of the app UI

The headless widget harness already builds the real UI with no window:
`WidgetTester(widget, size:)` (`sdk/Sources/Flutter/Testing/WidgetTester.swift`)
mounts `OfficeShell` with its ribbon, and the harness tests open dialogs
with `tap(id:)` / `tap(tip:)` (`UIShellHarnessTests`, `FontDialogHarnessTests`).
It has **no pixel output today**. Add `WidgetTester.png(scale:) -> Data`:
paint `renderView`'s layer tree into a `NativePictureRecorder` and encode
as in section 3. Then a command line entry, `OfficeApp --ui-shot <spec>
<out.png>`, where the spec names the app (Writer, Sheets, Slides), the
window size, an optional document, a list of steps (`tap id`, `tap tip`,
`type`, `press`) and an optional crop to a widget id (so "the Insert tab"
or "the Font dialog" comes out alone). The agent session gets the same as
`uishot`, so one script captures a dialog and places it in the document.
Same headless-pixels risk as section 3; task 1 settles both.

## 6. Test plan

1. **Per command, failing before:** one XCTest in a new
   `AgentSessionTests.swift` that sends the JSON line and asserts on the
   model (`session.controller.document`), not on the reply text. Written
   first and seen red.
2. **Addressing:** insert above an addressed paragraph, then address it
   again by the same id; split and join; a stale id gives an error.
3. **Save round trip:** build a document with every command, `save`,
   `OfficeFormats.read` it back, and compare `dump` output before and
   after (ids included).
4. **Clean in Word:** the same built .docx goes to the Windows print box
   through starling-bd (lab folder, PDFs back in `word-win/`). Pass =
   Word opens it with no repair prompt, and `~/bin/wordcmp` against our
   PDF matches line for line. Every XML part is first checked with a
   namespace-aware parser. This is a lab step, not a unit test; the
   docx is rebuilt by a script so it can be rerun on each new command.
5. **Render:** `render` returns one PNG per page with the page's pixel
   size, not blank (some non-white pixels), and deterministic across two
   runs.
6. **Protocol:** bad JSON, unknown op and missing field each give an error
   line and the next command still works.

## 7. First milestone (one Sonnet worker)

Outcome: an agent can build a headed, illustrated, tabled document, see
it, and save it. No charts, shapes, SmartArt, MCP or UI shots yet.

1. Spike, half a day at most: prove a page PNG comes out headless on Linux
   (`toImageSync` + `toByteData(.png)` from the `--paint-pages` loop).
   Report yes or no before going on; "no" changes sections 3 and 5.
2. `PagePainter` lifted out of `main.swift`; `--paint-pages --png <dir>`.
3. `AgentSession` with `handle`, the op table, error results, and
   `OfficeApp --agent [file]` reading stdin. Ops: `open`, `info`, `save`
   (docx and pdf).
4. Addressing: anchor resolver (para id, offset, end, bookmark, heading,
   start/end), ids in every result, stale-id error.
5. Ops: `text`, `style`, `format`, `paragraph`, `list`, `pageBreak`,
   `undo`, `redo`, `batch`.
6. Ops: `outline`, `dump`, `render`.
7. Ops: `picture` (new file-to-`ImageAttachment` helper), `caption`.
8. Ops: `table` (insert, cell text by row/column through the new cell
   position function, header row, table style).
9. Ops: `pageSetup`, `headerFooter`, `toc` (insert and update), `bookmark`.
10. Round-trip test (plan item 3) and the Word lab docx (plan item 4)
    sent to starling-bd.

Each task is its own PR with its failing-before tests. Next milestones, in
order: charts + shapes + SmartArt; MCP wrapper; `--ui-shot`; then the
office-suite document itself.

## 8. Milestone 2 (done, 2026-12-01)

Ops added in `AgentDrawingOps.swift`, tests in `AgentDrawingTests` and
`UIShotTests`:

- `chart`: type, title, categories, series (name and values, null for a
  gap), axis titles, size; one call, one undo step.
- `shape`: a preset shape with text, fill, line and position on the page.
- `diagram`: boxes and connectors as one in-line Word group
  (`WordDiagram.swift`). Connectors are glued to the boxes, straight or
  elbow, and join facing sides only (top with bottom, left with right).
- `smartart`: layout, colours, style and an outline of items (two levels).
- `uishot` and `OfficeApp --ui-shot <spec.json> <out.png>` (`UIShot.swift`):
  Writer, Sheets or Slides built headless, driven by steps (`tap`, `tip`,
  `id`, `type`, `press`, `at`), cropped to a widget id or a box. With
  `document: true` the agent's own document is opened in the window.
  Pixels come from `WidgetTester.png(scale:crop:)`
  (`sdk/.../Testing/WidgetTester+Pixels.swift`), which replays the layer
  tree (pictures, transforms, leader offsets, clips, opacity) onto one
  canvas and rasterises it with `Picture.toImageSync`; no GPU needed.


## 9. Rough edges fixed (W-AGENT-4, 2026-12-01)

Each has a test that failed before: a diagram link to the next row goes down
and not across; `text` after a selection no longer types over it and
`select` with only `from` is a caret; a named style ends a list a carried-over
paragraph was in; a picture in an empty list item leaves the list; a toc with
no headings inserts Word's placeholder and `update` fills it; the Font dialog
shows the inherited face and OK does not pin it as a direct font; the status
bar counts the document's pages; a picture is decoded before a `--ui-shot`
even behind a dialog.

## 10. Phase (c): the agent inside the running window (design, 2026-12-01)

Goal: an outside agent drives the document the user is looking at, with the same ops as `--agent`, and the user sees it happen.

- **Off by default.** Nothing listens until the user clicks the Agent button in the status bar (it stays off across launches; no
  flag or environment variable turns it on). Click again to stop: the socket is closed and every client dropped.
- **Local only.** A Unix domain socket, not TCP: `$XDG_RUNTIME_DIR/starling-office-agent-<pid>.sock` (else the temp folder), mode 0600,
  so only the same user can connect and nothing is reachable from the network. Removed when stopped or on quit.
- **Indicator.** The status bar shows "Agent connected" (with the count if several) while a client is attached, and "Agent: listening"
  while none is; the button is lit while the endpoint is on.
- **Same protocol.** One JSON object per line in, one per line out, the ops of `AgentSession`. The endpoint binds an `AgentSession` to the
  window's own `RichDocumentController`, so an op is an ordinary edit: it shows at once, and is one undo step for the user too.
  If the window's document is replaced (New, Open) the next request binds to the new one. Writer only: Sheets and Slides answer
  `{"ok":false,"error":"the agent endpoint drives Writer documents"}`.
- **Threads.** Accept and read on background threads; every request runs on the main thread (`DispatchQueue.main.sync`), one at a
  time, so ops never race the UI.
- **MCP.** `build/office-mcp.py --socket <path>` relays the MCP tools to that socket instead of spawning `OfficeApp --agent`.
- **Native only** (`#if !os(WASI)`): no sockets on the web build.
- Not in scope: authentication beyond the file mode, remote access, Sheets and Slides ops.

## 11. Sheets and Slides agents (W-AGENT-5, 2026-12-01)

Same wire as Writer: one JSON line in, one out; `id` first, then `ok`, then the other keys sorted; `help` and `--ops-json`
come from the one op table; an error never ends the session. The shared pieces are in `AgentWire.swift`.

- **Start.** `OfficeApp --agent [--sheets|--slides|--writer] [--help|--ops-json|file]`. A `.xlsx` or `.pptx` file picks the kind.
  `build/office-mcp.py [--kind sheets|slides] [file]` turns the same table into MCP tools (no cursor arguments for these kinds).
- **Sheets** (`SheetsAgentSession`, wraps `WorkbookController`): open, info, save (pdf too), addSheet, renameSheet, selectSheet,
  deleteSheet, set (2D values or a cell map; `=` starts a formula), get, clear, format (number format, font, colours, borders,
  alignment, named style), insert and delete (rows or columns), size, chart (from a range), render (PNG of the grid), undo, redo.
- **Slides** (`SlidesAgentSession`, wraps `DeckController`): open, info, save (pdf too), addSlide (layout, title, body), deleteSlide,
  moveSlide, selectSlide, text, textbox, shape, picture, chart, smartart, notes, move, deleteShape, render (PNG), undo, redo.
- **Live window.** The status bar's switch (same as Writer's) starts the socket (`AgentLink.swift`); requests run on the main
  thread against the window's own controller, so the user sees and can undo each edit. `--socket` works for all three kinds.
- Tests: `AgentSheetsSlidesTests` (21, one or more per op). Known gap: Slides `save` through a live window leaves the window's
  "edited" mark on.
