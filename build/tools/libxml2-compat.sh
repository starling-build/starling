#!/bin/bash
# libxml2-compat.sh <foundationxml.so> <out-dir>
#
# Writes <out-dir>/libxml2.so.2: a 16 KB stand-in that carries libxml2's
# old symbol-version names and loads the real libxml2.so.16 for the code.
#
# Why: the Swift 6.2.4 toolchain is an ubuntu24.04 build, so its
# libFoundationXML.so asks for libxml2.so.2 and for ten version names
# (LIBXML2_2.4.30 ... LIBXML2_2.9.1). Ubuntu 26.04 ships only libxml2.so.16,
# built without any version names. Putting .so.16 under the old name works,
# but the loader then prints "libxml2.so.2: no version information
# available (required by libFoundationXML.so)" once per name, ten lines on
# every launch. This stand-in defines those names (and no symbols), so the
# loader's version check passes quietly; every libxml2 call still resolves
# to libxml2.so.16, found beside the stand-in ($ORIGIN) or on the system.
#
# The version names are read from <foundationxml.so> itself, so a toolchain
# that asks for different ones gets the right stand-in. Used by bootstrap.sh
# (the toolchain) and build/package-office-gtk.sh (the .deb and Flatpak).
# Delete with the rest of the 26.04 workarounds once swift.org ships a 26.04
# toolchain.
set -euo pipefail
FXML=${1:?usage: libxml2-compat.sh <libFoundationXML.so> <out-dir>}
OUT=${2:?usage: libxml2-compat.sh <libFoundationXML.so> <out-dir>}
SYS_LIB=${SYS_LIB:-/usr/lib/$(gcc -print-multiarch 2>/dev/null || echo x86_64-linux-gnu)}

vers=$(readelf -V "$FXML" | sed -n '/File: libxml2\.so\.2/,/File:/p' | grep -o 'LIBXML2_[0-9.]*' | sort -uV)
[ -n "$vers" ] || { echo "libxml2-compat: $FXML asks for no libxml2.so.2 versions" >&2; exit 1; }
[ -e "$SYS_LIB/libxml2.so.16" ] || { echo "libxml2-compat: no $SYS_LIB/libxml2.so.16" >&2; exit 1; }

CC=${CC:-$(command -v cc || command -v gcc || command -v clang || true)}
[ -n "$CC" ] || { echo "libxml2-compat: no C compiler (cc, gcc or clang)" >&2; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
prev=""
for v in $vers; do
    if [ -z "$prev" ]; then echo "$v { };"; else echo "$v { } $prev;"; fi
    prev=$v
done > "$tmp/versions.map"
echo 'void starling_libxml2_compat(void) {}' > "$tmp/shim.c"
"$CC" -shared -fPIC -O2 -o "$tmp/libxml2.so.2" "$tmp/shim.c" \
    -Wl,-soname,libxml2.so.2 -Wl,--version-script="$tmp/versions.map" \
    -Wl,-rpath,'$ORIGIN' -Wl,--no-as-needed -L"$SYS_LIB" -l:libxml2.so.16
readelf -d "$tmp/libxml2.so.2" | grep -q "NEEDED.*\[libxml2\.so\.16\]" ||
    { echo "libxml2-compat: stand-in does not load libxml2.so.16" >&2; exit 1; }
mkdir -p "$OUT"
# Replace atomically: the toolchain copy may be in use by running builds.
install -m644 "$tmp/libxml2.so.2" "$OUT/.libxml2.so.2.new"
mv -f "$OUT/.libxml2.so.2.new" "$OUT/libxml2.so.2"
echo "libxml2.so.2: stand-in with $(echo "$vers" | wc -l) version names, loads libxml2.so.16   (in $OUT)"
