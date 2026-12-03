// What every skwasm_*.h header shares: the import macros, the pointer type,
// skwasm's stack, and the page's own functions. See skwasm.h for the rule
// that matters — an sk_ptr is an address in ANOTHER module's memory.
#ifndef STARLING_SKWASM_BASE_H
#define STARLING_SKWASM_BASE_H

#include <stdbool.h>
#include <stdint.h>

#define SKWASM(name) __attribute__((import_module("skwasm"), import_name(#name)))
#define HOST(name) __attribute__((import_module("starling"), import_name(#name)))

typedef uint32_t sk_ptr;  // an address in skwasm's memory

// --- skwasm's stack: scratch space for arguments passed by pointer ---------
SKWASM(_emscripten_stack_alloc) sk_ptr skwasm_stack_alloc(uint32_t size);
SKWASM(emscripten_stack_get_current) sk_ptr skwasm_stack_save(void);
SKWASM(_emscripten_stack_restore) void skwasm_stack_restore(sk_ptr sp);

// --- the page (web/host/starling.js) ----------------------------------------
// Copies between our memory and skwasm's. These two are the only functions
// here that take a real pointer, and it is always the Swift-side one.
HOST(write) void starling_host_write(sk_ptr dst, const void* src, uint32_t length);
HOST(read) void starling_host_read(void* dst, sk_ptr src, uint32_t length);

// The light skwasm build carries no ICU: grapheme, word and line breaks come
// from the browser (Intl.Segmenter, Intl.v8BreakIterator). The page reads the
// builder's text and sets all three, exactly as Flutter's own
// SkwasmParagraphBuilder._addSegmenterData does. Call before build().
HOST(segment) void starling_host_segment(sk_ptr paragraphBuilder);

// skwasm reports a finished render through a function in ITS OWN table taking
// an externref, which Swift cannot express. The page owns that function: it
// puts the rendered ImageBitmap on screen, then calls our exported
// starling_frame_presented. This returns its table index.
HOST(render_callback) uint32_t starling_host_render_callback(void);

// Asks for one requestAnimationFrame; the page answers by calling our
// exported starling_begin_frame.
HOST(request_frame) void starling_host_request_frame(void);

// One-shot timer: after `milliseconds` the page calls our exported
// starling_timer_fired(id). 0 ms is "as soon as the current task ends".
// This is what stands in for a run loop — there is no thread to block.
HOST(set_timeout) void starling_host_set_timeout(int32_t id, double milliseconds);

// Milliseconds since the page loaded, monotonic (performance.now()).
HOST(now) double starling_host_now(void);

// UTC minus browser-local time, in seconds, at a Unix timestamp (includes DST).
HOST(timezone_offset) double starling_host_timezone_offset(double unix_seconds);

// Decodes an encoded image (PNG, JPEG, GIF, WebP — whatever the browser
// reads) from `length` bytes at `bytes` in OUR memory, copied before the
// call returns. The page makes an SkImage of it in skwasm
// (image_createFromTextureSource takes a JavaScript object, which Swift
// cannot hold) and answers through our exported starling_image_decoded
// (requestId, skImage or 0, width, height). `surface` is skwasm's Surface,
// whose GL context the texture is uploaded to.
HOST(decode_image)
void starling_host_decode_image(uint32_t requestId, const void* bytes, uint32_t length,
                                sk_ptr surface);

// Request a font family (UTF-8 in OUR memory). The page fetches deferred
// faces once, then calls starling_fonts_changed after registration.
HOST(request_font) void starling_host_request_font(const void* utf8, uint32_t length);

// Request the file(s) that are the glyph fallback for a character script
// (UTF-8 name in OUR memory: fonts.tsv's "cjk-sc", "arabic", ...), because the
// text just given to a paragraph has characters of it. Same answer as above.
HOST(request_script) void starling_host_request_script(const void* utf8, uint32_t length);
/* 1 while the file(s) behind a requested script are still downloading. */
HOST(script_pending) int32_t starling_host_script_pending(const void* utf8, uint32_t length);
/* 1 while one character of a requested script has no glyph yet: its script is
   still downloading and the small first-paint face (web-font-manifest.py's
   firstPaint entry) does not have it either. */
