#!/usr/bin/env bash
# Prepare a checkout for building:
#   1. the `engine` symlink at the repo root -> a starling-engine checkout's
#      engine/ directory. Everything here reaches the engine through this link:
#      bridge headers, libflutter_engine.so / libflutter_linux_drm.so, icudtl.dat.
#   2. the Swift toolchain's libxml2 compat symlink, needed on Ubuntu 26.04.
#
# The Flutter->Swift framework needs no linking: it lives IN this repo at
# sdk/ (folded back from the separate starling-sdk repo as a git subtree,
# 2026-08 — split again with `git subtree split --prefix=sdk` if it ever
# moves back out).
#
#   ./bootstrap.sh [path-to-starling-engine-checkout]
#
# Default: $STARLING_ENGINE else ../starling-engine.
set -euo pipefail
cd "$(dirname "$0")"
ENG="${1:-${STARLING_ENGINE:-../starling-engine}}"
[ -d "$ENG/engine/src/flutter" ] || {
    echo "error: no engine checkout at '$ENG' (expected <path>/engine/src/flutter)" >&2
    exit 1
}
ln -sfn "$ENG/engine" engine
echo "engine -> $(readlink engine)"

# Ubuntu 26.04 ships libxml2.so.16 only, but the Swift 6.2.4 toolchain is an
# ubuntu24.04 build and links libxml2.so.2 — without it swift-build cannot even
# start. libFoundationXML.so's RUNPATH is $ORIGIN, so a library beside it fixes
# it with nothing system-wide changed. A bare symlink to .so.16 works but makes
# every Swift program print ten "no version information available" lines, so
# build/tools/libxml2-compat.sh writes a stand-in that carries the version
# names (it also replaces the old symlink); the symlink is only the fallback
# when that cannot run. No-op on releases that still ship .so.2, and once the
# toolchain has a native 26.04 build. See docs/BUILDING.md.
SWIFT_LIB="${STARLING_SWIFT_TOOLCHAIN:-$HOME/.local/share/swiftly/toolchains/6.2.4}/usr/lib/swift/linux"
SYS_LIB=/usr/lib/x86_64-linux-gnu
if [ -d "$SWIFT_LIB" ] && [ ! -e "$SYS_LIB/libxml2.so.2" ] && [ -e "$SYS_LIB/libxml2.so.16" ] &&
   { [ ! -e "$SWIFT_LIB/libxml2.so.2" ] || [ "$(readlink -f "$SWIFT_LIB/libxml2.so.2")" = "$(readlink -f "$SYS_LIB/libxml2.so.16")" ]; }; then
    if ! build/tools/libxml2-compat.sh "$SWIFT_LIB/libFoundationXML.so" "$SWIFT_LIB"; then
        [ -e "$SWIFT_LIB/libxml2.so.2" ] || ln -s "$SYS_LIB/libxml2.so.16" "$SWIFT_LIB/libxml2.so.2"
        echo "libxml2.so.2 -> libxml2.so.16   (in $SWIFT_LIB; Swift programs will print version warnings)"
    fi
fi
