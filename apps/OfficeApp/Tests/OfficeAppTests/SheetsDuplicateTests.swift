// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Duplicate for a selected chart or picture in Sheets (the touch path to Excel's Ctrl-drag copy).

import XCTest
@testable import OfficeApp
import Flutter
import FlutterSwiftBridge

final class SheetsDuplicateTests: XCTestCase {
    /// A 1×1 PNG.
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    private func book() -> WorkbookController {
        let c = WorkbookController()
        c.load(Workbook(sheets: [Worksheet(name: "S")]))
        return c
    }

    func testAPictureGetsACopyBesideItWithAMediaPartOfItsOwn() throws {
        let c = book()
        XCTAssertTrue(c.insertPicture(name: "a.png", data: png, width: 100, height: 50))
        let was = c.sheet.frame(c.sheet.drawings[0].anchor)
        XCTAssertTrue(c.duplicateSelectedDrawings())
        XCTAssertEqual(c.sheet.drawings.count, 2)
        guard case .picture(let p0, let d0) = c.sheet.drawings[0].kind, case .picture(let p1, let d1) = c.sheet.drawings[1].kind else {
            return XCTFail("two pictures")
        }
        XCTAssertNotEqual(p0, p1, "a media part each: one name would save one over the other")
        XCTAssertEqual(d0, d1)
        let now = c.sheet.frame(c.sheet.drawings[1].anchor)
        XCTAssertEqual(now.x, was.x + 18, accuracy: 0.5)
        XCTAssertEqual(now.y, was.y + 18, accuracy: 0.5)
        XCTAssertEqual([now.width, now.height], [was.width, was.height])
        XCTAssertNotEqual(c.sheet.drawings[1].name, c.sheet.drawings[0].name)
        XCTAssertEqual(c.selectedDrawing, 1, "the copy is the selection")
        c.undo()
        XCTAssertEqual(c.sheet.drawings.count, 1, "one undo takes the copy away")
    }

    func testSeveralSelectedPicturesAreEachCopied() throws {
        let c = book()
        c.insertPicture(name: "a.png", data: png, width: 100, height: 50)
        c.insertPicture(name: "b.png", data: png, width: 60, height: 60)
        c.toggleDrawingPick(0)
        XCTAssertEqual(c.selectedDrawingIndexes.sorted(), [0, 1])
        XCTAssertTrue(c.duplicateSelectedDrawings())
        XCTAssertEqual(c.sheet.drawings.count, 4)
        XCTAssertEqual(Set(c.selectedDrawingIndexes), [2, 3], "the copies are selected, not the originals")
        let names = c.sheet.drawings.map { $0.name }
        XCTAssertEqual(Set(names).count, 4, "\(names)")
    }

    func testNothingSelectedIsNothingToDuplicate() {
        let c = book()
        c.insertPicture(name: "a.png", data: png, width: 100, height: 50)
        c.selectedDrawing = nil
        XCTAssertFalse(c.duplicateSelectedDrawings())
        XCTAssertEqual(c.sheet.drawings.count, 1)
    }
}
