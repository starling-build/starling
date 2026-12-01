# Writer's agent session as an MCP server

`build/office-mcp.py` lets Claude Code (or any MCP client) write a Word document through Writer's own commands.
Each op of `OfficeApp --agent` becomes a tool: text, style, format, table, chart, shape, diagram, smartart, render,
save, and the rest. `OfficeApp --agent --help` lists them all. One server holds one open document for its whole life.
`render` and `uishot` also return their PNGs as images, so Claude sees the pages it made.

The script needs only python3, with no packages. It reads its tool list from `OfficeApp --agent --ops-json`, so a new
op shows up as a new tool after a rebuild, with no change to the script.

## Register it

Build OfficeApp first (`test/tools/build-office-fast.sh $PWD/.build-shared .`). Then, from the repo root:

    claude mcp add office -- bash -c 'source ~/bin/office-env.sh && OFFICE_FONT_SOURCE=bundled exec python3 '"$PWD"'/build/office-mcp.py'

What each part does:
- `office-env.sh` sets the engine and ICU paths the app needs. Without STARLING_ICU, line breaking silently goes wrong.
- `OFFICE_FONT_SOURCE=bundled` lays the document out with the bundled fonts, as the PDF and the tests do.
- `--app PATH` (or `$OFFICE_APP`) picks another OfficeApp binary.
- A trailing `file.docx` opens that file instead of a blank document.

Run `claude mcp list` to check it connected. The tools then show up as `mcp__office__text`, `mcp__office__render` and so on.

## Use

Ask for the document. Claude calls the tools in order, for example:
1. `text` {"text": "Starling Office", "style": "Title"}
2. `chart` {"type": "column", "categories": [...], "series": [{"name": ..., "values": [...]}]}
3. `render` {"dir": "/tmp/pages"}
4. `save` {"path": "out.docx", "pdf": "out.pdf"}

Every tool also takes `at`, or `from` + `to`, to place the cursor or select first. These take a paragraph id from an
earlier reply, "start", "end", or {"para": id, "offset": n}. A failing call comes back as an error result with the
session's message and changes nothing. If OfficeApp exits, the next call starts a fresh session with a blank document.

The protocol and the ops themselves are in docs/plans/writer-agent-api.md.
