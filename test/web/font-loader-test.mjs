import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createFontLoader, fetchFontBytes, fetchAssetResponse, cmapCodepoints, cjkScriptOf, postManifest } from '../../web/host/font-loader.js';
import { brotliCompressSync, createBrotliDecompress, gzipSync, createGunzip } from 'node:zlib';
import { readFileSync } from 'node:fs';
import { Duplex } from 'node:stream';

const entries = [
  { url: 'ui.ttf', families: ['UI'] },
  { url: 'serif.ttf', families: ['Serif', 'Alias'], lazy: true },
  { url: 'serif-bold.ttf', families: ['Serif', 'Alias'], lazy: true },
  { url: 'mono.ttf', families: ['Mono'], lazy: true },
];

test('only immutable font URLs may reuse stale cached responses', async t => {
  const options = [];
  t.mock.method(globalThis, 'fetch', async (url, opts) => { options.push(opts); return new Response(new Uint8Array([1])); });
  await fetchFontBytes({url:'font.ttf'});
  await fetchFontBytes({url:'font.ttf', immutable:false});
  await fetchFontBytes({url:'/runtime/fonts-hash/font.ttf', immutable:true});
  assert.deepEqual(options, [undefined, undefined, {cache:'force-cache'}]);
});

test('a failed cached immutable response is reloaded, not retained forever', async t => {
  const options = [];
  t.mock.method(globalThis, 'fetch', async (url, opts) => {
    options.push(opts);
    return new Response('asset', {status:options.length === 1 ? 404 : 200});
  });
  assert.equal((await fetchAssetResponse('/runtime/hash/asset', true)).status, 200);
  assert.deepEqual(options, [{cache:'force-cache'}, {cache:'reload'}]);
});

test('Brotli transport restores the exact font bytes and aliases share one fetch', async t => {
  const bytes = new TextEncoder().encode('original font bytes'), requests = [], registered = [];
  t.mock.method(globalThis, 'DecompressionStream', function(format) {
    assert.equal(format, 'brotli');
    return Duplex.toWeb(createBrotliDecompress());
  });
  t.mock.method(globalThis, 'fetch', async url => {
    requests.push(url); return new Response(brotliCompressSync(bytes));
  });
  const loader = createFontLoader([{url:'font.ttf', brotli:'font.ttf.br', families:['Face','Alias'], lazy:true}], {
    register(value) { registered.push(value); }, changed() {},
  });
  await Promise.all([loader.load('Face'), loader.load('Alias')]);
  assert.deepEqual(requests, ['font.ttf.br']);
  assert.equal(registered.length, 2);
  for (const value of registered) assert.deepEqual(value, bytes);
});

test('unsupported Brotli fetches only the original font', async t => {
  const requests = [], bytes = new Uint8Array([1,2,3]);
  t.mock.method(globalThis, 'DecompressionStream', function() { throw new TypeError('unsupported'); });
  t.mock.method(globalThis, 'fetch', async url => { requests.push(url); return new Response(bytes); });
  assert.deepEqual(await fetchFontBytes({url:'font.ttf', brotli:'font.ttf.br'}), bytes);
  assert.deepEqual(requests, ['font.ttf']);
});

for (const failure of ['missing', 'corrupt', 'network']) {
  test(`a ${failure} compressed font falls back to the original`, async t => {
    const requests = [], bytes = new Uint8Array([1,2,3]);
    t.mock.method(globalThis, 'DecompressionStream', function() { return Duplex.toWeb(createBrotliDecompress()); });
    t.mock.method(console, 'warn', () => {});
    t.mock.method(globalThis, 'fetch', async url => {
      requests.push(url);
      if (url.endsWith('.br')) {
        if (failure === 'network') throw new TypeError('network failure');
        return new Response('invalid Brotli', {status: failure === 'missing' ? 404 : 200});
      }
      return new Response(bytes);
    });
    assert.deepEqual(await fetchFontBytes({url:'font.ttf', brotli:'font.ttf.br'}), bytes);
    assert.deepEqual(requests, ['font.ttf.br', 'font.ttf']);
  });
}

