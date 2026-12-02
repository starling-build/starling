#!/usr/bin/env bash
# The built site in a browser (docs/plans/site.md): examples/site built
# into a folder, that folder served as GitHub Pages would serve it, and
# headless Chrome opening a page by its URL, reading it, moving to another
# page from the tree (the address bar following), and searching. Also the
# same site under a project base (/demo/).
#
#   test/site-web.sh        needs apps/OfficeApp/.build/debug/OfficeApp, the
#                           web stage, node and Chrome
#   SITE_PORT, OUT          defaults below; screenshots in OUT
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP="${OFFICE_APP:-$REPO/apps/OfficeApp/.build/debug/OfficeApp}"
STAGE="${STAGE:-$REPO/.stage-web-OfficeApp}"
OUT="${OUT:-${TMPDIR:-/tmp}/site-web}"
SERVE_PORT="${SITE_PORT:-18092}"
URL="http://127.0.0.1:$SERVE_PORT"
fails=0
pass() { echo "  ok    $1"; }
fail() { echo "  FAIL  $1"; fails=$((fails + 1)); }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 — got '$2', wanted '$3'"; fi; }
evals() { grep '^eval: ' "$1" | sed 's/^eval: //'; }
# (bash 3 on macOS has no mapfile: the eval lines are read in a loop.)

[ -x "$APP" ] || { echo "no OfficeApp at $APP" >&2; exit 2; }
[ -f "$STAGE/app.wasm" ] || { echo "no web stage at $STAGE" >&2; exit 2; }
command -v node >/dev/null || { echo "no node" >&2; exit 2; }

rm -rf "$OUT"; mkdir -p "$OUT"
cp -R "$REPO/examples/site" "$OUT/repo"
# The site names its repository, so the reader shows History.
python3 - "$OUT/repo/site.json" <<'PYX'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d['repository']='https://github.com/example/site'; json.dump(d, open(p,'w'), indent=2)
PYX
# A user site at the root, and the same site as a project site under /demo/.
"$APP" --site-build "$OUT/repo" --out "$OUT/www" --web "$STAGE" > "$OUT/build.log" 2>&1 || { cat "$OUT/build.log"; exit 2; }
"$APP" --site-build "$OUT/repo" --out "$OUT/www/demo" --web "$STAGE" --base /demo/ > "$OUT/build2.log" 2>&1 || { cat "$OUT/build2.log"; exit 2; }

cleanup() { [ -n "${PID:-}" ] && kill "$PID" 2>/dev/null; }
trap cleanup EXIT
python3 "$REPO/build/tools/web-serve.py" "$OUT/www" "$SERVE_PORT" > "$OUT/serve.log" 2>&1 &
PID=$!
for _ in $(seq 1 50); do curl -s -o /dev/null "$URL/manifest.json" && break; sleep 0.1; done

echo "── served as Pages would"
check "a page's shell is served at its route" "$(curl -s -o /dev/null -w '%{http_code}' "$URL/publishing/")" 200
check "the shell carries the page's title" "$(curl -s "$URL/publishing/" | grep -o 'og:title" content="[^"]*"')" 'og:title" content="Publishing"'
check "the manifest is served" "$(curl -s "$URL/manifest.json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["home"])')" index

echo "── headless Chrome: open by URL, read, move, search"
DRIVE=(node "$REPO/build/tools/web-drive.mjs")
export PORT="${DEVTOOLS:-9347}" CHROME_PROFILE="$OUT/chrome-profile" W=1400 H=900
rm -rf "$CHROME_PROFILE"
# The tree is in the sidebar: Welcome, Getting started, Publishing, About,
# 27px a row from y≈285; the search field sits above it at y≈233, and
# its hits take the tree's place.
URL="$URL/publishing/?a11y=1" "${DRIVE[@]}" wait 9000 shot "$OUT/1-publishing.png" \
    eval "document.title" eval "starling.debug('slug')" eval "starling.debug('text').slice(0, 40)" \
    clicklabel About wait 1500 shot "$OUT/2-about.png" \
    eval "location.pathname" eval "starling.debug('slug')" \
    eval "document.querySelector('#starling-text h1')?.textContent" \
    clicklabel "Search pages" wait 300 type "slug" wait 1200 shot "$OUT/3-search.png" \
    clicklabel "Getting started" wait 1500 eval "starling.debug('slug')" eval "location.pathname" \
    > "$OUT/drive.log" 2>&1
