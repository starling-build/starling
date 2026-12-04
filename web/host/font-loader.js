// Deferred fonts are fetched as a unit so regular/bold/italic metrics arrive
// together. Keep successful files across retries; never cache a failed request.
//
// An entry is one DOWNLOAD. A plain file has `families` (aliases). A script
// file or a collection has `faces` [{index, family}] — `index` -1 for a plain
// file — and `scripts` (the character scripts it is the glyph fallback for, as
// Resources/fonts/fonts.tsv names them: cjk-sc, arabic…), `weight` (400 | 700),
// `order` (position in the glyph-fallback chain, 0 = not in it) and `gzip`
// (fetch url + '.gz' and inflate it here: GitHub Pages sends no
// Content-Encoding for fonts). docs/plans/web-lazy-fonts.md has the design.
//
// An entry with `firstPaint` is a small cut of a script's face (the common CJK
// characters, build/tools/subset-web-cjk.py). It is fetched alongside the
// script's files, sits last in the fallback chain, and once in, the characters
// it has are drawn while the full file downloads (`glyphPending`).
//
// A weight-700 entry is never fetched because its family was NAMED (a Bold
// CJK collection is 20 MB) — only by `loadScript(script, {bold: true})`.
//
// `registerFile(bytes, faces)` takes all of a collection's faces at once, to
// share one copy of the bytes; without it `register(bytes, family, faceIndex)`
// runs once per face.
export async function fetchAssetResponse(url, immutable = false) {
  let response = await fetch(url, immutable ? {cache:'force-cache'} : undefined);
  // A cached 404 during deployment must not become a permanent startup error.
  if (!response.ok && immutable) response = await fetch(url, {cache:'reload'});
  return response;
}

// A plain face's style from its file name: 1 bold (or semibold), 2 italic.
export function styleOf(url) {
  const name = url.split('/').pop().split('?')[0].replace(/\.[^.]*$/, '');
  const suffix = name.slice(name.indexOf('-') + 1);
  return (/bold/i.test(suffix) ? 1 : 0) | (/italic|oblique/i.test(suffix) ? 2 : 0);
}

// A site post's page names the faces it draws (`<meta name="starling-faces">`,
// file names without the extension). Those are fetched before the app starts;
// every other plain face, the UI's included, waits until text asks for its
// family, and then only the style asked for. Script files and collections keep
// their own rules. With no names (not a post) the manifest is unchanged.
export function postManifest(entries, faces) {
  if (!faces.length) return entries;
  const listed = new Set(faces);
  const out = entries.map(entry => {
    if (entry.faces || entry.scripts || entry.firstPaint || !entry.families?.length) return entry;
    const name = entry.url.split('/').pop().replace(/\.[^.]*$/, '');
    const post = { ...entry, perStyle: true, style: styleOf(entry.url), lazy: !listed.has(name) };
    // The eager glyph fallback (DejaVu Sans: arrows, box drawing, ⌘) comes
    // when a symbol is first drawn; the app declares its name at start-up.
    if (entry.fallback && !entry.lazy && post.lazy) Object.assign(post, { scripts: ['symbols'], weight: 400, siteFallback: true });
    return post;
  });
  // The first eager face is also what a style with no family gets.
  const first = out.findIndex(entry => !entry.lazy && entry.url.endsWith('/Carlito-Regular.ttf'));
  if (first > 0) out.unshift(...out.splice(first, 1));
  return out;
}

// A plain font: the Brotli copy when the entry has one and the browser can
// inflate it, else the gzip copy (`gzipped`: Chrome 158 has no Brotli
// DecompressionStream, and GitHub Pages sends a .ttc uncompressed), else the
// original. A `url` other than the entry's own (its '.gz') is fetched as is.
// Only content-addressed product assets (`immutable`) may bypass cache
// revalidation.
export async function fetchFontBytes(entry, url = entry.url) {
  const copies = [];
  if (url === entry.url) {
    for (const [path, format] of [[entry.brotli, 'brotli'], [entry.gzipped, 'gzip']]) {
      if (!path) continue;
      try { new DecompressionStream(format); copies.push([path, format]); } catch { /* not in this browser */ }
    }
  }
  for (const [path, format] of copies) {
    try {
      const response = await fetchAssetResponse(path, entry.immutable);
      if (!response.ok) throw new Error(`${path}: ${response.status}`);
      return new Uint8Array(await new Response(response.body.pipeThrough(new DecompressionStream(format))).arrayBuffer());
    } catch (error) {
      console.warn('starling: compressed font unavailable; trying the next copy', error);
    }
  }
  const response = await fetchAssetResponse(url, entry.immutable);
  if (!response.ok) throw new Error(`${url}: ${response.status}`);
  return new Uint8Array(await response.arrayBuffer());
}