test('unused families stay unfetched; concurrent requests and aliases share files', async () => {
  const fetched = [], registered = [], changes = [];
  const loader = createFontLoader(entries, {
    fetchBytes: async url => { fetched.push(url); return new Uint8Array([1]); },
    register: (_, family) => registered.push(family),
    changed: () => changes.push([...registered]),
  });
  await loader.load('UI');
  await loader.load('Unknown');
  assert.deepEqual(fetched, []);
  await Promise.all([loader.load('SERIF'), loader.load('Serif'), loader.load('Alias')]);
  await loader.load('serif');
  assert.deepEqual(fetched.sort(), ['serif-bold.ttf', 'serif.ttf']);
  assert.deepEqual(registered.sort(), ['Alias', 'Alias', 'Serif', 'Serif']);
  assert.ok(changes.every(faces => faces.length === 4), 'notify only after all faces register');
});

test('a slow bold face delays notification but not unrelated families', async () => {
  let finishBold;
  const bold = new Promise(resolve => { finishBold = resolve; });
  let changes = 0;
  const loader = createFontLoader(entries, {
    fetchBytes: url => url === 'serif-bold.ttf' ? bold : Promise.resolve(new Uint8Array([1])),
    register() {}, changed() { changes++; },
  });
  const serif = loader.load('Serif');
  await loader.load('Mono');
  assert.equal(changes, 1);
  finishBold(new Uint8Array([1]));
  await serif;
  assert.equal(changes, 2);
});

test('failure is visible, does not loop on repaint, and retries only missing files', async () => {
  const attempts = new Map();
  let status, fail = true, changes = 0;
  const loader = createFontLoader(entries, {
    fetchBytes: async url => {
      attempts.set(url, (attempts.get(url) ?? 0) + 1);
      if (url === 'serif-bold.ttf' && fail) throw Error('offline');
      return new Uint8Array([1]);
    },
    register() {}, changed() { changes++; }, status: value => { status = value; },
  });
  await assert.rejects(loader.load('Serif'), /offline/);
  assert.deepEqual(status, { pending: [], failed: ['serif'] });
  loader.request('Serif');
  await new Promise(resolve => setTimeout(resolve, 0));
  assert.equal(attempts.get('serif-bold.ttf'), 1);
  assert.equal(changes, 0);
  fail = false;
  await loader.retry();
  assert.equal(attempts.get('serif.ttf'), 1);
  assert.equal(attempts.get('serif-bold.ttf'), 2);
  assert.equal(changes, 1);
  assert.deepEqual(status, { pending: [], failed: [] });
});

test('invalid font bytes are retryable, not marked loaded', async () => {
  let fail = true, changes = 0;
  const loader = createFontLoader(entries, {
    fetchBytes: async () => new Uint8Array([1]),
    register() { if (fail) throw Error('invalid font'); },
    changed() { changes++; },
  });
  await assert.rejects(loader.load('Mono'), /invalid font/);
  assert.equal(changes, 0);
  fail = false;
  await loader.retry();
  assert.equal(changes, 1);
});

const script = [
  { url: 'cjk.ttc', lazy: true, weight: 400, scripts: ['cjk-sc', 'cjk-tc'], fallback: true, order: 1, gzip: true,
    faces: [{ index: 2, family: 'Noto Sans CJK SC' }, { index: 3, family: 'Noto Sans CJK TC' }] },
  { url: 'cjk-bold.ttc', lazy: true, weight: 700, scripts: ['cjk-sc', 'cjk-tc'], fallback: true, order: 1,
    faces: [{ index: 2, family: 'Noto Sans CJK SC' }, { index: 3, family: 'Noto Sans CJK TC' }] },
  { url: 'arabic.ttf', lazy: true, weight: 400, scripts: ['arabic'], fallback: true, order: 2, faces: [{ index: -1, family: 'Noto Sans Arabic' }] },
  { url: 'hebrew.ttf', lazy: true, weight: 400, scripts: ['hebrew'], fallback: true, order: 0, faces: [{ index: -1, family: 'Noto Sans Hebrew' }] },
];

