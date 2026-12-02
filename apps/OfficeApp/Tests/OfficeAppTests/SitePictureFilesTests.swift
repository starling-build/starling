// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import OfficeApp
@testable import OfficeText

/// R-WEB-6: a built page keeps each picture once, as a file beside the page, not twice as base64 inside it.
final class SitePictureFilesTests: XCTestCase {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

    private func document() -> RichDocument {
        var paragraphs: [RichParagraph] = []
        for i in 0 ..< 30 {
            paragraphs.append(RichParagraph(text: "Paragraph \(i) with enough words to wrap a couple of lines now and then in the page."))
            if i % 10 == 5 { paragraphs.append(RichParagraph(image: ImageAttachment(data: png, width: 300, height: 200))) }
        }
        var doc = RichDocument(paragraphs: paragraphs)
        doc.keptParts["word/media/image1.png"] = png
        doc.keptParts["word/media/other.bin"] = Data([1, 2, 3])
        return doc
    }

    private func temp() throws -> String {
        let dir = NSTemporaryDirectory() + "/pic-files-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    func testPicturesGoToFilesAndTheKeptCopyIsDropped() throws {
        let json = try RichDocumentEnvelope.encode(document(), pageSetup: .letter)
        let out = try temp()
        let slim = try SitePictureFiles.externalize(json, into: out)
        XCTAssertLessThan(slim.count, json.count - png.count * 3, "the picture bytes left the page")
        let files = try FileManager.default.contentsOfDirectory(atPath: out + "/pages/media")
        XCTAssertEqual(files.count, 1, "three pictures with the same bytes are one file")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: out + "/pages/media/" + files[0])), png)
        let page = try XCTUnwrap(SiteFiles.decodePage(slim))
        let pictures = page.document.paragraphs.compactMap { $0.image }
        XCTAssertEqual(pictures.count, 3)
        for p in pictures {
            XCTAssertTrue(p.data.isEmpty)
            XCTAssertEqual(p.dataFile, "media/" + files[0])
            XCTAssertTrue(p.hasPicture, "a picture in a file is still a picture to the layout")
        }
        XCTAssertNil(page.document.keptParts["word/media/image1.png"], "the kept copy of the same bytes is gone")
        XCTAssertNotNil(page.document.keptParts["word/media/other.bin"], "other kept parts stay")
    }

    func testAPageWithoutPicturesIsUnchanged() throws {
        let json = try RichDocumentEnvelope.encode(RichDocument(paragraphs: [RichParagraph(text: "text")]), pageSetup: .letter)
        XCTAssertEqual(try SitePictureFiles.externalize(json, into: try temp()), json)
    }

    func testTheLayoutIsTheSameWithThePicturesInFiles() throws {
        let json = try RichDocumentEnvelope.encode(document(), pageSetup: .letter)
        let slim = try SitePictureFiles.externalize(json, into: try temp())
        func shape(_ data: Data) throws -> (Int, Double) {
            let page = try XCTUnwrap(SiteFiles.decodePage(data))
            let layout = RichLayout(theme: RichTextTheme(fontFamily: "Calibri"), paragraphCount: page.document.paragraphs.count)
            layout.pageSetup = page.pageSetup
            layout.width = (page.pageSetup?.columnWidth ?? 468) * 96 / 72
            layout.ensureLaidOut(page.document)
            return (layout.pageCount, layout.totalHeight)
        }
        let whole = try shape(json), split = try shape(slim)
        XCTAssertEqual(whole.0, split.0)
        XCTAssertEqual(whole.1, split.1, accuracy: 0.001)
    }
}
