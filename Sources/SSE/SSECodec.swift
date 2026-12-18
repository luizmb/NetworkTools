// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// Why a message can't be written.
@Prisms([.prisms])
public enum SSEEncodingError: Error, Sendable, Hashable {
    /// An event type or ID contains a line break, which would end its field early.
    case lineBreak(field: String)
    /// An ID contains NUL, which clients ignore the whole `id:` line for.
    case nulInID
    /// A negative reconnection time.
    case negativeRetry(Int)
}

/// Where a stream decoder is between chunks: the unfinished line, and the event being built.
@Lenses(init: .public)
public struct SSEDecoderState: Sendable, Hashable {
    /// The bytes of a line whose end hasn't arrived yet.
    public var partialLine: [UInt8] = []
    /// The previous chunk ended in CR, so an LF starting the next one belongs to it.
    public var endedInCR: Bool = false
    /// Nothing has been read yet, so a leading byte-order mark is skipped.
    public var atStart: Bool = true
    /// The event block being read.
    public var event: String?
    public var data: [String] = []
    public var id: String?
    /// The last event ID any block set, as a client keeps it for `Last-Event-ID`.
    public var lastEventID: String?
}

/// The Server-Sent Events text format, kept apart from ``SSEMessage``.
public enum SSECodec {
    /// Writes one message: an event as its fields and a blank line, a comment or a `retry:` line.
    public static let encoder: Convert<SSEMessage, String, SSEEncodingError> = SSEWriter.message

    /// Reads a chunk of a stream, in any split: complete messages come out, the rest waits in the
    /// state. Lines may end in CRLF, LF or CR; a UTF-8 byte-order mark at the start is skipped.
    /// - Parameter chunk: The next bytes received.
    /// - Returns: A step from the decoder's state to the messages completed by this chunk.
    public static func feed(_ chunk: [UInt8]) -> Stateful<SSEDecoderState, [SSEMessage]> {
        Stateful { state in SSEReader.feed(chunk, &state) }
    }

    /// Reads a whole stream at once: ``feed(_:)`` from an empty state.
    public static let decoder = Convert<[UInt8], [SSEMessage], Never> { bytes in
        .success(feed(bytes).eval(SSEDecoderState()))
    }
}

// MARK: - Writing

enum SSEWriter {
    typealias Printer<A> = Convert<A, String, SSEEncodingError>

    static let message = Printer<SSEMessage> { message in
        switch message {
        case let .event(value): SSEWriter.event.run(value)
        case let .comment(text): comment.run(text)
        case let .retry(milliseconds): retry.run(milliseconds)
        }
    }

    static let event: Printer<ServerSentEvent> =
        optional(field("event")).contramap(\.event)
        <> optional(identifier).contramap(\.id)
        <> data.contramap(\.data)
        <> line

    static let identifier: Printer<String> = Printer { id in
        id.contains("\0") ? .failure(.nulInID) : field("id").run(id)
    }

    /// Every line of the payload as its own `data:` line; an empty payload is one empty line.
    static let data = Printer<String> { text in
        .success(lines(text).map { "data: \($0)\n" }.joined())
    }

    static let comment = Printer<String> { text in
        .success(lines(text).map { ": \($0)\n" }.joined())
    }

    static let retry = Printer<Int> { milliseconds in
        milliseconds < 0 ? .failure(.negativeRetry(milliseconds)) : .success("retry: \(milliseconds)\n")
    }

    static let line = Printer<ServerSentEvent> { _ in .success("\n") }

    /// A single-line field.
    static func field(_ name: String) -> Printer<String> {
        Printer { value in
            value.contains(where: \.isNewline) ? .failure(.lineBreak(field: name)) : .success("\(name): \(value)\n")
        }
    }

    static func optional<A>(_ printer: Printer<A>) -> Printer<A?> {
        Printer { value in value.map(printer.run) ?? .success("") }
    }

    /// Splits on CRLF, LF or CR, as a reader would.
    static func lines(_ text: String) -> [Substring] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    }
}

// MARK: - Reading

enum SSEReader {
    static let lineFeed: UInt8 = 0x0A
    static let carriageReturn: UInt8 = 0x0D
    static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

    static func feed(_ chunk: [UInt8], _ state: inout SSEDecoderState) -> [SSEMessage] {
        var bytes = chunk[...]
        if state.endedInCR, bytes.first == lineFeed { bytes = bytes.dropFirst() }
        state.endedInCR = false
        var messages: [SSEMessage] = []
        while let end = bytes.firstIndex(where: { $0 == lineFeed || $0 == carriageReturn }) {
            let line = state.partialLine + bytes[..<end]
            state.partialLine = []
            let terminator = bytes[end]
            bytes = bytes[(end + 1)...]
            if terminator == carriageReturn {
                if bytes.first == lineFeed { bytes = bytes.dropFirst() } else if bytes.isEmpty { state.endedInCR = true }
            }
            messages += process(withoutByteOrderMark(line, &state), &state)
        }
        state.partialLine += bytes
        return messages
    }

    static func withoutByteOrderMark(_ line: [UInt8], _ state: inout SSEDecoderState) -> [UInt8] {
        defer { state.atStart = false }
        return state.atStart && line.starts(with: byteOrderMark) ? Array(line.dropFirst(byteOrderMark.count)) : line
    }

    /// One line, by the processing model of §9.2.6.
    static func process(_ bytes: [UInt8], _ state: inout SSEDecoderState) -> [SSEMessage] {
        // The spec decodes UTF-8 with replacement characters, which is exactly what this does.
        // swiftlint:disable:next optional_data_string_conversion
        let line = String(decoding: bytes, as: UTF8.self)
        if line.isEmpty { return dispatch(&state) }
        if line.first == ":" { return [.comment(value(line.dropFirst()))] }
        let (name, fieldValue) = line.firstIndex(of: ":").map { (String(line[..<$0]), value(line[line.index(after: $0)...])) }
            ?? (line, "")
        switch name {
        case "event": state.event = fieldValue
        case "data": state.data.append(fieldValue)
        case "id" where !fieldValue.contains("\0"): state.id = fieldValue
        case "retry" where !fieldValue.isEmpty && fieldValue.allSatisfy(\.isASCIIDigit):
            return Int(fieldValue).map { [.retry(milliseconds: $0)] } ?? []
        default: break
        }
        return []
    }

    /// A field's value: after the colon, less one leading space.
    static func value(_ text: Substring) -> String {
        String(text.first == " " ? text.dropFirst() : text)
    }

    /// The blank line: an event when the block had data, and the block is cleared either way.
    static func dispatch(_ state: inout SSEDecoderState) -> [SSEMessage] {
        defer {
            state.event = nil
            state.data = []
            state.id = nil
        }
        if let id = state.id { state.lastEventID = id }
        return state.data.isEmpty
            ? []
            : [.event(ServerSentEvent(event: state.event, data: state.data.joined(separator: "\n"), id: state.id))]
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