test('a script loads its Regular file once, every face by index; Bold only when asked', async () => {
  const fetched = [], registered = [];
  const loader = createFontLoader(script, {
    fetchBytes: async url => { fetched.push(url); return new Uint8Array([9]); },
    inflate: async bytes => bytes,
    register: (bytes, family, index) => registered.push([family, index]),
    changed() {},
  });
  await Promise.all([loader.loadScript('cjk-sc'), loader.loadScript('cjk-tc'), loader.load('Noto Sans CJK TC')]);
  assert.deepEqual(fetched, ['cjk.ttc.gz'], 'one download, gzip suffix');
  assert.deepEqual(registered, [['Noto Sans CJK SC', 2], ['Noto Sans CJK TC', 3]]);
  await loader.loadScript('cjk-sc', { bold: true });
  assert.deepEqual(fetched, ['cjk.ttc.gz', 'cjk-bold.ttc']);
  await loader.loadScript('nothing');
});

test('the change notice comes after the script stops being pending (the relayout asks scriptPending)', async () => {
  const seen = [];
  const loader = createFontLoader(script, {
    fetchBytes: async () => new Uint8Array([9]), inflate: async bytes => bytes, register() {},
    changed: () => seen.push(loader.scriptPending('cjk-sc')),
  });
  await loader.loadScript('cjk-sc');
  await new Promise(resolve => setTimeout(resolve, 0));
  assert.deepEqual(seen, [false], 'a relayout during the notice must not see the script as pending');
});

test('the fallback chain is table order, not arrival order, and leaves out order 0 and Bold', () => {
  const loader = createFontLoader(script, { register() {}, changed() {} });
  assert.deepEqual(loader.fallbackChain(), ['Noto Sans CJK SC', 'Noto Sans CJK TC', 'Noto Sans Arabic']);
  assert.ok(loader.hasScript('arabic') && !loader.hasScript('thai'));
});

test('a script asks for its fallback face only when no face of it is wanted already', async () => {
  const both = [
    { url: 'sans.ttc', lazy: true, weight: 400, scripts: ['cjk-sc'], fallback: true, order: 1, faces: [{ index: 2, family: 'Sans SC' }] },
    { url: 'serif.ttc', lazy: true, weight: 400, scripts: ['cjk-sc'], fallback: false, order: 0, faces: [{ index: 2, family: 'Serif SC' }] },
  ];
  for (const [first, expected] of [['family', ['serif.ttc']], ['script', ['sans.ttc']]]) {
    const fetched = [];
    const loader = createFontLoader(both, { fetchBytes: async url => { fetched.push(url); return new Uint8Array([1]); }, register() {}, changed() {} });
    if (first === 'family') loader.request('Serif SC');
    loader.requestScript('cjk-sc');
    await new Promise(resolve => setTimeout(resolve, 5));
    assert.deepEqual(fetched, expected, first);
  }
});

test('holdForScripts waits for a script download, bounded by the cap', async () => {
  let release;
  const gate = new Promise(resolve => { release = resolve; });
  const loader = createFontLoader(
    [{ lazy: true, url: 'a.ttc', weight: 400, faces: [{ index: 0, family: 'A' }], scripts: ['cjk-sc'], fallback: true, order: 1 }],
    { register() {}, registerFile() {}, changed() {}, fetchBytes: async () => { await gate; return new Uint8Array(1); } });
  assert.equal(loader.holdForScripts(), null);
  loader.requestScript('cjk-sc');
  await Promise.resolve();
  assert.equal(loader.scriptPending('cjk-sc'), true);
  let held = true;
  const hold = loader.holdForScripts(4000).then(() => { held = false; });
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal(held, true);
  release();
  await hold;
  assert.equal(loader.scriptPending('cjk-sc'), false);
  assert.equal(loader.holdForScripts(), null);
});

