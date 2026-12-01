#!/usr/bin/env python3
"""Generate the web's first-paint CJK font, or verify it without FontTools.

python3 -m pip install fonttools   # regeneration only; use a virtual environment
python3 build/tools/subset-web-cjk.py
python3 build/tools/subset-web-cjk.py --check

The full CJK collection is 19.5 MB, and until it arrives the page draws the
characters it serves transparent (ScriptFonts.hiddenRuns). This is a small cut
of the SAME face (Noto Sans CJK SC, from the collection the app ships, OFL) the
page fetches first, so typed Chinese, Japanese and Korean show within moments:
GB2312 level 1 (common simplified Chinese), JIS X 0208 level 1 (common kanji),
KS X 1001 Hangul, kana, CJK punctuation and full-width forms. A character it
lacks stays hidden until the full face is in (the page reads its cmap).
"""
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'apps/OfficeApp/Sources/OfficeApp/Resources/fonts/NotoSansCJK-Regular.ttc'
FACE = 2  # Noto Sans CJK SC (fonts.tsv)
OUTPUT = ROOT / 'web/fonts/NotoSansCJK-FirstPaint.otf'
RECORD = OUTPUT.with_suffix('.json')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def table(encoding, leads, trails):
    out = set()
    for lead in range(leads[0], leads[1] + 1):
        for trail in range(trails[0], trails[1] + 1):
            try:
                text = bytes([lead, trail]).decode(encoding)
            except UnicodeDecodeError:
                continue
            if len(text) == 1:
                out.add(ord(text))
    return out


def codepoints():
    points = set()
    points |= table('gb2312', (0xA1, 0xA9), (0xA1, 0xFE))  # GB2312 symbols, kana, full-width
    points |= table('gb2312', (0xB0, 0xD7), (0xA1, 0xFE))  # GB2312 level 1
    points |= table('euc_jp', (0xB0, 0xCF), (0xA1, 0xFE))  # JIS X 0208 level 1
    points |= table('euc_kr', (0xB0, 0xC8), (0xA1, 0xFE))  # KS X 1001 Hangul
    for start, end in [(0x3000, 0x30FF), (0x31F0, 0x31FF), (0x3130, 0x318F),
                       (0xFF00, 0xFFEF), (0x2010, 0x2027), (0x2030, 0x203B)]:
        points.update(range(start, end + 1))
    return sorted(point for point in points if point >= 0x2000)


def main():
    points = codepoints()
    if sys.argv[1:] == ['--check']:
        record = json.loads(RECORD.read_text())
        expected = {'source_sha256': digest(SOURCE), 'face': FACE, 'codepoints': len(points),
                    'output_sha256': digest(OUTPUT)}
        if record != expected:
            raise SystemExit('Web first-paint CJK font is stale. Regenerate with build/tools/subset-web-cjk.py')
        print(f'Web first-paint CJK font: {len(points)} codepoints verified')
        return
    if sys.argv[1:]:
        raise SystemExit('Usage: subset-web-cjk.py [--check]')
    from fontTools import subset
    from fontTools.ttLib import TTFont

    font = TTFont(SOURCE, fontNumber=FACE)
    cmap = font.getBestCmap()
    points = [point for point in points if point in cmap]
    options = subset.Options()
    options.recalc_timestamp = False
    options.hinting = False
    options.desubroutinize = True  # larger raw, smaller compressed
    options.name_IDs = ['*']       # keep the copyright and licence records
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(unicodes=points)
    subsetter.subset(font)
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    font.save(OUTPUT)
    result = TTFont(OUTPUT).getBestCmap()
    missing = [point for point in points if point not in result]
    assert not missing, f'{len(missing)} codepoints lost'
    RECORD.write_text(json.dumps({'source_sha256': digest(SOURCE), 'face': FACE,
                                  'codepoints': len(codepoints()), 'output_sha256': digest(OUTPUT)},
                                 indent=1) + '\n')
    print(f'{OUTPUT.relative_to(ROOT)}: {len(points)} codepoints, {OUTPUT.stat().st_size:,} bytes')


if __name__ == '__main__':
    main()
