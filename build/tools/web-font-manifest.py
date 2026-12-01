#!/usr/bin/env python3
"""Manifest entries for the script fonts, from Resources/fonts/fonts.tsv.

    web-font-manifest.py FONTS_DIR [--gzip] [--first-paint FILE]   -> JSON array on stdout

One entry per FILE (a collection is one download), lazy, in fallback order:
  {"url", "bytes", "sha256", "lazy": true, "weight": 400|700,
   "faces": [{"index", "family"}...]   index -1: a plain file,
   "scripts": [...], "fallback": true, "order": N}
`order` is the smallest fallback_order of the file's rows (0: registered but
not in the glyph-fallback chain). With --gzip the page fetches url + ".gz"
(GitHub Pages sends no Content-Encoding for fonts) and inflates it itself.

--first-paint FILE adds the small cut of the CJK face (build/tools/subset-web-cjk.py)
as `firstPaint`: the page fetches it with any CJK script, it is last in the
fallback chain (the full faces win once in), and the characters it has are
drawn while the full file downloads. Staged as fonts/<its name>.
"""
import csv, hashlib, json, sys, os

def entries(fonts_dir, gzip=False):
    by_file = {}
    with open(os.path.join(fonts_dir, 'fonts.tsv'), newline='', encoding='utf-8') as f:
        for row in csv.DictReader(f, delimiter='\t'):
            e = by_file.setdefault(row['file'], {
                'url': 'fonts/' + row['file'], 'bytes': int(row['bytes']), 'sha256': row['sha256'],
                'lazy': True, 'weight': 700 if row['weight'] == 'Bold' else 400,
                'faces': [], 'scripts': [], 'fallback': False, 'order': 0, '_orders': []})
            e['faces'].append({'index': int(row['face_index']), 'family': row['family']})
            if row['script'] not in e['scripts']: e['scripts'].append(row['script'])
            if row['role'] == 'fallback' and int(row['fallback_order']) > 0:
                e['fallback'] = True
                e['_orders'].append(int(row['fallback_order']))
    out = []
    for e in by_file.values():
        e['order'] = min(e.pop('_orders'), default=0)
        if gzip: e['gzip'] = True
        out.append(e)
    return out

def first_paint(path, scripts):
    data = open(path, 'rb').read()
    return {'url': 'fonts/' + os.path.basename(path), 'bytes': len(data),
            'sha256': hashlib.sha256(data).hexdigest(), 'lazy': True, 'weight': 400,
            'faces': [{'index': -1, 'family': 'Noto Sans CJK FirstPaint'}],
            'scripts': scripts, 'fallback': True, 'order': 1000, 'firstPaint': True}

if __name__ == '__main__':
    argv = sys.argv[1:]
    paint = None
    if '--first-paint' in argv:
        at = argv.index('--first-paint'); paint = argv[at + 1]; del argv[at:at + 2]
    args = [a for a in argv if not a.startswith('--')]
    out = entries(args[0], '--gzip' in argv)
    if paint:
        cjk = [s for e in out for s in e['scripts'] if s.startswith('cjk-')]
        out.append(first_paint(paint, list(dict.fromkeys(cjk))))
    json.dump(out, sys.stdout, indent=1, ensure_ascii=False)
    print()
