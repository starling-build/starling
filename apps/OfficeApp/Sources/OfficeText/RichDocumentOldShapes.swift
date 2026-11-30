// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Older stored documents: a page saved before a field was added has no key for it, and the synthesized Decodable
// throws keyNotFound for every non-optional field, its declared default notwithstanding. The 11-20 office merge added
// about twenty such fields to the document and its paragraphs (tableCellColumns, listStyleNames, characterStyles ...),
// and every page saved before then stopped opening ("missing, unreadable or invalid source page", 2026-11-30).
//
// So a document that does not decode as it is decodes again through `FillingDecoder`: a missing key of a type that
// conforms to `StoredWithDefaults` reads as that field of the type's default value (`init()`), whatever the field's
// type. Nothing is listed field by field, so a field added later is covered the day it is added. A present key reads
// as before. A current file never takes this path (the plain decode succeeds), so it costs nothing there.

import Flutter
import FlutterSwiftBridge
import Foundation

/// A stored type that reads older files: a field a file lacks reads as that of `storedDefault` (nil: no default),
/// or, first, from the key it was stored under before (`storedFormerKeys`, current key to former).
public protocol StoredWithDefaults: Codable {
    static var storedDefault: Self? { get }
    static var storedFormerKeys: [String: String] { get }
}

extension StoredWithDefaults {
    public static var storedDefault: Self? { nil }
    public static var storedFormerKeys: [String: String] { [:] }
}

extension RichDocument: StoredWithDefaults { public static var storedDefault: RichDocument? { RichDocument() } }
extension RichParagraph: StoredWithDefaults { public static var storedDefault: RichParagraph? { RichParagraph() } }
/// (Boxed on 11-08, b7deeed71, which renamed the stored keys after the private boxes.)
extension RichNamedStyle: StoredWithDefaults {
    public static var storedFormerKeys: [String: String] { ["_paragraph": "paragraph", "_char": "char"] }
}

/// One decode's defaults: each conforming type's default value, encoded once, and its fields read from there.
final class StoredDefaults {
    private var encoded: [ObjectIdentifier: Data] = [:]
    let configure: (JSONDecoder) -> Void
    let encoder: JSONEncoder

    init(encoder: JSONEncoder, configure: @escaping (JSONDecoder) -> Void) {
        self.encoder = encoder
        self.configure = configure
    }

    /// `key` of `owner`'s default value, or nil when the owner has no default or its default has no such key (then
    /// the original error stands).
    func value<T: Decodable>(_ type: T.Type, key: String, of owner: Any.Type?) throws -> T? {
        guard let owner = owner as? any StoredWithDefaults.Type else { return nil }
        let id = ObjectIdentifier(owner)
        let data: Data
        if let d = encoded[id] { data = d } else {
            func make<O: StoredWithDefaults>(_ o: O.Type) throws -> Data? { try O.storedDefault.map { try encoder.encode($0) } }
            guard let d = try make(owner) else { return nil }
            data = d
            encoded[id] = data
        }
        let decoder = JSONDecoder()
        configure(decoder)
        decoder.userInfo[_PickKey.info] = key
        return try decoder.decode(_Pick<T>.self, from: data).value
    }
}

private struct _AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private enum _PickKey { static let info = CodingUserInfoKey(rawValue: "starling.pick")! }

/// One field of an encoded value; nil when it is not there.
private struct _Pick<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        let key = _AnyKey(stringValue: decoder.userInfo[_PickKey.info] as? String ?? "")
        let c = try decoder.container(keyedBy: _AnyKey.self)
        value = c.contains(key) ? try c.decode(T.self, forKey: key) : nil
    }
}

/// A decoder over another that knows which type it is decoding, so a missing key can be read from that type's
/// default. Every nested value is decoded through another of these.
struct FillingDecoder: Decoder {
    let inner: Decoder
    let owner: Any.Type?
    let defaults: StoredDefaults

