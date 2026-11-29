import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// A picture alone on the clipboard (a screenshot, a photo copied on an iPad) pastes into Sheets as a picture
/// at the active cell, as Excel does, in place of doing nothing.
final class SheetsPicturePasteTests: XCTestCase {
    /// A PNG header with an IHDR of the given pixel size: all the paste reads before placing it.
    private func png(_ w: UInt32, _ h: UInt32) -> Data {
        var d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52])
        for v in [w, h] { d.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)]) }
        d.append(contentsOf: [8, 6, 0, 0, 0, 0, 0, 0, 0])
        return d
    }

    func testAPictureOnTheClipboardPastesAtTheActiveCell() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.select(CellAddress("C3")!)
        let data = png(200, 100)
        Clipboard.setData(ClipboardData(text: nil, png: data))
        let grid = try XCTUnwrap(ui.state(SheetGridState.self))
        grid.paste()
        let until = Date().addingTimeInterval(2)
        while wb.sheet.drawings.isEmpty && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)); ui.pump() }
        let d = try XCTUnwrap(wb.sheet.drawings.first)
        guard case .picture(let path, let bytes) = d.kind else { return XCTFail("not a picture: \(d.kind)") }
        XCTAssertEqual(bytes, data)
        XCTAssertTrue(path.hasSuffix(".png"))
        let corner = wb.sheet.point(SheetMarker(col: 2, colOff: 0, row: 2, rowOff: 0))
        let box = wb.sheet.frame(d.anchor)
        XCTAssertEqual(box.x, corner.x, accuracy: 0.5)
        XCTAssertEqual(box.y, corner.y, accuracy: 0.5)
        XCTAssertEqual(box.width, 150, accuracy: 0.5, "200 px at 96 dpi is 150 pt")
        XCTAssertEqual(box.height, 75, accuracy: 0.5)
    }

    func testTextWithAPictureStillPastesTheText() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: SheetsShell(initialPath: nil, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1440, 932))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.select(CellAddress("A1")!)
        Clipboard.setData(ClipboardData(text: "hello", png: png(10, 10)))
        try XCTUnwrap(ui.state(SheetGridState.self)).paste()
        let until = Date().addingTimeInterval(2)
        while wb.sheet.cells[CellAddress("A1")!] == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)); ui.pump() }
        XCTAssertTrue(wb.sheet.drawings.isEmpty)
        XCTAssertEqual(wb.sheet.cells[CellAddress("A1")!]?.input, "hello")
    }
}
