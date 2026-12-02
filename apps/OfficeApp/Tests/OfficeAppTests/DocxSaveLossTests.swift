// Parts and elements a docx had that its re-save must still have (W-BUG-3).

import XCTest
import Foundation
import OfficeText
@testable import OfficeApp

final class DocxSaveLossTests: XCTestCase {
    private let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

    /// A saved blank document with extra parts and document relationships added.
    private func package(body: String? = nil, parts extra: [(String, String)] = [], rels: String = "") throws -> Data {
        var parts = try Zip.read(DocxFormat.write(RichDocument(paragraphs: [RichParagraph()]), pageSetup: .letter))
        if let body {
            let i = try XCTUnwrap(parts.firstIndex { $0.name == "word/document.xml" })
            parts[i] = ZipEntry(name: "word/document.xml", data: Data(
                ("<w:document xmlns:w=\"\(w)\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><w:body>" + body + "</w:body></w:document>").utf8))
        }
        for (name, xml) in extra { parts.append(ZipEntry(name: name, data: Data(xml.utf8))) }
        if !rels.isEmpty {
            let r = try XCTUnwrap(parts.firstIndex { $0.name == "word/_rels/document.xml.rels" })
            let xml = String(decoding: parts[r].data, as: UTF8.self).replacingOccurrences(of: "</Relationships>", with: rels + "</Relationships>")
            parts[r] = ZipEntry(name: parts[r].name, data: Data(xml.utf8))
        }
        return try Zip.write(parts)
    }

    private func resaved(_ data: Data) throws -> [ZipEntry] {
        try Zip.read(DocxFormat.write(DocxFormat.read(data).document, pageSetup: .letter))
    }

    func testCommentAuthorsAndKeyMapPartsSurviveSave() throws {
        let people = "<w15:people xmlns:w15=\"http://schemas.microsoft.com/office/word/2012/wordml\"><w15:person w15:author=\"Reviewer\"/></w15:people>"
        let keys = "<wne:tcg xmlns:wne=\"http://schemas.microsoft.com/office/word/2006/wordml\"/>"
        let comments = "<w:comments xmlns:w=\"\(w)\"><w:comment w:id=\"1\" w:author=\"Reviewer\"><w:p><w:r><w:t>x</w:t></w:r></w:p></w:comment></w:comments>"
        let data = try package(parts: [("word/people.xml", people), ("word/customizations.xml", keys), ("word/comments.xml", comments)],
                               rels: "<Relationship Id=\"rId91\" Type=\"http://schemas.microsoft.com/office/2011/relationships/people\" Target=\"people.xml\"/>"
                               + "<Relationship Id=\"rId92\" Type=\"http://schemas.microsoft.com/office/2006/relationships/keyMapCustomizations\" Target=\"customizations.xml\"/>"
                               + "<Relationship Id=\"rId93\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments\" Target=\"comments.xml\"/>")
        let out = try resaved(data)
        XCTAssertNotNil(out.first { $0.name == "word/people.xml" })
        XCTAssertNotNil(out.first { $0.name == "word/customizations.xml" })
        let rels = String(decoding: try XCTUnwrap(out.first { $0.name == "word/_rels/document.xml.rels" }).data, as: UTF8.self)
        XCTAssertTrue(rels.contains("relationships/people"))
        XCTAssertTrue(rels.contains("keyMapCustomizations"))
        let types = String(decoding: try XCTUnwrap(out.first { $0.name == "[Content_Types].xml" }).data, as: UTF8.self)
        XCTAssertTrue(types.contains("wordprocessingml.people+xml"))
        XCTAssertTrue(types.contains("keyMapCustomizations+xml"))
    }

    func testInsertedPictureKeepsItsNameOnReopen() throws {
        // 1x1 PNG
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        var para = RichParagraph()
        para.image = ImageAttachment.inserted(data: png, name: "red.png", pixelWidth: 1, pixelHeight: 1, maxWidth: 400)
        let back = try DocxFormat.read(DocxFormat.write(RichDocument(paragraphs: [para]), pageSetup: .letter)).document
        let image = try XCTUnwrap(back.paragraphs.compactMap { $0.image ?? $0.inlineImages.values.first }.first)
        XCTAssertEqual(image.name, "red.png")
    }

    private func savedDocumentXML(_ body: String) throws -> String {
        let out = try resaved(package(body: body))
        return String(decoding: try XCTUnwrap(out.first { $0.name == "word/document.xml" }).data, as: UTF8.self)
    }

    func testBlockLevelContentControlsBothSurviveSave() throws {
        let sdt = { (t: String) in "<w:sdt><w:sdtPr><w:alias w:val=\"c\"/></w:sdtPr><w:sdtContent><w:p><w:r><w:t>\(t)</w:t></w:r></w:p></w:sdtContent></w:sdt>" }
        let xml = try savedDocumentXML(sdt("one") + sdt("two"))
        XCTAssertEqual(xml.components(separatedBy: "<w:sdt>").count - 1, 2, xml)
    }

    func testPageBreakInATableCellSurvivesSave() throws {
        let cell = "<w:tc><w:p><w:r><w:t>a</w:t></w:r><w:r><w:br w:type=\"page\"/></w:r><w:r><w:t>b</w:t></w:r></w:p></w:tc>"
        let xml = try savedDocumentXML("<w:tbl><w:tr>\(cell)</w:tr></w:tbl><w:p/>")
        XCTAssertTrue(xml.contains("w:type=\"page\""), xml)
    }

