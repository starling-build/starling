// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Files the system asks the Mac app to open (a Finder double-click, Open With, a drop on the Dock icon,
// `open -a "Starling Office" file`): which of them Office can show, and as which editor. Pure, so it is tested
// without a window; main.swift feeds it what the Cocoa host receives and hands the result to the scene.

import Foundation

enum OpenRequest {
    /// What Office opens, by extension: the files File > Open lists (OfficeFormats.pickable) plus the binary Word
    /// file the reader translates. Must match the document types in build/macos-doc-types.txt (the Info.plist's
    /// CFBundleDocumentTypes): a type declared there and not handled here would open nothing.
    static let extensions: [String] = [
        "docx", "doc", "rtf", "txt", "text", "md", "markdown",
        "xlsx", "xls", "csv", "tsv",
        "pptx", "ppt",
    ]

    /// The one document to show for a request of `paths`, and the editor it opens in; nil if none is something Office
    /// reads. A window shows one document, so of several files the first it can read wins.
    /// `exists` is injectable for the test; a path that has gone (a stale Dock drop) is skipped.
    static func pick(_ paths: [String], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) })
        -> (path: String, kind: DocumentKind)? {
        for path in paths where extensions.contains(path.pathExtension.lowercased()) && exists(path) {
            return (path, DocumentKind.kind(forPath: path))
        }
        return nil
    }
}
