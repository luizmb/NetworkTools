// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP

/// The input a byte parser consumes: a slice of bytes whose `startIndex` is the absolute offset of
/// the next unread byte in the original buffer (handy for error reporting).
public typealias ByteInput = ArraySlice<UInt8>

/// A byte parser failing with the byte-level ``BinaryParseError``.
///
/// FP's `ByteParser<A, E>` is its `Parser` over ``ByteInput``: a lawful Functor / Applicative /
/// Monad with every FP operator (`<£>`, `<*>`, `*>`, `<*`, `>>-`, `>=>`). Core adds the byte-level
/// primitives and combinators binary protocols need on top: integers in either byte order,
/// variable-length integers, UTF-8, length-delimited regions, repetition and backtracking choice,
/// all failing with ``BinaryParseError``. A protocol with its own error type lifts them with
/// `embed(_:)` through a `Prism` from its error to ``BinaryParseError``.
///
/// ```swift
/// typealias P<A: Sendable> = BinaryParser<A>
///
/// // A big-endian length-prefixed UTF-8 string, tacitly:
/// let string: P<String> = P<UInt16>.integer(.big) >>- { P<String>.utf8(count: Int($0)) }
///
/// string.parseAll([0x00, 0x02, 0x68, 0x69])   // .success("hi")
/// ```
public typealias BinaryParser<A: Sendable> = ByteParser<A, BinaryParseError>

/// Byte order of a fixed-width integer on the wire.
public enum Endianness: Sendable, Equatable {
    /// Most significant byte first ("network byte order").
    case big
    /// Least significant byte first.
    case little
}

// MARK: - Primitives

public extension Parser where Input == ByteInput, A: Sendable {
    /// Fails without consuming input.
    /// - Parameter error: The failure to produce.
    /// - Returns: A parser that always fails with `error`.
    static func fail(_ error: E) -> ByteParser<A, E> {
        ByteParser<A, E> { _ in .failure(error) }
    }

    /// Lifts a `Result` into a parser that consumes nothing.
    /// - Parameter result: The value or failure to produce.
    /// - Returns: A parser yielding `result`.
    static func from(_ result: Result<A, E>) -> ByteParser<A, E> {
        ByteParser<A, E> { _ in result }
    }

    /// Runs `self`; if it fails, rewinds the input and runs `other` instead (backtracking choice).
    /// - Parameter other: The fallback parser.
    /// - Returns: The first parser that succeeds.
    func orElse(_ other: ByteParser<A, E>) -> ByteParser<A, E> {
        ByteParser<A, E> { input in
            let saved = input
            switch parse(&input) {
            case let .success(value):
                return .success(value)
            case .failure:
                input = saved
                return other.parse(&input)
            }
        }
    }

    /// Validates the parsed value, failing with `error` when the predicate does not hold.
    /// - Parameters:
    ///   - predicate: The condition the value must satisfy.
    ///   - error: Builds the failure from the rejected value.
    /// - Returns: A parser that only succeeds for accepted values.
    func ensure(
        _ predicate: @escaping @Sendable (A) -> Bool,
        else error: @escaping @Sendable (A) -> E
    ) -> ByteParser<A, E> {
        flatMap { value in predicate(value) ? .pure(value) : .fail(error(value)) }
    }

    /// Parses the value and then refines it with a fallible conversion.
    /// - Parameter transform: The conversion, which may reject the value.
    /// - Returns: A parser of the converted value.
    func refine<B: Sendable>(_ transform: @escaping @Sendable (A) -> Result<B, E>) -> ByteParser<B, E> {
        flatMap(transform >>> ByteParser<B, E>.from)
    }

    /// Runs the parser against `input`, returning the value and the unconsumed remainder.
    /// - Parameter input: The bytes to parse.
    /// - Returns: The value with the remaining input, or the first failure.
    func parse(_ input: ByteInput) -> Result<(value: A, rest: ByteInput), E> {
        let (result, rest) = run(input)
        return result.map { (value: $0, rest: rest) }
    }

    /// Runs the parser against `input` and requires every byte to be consumed.
    /// - Parameters:
    ///   - input: The bytes to parse.
    ///   - errors: Embeds the ``BinaryParseError/trailingBytes(count:offset:)`` failure into `E`.
    /// - Returns: The value, or a failure.
    func parseAll(_ input: ByteInput, errors: Prism<E, BinaryParseError>) -> Result<A, E> {
        (self <* BinaryParser<Void>.end.embed(errors)).parse(input).map(\.value)
    }

    /// Changes the failure type to a larger one that contains it, e.g. a protocol error with a
    /// `case binary(BinaryParseError)`: every failure goes through the prism's `review`.
    /// - Parameter prism: Focuses the larger error type on this parser's failure type.
    /// - Returns: The same parser, failing in the larger error type.
    func embed<Outer: Error>(_ prism: Prism<Outer, E>) -> ByteParser<A, Outer> {
        ByteParser<A, Outer> { input in parse(&input).mapError(prism.review) }
    }
}

public extension Parser where Input == ByteInput, E == BinaryParseError, A: Sendable {
    /// Runs the parser against `input` and requires every byte to be consumed.
    /// - Parameter input: The bytes to parse.
    /// - Returns: The value, or a failure (including ``BinaryParseError/trailingBytes(count:offset:)``).
    func parseAll(_ input: ByteInput) -> Result<A, E> {
        parseAll(input, errors: .id)
    }

