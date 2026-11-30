// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// `--help` / `-h` and `--version`: answered before any host installs, so
// they print and exit 0 with no window and no display. Only the FIRST
// argument counts, so a value such as `-m -h` to another mode is not taken
// for a request for help. The usage lists the public modes only; the lab and
// bench flags (--bench, --layout, --trace-rules, --*-parts, --*-dump, ...)
// stay out of it on purpose.

enum CommandLineHelp {
    /// What to print for these arguments (argv, program name first), or nil
    /// when they ask for neither help nor the version.
    static func response(for arguments: [String], version: String?) -> String? {
        guard arguments.count >= 2 else { return nil }
        let name = programName(arguments[0])
        switch arguments[1] {
        case "--help", "-h": return usage(name)
        case "--version": return "\(name) \(version ?? "development build (no version stamp)")\n"
        default: return nil
        }
    }

    /// argv[0]'s last path component without a Windows `.exe`; falls back to
    /// the packaged command name.
    static func programName(_ argv0: String) -> String {
        var base = argv0
        if let cut = base.lastIndex(where: { $0 == "/" || $0 == "\\" }) { base = String(base[base.index(after: cut)...]) }
        if base.lowercased().hasSuffix(".exe") { base = String(base.dropLast(4)) }
        return base.isEmpty ? "starling-office" : base
    }

    static func usage(_ name: String) -> String {
        """
        Starling Office: Writer, Sheets and Slides.

        Usage:
          \(name) [file]                 open a document, workbook or deck
          \(name) --sheets | --slides    start in Sheets or Slides
          \(name) --site <dir|url>       open a site to read, edit and publish

        Without a window (no display needed):
          --convert <in> <out>                 convert a document, by file extension
                                               (out: .docx .rtf .md .txt or .pdf)
          --deck-pdf <in.pptx> <out.pdf>       a deck as PDF, as File > Export does
          --sheet-pdf <in.xlsx> <out.pdf>      a workbook as PDF, every visible sheet
          --xlsx-check <file.xlsx>...          recalculate and compare with Excel's values
          --site-create <parent> <title> [--from <file>]
                                               make a new local site
          --site-import <repo> <file> [--title T] [--under slug] [--template]
                                               add a document as a page; prints its slug
          --site-new <repo> <title> [--under slug]
                                               add a page from the site's template
          --site-update <repo> <slug> <file> [--apply]
                                               preview (or save) a revised page
          --site-build <repo> [--out dir] [--web stage] [--base /path/]
                                               build the site's folder (default <repo>/docs)
          --site-status <repo> [--out dir]     what is published and what is not
          --site-publish <repo> [--out dir] [--web stage] [-m message]
                                               build, commit and push the site; needs an
                                               author name and email (git config user.name
                                               and user.email, or Publishing settings)

          -h, --help                           this text
          --version                            the version

        """
    }
}
