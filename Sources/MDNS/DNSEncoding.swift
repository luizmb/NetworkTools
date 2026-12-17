// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// Why a ``DNSMessage`` could not be encoded.
public enum DNSEncodingError: Error, Sendable, Hashable {
    /// A byte-level failure (a section or RDATA too long for its 16-bit length).
    case binary(BinaryEncodeError)
    /// A label is empty or longer than 63 bytes.
    case invalidLabel(String)
    /// A name is longer than 255 bytes on the wire.
    case nameTooLong(DNSName)
    /// A TXT string is longer than 255 bytes.
    case characterStringTooLong(Int)
}

/// An encoder of DNS wire data. Names are written uncompressed.
public typealias DNSEncoder<A> = ByteEncoder<A, DNSEncodingError>

public extension DNSMessage {
    /// Encodes the message (names uncompressed).
    /// - Returns: The bytes, or why the message cannot be encoded.
    func encode() -> Result<[UInt8], DNSEncodingError> {
        Self.encoder.run(self)
    }

    /// The encoder as a composable `Convert` (``DNSWriter/message``).
    static var encoder: DNSEncoder<DNSMessage> { DNSWriter.message }
}

/// The DNS wire-format encoders.
public enum DNSWriter {
    static let uint16: DNSEncoder<UInt16> = .integer(.big)
    static let uint32: DNSEncoder<UInt32> = .integer(.big)
    static let count: DNSEncoder<Int> = ByteEncoders.length(UInt16.self, .big).mapError(DNSEncodingError.binary)
    /// A record type through its wire code (``DNSRecordType/iso``).
    static let recordType: DNSEncoder<DNSRecordType> = uint16.contramap(DNSRecordType.iso.get)
    /// A class word through ``DNSClassField/iso``.
    static let classField: DNSEncoder<DNSClassField> = uint16.contramap(DNSClassField.iso.reverseGet)

    /// A whole message.
    public static let message: DNSEncoder<DNSMessage> =
        uint16.contramap(\.id)
        <> uint16.contramap(\.flags)
        <> count.contramap(\.questions.count)
        <> count.contramap(\.answers.count)
        <> count.contramap(\.authorities.count)
        <> count.contramap(\.additionals.count)
        <> ByteEncoders.many(question).contramap(\.questions)
        <> ByteEncoders.many(record).contramap(\.answers)
        <> ByteEncoders.many(record).contramap(\.authorities)
        <> ByteEncoders.many(record).contramap(\.additionals)

    /// A question-section entry.
    public static let question: DNSEncoder<DNSQuestion> =
        name.contramap(\.name)
        <> recordType.contramap(\.type)
        <> classField.contramap { DNSClassField(flag: $0.unicastResponse, recordClass: $0.recordClass) }

    /// A resource record.
    public static let record: DNSEncoder<DNSResourceRecord> =
        name.contramap(\.name)
        <> recordType.contramap(\.type)
        <> classField.contramap { DNSClassField(flag: $0.cacheFlush, recordClass: $0.recordClass) }
        <> uint32.contramap(\.ttl)
        <> ByteEncoders.prefixed(by: count, recordData).contramap(\.data)

    /// Record data.
    public static let recordData = DNSEncoder<DNSRecordData> { data in
        switch data {
        case let .a(bytes),
             let .aaaa(bytes),
             let .other(bytes):
            .success(bytes)
        case let .ptr(target):
            name.run(target)
        case let .srv(location):
            serviceLocation.run(location)
        case let .txt(strings):
            ByteEncoders.many(characterString).run(strings)
        }
    }

    static let serviceLocation: DNSEncoder<DNSServiceLocation> =
        uint16.contramap(\.priority)
        <> uint16.contramap(\.weight)
        <> uint16.contramap(\.port)
        <> name.contramap(\.target)

    static let characterString = DNSEncoder<[UInt8]> { bytes in
        UInt8(exactly: bytes.count).map { .success([$0] + bytes) } ?? .failure(.characterStringTooLong(bytes.count))
    }

    static let label = DNSEncoder<String> { label in
        let bytes = Array(label.utf8)
        return (1...63).contains(bytes.count) ? .success([UInt8(bytes.count)] + bytes) : .failure(.invalidLabel(label))
    }

    /// An uncompressed name.
    public static let name = DNSEncoder<DNSName> { name in
        ByteEncoders.many(label).run(name.labels).flatMap { bytes in
            bytes.count + 1 <= 255 ? .success(bytes + [0]) : .failure(.nameTooLong(name))
        }
    }
}