    /// Runs the parser against a whole byte array and requires every byte to be consumed.
    /// - Parameter bytes: The bytes to parse.
    /// - Returns: The value, or a failure.
    func parseAll(_ bytes: [UInt8]) -> Result<A, E> {
        parseAll(bytes[...])
    }
}

public extension Parser where Input == ByteInput, E == BinaryParseError, A == UInt8 {
    /// Reads one byte.
    static var byte: ByteParser<UInt8, E> {
        ByteParser<UInt8, E> { input in
            input.popFirst().map(Result.success) ?? .failure(.unexpectedEnd(needed: 1, offset: input.startIndex))
        }
    }

    /// Looks at the next byte without consuming it.
    static var peek: ByteParser<UInt8, E> {
        ByteParser<UInt8, E> { input in
            input.first.map(Result.success) ?? .failure(.unexpectedEnd(needed: 1, offset: input.startIndex))
        }
    }
}

public extension Parser where Input == ByteInput, E == BinaryParseError, A == [UInt8] {
    /// Reads exactly `count` bytes.
    /// - Parameter count: How many bytes to read.
    /// - Returns: A parser of the bytes read.
    static func bytes(count: Int) -> ByteParser<[UInt8], E> {
        ByteParser<[UInt8], E> { input in
            guard count >= 0, input.count >= count else {
                return .failure(.unexpectedEnd(needed: count, offset: input.startIndex))
            }
            let taken = Array(input.prefix(count))
            input = input.dropFirst(count)
            return .success(taken)
        }
    }
}

public extension Parser where Input == ByteInput, A == [UInt8] {
    /// Reads every remaining byte (always succeeds, possibly with an empty array).
    static var rest: ByteParser<[UInt8], E> {
        ByteParser<[UInt8], E> { input in
            let all = Array(input)
            input = input.suffix(0)
            return .success(all)
        }
    }
}

public extension Parser where Input == ByteInput, E == BinaryParseError, A == Void {
    /// Succeeds only when the input is exhausted.
    static var end: ByteParser<Void, E> {
        ByteParser<Void, E> { input in
            input.isEmpty ? .success(()) : .failure(.trailingBytes(count: input.count, offset: input.startIndex))
        }
    }

    /// Skips exactly `count` bytes.
    /// - Parameter count: How many bytes to skip.
    /// - Returns: A parser that discards `count` bytes.
    static func skip(_ count: Int) -> ByteParser<Void, E> {
        ByteParser<[UInt8], E>.bytes(count: count).map(ignore)
    }
}

public extension Parser where Input == ByteInput, A == Bool {
    /// `true` when there is no more input. Consumes nothing.
    static var isAtEnd: ByteParser<Bool, E> {
        ByteParser<Bool, E> { input in .success(input.isEmpty) }
    }
}

public extension Parser where Input == ByteInput, A == Int {
    /// The absolute offset of the next unread byte. Consumes nothing.
    static var offset: ByteParser<Int, E> {
        ByteParser<Int, E> { input in .success(input.startIndex) }
    }

    /// The number of unread bytes. Consumes nothing.
    static var remaining: ByteParser<Int, E> {
        ByteParser<Int, E> { input in .success(input.count) }
    }
}

public extension Parser where Input == ByteInput, E == BinaryParseError, A: FixedWidthInteger & UnsignedInteger & Sendable {
    /// Reads a fixed-width unsigned integer in the given byte order.
    /// - Parameter endianness: The byte order on the wire.
    /// - Returns: A parser of the integer.
    static func integer(_ endianness: Endianness) -> ByteParser<A, E> {
        ByteParser<[UInt8], E>.bytes(count: MemoryLayout<A>.size)
            .map { bytes in
                (endianness == .big ? bytes : bytes.reversed()).reduce(A.zero) { ($0 << 8) | A($1) }
            }
    }

    /// Reads an unsigned LEB128-style variable-length integer: 7 bits per byte, least significant
    /// group first, high bit set on every byte but the last (MQTT's "Variable Byte Integer",
    /// protobuf varints, …).
    /// - Parameter maxBytes: The most bytes the encoding may use before it is rejected as malformed.
    /// - Returns: A parser of the integer.
    static func variableLength(maxBytes: Int) -> ByteParser<A, E> {
        ByteParser<A, E> { input in
            let start = input.startIndex
            let groups = input.prefix(maxBytes)
            guard let last = groups.firstIndex(where: { $0 & 0x80 == 0 }) else {
                return .failure(
                    groups.count < maxBytes
                        ? .unexpectedEnd(needed: groups.count + 1, offset: start)
                        : .malformedVariableLength(offset: start)
                )
            }
            let encoded = groups[start...last]
            let value = encoded.reversed().reduce(UInt64.zero) { ($0 << 7) | UInt64($1 & 0x7F) }
            guard let fitting = A(exactly: value) else {
                return .failure(.malformedVariableLength(offset: start))
            }
            input = input[(last + 1)...]
            return .success(fitting)
        }
    }
}

public extension Parser where Input == ByteInput, E == BinaryParseError, A == String {
    /// Reads `count` bytes and decodes them as UTF-8, rejecting invalid sequences.
    /// - Parameter count: The number of bytes the string occupies.
    /// - Returns: A parser of the string.
    static func utf8(count: Int) -> ByteParser<String, E> {
        ByteParser<Int, E>.offset.flatMap { offset in
            ByteParser<[UInt8], E>.bytes(count: count).refine { bytes in
                String(bytes: bytes, encoding: .utf8).map(Result.success)
                    ?? .failure(.invalidUTF8(offset: offset))
            }
        }
    }
}