test('a request counts as pending at once, before its download starts', async t => {
  // The app's PDF export lays its text out, then asks (fonts_pending) whether
  // that layout sent for a face; the count must already include it.
  let release;
  t.mock.method(globalThis, 'fetch', () => new Promise(resolve => { release = () => resolve(new Response(new Uint8Array([1]))); }));
  const counts = [];
  const loader = createFontLoader(entries, {
    register() {}, changed() {}, status: state => counts.push(state.pending.length),
  });
  loader.request('Mono');
  assert.equal(counts.at(-1), 1);
  await new Promise(resolve => setTimeout(resolve, 0));
  release();
  await loader.load('Mono');
  assert.equal(counts.at(-1), 0);
});

// R-WEB-2: Chrome 158 has no Brotli DecompressionStream, and GitHub Pages sends
// a .ttc uncompressed, so the 19.5 MB CJK file came raw.
test('without Brotli, a font with a gzip copy is fetched compressed', async t => {
  const requests = [], bytes = new Uint8Array([1,2,3,4]);
  t.mock.method(globalThis, 'DecompressionStream', function(format) {
    if (format !== 'gzip') throw new TypeError('unsupported');
    return Duplex.toWeb(createGunzip());
  });
  t.mock.method(globalThis, 'fetch', async url => { requests.push(url); return new Response(url.endsWith('.gz') ? gzipSync(bytes) : bytes); });
  assert.deepEqual(await fetchFontBytes({url:'cjk.ttc', brotli:'cjk.ttc.br', gzipped:'cjk.ttc.gz'}), bytes);
  assert.deepEqual(requests, ['cjk.ttc.gz']);
});

test('a URL other than the entry\'s own (its .gz) is fetched as is, never re-decoded', async t => {
  const requests = [];
  t.mock.method(globalThis, 'DecompressionStream', function() { return Duplex.toWeb(createBrotliDecompress()); });
  t.mock.method(globalThis, 'fetch', async url => { requests.push(url); return new Response(new Uint8Array([7])); });
  assert.deepEqual(await fetchFontBytes({url:'cjk.ttc', gzip:true, brotli:'cjk.ttc.br'}, 'cjk.ttc.gz'), new Uint8Array([7]));
  assert.deepEqual(requests, ['cjk.ttc.gz']);
});

test('the first-paint CJK cut maps the common characters and not the rare ones', () => {
  const points = cmapCodepoints(new Uint8Array(readFileSync(new URL('../../web/fonts/NotoSansCJK-FirstPaint.otf', import.meta.url))));
  for (const c of '你好中文日本語あいうアイウ한국어，。「」') assert.ok(points.has(c.codePointAt(0)), c);
  for (const c of '龘𠀀A') assert.ok(!points.has(c.codePointAt(0)), c);
  assert.ok(points.size > 8000 && points.size < 9000, String(points.size));
});

const withPaint = [
  { url: 'cjk.ttc', lazy: true, weight: 400, scripts: ['cjk-sc', 'cjk-jp'], fallback: true, order: 1,
    faces: [{ index: 2, family: 'Noto Sans CJK SC' }, { index: 0, family: 'Noto Sans CJK JP' }] },
  { url: 'arabic.ttf', lazy: true, weight: 400, scripts: ['arabic'], fallback: true, order: 2, faces: [{ index: -1, family: 'Noto Sans Arabic' }] },
  { url: 'paint.otf', lazy: true, weight: 400, scripts: ['cjk-sc', 'cjk-jp'], fallback: true, order: 1000, firstPaint: true,
    faces: [{ index: -1, family: 'Noto Sans CJK FirstPaint' }] },
];

