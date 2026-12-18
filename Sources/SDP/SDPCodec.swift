// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// Why text is not an SDP session description. Lines are numbered from 1.
public enum SDPDecodingError: Error, Sendable, Hashable {
    /// The line isn't `<type>=<value>` with a single lowercase letter for the type.
    case malformedLine(line: Int)
    /// A required line was not where the description needed it; `line` is the line found instead.
    case missing(type: Character, line: Int)
    /// The description ended where it needed a line of `type`.
    case unexpectedEnd(missing: Character)
    /// A known line's value doesn't follow its syntax.
    case invalidValue(type: Character, line: Int)
    /// Lines were left over after the last media section could have ended.
    case unexpectedLine(type: Character, line: Int)
}

/// The SDP text format (RFC 4566), kept apart from the ``SessionDescription`` model.
public enum SDPCodec {
    /// Decodes a description. Lines may end in CRLF or a bare LF; empty lines are skipped.
    public static let decoder: Convert<String, SessionDescription, SDPDecodingError> =
        Convert(SDPWire.lines) >>> Convert { lines in SDPWire.session.rawValue.runStateful(lines[...]).0 }

    /// Encodes a description, each line ending in CRLF, in the order the model holds them.
    public static let encoder: Convert<SessionDescription, String, Never> = SDPWriter.session
}

/// One `<type>=<value>` line and where it was.
struct SDPLine: Sendable {
    let number: Int
    let type: Character
    let value: String
}

/// A parser over the description's lines: the same state-and-failure monad as `ByteParser`.
typealias SDPParser<A> = StatefulTResult<ArraySlice<SDPLine>, SDPDecodingError, A>

enum SDPWire {
    static func lines(_ text: String) -> Result<[SDPLine], SDPDecodingError> {
        // Swift reads CRLF as one `Character`, a newline like LF.
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .enumerated()
            .map { (number: $0.offset + 1, text: $0.element) }
            .filter { !$0.text.isEmpty }
            .reduce(Result<[SDPLine], SDPDecodingError>.success([])) { result, raw in
                result.flatMap { lines in line(raw.text, number: raw.number).map { lines + [$0] } }
            }
    }

    static func line(_ text: Substring, number: Int) -> Result<SDPLine, SDPDecodingError> {
        guard let type = text.first, type.isLowercase, type.isASCII, text.dropFirst().first == "=" else {
            return .failure(.malformedLine(line: number))
        }
        return .success(SDPLine(number: number, type: type, value: String(text.dropFirst(2))))
    }

    // MARK: Line primitives

    /// The next line, which must be of `type`.
    static func required(_ type: Character) -> SDPParser<SDPLine> {
        SDPParser<SDPLine>(Stateful { input in
            guard let next = input.first else { return .failure(.unexpectedEnd(missing: type)) }
            guard next.type == type else { return .failure(.missing(type: type, line: next.number)) }
            input = input.dropFirst()
            return .success(next)
        })
    }

    /// Every next line `predicate` accepts, each parsed with `parser`.
    static func many<A: Sendable>(while predicate: @escaping @Sendable (SDPLine) -> Bool, _ parser: SDPParser<A>) -> SDPParser<[A]> {
        SDPParser<[A]>(Stateful { input in
            var values: [A] = []
            while let next = input.first, predicate(next) {
                switch parser.rawValue.run(&input) {
                case let .success(value): values.append(value)
                case let .failure(error): return .failure(error)
                }
            }
            return .success(values)
        })
    }

    /// Succeeds when every line has been read.
    static let end = SDPParser<Void>(Stateful { input in
        input.first.map { .failure(.unexpectedLine(type: $0.type, line: $0.number)) } ?? .success(())
    })

    /// The next line, read with a value parser.
    static func value<A: Sendable>(_ type: Character, _ read: @escaping @Sendable (String) -> A?) -> SDPParser<A> {
        SDPParser<A>(Stateful { input in
            required(type).rawValue.run(&input).flatMap { line in
                read(line.value).map(Result.success) ?? .failure(.invalidValue(type: type, line: line.number))
            }
        })
    }

    // MARK: Sections

    static let session: SDPParser<SessionDescription> = (
        curry(SessionDescription.init)
            <£> value("v") { $0 == "0" ? 0 : nil }
            <*> value("o", origin)
            <*> value("s") { $0 }
            <*> many(while: { $0.type != "m" }, field)
            <*> many(while: { $0.type == "m" }, mediaSection)
    ) <* end

    static let mediaSection: SDPParser<SDPMedia> =
        curry(media) <£> value("m", mediaLine) <*> many(while: { $0.type != "m" }, field)

    static let field = SDPParser<SDPField>(Stateful { input in
        guard let next = input.first else { return .failure(.unexpectedEnd(missing: "a")) }
        input = input.dropFirst()
        return fieldValue(next.type, next.value).map(Result.success) ?? .failure(.invalidValue(type: next.type, line: next.number))
    })

    // MARK: Values

