// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A check of a value that is the same in every process and on every
// platform. Swift's `hashValue` is seeded per process, so a check made of
// it means nothing once the value has been stored and read back by another
// process (a page saved natively and opened on the web, a server restarted).
//
// Each field the value's `encode(to:)` writes is one leaf: its path (keys
// and array positions) and its value, FNV-1a (64 bits) over those bytes. The
// check is the wrapping sum of the leaves, so a dictionary, which encodes
// its entries in the process's hash order, checks the same in every order;
// an array's order still counts, through the positions in the paths.
// Numbers go in as the standard library prints them, which does not depend
// on Foundation.

public enum StableCheck {
    public static func of<T: Encodable>(_ value: T) -> Int64 {
        let sink = _CheckSink()
        try? value.encode(to: _CheckEncoder(sink: sink, path: ""))
        return Int64(bitPattern: sink.total)
    }
}

final class _CheckSink {
    var total: UInt64 = 0
    func leaf(_ path: String, _ value: String) {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        h = (h ^ 0xFF) &* 0x0000_0100_0000_01b3
        for b in value.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        total &+= h
    }
}

struct _CheckEncoder: Encoder {
    let sink: _CheckSink
    let path: String
    var codingPath: [any CodingKey] = []
    var userInfo: [CodingUserInfoKey: Any] = [:]

    init(sink: _CheckSink, path: String) { self.sink = sink; self.path = path }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        sink.leaf(path, "{")
        return KeyedEncodingContainer(_CheckKeyed<Key>(sink: sink, path: path))
    }
    func unkeyedContainer() -> any UnkeyedEncodingContainer { sink.leaf(path, "["); return _CheckUnkeyed(sink: sink, path: path) }
    func singleValueContainer() -> any SingleValueEncodingContainer { _CheckSingle(sink: sink, path: path) }
}

struct _CheckKeyed<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let sink: _CheckSink
    let path: String
    var codingPath: [any CodingKey] = []

    private func at(_ key: Key) -> String { path + "." + key.stringValue }
    mutating func encodeNil(forKey key: Key) throws { sink.leaf(at(key), "nil") }
    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        var single = _CheckSingle(sink: sink, path: at(key))
        try single.encode(value)
    }
    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        _CheckEncoder(sink: sink, path: at(key)).container(keyedBy: keyType)
    }
    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        _CheckEncoder(sink: sink, path: at(key)).unkeyedContainer()
    }
    mutating func superEncoder() -> any Encoder { _CheckEncoder(sink: sink, path: path + ".super") }
    mutating func superEncoder(forKey key: Key) -> any Encoder { _CheckEncoder(sink: sink, path: at(key)) }
}

struct _CheckUnkeyed: UnkeyedEncodingContainer {
    let sink: _CheckSink
    let path: String
    var codingPath: [any CodingKey] = []
    var count = 0

    private mutating func next() -> String { defer { count += 1 }; return path + "[\(count)]" }
    mutating func encodeNil() throws { sink.leaf(next(), "nil") }
    mutating func encode<T: Encodable>(_ value: T) throws {
        var single = _CheckSingle(sink: sink, path: next())
        try single.encode(value)
    }
    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        _CheckEncoder(sink: sink, path: next()).container(keyedBy: keyType)
    }
    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { _CheckEncoder(sink: sink, path: next()).unkeyedContainer() }
    mutating func superEncoder() -> any Encoder { _CheckEncoder(sink: sink, path: next()) }
}

struct _CheckSingle: SingleValueEncodingContainer {
    let sink: _CheckSink
    let path: String
    var codingPath: [any CodingKey] = []

    init(sink: _CheckSink, path: String) { self.sink = sink; self.path = path }

    mutating func encodeNil() throws { sink.leaf(path, "nil") }
    mutating func encode(_ value: Bool) throws { sink.leaf(path, value ? "t" : "f") }
    mutating func encode(_ value: String) throws { sink.leaf(path, "s" + value) }
    mutating func encode(_ value: Double) throws { sink.leaf(path, "d\(value)") }
    mutating func encode(_ value: Float) throws { sink.leaf(path, "d\(Double(value))") }
    mutating func encode(_ value: Int) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: Int8) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: Int16) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: Int32) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: Int64) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: UInt) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: UInt8) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: UInt16) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: UInt32) throws { sink.leaf(path, "i\(value)") }
    mutating func encode(_ value: UInt64) throws { sink.leaf(path, "i\(value)") }
    mutating func encode<T: Encodable>(_ value: T) throws {
        // The primitives by their own overloads: a generic call does not reach them.
        switch value {
        case let v as Bool: try encode(v)
        case let v as String: try encode(v)
        case let v as Double: try encode(v)
        case let v as Float: try encode(v)
        case let v as Int: try encode(v)
        case let v as Int64: try encode(v)
        case let v as Int32: try encode(v)
        case let v as Int16: try encode(v)
        case let v as Int8: try encode(v)
        case let v as UInt: try encode(v)
        case let v as UInt64: try encode(v)
        case let v as UInt32: try encode(v)
        case let v as UInt16: try encode(v)
        case let v as UInt8: try encode(v)
        default: try value.encode(to: _CheckEncoder(sink: sink, path: path))
        }
    }
}
