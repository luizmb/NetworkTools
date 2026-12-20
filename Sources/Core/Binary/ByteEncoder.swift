// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP

// A binary encoder is FP's `ByteEncoder<A, E>`, a `Convert<A, [UInt8], E>`: a fallible conversion
// from `A` to bytes. Because `[UInt8]` is a `Monoid`, encoders form a `Monoid` under `<>`: a record
// encoder is the `<>` of its field encoders, each `contramap`-ped onto the field it writes:
//
//     typealias Enc<A> = ByteEncoder<A, BinaryEncodeError>
//
//     let point: Enc<Point> =
//         Enc<UInt16>.integer(.big).contramap(\.x)
//             <> Enc<UInt16>.integer(.big).contramap(\.y)
//
//     point.run(Point(x: 1, y: 2))   // .success([0x00, 0x01, 0x00, 0x02])
//
// Core adds the byte-level primitives below and the combinators in `ByteEncoders`.

// MARK: - Primitives

public extension ReaderTResult where A == [UInt8], Env == UInt8 {
    /// Writes a single byte.
    static var byte: ByteEncoder<UInt8, E> {
        Self { .success([$0]) }
    }
}

public extension ReaderTResult where A == [UInt8], Env == [UInt8] {
    /// Writes the bytes as they are.
    static var raw: ByteEncoder<[UInt8], E> {
        Self { .success($0) }
    }
}

public extension ReaderTResult where A == [UInt8], Env == String {
    /// Writes the string's UTF-8 bytes (no length, no terminator).
    static var utf8: ByteEncoder<String, E> {
        Self { .success(Array($0.utf8)) }
    }
}

public extension ReaderTResult where A == [UInt8], Env: FixedWidthInteger & UnsignedInteger & Sendable {
    /// Writes a fixed-width unsigned integer in the given byte order.
    /// - Parameter endianness: The byte order on the wire.
    /// - Returns: An encoder of the integer.
    static func integer(_ endianness: Endianness) -> ByteEncoder<Env, E> {
        Self { value in
            let bigEndian = (0..<MemoryLayout<Env>.size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
            return .success(endianness == .big ? bigEndian : bigEndian.reversed())
        }
    }
}

public extension ReaderTResult where A == [UInt8], E == BinaryEncodeError, Env: FixedWidthInteger & UnsignedInteger & Sendable {
    /// Writes an unsigned LEB128-style variable-length integer (7 bits per byte, least
    /// significant group first, continuation bit on every byte but the last).
    /// - Parameter maxBytes: The most bytes the encoding may use; larger values fail with
    ///   ``BinaryEncodeError/valueTooLarge(value:maxBytes:)``.
    /// - Returns: An encoder of the integer.
    static func variableLength(maxBytes: Int) -> ByteEncoder<Env, E> {
        Self { value in
            let wide = UInt64(value)
            let groups = Swift.sequence(first: wide) { $0 >> 7 }
                .prefix { $0 > 0 }
                .map { UInt8($0 & 0x7F) }
            let digits = groups.isEmpty ? [UInt8.zero] : groups
            guard digits.count <= maxBytes else {
                return .failure(.valueTooLarge(value: wide, maxBytes: maxBytes))
            }
            return .success(digits.enumerated().map { index, digit in index < digits.count - 1 ? digit | 0x80 : digit })
        }
    }
}

// MARK: - Combinators

/// Byte-level encoder combinators.
public enum ByteEncoders {
    /// A length writer: encodes an `Int` count as the fixed-width unsigned integer `T`, failing with
    /// ``BinaryEncodeError/lengthTooLarge(count:max:)`` when it does not fit.
    /// - Parameters:
    ///   - type: The integer type of the length field.
    ///   - endianness: Its byte order.
    /// - Returns: An encoder of lengths.
    public static func length<T: FixedWidthInteger & UnsignedInteger & Sendable>(
        _: T.Type,
        _ endianness: Endianness
    ) -> ByteEncoder<Int, BinaryEncodeError> {
        ByteEncoder<Int, BinaryEncodeError> { count in
            (T(exactly: count).map(Result.success) ?? .failure(.lengthTooLarge(count: count, max: UInt64(T.max))))
                .flatMap(ByteEncoder<T, BinaryEncodeError>.integer(endianness).run)
        }
    }

    /// Writes `body`, preceded by its byte length written with `length`.
    /// - Parameters:
    ///   - length: The encoder of the length field (see ``length(_:_:)``).
    ///   - body: The encoder of the content.
    /// - Returns: A length-prefixed encoder.
    public static func prefixed<A: Sendable, E: Error>(
        by length: ByteEncoder<Int, E>,
        _ body: ByteEncoder<A, E>
    ) -> ByteEncoder<A, E> {
        body.flatMap { bytes in length.contramap(const(bytes.count)).map { $0 + bytes } }
    }

    /// Writes nothing for `nil`, and `encoder` otherwise.
    /// - Parameter encoder: The encoder of the wrapped value.
    /// - Returns: An encoder of the optional.
    public static func optional<A: Sendable, E: Error>(_ encoder: ByteEncoder<A, E>) -> ByteEncoder<A?, E> {
        ByteEncoder<A?, E> { value in value.map(encoder.run) ?? .success([]) }
    }

    /// Writes every element with `encoder`, concatenated in order.
    /// - Parameter encoder: The element encoder.
    /// - Returns: An encoder of the array.
    public static func many<A: Sendable, E: Error>(_ encoder: ByteEncoder<A, E>) -> ByteEncoder<[A], E> {
        ByteEncoder<[A], E> { values in
            values.reduce(Result<[UInt8], E>.success([])) { acc, value in
                acc.flatMap { bytes in encoder.run(value).map { bytes + $0 } }
            }
        }
    }
}

// MARK: - Errors

/// The protocol-agnostic ways a byte-level encode can fail.
public enum BinaryEncodeError: Error, Hashable, Sendable {
    /// A variable-length integer needs more than `maxBytes` bytes.
    case valueTooLarge(value: UInt64, maxBytes: Int)
    /// A length-prefixed region holds `count` bytes but the length field can only express `max`.
    case lengthTooLarge(count: Int, max: UInt64)
}