    var codingPath: [CodingKey] { inner.codingPath }
    var userInfo: [CodingUserInfoKey: Any] { inner.userInfo }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(FillingKeyed<Key>(inner: try inner.container(keyedBy: type), owner: owner, defaults: defaults, decoder: self))
    }
    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        FillingUnkeyed(inner: try inner.unkeyedContainer(), defaults: defaults)
    }
    func singleValueContainer() throws -> SingleValueDecodingContainer {
        FillingSingle(decoder: self, inner: try inner.singleValueContainer())
    }

    /// The types JSONDecoder reads its own way (Data as base64, ...), which must go to it whole: decoded by their own
    /// init(from:) they expect another shape.
    static func leaf<T>(_ type: T.Type) -> Bool {
        T.self == Data.self || T.self == Date.self || T.self == URL.self || T.self == Decimal.self
    }

    /// Decode `T` from `decoder` through the filling decoder.
    static func decode<T: Decodable>(_ type: T.Type, _ decoder: Decoder, _ defaults: StoredDefaults) throws -> T {
        try T(from: FillingDecoder(inner: decoder, owner: T.self, defaults: defaults))
    }
}

struct FillingKeyed<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let inner: KeyedDecodingContainer<Key>
    let owner: Any.Type?
    let defaults: StoredDefaults
    /// The decoder this container came from (for a former key, which the type's own keys cannot name).
    var decoder: FillingDecoder? = nil

    var codingPath: [CodingKey] { inner.codingPath }
    var allKeys: [Key] { inner.allKeys }
    func contains(_ key: Key) -> Bool { inner.contains(key) }
    func decodeNil(forKey key: Key) throws -> Bool { try inner.decodeNil(forKey: key) }

    private func missing<T: Decodable>(_ type: T.Type, _ key: Key) throws -> T {
        if let former = (owner as? any StoredWithDefaults.Type)?.storedFormerKeys[key.stringValue], let decoder {
            let c = try decoder.inner.container(keyedBy: _AnyKey.self)
            let k = _AnyKey(stringValue: former)
            if c.contains(k) { return try FillingDecoder.decode(T.self, try c.superDecoder(forKey: k), defaults) }
        }
        if let v = try defaults.value(T.self, key: key.stringValue, of: owner) { return v }
        return try inner.decode(T.self, forKey: key)   // the original keyNotFound
    }

    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { inner.contains(key) ? try inner.decode(type, forKey: key) : try missing(type, key) }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        guard inner.contains(key) else { return try missing(type, key) }
        if FillingDecoder.leaf(T.self) { return try inner.decode(T.self, forKey: key) }
        return try FillingDecoder.decode(T.self, try inner.superDecoder(forKey: key), defaults)
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
        KeyedDecodingContainer(FillingKeyed<NestedKey>(inner: try inner.nestedContainer(keyedBy: type, forKey: key), owner: nil, defaults: defaults))
    }
    func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer {
        FillingUnkeyed(inner: try inner.nestedUnkeyedContainer(forKey: key), defaults: defaults)
    }
    func superDecoder() throws -> Decoder { FillingDecoder(inner: try inner.superDecoder(), owner: nil, defaults: defaults) }
    func superDecoder(forKey key: Key) throws -> Decoder { FillingDecoder(inner: try inner.superDecoder(forKey: key), owner: nil, defaults: defaults) }
}

struct FillingUnkeyed: UnkeyedDecodingContainer {
    var inner: UnkeyedDecodingContainer
    let defaults: StoredDefaults

    var codingPath: [CodingKey] { inner.codingPath }
    var count: Int? { inner.count }
    var isAtEnd: Bool { inner.isAtEnd }
    var currentIndex: Int { inner.currentIndex }

