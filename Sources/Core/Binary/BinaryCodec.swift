// SPDX-License-Identifier: Apache-2.0

import FP

/// A byte codec: one description that both parses bytes and prints them, failing with FP's
/// `ParseError` at a byte offset. It is FP's `ByteCodec` with that error; Core adds the byte-level
/// primitives (integers in either byte order, single bytes, byte runs) on top of FP's structural
/// combinators (`zip`, `many`, `isolate`, `lengthPrefixed(by:)`, `countPrefixed(by:)`, …).
///
/// ```swift
/// // A one-byte length, then that many bytes; both directions from one description.
/// let blob = BinaryCodec<[UInt8]>.remaining.lengthPrefixed(by: BinaryCodec<UInt8>.byte)
/// blob.parseAll([0x02, 0xCA, 0xFE])   // .success([0xCA, 0xFE])
/// blob.print([0xCA, 0xFE])            // .success([0x02, 0xCA, 0xFE])
/// ```
public typealias BinaryCodec<A: Sendable> = ByteCodec<A, ParseError<Int>>

public extension Biparser where Input == ByteInput, E == ParseError<Int>, U == UInt8, V == UInt8 {
    /// One byte.
    static var byte: BinaryCodec<UInt8> { token }
}

public extension Biparser where Input == ByteInput, E == ParseError<Int>, U == V, V: FixedWidthInteger & Sendable {
    /// A fixed-width integer in the given byte order.
    /// - Parameter endianness: The byte order on the wire.
    /// - Returns: A codec of the integer.
    static func integer(_ endianness: Endianness) -> BinaryCodec<V> {
        BinaryCodec<ByteInput>.prefix(MemoryLayout<V>.size).map(
            PartialIso<ByteInput, V, Never>(
                apply: { bytes in
                    let ordered = endianness == .big ? Array(bytes) : bytes.reversed()
                    return .success(ordered.reduce(V.zero) { $0 << 8 | V(truncatingIfNeeded: $1) })
                },
                unapply: { value in
                    let bigEndian = (0 ..< MemoryLayout<V>.size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
                    return .success(ByteInput(endianness == .big ? bigEndian : bigEndian.reversed()))
                }
            ),
            expecting: "\(MemoryLayout<V>.size)-byte integer"
        )
    }
}

public extension Biparser where Input == ByteInput, E == ParseError<Int>, U == [UInt8], V == [UInt8] {
    /// Exactly `count` bytes.
    /// - Parameter count: The number of bytes.
    /// - Returns: A codec of the bytes.
    static func bytes(count: Int) -> BinaryCodec<[UInt8]> {
        BinaryCodec<ByteInput>.prefix(count).map(ByteRun.iso, expecting: "\(count) bytes")
    }

    /// Every byte that's left.
    static var remaining: BinaryCodec<[UInt8]> {
        BinaryCodec<ByteInput>.rest.map(ByteRun.iso, expecting: "bytes")
    }
}

public extension Biparser where Input == ByteInput, E == ParseError<Int>, U == Void, V == Void {
    /// `count` reserved bytes: any value is accepted when parsing; zeros are printed.
    /// - Parameter count: The number of bytes.
    /// - Returns: A codec of nothing.
    static func reserved(_ count: Int) -> BinaryCodec<Void> {
        BinaryCodec<ByteInput>.prefix(count).map(
            PartialIso<ByteInput, Void, Never>(
                apply: { _ in .success(()) },
                unapply: { _ in .success(ByteInput(repeating: 0, count: count)) }
            ),
            expecting: "\(count) reserved bytes"
        )
    }
}

private enum ByteRun {
    static let iso = PartialIso<ByteInput, [UInt8], Never>(apply: { .success(Array($0)) }, unapply: { .success(ByteInput($0)) })
}
