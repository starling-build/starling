// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The Mac's own Open and Save panels (NSOpenPanel / NSSavePanel) for the host hooks `openRequested`,
// `exportRequested` and `pickRequested`: Finder's sidebar, tags, iCloud Drive, Quick Look, drag-in paths and
// the user's own "recent folders", none of which the in-app panel (Linux, Windows, web) has. This file's
// first half is plain Swift (which formats a name can be saved as, what a name becomes when the format
// changes), so a test can reach it; the panels themselves are the second half, macOS only.

import Foundation

enum NativePanelPlan {
    /// One row of the Save panel's format chooser.
    struct SaveFormat: Equatable {
        let ext: String
        let label: String
    }

    /// The formats a document named `name` can be saved as, the name's own first: the Save panel's chooser.
    /// A file of one kind never offers another kind's formats (a deck is not saved as a spreadsheet), and a name
    /// outside all of them (an export's `.pdf`) offers just itself.
    static func saveFormats(forName name: String) -> [SaveFormat] {
        let ext = name.pathExtension.lowercased()
        let family: [SaveFormat]
        switch DocumentKind.kind(forPath: name) {
        case .presentation: family = [SaveFormat(ext: "pptx", label: "PowerPoint Presentation (.pptx)")]
        case .workbook:
            family = [SaveFormat(ext: "xlsx", label: "Excel Workbook (.xlsx)"),
                      SaveFormat(ext: "csv", label: "CSV, comma separated (.csv)"),
                      SaveFormat(ext: "tsv", label: "Tab separated text (.tsv)")]
        case .document:
            if !OfficeFormats.writable.contains(ext) { return [SaveFormat(ext: ext, label: "\(ext.uppercased()) (.\(ext))")] }
            family = [SaveFormat(ext: "docx", label: "Word Document (.docx)"),
                      SaveFormat(ext: "rtf", label: "Rich Text Format (.rtf)"),
                      SaveFormat(ext: "md", label: "Markdown (.md)"),
                      SaveFormat(ext: "txt", label: "Plain Text (.txt)")]
        }
        // .ppt / .xls and the like are read, not written: the family's first stands in for them.
        guard let own = family.first(where: { $0.ext == ext }) else { return family }
        return [own] + family.filter { $0 != own }
    }

    /// `name` with its extension changed to `ext` ("Report.docx", "md" → "Report.md"; a name with none gains it).
    static func rename(_ name: String, toExtension ext: String) -> String {
        let base = name.pathExtension.isEmpty ? name : name.deletingPathExtension
        return base + "." + ext
    }

    /// The extensions the Open panel shows: everything any editor reads, since a pick of another kind
    /// switches the window to that editor.
    static var openExtensions: [String] { OfficeFormats.pickable + ["pps", "pot"] }
}

#if os(macOS)
import AppKit
import UniformTypeIdentifiers

enum NativeFilePanels {
    private static func types(_ exts: [String]) -> [UTType] {
        exts.compactMap { UTType(filenameExtension: $0) }
    }

    /// Runs `panel` as a sheet on the window in front, or on its own where there is none.
    private static func run(_ panel: NSSavePanel, _ done: @escaping (Bool) -> Void) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.isVisible {
            panel.beginSheetModal(for: window) { done($0 == .OK) }
        } else {
            panel.begin { done($0 == .OK) }
        }
    }

    /// File > Open: one document of any kind Office reads. `done` gets its path, nil if the user cancelled.
    static func open(extensions: [String] = NativePanelPlan.openExtensions, start: String? = nil,
                     done: @escaping (String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a document to open"
        let allowed = types(extensions)
        if !allowed.isEmpty { panel.allowedContentTypes = allowed }
        if let start { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        run(panel) { ok in done(ok ? panel.url?.path : nil) }
    }

    /// A folder (the site wizard's location).
    static func folder(start: String? = nil, done: @escaping (String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if let start { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        run(panel) { ok in done(ok ? panel.url?.path : nil) }
    }

    /// File > Save As and Export: a place and a name, in one of the formats `name`'s kind can be saved as (a pop-up
    /// under the name; changing it changes the name's extension). `done` gets the chosen path, nil if cancelled.
    static func save(name: String, start: String? = nil, done: @escaping (String?) -> Void) {
        let formats = NativePanelPlan.saveFormats(forName: name)
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = name
        if let start { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        let chooser = FormatChooser(panel: panel, formats: formats)
        if formats.count > 1 { panel.accessoryView = chooser.view }
        chooser.apply(formats[0], rename: false)
        // (The pop-up's target is weak: the panel keeps the chooser alive.)
        objc_setAssociatedObject(panel, &chooserKey, chooser, .OBJC_ASSOCIATION_RETAIN)
        run(panel) { ok in
            guard ok, let url = panel.url else { done(nil); return }
            done(url.path)
        }
    }

    private nonisolated(unsafe) static var chooserKey: UInt8 = 0

    /// The pop-up in the Save panel's accessory view.
    private final class FormatChooser: NSObject {
        let panel: NSSavePanel
        let formats: [NativePanelPlan.SaveFormat]
        let view: NSView
        private let popUp = NSPopUpButton(frame: .zero, pullsDown: false)

        init(panel: NSSavePanel, formats: [NativePanelPlan.SaveFormat]) {
            self.panel = panel
            self.formats = formats
            let label = NSTextField(labelWithString: "Format:")
            let box = NSStackView(views: [label, popUp])
            box.orientation = .horizontal
            box.spacing = 8
            box.edgeInsets = NSEdgeInsets(top: 8, left: 24, bottom: 8, right: 24)
            view = box
            super.init()
            popUp.addItems(withTitles: formats.map(\.label))
            popUp.target = self
            popUp.action = #selector(changed)
        }

        @objc private func changed() {
            let i = popUp.indexOfSelectedItem
            guard formats.indices.contains(i) else { return }
            apply(formats[i], rename: true)
        }

        func apply(_ format: NativePanelPlan.SaveFormat, rename: Bool) {
            if let type = UTType(filenameExtension: format.ext) { panel.allowedContentTypes = [type] }
            if rename { panel.nameFieldStringValue = NativePanelPlan.rename(panel.nameFieldStringValue, toExtension: format.ext) }
        }
    }

    /// Adds `path` to the Dock icon's and the Apple menu's recent documents.
    static func noteRecent(_ path: String) {
        NSDocumentController.shared.noteNewRecentDocumentURL(URL(fileURLWithPath: path))
    }
}
#endif