tail -3 "$OUT/drive.log" | sed 's/^/        /'
R=(); while IFS= read -r l; do R+=("$l"); done < <(evals "$OUT/drive.log")
check "the tab is titled after the page and site" "${R[0]:-}" '"Publishing — Starling Site"'
check "the app opened the page the URL names" "${R[1]:-}" '"publishing"'
check "the page's text is drawn" "${R[2]:-}" '"Publishing\nPublish builds the site into "'
check "a tree click moves the address bar" "${R[3]:-}" '"/about/"'
check "and the text layer for screen readers follows" "$(grep -c 'eval: "About"' "$OUT/drive.log")" 1
check "and opens that page" "${R[4]:-}" '"about"'
check "a search hit opens its page" "${R[6]:-}" '"getting-started"'
check "at its route" "${R[7]:-}" '"/getting-started/"'

echo "── a paged page: pages on a desktop, flow on a phone, contents with page numbers, a link to a paragraph"
# sample-paper came from a .docx and carries its page setup; 1403114754 is
# the id of its "Cryptographic Module Specification" heading.
URL="$URL/sample-paper/#p=1403114754" "${DRIVE[@]}" wait 12000 shot "$OUT/5-paged.png" \
    eval "starling.debug('view')" eval "+starling.debug('pages') > 3" \
    eval "starling.debug('toc').split('\n').filter(l => /^\d\t[1-9]\d*\t/.test(l)).length > 5" \
    eval "starling.debug('toc').split('\n').find(l => l.includes('Cryptographic Module Specification'))" \
    eval "starling.debug('caret')" eval "starling.debug('page')" \
    > "$OUT/drive3.log" 2>&1
P=(); while IFS= read -r l; do P+=("$l"); done < <(evals "$OUT/drive3.log")
check "a page with a page setup opens as pages on a desktop" "${P[0]:-}" '"pages"'
check "and has more than three of them" "${P[1]:-}" true
check "the contents carry page numbers" "${P[2]:-}" true
check "a heading's entry names its page" "$(printf '%s' "${P[3]:-}" | grep -c '^"1\\t[0-9]*\\tCryptographic Module Specification"$')" 1
check "the route's #p= opened at that paragraph" "${P[4]:-}" '"1403114754"'
check "scrolled to its page" "${P[5]:-}" '"8"'
# An external link in a page opens outside (window.open, stubbed); this
# paragraph, revealed at the top, has its link on its second line (the page
# is drawn on a canvas with no per-word nodes, so this one point is a
# coordinate: the link's first line, just under the toolbar).
URL="$URL/sample-paper/?a11y=1#p=70426741" "${DRIVE[@]}" wait 12000 eval "window.open = (u) => { window.__opened = u; return null; }; 'stubbed'" \
    click 600 167 wait 800 eval "window.__opened" > "$OUT/drive9.log" 2>&1
check "a link in the page opens outside" "$(evals "$OUT/drive9.log" | tail -1)" '"https://csrc.nist.gov/groups/STM/cmvp/index.html"'
W=800 H=900 URL="$URL/sample-paper/" "${DRIVE[@]}" wait 12000 eval "starling.debug('view')" > "$OUT/drive4.log" 2>&1
check "the same page is flow on a narrow screen" "$(evals "$OUT/drive4.log" | head -1)" '"flow"'
export W=1400 H=900
# A finger on the document scrolls it (a phone): three drags up, and the
# status bar's page has moved on.
URL="$URL/sample-paper/" "${DRIVE[@]}" wait 12000 eval "starling.debug('page')" \
    touchdrag 700 750 0 -500 touchdrag 700 750 0 -500 touchdrag 700 750 0 -500 wait 1500 \
    eval "+starling.debug('page') >= 2" > "$OUT/drive6.log" 2>&1
T=(); while IFS= read -r l; do T+=("$l"); done < <(evals "$OUT/drive6.log")
check "a page opens at its first page" "${T[0]:-}" '"1"'
check "a finger drag scrolls the document" "${T[1]:-}" true
# On a phone the tree is behind the brand header's Pages button
# ("Pages list"). A finger dragged over a row
# scrolls the list and must not open the row (the press is dropped once
# the finger moves past the tap slop); a tap on the row still opens it.
W=390 H=844 URL="$URL/?a11y=1" "${DRIVE[@]}" wait 9000 clicklabel "Pages list" wait 1000 shot "$OUT/6-phone-pages.png" \
    touchdraglabel "Getting started" 0 -150 wait 1000 eval "starling.debug('slug')" \
    clicklabel "Getting started" wait 1500 eval "starling.debug('slug')" > "$OUT/drive6b.log" 2>&1
