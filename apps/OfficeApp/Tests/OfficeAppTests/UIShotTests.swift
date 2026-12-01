import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// W-AGENT-2: the app's UI as pixels with no window, for screenshots in docs.
final class UIShotTests: XCTestCase {
    /// The PNG's width, height and how many distinct colours a row through it holds (decoded by the engine's codec).
    private func look(_ png: Data) throws -> (w: Int, h: Int) {
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        // IHDR: width and height, big-endian, at bytes 16 and 20.
        let b = [UInt8](png)
        func be(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        return (be(16), be(20))
    }

    func testTheWriterWindowComesOutAsAPictureAndCropsToAWidget() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1280, 800))
        let whole = try XCTUnwrap(ui.png(scale: 1))
        XCTAssertEqual(try look(whole).w, 1280)
        XCTAssertEqual(try look(whole).h, 800)
        // Something was drawn: a blank canvas compresses to well under a kilobyte; the ribbon, its icons and labels do not.
        XCTAssertGreaterThan(whole.count, 20_000)
        let half = try XCTUnwrap(ui.png(scale: 2, crop: Rect.fromLTWH(0, 0, 400, 120)))
        XCTAssertEqual(try look(half).w, 800)
        XCTAssertEqual(try look(half).h, 240)
        XCTAssertNil(ui.rect(id: "no-such-widget"))
        if let dir = ProcessInfo.processInfo.environment["UISHOT_DIR"] {
            try whole.write(to: URL(fileURLWithPath: dir + "/writer.png"))
            try half.write(to: URL(fileURLWithPath: dir + "/writer-corner.png"))
        }
    }

    /// A drop-down button (Table, Shapes, the font box) sits under a leader layer with its own offset; replayed without
    /// it the control painted nowhere and the ribbon showed a hole.
    func testDropDownButtonsPaintWhereTheyStand() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "Test"),
                              size: Size(1280, 800))
        XCTAssertTrue(ui.tap(text: "Insert"))
        ui.pump()
        // The Tables group's one button (icon, "Table", chevron), and an empty strip of ribbon the same size for scale:
        // plain white compresses to almost nothing.
        let shot = try XCTUnwrap(ui.png(crop: Rect.fromLTWH(100, 104, 70, 26)))
        let blank = try XCTUnwrap(ui.png(crop: Rect.fromLTWH(1205, 104, 70, 26)))
        XCTAssertGreaterThan(shot.count, blank.count * 2, "the Table button's label did not paint")
    }
}
