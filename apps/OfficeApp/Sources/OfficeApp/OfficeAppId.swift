// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import Foundation

/// The window's application id for each editor: the Wayland app_id and X11
/// WM_CLASS a desktop matches to a `.desktop` entry to pick the dock icon.
/// Writer, Sheets and Slides are three entries over one binary, so each
/// editor needs its own id, equal to its entry's name (and StartupWMClass):
/// `starling-writer` etc. from the .deb, the Flatpak's exported ids
/// (`build.starling.Office`, `.Sheets`, `.Slides`) inside a Flatpak.
enum OfficeAppId {
    static func of(_ kind: DocumentKind, flatpakId: String?) -> String {
        if let flatpakId, !flatpakId.isEmpty {
            switch kind {
            case .document: return flatpakId
            case .workbook: return flatpakId + ".Sheets"
            case .presentation: return flatpakId + ".Slides"
            }
        }
        switch kind {
        case .document: return "starling-writer"
        case .workbook: return "starling-sheets"
        case .presentation: return "starling-slides"
        }
    }

    /// This process's id for `kind` (Flatpak sets FLATPAK_ID).
    static func current(_ kind: DocumentKind) -> String {
        of(kind, flatpakId: ProcessInfo.processInfo.environment["FLATPAK_ID"])
    }

    /// Moves the window to `kind`'s entry, for a window that switches editor.
    static func show(_ kind: DocumentKind) {
        hostSetWindowAppId?(current(kind))
    }
}
