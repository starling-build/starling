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

    // MARK: W-AGENT-4

    /// A document built by the agent and saved: `pages` page breaks, a picture on the first page if asked.
    private func savedDocument(pages: Int, picture: Bool) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uishot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var doc = WordDesign.blank(defaultLine: nil)
        doc.paragraphs = [RichParagraph(text: "One")]
        let s = AgentSession(document: doc)
        func run(_ r: [String: Any]) {
            let data = try! JSONSerialization.data(withJSONObject: r)
            let reply = s.handle(String(decoding: data, as: UTF8.self))
            let back = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any]
            XCTAssertEqual(back?["ok"] as? Bool, true, reply)
        }
        if picture {
            run(["id": 1, "op": "render", "dir": dir.path, "scale": 0.25])
            run(["id": 2, "op": "picture", "at": "end", "path": dir.appendingPathComponent("page-1.png").path])
        }
        for k in 1 ..< pages {
            run(["id": 10 + k, "op": "pageBreak"])
            run(["id": 50 + k, "op": "text", "text": "Page \(k + 1)"])
        }
        let path = dir.appendingPathComponent("doc.docx").path
        run(["id": 99, "op": "save", "path": path])
        return path
    }

    /// The status bar's page count is posted on the main queue after the layout; the shot ran it before painting
    /// (it said "Page 1 of 1" for any document).
    func testTheStatusBarCountsTheDocumentsPages() throws {
        let path = try savedDocument(pages: 3, picture: false)
        var texts: [String] = []
        _ = try UIShot.shoot(["app": "writer", "open": path], inspect: { texts = $0.texts() })
        XCTAssertTrue(texts.contains("Page 1 of 3"), texts.filter { $0.hasPrefix("Page") }.description)
    }

    /// A picture is a grey box until its decode arrives; the shot waits for it, under a dialog too.
    func testAPictureIsDecodedBeforeTheShotEvenBehindADialog() throws {
        let path = try savedDocument(pages: 1, picture: true)
        var pending = true, editors = 0
        _ = try UIShot.shoot(["app": "writer", "open": path, "steps": [["tip": "Font… (⌘D)"]]], inspect: { ui in
            let all = ui.elements().compactMap { ($0 as? StatefulElement)?.state as? RichEditableState }
            editors = all.count
            pending = all.contains { $0.hasPendingPictures }
        })
        XCTAssertGreaterThan(editors, 0)
        XCTAssertFalse(pending, "a picture was still decoding when the shot was painted")
    }
}
