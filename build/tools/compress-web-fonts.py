#!/usr/bin/env python3
"""Add verified compressed alternatives to a staged font manifest.

`brotli`: every font, when the brotli CLI is installed. `gzipped`: a gzip copy
of every font over GZIP_MIN bytes, for a browser with no Brotli
DecompressionStream (Chrome 158 has none) on a host that sends fonts as they
are (GitHub Pages compresses .ttf on the fly, but not a .ttc collection).
The originals and all family/fallback/lazy metadata are retained. Decoding the
compressed transport restores the original font bytes, including PDF data.
"""
import argparse
import gzip
import json
from pathlib import Path
import shutil
import subprocess

GZIP_MIN = 1 << 20
from urllib.parse import urlsplit


def compress(stage):
    stage = stage.resolve()
    manifest = stage / 'fonts/manifest.json'
    entries = json.loads(manifest.read_text())
    originals = compressed = gzipped = 0
    use_brotli = shutil.which('brotli') is not None
    for entry in entries:
        url = urlsplit(entry['url'])
        source = (stage / url.path).resolve()
        if (url.scheme or url.netloc or url.query or url.fragment
                or url.path.startswith('/') or not source.is_relative_to(stage)):
            raise ValueError(f'Expected a local font URL: {entry["url"]}')
        if entry.get('gzip'):
            continue  # staged only as url + '.gz' already (STARLING_WEB_FONT_GZIP)
        raw = source.read_bytes()
        if use_brotli:
            target = source.with_name(source.name + '.br')
            subprocess.run(['brotli', '-q', '11', '-f', '-o', str(target), str(source)], check=True)
            if subprocess.check_output(['brotli', '-d', '-c', str(target)]) != raw:
                raise ValueError(f'Compressed font failed verification: {source}')
            entry['brotli'] = target.relative_to(stage).as_posix()
            originals += len(raw)
            compressed += target.stat().st_size
        if len(raw) > GZIP_MIN:
            target = source.with_name(source.name + '.gz')
            # mtime 0 and no name: rebuilding an unchanged font keeps its bytes.
            with open(target, 'wb') as out, gzip.GzipFile(filename='', mode='wb', fileobj=out,
                                                          compresslevel=9, mtime=0) as z:
                z.write(raw)
            if gzip.decompress(target.read_bytes()) != raw:
                raise ValueError(f'Compressed font failed verification: {source}')
            entry['gzipped'] = target.relative_to(stage).as_posix()
            gzipped += target.stat().st_size
    # A partial conversion must not leave the manifest pointing at missing files.
    manifest.write_text(json.dumps(entries, indent=2) + '\n')
    if use_brotli:
        print(f'{len(entries)} fonts verified: {originals:,} raw bytes → {compressed:,} Brotli bytes')
    print(f'gzip copies of the large fonts: {gzipped:,} bytes')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    compress(parser.parse_args().stage)
