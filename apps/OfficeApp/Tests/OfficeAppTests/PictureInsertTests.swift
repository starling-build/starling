import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// Inserting a picture: a camera photo stands upright by its EXIF orientation, and a picture in a table cell is
/// scaled down to the cell's width.
final class PictureInsertTests: XCTestCase {
    /// A 32 x 16 JPEG, its left half red and its right half blue, with no EXIF.
    private let leftRedRightBlue = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAIBAQEBAQIBAQECAgICAgQDAgICAgUEBAMEBgUGBgYFBgYGBwkIBgcJBwYGCAsICQoKCgoKBggLDAsKDAkKCgr/2wBDAQICAgICAgUDAwUKBwYHCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgr/wAARCAAQACADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5Looor+cz/aQ+Y6KKK/6MD/Bc/9k=")!

    /// The JPEG with an APP1 Exif segment (big-endian TIFF, one IFD entry: Orientation = o) right after its SOI.
    private func withOrientation(_ o: UInt8, littleEndian: Bool = false) -> Data {
        var tiff: [UInt8] = littleEndian ? [0x49, 0x49, 0x2A, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, o, 0, 0, 0, 0, 0, 0, 0]
                                         : [0x4D, 0x4D, 0, 0x2A, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, o, 0, 0, 0, 0, 0, 0]
        tiff = [0x45, 0x78, 0x69, 0x66, 0, 0] + tiff
        let len = tiff.count + 2
        let b = [UInt8](leftRedRightBlue)
        return Data([0xFF, 0xD8, 0xFF, 0xE1, UInt8(len >> 8), UInt8(len & 0xFF)] + tiff + b[2...])
    }

    func testTheExifOrientationIsRead() {
        XCTAssertNil(PictureOrientation.exifOrientation(leftRedRightBlue))
        XCTAssertEqual(PictureOrientation.exifOrientation(withOrientation(6)), 6)
        XCTAssertEqual(PictureOrientation.exifOrientation(withOrientation(3, littleEndian: true)), 3)
        XCTAssertNil(PictureOrientation.exifOrientation(Data([0x89, 0x50, 0x4E, 0x47])))
    }

    /// The colour at (x, y) of a decoded picture: "r" or "b".
    private func colours(_ d: Data) async throws -> (w: Int, h: Int, at: (Int, Int) -> String) {
        let codec = try await instantiateImageCodec([UInt8](d))
        let image = try await codec.getNextFrame().image
        codec.dispose()
        let w = image.width, h = image.height
        let px = [UInt8](try image.toByteData(format: .rawRgba))
        image.dispose()
        return (w, h, { x, y in let o = (y * w + x) * 4; return px[o] > px[o + 2] ? "r" : "b" })
    }

    func testAnUpsideDownPhotoIsTurnedUpright() async throws {
        let (data, name) = await PictureOrientation.upright(withOrientation(3), name: "IMG_0001.JPG")
        XCTAssertEqual(name, "IMG_0001.png")
        let p = try await colours(data)
        XCTAssertEqual([p.w, p.h], [32, 16])
        XCTAssertEqual([p.at(2, 8), p.at(29, 8)], ["b", "r"], "turned half round: red on the right")
    }

    func testAPhotoTakenUprightOnAnIPhoneIsTurnedAQuarter() async throws {
        // Orientation 6: the stored pixels are turned a quarter clockwise to stand upright.
        let (data, _) = await PictureOrientation.upright(withOrientation(6), name: "a.jpg")
        let p = try await colours(data)
        XCTAssertEqual([p.w, p.h], [16, 32], "width and height swap")
        XCTAssertEqual([p.at(8, 2), p.at(8, 29)], ["r", "b"], "the stored left (red) is now the top")
        // Orientation 8, the other way: the stored left is the bottom.
        let q = try await colours(await PictureOrientation.upright(withOrientation(8), name: "a.jpg").data)
        XCTAssertEqual([q.w, q.h], [16, 32])
        XCTAssertEqual([q.at(8, 2), q.at(8, 29)], ["b", "r"])
    }

    func testAnUprightPhotoIsLeftAsItIs() async {
        let one = withOrientation(1)
        let (data, name) = await PictureOrientation.upright(one, name: "a.jpg")
        XCTAssertEqual(data, one)
        XCTAssertEqual(name, "a.jpg")
    }

    func testAPictureInATableCellIsScaledToTheCellWidth() throws {
        let c = RichDocumentController(plainText: "")
        c.insertTable(rows: 2, columns: 2)
        let i = c.document.paragraphs.firstIndex { $0.cell != nil }!
        c.moveTo(RichPosition(paragraph: i, offset: 0), extend: false)
        c.cellWidthProbe = { p in c.document.paragraphs[p].cell != nil ? 200 : nil }
        c.insertImage(ImageAttachment(data: leftRedRightBlue, width: 600, height: 300))
        let pic = try XCTUnwrap(c.document.paragraphs.first { $0.image != nil })
        XCTAssertNotNil(pic.cell, "in the cell")
        XCTAssertEqual(pic.image?.width ?? 0, 200, accuracy: 0.01)
        XCTAssertEqual(pic.image?.height ?? 0, 100, accuracy: 0.01, "keeps its shape")
        // A picture narrower than the cell keeps its size.
        c.insertImage(ImageAttachment(data: leftRedRightBlue, width: 80, height: 40))
        XCTAssertEqual(c.document.paragraphs.filter { $0.image != nil }.map { $0.image!.width }.sorted(), [80, 200])
    }
}
