// SPDX-License-Identifier: Apache-2.0

enum BinaryPropertyListWriter {
    static func write(_ value: PropertyList) -> [UInt8] {
        let count = objectCount(value)
        let referenceSize = byteWidth(count - 1)
        let objects = flatten(value, base: 0, referenceSize: referenceSize)
        let starts = objects.reduce(into: [BinaryPropertyListReader.magic.count]) { $0.append($0[$0.count - 1] + $1.count) }
        let tableOffset = starts[starts.count - 1]
        let offsetSize = byteWidth(tableOffset)
        let table = starts.dropLast().flatMap { bigEndian($0, size: offsetSize) }
        let trailer = [UInt8](repeating: 0, count: 6)
            + [UInt8(offsetSize), UInt8(referenceSize)]
            + bigEndian(count, size: 8)
            + bigEndian(0, size: 8)
            + bigEndian(tableOffset, size: 8)
        return BinaryPropertyListReader.magic + objects.flatMap { $0 } + table + trailer
    }

    static func objectCount(_ value: PropertyList) -> Int {
        switch value {
        case let .array(items): 1 + items.map(objectCount).reduce(0, +)
        case let .dictionary(entries): 1 + entries.count + entries.values.map(objectCount).reduce(0, +)
        default: 1
        }
    }

    /// The value's object followed by its descendants' objects, numbered from `base`.
    static func flatten(_ value: PropertyList, base: Int, referenceSize: Int) -> [[UInt8]] {
        switch value {
        case let .array(items):
            container(marker: 0xA, count: items.count, children: items, base: base, referenceSize: referenceSize)
        case let .dictionary(entries):
            container(
                marker: 0xD,
                count: entries.count,
                children: entries.keys.sorted().map(PropertyList.string) + entries.sorted { $0.key < $1.key }.map(\.value),
                base: base,
                referenceSize: referenceSize
            )
        default:
            [leaf(value)]
        }
    }

    static func container(marker: UInt8, count: Int, children: [PropertyList], base: Int, referenceSize: Int) -> [[UInt8]] {
        let laid = children.reduce(into: (next: base + 1, references: [Int](), objects: [[UInt8]]())) { state, child in
            let objects = flatten(child, base: state.next, referenceSize: referenceSize)
            state.references.append(state.next)
            state.objects += objects
            state.next += objects.count
        }
        return [header(marker, count: count) + laid.references.flatMap { bigEndian($0, size: referenceSize) }] + laid.objects
    }

    static func leaf(_ value: PropertyList) -> [UInt8] {
        switch value {
        case let .boolean(flag): [flag ? 0x09 : 0x08]
        case let .integer(number): integer(number)
        case let .real(number): [0x23] + bigEndian(number.bitPattern)
        case let .date(seconds): [0x33] + bigEndian(seconds.bitPattern)
        case let .data(bytes): header(0x4, count: bytes.count) + bytes
        case let .string(text): string(text)
        case let .uid(reference): uid(reference)
        case .array,
             .dictionary: []
        }
    }

    static func integer(_ value: Int64) -> [UInt8] {
        switch value {
        case 0...0xFF: [0x10, UInt8(value)]
        case 0...0xFFFF: [0x11] + bigEndian(Int(value), size: 2)
        case 0...0xFFFF_FFFF: [0x12] + bigEndian(Int(value), size: 4)
        default: [0x13] + bigEndian(UInt64(bitPattern: value))
        }
    }

    static func uid(_ value: UInt64) -> [UInt8] {
        let size = value <= 0xFF ? 1 : value <= 0xFFFF ? 2 : value <= 0xFFFF_FFFF ? 4 : 8
        return [0x80 | UInt8(size - 1)] + bigEndian(value).suffix(size)
    }

    static func string(_ text: String) -> [UInt8] {
        text.unicodeScalars.allSatisfy(\.isASCII)
            ? header(0x5, count: text.utf8.count) + Array(text.utf8)
            : header(0x6, count: text.utf16.count) + text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }

    /// A marker with its length: in the low nibble below 15, otherwise as an integer object after it.
    static func header(_ type: UInt8, count: Int) -> [UInt8] {
        count < 0x0F ? [type << 4 | UInt8(count)] : [type << 4 | 0x0F] + integer(Int64(count))
    }

    /// The fewest of 1, 2, 4 or 8 bytes that hold `value`.
    static func byteWidth(_ value: Int) -> Int {
        value <= 0xFF ? 1 : value <= 0xFFFF ? 2 : value <= 0xFFFF_FFFF ? 4 : 8
    }

    static func bigEndian(_ value: Int, size: Int) -> [UInt8] {
        (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    static func bigEndian(_ value: UInt64) -> [UInt8] {
        (0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
}