M=(); while IFS= read -r l; do M+=("$l"); done < <(evals "$OUT/drive6b.log")
check "a finger dragged over the phone's page list opens nothing" "${M[0]:-}" '"index"'
check "a tap on a row still opens it" "${M[1]:-}" '"getting-started"'
# On a phone the Contents panel takes the reader's place (header button
# ("Contents", its entries are found by their text): a tap on an entry closes the
# panel and moves the caret to that heading.
W=390 H=844 URL="$URL/sample-paper/?a11y=1" "${DRIVE[@]}" wait 12000 eval "starling.debug('caret')" clicklabel Contents wait 1000 \
    shot "$OUT/7-phone-contents.png" clicklabel "Date: March 19, 2021" wait 1500 eval "starling.debug('caret')" \
    eval "starling.debug('toc').split('\n')[5].split('\t')[2]" shot "$OUT/8-phone-jumped.png" \
    eval "location.hash" eval "history.back(); 'back'" wait 1200 eval "location.hash" eval "starling.debug('top')" > "$OUT/drive6c.log" 2>&1
N=(); while IFS= read -r l; do N+=("$l"); done < <(evals "$OUT/drive6c.log")
# (The caret reads as a paragraph id, so the check is that it moved.)
check "a phone's Contents tap moves the caret to the heading" "$(printf '%s' "${N[1]:-}" | grep -Ec '^"[1-9][0-9]*"$')" 1
check "away from the first paragraph" "$([ -n "${N[0]:-}" ] && [ "${N[0]:-}" != "${N[1]:-}" ] && echo moved)" moved
check "the tap is a history entry naming the heading" "$(printf '%s' "${N[3]:-}" | grep -Ec '^"#.+"$')" 1
check "and Back returns to the page's start" "$([ "${N[5]:-}" = '""' ] && [ "${N[6]:-}" = "${N[0]:-}" ] && echo back)" back
# Find: the Find button opens a field after PDF; typing selects the first
# match. Copy: a double-click selects a word, Ctrl+C puts it on the system
# clipboard (stubbed here: the page's writeText records what it was given).
# The header, left to right: Pages, Flow, Contents, Link to paragraph, PDF,
# Word (x≈814), History (x≈893, since the site names its repository), Find
# (x≈969). History opens a new tab (stubbed: window.open records the URL).
# A reader sees only Pages, Flow, Contents and More (x≈605): More reveals
# the tools in that order, so the positions below hold once it is clicked.
STUB="navigator.clipboard.writeText = (t) => { window.__copied = t; return Promise.resolve(); }; window.open = (u) => { window.__opened = u; return null; }; 'stubbed'"
rm -rf "$OUT/downloads2"; mkdir -p "$OUT/downloads2"
URL="$URL/sample-paper/?a11y=1" "${DRIVE[@]}" downloads "$OUT/downloads2" wait 12000 eval "$STUB" clicklabel More wait 400 \
    dblclick 843 597 wait 500 eval "starling.debug('selection')" chord ctrl c wait 500 eval "window.__copied" \
    clicklabel History wait 500 eval "window.__opened" \
    clicklabel Find wait 500 type "Cryptographic Boundary" wait 800 eval "starling.debug('selection')" \
    clicklabel Word wait 1500 clicklabel PDF wait 1500 eval "location.pathname" \
    > "$OUT/drive7.log" 2>&1
