// SPDX-License-Identifier: Apache-2.0

import Core
import Foundation
import FP
import FPMacros

/// Why bytes could not be decoded into a ``DNSMessage``.
@Prisms([.prisms])
public enum DNSDecodingError: Error, Sendable, Hashable {
    /// A byte-level failure (truncated field, …).
    case binary(BinaryParseError)
    /// A compression pointer at `offset` does not point strictly backwards into the message.
    case invalidPointer(offset: Int)
    /// The label length byte at `offset` uses the reserved `01` or `10` prefix.
    case reservedLabelType(offset: Int)
    /// The label at `offset` is not valid UTF-8.
    case invalidLabel(offset: Int)
    /// The name starting at `offset` is longer than 255 bytes.
    case nameTooLong(offset: Int)
}

/// A parser of DNS wire data.
public typealias DNSParser<A> = ByteParser<A, DNSDecodingError>

/// The DNS wire-format parsers. Names may be compressed, so every parser that can meet a name
/// takes the whole message it reads from.
public enum DNSWire {
    static let errors = DNSDecodingError.prism.binary
    static let uint8: DNSParser<UInt8> = BinaryParser<UInt8>.byte.embed(errors)
    static let uint16: DNSParser<UInt16> = BinaryParser<UInt16>.integer(.big).embed(errors)
    static let uint32: DNSParser<UInt32> = BinaryParser<UInt32>.integer(.big).embed(errors)
    static func bytes(_ count: Int) -> DNSParser<[UInt8]> { BinaryParser<[UInt8]>.bytes(count: count).embed(errors) }

    /// A record type through its wire code (``DNSCodec/recordType``).
    static let recordType: DNSParser<DNSRecordType> = uint16.map(DNSCodec.recordType.reverseGet)
    /// A class word through ``DNSCodec/classField``.
    static let classField: DNSParser<DNSClassField> = uint16.map(DNSCodec.classField.get)

    /// The fixed 12-byte header, applicatively: six independent 16-bit words.
    static let header: DNSParser<DNSHeader> =
        DNSParser.pure(curry(DNSHeader.init)) <*> uint16 <*> uint16 <*> uint16 <*> uint16 <*> uint16 <*> uint16

    /// A whole message: the header, then the four sections whose sizes it gives.
    /// - Parameter message: The message's bytes (for name decompression).
    /// - Returns: The message parser.
    public static func message(_ message: [UInt8]) -> DNSParser<DNSMessage> {
        let records = { @Sendable (count: UInt16) in ByteParsers.count(Int(count), record(in: message)) }
        return header >>- { header in
            DNSParser.pure(curry(DNSMessage.init)(header.id)(header.flags))
                <*> ByteParsers.count(Int(header.questionCount), question(in: message))
                <*> records(header.answerCount)
                <*> records(header.authorityCount)
                <*> records(header.additionalCount)
        }
    }

    /// A question-section entry: name, type and class word, applicatively.
    /// - Parameter message: The message's bytes.
    /// - Returns: The question parser.
    public static func question(in message: [UInt8]) -> DNSParser<DNSQuestion> {
        DNSParser.pure(curry(question)) <*> name(in: message) <*> recordType <*> classField
    }

    /// A resource record: the fixed fields applicatively, then the RDATA region, whose parser
    /// depends on the type.
    /// - Parameter message: The message's bytes.
    /// - Returns: The record parser.
    public static func record(in message: [UInt8]) -> DNSParser<DNSResourceRecord> {
        let fixed = DNSParser.pure(curry(RecordHeader.init)) <*> name(in: message) <*> recordType <*> classField <*> uint32
        return fixed >>- { header in
            uint16 >>- { length in
                ByteParsers.isolate(Int(length), recordData(header.type, in: message), errors: errors).map(header.record)
            }
        }
    }

    /// Record data, given the record's type, over an isolated RDATA region.
    /// - Parameters:
    ///   - type: The record type.
    ///   - message: The message's bytes.
    /// - Returns: The data parser; malformed data of a known type falls back to raw bytes.
    static func recordData(_ type: DNSRecordType, in message: [UInt8]) -> DNSParser<DNSRecordData> {
        let raw: DNSParser<DNSRecordData> = DNSParser<[UInt8]>.rest.map(DNSRecordData.other)
        let modelled: DNSParser<DNSRecordData>? = switch type {
        case .a: bytes(4).map(DNSRecordData.a)
        case .aaaa: bytes(16).map(DNSRecordData.aaaa)
        case .ptr: name(in: message).map(DNSRecordData.ptr)
        case .srv: serviceLocation(in: message).map(DNSRecordData.srv)
        case .txt: ByteParsers.manyUntilEnd(uint8 >>- { bytes(Int($0)) }, errors: errors).map(DNSRecordData.txt)
        default: nil
        }
        return modelled.map { ($0 <* BinaryParser<Void>.end.embed(errors)) <|> raw } ?? raw
    }

