// The page's half of the browser build: loads skwasm and the Swift module,
// and is everything the two cannot be for each other.
//
//   skwasm.wasm   Flutter's renderer (Emscripten). Owns Skia, WebGL, and a
//                 linear memory of its own.
//   the app .wasm Swift, built for WASI. Imports skwasm's exports directly,
//                 so a draw call is wasm calling wasm with no JavaScript
//                 in between.
//
// What is left for JavaScript is what neither module can do alone: copy
// between the two memories, hold the externref a finished render arrives
// as, ask the browser where text may break, and drive frames and input.

// The query versions the new helper export for cached standalone deployments.
import { createFontLoader, fetchFontBytes, fetchAssetResponse, cjkScriptOf, postManifest } from './font-loader.js?v=post-faces-2';
import { PHYSICAL, LOGICAL, LOGICAL_BY_LOCATION } from './keymap.js';
import { createA11y } from './a11y.js';

// Packaging tools use this capability when reusing an existing web stage.
export const supportsPreloadedAssets = true;
export const supportsRendererBrotli = true;

const WASI_ESUCCESS = 0;
const WASI_EBADF = 8;
const WASI_ENOSYS = 52;

// The Swift runtime's needs from WASI are small when nothing touches the
// filesystem: somewhere for print() to go, a clock, and random bytes for
// hashing seeds. Everything else answers ENOSYS rather than being absent,
// because a missing import fails instantiation outright.
function makeWasi(getMemory, args = []) {
  const decoder = new TextDecoder();
  const argv = ['starling', ...args].map((a) => new TextEncoder().encode(a));
  const lines = { 1: '', 2: '' };
  const view = () => new DataView(getMemory().buffer);
  const known = {
    fd_write(fd, iovs, iovsLen, nwritten) {
      if (fd !== 1 && fd !== 2) return WASI_EBADF;
      const v = view();
      let written = 0;
      for (let i = 0; i < iovsLen; i++) {
        const ptr = v.getUint32(iovs + i * 8, true);
        const len = v.getUint32(iovs + i * 8 + 4, true);
        lines[fd] += decoder.decode(new Uint8Array(getMemory().buffer, ptr, len));
        written += len;
      }
      let newline;
      while ((newline = lines[fd].indexOf('\n')) >= 0) {
        (fd === 1 ? console.log : console.error)(lines[fd].slice(0, newline));
        lines[fd] = lines[fd].slice(newline + 1);
      }
      // stderr is not held for a newline: the runtime's last words before
      // a trap ("Could not allocate memory") end without one.
      if (fd === 2 && lines[fd]) {
        console.error(lines[fd]);
        lines[fd] = '';
      }
      v.setUint32(nwritten, written, true);
      return WASI_ESUCCESS;
    },
    clock_time_get(id, precision, out) {
      const ms = id === 0 ? Date.now() : performance.now();
      view().setBigUint64(out, BigInt(Math.round(ms * 1e6)), true);
      return WASI_ESUCCESS;
    },
    // Foundation asks for the clock's resolution while it initialises and
    // traps if it cannot have one. performance.now() is good to ~5µs at
    // best; claim a microsecond.
    clock_res_get(id, out) {
      view().setBigUint64(out, 1000n, true);
      return WASI_ESUCCESS;
    },
    random_get(ptr, len) {
      crypto.getRandomValues(new Uint8Array(getMemory().buffer, ptr, len));
      return WASI_ESUCCESS;
    },
    // The app's command line: `config.args` after an argv[0], the way
    // Swift's CommandLine.arguments reads them (it asks WASI directly, so
    // the argc/argv handed to main do not matter). Office starts in
    // Slides for `--slides`, as it does natively.
    args_sizes_get(argc, size) {
      view().setUint32(argc, argv.length, true);
      view().setUint32(size, argv.reduce((n, a) => n + a.length + 1, 0), true);
      return WASI_ESUCCESS;
    },
    args_get(argvPtr, bufPtr) {
      const bytes = new Uint8Array(getMemory().buffer);
      let p = bufPtr;
      argv.forEach((a, i) => {
        view().setUint32(argvPtr + 4 * i, p, true);
        bytes.set(a, p);
        bytes[p + a.length] = 0;
        p += a.length + 1;
      });
      return WASI_ESUCCESS;
    },
    environ_sizes_get(count, size) {
      view().setUint32(count, 0, true);
      view().setUint32(size, 0, true);
      return WASI_ESUCCESS;
    },
    environ_get: () => WASI_ESUCCESS,
    // No preopened directories: EBADF on the first probe ends libc's scan.
    fd_prestat_get: () => WASI_EBADF,
    fd_fdstat_get(fd, out) {
      if (fd > 2) return WASI_EBADF;
      const v = view();
      v.setUint8(out, 2); // character device
      v.setUint16(out + 2, 0, true);
      v.setBigUint64(out + 8, 0n, true);
      v.setBigUint64(out + 16, 0n, true);
      return WASI_ESUCCESS;
    },
    proc_exit(code) {
      throw new Error(`starling: the wasm module exited with code ${code}`);
    },
  };
  return new Proxy(known, {
    get: (target, name) => target[name] ?? (() => WASI_ENOSYS),
    has: () => true,
  });
}

// Intl.v8BreakIterator's line-break opportunities (ICU's UAX #14, the
// same rules the native engine applies), each marked hard when the text
// before it ends in a newline, the way Flutter's
// breakLinesUsingV8BreakIterator classifies them. Returns [position,
// isHard] pairs. Nothing is added to what the iterator says: a first
// version also broke after every run of spaces, which ICU already does
// wherever the rules allow — so the only breaks it added were the ones
// ICU had refused ("encrypt / decrypt" broke before the slash, LB13),
// and the browser wrapped one line differently from the desktop.
const NEWLINES = new Set([0x0a, 0x0b, 0x0c, 0x0d, 0x85, 0x2028, 0x2029]);

function lineBreaks(text) {
  const breaks = [];
  let lastHard = false;
  const push = (end, hard) => { breaks.push([end, hard]); lastHard = hard; };
  const opportunities = [];
  if (Intl.v8BreakIterator) {
    const it = new Intl.v8BreakIterator([], { type: 'line' });
    it.adoptText(text);
    it.first();
    while (it.next() !== -1) opportunities.push(it.current());
  } else {
    // Firefox and Safari have no line iterator. Word boundaries are a
    // serviceable stand-in for Latin text and wrong for CJK and Thai; the
    // heavy skwasm build, with ICU inside, is the real answer there.
    const words = new Intl.Segmenter([], { granularity: 'word' });
    for (const s of words.segment(text)) if (s.index > 0) opportunities.push(s.index);
    opportunities.push(text.length);
  }
  for (const end of opportunities) {
    // Mandatory when the segment ends in a newline (CR LF is one break).
    let i = end;
    while (i > 0 && NEWLINES.has(text.charCodeAt(i - 1))) i--;
    push(end, i < end);
  }
  if (breaks.length === 0 || lastHard) breaks.push([text.length, true]);
  return breaks;
}

// The family fontCollection_create names as its default (skwasm/fonts.cpp).
const SKWASM_FALLBACK_FAMILY = 'Roboto';

// SkUnicode::LineBreakType.
const SOFT_LINE_BREAK = 0;
const HARD_LINE_BREAK = 100;