F=(); while IFS= read -r l; do F+=("$l"); done < <(evals "$OUT/drive7.log")
check "a double-click selects a word" "${F[1]:-}" '"BoringCrypto"'
check "Ctrl+C puts the selection on the clipboard" "${F[2]:-}" '"BoringCrypto"'
check "History opens the page's commits on GitHub" "${F[3]:-}" '"https://github.com/example/site/commits/main/pages/sample-paper.json"'
check "find selects the first match of what is typed, case aside" "${F[4]:-}" '"cryptographic boundary"'
# Word and PDF are links to the build's static files on this origin, so the
# browser downloads them (a same-origin link is not a window.open).
check "Word downloads the page's static .docx" "$(ls "$OUT/downloads2" | grep -c '^sample-paper\.docx$')" 1
check "PDF opens the page's static PDF (shown or downloaded)" "$({ ls "$OUT/downloads2"; echo "${F[5]:-}"; } | grep -Ec 'sample-paper\.pdf')" 1
# Link to paragraph: a click into the page, then the button; the address
# bar gets #p=<id> and the clipboard the whole address.
URL="$URL/sample-paper/?a11y=1" "${DRIVE[@]}" wait 12000 eval "$STUB" clicklabel More wait 400 click 843 597 wait 300 \
    clicklabel "Link to paragraph" wait 500 eval "location.hash" eval "window.__copied === location.href && /#p=\d+$/.test(window.__copied)" \
    > "$OUT/drive8.log" 2>&1
L=(); while IFS= read -r l; do L+=("$l"); done < <(evals "$OUT/drive8.log")
check "Link to paragraph puts #p=<id> in the address bar" "$(printf '%s' "${L[1]:-}" | grep -Ec '^"#p=[0-9]+"$')" 1
check "and the whole address on the clipboard" "${L[2]:-}" true
# The Contents panel's "Introduction" (page 6, y≈586), clicked, moves the
# caret to that heading — and is a browser history entry: the address bar names the
# heading (its bookmark, else #p=<id>), Back returns to the page's start
# without reloading it, Forward to the heading again. (The PDF and Word
# buttons open the build's static files, checked above; the static PDF is
# served too.)
URL="$URL/sample-paper/?a11y=1" "${DRIVE[@]}" wait 12000 \
    clicklabel Contents wait 1500 clicklabel Introduction 1 wait 1500 eval "starling.debug('caret')" shot "$OUT/6-contents.png" \
    eval "location.hash" eval "starling.debug('top') === starling.debug('caret')" \
    eval "window.__stayed = 'yes'; history.back(); 'back'" wait 1200 \
    eval "location.hash" eval "starling.debug('top')" eval "window.__stayed" \
    eval "history.forward(); 'forward'" wait 1200 eval "location.hash" eval "starling.debug('top') === starling.debug('caret')" \
    > "$OUT/drive5.log" 2>&1
C=(); while IFS= read -r l; do C+=("$l"); done < <(evals "$OUT/drive5.log")
FIRST="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["document"]["paragraphs"][0]["id"])' "$OUT/repo/pages/sample-paper.json" 2>/dev/null || echo '?')"
check "a contents entry moves the caret to its heading" "$([ -n "${C[0]:-}" ] && [ "${C[0]:-}" != "\"$FIRST\"" ] && echo moved)" moved
check "and puts the heading in the address bar" "$(printf '%s' "${C[1]:-}" | grep -Ec '^"#(p=[0-9]+|[A-Za-z_][A-Za-z0-9_-]*)"$')" 1
check "scrolled to the top of the view" "${C[2]:-}" true
check "Back clears the address bar's place" "${C[4]:-}" '""'
check "and returns to the page's start" "${C[5]:-}" "\"$FIRST\""
check "without reloading the page" "${C[6]:-}" '"yes"'
check "Forward names the heading again" "${C[8]:-}" "${C[1]:-x}"
check "and scrolls back to it" "${C[9]:-}" true
check "the page's static PDF is served" "$(curl -s -o /dev/null -w '%{http_code}' "$URL/sample-paper/sample-paper.pdf")" 200

echo "── the same site under /demo/"
URL="$URL/demo/about/?a11y=1" "${DRIVE[@]}" wait 9000 shot "$OUT/4-demo.png" \
    eval "starling.debug('slug')" clicklabel Publishing wait 1500 eval "location.pathname" eval "starling.debug('slug')" \
    > "$OUT/drive2.log" 2>&1
D=(); while IFS= read -r l; do D+=("$l"); done < <(evals "$OUT/drive2.log")
check "a project site opens the page under its base" "${D[0]:-}" '"about"'
check "and moves within the base" "${D[1]:-}" '"/demo/publishing/"'
check "to the page clicked" "${D[2]:-}" '"publishing"'

echo
if [ $fails -eq 0 ]; then echo "site-web: all passed"; else echo "site-web: $fails failed"; fi
[ $fails -eq 0 ]