    static func serviceLocation(in message: [UInt8]) -> DNSParser<DNSServiceLocation> {
        DNSParser.pure(curry(DNSServiceLocation.init)) <*> uint16 <*> uint16 <*> uint16 <*> name(in: message)
    }

    /// A question from its name, type and class word.
    static func question(name: DNSName, type: DNSRecordType, field: DNSClassField) -> DNSQuestion {
        DNSQuestion(name: name, type: type, unicastResponse: field.flag, recordClass: field.recordClass)
    }

    /// A possibly compressed name at the current position.
    /// - Parameter message: The message's bytes, which compression pointers index into.
    /// - Returns: The name parser; it consumes only the name's bytes at this position.
    public static func name(in message: [UInt8]) -> DNSParser<DNSName> {
        DNSParser<Int>.offset >>- { offset in
            DNSParser<(labels: [String], end: Int)>.from(readName(message, at: offset)) >>- { read in
                BinaryParser<Void>.skip(read.end - offset).embed(errors).map(const(DNSName(labels: read.labels)))
            }
        }
    }

    /// Reads the name starting at `offset`, following compression pointers.
    ///
    /// Each pointer must point strictly before the start of the segment it sits in, so every jump
    /// moves backwards and a malicious loop cannot run forever.
    /// - Parameters:
    ///   - message: The whole message.
    ///   - offset: Where the name starts.
    /// - Returns: The labels and the offset just after the name's bytes at `offset`.
    public static func readName(_ message: [UInt8], at offset: Int) -> Result<(labels: [String], end: Int), DNSDecodingError> {
        segment(message, at: offset, limit: offset).flatMap { read in
            read.labels.reduce(1) { $0 + $1.utf8.count + 1 } <= 255
                ? .success(read)
                : .failure(.nameTooLong(offset: offset))
        }
    }

    private static func segment(_ message: [UInt8], at offset: Int, limit: Int) -> Result<(labels: [String], end: Int), DNSDecodingError> {
        guard offset < message.count else { return .failure(.binary(.unexpectedEnd(needed: 1, offset: offset))) }
        let length = message[offset]
        switch length & 0xC0 {
        case 0x00 where length == 0:
            return .success((labels: [], end: offset + 1))
        case 0x00:
            let start = offset + 1
            let end = start + Int(length)
            guard end <= message.count else { return .failure(.binary(.unexpectedEnd(needed: Int(length), offset: start))) }
            guard let label = String(bytes: message[start..<end], encoding: .utf8) else { return .failure(.invalidLabel(offset: offset)) }
            return segment(message, at: end, limit: limit).map { rest in (labels: [label] + rest.labels, end: rest.end) }
        case 0xC0:
            guard offset + 1 < message.count else { return .failure(.binary(.unexpectedEnd(needed: 2, offset: offset))) }
            let target = Int(length & 0x3F) << 8 | Int(message[offset + 1])
            guard target < limit else { return .failure(.invalidPointer(offset: offset)) }
            return segment(message, at: target, limit: target).map { pointed in (labels: pointed.labels, end: offset + 2) }
        default:
            return .failure(.reservedLabelType(offset: offset))
        }
    }
}

/// The fixed DNS header (RFC 1035 §4.1.1).
struct DNSHeader: Sendable {
    let id: UInt16
    let flags: UInt16
    let questionCount: UInt16
    let answerCount: UInt16
    let authorityCount: UInt16
    let additionalCount: UInt16
}

/// A record's fixed fields, before its RDATA.
struct RecordHeader: Sendable {
    let name: DNSName
    let type: DNSRecordType
    let field: DNSClassField
    let ttl: UInt32

    /// Completes the record with its data.
    func record(_ data: DNSRecordData) -> DNSResourceRecord {
        DNSResourceRecord(name: name, type: type, cacheFlush: field.flag, recordClass: field.recordClass, ttl: ttl, data: data)
    }
}