// --- Files with the File System Access API (docs/plans/web-parity.md item 4) ---
// Handles the app holds by number: a file opened through showOpenFilePicker
// or placed through showSaveFilePicker, written back on Save.
const fileHandles = new Map();
let nextFileHandle = 0;
function keepFileHandle(handle) {
  for (const [id, kept] of fileHandles) if (kept === handle) return id;
  fileHandles.set(++nextFileHandle, handle);
  return nextFileHandle;
}
async function writeFileHandle(handle, bytes) {
  if (!handle) throw new Error('no such file handle');
  // A file opened for reading needs the user's yes before it is written.
  if (handle.queryPermission && await handle.queryPermission({ mode: 'readwrite' }) !== 'granted'
      && await handle.requestPermission({ mode: 'readwrite' }) !== 'granted') throw new Error('permission refused');
  const out = await handle.createWritable();
  await out.write(bytes);
  await out.close();
}
const fileKinds = {
  docx: 'Word Document', rtf: 'Rich Text Format', md: 'Markdown', txt: 'Plain Text',
  pptx: 'PowerPoint Presentation', xlsx: 'Excel Workbook', csv: 'CSV (Comma delimited)', tsv: 'Text (Tab delimited)',
};
const fileMimes = {
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', rtf: 'application/rtf',
  md: 'text/markdown', txt: 'text/plain', csv: 'text/csv', tsv: 'text/tab-separated-values',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

// --- AutoSave's recovery copies. A tab has no files, so the page keeps one
// row per tab in IndexedDB (database starling-office, store recovery: id,
// kind, name, time, bytes). Each tab holds a Web Lock named after its row
// for as long as it lives, so a row whose lock is free was left by a tab
// that closed with unsaved changes; such rows are offered to the next app
// that starts (newest first), which adopts the one it restores. Without
// IndexedDB or Web Locks nothing is kept or offered.
const recoveryTab = globalThis.crypto?.randomUUID?.() ?? `${Date.now()}-${Math.random()}`;
const recoveryLockName = id => `starling-recovery:${id}`;
const recoveryKeepRows = 10;
const recoveryKeepBytes = 200 * 1024 * 1024;
let recoveryDatabase = null;
const recoveryClaims = new Map();   // offered row id -> release of its lock

function recoveryDb() {
  recoveryDatabase ??= new Promise((resolve, reject) => {
    if (!globalThis.indexedDB || !navigator.locks) return reject(new Error('no IndexedDB or Web Locks'));
    const request = indexedDB.open('starling-office', 1);
    request.onupgradeneeded = () => {
      if (!request.result.objectStoreNames.contains('recovery')) {
        request.result.createObjectStore('recovery', { keyPath: 'id' });
      }
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  return recoveryDatabase;
}

function recoveryRequest(mode, work) {
  return recoveryDb().then(db => new Promise((resolve, reject) => {
    const transaction = db.transaction('recovery', mode);
    const result = work(transaction.objectStore('recovery'));
    transaction.oncomplete = () => resolve(result?.result);
    transaction.onerror = () => reject(transaction.error);
  }));
}

// Takes a row's lock if nobody holds it: resolves to its release, or null.
function claimRecoveryLock(id) {
  return new Promise(granted => {
    navigator.locks.request(recoveryLockName(id), { ifAvailable: true }, lock => {
      if (!lock) { granted(null); return undefined; }
      return new Promise(release => granted(release));
    }).catch(() => granted(null));
  });
}

// This tab's lock (held until the tab goes), then the rows closed tabs left.
// Rows the app does not adopt within a minute are let go for the next tab.
async function loadRecoveryOffers() {
  await recoveryDb();
  navigator.locks.request(recoveryLockName(recoveryTab), () => new Promise(() => {}));
  const rows = (await recoveryRequest('readonly', store => store.getAll())) ?? [];
  rows.sort((a, b) => b.time - a.time);
  const offers = [];
  for (const row of rows) {
    if (row.id === recoveryTab) continue;
    const release = await claimRecoveryLock(row.id);
    if (!release) continue;
    recoveryClaims.set(row.id, release);
    offers.push(row);
  }
  setTimeout(() => {
    for (const release of recoveryClaims.values()) release();
    recoveryClaims.clear();
  }, 60000);
  return offers;
}

function keepRecovery(kind, name, bytes) {
  recoveryRequest('readwrite', store => {
    store.put({ id: recoveryTab, kind, name, time: Date.now(), bytes });
    // The caps: the newest rows only, and a total size. This tab's row stays.
    const all = store.getAll();
    all.onsuccess = () => {
      let rows = 0, total = 0;
      for (const row of all.result.sort((a, b) => b.time - a.time)) {
        rows += 1; total += row.bytes.byteLength;
        if (row.id !== recoveryTab && (rows > recoveryKeepRows || total > recoveryKeepBytes)) store.delete(row.id);
      }
    };
  }).catch(() => {});
}

function discardRecovery() {
  recoveryRequest('readwrite', store => store.delete(recoveryTab)).catch(() => {});
}

// The app restored a closed tab's row: it becomes this tab's own.
function adoptRecovery(id) {
  recoveryRequest('readwrite', store => {
    const get = store.get(id);
    get.onsuccess = () => {
      if (!get.result) return;
      store.delete(id);
      store.put({ ...get.result, id: recoveryTab, time: Date.now() });
    };
  }).finally(() => {
    recoveryClaims.get(id)?.();
    recoveryClaims.delete(id);
  }).catch(() => {});
}

// Wraps a fetch so that `onProgress(loaded, total)` sees the bytes go by,
// without giving up streaming compilation: the body is re-wrapped, the
// headers (application/wasm among them) kept. `total` is unknown when HTTP
// compression makes the response length differ from the decoded stream.
//
// A URL ending in `.gz` or `.br` is a file the page inflates itself, with
// DecompressionStream, into a Response typed application/wasm so streaming
// compilation still applies. That is for a host that cannot be told to
// serve a precompressed file with Content-Encoding (GitHub Pages, where
// writer.starling.build lives). Brotli is selected only when the browser
// exposes its decoder; gzip remains available for every existing client.
async function fetchWithProgress(url, onProgress, preloaded, immutableAssets = false) {
  const response = await (preloaded?.[new URL(url, document.baseURI).href]
    ?? fetchAssetResponse(url, immutableAssets));
  if (!response.ok) throw new Error(`starling: ${url}: ${response.status}`);
  const path = new URL(url, document.baseURI).pathname;
  const encoding = path.endsWith('.gz') ? 'gzip' : path.endsWith('.br') ? 'brotli' : null;
  if ((!onProgress && !encoding) || !response.body) return response;
  // fetch exposes decoded bytes for HTTP compression, but Content-Length is
  // the compressed length. Do not report a fictitious percentage above 100%.
  const total = response.headers.get('Content-Encoding')
    ? 0 : Number(response.headers.get('Content-Length')) || 0;
  let loaded = 0;
  let body = response.body;
  if (onProgress) {
    body = body.pipeThrough(new TransformStream({
      transform(chunk, controller) {
        loaded += chunk.byteLength;
        onProgress(loaded, total);
        controller.enqueue(chunk);
      },
    }));
  }
  const headers = new Headers(response.headers);
  if (encoding) {
    body = body.pipeThrough(new DecompressionStream(encoding));
    headers.set('Content-Type', 'application/wasm');
    headers.delete('Content-Length');
    headers.delete('Content-Encoding');
  }
  return new Response(body, { headers, status: response.status });
}

let unsaved = false;
window.addEventListener('beforeunload', (event) => {
  if (!unsaved) return;
  event.preventDefault();
  event.returnValue = '';
});

// What the two wasm modules need, and the first iOS / Safari that has it.
// Each probe is a tiny module using just that feature; validate() says whether
// this browser can compile it, so an old browser is named up front rather than
// failing in the middle of a 60 MB compile.
const WASM_H = [0, 0x61, 0x73, 0x6d, 1, 0, 0, 0];
const WASM_NEEDS = [
  ['sign-extension', 'iOS 14.5 / Safari 14.1', [...WASM_H, 1, 5, 1, 0x60, 0, 1, 0x7f, 3, 2, 1, 0, 10, 7, 1, 5, 0, 0x41, 0, 0xc0, 0x0b]],
  ['bulk memory', 'iOS 15 / Safari 15', [...WASM_H, 1, 4, 1, 0x60, 0, 0, 3, 2, 1, 0, 5, 3, 1, 0, 1, 10, 13, 1, 11, 0, 0x41, 0, 0x41, 0, 0x41, 0, 0xfc, 0x0b, 0, 0x0b]],
  ['reference types', 'iOS 15 / Safari 15', [...WASM_H, 1, 5, 1, 0x60, 1, 0x6f, 0, 3, 2, 1, 0, 10, 4, 1, 2, 0, 0x0b]],
  ['atomics', 'iOS 15 / Safari 15', [...WASM_H, 1, 4, 1, 0x60, 0, 0, 3, 2, 1, 0, 5, 4, 1, 3, 1, 1, 10, 7, 1, 5, 0, 0xfe, 3, 0, 0x0b]],
];

/**
 * The canvas's pixel ratio: the screen's, except that a phone's 3x screen is drawn at 2x (the canvas, and the
 * graphics memory behind it, shrink by more than half; memory kills a phone's tab). A phone is a touch screen
 * whose shorter side is 500 CSS pixels or less.
 */
export function canvasRatio({ dpr, coarse, screenWidth, screenHeight }) {
  const phone = !!coarse && Math.min(screenWidth, screenHeight) <= 500;
  return Math.min(dpr || 1, phone ? 2 : Infinity);
}

/** An error naming the missing WebAssembly features, or null when all are there. */
/// The canvas height a phone's on-screen keyboard asks for: the visible height, or null to leave the canvas to its CSS.
/// The visual viewport also shrinks when the READER pinches the page (scale > 1): that is a zoom, not a keyboard, and
/// resizing the canvas under it reflows the document and scrolls it to the top mid-gesture.
export function keyboardCanvasHeight({ readingText, visualHeight, innerHeight, scale }) {
  if (readingText || !visualHeight || (scale ?? 1) > 1.01) return null;
  return visualHeight < innerHeight - 1 ? visualHeight : null;
}

export function unsupportedBrowser() {
  if (typeof WebAssembly === 'undefined' || !WebAssembly.validate) {
    return new Error('This browser has no WebAssembly. Update iOS or Safari (iOS 15 or later is needed), or use a current Chrome, Edge or Firefox.');
  }
  const missing = WASM_NEEDS.filter(([, , bytes]) => !WebAssembly.validate(new Uint8Array(bytes)));
  if (!missing.length) return null;
  const error = new Error(`This browser is too old to run the editor. It lacks WebAssembly ${missing.map(m => m[0]).join(', ')} (needs ${missing[0][1]} or later). Update the browser or iOS, or use a current Chrome, Edge or Firefox.`);
  error.unsupported = true;
  return error;
}

export async function startStarling({ canvas, app, appBrotli, preloaded, immutableAssets = false, skwasmBase, skwasmBrotli, fonts = [], args = [], onProgress, onPhase, onStage, onFontStatus, initialRoute, initialFiles = [], captureTab = true }) {
  const unsupported = unsupportedBrowser();
  if (unsupported) { console.error(`starling: ${unsupported.message}`); throw unsupported; }
  const startupFiles = Promise.all(initialFiles.map(async file => {
    const response = await fetch(file.url);
    if (!response.ok) throw new Error(`starling: ${file.url}: ${response.status}`);
    return { name: file.name, bytes: new Uint8Array(await response.arrayBuffer()) };
  }));
  startupFiles.catch(() => {});
  // (Never holds up the start: storage that does not answer in time offers nothing.)
  const recoveryOffers = Promise.race([
    loadRecoveryOffers(),
    new Promise(resolve => setTimeout(() => resolve([]), 2000)),
  ]).catch(() => []);
  // (Never holds up the start: storage that does not answer in time lists nothing.)
  const recentNames = Promise.race([
    loadRecentNames(),
    new Promise(resolve => setTimeout(() => resolve([]), 2000)),
  ]).catch(() => []);
  const t0 = performance.now();
  const stage = (name, detail = '') => {
    console.info(`starling: ${name} ${detail} (+${Math.round(performance.now() - t0)} ms)`.replace(/ +/g, ' '));
    onStage?.(name, detail);
  };
  stage('download');
  onPhase?.('Loading editor and fonts…');
  // --- skwasm, single-threaded. Threads need a cross-origin-isolated page
  // (COOP/COEP headers); without them skwasm renders on the main thread,
  // which is also what Flutter does on an ordinary page.
  // Asset URLs resolve against the document's base URL (a <base href>
  // when the page is served at a deep route, else the location itself).
  const skwasmUrl = new URL(`${skwasmBase}skwasm.js`, document.baseURI).href;
  // Both modules compile in parallel; fonts also begin fetching immediately.
  // Progress counts the module streams; phases cover font preparation.
  const progress = { app: [0, 0], skwasm: [0, 0] };
  const report = (which) => (loaded, total) => {
    progress[which] = [loaded, total];
    if (onProgress) {
      const known = progress.app[1] > 0 && progress.skwasm[1] > 0;
      onProgress(progress.app[0] + progress.skwasm[0], known ? progress.app[1] + progress.skwasm[1] : 0);
    }
  };
  // Which copy of a module to fetch. A page that names only app.wasm (a site
  // page, a local stage) still gets the smallest copy its browser can inflate:
  // the Brotli copy, else the gzip copy, each beside the original and tried in
  // that order, the original last. A host like GitHub Pages cannot send
  // Content-Encoding, so without this every visitor would take the raw file
  // (61 MB for app.wasm against 21.5 MB gzipped, 13.6 MB Brotli).
  const copiesOf = (original, brotli) => {
    const base = String(original);
    const copies = [];
    const canBrotli = (() => { try { new DecompressionStream('brotli'); return true; } catch { return false; } })();
    const named = brotli || (/\.wasm(\?|$)/.test(base) ? base.replace(/\.wasm(\?|$)/, '.wasm.br$1') : null);
    if (named && canBrotli) copies.push(named);
    if (/\.wasm(\?|$)/.test(base)) copies.push(base.replace(/\.wasm(\?|$)/, '.wasm.gz$1'));
    return copies;
  };
  const compileModule = (original, brotli, kind) => {
    const urls = [...copiesOf(original, brotli), original];
    const attempt = (i) => {
      const url = urls[i];
      return WebAssembly.compileStreaming(fetchWithProgress(url, report(kind), preloaded, immutableAssets))
        .catch(error => {
          if (i === urls.length - 1) throw error;
          console.warn(`starling: ${kind} copy ${url} unavailable; trying the next`, error);
          report(kind)(0, 0);
          return attempt(i + 1);
        });
    };
    const module = attempt(0);
    module.catch(() => {}); // observed below even if another startup asset fails
    return module;
  };
  const skwasmModule = compileModule(new URL(`${skwasmBase}skwasm.wasm`, document.baseURI), skwasmBrotli, 'skwasm');
  // Compile independently: only instantiation needs the renderer's imports.
  const appModule = compileModule(app, appBrotli, 'app');
  // A site post's page names the faces it draws (font-loader.js postManifest).
  const postFaces = (document.querySelector('meta[name="starling-faces"]')?.content ?? '')
    .split(',').map(name => name.trim()).filter(Boolean);
  const fontManifest = (typeof fonts === 'string'
    ? (preloaded?.[new URL(fonts, document.baseURI).href]
      ?? fetchAssetResponse(fonts, immutableAssets)).then(response => {
        if (!response.ok) throw new Error(`starling: ${fonts}: ${response.status}`);
        return response.json();
      }) : Promise.resolve(fonts)).then(entries => postManifest(entries, postFaces));
  // A reader whose browser speaks Chinese, Japanese or Korean is likely to
  // type it: the small first-paint cut of the CJK face is fetched now, beside
  // the app (2 MB; on a slow line it would take seconds after it), so the
  // first characters typed show at once. The font loader takes these bytes.
  const typedScript = cjkScriptOf(navigator.languages ?? [navigator.language]);
  const earlyFonts = new Map();
  if (typedScript) {
    fontManifest.then(entries => {
      for (const entry of entries) {
        if (!entry.firstPaint || !entry.scripts?.includes(typedScript)) continue;
        const bytes = fetchFontBytes(entry);
        bytes.catch(() => {}); // the loader fetches again if it failed
        earlyFonts.set(entry.url, bytes);
      }
    }).catch(() => {});
  }
  // A site's shell page names the families its first paragraphs use (`<meta name="starling-fonts">`): their faces are
  // fetched now, beside the app, not once the app has run far enough to ask (on a phone with no JIT that is seconds).
  const namedFonts = (document.querySelector('meta[name="starling-fonts"]')?.content ?? '')
    .split(',').map(name => name.trim().toLowerCase()).filter(Boolean);
  if (namedFonts.length && !postFaces.length) {
    fontManifest.then(entries => {
      for (const entry of entries) {
        if (!entry.lazy || entry.faces || entry.scripts || earlyFonts.has(entry.url)) continue;
        if (!entry.families?.some(family => namedFonts.includes(family.toLowerCase()))) continue;
        const bytes = fetchFontBytes(entry);
        bytes.catch(() => {}); // the loader fetches again if it failed
        earlyFonts.set(entry.url, bytes);
      }
    }).catch(() => {});
  }
  // The faces only later pages draw are fetched once the app itself is down, so they do not share the line with it,
  // and registered as soon as it runs: arriving mid-way through the layout, one sets the pages again. Those already
  // here when the app is about to start go in before it: the first screen is not set twice for them.
  const laterHere = new Set();
  const laterFaces = (document.querySelector('meta[name="starling-faces-later"]')?.content ?? '')
    .split(',').map(name => name.trim()).filter(Boolean);
  const later = Promise.all([fontManifest, appModule]).then(([entries]) => entries.filter(entry => entry.perStyle && entry.lazy
    && laterFaces.includes(entry.url.split('/').pop().replace(/\.[^.]*$/, ''))).map(entry => {
    const bytes = fetchFontBytes(entry);
    bytes.then(() => laterHere.add(entry), () => {}); // the loader fetches again if it failed
    earlyFonts.set(entry.url, bytes);
    return entry;
  }));
  later.catch(() => {});
  const fontFiles = fontManifest.then(entries => Promise.all(entries.filter(entry => !entry.lazy).map(async entry => {
    return { ...entry, bytes: await fetchFontBytes(entry) };
  })));
  fontFiles.catch(() => {});
  // Reject compilation failures here rather than leaving Emscripten's
  // callback-based initialization waiting forever for a missing renderer.
  const [rendererHost, compiledRenderer] = await Promise.all([import(skwasmUrl), skwasmModule]);
  const factory = rendererHost.default;
  const skwasm = await factory({
    skwasmSingleThreaded: true,
    mainScriptUrlOrBlob: skwasmUrl,
    instantiateWasm(imports, done) {
      (async () => {
        done(await WebAssembly.instantiate(compiledRenderer, imports), compiledRenderer);
      })();
      return {};
    },
  });
  const sk = skwasm.wasmExports;
  // Looked up on every use: growing a memory replaces its buffer.
  const skBytes = () => new Uint8Array(skwasm.wasmMemory.buffer);
  const skView = () => new DataView(skwasm.wasmMemory.buffer);

  let swift; // the app instance's exports
  const appBytes = () => new Uint8Array(swift.memory.buffer);

  const screen = canvas.getContext('bitmaprenderer');

  // (callbackId, pointer, externref) -> void, in skwasm's table.
  const renderCallback = skwasm.addFunction((callbackId, pointer, result) => {
    if (result) {
      const [bitmap] = result.imageBitmaps;
      screen.transferFromImageBitmap(bitmap);
    }
    swift.starling_frame_presented();
  }, 'viie');

  const utf8 = new TextDecoder();
  const encoder = new TextEncoder();
  const host = {
    write(dst, src, length) {
      skBytes().set(appBytes().subarray(src, src + length), dst);
    },
    read(dst, src, length) {
      appBytes().set(skBytes().subarray(src, src + length), dst);
    },
    render_callback: () => renderCallback,
    // Files: the browser's picker in, a download out. The picker needs a
    // user gesture; it is opened from the click that asked for it, which
    // is the case when the app calls from a button's handler.
    open_file(pointer, length) {
      const accept = utf8.decode(appBytes().subarray(pointer, pointer + length))
        .split(',').filter(Boolean).map((ext) => '.' + ext).join(',');
      // One input, kept in the document: a picker is only openable from a
      // real element, and a test can hand this one a file.
      let input = document.getElementById('starling-file');
      if (!input) {
        input = Object.assign(document.createElement('input'), { type: 'file', id: 'starling-file' });
        input.style.display = 'none';
        document.body.append(input);
      }
      input.accept = accept;
      input.value = '';
      const answer = (name, bytes, handle = 0) => {
        const nameBytes = encoder.encode(name);
        const namePointer = nameBytes.length ? swift.starling_alloc(nameBytes.length) : 0;
        if (namePointer) appBytes().set(nameBytes, namePointer);
        const dataPointer = bytes.length ? swift.starling_alloc(bytes.length) : 0;
        if (dataPointer) appBytes().set(bytes, dataPointer);
        swift.starling_file_opened(namePointer, nameBytes.length, dataPointer, bytes.length, handle);
        if (namePointer) swift.starling_free(namePointer);
      };
      // Where the browser has its own file picker (Chrome, Edge) the file
      // comes with a handle, so Save writes it back in place. (A cancel
      // answers nothing, as with the input below.)
      if (typeof window.showOpenFilePicker === 'function') {
        const extensions = accept.split(',').filter(Boolean);
        window.showOpenFilePicker({ types: [{ description: 'Files', accept: { 'application/octet-stream': extensions } }] })
          .then(async ([handle]) => {
            const file = await handle.getFile();
            answer(file.name, new Uint8Array(await file.arrayBuffer()), keepFileHandle(handle));
          }, () => {});
        return;
      }
      // No cancel handler: the browser's `cancel` is not to be trusted (a
      // headless one fires it as the dialog opens), and a pick that never
      // comes costs the app nothing — the next open supersedes it.
      input.onchange = async () => {
        const file = input.files[0];
        if (!file) return;
        answer(file.name, new Uint8Array(await file.arrayBuffer()));
      };
      input.click();
    },
    // Save As and Save with the File System Access API: the picked file's
    // handle is kept here under a number the app holds.
    can_pick_place() { return typeof window.showSaveFilePicker === 'function' ? 1 : 0; },
    pick_place(request, namePointer, nameLength, typesPointer, typesLength) {
      const suggestedName = utf8.decode(appBytes().subarray(namePointer, namePointer + nameLength));
      const types = utf8.decode(appBytes().subarray(typesPointer, typesPointer + typesLength)).split(',').filter(Boolean)
        .map((ext) => ({ description: fileKinds[ext] ?? ext.toUpperCase() + ' file',
                         accept: { [fileMimes[ext] ?? 'application/octet-stream']: ['.' + ext] } }));
      window.showSaveFilePicker({ suggestedName, types }).then(
        (handle) => transfer(encoder.encode(handle.name), (pointer, length) =>
          swift.starling_place_picked(request, keepFileHandle(handle), pointer, length)),
        (error) => {
          if (error?.name !== 'AbortError') console.warn('starling: save picker:', error);
          swift.starling_place_picked(request, 0, 0, 0);
        });
    },
    write_file(request, handle, bytesPointer, byteCount) {
      const bytes = appBytes().slice(bytesPointer, bytesPointer + byteCount);
      writeFileHandle(fileHandles.get(handle), bytes).then(
        () => swift.starling_file_written(request, 1),
        (error) => { console.warn('starling: save:', error); swift.starling_file_written(request, 0); });
    },
    download(namePointer, nameLength, bytesPointer, byteCount) {
      const name = utf8.decode(appBytes().subarray(namePointer, namePointer + nameLength));
      const bytes = appBytes().slice(bytesPointer, bytesPointer + byteCount);
      const url = URL.createObjectURL(new Blob([bytes]));
      const a = Object.assign(document.createElement('a'), { href: url, download: name });
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 10000);
    },
    recovery_keep(metaPointer, metaLength, bytesPointer, byteCount) {
      const [kind, name] = utf8.decode(appBytes().subarray(metaPointer, metaPointer + metaLength)).split('\n');
      keepRecovery(kind, name, appBytes().slice(bytesPointer, bytesPointer + byteCount));
    },
    recovery_discard() { discardRecovery(); },
    recovery_adopt(idPointer, idLength) {
      adoptRecovery(utf8.decode(appBytes().subarray(idPointer, idPointer + idLength)));
    },
    // Recent files: keep a document opened or saved; read a kept one back.
    recent_keep(namePointer, nameLength, bytesPointer, byteCount, handle) {
      const name = utf8.decode(appBytes().subarray(namePointer, namePointer + nameLength));
      const bytes = appBytes().slice(bytesPointer, bytesPointer + byteCount);
      keepRecent(name, bytes, fileHandles.get(handle)).catch(error => console.warn('starling: recent files:', error));
    },
    recent_open(namePointer, nameLength) {
      const name = utf8.decode(appBytes().subarray(namePointer, namePointer + nameLength));
      openRecent(name).catch(() => null).then(found => {
        transfer(encoder.encode(name), (namePointer, nameLength) => found
          ? transfer(found.bytes, (pointer, length) =>
              swift.starling_recent_bytes(namePointer, nameLength, pointer, length, found.handle))
          : swift.starling_recent_bytes(namePointer, nameLength, 0, 0, 0));
      });
    },
    // File > Print: our PDF in a hidden frame, whose print() opens the
    // browser's print dialog on it (printer, pages, copies). Where a frame
    // cannot print (some mobile browsers) the PDF opens in a new tab instead.
    // window.starlingPrinted (name, size, how) is what the Chrome test reads.
    print_pdf(namePointer, nameLength, bytesPointer, byteCount) {
      const name = utf8.decode(appBytes().subarray(namePointer, namePointer + nameLength));
      const bytes = appBytes().slice(bytesPointer, bytesPointer + byteCount);
      const url = URL.createObjectURL(new Blob([bytes], { type: 'application/pdf' }));
      const fallback = () => {
        window.starlingPrinted = { name, size: byteCount, how: 'tab' };
        window.open(url, '_blank');
      };
      document.getElementById('starling-print')?.remove();
      const frame = Object.assign(document.createElement('iframe'), { id: 'starling-print', src: url });
      frame.title = name;
      frame.style.cssText = 'position:fixed;right:0;bottom:0;width:1px;height:1px;border:0;opacity:0';
      frame.onload = () => {
        try {
          frame.contentWindow.focus();
          frame.contentWindow.print();
          window.starlingPrinted = { name, size: byteCount, how: 'frame' };
        } catch (e) {
          fallback();
        }
      };
      document.body.appendChild(frame);
      setTimeout(() => URL.revokeObjectURL(url), 600000);
    },
    set_reading(on) {
      document.body.classList.toggle('reading', !!on);
    },
    // A phone's blog post keeps its canvas the size of the window and lays the page's masthead and footer over it
    // (see the blog page's CSS): the app asks how much to leave. 0 when they are tucked away, or not overlaid.
    page_inset(edge) {
      if (!document.body.classList.contains('blogpost') || document.body.classList.contains('reading')) return 0;
      if (!window.matchMedia('(max-width:640px),(max-height:500px)').matches) return 0;
      const bar = document.querySelector(edge === 0 ? '.masthead' : '.colophon');
      return bar ? bar.getBoundingClientRect().height : 0;
    },
    set_title(pointer, length) {
      document.title = utf8.decode(appBytes().subarray(pointer, pointer + length));
      // Office marks unsaved work in its title ("Name • — Writer", "… — Slides")
      // — the one signal a tab has, since there is no recovery copy here:
      // leaving the page with it set asks first.
      unsaved = document.title.includes(' \u2022');
    },
    // The browser decodes what skwasm cannot (the light build has no
    // codecs). The bytes are copied out before returning — the app may
    // free them — and the bitmap becomes a texture in skwasm's context,
    // which is why the surface comes along.
    decode_image(requestId, bytes, length, surface) {
      const copy = appBytes().slice(bytes, bytes + length);
      createImageBitmap(new Blob([copy]), { premultiplyAlpha: 'premultiply' })
        .then((bitmap) => {
          const image = sk.image_createFromTextureSource(bitmap, bitmap.width, bitmap.height, surface);
          swift.starling_image_decoded(requestId, image, bitmap.width, bitmap.height);
        })
        .catch((error) => {
          console.warn('starling: image did not decode:', error.message);
          swift.starling_image_decoded(requestId, 0, 0, 0);
        });
    },
    request_frame() {
      const draw = () => requestAnimationFrame((now) => swift.starling_begin_frame(now));
      // Hold frames while a script's fonts download (at most 4 s from the
      // first), so a document is laid out once with its real faces.
      const hold = fontLoader?.holdForScripts?.();
      if (!hold) return draw();
      const log = (window.__starlingFontHolds ??= []);
      const began = performance.now();
      hold.then(() => { log.push(Math.round(performance.now() - began)); draw(); });
    },
    segment(builder) {
      const sp = sk.emscripten_stack_get_current();
      const outLength = sk._emscripten_stack_alloc(4);
      const data = sk.paragraphBuilder_getUtf8Text(builder, outLength);
      const length = skView().getUint32(outLength, true);
      sk._emscripten_stack_restore(sp);
      // slice, not subarray: TextDecoder refuses a view of shared memory.
      const text = data ? utf8.decode(skBytes().slice(data, data + length)) : '';

      for (const [granularity, set] of [
        ['grapheme', sk.paragraphBuilder_setGraphemeBreaksUtf16],
        ['word', sk.paragraphBuilder_setWordBreaksUtf16],
      ]) {
        const positions = [];
        const segmenter = new Intl.Segmenter([], { granularity });
        for (const s of segmenter.segment(text)) positions.push(s.index);
        positions.push(text.length);
        const buffer = sk.unicodePositionBuffer_create(positions.length);
        const base = sk.unicodePositionBuffer_getDataPointer(buffer);
        const v = skView();
        positions.forEach((p, i) => v.setUint32(base + i * 4, p, true));
        set(builder, buffer);
        sk.unicodePositionBuffer_free(buffer);
      }

      // Entry 0 is the break before the text and stays zeroed.
      const breaks = lineBreaks(text);
      const buffer = sk.lineBreakBuffer_create(breaks.length + 1);
      const base = sk.lineBreakBuffer_getDataPointer(buffer);
      const v = skView();
      breaks.forEach(([position, hard], i) => {
        v.setUint32(base + (i + 1) * 8, position, true);
        v.setInt32(base + (i + 1) * 8 + 4, hard ? HARD_LINE_BREAK : SOFT_LINE_BREAK, true);
      });
      sk.paragraphBuilder_setLineBreaksUtf16(builder, buffer);
      sk.lineBreakBuffer_free(buffer);
    },
  };

  // --- the network and the address bar (docs/plans/wiki.md W0). Each
  // answer copies into the app's memory through starling_alloc; the app
  // frees. Requests are same-origin by default, so the session cookie
  // rides along without the app knowing it exists.
  const bytesIn = (pointer, length) => appBytes().slice(pointer, pointer + length);
  const textIn = (pointer, length) => utf8.decode(appBytes().subarray(pointer, pointer + length));
  const handOver = (bytes) => {
    const pointer = bytes.length ? swift.starling_alloc(bytes.length) : 0;
    if (pointer) appBytes().set(bytes, pointer);
    return pointer;
  };
  host.http_request = async (id, methodPtr, methodLen, urlPtr, urlLen, headersPtr, headersLen, bodyPtr, bodyLen) => {
    const method = textIn(methodPtr, methodLen) || 'GET';
    const url = textIn(urlPtr, urlLen);
    const headers = {};
    for (const line of textIn(headersPtr, headersLen).split('\n')) {
      const colon = line.indexOf(':');
      if (colon > 0) headers[line.slice(0, colon).trim()] = line.slice(colon + 1).trim();
    }
    const body = bodyLen ? bytesIn(bodyPtr, bodyLen) : undefined;
    let status = 0, responseHeaders = new Uint8Array(0), responseBody = new Uint8Array(0);
    try {
      const response = await fetch(url, { method, headers, body, credentials: 'same-origin' });
      status = response.status;
      const lines = [];
      response.headers.forEach((value, name) => lines.push(`${name}: ${value}`));
      responseHeaders = encoder.encode(lines.join('\n'));
      responseBody = new Uint8Array(await response.arrayBuffer());
    } catch (error) {
      console.warn(`starling: ${method} ${url}: ${error}`);
      responseBody = encoder.encode(String(error));
    }
    swift.starling_http_done(id, status, handOver(responseHeaders), responseHeaders.length, handOver(responseBody), responseBody.length);
  };
  const sockets = new Map();
  host.socket_open = (id, urlPtr, urlLen) => {
    const url = new URL(textIn(urlPtr, urlLen), location.href);
    if (url.protocol === 'http:') url.protocol = 'ws:';
    if (url.protocol === 'https:') url.protocol = 'wss:';
    let socket;
    const report = (kind, bytes) => swift.starling_socket_event(id, kind, bytes ? handOver(bytes) : 0, bytes ? bytes.length : 0);
    try {
      socket = new WebSocket(url.href);
    } catch (error) {
      report(4, encoder.encode(String(error)));
      return;
    }
    socket.binaryType = 'arraybuffer';
    socket.onopen = () => report(0, null);
    socket.onmessage = (event) => {
      if (typeof event.data === 'string') report(1, encoder.encode(event.data));
      else report(2, new Uint8Array(event.data));
    };
    socket.onerror = () => report(4, null);
    socket.onclose = (event) => { sockets.delete(id); report(3, encoder.encode(`${event.code} ${event.reason || ''}`)); };
    sockets.set(id, socket);
  };
  host.socket_send = (id, pointer, length, text) => {
    const socket = sockets.get(id);
    if (!socket || socket.readyState !== WebSocket.OPEN) return;
    socket.send(text ? textIn(pointer, length) : bytesIn(pointer, length));
  };
  host.socket_close = (id) => { sockets.get(id)?.close(); sockets.delete(id); };
  // The on-screen keyboard's import must exist before the module is
  // instantiated; the page's hidden text field, which it drives, is made
  // once the app runs (below, with the input handlers).
  let softKeyboard = () => {};
  host.soft_keyboard = (show) => softKeyboard(show);
  // The caret's box (the canvas's CSS pixels): the hidden field goes there,
  // so the input method's candidate window opens beside the caret.
  let imeRect = () => {};
  host.ime_rect = (x, y, width, height) => imeRect(x, y, width, height);
  // Screen readers (a11y.js): the app sends its semantics tree and announcements; the layer is made once the
  // app runs, with the input handlers, and anything sent before that is kept until then.
  let a11y = null;
  let a11yEarly = null;
  host.a11y_tree = (pointer, length) => {
    const payload = textIn(pointer, length);
    if (a11y) a11y.tree(payload); else a11yEarly = payload;
  };
  host.announce = (pointer, length, priority) => { if (a11y) a11y.announce(textIn(pointer, length), priority); };
  // The system clipboard: text, HTML and a PNG picture. Writing needs a
  // user gesture, which ⌘C is; reading asks the browser's permission
  // (Chrome prompts once, Safari allows it from a gesture) and answers
  // empty when refused.
  host.clipboard_write = (pointer, length, htmlPointer, htmlLength, pngPointer, pngLength) => {
    const text = textIn(pointer, length);
    const html = htmlLength ? textIn(htmlPointer, htmlLength) : '';
    const png = pngLength ? appBytes().slice(pngPointer, pngPointer + pngLength) : null;
    const fail = (error) => console.warn(`starling: clipboard write: ${error}`);
    try {
      if ((html || png) && window.ClipboardItem && navigator.clipboard?.write) {
        const item = { 'text/plain': new Blob([text], { type: 'text/plain' }) };
        if (html) item['text/html'] = new Blob([html], { type: 'text/html' });
        if (png) item['image/png'] = new Blob([png], { type: 'image/png' });
        navigator.clipboard.write([new ClipboardItem(item)]).catch(() => navigator.clipboard.writeText(text).catch(fail));
      } else {
        navigator.clipboard?.writeText(text).catch(fail);
      }
    } catch (error) { fail(error); }
  };
  // The open document's text as hidden HTML (#starling-text) for screen
  // readers and crawlers: the canvas is a picture to them. A site build
  // writes the first page's into the shell; the app replaces it as the
  // reader moves between pages.
  host.set_document_text = (pointer, length) => {
    const payload = textIn(pointer, length);
    let content;
    if (payload.startsWith('!json\n')) {
      try {
        content = JSON.parse(payload.slice(6));
        if (content.version !== 1 || !Array.isArray(content.paragraphs)) throw new Error('unknown document text version');
      } catch (error) { console.warn('starling: could not read document text', error); return; }
    }
    let main = document.getElementById('starling-text');
    if (!main) {
      main = document.createElement('main');
      main.id = 'starling-text';
      main.className = 'starling-sr';
      document.body.append(main);
    }
    // The article changes with the page; the site's links (nav) stay.
    let article = document.getElementById('starling-article');
    if (!article) {
      article = document.createElement('article');
      article.id = 'starling-article';
      main.append(article);
    }
    if (content) {
      const nodes = [];
      const safeLink = value => {
        if (typeof value !== 'string' || /[\x00-\x1f\x7f]/.test(value)) return null;
        if (/^#p=[1-9][0-9]*$/.test(value)) return value;
        if (value.startsWith('/') && !value.startsWith('//') && !value.includes('\\')) {
          const url = new URL(value, location.href);
          if (url.origin === location.origin) return url.href;
          return null;
        }
        try {
          const url = new URL(value);
          return ['http:', 'https:', 'mailto:'].includes(url.protocol) ? url.href : null;
        } catch { return null; }
      };
      if (content.downloads) {
        const p = document.createElement('p'); p.className = 'starling-downloads';
        for (const [kind, label] of [['pdf', 'Download as PDF'], ['docx', 'Download as Word']]) {
          const path = content.downloads[kind];
          // Downloads are site-relative generated paths, never a new origin.
          if (typeof path !== 'string' || !path.startsWith('/') || path.startsWith('//')
            || path.includes('\\') || /[\x00-\x1f\x7f]/.test(path)) continue;
          if (p.childNodes.length) p.append(' · ');
          const a = document.createElement('a'); a.href = path; a.textContent = label; p.append(a);
        }
        // The page's history is an absolute https address (GitHub).
        const history = content.downloads.history;
        if (typeof history === 'string') {
          try {
            const url = new URL(history);
            if (url.protocol === 'https:') {
              if (p.childNodes.length) p.append(' · ');
              const h = document.createElement('a'); h.href = url.href; h.textContent = 'History'; p.append(h);
            }
          } catch {}
        }
        nodes.push(p);
      }
      const ids = new Set();
      for (const paragraph of content.paragraphs) {
        const level = paragraph.level;
        const p = document.createElement(Number.isInteger(level) && level >= 1 && level <= 3 ? `h${level}` : 'p');
        if (Number.isInteger(paragraph.id) && paragraph.id > 0 && paragraph.id <= 0xffffffff && !ids.has(paragraph.id)) {
          p.id = `p=${paragraph.id}`; ids.add(paragraph.id);
        }
        for (const span of paragraph.spans || []) {
          if (typeof span.text !== 'string') continue;
          const link = safeLink(span.link);
          if (link) {
            const a = document.createElement('a'); a.href = link; a.textContent = span.text; p.append(a);
          } else { p.append(document.createTextNode(span.text)); }
        }
        nodes.push(p);
      }
      if (typeof content.title === 'string') article.setAttribute('aria-label', content.title);
      article.replaceChildren(...nodes);
      return;
    }
    article.replaceChildren(...payload.split('\n').filter(l => l.length).map((line) => {
      // "@\t<pdf>\t<docx>": the page's downloads, as links.
      if (line.startsWith('@\t')) {
        const [, pdf, docx] = line.split('\t');
        const p = document.createElement('p');
        p.className = 'starling-downloads';
        const a = document.createElement('a'); a.href = pdf; a.textContent = 'Download as PDF';
        const b = document.createElement('a'); b.href = docx; b.textContent = 'Download as Word';
        p.append(a, ' · ', b);
        return p;
      }
      const tab = line.indexOf('\t');
      const level = tab >= 0 ? +line.slice(0, tab) : 0;
      const el = document.createElement(level >= 1 && level <= 3 ? `h${level}` : 'p');
      el.textContent = tab >= 0 ? line.slice(tab + 1) : line;
      return el;
    }));
  };
  // A link out of the app, in a new tab (a same-origin route goes
  // through push_route instead).
  host.open_url = (pointer, length) => {
    const url = textIn(pointer, length);
    try {
      // A page of this same site (the blog's front page) opens in this tab; anything else in a new one.
      if (new URL(url, location.href).origin === location.origin) location.assign(url);
      else window.open(url, '_blank', 'noopener');
    } catch (error) { console.warn(`starling: open ${url}: ${error}`); }
  };
  host.copy_location = () => {
    navigator.clipboard?.writeText(location.href).catch((error) => console.warn(`starling: clipboard: ${error}`));
  };
  // A read takes every flavour on offer (read(): text, HTML, a PNG), so a
  // paste from another app keeps its formatting; where read() is missing
  // or refused, the text alone (readText()). The answer is three uint32
  // lengths and the bytes (starling_clipboard_data).
  host.clipboard_read = (id) => {
    const answer = ({ text = '', html = '', png = null } = {}) => {
      const t = encoder.encode(text), h = encoder.encode(html), p = png ?? new Uint8Array(0);
      const bytes = new Uint8Array(12 + t.length + h.length + p.length);
      const head = new DataView(bytes.buffer);
      head.setUint32(0, t.length, true); head.setUint32(4, h.length, true); head.setUint32(8, p.length, true);
      bytes.set(t, 12); bytes.set(h, 12 + t.length); bytes.set(p, 12 + t.length + h.length);
      transfer(bytes, (pointer, length) => swift.starling_clipboard_data(id, pointer, length));
    };
    const read = async () => {
      if (navigator.clipboard?.read) {
        try {
          const out = { text: '', html: '', png: null };
          for (const item of await navigator.clipboard.read()) {
            for (const type of item.types) {
              const blob = await item.getType(type);
              if (type === 'text/plain' && !out.text) out.text = await blob.text();
              else if (type === 'text/html' && !out.html) out.html = await blob.text();
              else if (type === 'image/png' && !out.png) out.png = new Uint8Array(await blob.arrayBuffer());
            }
          }
          return out;
        } catch (error) { /* refused or unsupported: the text alone */ }
      }
      if (!navigator.clipboard?.readText) throw new Error('no clipboard');
      return { text: await navigator.clipboard.readText() };
    };
    read().then(answer).catch(() => answer());
  };
  host.push_route = (pointer, length, replace) => {
    const route = textIn(pointer, length);
    try {
      if (replace) history.replaceState({ starling: route }, '', route);
      else history.pushState({ starling: route }, '', route);
    } catch (error) {
      console.warn(`starling: route ${route}: ${error}`);
    }
  };
  window.addEventListener('popstate', () => {
    const route = location.pathname + location.search + location.hash;
    transfer(encoder.encode(route), (pointer, length) => swift.starling_route_changed(pointer, length));
  });

  // --- the Swift module
  const timers = new Map();
  host.set_timeout = (id, milliseconds) => {
    timers.set(id, setTimeout(() => {
      timers.delete(id);
      swift.starling_timer_fired(id);
    }, milliseconds));
  };
  host.now = () => performance.now();
  host.timezone_offset = seconds => new Date(seconds * 1000).getTimezoneOffset() * 60;

  let fontLoader;
  // Families still downloading: a script that exports or measures waits
  // for 0, since a line is laid out again when its face arrives.
  let fontsPending = 0;
  host.request_font = (pointer, length) => {
    // "family", or "family\x1fN" for a bold (1) or italic (2) face.
    const [family, style] = utf8.decode(appBytes().subarray(pointer, pointer + length)).split('\x1f');
    fontLoader.request(family, Number(style) || 0);
  };
  // Characters of a script the app's text has no face for: fonts.tsv's script
  // name ("cjk-sc", "arabic"). A manifest without that script ignores it.
  host.request_script = (pointer, length) => {
    fontLoader.requestScript(utf8.decode(appBytes().subarray(pointer, pointer + length)));
  };

  host.script_pending = (pointer, length) =>
    fontLoader.scriptPending(utf8.decode(appBytes().subarray(pointer, pointer + length))) ? 1 : 0;
  host.glyph_pending = (pointer, length, codePoint) =>
    fontLoader.glyphPending(utf8.decode(appBytes().subarray(pointer, pointer + length)), codePoint) ? 1 : 0;

  // (Counted from the request, synchronously: an export that has just laid
  // its text out asks this before it writes.)
  host.fonts_pending = () => fontsPending;

  // Starling's additions to skwasm (lib/web_ui/skwasm/pdf.cpp, and
  // text/paragraph_style.cpp's fractional line heights, text_style.cpp's
  // horizontal scale) exist only in a
  // skwasm built from our engine. With Google's published one each is
  // bound to a function that answers 0 — what the export itself returns
  // when it fails — so the app still starts and only that feature is off.
  const skImports = { ...sk };
  for (const name of ['pdf_write', 'paragraphStyle_setFractionalLineHeights', 'textStyle_setScaleX', 'textStyle_setBaselineShift', 'paragraphStyle_addLineIndent', 'textStyle_setMetricsOverride', 'paragraph_getGlyphInkBounds', 'paragraph_getGlyphPath', 'paragraphStyle_setFitReserve', 'typeface_createWithIndex']) {
    if (typeof skImports[name] !== 'function') skImports[name] = () => 0;
  }
  let compiled;
  try { compiled = await appModule; } catch (error) { stage('failed', `download or compile: ${error?.message || error}`); throw error; }
  stage('instantiate');
  const instance = await WebAssembly.instantiate(compiled, {
    wasi_snapshot_preview1: makeWasi(() => swift.memory, args),
    skwasm: skImports,
    starling: host,
  });
  swift = instance.exports;
  swift._initialize();

  // --- fonts, before the app builds its first frame. skwasm cannot see
  // system fonts: eager faces are fetched and handed over as bytes, written
  // straight into an SkData in skwasm's memory. A font may be registered
  // under several family names — the first entry is also given skwasm's
  // fallback name, so text in a family nobody loaded still draws.
  const registerFont = (bytes, family, faceIndex = -1) => {
    const data = sk.skData_create(bytes.length);
    skBytes().set(bytes, sk.skData_getPointer(data));
    const name = encoder.encode(family ?? '');
    const namePointer = name.length ? swift.starling_alloc(name.length) : 0;
    if (namePointer) appBytes().set(name, namePointer);
    const ok = swift.starling_font_loaded(data, namePointer, name.length);
    if (namePointer) swift.starling_free(namePointer);
    if (!ok) throw new Error(`starling: font for '${family}' did not parse`);
  };
  // The faces of one downloaded file (a collection: 19 MB for five CJK
  // faces), registered from ONE copy of its bytes in skwasm's memory.
  const registerFile = (bytes, faces) => {
    const data = sk.skData_create(bytes.length);
    skBytes().set(bytes, sk.skData_getPointer(data));
    try {
      for (const { family, index } of faces) {
        const name = encoder.encode(family);
        const namePointer = swift.starling_alloc(name.length);
        appBytes().set(name, namePointer);
        const ok = swift.starling_font_face_loaded(data, namePointer, name.length, index);
        swift.starling_free(namePointer);
        if (!ok) throw new Error(`starling: face ${index} for '${family}' did not parse`);
      }
    } finally { sk.skData_dispose(data); }
  };
  // `fonts` is a list of {url, families}, or the URL of a JSON file holding
  // one (build/web-app.sh writes fonts/manifest.json). An empty families
  // list registers the face under the family name inside the file.
  onPhase?.('Preparing fonts…');
  fonts = await fontFiles;
  // Register in manifest order so fallback choice is independent of network timing.
  const defaultFamily = fonts[0]?.families[0];
  for (const { families, bytes } of fonts) {
    if (families.length === 0) registerFont(bytes, null);
    for (const family of families) registerFont(bytes, family);
    if (defaultFamily && families.includes(defaultFamily)) registerFont(bytes, SKWASM_FALLBACK_FAMILY);
  }
  // Glyph fallback: the families marked `fallback` are tried, in manifest
  // order, for characters the requested family lacks (⌘ in a UI face). A
  // deferred one (Noto Sans SC) joins when a document has it fetched.
  const registerFallback = (family) => {
    const name = encoder.encode(family);
    const pointer = swift.starling_alloc(name.length);
    appBytes().set(name, pointer);
    swift.starling_font_fallback(pointer, name.length);
    swift.starling_free(pointer);
  };
  for (const { families, fallback } of fonts) {
    if (fallback) registerFallback(families[0]);
  }

  const manifest = await fontManifest;
  if (manifest.some(entry => entry.lazy) && !swift.starling_fonts_changed) {
    throw new Error('starling: deferred fonts require a rebuilt app.wasm');
  }
  if (manifest.some(entry => entry.faces) && !swift.starling_font_face_loaded) {
    throw new Error('starling: script fonts require a rebuilt app.wasm');
  }
  // Before main there is nothing to lay out again.
  let running = false;
  fontLoader = createFontLoader(manifest, {
    fetchBytes: (url, entry) => {
      const early = earlyFonts.get(url);
      earlyFonts.delete(url);
      return early ?? fetchFontBytes(entry, url);
    },
    register: registerFont,
    registerFile,
    changed: families => {
      if (!running) return;
      if (!families?.length || !swift.starling_fonts_changed_for) return swift.starling_fonts_changed();
      const names = encoder.encode(families.join('\n'));
      const pointer = swift.starling_alloc(names.length);
      appBytes().set(names, pointer);
      swift.starling_fonts_changed_for(pointer, names.length);
      swift.starling_free(pointer);
    },
    status: state => { fontsPending = state.pending.length; onFontStatus?.(state); },
  });
  // What the faces already in draw, for a character they may lack.
  if (postFaces.length) for (const font of fonts) fontLoader.covers(font, font.bytes);
  // The glyph-fallback chain of the script fonts, declared now in table order
  // (not as files arrive): a family nobody has loaded yet resolves to nothing
  // and is skipped, so which face a character gets never depends on timing.
  for (const family of fontLoader.fallbackChain()) {
    const name = encoder.encode(family);
    const pointer = swift.starling_alloc(name.length);
    appBytes().set(name, pointer);
    swift.starling_font_fallback(pointer, name.length);
    swift.starling_free(pointer);
  }
  // After the chain: a whole face behind a subset comes before the symbols.
  for (const entry of manifest) if (entry.siteFallback) registerFallback(entry.families[0]);
  // The early first-paint download (above) joins the loader now, and the
  // full face follows it.
  if (typedScript && fontLoader.hasFirstPaint(typedScript)) {
    fontLoader.loadFirstPaint(typedScript)
      .then(() => fontLoader.requestScript(typedScript))
      .catch(error => console.warn('starling: font download failed', error));
  }

  const transfer = (bytes, callback) => {
    const pointer = swift.starling_alloc(bytes.length);
    try { appBytes().set(bytes, pointer); return callback(pointer, bytes.length); }
    finally { swift.starling_free(pointer); }
  };
  if (initialRoute) transfer(encoder.encode(initialRoute), (pointer, length) => swift.starling_initial_route(pointer, length));
  for (const file of await startupFiles) {
    transfer(encoder.encode(file.name), (name, nameLength) =>
      transfer(file.bytes, (pointer, length) => swift.starling_startup_file(name, nameLength, pointer, length)));
  }
  for (const row of await recoveryOffers) {
    if (!swift.starling_recovery_offer || !row.bytes?.byteLength) continue;
    transfer(encoder.encode(`${row.id}\n${row.kind}\n${row.name}`), (meta, metaLength) =>
      transfer(row.bytes, (pointer, length) => swift.starling_recovery_offer(meta, metaLength, pointer, length)));
  }
  const recent = await recentNames;
  if (recent.length && swift.starling_recent_names) {
    transfer(encoder.encode(recent.join('\n')), (pointer, length) => swift.starling_recent_names(pointer, length));
  }
  // The page going out of sight (tab switch, close, phone app switch) writes the
  // recovery copy now instead of on the 2-second timer, which a close cuts short.
  const pageHidden = () => swift.starling_page_hidden?.();
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') pageHidden();
  });
  window.addEventListener('pagehide', pageHidden);

  // --- size, before the app mounts, so its first layout is the real one.
  const resize = () => {
    const ratio = canvasRatio({
      dpr: window.devicePixelRatio,
      coarse: window.matchMedia?.('(pointer: coarse)').matches,
      // (window.screen: `screen` here is the bitmap renderer's context, see the top of this function.)
      screenWidth: window.screen.width,
      screenHeight: window.screen.height,
    });
    // A phone's keyboard shrinks the visual viewport, not the layout one:
    // size the canvas to what is actually visible so the app lays out
    // above the keyboard instead of under it.
    const visual = window.visualViewport;
    const readingText = document.body.classList.contains('starling-publication')
      && !document.body.classList.contains('starling-interactive');
    const keyboardHeight = visual ? keyboardCanvasHeight({
      readingText, visualHeight: visual.height, innerHeight: window.innerHeight, scale: visual.scale,
    }) : null;
    if (keyboardHeight !== null) {
      canvas.style.height = `${keyboardHeight}px`;
      window.scrollTo(0, 0);
    } else {
      canvas.style.height = '';
    }
    const { width, height } = canvas.getBoundingClientRect();
    canvas.width = Math.max(1, Math.round(width * ratio));
    canvas.height = Math.max(1, Math.round(height * ratio));
    swift.starling_resize(width, height, ratio);
  };
  resize();
  new ResizeObserver(resize).observe(canvas);
  window.visualViewport?.addEventListener('resize', resize);

  // --- the app's main. It mounts the widget tree and returns.
  await Promise.all([...laterHere].flatMap(entry => entry.families.map(family => fontLoader.load(family, entry.style).catch(() => {}))));
  stage('first-frame');
  onPhase?.('Drawing document…');
  running = true;
  swift.__main_argc_argv(0, 0);
  later.then(entries => { for (const entry of entries) for (const family of entry.families) fontLoader.request(family, entry.style); })
    .catch(() => {});

  // --- input. Event numbers are WebHost.PointerEvent's.
  const MOVE = 0, DOWN = 1, UP = 2, LEAVE = 3, CANCEL = 4;
  const KINDS = { touch: 0, mouse: 1, pen: 2 };
  // Safari on iOS reports a touch's pointerup (and cancel) at (0, 0), so a
  // tap would lift at the canvas's corner: the finger's last known place
  // stands in for a lift with no position.
  const lastAt = new Map();
  const pointer = (event) => (dom) => {
    const box = canvas.getBoundingClientRect();
    let x = dom.clientX - box.left, y = dom.clientY - box.top;
    if (event === UP || event === CANCEL) {
      const last = lastAt.get(dom.pointerId);
      if (last && dom.pointerType === 'touch' && dom.clientX === 0 && dom.clientY === 0) [x, y] = last;
      lastAt.delete(dom.pointerId);
    } else if (event !== LEAVE) {
      lastAt.set(dom.pointerId, [x, y]);
    }
    if (event === DOWN) { try { canvas.setPointerCapture(dom.pointerId); } catch (_) { /* a pointer the page no longer has (a synthetic or already-lifted one) */ } }
    swift.starling_pointer(event, dom.pointerId, KINDS[dom.pointerType] ?? 1, x, y, dom.buttons, dom.timeStamp);
    dom.preventDefault();
  };
  canvas.addEventListener('pointermove', pointer(MOVE));
  canvas.addEventListener('pointerdown', pointer(DOWN));
  canvas.addEventListener('pointerup', pointer(UP));
  canvas.addEventListener('pointerleave', pointer(LEAVE));
  canvas.addEventListener('pointercancel', pointer(CANCEL));
  canvas.addEventListener('contextmenu', (dom) => dom.preventDefault());

  // Keys. The framework wants what every engine embedder gives it: a
  // physical id (the key's position, from `code`), a logical id (its
  // meaning, from `key`), and the character it types, if any. The two
  // tables are the web engine's own. A key neither knows gets an id in the
  // "web" plane made from the name, as Flutter's web engine does, so that
  // down and up at least agree.
  const WEB_PLANE = 0x1700000000n;
  const hashName = (name) => {
    let h = 0;
    for (const c of name) h = (h * 31 + c.codePointAt(0)) & 0xffffffff;
    return WEB_PLANE + BigInt(h >>> 0);
  };
  const KEY_DOWN = 0, KEY_UP = 1, KEY_REPEAT = 2;
  const pressed = new Set();
  const key = (dom) => {
    if (!captureTab && dom.key === "Tab") return;
    const physical = BigInt(PHYSICAL.get(dom.code) ?? 0) || hashName(dom.code || dom.key);
    const isCharacter = dom.key.length === 1 || [...dom.key].length === 1;
    let logical = LOGICAL.get(dom.key);
    if (logical === undefined && LOGICAL_BY_LOCATION.has(dom.key)) {
      logical = LOGICAL_BY_LOCATION.get(dom.key)[dom.location] ?? LOGICAL_BY_LOCATION.get(dom.key)[0];
    }
    if (logical === undefined && isCharacter) {
      // Printable: the code point of the lower-case character, Flutter's
      // "unicode plane".
      logical = BigInt(dom.key.toLowerCase().codePointAt(0));
    }
    if (logical === undefined) logical = hashName(dom.key);

    let type;
    if (dom.type === 'keyup') {
      if (!pressed.has(dom.code)) return;  // an up we never saw the down of
      pressed.delete(dom.code);
      type = KEY_UP;
    } else {
      type = pressed.has(dom.code) ? KEY_REPEAT : KEY_DOWN;
      pressed.add(dom.code);
    }
    // The character typed, on down and repeat, unless a modifier makes
    // it a shortcut rather than text.
    const character = type !== KEY_UP && isCharacter && !dom.ctrlKey && !dom.metaKey ? dom.key : '';
    const bytes = encoder.encode(character);
    const pointer = bytes.length ? swift.starling_alloc(bytes.length) : 0;
    if (pointer) appBytes().set(bytes, pointer);
    const used = swift.starling_key(type, physical, logical, pointer, bytes.length, dom.timeStamp);
    if (pointer) swift.starling_free(pointer);
    // A key without Ctrl or Cmd is always the app's, so Tab and Space do not
    // scroll or move focus out of the canvas. A shortcut is the app's when
    // the app used it (Ctrl+S saves the document, not the page; Ctrl+P, O, F,
    // H, D, L, K, E, J, U likewise); one it did not use stays the browser's
    // (Ctrl+T, reload with Ctrl+Shift+R, zoom). Chrome never lets a page take
    // Ctrl+N, Ctrl+T or Ctrl+W outside an installed app's window.
    if (used || (!dom.metaKey && !dom.ctrlKey)) dom.preventDefault();
  };
  canvas.tabIndex = 0;
  canvas.addEventListener('keydown', key);
  canvas.addEventListener('keyup', key);

  // The on-screen keyboard. A canvas cannot summon one: a phone shows its
  // keyboard only for an editable element, so a hidden textarea stands in
  // for the app's focused text field. The app asks for it (SoftKeyboard
  // .show → host.soft_keyboard) when a field takes focus and lets it go
  // when focus moves elsewhere. Hardware keys typed into it go down the
  // key path above; what the browser composes — a phone's keyboard, an
  // input method, a paste — arrives as text and is delivered as typed
  // characters through starling_text. The field itself is kept empty: it
  // is a conduit, not a copy of the document.
  const ime = document.createElement('textarea');
  ime.id = 'starling-ime';
  ime.setAttribute('autocapitalize', 'off');
  ime.setAttribute('autocomplete', 'off');
  ime.setAttribute('autocorrect', 'off');
  ime.setAttribute('aria-hidden', 'true');
  ime.spellcheck = false;
  ime.tabIndex = -1;
  // 16px: iOS zooms the page in to focus anything smaller. At the top,
  // where iOS has no reason to scroll the page to reveal it.
  ime.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:1px;opacity:0;font-size:16px;border:0;padding:0;margin:0;resize:none;overflow:hidden;';
  document.body.append(ime);
  let keyboardWanted = false;
  let composing = false;
  const focusInput = () => (keyboardWanted ? ime : canvas).focus({ preventScroll: true });
  softKeyboard = (show) => {
    keyboardWanted = !!show;
    if (!show) ime.blur();
    focusInput();
  };
  // A named key, pressed and released, through the same path a real one takes.
  const tap = (name) => {
    for (const type of ['keydown', 'keyup']) {
      key({ type, key: name, code: name, location: 0, timeStamp: performance.now(), preventDefault() {} });
    }
  };
  const sendText = (text) => {
    if (!text) return;
    const lines = text.split(/\r\n|\r|\n/);
    lines.forEach((line, i) => {
      if (i) tap('Enter');
      if (line) transfer(encoder.encode(line), (pointer, length) => swift.starling_text(pointer, length, performance.now()));
    });
  };
  // A key the browser is composing with (keyCode 229, "Process",
  // "Unidentified") is the input method's; its result arrives as text.
  const imeOwns = (dom) => dom.isComposing || dom.keyCode === 229 || dom.key === 'Process' || dom.key === 'Unidentified';
  ime.addEventListener('keydown', (dom) => { if (!imeOwns(dom)) key(dom); });
  ime.addEventListener('keyup', (dom) => { if (!imeOwns(dom)) key(dom); });
  imeRect = (x, y, width, height) => {
    const box = canvas.getBoundingClientRect();
    ime.style.left = `${Math.round(box.left + x)}px`;
    ime.style.top = `${Math.round(box.top + y)}px`;
    // The field's line is the caret's, so the candidate window sits under
    // it; never under 16px (iOS zooms the page to focus a smaller field).
    ime.style.height = `${Math.max(1, Math.round(height))}px`;
    ime.style.width = `${Math.max(1, Math.round(width))}px`;
  };
  // The marked text as the input method composes it, drawn by the field
  // inline (starling_compose); compositionend commits it, or with no text
  // (Escape) takes it away.
  const compose = (text, cursor) => {
    const bytes = encoder.encode(text);
    const pointer = bytes.length ? swift.starling_alloc(bytes.length) : 0;
    if (pointer) appBytes().set(bytes, pointer);
    swift.starling_compose?.(pointer, bytes.length, cursor);
    if (pointer) swift.starling_free(pointer);
  };
  // An input method starting is the cue that CJK characters are coming:
  // the first-paint cut of the face is fetched now, not after the first
  // character is laid out.
  const imeScript = cjkScriptOf(navigator.languages ?? [navigator.language]) ?? 'cjk-sc';
  let composeFrom = 0, marked = '';
  ime.addEventListener('compositionstart', () => {
    composing = true;
    composeFrom = ime.selectionStart ?? 0;
    marked = '';
    if (fontLoader?.hasFirstPaint(imeScript)) {
      fontLoader.loadFirstPaint(imeScript).catch(error => console.warn('starling: font download failed', error));
    }
  });
  // compositionupdate comes before the field holds the new marked text, so
  // its selection is the previous step's: the caret goes to the end of the
  // marked text, and the input event after it moves the caret back if the
  // input method placed it inside (a Japanese clause being converted).
  ime.addEventListener('compositionupdate', (dom) => {
    marked = dom.data ?? '';
    compose(marked, marked.length);
  });
  ime.addEventListener('input', () => {
    if (!composing || !marked) return;
    const cursor = (ime.selectionEnd ?? 0) - composeFrom;
    if (Number.isInteger(cursor) && cursor >= 0 && cursor < marked.length) compose(marked, cursor);
  });
  ime.addEventListener('compositionend', (dom) => {
    composing = false;
    marked = '';
    if (dom.data) sendText(dom.data); else compose('', 0);
    ime.value = '';
  });
  ime.addEventListener('beforeinput', (dom) => {
    if (dom.isComposing || composing) return;  // the input method's, until compositionend
    switch (dom.inputType) {
      case 'insertText': case 'insertReplacementText': case 'insertFromComposition':
        sendText(dom.data ?? ''); break;
      case 'insertFromPaste': case 'insertFromDrop':
        sendText(dom.data ?? dom.dataTransfer?.getData('text/plain') ?? ''); break;
      case 'insertLineBreak': case 'insertParagraph': tap('Enter'); break;
      case 'deleteContentBackward': case 'deleteWordBackward': case 'deleteSoftLineBackward': tap('Backspace'); break;
      case 'deleteContentForward': case 'deleteWordForward': case 'deleteSoftLineForward': tap('Delete'); break;
      default: break;
    }
    dom.preventDefault();
  });
  ime.addEventListener('input', () => { if (!composing) ime.value = ''; });
  // Focus follows the tap: a phone raises its keyboard only from a user
  // gesture, so the field is focused here, inside the gesture, once the
  // app has had the pointer event and asked.
  canvas.addEventListener('pointerdown', focusInput);
  canvas.addEventListener('pointerup', focusInput);
  canvas.focus();
  a11y = createA11y({ canvas, ime, swift });
  if (a11yEarly !== null) { a11y.tree(a11yEarly); a11yEarly = null; }
  // Keys held while the tab loses focus never send an up; release them.
  window.addEventListener('blur', () => {
    for (const code of [...pressed]) key({ type: 'keyup', code, key: 'Unidentified', location: 0, timeStamp: performance.now() });
  });
  canvas.addEventListener('wheel', (dom) => {
    const box = canvas.getBoundingClientRect();
    // deltaMode 1 is lines, 2 is pages; the framework wants pixels.
    const unit = dom.deltaMode === 1 ? 16 : dom.deltaMode === 2 ? box.height : 1;
    swift.starling_scroll(
      0, dom.clientX - box.left, dom.clientY - box.top,
      dom.deltaX * unit, dom.deltaY * unit, dom.timeStamp);
    dom.preventDefault();
  }, { passive: false });

  // A debugging door for scripts: `starling.debug('layout')` in Office
  // returns the document's lines and pages as text, the same text
  // `OfficeApp --layout` prints natively. null for a kind the app does
  // not answer.
  const debug = (kind) => {
    const name = encoder.encode(kind);
    const namePointer = swift.starling_alloc(name.length);
    appBytes().set(name, namePointer);
    const lengthPointer = swift.starling_alloc(4);
    const pointer = swift.starling_debug(namePointer, name.length, lengthPointer);
    swift.starling_free(namePointer);
    let text = null;
    if (pointer) {
      const length = new DataView(swift.memory.buffer).getInt32(lengthPointer, true);
      text = utf8.decode(appBytes().subarray(pointer, pointer + length));
      swift.starling_free(pointer);
    }
    swift.starling_free(lengthPointer);
    return text;
  };

  // What the page holds, in MB, for a phone's memory budget: `starling.memory()`
  // in a console, and logged once the first frame is up.
  const memory = () => {
    const mb = (n) => Math.round((n || 0) / 1048576);
    return {
      appMemory: mb(swift.memory.buffer.byteLength),
      skwasmMemory: mb(skwasm.wasmMemory.buffer.byteLength),
      canvasBacking: mb(canvas.width * canvas.height * 4),
      jsHeap: mb(performance.memory?.usedJSHeapSize),
    };
  };
  setTimeout(() => console.info('starling: memory (MB)', JSON.stringify(memory())), 5000);
  return { memory, skwasm, swift, debug, a11y, fontsPending: () => fontsPending, loadFonts: families => Promise.all(families.map(fontLoader.load)), retryFonts: fontLoader.retry };
}

// Recent files (docs/plans/web-parity.md item 3): a tab has no paths, so the
// page keeps each document opened or saved, by name, in IndexedDB: `recent`
// holds {name, time, size} (read at start, cheap), `recentBytes` the copy and,
// where the browser gave one (File System Access API), the file's handle, so
// a file reopened from Recent saves back in place without a picker.
// Newest 20 and 200 MB at most; the oldest go first, the newest always stays.
// (Its own database: the recovery copies' has its own versioning.)
const RECENT_ROWS = 20;
const RECENT_BYTES = 200 * 1024 * 1024;
let recentDatabase;
function recentDb() {
  recentDatabase ??= new Promise((resolve, reject) => {
    if (!globalThis.indexedDB) return reject(new Error('no IndexedDB'));
    const request = indexedDB.open('starling-office-recent', 1);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains('recent')) db.createObjectStore('recent', { keyPath: 'name' });
      if (!db.objectStoreNames.contains('recentBytes')) db.createObjectStore('recentBytes', { keyPath: 'name' });
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  return recentDatabase;
}

function recentRequest(mode, work) {
  return recentDb().then(db => new Promise((resolve, reject) => {
    const transaction = db.transaction(['recent', 'recentBytes'], mode);
    const result = work(transaction.objectStore('recent'), transaction.objectStore('recentBytes'));
    transaction.oncomplete = () => resolve(result?.result);
    transaction.onerror = () => reject(transaction.error);
  }));
}

async function loadRecentNames() {
  const rows = await recentRequest('readonly', meta => meta.getAll());
  return (rows ?? []).sort((a, b) => b.time - a.time).map(row => row.name);
}

async function keepRecent(name, bytes, handle) {
  await recentRequest('readwrite', (meta, copies) => {
    meta.put({ name, time: Date.now(), size: bytes.byteLength });
    copies.put(handle ? { name, bytes, handle } : { name, bytes });
    const all = meta.getAll();
    all.onsuccess = () => {
      let total = 0;
      all.result.sort((a, b) => b.time - a.time).forEach((row, index) => {
        total += row.size;
        if (index > 0 && (index >= RECENT_ROWS || total > RECENT_BYTES)) {
          meta.delete(row.name);
          copies.delete(row.name);
        }
      });
    };
  });
}

// {bytes, handle}: through the kept file handle when the user lets us (asked
// once, here: Save then writes without asking), with its number for
// write_file; else the copy, handle 0. Null when neither is there.
async function openRecent(name) {
  const row = await recentRequest('readonly', (meta, copies) => copies.get(name));
  if (row?.handle) {
    try {
      const mode = { mode: 'readwrite' };
      if (await row.handle.queryPermission(mode) === 'granted'
          || await row.handle.requestPermission(mode) === 'granted') {
        const file = await row.handle.getFile();
        return { bytes: new Uint8Array(await file.arrayBuffer()), handle: keepFileHandle(row.handle) };
      }
    } catch (error) {
      // Moved or deleted since, or no permission prompt possible: the copy.
      console.warn('starling: recent file handle:', error);
    }
  }
  if (row?.bytes?.byteLength) return { bytes: row.bytes, handle: 0 };
  // A list row whose copy is gone (storage evicted it): drop it.
  await recentRequest('readwrite', (meta, copies) => { meta.delete(name); copies.delete(name); });
  return null;
}
