// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The Mac's own Open / Save As panels: what the format chooser offers, and what the editors do with the path a host
/// panel hands them (the panels themselves are system windows no test can tap; a stand-in host plays them).
final class NativeFilePanelsTests: XCTestCase {
    func testTheSaveChooserOffersTheKindsOwnFormatsWithTheNamesFirst() {
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "Report.docx").map(\.ext), ["docx", "rtf", "md", "txt"])
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "Notes.md").map(\.ext), ["md", "docx", "rtf", "txt"])
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "Deck.pptx").map(\.ext), ["pptx"], "a deck is not saved as a sheet")
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "Book.xlsx").map(\.ext), ["xlsx", "csv", "tsv"])
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "data.tsv").map(\.ext), ["tsv", "xlsx", "csv"])
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "Old.xls").map(\.ext), ["xlsx", "csv", "tsv"],
                       "a format read but not written falls back to the kind's own")
        XCTAssertEqual(NativePanelPlan.saveFormats(forName: "Report.pdf").map(\.ext), ["pdf"], "an export keeps its format")
    }

    func testChangingTheFormatChangesTheExtension() {
        XCTAssertEqual(NativePanelPlan.rename("Report.docx", toExtension: "md"), "Report.md")
        XCTAssertEqual(NativePanelPlan.rename("My.Report.docx", toExtension: "rtf"), "My.Report.rtf")
        XCTAssertEqual(NativePanelPlan.rename("Untitled", toExtension: "txt"), "Untitled.txt")
    }

    func testOpenShowsEveryKindOfFileTheEditorsRead() {
        for ext in ["docx", "rtf", "md", "txt", "pptx", "xlsx", "csv", "tsv", "xls"] {
            XCTAssertTrue(NativePanelPlan.openExtensions.contains(ext), ext)
        }
    }

    // MARK: A host panel's path reaching the editors

    private var dir = ""
    private var restoreHook: (() -> Void)?

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "native-panels-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let kept = OfficeScene.main.exportRequested
        restoreHook = { OfficeScene.main.exportRequested = kept }
    }

    override func tearDown() {
        restoreHook?()
        try? FileManager.default.removeItem(atPath: dir)
    }

    /// A stand-in for the Mac's Save panel: "the user" picks `dir/<name>`, and the host does what main.swift's does.
    private func chooseInDirectory(as chosenName: String? = nil) {
        OfficeScene.main.exportRequested = { [dir] name, prepare, _, done in
            let path = dir + "/" + (chosenName ?? name)
            prepare(path) { ok in done(ok ? path : nil) }
        }
    }

    func testWriterSaveAsLandsInTheChosenPlaceAndTheEditorFollows() throws {
        #if !os(macOS)
        // (Only the Mac's panel names the real place and the editor follows it; the iPad's host moves a temporary copy itself.)
        throw XCTSkip("Save As follows a host panel's path on macOS only")
        #endif
        chooseInDirectory(as: "Chosen.docx")
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let state = try XCTUnwrap(ui.state(OfficeShellState.self))
        state.session.onSaveAs?()
        ui.pump()
        let path = dir + "/Chosen.docx"
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "the file is where the panel said")
        XCTAssertEqual(state.session.path, path, "the editor carries on in the copy: later saves go there")
        XCTAssertFalse(state.session.dirty)
    }

    func testSlidesSaveAsLandsInTheChosenPlaceAndTheEditorFollows() throws {
        #if !os(macOS)
        // (Only the Mac's panel names the real place and the editor follows it; the iPad's host moves a temporary copy itself.)
        throw XCTSkip("Save As follows a host panel's path on macOS only")
        #endif
        chooseInDirectory(as: "Chosen.pptx")
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let state = try XCTUnwrap(ui.state(SlidesShellState.self))
        state.session.onSaveAs?()
        ui.pump()
        let path = dir + "/Chosen.pptx"
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(state.session.path, path)
    }

    func testSheetsSaveAsAsCsvWritesCsvAndFollows() throws {
        #if !os(macOS)
        // (Only the Mac's panel names the real place and the editor follows it; the iPad's host moves a temporary copy itself.)
        throw XCTSkip("Save As follows a host panel's path on macOS only")
        #endif
        chooseInDirectory(as: "Chosen.csv")
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let state = try XCTUnwrap(ui.state(SheetsShellState.self))
        state.wb.setInputs([(CellAddress(row: 0, col: 0), "hello")])
        state.session.onSaveAs?()
        ui.pump()
        let path = dir + "/Chosen.csv"
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8).trimmingWhitespace(), "hello")
        XCTAssertEqual(state.session.path, path)
    }

    func testAnExportLeavesTheDocumentWhereItWas() throws {
        chooseInDirectory()
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let state = try XCTUnwrap(ui.state(OfficeShellState.self))
        state.session.onExport?("pdf")
        ui.pump()
        XCTAssertNil(state.session.path, "Export writes a copy; the document is still the untitled one")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir).contains { $0.hasSuffix(".pdf") })
    }
}