test('a CJK script fetches its first-paint cut too, and the characters it has stop being hidden first', async () => {
  const paint = new Uint8Array(readFileSync(new URL('../../web/fonts/NotoSansCJK-FirstPaint.otf', import.meta.url)));
  const fetched = [], registered = [], changes = [];
  let releaseFull;
  const full = new Promise(resolve => { releaseFull = resolve; });
  const loader = createFontLoader(withPaint, {
    fetchBytes: async url => { fetched.push(url); if (url === 'cjk.ttc') await full; return url === 'paint.otf' ? paint : new Uint8Array([9]); },
    register: (bytes, family) => registered.push(family),
    changed: () => changes.push([loader.glyphPending('cjk-sc', 0x4F60), loader.glyphPending('cjk-sc', 0x9F98)]),
  });
  assert.equal(loader.glyphPending('cjk-sc', 0x4F60), false, 'nothing asked yet');
  const done = loader.loadScript('cjk-sc');
  assert.equal(loader.glyphPending('cjk-sc', 0x4F60), true, 'hidden until a face is in');
  await new Promise(resolve => setTimeout(resolve, 5));
  assert.deepEqual(fetched.sort(), ['cjk.ttc', 'paint.otf']);
  assert.deepEqual(changes, [[false, true]], 'the cut is in: 你 draws, 龘 stays hidden');
  assert.equal(loader.scriptPending('cjk-sc'), true, 'the full face is still coming');
  releaseFull(); await done;
  assert.deepEqual(changes.at(-1), [false, false]);
  assert.deepEqual(registered, ['Noto Sans CJK FirstPaint', 'Noto Sans CJK SC', 'Noto Sans CJK JP']);
});

test('the first-paint cut is last in the fallback chain, so the full faces win once in', () => {
  const loader = createFontLoader(withPaint, { register() {}, changed() {} });
  assert.deepEqual(loader.fallbackChain(), ['Noto Sans CJK SC', 'Noto Sans CJK JP', 'Noto Sans Arabic', 'Noto Sans CJK FirstPaint']);
  assert.ok(loader.hasFirstPaint('cjk-jp') && !loader.hasFirstPaint('arabic'));
});

test('a script with no first-paint cut fetches only its own file', async () => {
  const fetched = [];
  const loader = createFontLoader(withPaint, { fetchBytes: async url => { fetched.push(url); return new Uint8Array([1]); }, register() {}, changed() {} });
  await loader.loadScript('arabic');
  assert.deepEqual(fetched, ['arabic.ttf']);
  assert.equal(loader.holdForScripts(), null, 'the first-paint key is not a script hold');
});

test('the reader\'s languages pick the CJK script to fetch early', () => {
  assert.equal(cjkScriptOf(['en-US', 'zh-CN']), 'cjk-sc');
  assert.equal(cjkScriptOf(['zh-TW']), 'cjk-sc');
  assert.equal(cjkScriptOf(['ja']), 'cjk-jp');
  assert.equal(cjkScriptOf(['ko-KR', 'ja']), 'cjk-kr');
  assert.equal(cjkScriptOf(['en-US', 'fr']), null);
  assert.equal(cjkScriptOf(['jam']), null);
  assert.equal(cjkScriptOf(undefined), null);
});

test('the change names the families that arrived, and none for a script or fallback file', async () => {
  const told = [];
  const list = [
    { url: 'late.ttf', lazy: true, families: ['Late Face'] },
    { url: 'cjk.ttc', lazy: true, scripts: ['cjk-sc'], faces: [{ index: 0, family: 'Noto Sans CJK SC' }] },
    { url: 'fb.ttf', lazy: true, fallback: true, order: 1, families: ['Fallback Sans'] },
  ];
  const loader = createFontLoader(list, {
    fetchBytes: async () => new Uint8Array([1]), register() {}, registerFile() {}, changed: families => told.push(families),
  });
  await loader.load('Late Face');
  await loader.load('Noto Sans CJK SC');
  await loader.load('Fallback Sans');
  assert.deepEqual(told, [['Late Face'], null, null]);
});

