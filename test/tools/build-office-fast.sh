#!/bin/bash
# test/tools/build-office-fast.sh [SCRATCH] — release OfficeApp without whole-module optimization.
# Cold 305 s instead of 772 s; an edit that changes OfficeText's interface 254 s instead of 586 s
# (a body-only edit is ~185 s either way). Checked on 2026-11-01 at dbee8cf1e: all 1,349 Word
# documents (756 + 593 LibreOffice) print BYTE-IDENTICAL PDFs to the default build, and the sweep
# is no slower. Slides is gated too (amd-7, 2026-11-01, tip 120672010): all 555 decks print byte-identical
# --deck-pdf output to the default build, same scores.
# BUILD_INCREMENTAL=1 adds -incremental (SwiftPM release builds are otherwise NOT incremental: all 210 files
# recompile every time). The render gate sets it for the base AND the PR build; a body edit then recompiles 1-4 files
# (42-50 s with link) instead of ~115 s; an interface change still rebuilds dependents (~4 min). Keep the scratch and
# source paths stable between builds.
# Needs STARLING_ENGINE_OUT etc. exported as in the AMD README. SCRATCH defaults to .build-shared.
# Priority (amd-perf, 2026-11-21, starling-bd): load was 470 on 192 cores, so the render gate lost the CPU to developers' builds
# and A/B runs. Everything run by hand is niced (children inherit it); a render-gate (RENDER_GATE=1) keeps normal priority.
if [ -z "${RENDER_GATE:-}" ] && [ -z "${STARLING_NICED:-}" ]; then export STARLING_NICED=1; exec nice -n 10 $(command -v ionice >/dev/null && echo ionice -c3) "$0" "$@"; fi
set -e
cd "$(dirname "$0")/../.."
SCR="${1:-$PWD/.build-shared}"
# Engine stamp (amd-perf, 2026-11-22): the engine library is rebuilt in place and its path is baked into the link, but
# neither -incremental nor SwiftPM notices a changed engine. A scratch built before an engine update (or against another
# engine path) kept stale objects and linked an OfficeApp that segfaulted on every deck, while a plain build was fine.
# When the engine library's path, size or mtime differs from the one the scratch was built with, drop the object state.
ENG="${STARLING_ENGINE_OUT:-}/libflutter_engine.so"
STAMP="$SCR/.engine-stamp"
NOW="$(readlink -f "$ENG" 2>/dev/null) $(stat -c '%s %Y' "$ENG" 2>/dev/null)"
# (amd-8, 2026-11-23, design C of amd-opus 20261123-181113) No Swift compile reads the engine tree (every include path is under sdk/);
# the engine is a LINK input only. So when only the library's size or mtime changed (a rebuild in place, the usual engine push),
# delete the two linked outputs (OfficeApp, libFlutterShared.so) and let SwiftPM relink: seconds, not a cold build (541-1689 s on
# every scratch of the fleet at each engine push). A changed engine PATH is baked into the link flags, so it still wipes everything,
# as does BUILD_ENGINE_WIPE=1. The smoke test below still guards the result.
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" != "$NOW" ]; then
  OLDP=$(cut -d" " -f1 "$STAMP"); NEWP=${NOW%% *}
  REL="$SCR/x86_64-unknown-linux-gnu/release"
  if [ "$OLDP" = "$NEWP" ] && [ -z "${BUILD_ENGINE_WIPE:-}" ]; then
    echo "build-office-fast: engine library changed since this scratch was built; relinking only (no recompile)" >&2
    rm -f "$REL/OfficeApp" "$REL/libFlutterShared.so"
  else
    echo "build-office-fast: engine path changed since this scratch was built; wiping object state (full rebuild)" >&2
    rm -rf "$REL"/*.build "$SCR"/release.yaml "$SCR"/build.db
  fi
fi
build() {
  swift build ${BUILD_JOBS:+-j $BUILD_JOBS} -c release --package-path apps/OfficeApp --scratch-path "${1:-$PWD/.build-shared}" \
    --product OfficeApp -Xswiftc -no-whole-module-optimization ${BUILD_INCREMENTAL:+-Xswiftc -incremental}
}
# Self-heal (amd-8, 2026-11-23): -incremental sometimes keeps a stale object after an interface change (a Chart initialiser
# gained parameters; Drawings.swift.o called the new one, a stale Chart.swift.o had only the old: "undefined reference to
# OfficeApp.Chart.init(type:title:...)", on the starling2 gate runner for PRs 1960-1965). The failure is in the LINK and is
# not in the PR. On an undefined reference, drop the object state and build once more, clean.
LOG="$(mktemp)"
build "$@" 2>&1 | tee "$LOG"; RC=${PIPESTATUS[0]}
if [ "$RC" != 0 ]; then
  if grep -q "undefined reference to" "$LOG"; then
    echo "build-office-fast: link error from a stale incremental object; wiping object state and rebuilding clean" >&2
    rm -rf "$SCR"/x86_64-unknown-linux-gnu/release/*.build "$SCR"/release.yaml "$SCR"/build.db
    build "$@"
  else rm -f "$LOG"; exit 1; fi
fi
rm -f "$LOG"
echo "$NOW" > "$STAMP"
# Smoke test (amd-perf, 2026-11-22): an incremental build once produced an OfficeApp that segfaulted on every deck
# while a plain build was fine. Run one small deck AND one small Word document through the fresh binary; a crash
# fails the build loudly and wipes the incremental state of EVERY module, plus the build plan (release.yaml) and the
# build database (build.db), so the next build cannot reuse a stale module. Wiping only OfficeApp.build was not
# enough: after a struct layout change in OfficeText, a stale OfficeText.build kept giving a binary that segfaulted
# on every deck (amd-perf, 2026-11-30). Skipped when no corpus file is present.
APP="$SCR/x86_64-unknown-linux-gnu/release/OfficeApp"
SMOKE=$(ls test/corpus/pptx-wordart/*.pptx /data/corpus-cache/test/corpus/pptx-wordart/*.pptx 2>/dev/null | head -1)
SMOKE_DOC=$(ls test/corpus/docx/docs/capitalized.docx /data/corpus-cache/test/corpus/docx/docs/capitalized.docx 2>/dev/null | head -1)
if [ -x "$APP" ]; then
  FAILED=
  if [ -n "$SMOKE" ] && ! "$APP" --deck-pdf "$SMOKE" "$(mktemp -u)".pdf >/dev/null 2>&1; then FAILED=$SMOKE; fi
  if [ -z "$FAILED" ] && [ -n "$SMOKE_DOC" ]; then
    OUT=$(mktemp -u).pdf
    if ! "$APP" --convert "$SMOKE_DOC" "$OUT" >/dev/null 2>&1; then FAILED=$SMOKE_DOC; fi
    rm -f "$OUT"
  fi
  if [ -n "$FAILED" ]; then
    echo "build-office-fast: SMOKE TEST FAILED: the new OfficeApp crashes on $FAILED. Wiping the incremental state of every module; rebuild (a clean build is slower)." >&2
    rm -rf "$SCR"/x86_64-unknown-linux-gnu/release/*.build "$SCR"/x86_64-unknown-linux-gnu/release/OfficeApp \
      "$SCR"/release.yaml "$SCR"/build.db
    exit 1
  fi
fi