HOST(glyph_pending) int32_t starling_host_glyph_pending(const void* utf8, uint32_t length, uint32_t codepoint);
/* How many requested fonts (families or scripts) are still downloading. */
HOST(fonts_pending) int32_t starling_host_fonts_pending(void);

// The tab's title (UTF-8, in OUR memory).
HOST(set_title) void starling_host_set_title(const void* utf8, uint32_t length);

// The app is showing its compact reading chrome: the page tucks its own away.
HOST(set_reading) void starling_host_set_reading(int32_t on);

// How far the page's own header (edge 0) or footer (edge 1) reaches into the canvas, in CSS pixels: the canvas
// is the whole window and never changes size when they come and go, so the app leaves that room itself.
HOST(page_inset) double starling_host_page_inset(int32_t edge);

// Files, the browser's way. open_file shows the picker for the given
// extensions ("docx,rtf,md,txt", UTF-8 in OUR memory); the page answers
// through our exported starling_file_opened(name, nameLength, bytes,
// byteCount) with the bytes copied into memory from starling_alloc — ours to
// free — or with byteCount 0 if the user cancelled. download hands the
// browser a file to save: name and bytes, both in OUR memory, copied
// before the call returns.
HOST(open_file) void starling_host_open_file(const void* extensions, uint32_t length);
HOST(download)
void starling_host_download(const void* name, uint32_t nameLength, const void* bytes,
                            uint32_t byteCount);
// Save As and Save where the browser has the File System Access API
// (docs/plans/web-parity.md item 4). can_pick_place: 1 when it has
// showSaveFilePicker. pick_place shows it, suggesting `name` and offering the
// comma-joined extensions (the first is the default type), both in OUR
// memory; the page keeps the picked file's handle under a number and answers
// through our exported starling_place_picked(request, handle, name,
// nameLength), handle 0 when cancelled. write_file writes the whole file
// behind a handle (from pick_place, or from open_file where the page used
// showOpenFilePicker: its starling_file_opened then carries the handle as a
// fifth argument, 0 for none), bytes copied before the call returns; the
// answer is starling_file_written(request, 1 or 0).
HOST(can_pick_place) uint32_t starling_host_can_pick_place(void);
HOST(pick_place)
void starling_host_pick_place(uint32_t request, const void* name, uint32_t nameLength,
                              const void* extensions, uint32_t extensionsLength);
HOST(write_file)
void starling_host_write_file(uint32_t request, uint32_t handle, const void* bytes,
                              uint32_t byteCount);
// Print a PDF: name and bytes in OUR memory, copied before the call returns.
// The page loads it into a frame and opens the browser's print dialog on it.
HOST(print_pdf)
void starling_host_print_pdf(const void* name, uint32_t nameLength, const void* bytes,
                             uint32_t byteCount);
// AutoSave's recovery copy (the page keeps one row per tab in IndexedDB).
// keep writes this tab's row: "kind\nname" and the bytes, in OUR memory,
// copied before the call returns. discard deletes it. adopt makes a row a
// closed tab left (offered through our exported starling_recovery_offer
// before the app starts) this tab's own.
HOST(recovery_keep)
void starling_host_recovery_keep(const void* meta, uint32_t metaLength, const void* bytes,
                                 uint32_t byteCount);
HOST(recovery_discard) void starling_host_recovery_discard(void);
HOST(recovery_adopt) void starling_host_recovery_adopt(const void* id, uint32_t idLength);
// Recent files (docs/plans/web-parity.md item 3). recent_keep: the page keeps
// a document opened or saved, name and bytes in OUR memory, copied before the
// call returns, and the file handle (write_file's number, 0 for none) so a
// reopened file saves back in place; newest 20, oldest dropped first.
// recent_open asks for a kept file back: the page reads it through its handle
// (asking the user's permission once) or takes the copy, and answers through
// our exported starling_recent_bytes(name, nameLength, bytes, byteCount,
// handle), both in memory from starling_alloc that the page frees after the
// call, byteCount 0 when the copy is gone, handle 0 when there is none to
// write through. The names are handed over before the app starts
// (starling_recent_names, one per line).
HOST(recent_keep)
void starling_host_recent_keep(const void* name, uint32_t nameLength, const void* bytes,
                               uint32_t byteCount, uint32_t handle);
