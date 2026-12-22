// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// The bplist00 writer, as `ByteEncoder`s composed with `<>` and `contramap`.
///
/// Writing happens in two steps. ``layout(_:)`` is a pure function that numbers the objects
/// (depth first, parent before children) and measures the offset table; ``document`` then encodes
/// that layout. Nothing here can fail, so every encoder's failure type is `Never`.
enum BinaryPropertyListWriter {
    typealias Encoder<A> = ByteEncoder<A, Never>

    /// One object of the document: its value, and the object numbers of its children.
    struct Node: Sendable {
        let value: PropertyList
        let references: [Int]

        /// The count in a container's marker: elements of an array, entries of a dictionary.
        var count: Int {
            switch value {
            case let .array(items): items.count
            case let .dictionary(entries): entries.count
            default: 0
            }
        }
    }

    /// Everything the document encoder needs, measured up front.
    struct Layout: Sendable {
        let objects: [[UInt8]]
        let offsets: [Int]
        let trailer: BinaryPropertyListTrailer
    }

    /// The whole writer: lay the value out, then encode the layout.
    static let encoder: Encoder<PropertyList> = document.contramap(layout)

    // MARK: Layout

    static func layout(_ value: PropertyList) -> Layout {
        let count = objectCount(value)
        let referenceSize = byteWidth(count - 1)
        let objects = numbered(value, referenceSize: referenceSize).eval(0)
        let starts = objects.reduce(into: [BinaryPropertyListReader.magic.count]) { $0.append($0[$0.count - 1] + $1.count) }
        let tableOffset = starts[starts.count - 1]
        return Layout(
            objects: objects,
            offsets: Array(starts.dropLast()),
            trailer: BinaryPropertyListTrailer(
                offsetSize: byteWidth(tableOffset),
                referenceSize: referenceSize,
                objectCount: count,
                topObject: 0,
                offsetTableOffset: tableOffset
            )
        )
    }

    /// Encodes `value` and its descendants, numbering each object from the state: the value takes
    /// the next number, then its children take theirs in order.
    static func numbered(_ value: PropertyList, referenceSize: Int) -> Stateful<Int, [[UInt8]]> {
        Stateful { next in
            next += 1
            let laid = children(value).map { child in
                (reference: next, objects: numbered(child, referenceSize: referenceSize).runInPlace(&next))
            }
            let own = node(referenceSize: referenceSize).run(Node(value: value, references: laid.map(\.reference))).get()
            return [own] + laid.flatMap(\.objects)
        }
    }

    /// A container's children in the order they are written: a dictionary's keys (sorted), then
    /// its values in the same order.
    static func children(_ value: PropertyList) -> [PropertyList] {
        switch value {
        case let .array(items):
            items
        case let .dictionary(entries):
            entries.keys.sorted().map(PropertyList.string) + entries.sorted { $0.key < $1.key }.map(\.value)
        default:
            []
        }
    }

    static func objectCount(_ value: PropertyList) -> Int {
        1 + children(value).map(objectCount).reduce(0, +)
    }

    /// Compared as `UInt64`, so it compiles and holds where `Int` is 32 bits.
    static func byteWidth(_ value: Int) -> Int {
        let wide = UInt64(clamping: value)
        return wide <= 0xFF ? 1 : wide <= 0xFFFF ? 2 : wide <= 0xFFFF_FFFF ? 4 : 8
    }

    // MARK: Document

    static let document: Encoder<Layout> =
        constant(BinaryPropertyListReader.magic)
        <> Encoder<[UInt8]>.raw.contramap { Array($0.objects.joined()) }
        <> select { layout in ByteEncoders.many(unsigned(size: layout.trailer.offsetSize)).contramap(\.offsets) }
        <> trailer.contramap(\.trailer)

    static let trailer: Encoder<BinaryPropertyListTrailer> =
        constant([UInt8](repeating: 0, count: 6))
        <> unsigned(size: 1).contramap(\.offsetSize)
        <> unsigned(size: 1).contramap(\.referenceSize)
        <> unsigned(size: 8).contramap(\.objectCount)
        <> unsigned(size: 8).contramap(\.topObject)
        <> unsigned(size: 8).contramap(\.offsetTableOffset)

    // MARK: Objects

