#!/bin/bash
# libcurl-compat.sh <libFoundationNetworking.so> <out-dir> [<runtime-files-dir>]
#
# Writes <out-dir>/libcurl.so.4: a 16 KB stand-in that carries the curl
# symbol-version names FoundationNetworking asks for and loads the real
# libcurl.so.4 of the Flatpak runtime, by its full path, for the code.
#
# Why: the Swift 6.2.4 toolchain's libFoundationNetworking.so is built
# against Ubuntu's libcurl and asks for the version name CURL_OPENSSL_4.
# The GNOME runtime's libcurl.so.4 is built without version names, so in
# the Flatpak the loader prints "libcurl.so.4: no version information
# available (required by libFoundationNetworking.so)" on every launch.
# This stand-in defines that name (and no symbols), so the version check
# passes quietly; every curl call still resolves to the runtime's libcurl.
#
# The real library has the same file name, so the stand-in names it by its
# absolute path (/usr/lib/<multiarch>/libcurl.so.4 inside the sandbox): the
# loader then opens that file directly instead of finding the stand-in
# again. The version names are read from <libFoundationNetworking.so>, so a
# toolchain that asks for different ones gets the right stand-in. If
# <runtime-files-dir> is given (the runtime's files/ folder on the build
# machine), the script checks the real library is there.
#
# Flatpak only (build/package-office-flatpak.sh): a .deb uses the system's
# libcurl, which has the version names. Delete when the Flatpak runtime's
# curl carries them, or when FoundationNetworking stops asking.
set -euo pipefail
FN=${1:?usage: libcurl-compat.sh <libFoundationNetworking.so> <out-dir> [<runtime-files-dir>]}
OUT=${2:?usage: libcurl-compat.sh <libFoundationNetworking.so> <out-dir> [<runtime-files-dir>]}
RT=${3:-}
REAL=/usr/lib/${MULTIARCH:-$(gcc -print-multiarch 2>/dev/null || echo x86_64-linux-gnu)}/libcurl.so.4

vers=$(readelf -V "$FN" | sed -n '/File: libcurl\.so\.4/,/File:/p' | grep -o 'CURL_[A-Z0-9_.]*' | sort -uV)
[ -n "$vers" ] || { echo "libcurl-compat: $FN asks for no libcurl.so.4 versions" >&2; exit 1; }
if [ -n "$RT" ]; then
    [ -e "$RT${REAL#/usr}" ] || { echo "libcurl-compat: the runtime has no $REAL ($RT${REAL#/usr})" >&2; exit 1; }
fi

CC=${CC:-$(command -v cc || command -v gcc || command -v clang || true)}
[ -n "$CC" ] || { echo "libcurl-compat: no C compiler (cc, gcc or clang)" >&2; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
prev=""
for v in $vers; do
    if [ -z "$prev" ]; then echo "$v { };"; else echo "$v { } $prev;"; fi
    prev=$v
done > "$tmp/versions.map"
# An empty library whose soname is the absolute path: linking against it
# writes that path as the stand-in's NEEDED entry (no patchelf needed).
echo 'void starling_libcurl_path(void) {}' > "$tmp/path.c"
"$CC" -shared -fPIC -o "$tmp/libpath.so" "$tmp/path.c" -Wl,-soname,"$REAL"
echo 'void starling_libcurl_compat(void) {}' > "$tmp/shim.c"
"$CC" -shared -fPIC -O2 -o "$tmp/libcurl.so.4" "$tmp/shim.c" \
    -Wl,-soname,libcurl.so.4 -Wl,--version-script="$tmp/versions.map" \
    -Wl,--no-as-needed "$tmp/libpath.so"
readelf -d "$tmp/libcurl.so.4" | grep "NEEDED" | grep -qF "[$REAL]" ||
    { echo "libcurl-compat: stand-in does not load $REAL" >&2; exit 1; }
mkdir -p "$OUT"
install -m644 "$tmp/libcurl.so.4" "$OUT/.libcurl.so.4.new"
mv -f "$OUT/.libcurl.so.4.new" "$OUT/libcurl.so.4"
echo "libcurl.so.4: stand-in with $(echo "$vers" | wc -l) version name(s), loads $REAL   (in $OUT)"