HOST(recent_open) void starling_host_recent_open(const void* name, uint32_t nameLength);

// The network, the browser's way (docs/plans/wiki.md W0). http_request
// starts a fetch: method, URL, headers ("Name: value" lines joined by \n)
// and body are UTF-8/bytes in OUR memory, copied before the call returns;
// same-origin cookies ride along. The page answers through our exported
// starling_http_done(id, status, headers, headersLength, body, bodyLength)
// with both buffers from starling_alloc — ours to free — and status 0 for a
// network failure. Sockets: socket_open starts a WebSocket; the page reports
// through starling_socket_event(id, kind, bytes, length) with kind 0 open,
// 1 text message, 2 binary message, 3 closed, 4 error (bytes as above, or
// null). socket_send takes bytes in OUR memory (text != 0 sends a string).
HOST(http_request)
void starling_host_http_request(uint32_t id, const void* method, uint32_t methodLength,
                                const void* url, uint32_t urlLength, const void* headers,
                                uint32_t headersLength, const void* body, uint32_t bodyLength);
HOST(socket_open) void starling_host_socket_open(uint32_t id, const void* url, uint32_t urlLength);
HOST(socket_send)
void starling_host_socket_send(uint32_t id, const void* bytes, uint32_t length, uint32_t text);
HOST(socket_close) void starling_host_socket_close(uint32_t id);

// The address bar: push (or replace) the tab's URL path without a load.
// The page reports the user's back/forward through our exported
// starling_route_changed(utf8, length).
HOST(push_route) void starling_host_push_route(const void* utf8, uint32_t length, uint32_t replace);

// The on-screen keyboard (SoftKeyboard): a phone shows one only for an
// editable element, so the page keeps a hidden one and focuses it on show.
// What is typed there comes back through our exported
// starling_text(utf8, length, milliseconds) and starling_key.
HOST(soft_keyboard) void starling_host_soft_keyboard(uint32_t show);
// Where the caret is, in the canvas's logical pixels: the hidden field moves
// there, so the input method's candidate window opens beside the caret.
HOST(ime_rect) void starling_host_ime_rect(double x, double y, double width, double height);

// The system clipboard (Clipboard.provider): text and, when there are,
// HTML and a PNG picture written together; a read answers through our
// exported starling_clipboard_data(id, bytes, length): three little-endian
// uint32 lengths (text, HTML, PNG) and then those bytes — all 0 for
// nothing or no permission.
HOST(clipboard_write)
void starling_host_clipboard_write(const void* utf8, uint32_t length, const void* html, uint32_t htmlLength,
                                   const void* png, uint32_t pngLength);
HOST(clipboard_read) void starling_host_clipboard_read(uint32_t id);

// The document's text for screen readers and crawlers: one line per
// paragraph as "<level>\t<text>" (level 0 a paragraph, 1-3 a heading),
// which the page keeps as hidden HTML beside the canvas.
HOST(set_document_text) void starling_host_set_document_text(const void* utf8, uint32_t length);

// A link out of the app (hostOpenURL): the browser opens it in a new tab.
HOST(open_url) void starling_host_open_url(const void* utf8, uint32_t length);
// The tab's own address onto the clipboard (a link to what is open).
HOST(copy_location) void starling_host_copy_location(void);

// Screen readers (FlutterWeb/WebAccessibility.swift): the semantics snapshot as a
// JSON array of [flags, x, y, width, height, label, value, hint], which the page
// mirrors as ARIA elements over the canvas; and an announcement for its aria-live
// regions (priority 0 polite, 1 assertive).
HOST(a11y_tree) void starling_host_a11y_tree(const void* utf8, uint32_t length);
HOST(announce) void starling_host_announce(const void* utf8, uint32_t length, uint32_t priority);

#endif  // STARLING_SKWASM_BASE_H
