// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Pages saved in Starling's own stored form before the 11-20 merge (examples/site, saved 10-23) stopped opening:
// that merge added about twenty non-optional fields, and the synthesized decoder rejects a file without them. Every
// older file must open, a missing field reading as its default.

import XCTest
import Foundation
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

final class OldStoredDocumentTests: XCTestCase {
    static var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The smallest old shape: a document and a paragraph with only the fields they had at first.
    static let oldShape = """
    {"schema":1,"document":{"header":"","footer":"","paragraphs":[{"text":"Hello","id":7,
    "runs":[{"length":5,"style":{}}],"style":{}}]}}
    """

    func testAMinimalOldShapeOpens() throws {
        let doc = try RichDocumentEnvelope.decode(Data(Self.oldShape.utf8))
        XCTAssertEqual(doc.paragraphs.count, 1)
        XCTAssertEqual(doc.paragraphs[0].text, "Hello")
        XCTAssertEqual(doc.paragraphs[0].id, 7)
        // The fields the file lacks are the defaults.
        let fresh = RichDocument()
        XCTAssertEqual(doc.tableCellColumns, fresh.tableCellColumns)
        XCTAssertEqual(doc.listStyleNames, fresh.listStyleNames)
        XCTAssertEqual(doc.adjustsLineHeightInTable, fresh.adjustsLineHeightInTable)
        XCTAssertEqual(doc.kernsPunctuation, fresh.kernsPunctuation)
        XCTAssertEqual(doc.paragraphs[0].bookmarkMarkers, RichParagraph().bookmarkMarkers)
    }

    func testTheSitePagesOpenAndRoundTrip() throws {
        let pages = Self.repo.appendingPathComponent("examples/site/pages")
        let names = try FileManager.default.contentsOfDirectory(atPath: pages.path).filter { $0.hasSuffix(".json") }.sorted()
        XCTAssertGreaterThanOrEqual(names.count, 5)
        for name in names {
            let data = try Data(contentsOf: pages.appendingPathComponent(name))
            let envelope = try RichDocumentEnvelope.decodeEnvelope(data)
            XCTAssertFalse(envelope.document.paragraphs.isEmpty, name)
            XCTAssertNotNil(SiteFiles.decodePage(data), name)
            // Saved again, it is the current shape, and reads back the same.
            let again = try RichDocumentEnvelope.encode(envelope.document, pageSetup: envelope.pageSetup)
            let back = try RichDocumentEnvelope.decodeEnvelope(again)
            XCTAssertEqual(back.document, envelope.document, name)
            XCTAssertEqual(back.pageSetup, envelope.pageSetup, name)
        }
    }

    func testACurrentDocumentRoundTripsUnchanged() throws {
        var doc = RichDocument()
        doc.paragraphs = [RichParagraph(text: "One"), RichParagraph(text: "Two")]
        doc.assignParagraphIDs()
        doc.listStyleNames = ["3": "Numbered"]
        doc.tableCellColumns = ["1": [72, 144]]
        let back = try RichDocumentEnvelope.decode(try RichDocumentEnvelope.encode(doc))
        XCTAssertEqual(back, doc)
        // And through the filling decoder, which an old file takes.
        let filled = try RichDocumentEnvelope.decodeFilling(RichDocumentEnvelope.self, from: try RichDocumentEnvelope.encode(doc))
        XCTAssertEqual(filled.document, doc)
    }

    /// The two style structs are stored sparsely by hand-kept lists (RichDocumentSparseCoding.swift); every stored field
    /// must be on them, or a save drops it. (On 11-20 seventy were not.)
    func testTheSparseListsHoldEveryField() {
        // Keys stored for a field, not as one: CharStyle's origStable is the check of origCheck any process can read.
        let derived: Set<String> = ["origStable"]
        func check<K: CodingKey & CaseIterable>(_ value: Any, _ keys: K.Type, _ name: String) {
            let fields = Set(Mirror(reflecting: value).children.compactMap(\.label))
            let listed = Set(K.allCases.map(\.stringValue))
            XCTAssertEqual(fields.subtracting(listed).sorted(), [], "\(name) fields not stored")
            XCTAssertEqual(listed.subtracting(fields).subtracting(derived).sorted(), [], "\(name) keys with no field")
        }
        check(RichParagraphStyle(), RichParagraphStyle.CodingKeys.self, "RichParagraphStyle")
        check(CharStyle(), CharStyle.CodingKeys.self, "CharStyle")
        check(CharShadow(color: Color(0xFF000000), dx: 1, dy: 1, blur: 1), CharShadow.CodingKeys.self, "CharShadow")
    }
}