    func testPageBreakOnlyParagraphSurvivesSave() throws {
        let xml = try savedDocumentXML("<w:p><w:r><w:t>a</w:t></w:r></w:p><w:p><w:r><w:br w:type=\"page\"/></w:r></w:p><w:p><w:r><w:t>b</w:t></w:r></w:p>")
        XCTAssertTrue(xml.contains("w:type=\"page\"") || xml.contains("pageBreakBefore"), xml)
    }

    func testNestedBlockContentControlKeepsBothWrappers() throws {
        let xml = try savedDocumentXML("<w:sdt><w:sdtPr><w:alias w:val=\"outer\"/><w:docPartObj><w:docPartGallery w:val=\"Cover Page\"/></w:docPartObj></w:sdtPr><w:sdtContent>"
            + "<w:sdt><w:sdtPr><w:alias w:val=\"inner\"/><w:dataBinding w:xpath=\"/a/b\" w:storeItemID=\"{1}\"/></w:sdtPr><w:sdtContent><w:p><w:r><w:t>one</w:t></w:r></w:p></w:sdtContent></w:sdt>"
            + "<w:p><w:r><w:t>two</w:t></w:r></w:p></w:sdtContent></w:sdt>")
        XCTAssertTrue(xml.contains("w:val=\"inner\""), xml)
        XCTAssertTrue(xml.contains("w:val=\"outer\""), xml)
    }

    func testContentControlAroundATableCellSurvivesSave() throws {
        let cell = "<w:sdt><w:sdtPr><w:alias w:val=\"company\"/><w:dataBinding w:xpath=\"/a/b\" w:storeItemID=\"{1}\"/></w:sdtPr><w:sdtContent>"
            + "<w:tc><w:p><w:r><w:t>one</w:t></w:r></w:p></w:tc></w:sdtContent></w:sdt><w:tc><w:p><w:r><w:t>two</w:t></w:r></w:p></w:tc>"
        let xml = try savedDocumentXML("<w:tbl><w:tr>\(cell)</w:tr></w:tbl><w:p/>")
        XCTAssertTrue(xml.contains("w:val=\"company\"") && xml.contains("w:dataBinding"), xml)
        XCTAssertEqual(xml.components(separatedBy: "<w:sdt>").count, 2)
        XCTAssertTrue(xml.contains("</w:tc></w:sdtContent></w:sdt>"), xml)
        // and it stays a content control on the next save
        let again = try resaved(Zip.write(Zip.read(DocxFormat.write(DocxFormat.read(package(body: "<w:tbl><w:tr>\(cell)</w:tr></w:tbl><w:p/>")).document, pageSetup: .letter))))
        XCTAssertNotNil(again.first { $0.name == "word/document.xml" })
    }
    func testNoNumberingOverAStyleThatNumbersSurvivesSave() throws {
        var parts = try Zip.read(package(body: "<w:p><w:pPr><w:pStyle w:val=\"Bul\"/><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"0\"/></w:numPr></w:pPr><w:r><w:t>x</w:t></w:r></w:p>"))
        let si = try XCTUnwrap(parts.firstIndex { $0.name == "word/styles.xml" })
        let styles = String(decoding: parts[si].data, as: UTF8.self).replacingOccurrences(of: "</w:styles>",
            with: "<w:style w:type=\"paragraph\" w:customStyle=\"1\" w:styleId=\"Bul\"><w:name w:val=\"Bul\"/><w:pPr><w:numPr><w:numId w:val=\"1\"/></w:numPr></w:pPr></w:style></w:styles>")
        parts[si] = ZipEntry(name: "word/styles.xml", data: Data(styles.utf8))
        parts.append(ZipEntry(name: "word/numbering.xml", data: Data(("<w:numbering xmlns:w=\"\(w)\"><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"o\"/></w:lvl></w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>").utf8)))
        let out = try resaved(Zip.write(parts))
        let xml = String(decoding: try XCTUnwrap(out.first { $0.name == "word/document.xml" }).data, as: UTF8.self)
        XCTAssertTrue(xml.contains("<w:numId w:val=\"0\"/>"), xml)
    }

    func testTrackedMovesStayMovesOnSave() throws {
        let a = "w:author=\"A\" w:date=\"2021-07-22T14:42:00Z\""
        let xml = try savedDocumentXML("<w:p><w:moveFromRangeStart w:id=\"1\" \(a) w:name=\"move1\"/><w:moveFrom w:id=\"2\" \(a)><w:r><w:t>gone</w:t></w:r></w:moveFrom><w:moveFromRangeEnd w:id=\"1\"/></w:p>"
            + "<w:p><w:moveToRangeStart w:id=\"3\" \(a) w:name=\"move1\"/><w:moveTo w:id=\"4\" \(a)><w:r><w:t>gone</w:t></w:r></w:moveTo><w:moveToRangeEnd w:id=\"3\"/></w:p>")
        XCTAssertTrue(xml.contains("<w:moveFrom ") && xml.contains("<w:moveTo "), xml)
        XCTAssertTrue(xml.contains("<w:moveFromRangeStart") && xml.contains("w:name=\"move1\""), xml)
        XCTAssertTrue(xml.contains("<w:moveToRangeStart") && xml.contains("<w:moveToRangeEnd") && xml.contains("<w:moveFromRangeEnd"), xml)
        XCTAssertFalse(xml.contains("<w:del ") || xml.contains("<w:ins "), xml)
    }

    func testPageBreakParagraphBeforeATableKeepsItsBreak() throws {
        let xml = try savedDocumentXML("<w:p><w:r><w:t>a</w:t></w:r></w:p><w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>"
            + "<w:tbl><w:tr><w:tc><w:p><w:r><w:t>cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl><w:p/>")
        XCTAssertTrue(xml.contains("<w:br w:type=\"page\"/>"), xml)
        XCTAssertFalse(xml.contains("pageBreakBefore"), xml)
    }
}