export async function inflateGzip(bytes) {
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

// The code points a font's cmap maps to a glyph (an OpenType/TrueType file,
// not a collection): format 12 when there is one, else format 4.
export function cmapCodepoints(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const out = new Set();
  let cmap = -1;
  for (let i = 0, n = view.getUint16(4); i < n; i++) {
    const record = 12 + 16 * i;
    if (view.getUint32(record) === 0x636d6170) cmap = view.getUint32(record + 8); // 'cmap'
  }
  if (cmap < 0) return out;
  let best = -1, bestFormat = 0;
  for (let i = 0, n = view.getUint16(cmap + 2); i < n; i++) {
    const record = cmap + 4 + 8 * i;
    const platform = view.getUint16(record), encoding = view.getUint16(record + 2);
    if (platform === 1) continue; // Mac Roman
    if (platform === 3 && encoding !== 1 && encoding !== 10) continue;
    const at = cmap + view.getUint32(record + 4), format = view.getUint16(at);
    if ((format === 12 || format === 4) && format > bestFormat) { best = at; bestFormat = format; }
  }
  if (bestFormat === 12) {
    for (let g = 0, n = view.getUint32(best + 12); g < n; g++) {
      const group = best + 16 + 12 * g;
      const start = view.getUint32(group), end = view.getUint32(group + 4);
      if (view.getUint32(group + 8) === 0 && start === end) continue;
      for (let c = start; c <= end; c++) out.add(c);
    }
  } else if (bestFormat === 4) {
    const segments = view.getUint16(best + 6) / 2;
    const ends = best + 14, starts = ends + 2 * segments + 2, deltas = starts + 2 * segments, ranges = deltas + 2 * segments;
    for (let i = 0; i < segments; i++) {
      const start = view.getUint16(starts + 2 * i), end = view.getUint16(ends + 2 * i);
      const delta = view.getUint16(deltas + 2 * i), range = view.getUint16(ranges + 2 * i);
      for (let c = start; c <= end && c !== 0xFFFF; c++) {
        let glyph;
        if (range === 0) glyph = (c + delta) & 0xFFFF;
        else {
          const slot = ranges + 2 * i + range + 2 * (c - start);
          glyph = view.getUint16(slot);
          if (glyph) glyph = (glyph + delta) & 0xFFFF;
        }
        if (glyph) out.add(c);
      }
    }
  }
  return out;
}

// The CJK script (fonts.tsv's name) a reader is likely to type, from the
// browser's languages (navigator.languages), or null: the first CJK language
// listed decides. Chinese of either script is cjk-sc, the name the app asks by
// for every Han character (ScriptFonts.script(of:)); one file serves them all.
export function cjkScriptOf(languages) {
  for (const language of languages ?? []) {
    const tag = String(language).toLowerCase();
    if (tag === 'ja' || tag.startsWith('ja-')) return 'cjk-jp';
    if (tag === 'ko' || tag.startsWith('ko-')) return 'cjk-kr';
    if (tag === 'zh' || tag.startsWith('zh-')) return 'cjk-sc';
  }
  return null;
}

export function createFontLoader(entries, { register, registerFile, changed, status = () => {}, inflate = inflateGzip,
  fetchBytes = (url, entry) => fetchFontBytes(entry, url) }) {
  const lazy = entries.filter(entry => entry.lazy);
  const facesOf = entry => entry.faces ?? entry.families.map(family => ({ index: -1, family }));
  const families = new Map(), scripts = new Map(), firstPaints = new Map();
  // Per family, the styles whose faces were registered before the app started.
  const early = new Map();
  for (const entry of entries) {
    if (entry.lazy || !entry.perStyle) continue;
    for (const { family } of facesOf(entry)) {
      const key = family.toLowerCase();
      if (!early.has(key)) early.set(key, new Set());
      early.get(key).add(entry.style);
    }
  }
  // What each text face a post page has registered draws (for `char:` below).
  const drawn = [];
  const covers = (entry, bytes) => {
    if (!entry.perStyle || entry.siteFallback || /Icons/.test(entry.url)) return;
    // A file this cannot read counts as drawing nothing: the fallback is fetched.
    let points;
    try { points = cmapCodepoints(bytes); } catch { points = new Set(); }
    drawn.push({ points, subset: !!entry.subset });
  };
  // Code points a loaded first-paint file draws.
  const painted = new Set();
  for (const entry of lazy) {
    if (entry.weight !== 700) {
      for (const { family } of facesOf(entry)) {
        const key = family.toLowerCase();
        if (!families.has(key)) families.set(key, []);
        if (!families.get(key).includes(entry)) families.get(key).push(entry);
      }
    }
    for (const script of entry.scripts ?? []) {
      const table = entry.firstPaint ? firstPaints : scripts;
      if (!table.has(script)) table.set(script, []);
      table.get(script).push(entry);
    }
  }
  // Entries asked for, synchronously, by name or by script: a script's fallback
  // is only fetched when nothing of that script is wanted already (a document
  // that names 宋体 has the Serif collection, which has the characters).
  const wanted = new Set();
  const files = new Map(), pending = new Map(), loaded = new Set(), failed = new Map(), retries = new Map();
  let holdStart = null;
  const report = () => status({ pending: [...pending.keys()], failed: [...failed.keys()] });

  function fetchEntry(entry) {
    if (!files.has(entry.url)) {
      const file = (async () => {
        const raw = await fetchBytes(entry.gzip ? entry.url + '.gz' : entry.url, entry);
        const bytes = entry.gzip ? await inflate(raw) : raw;
        if (entry.firstPaint) for (const point of cmapCodepoints(bytes)) painted.add(point);
        covers(entry, bytes);
        if (entry.faces && registerFile) registerFile(bytes, entry.faces);
        else for (const { family, index } of facesOf(entry)) register(bytes, family, index);
      })().catch(error => { files.delete(entry.url); throw error; });
      files.set(entry.url, file);
    }
    return files.get(entry.url);
  }

  function run(key, group) {
    if (!group?.length || loaded.has(key)) return Promise.resolve();
    for (const entry of group) wanted.add(entry);
    if (pending.has(key)) return pending.get(key);
    retries.set(key, () => run(key, group));
    // Defer work to a microtask: the request can originate inside Swift layout.
    const promise = Promise.resolve().then(async () => {
      await Promise.all(group.map(fetchEntry));
      loaded.add(key);
      failed.delete(key);
    }).catch(error => {
      failed.set(key, error);
      throw error;
    }).finally(() => {
      pending.delete(key); report();
      // After the pending flag clears: the relayout asks scriptPending, and a
      // script still marked pending is drawn clear, with nothing to redraw it.
      // (Which families arrived, for an editor that sets again only the text in them; none for a script's files, whose
      // glyphs any text may draw, and for the fallback chain.)
      if (loaded.has(key)) changed(group.some(entry => entry.fallback || entry.scripts?.length) ? null : [...new Set(group.flatMap(entry => facesOf(entry).map(face => face.family)))]);
    });
    pending.set(key, promise);
    failed.delete(key);
    report();
    return promise;
  }

  // The files a request for `family` in `style` fetches, and the key they are
  // tracked by: the whole family, unless its faces are fetched one at a time.
  function wantedFor(family, style) {
    const key = family.toLowerCase();
    const all = families.get(key);
    if (!all?.some(entry => entry.perStyle)) return [key, all];
    // The nearest style the family has: this one, its weight alone, Regular.
    for (const near of [style, style & 1, 0]) {
      if (early.get(key)?.has(near)) return [`${key}|${near}`, []];
      const group = all.filter(entry => entry.style === near);
      if (group.length) return [`${key}|${near}`, group];
    }
    return [key, all];
  }
  const load = (family, style = 0) => run(...wantedFor(family, style));
  // Every file that is the fallback for `script` (Regular; Bold when asked).
  const loadScript = (script, { bold = false } = {}) => {
    const all = scripts.get(script) ?? [];
    const here = all.filter(entry => entry.weight === (bold ? 700 : 400));
    // Regular: the fallback face (every face of a script outside the chain, such
    // as Thai), unless a face of this script is wanted already.
    const group = bold ? here : here.some(entry => wanted.has(entry)) ? [] : (here.some(entry => entry.fallback && entry.order > 0) ? here.filter(entry => entry.fallback && entry.order > 0) : here);
    // The first-paint cut too, on its own key: it is small and lands first.
    if (group.length) loadFirstPaint(script).catch(error => console.warn('starling: font download failed', error));
    return run(`script:${script}${bold ? ':bold' : ''}`, group);
  };
  const loadFirstPaint = script => {
    const group = firstPaints.get(script) ?? [];
    return run(`firstpaint:${group.map(entry => entry.url).join(' ')}`, group);
  };
  // The glyph-fallback chain, as family names in table order — declared to the
  // app at start-up whether or not the files are loaded, so which face wins for
  // a character never depends on which download finished first.
  const fallbackChain = () => {
    const chain = [];
    const ordered = lazy.filter(entry => entry.fallback && entry.order > 0 && entry.weight !== 700)
      .map((entry, position) => ({ entry, position })).sort((a, b) => a.entry.order - b.entry.order || a.position - b.position);
    for (const { entry } of ordered) for (const { family } of facesOf(entry)) if (!chain.includes(family)) chain.push(family);
    return chain;
  };
  return {
    load,
    loadScript,
    fallbackChain,
    // The scripts a manifest can serve (the page asks by these).
    hasScript: script => scripts.has(script),
    // Layout may ask repeatedly while a download is failing. Retry only on an
    // explicit user action, rather than turning every frame into a new request.
    request(family, style = 0) {
      if (!failed.has(wantedFor(family, style)[0])) load(family, style).catch(error => console.warn('starling: font download failed', error));
    },
    // A face the page registered itself, before the app started.
    covers,
    requestScript(script, options) {
      // "char:2192": a character a text face may lack. A face the site cut to
      // its own characters (`subset`) that lacks it brings the whole faces; any
      // other face that lacks it brings the symbol fallback.
      if (script.startsWith('char:')) {
        const point = parseInt(script.slice(5), 16);
        // A zero-width space, a joiner, a line or paragraph separator draws
        // nothing: a face without it lacks nothing, and no file is fetched.
        if (/[\p{Default_Ignorable_Code_Point}\u2028\u2029]/u.test(String.fromCodePoint(point))) return;
        const lacks = face => !face.points.has(point);
        if (scripts.has('subset') && drawn.some(face => face.subset && lacks(face))) {
          for (const bold of [false, true]) {
            if (!failed.has(`script:subset${bold ? ':bold' : ''}`)) {
              loadScript('subset', { bold }).catch(error => console.warn('starling: font download failed', error));
            }
          }
        }
        const whole = drawn.filter(face => !face.subset);
        if (!scripts.has('symbols') || (drawn.length && !whole.some(lacks))) return;
        script = 'symbols';
      }
      const key = `script:${script}${options?.bold ? ':bold' : ''}`;
      if (!failed.has(key)) loadScript(script, options).catch(error => console.warn('starling: font download failed', error));
    },
    // True from the request until the script's files are in (or failed).
    scriptPending: script => pending.has(`script:${script}`),
    // Whether `codePoint` of `script` must still be drawn clear: its script's
    // files are downloading and no first-paint cut that is in has it.
    glyphPending: (script, codePoint) => pending.has(`script:${script}`) && !painted.has(codePoint),
    // Fetch a script's first-paint cut alone (early, when the page's language
    // or an input method says that script is coming); resolves when in.
    loadFirstPaint,
    hasFirstPaint: script => firstPaints.has(script),
    // Resolves when no script download is pending, or when `cap` ms have passed
    // since the first one began (the hold is bounded, not per call); null when
    // nothing is pending. A failed download settles it too.
    holdForScripts(cap = 4000, now = () => Date.now()) {
      const keys = [...pending.keys()].filter(key => key.startsWith('script:'));
      if (!keys.length) { holdStart = null; return null; }
      holdStart ??= now();
      const left = Math.max(0, cap - (now() - holdStart));
      return Promise.race([
        Promise.allSettled(keys.map(key => pending.get(key))),
        new Promise(resolve => setTimeout(resolve, left)),
      ]);
    },
    retry() { return Promise.all([...failed.keys()].map(key => retries.get(key)())); },
  };
}