    static func fieldValue(_ type: Character, _ value: String) -> SDPField? {
        switch type {
        case "i": .information(value)
        case "u": .uri(value)
        case "e": .email(value)
        case "p": .phone(value)
        case "c": connection(value).map(SDPField.connection)
        case "b": bandwidth(value).map(SDPField.bandwidth)
        case "t": timing(value).map(SDPField.timing)
        case "r": .repeatTimes(value)
        case "z": .zones(value)
        case "k": .key(value)
        case "a": .attribute(attribute(value))
        default: .other(type: type, value: value)
        }
    }

    static func words(_ value: String) -> [String] {
        value.split(separator: " ").map(String.init)
    }

    static func origin(_ value: String) -> SDPOrigin? {
        let parts = words(value)
        guard parts.count == 6 else { return nil }
        return SDPOrigin(
            username: parts[0],
            sessionID: parts[1],
            sessionVersion: parts[2],
            networkType: parts[3],
            addressType: parts[4],
            address: parts[5]
        )
    }

    struct MediaLine: Sendable {
        let media: String
        let port: UInt16
        let portCount: Int?
        let transport: String
        let formats: [String]
    }

    static func mediaLine(_ value: String) -> MediaLine? {
        let parts = words(value)
        guard parts.count >= 3 else { return nil }
        let port = parts[1].split(separator: "/", maxSplits: 1).map(String.init)
        guard let number = UInt16(port[0]) else { return nil }
        let count = port.count == 2 ? Int(port[1]) : nil
        guard port.count == 1 || count != nil else { return nil }
        return MediaLine(media: parts[0], port: number, portCount: count, transport: parts[2], formats: Array(parts.dropFirst(3)))
    }

    static func media(_ line: MediaLine, fields: [SDPField]) -> SDPMedia {
        SDPMedia(
            media: line.media,
            port: line.port,
            portCount: line.portCount,
            transport: line.transport,
            formats: line.formats,
            fields: fields
        )
    }

    static func connection(_ value: String) -> SDPConnection? {
        let parts = words(value)
        guard parts.count == 3 else { return nil }
        return SDPConnection(networkType: parts[0], addressType: parts[1], address: parts[2])
    }

    static func bandwidth(_ value: String) -> SDPBandwidth? {
        let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, let limit = UInt64(parts[1]) else { return nil }
        return SDPBandwidth(type: parts[0], value: limit)
    }

    static func timing(_ value: String) -> SDPTiming? {
        let parts = words(value).compactMap(UInt64.init)
        guard parts.count == 2, words(value).count == 2 else { return nil }
        return SDPTiming(start: parts[0], stop: parts[1])
    }

    static func attribute(_ value: String) -> SDPAttribute {
        let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return SDPAttribute(name: parts[0], value: parts.count == 2 ? parts[1] : nil)
    }
}

/// The lines a description encodes to.
/// The SDP writer, as `Convert`s into `String` composed with `<>` and `contramap`.
enum SDPWriter {
    typealias Printer<A> = Convert<A, String, Never>

    static let session: Printer<SessionDescription> =
        line("v").contramap { String($0.version) }
            <> line("o").contramap { origin($0.origin) }
            <> line("s").contramap(\.name)
            <> many(field).contramap(\.fields)
            <> many(section).contramap(\.media)

    static let section: Printer<SDPMedia> = line("m").contramap(mediaLine) <> many(field).contramap(\.fields)

    static let field = Printer<SDPField> { field in
        let (type, value) = typeAndValue(field)
        return line(type).run(value)
    }

    /// One `type=value` line, CRLF-terminated.
    static func line(_ type: Character) -> Printer<String> {
        Printer<String> { .success("\(type)=\($0)\r\n") }
    }

    /// Every element with `printer`, in order.
    static func many<A>(_ printer: Printer<A>) -> Printer<[A]> {
        Printer<[A]> { values in .success(values.map { printer.run($0).get() }.joined()) }
    }

    static func origin(_ origin: SDPOrigin) -> String {
        [origin.username, origin.sessionID, origin.sessionVersion, origin.networkType, origin.addressType, origin.address]
            .joined(separator: " ")
    }

    static func mediaLine(_ media: SDPMedia) -> String {
        ([media.media, media.portCount.map { "\(media.port)/\($0)" } ?? String(media.port), media.transport] + media.formats)
            .joined(separator: " ")
    }

    static func typeAndValue(_ field: SDPField) -> (Character, String) {
        switch field {
        case let .information(value): ("i", value)
        case let .uri(value): ("u", value)
        case let .email(value): ("e", value)
        case let .phone(value): ("p", value)
        case let .connection(value): ("c", "\(value.networkType) \(value.addressType) \(value.address)")
        case let .bandwidth(value): ("b", "\(value.type):\(value.value)")
        case let .timing(value): ("t", "\(value.start) \(value.stop)")
        case let .repeatTimes(value): ("r", value)
        case let .zones(value): ("z", value)
        case let .key(value): ("k", value)
        case let .attribute(value): ("a", value.value.map { "\(value.name):\($0)" } ?? value.name)
        case let .other(type, value): (type, value)
        }
    }
}
