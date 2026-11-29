// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// The iPad's documents: Recent is the host's list of originals (the editors only ever see working copies, which are
/// gone when the window closes), and a tap on one opens it the host's way; Share in Sheets sends the workbook itself.
final class HostRecentShareTests: XCTestCase {
    private var keptRecent: (() -> [String])?
    private var opened: [String] = []

    override func setUp() {
        keptRecent = OfficeHost.hostRecent
        opened = []
        OfficeHost.hostRecent = { ["/iCloud/Reports/Minutes.docx", "/iCloud/Reports/Budget.docx"] }
        OfficeScene.main.openRecent = { [unowned self] in self.opened.append($0) }
    }

    override func tearDown() {
        OfficeHost.hostRecent = keptRecent
        OfficeScene.main.openRecent = nil
        OfficeScene.main.shareRequested = nil
    }

    private func wordHome() -> (WidgetTester, OfficeSession) {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: OfficeShell(initialPath: nil, startBlank: true, startHome: true),
                                        title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        ui.pump()
        return (ui, ui.state(OfficeShellState.self)!.session)
    }

    func testHomeListsTheHostsOriginals() {
        let (ui, _) = wordHome()
        let texts = ui.texts()
        XCTAssertTrue(texts.contains("Minutes.docx"), "Recent does not list the host's documents")
        XCTAssertTrue(texts.contains("Budget.docx"))
    }

    func testARecentDocumentOpensThroughTheHost() {
        let (ui, session) = wordHome()
        XCTAssertTrue(ui.tap(text: "Budget.docx"))
        ui.pump()
        XCTAssertEqual(opened, ["/iCloud/Reports/Budget.docx"], "the host opens the original, with its access")
        XCTAssertNil(session.path, "the editor did not open the bare path itself")
    }

    func testSheetsSharesTheWorkbookItself() throws {
        var shared: (name: String, data: Data?)?
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HostShare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        OfficeScene.main.shareRequested = { name, prepare, _, done in
            let path = dir.appendingPathComponent(name).path
            prepare(path) { ok in
                shared = (name, ok ? FileManager.default.contents(atPath: path) : nil)
                done(ok ? name : nil)
            }
        }
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1280, 800))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let state = try XCTUnwrap(ui.state(SheetsShellState.self))
        state.wb.setInputs([(CellAddress(row: 0, col: 0), "shared as a workbook")])
        state.session.onShare?("xlsx")
        ui.pump()
        let got = try XCTUnwrap(shared)
        XCTAssertTrue(got.name.hasSuffix(".xlsx"), got.name)
        let book = try Xlsx.read(try XCTUnwrap(got.data, "the workbook was not written"))
        XCTAssertEqual(book.sheets.first?.cells[CellAddress(row: 0, col: 0)]?.input, "shared as a workbook")
    }
}