    mutating func decodeNil() throws -> Bool { try inner.decodeNil() }
    mutating func decode(_ type: Bool.Type) throws -> Bool { try inner.decode(type) }
    mutating func decode(_ type: String.Type) throws -> String { try inner.decode(type) }
    mutating func decode(_ type: Double.Type) throws -> Double { try inner.decode(type) }
    mutating func decode(_ type: Float.Type) throws -> Float { try inner.decode(type) }
    mutating func decode(_ type: Int.Type) throws -> Int { try inner.decode(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try inner.decode(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try inner.decode(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try inner.decode(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try inner.decode(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try inner.decode(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try inner.decode(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try inner.decode(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try inner.decode(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try inner.decode(type) }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if FillingDecoder.leaf(T.self) { return try inner.decode(T.self) }
        return try FillingDecoder.decode(T.self, try inner.superDecoder(), defaults)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        KeyedDecodingContainer(FillingKeyed<NestedKey>(inner: try inner.nestedContainer(keyedBy: type), owner: nil, defaults: defaults))
    }
    mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
        FillingUnkeyed(inner: try inner.nestedUnkeyedContainer(), defaults: defaults)
    }
    mutating func superDecoder() throws -> Decoder { FillingDecoder(inner: try inner.superDecoder(), owner: nil, defaults: defaults) }
}

struct FillingSingle: SingleValueDecodingContainer {
    let decoder: FillingDecoder
    let inner: SingleValueDecodingContainer

    var codingPath: [CodingKey] { inner.codingPath }
    func decodeNil() -> Bool { inner.decodeNil() }
    func decode(_ type: Bool.Type) throws -> Bool { try inner.decode(type) }
    func decode(_ type: String.Type) throws -> String { try inner.decode(type) }
    func decode(_ type: Double.Type) throws -> Double { try inner.decode(type) }
    func decode(_ type: Float.Type) throws -> Float { try inner.decode(type) }
    func decode(_ type: Int.Type) throws -> Int { try inner.decode(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try inner.decode(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try inner.decode(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try inner.decode(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try inner.decode(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try inner.decode(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try inner.decode(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try inner.decode(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try inner.decode(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try inner.decode(type) }
    /// (An Optional, or a wrapper, decodes its value from the same place: the same decoder, now owned by that type.)
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if FillingDecoder.leaf(T.self) { return try inner.decode(T.self) }
        return try FillingDecoder.decode(T.self, decoder.inner, decoder.defaults)
    }
}

/// The top of a filling decode: the envelope (or any type) decoded from JSON, missing keys filled.
struct _FillingRoot<T: Decodable>: Decodable {
    static var info: CodingUserInfoKey { CodingUserInfoKey(rawValue: "starling.filling")! }
    let value: T
    init(from decoder: Decoder) throws {
        guard let defaults = decoder.userInfo[Self.info] as? StoredDefaults else {
            value = try T(from: decoder)
            return
        }
        value = try FillingDecoder.decode(T.self, decoder, defaults)
    }
}
extension CellRef: StoredWithDefaults { public static var storedDefault: CellRef? { CellRef(table: "", row: 0, column: 0) } }
extension ListLevelFormat: StoredWithDefaults { public static var storedDefault: ListLevelFormat? { ListLevelFormat(text: "") } }
extension FormatChange: StoredWithDefaults { public static var storedDefault: FormatChange? { FormatChange(author: "", date: "", oldRPrXML: "") } }
extension RevisionMark: StoredWithDefaults { public static var storedDefault: RevisionMark? { RevisionMark(kind: .inserted) } }
extension CharShadow: StoredWithDefaults { public static var storedDefault: CharShadow? { CharShadow(color: Color(0xFF000000), dx: 0, dy: 0, blur: 0) } }
extension ImageFloat: StoredWithDefaults { public static var storedDefault: ImageFloat? { ImageFloat() } }
extension RichTextBox: StoredWithDefaults { public static var storedDefault: RichTextBox? { RichTextBox(paragraphs: []) } }
extension RichTextBox.Part: StoredWithDefaults {
    public static var storedDefault: RichTextBox.Part? { RichTextBox.Part(first: 0, top: 0, height: 0, atFoot: false) }
}
extension ParagraphFrame: StoredWithDefaults { public static var storedDefault: ParagraphFrame? { ParagraphFrame() } }
extension PictureCrop: StoredWithDefaults { public static var storedDefault: PictureCrop? { PictureCrop(left: 0, top: 0, right: 0, bottom: 0) } }
extension ImageAttachment: StoredWithDefaults { public static var storedDefault: ImageAttachment? { ImageAttachment(data: Data(), width: 0, height: 0) } }
extension TableCondFills: StoredWithDefaults { public static var storedDefault: TableCondFills? { TableCondFills(byType: [:]) } }
extension TableStyle: StoredWithDefaults { public static var storedDefault: TableStyle? { TableStyle() } }
extension LineNumbering: StoredWithDefaults { public static var storedDefault: LineNumbering? { LineNumbering() } }
extension PageSetup: StoredWithDefaults { public static var storedDefault: PageSetup? { .letter } }
