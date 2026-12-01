# Starling Office 0.5.0: release record

Writer, Sheets and Slides for macOS, Windows and Linux, plus the web
build. This file records what was published and how it was checked. The
facts are from the coordinator's release notes of 2026-12-01 (starling-bd),
checked for this file against the GitHub release (asset names, sizes and
`SHA256SUMS`). The suite itself is described in `docs/office-suite.md`.

## Release

- Published 2026-12-01 00:02:59 UTC, marked Latest:
  https://github.com/starling-build/starling/releases/tag/office-v0.5.0
- Tag `office-v0.5.0` = `bebe0bc5b`, the tip of `release-office-0.5.0`.
- Engine: `release-office-0.5.0` at `d6c1ad7f572` (not tagged).
- Previous release: `office-v0.1.0`, 2026-10-14.
- Every package holds the same compiled app as the tip. The commits after
  `0c22bdb00` are platform-only: `0ddc455fd` (Windows finds git for
  Sites) and `bebe0bc5b` (Linux copies the web files as a normal user).

## Artifacts

| File | Bytes | SHA-256 | Built from |
|---|---|---|---|
| `starling-office-0.5.0-macos-arm64.zip` | 411,282,105 | `217ec697592e10f0c67e44b9abbd2f018ea40eba8df391773760bd13eb1bca10` | `0c22bdb00`, on the Mac |
| `starling-office-0.5.0-windows-x86_64.zip` | 461,994,640 | `c9a5537c1600027619d56614851c9b50e7a0d3a54b9831a0b96ae8eaf87350c7` | `0ddc455fd`, on the Windows print machine |
| `starling-office_0.5.0_amd64.deb` | 412,269,186 | `eae4593b0c4ed7409b19a42e2ad4222465622be66ef88ad40d0ecc63d9f5cdee` | `bebe0bc5b` |
| `starling-office_0.5.0_x86_64.flatpak` | 326,323,136 | `0e458819b181afaa2608cb2624c2f8aeefcd6c68149676d1f018361763645962` | `bebe0bc5b`; carries git 2.53.0 |

The release also has a `SHA256SUMS` file.

The packages are large because each carries the app's web build beside
the executable (Publish site copies it into every site), and the web
build holds a second copy of the fonts. Accepted for 0.5.0; a follow-up
for 0.5.1 (`docs/plans/board/20261130-012229-amd-8.md`).

## Web

Live on 2026-12-01 at about 04:50 UTC: office, writer, slides and sheets
`.starling.build`, each reporting 0.5.0 from `bebe0bc5b`.

- App WebAssembly: 60.07 MB (13.3 MB with Brotli, 21.1 MB with gzip).
  The October build was 5.4 MB with Brotli and 8.4 MB with gzip.
- The growth is the Word layout engine and the app code. An 8.8 MB width
  table for Sheets is the 0.5.1 follow-up.
- The size ceiling in `build/web-app.sh` was raised to 66 MB
  (`5de862884`).

## Gates at the release tip

- Unit tests: 3,487 run, 67 skipped, 0 failures (board, amd-8's round of
  2026-11-29).
- Native against browser layout: 62 checks passed (same round).

## Clean-machine round

Each run was on a fresh virtual machine restored from a clean snapshot,
installing exactly as the release notes say.

| Machine | Checked | Result |
|---|---|---|
| macOS 26.6.2 (Tart VM, vanilla image) | Unzip, move to `/Applications`; code signature; `--version`, `--help`; docx to pdf, xlsx to pdf, pptx to pdf, docx to docx; `open -a` with a docx, an xlsx and a pptx, at launch and while running | All pass. Each file opens in the right editor. |
| Windows 11 Pro 26H2, build 26300 (libvirt VM, no git installed) | The zip unpacks to one folder; `--version` by absolute and bare path; the four conversions; the window opens with a docx and with no file; the update check; Sites with no git | All pass. No missing-DLL errors. Sites end with a clear "Git was not found" message. On the print machine, which has git, Sites create, build and publish to a bare repository. |
| Ubuntu 26.04.1 desktop (LXD VM) | `apt install` of the `.deb` (pulls in git and curl); `--version`, `--help`; the four conversions; Publish site end to end as the normal desktop user; dock icons; the update check; start with no display | All pass. Three distinct dock icons. No display gives exit 1, not a crash. |
| Fedora 45, GNOME (LXD VM) | `flatpak install` from the file with the GNOME 49 runtime from Flathub; the same checks; Publish site with the Flatpak's own git | All pass. |

### Found and fixed by the round, before publication

- macOS: Finder open did not work at all (fixed in R-MAC-OPEN). Unzipping
  straight into `/Applications` fails with "Operation not permitted", so
  the notes now say unzip, then move.
- Linux: one shared dock icon for the three editors; a crash (SIGILL)
  with no display; the update check needed a `curl` program; the Flatpak
  had no network permission; Sites had no git in the Flatpak or the
  `.deb`; the site build failed for a normal user because the copied web
  files kept root's ownership (R-LINUX-1, R-LINUX-2;
  `docs/plans/board/20261130-190505-amd-8.md`,
  `docs/plans/board/20261130-232045-amd-8.md`).
- Windows: `--version` and the update check failed on a backslash path;
  Sites could not start git.
- All platforms: `--help` and `--version`; the Windows zip now unpacks
  into one folder (R-POLISH-1,
  `docs/plans/board/20261130-200010-amd-8.md`).

### Not tested anywhere in the round

- Editing, saving and printing inside the window.
- A real GPU: every VM rendered in software.
- A real browser download through Windows SmartScreen. A download marked
  as coming from the web shows "Unknown Publisher", because the exe is
  unsigned.
- GNOME on Wayland for the dock-icon fix was listed as needing a retest
  in R-LINUX-1.

## Known limits of the packages

- macOS: Apple silicon only; not notarized, so macOS holds a downloaded
  copy on first launch.
- Windows: x86-64 only; a portable zip, unsigned; nothing is installed or
  registered, so double-clicking a document does not find the app.
- Linux: x86-64 only; the `.deb` needs libgtk-3 3.24.22 or later.
- Publish site needs git (bundled in the Flatpak, a dependency of the
  `.deb`, installed separately on Windows).