    static func node(referenceSize: Int) -> Encoder<Node> {
        select { node in
            switch node.value {
            case .array: container(0xA, referenceSize: referenceSize)
            case .dictionary: container(0xD, referenceSize: referenceSize)
            default: leaf.contramap(\.value)
            }
        }
    }

    static func container(_ marker: UInt8, referenceSize: Int) -> Encoder<Node> {
        header(marker).contramap(\.count) <> ByteEncoders.many(unsigned(size: referenceSize)).contramap(\.references)
    }

    static let leaf = Encoder<PropertyList> { value in
        switch value {
        case let .boolean(flag): boolean.run(flag)
        case let .integer(number): integer.run(number)
        case let .real(number): real(0x23).run(number)
        case let .date(seconds): real(0x33).run(seconds)
        case let .data(bytes): data.run(bytes)
        case let .string(text): string.run(text)
        case let .uid(reference): uid.run(reference)
        case .array,
             .dictionary: .success([])
        }
    }

    static let boolean: Encoder<Bool> = Encoder<UInt8>.byte.contramap { $0 ? 0x09 : 0x08 }

    static let integer: Encoder<Int64> = select { value in
        switch value {
        // Straight from `Int64`: through `Int`, a value over `Int32.max` traps on 32-bit targets.
        case 0...0xFF: constant([0x10]) <> Encoder<UInt8>.integer(.big).contramap(UInt8.init(truncatingIfNeeded:))
        case 0...0xFFFF: constant([0x11]) <> Encoder<UInt16>.integer(.big).contramap(UInt16.init(truncatingIfNeeded:))
        case 0...0xFFFF_FFFF: constant([0x12]) <> Encoder<UInt32>.integer(.big).contramap(UInt32.init(truncatingIfNeeded:))
        default: constant([0x13]) <> Encoder<UInt64>.integer(.big).contramap(UInt64.init(bitPattern:))
        }
    }

    static func real(_ marker: UInt8) -> Encoder<Double> {
        constant([marker]) <> Encoder<UInt64>.integer(.big).contramap(\.bitPattern)
    }

    static let data: Encoder<[UInt8]> = header(0x4).contramap(\.count) <> .raw

    static let string: Encoder<String> = select { text in text.unicodeScalars.allSatisfy(\.isASCII) ? ascii : utf16 }

    static let ascii: Encoder<String> = header(0x5).contramap(\.utf8.count) <> .utf8

    static let utf16: Encoder<String> =
        header(0x6).contramap(\.utf16.count) <> ByteEncoders.many(Encoder<UInt16>.integer(.big)).contramap { Array($0.utf16) }

    static let uid: Encoder<UInt64> = select { value in
        let size = byteWidth(Int(clamping: value))
        return constant([0x80 | UInt8(size - 1)]) <> Encoder<UInt64>.integer(.big).map { Array($0.suffix(size)) }
    }

    /// A marker byte with a count: in the low nibble when it fits, otherwise `0xF` there and the
    /// count after it as an integer object.
    static func header(_ type: UInt8) -> Encoder<Int> {
        select { count in
            count < 0x0F
                ? constant([type << 4 | UInt8(count)])
                : constant([type << 4 | 0x0F]) <> integer.contramap(Int64.init)
        }
    }

    // MARK: Primitives

    /// A big-endian unsigned integer of `size` bytes (1, 2, 4 or 8).
    static func unsigned(size: Int) -> Encoder<Int> {
        switch size {
        case 1: Encoder<UInt8>.integer(.big).contramap(UInt8.init(truncatingIfNeeded:))
        case 2: Encoder<UInt16>.integer(.big).contramap(UInt16.init(truncatingIfNeeded:))
        case 4: Encoder<UInt32>.integer(.big).contramap(UInt32.init(truncatingIfNeeded:))
        default: Encoder<UInt64>.integer(.big).contramap(UInt64.init(truncatingIfNeeded:))
        }
    }

    /// Writes the same bytes whatever the input.
    static func constant<A: Sendable>(_ bytes: [UInt8]) -> Encoder<A> {
        .pure(bytes)
    }

    /// Chooses the encoder from the value being encoded (`ask >>- pick`).
    static func select<A: Sendable>(_ pick: @escaping @Sendable (A) -> Encoder<A>) -> Encoder<A> {
        Convert<A, A, Never>(Result.success).flatMap(pick)
    }
}
