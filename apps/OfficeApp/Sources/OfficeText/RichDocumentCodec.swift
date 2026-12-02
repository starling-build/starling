// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The document as bytes, losslessly: what a server stores between edits
// (docs/plans/wiki.md), what a test compares, what crosses a process
// boundary. Every model type is `Codable` by synthesis; this file holds the
// two things synthesis cannot give — a `Color`, whose type lives in the
// bridge, and the paragraph identities a stored document must have — and
// the schema number that lets a reader refuse what it does not know.

import Flutter
import FlutterSwiftBridge
import Foundation

extension Color: Codable {
    // ARGB32, the way the file formats carry a colour: every colour the
    // readers make is eight bits a channel, so this is lossless for them
    // and compact for the wire. A wide-gamut colour would round. Through
    // Int64, never Int: an opaque colour is above Int32.max, and Int is 32
    // bits on wasm — `Int(UInt32)` trapped there on the first page with a
    // colour (2026-10-19).
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self.init(try c.decode(Int64.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Int64(toARGB32()))
    }
}

extension Offset: Codable {
    private enum Key: String, CodingKey { case dx, dy }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(try c.decode(Double.self, forKey: .dx), try c.decode(Double.self, forKey: .dy))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(dx, forKey: .dx)
        try c.encode(dy, forKey: .dy)
    }
}

extension EdgeInsets: Codable {
    private enum Key: String, CodingKey { case left, top, right, bottom }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(left: try c.decode(Double.self, forKey: .left), top: try c.decode(Double.self, forKey: .top),
                  right: try c.decode(Double.self, forKey: .right), bottom: try c.decode(Double.self, forKey: .bottom))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(left, forKey: .left)
        try c.encode(top, forKey: .top)
        try c.encode(right, forKey: .right)
        try c.encode(bottom, forKey: .bottom)
    }
}

extension RichDocument {
    /// Give every paragraph without an id a fresh one, unique in this
    /// document. Idempotent: ids already set stay.
    public mutating func assignParagraphIDs() {
        var taken = Set(paragraphs.lazy.map(\.id).filter { $0 != 0 })
        for i in paragraphs.indices where paragraphs[i].id == 0 {
            var v = RichParagraph.freshID()
            while taken.contains(v) { v = RichParagraph.freshID() }
            taken.insert(v)
            paragraphs[i].id = v
        }
    }

    /// Whether every paragraph has an id and no two share one.
    public var paragraphIDsAreUnique: Bool {
        var seen = Set<UInt32>()
        for p in paragraphs {
            if p.id == 0 || !seen.insert(p.id).inserted { return false }
        }
        return true
    }
}

/// The stored form: a schema number and the document. The number goes up
/// when a reader of the old form could misread the new one; adding a
/// field with a default does not count, since the decoder fills it.
/// One part of a page published in parts: the file (relative to the pages folder) and how many paragraphs it holds.
public struct StoredChunk: Codable, Sendable, Equatable {
    public var file: String
    public var count: Int
    public init(file: String, count: Int) { self.file = file; self.count = count }
}

/// One section of a page published in parts, known from the head before any later part arrives. Word keeps a
/// section's properties on its LAST paragraph, so a prefix of the page alone would lay its open section out with the
/// wrong page setup; the table lists every section of the whole page, in document order.
public struct StoredSection: Codable, Sendable, Equatable {
    /// The paragraph that ends the section (it carries the properties). A section starts after the previous entry's.
    public var endsAtParagraph: Int
    /// The section's page setup (size, margins, columns, header and footer refs, title page, page-number start and
    /// format, line numbers, section type). The LAST entry is the document's final page setup.
    public var setup: PageSetup?
    public var breaksPage: Bool
    public var endsInTableCell: Bool
    /// The raw section properties and their relationships, as the paragraph holds them.
    public var sectionXML: String? = nil
    public var sectionRels: [KeptRel]? = nil
    public init(endsAtParagraph: Int, setup: PageSetup?, breaksPage: Bool, endsInTableCell: Bool) {
        self.endsAtParagraph = endsAtParagraph; self.setup = setup
        self.breaksPage = breaksPage; self.endsInTableCell = endsInTableCell
    }
}

public struct RichDocumentEnvelope: Codable, Sendable {
    public static let currentSchema = 1

    public var schema: Int
    public var document: RichDocument
    /// The page the document was laid out for, when it came from a file
    /// that had one; nil is "flow only" (an older envelope, or a page made
    /// from text). A paged reader uses it; the decoder fills nil.
    public var pageSetup: PageSetup? = nil
    /// A page published in parts: `document` holds the first paragraphs and the rest follow in these files, in order
    /// (`StoredChunk`), each a JSON array of paragraphs. nil is a whole document.
    public var chunks: [StoredChunk]? = nil
    /// With `chunks`: every section of the whole page (`StoredSection`), in order.
    public var sections: [StoredSection]? = nil

    public init(document: RichDocument, pageSetup: PageSetup? = nil) {
        self.schema = RichDocumentEnvelope.currentSchema
        self.document = document
        self.pageSetup = pageSetup
    }

    public enum Failure: Error, CustomStringConvertible {
        case unknownSchema(Int)
        public var description: String {
            switch self {
            case .unknownSchema(let n): return "document schema \(n) is newer than this reader (\(RichDocumentEnvelope.currentSchema))"
            }
        }
    }

    /// JSON, keys sorted so two encodings of one document are one string.
    public static func encode(_ document: RichDocument, pageSetup: PageSetup? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Floating-point edge values a layout can produce must survive.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(RichDocumentEnvelope(document: document, pageSetup: pageSetup))
    }

    static func _encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return encoder
    }

    static func _configure(_ decoder: JSONDecoder) {
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    }

    /// `T` from JSON with every missing field of a `StoredWithDefaults` type read as its default.
    static func decodeFilling<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        decoder.userInfo[_FillingRoot<T>.info] = StoredDefaults(encoder: _encoder(), configure: _configure)
        return try decoder.decode(_FillingRoot<T>.self, from: data).value
    }

    /// The paragraphs of one part of a page published in parts.
    public static func decodeParagraphs(_ data: Data) throws -> [RichParagraph] {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        do { return try decoder.decode([RichParagraph].self, from: data) }
        catch DecodingError.keyNotFound { return try decodeFilling([RichParagraph].self, from: data) }
    }

    public static func decode(_ data: Data) throws -> RichDocument {
        try decodeEnvelope(data).document
    }

    /// The whole stored form: the document and, when stored, its page setup.
    public static func decodeEnvelope(_ data: Data) throws -> RichDocumentEnvelope {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let envelope: RichDocumentEnvelope
        do {
            envelope = try decoder.decode(RichDocumentEnvelope.self, from: data)
        } catch DecodingError.keyNotFound {
            // A document saved before a field was added: again, each missing field read as its type's default
            // (RichDocumentOldShapes.swift).
            envelope = try decodeFilling(RichDocumentEnvelope.self, from: data)
        }
        guard envelope.schema <= currentSchema else { throw Failure.unknownSchema(envelope.schema) }
        return envelope
    }
}