// The stage's plain faces, as build/web-app.sh lists them.
const stageFaces = [
  { url: 'fonts/Selawik-Regular.ttf', families: ['Selawik'] },
  { url: 'fonts/Selawik-Semibold.ttf', families: ['Selawik Semibold', 'Selawik'] },
  { url: 'fonts/DejaVuSans.ttf', families: ['DejaVu Sans'], fallback: true },
  { url: 'fonts/CupertinoIcons.ttf', families: ['CupertinoIcons'] },
  ...['Bold', 'BoldItalic', 'Italic', 'Regular'].map(s => ({ url: `fonts/Carlito-${s}.ttf`, families: ['Carlito'] })),
  ...['Bold', 'BoldItalic', 'Italic', 'Regular'].map(s => ({ url: `fonts/LiberationMono-${s}.ttf`, families: ['Liberation Mono'], lazy: true })),
];
const postFaces = ['Carlito-Regular', 'Carlito-Bold', 'LiberationMono-Regular'];
const eagerOf = list => list.filter(e => !e.lazy).map(e => e.url.slice(6, -4));

test('a post page starts with only the faces it names, Carlito first', () => {
  assert.deepEqual(eagerOf(postManifest(stageFaces, postFaces)), ['Carlito-Regular', 'Carlito-Bold', 'LiberationMono-Regular']);
  assert.equal(postManifest(stageFaces, []), stageFaces, 'any other page is unchanged');
});

test('a post page fetches one style at a time, when text asks for it', async () => {
  const fetched = [];
  const loader = createFontLoader(postManifest(stageFaces, postFaces), {
    fetchBytes: async url => { fetched.push(url.slice(6, -4)); return new Uint8Array([1]); }, register() {}, changed() {},
  });
  await loader.load('Carlito', 0);
  await loader.load('Carlito', 1);
  assert.deepEqual(fetched, [], 'registered before the app started');
  await loader.load('Carlito', 2);
  assert.deepEqual(fetched.splice(0), ['Carlito-Italic']);
  await loader.load('Selawik', 3);
  assert.deepEqual(fetched.splice(0), ['Selawik-Semibold'], 'the nearest style the family has');
  await loader.load('CupertinoIcons', 1);
  assert.deepEqual(fetched.splice(0), ['CupertinoIcons']);
  await loader.loadScript('symbols');
  assert.deepEqual(fetched.splice(0), ['DejaVuSans']);
});

test('elsewhere a family still arrives whole', async () => {
  const fetched = [];
  const loader = createFontLoader(stageFaces, {
    fetchBytes: async url => { fetched.push(url); return new Uint8Array([1]); }, register() {}, changed() {},
  });
  await loader.load('Liberation Mono', 1);
  assert.equal(fetched.length, 4);
});

test('a character a cut face lacks brings the whole face, not the symbols', async () => {
  const fetched = [];
  const manifest = postManifest([
    { url: 'fonts/LibreFranklin-Regular.0a1b.ttf', families: ['Libre Franklin'], subset: true },
    { url: 'fonts/LibreFranklin-Regular.ttf', families: ['Libre Franklin Full'], scripts: ['subset'], weight: 400, fallback: true, order: 1, lazy: true },
    { url: 'fonts/DejaVuSans.ttf', families: ['DejaVu Sans'], fallback: true },
  ], ['LibreFranklin-Regular.0a1b']);
  const loader = createFontLoader(manifest, {
    fetchBytes: async url => { fetched.push(url.slice(6, -4)); return new Uint8Array([1]); }, register() {}, changed() {},
  });
  assert.deepEqual(loader.fallbackChain(), ['Libre Franklin Full']);
  // The cut face's cmap (here unreadable: it draws nothing) lacks U+0104.
  loader.covers(manifest.find(e => e.subset), new Uint8Array([1]));
  loader.covers({ url: 'fonts/Carlito-Regular.ttf', perStyle: true }, new Uint8Array(readFileSync(new URL('../../apps/OfficeApp/Sources/OfficeApp/Resources/fonts/Carlito-Regular.ttf', import.meta.url))));
  // Invisible characters are in no face and draw nothing: no file for them.
  for (const point of ['200b', '2029', '2060', 'feff']) loader.requestScript(`char:${point}`);
  await new Promise(resolve => setTimeout(resolve, 5));
  assert.deepEqual(fetched, []);
  loader.requestScript('char:104');
  await new Promise(resolve => setTimeout(resolve, 5));
  assert.deepEqual(fetched, ['LibreFranklin-Regular']);
});
