#!/bin/bash
# flatpak-git.sh <flatpak-app-dir> [<runtime-version>]
#
# Builds git inside the GNOME SDK and installs it into a Flatpak app tree
# (<flatpak-app-dir>/files = /app): /app/bin/git, its helpers under
# /app/libexec/git-core, the licence and the exact source it was built from
# under /app/share/doc/starling-office/git/.
#
# Why: Sites (create, save, publish) run git, and the GNOME runtime has none,
# so in the Flatpak every Sites action failed with "Install Git and try
# again". git ships as its own program (GPL-2), run as a child process, never
# linked into the app; the source tarball rides along to satisfy GPL-2 §3(a).
# It is built against the runtime's own libcurl, OpenSSL, zlib, pcre2 and
# expat, so HTTPS and ssh:// pushes use the runtime's libraries (ssh is in
# the runtime). The tarball is pinned by sha256 and cached.
#
# Needs: flatpak with org.gnome.Sdk//<runtime-version> installed (flatpak
# install flathub org.gnome.Sdk//49) and network for the first download.
set -euo pipefail
APP=${1:?usage: flatpak-git.sh <flatpak-app-dir> [<runtime-version>]}
RUNTIME_VER=${2:-49}
GIT_VER=2.53.0
GIT_SHA256=5818bd7d80b061bbbdfec8a433d609dc8818a05991f731ffc4a561e2ca18c653
TARBALL=git-$GIT_VER.tar.xz
URL=https://mirrors.edge.kernel.org/pub/software/scm/git/$TARBALL
CACHE=${STARLING_CACHE:-$HOME/.cache/starling}/git
JOBS=${JOBS:-$(nproc)}; [ "$JOBS" -gt 32 ] && JOBS=32

flatpak info "org.gnome.Sdk//$RUNTIME_VER" >/dev/null 2>&1 || {
    echo "flatpak-git: org.gnome.Sdk//$RUNTIME_VER is not installed (flatpak install flathub org.gnome.Sdk//$RUNTIME_VER)" >&2; exit 1; }
mkdir -p "$CACHE"
if ! echo "$GIT_SHA256  $CACHE/$TARBALL" | sha256sum -c --status 2>/dev/null; then
    curl -fsSL -o "$CACHE/$TARBALL.part" "$URL"
    echo "$GIT_SHA256  $CACHE/$TARBALL.part" | sha256sum -c --status ||
        { echo "flatpak-git: $URL does not match its pinned sha256" >&2; rm -f "$CACHE/$TARBALL.part"; exit 1; }
    mv -f "$CACHE/$TARBALL.part" "$CACHE/$TARBALL"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/flatpak-git.XXXXXX"); trap 'rm -rf "$work"' EXIT
tar -xJf "$CACHE/$TARBALL" -C "$work"
# The build runs in the SDK sandbox; it sees only $work. prefix=/app is where
# git looks for its helpers and templates at run time.
flatpak run --filesystem="$work" --command=sh "org.gnome.Sdk//$RUNTIME_VER" -c "
    set -e; cd '$work/git-$GIT_VER'
    make -j$JOBS prefix=/app NO_PERL=1 NO_PYTHON=1 NO_TCLTK=1 NO_GETTEXT=1 NO_INSTALL_HARDLINKS=1 \
        DESTDIR='$work/dest' INSTALL_SYMLINKS=1 all strip install >'$work/build.log' 2>&1 ||
        { tail -30 '$work/build.log'; exit 1; }" >&2
D="$work/dest/app"
[ -x "$D/bin/git" ] && [ -x "$D/libexec/git-core/git-remote-https" ] ||
    { echo "flatpak-git: the build did not produce git and git-remote-https" >&2; exit 1; }
# Keep what the app runs: git and its helpers, plus the repository templates.
# Drop gitk/git-gui leftovers, shell completion and docs.
mkdir -p "$APP/files/bin" "$APP/files/libexec" "$APP/files/share"
cp -a "$D/bin/git" "$APP/files/bin/git"
cp -a "$D/libexec/git-core" "$APP/files/libexec/"
cp -a "$D/share/git-core" "$APP/files/share/"
doc="$APP/files/share/doc/starling-office/git"
mkdir -p "$doc"
cp "$work/git-$GIT_VER/COPYING" "$doc/COPYING"
cp "$CACHE/$TARBALL" "$doc/$TARBALL"
cat > "$doc/README" <<README
git $GIT_VER, built from $TARBALL (sha256 $GIT_SHA256, from $URL)
inside org.gnome.Sdk//$RUNTIME_VER with:
  make prefix=/app NO_PERL=1 NO_PYTHON=1 NO_TCLTK=1 NO_GETTEXT=1 NO_INSTALL_HARDLINKS=1 INSTALL_SYMLINKS=1 all strip install
git is free software under the GNU General Public License version 2 (COPYING).
It ships as a separate program that Starling Office runs for Sites; the
complete source it was built from is the tarball beside this file.
README
echo "git $GIT_VER: built in org.gnome.Sdk//$RUNTIME_VER, installed into $APP/files ($(du -sh "$APP/files/libexec/git-core" | cut -f1) of helpers)"
