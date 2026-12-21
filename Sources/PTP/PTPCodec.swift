// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// Why bytes aren't a PTP message, or a message can't be written.
@Prisms([.prisms])
public enum PTPCodecError: Error, Sendable, Hashable {
    /// The bytes ran out or held a value PTP doesn't allow (a version other than 2, a length
    /// shorter than the header), or a value doesn't fit its field (a 4-bit field above 15, seconds
    /// beyond 48 bits, nanoseconds of a second or more, a message or TLV longer than 65,535 bytes).
    /// The error names what was expected and where.
    case malformed(ParseError<Int>)

    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .malformed(error):
            hasher.combine(error.position)
            hasher.combine(error.expected)
        }
    }
}

/// A partial iso's refusal: `map(_:expecting:)` turns it into a `ParseError` naming what was expected.
struct Refused: Error {}

/// The PTP (IEEE 1588-2008, version 2) wire format, kept apart from the ``PTPMessage`` model.
public enum PTPCodec {
    /// The format in both directions, from one description. The message type in the first byte
    /// chooses the body; the length covers the whole message, so printing measures the header's
    /// remainder, the body and the suffix before writing it.
    public static let codec: BinaryCodec<PTPMessage> = PTPWire.typeNibbles.at(\PTPMessage.typeNibbles).flatMap { lead in
        PTPWire.minorVersion.at(\PTPMessage.header.minorVersion).flatMap { minor in
            PTPWire.framedContents[Int(lead.low)].map { PTPWire.withLead($0, transportSpecific: lead.high, minorVersion: minor) }
        }
    }

    /// Decodes one message: the whole UDP payload of a datagram on port 319 or 320. Bytes after the
    /// header's message length are ignored.
    public static let decoder = Convert<[UInt8], PTPMessage, PTPCodecError> { bytes in
        codec.parse(bytes[...]).result.mapError(PTPCodecError.malformed)
    }

    /// Encodes one message; the header's length and control field come from the body.
    public static let encoder = ByteEncoder<PTPMessage, PTPCodecError> { message in
        codec.print(message).map(Array.init).mapError(PTPCodecError.malformed)
    }

    /// The TLVs in a message's ``PTPMessage/suffix``, in both directions.
    public static let tlvCodec: BinaryCodec<[PTPTLV]> = PTPWire.tlv.many()

    /// Reads the TLVs in a message's ``PTPMessage/suffix``.
    public static let tlvs = Convert<[UInt8], [PTPTLV], PTPCodecError> { bytes in
        tlvCodec.parseAll(bytes[...]).mapError(PTPCodecError.malformed)
    }

    /// Writes TLVs, to put in a message's ``PTPMessage/suffix``.
    public static let tlvEncoder = ByteEncoder<[PTPTLV], PTPCodecError> { tlvs in
        tlvCodec.print(tlvs).map(Array.init).mapError(PTPCodecError.malformed)
    }
}

/// A type-length-value extension after a message's body (IEEE 1588 §14).
@Lenses(init: .public)
public struct PTPTLV: Sendable, Hashable {
    /// The TLV type (`0x0003` organization extension, `0x0008` path trace, …).
    public let type: UInt16
    /// The value; at most 65,535 bytes.
    public let value: [UInt8]
}

/// The two 4-bit halves of a byte.
struct Nibbles: Sendable, Hashable {
    let high: UInt8
    let low: UInt8
}

extension PTPMessage {
    /// The first byte's halves: the transport-specific field and the body's message type.
    var typeNibbles: Nibbles { Nibbles(high: header.transportSpecific, low: body.messageType) }
}

/// The codecs behind ``PTPCodec``, one per wire structure.
enum PTPWire {
    typealias Field<Whole: Sendable, A: Sendable> = Biparser<ByteInput, ParseError<Int>, Whole, A>

    static let uint8 = BinaryCodec<UInt8>.byte
    static let uint16 = BinaryCodec<UInt16>.integer(.big)
    static let uint32 = BinaryCodec<UInt32>.integer(.big)
    static let uint64 = BinaryCodec<UInt64>.integer(.big)

    static func iso<A: Sendable, B: Sendable>(
        _ apply: @escaping @Sendable (A) -> B,
        _ unapply: @escaping @Sendable (B) -> A?
    ) -> PartialIso<A, B, Refused> {
        PartialIso(apply: { .success(apply($0)) }, unapply: { unapply($0).map(Result.success) ?? .failure(Refused()) })
    }

    /// A byte as its two halves; a half above 15 can't be written.
    static let nibbles: BinaryCodec<Nibbles> = uint8.map(
        iso({ Nibbles(high: $0 >> 4, low: $0 & 0x0F) }, { $0.high > 0x0F || $0.low > 0x0F ? nil : $0.high << 4 | $0.low }),
        expecting: "two 4-bit fields"
    )

    static let typeNibbles = nibbles

    /// The second byte: the minor version, and `versionPTP`, which must be 2.
    static let minorVersion: BinaryCodec<UInt8> = nibbles.map(
        PartialIso<Nibbles, UInt8, Refused>(
            apply: { $0.low == PTPMessage.version ? .success($0.high) : .failure(Refused()) },
            unapply: { .success(Nibbles(high: $0, low: PTPMessage.version)) }
        ),
        expecting: "PTP version 2"
    )

    /// The message length: the whole message, so 4 more than what follows it.
    static let messageLength: BinaryCodec<Int> = uint16.map(
        PartialIso<UInt16, Int, Refused>(
            apply: { Int($0) >= PTPMessage.headerLength ? .success(Int($0) - 4) : .failure(Refused()) },
            unapply: { UInt16(exactly: $0 + 4).map(Result.success) ?? .failure(Refused()) }
        ),
        expecting: "a message length from \(PTPMessage.headerLength) to 65,535"
    )

    /// A 10-byte timestamp: 48 bits of seconds, 32 of nanoseconds.
    static let timestamp: BinaryCodec<PTPTimestamp> = uint16.zip(uint32).zip(uint32).map(
        PartialIso(apply: timestampFromFields, unapply: timestampFields),
        expecting: "a timestamp of at most 48-bit seconds and nanoseconds below 1,000,000,000"
    )

    typealias TimestampFields = ((UInt16, UInt32), UInt32)

    @Sendable
    static func timestampFromFields(_ fields: TimestampFields) -> Result<PTPTimestamp, Refused> {
        .success(PTPTimestamp(seconds: UInt64(fields.0.0) << 32 | UInt64(fields.0.1), nanoseconds: fields.1))
    }

    @Sendable
    static func timestampFields(_ time: PTPTimestamp) -> Result<TimestampFields, Refused> {
        time.seconds > PTPTimestamp.maximumSeconds || time.nanoseconds >= 1_000_000_000
            ? .failure(Refused())
            : .success(((UInt16(truncatingIfNeeded: time.seconds >> 32), UInt32(truncatingIfNeeded: time.seconds)), time.nanoseconds))
    }

    /// A 10-byte port identity.
    static let portIdentity: BinaryCodec<PTPPortIdentity> = Field.pure(curry(PTPPortIdentity.init))
        .apply(uint64.at(\PTPPortIdentity.clockIdentity))
        .apply(uint16.at(\PTPPortIdentity.portNumber))

    /// A 4-byte clock quality.
    static let clockQuality: BinaryCodec<PTPClockQuality> = Field.pure(curry(PTPClockQuality.init))
        .apply(uint8.at(\PTPClockQuality.clockClass))
        .apply(uint8.at(\PTPClockQuality.clockAccuracy))
        .apply(uint16.at(\PTPClockQuality.offsetScaledLogVariance))

    /// For each message type (the index), the message length and everything it covers: built
    /// once, since the type is all they depend on.
    static let framedContents: [BinaryCodec<PTPMessage>] = (0 ... 0x0F).map { type in
        contents(messageType: UInt8(type)).lengthPrefixed(by: messageLength)
    }

    /// The message with the two header fields the first two bytes carry.
    static func withLead(_ message: PTPMessage, transportSpecific: UInt8, minorVersion: UInt8) -> PTPMessage {
        PTPMessage.lens.header.over { $0.with(transportSpecific: transportSpecific).with(minorVersion: minorVersion) }(message)
    }

    /// The header after its first four bytes, then the body, then the suffix: everything the
    /// message length covers past the length itself. The header's first two fields come from the
    /// first two bytes, outside this codec (``withLead(_:transportSpecific:minorVersion:)``).
    static func contents(messageType: UInt8) -> BinaryCodec<PTPMessage> {
        Field.pure(curry(PTPMessage.init))
            .apply(header)
            .apply(body(messageType).at(\PTPMessage.body))
            .apply(BinaryCodec<[UInt8]>.remaining.at(\PTPMessage.suffix))
    }

    /// Bytes 4 to 33 of the header. The control field is read and ignored, and written from the body.
    static let header: Field<PTPMessage, PTPHeader> = {
        let header: @Sendable (UInt8, UInt16, Int64, PTPPortIdentity, UInt16, UInt8, Int8)
            -> PTPHeader = { domain, flags, correction, source, sequence, _, log in
                PTPHeader(
                    transportSpecific: 0,
                    minorVersion: 0,
                    domain: domain,
                    flags: PTPFlags(rawValue: flags),
                    correction: correction,
                    sourcePortIdentity: source,
                    sequenceID: sequence,
                    logMessageInterval: log
                )
            }
        return Field.pure(curry(header))
            .apply(uint8.seqLeft(.reserved(1)).at(\PTPMessage.header.domain))
            .apply(uint16.at(\PTPMessage.header.flags.rawValue))
            .apply(BinaryCodec<Int64>.integer(.big).seqLeft(.reserved(4)).at(\PTPMessage.header.correction))
            .apply(portIdentity.at(\PTPMessage.header.sourcePortIdentity))
            .apply(uint16.at(\PTPMessage.header.sequenceID))
            .apply(uint8.at(\PTPMessage.body.controlField))
            .apply(BinaryCodec<Int8>.integer(.big).at(\PTPMessage.header.logMessageInterval))
    }()

    /// The body of a message of this type.
    static func body(_ type: UInt8) -> BinaryCodec<PTPBody> {
        let prism = PTPBody.prism
        return switch type {
        case PTPMessageType.sync: timestamp.map(bodyCase(prism.sync))
        case PTPMessageType.delayRequest: timestamp.map(bodyCase(prism.delayRequest))
        case PTPMessageType.peerDelayRequest: timestamp.seqLeft(.reserved(10)).map(bodyCase(prism.peerDelayRequest))
        case PTPMessageType.followUp: timestamp.map(bodyCase(prism.followUp))
        case PTPMessageType.peerDelayResponse: timestampAndPort.map(bodyCase(prism.peerDelayResponse))
        case PTPMessageType.delayResponse: timestampAndPort.map(bodyCase(prism.delayResponse))
        case PTPMessageType.peerDelayResponseFollowUp: timestampAndPort.map(bodyCase(prism.peerDelayResponseFollowUp))
        case PTPMessageType.announce: announce.map(bodyCase(prism.announce))
        case PTPMessageType.signaling: portIdentity.map(bodyCase(prism.signaling))
        default: BinaryCodec<[UInt8]>.remaining.map(otherBody(type))
        }
    }

    /// A body case as a partial iso: the case's values ↔ the body. Printing a body of another case
    /// can't happen here, since the body chose the message type that chose this codec.
    static func bodyCase<A>(_ prism: Prism<PTPBody, A>) -> PartialIso<A, PTPBody, ParseError<Int>> {
        prism.partial { _ in ParseError(expected: ["a body of the message's type"]) }
    }

    static func otherBody(_ type: UInt8) -> PartialIso<[UInt8], PTPBody, ParseError<Int>> {
        PartialIso(
            apply: { .success(.other(messageType: type, body: $0)) },
            unapply: { body in
                PTPBody.prism.other.preview(body).map { .success($0.1) } ?? .failure(ParseError(expected: ["another body"]))
            }
        )
    }

    static let timestampAndPort: BinaryCodec<(PTPTimestamp, PTPPortIdentity)> = timestamp.zip(portIdentity)

    /// An Announce body (IEEE 1588 §13.5).
    static let announce: BinaryCodec<PTPAnnounce> = Field.pure(curry(AnnouncedClock.announce))
        .apply(timestamp.at(\PTPAnnounce.originTimestamp))
        .apply(BinaryCodec<Int16>.integer(.big).seqLeft(.reserved(1)).at(\PTPAnnounce.currentUTCOffset))
        .apply(announcedClock.at(\PTPAnnounce.announcedClock))
        .apply(uint16.at(\PTPAnnounce.stepsRemoved))
        .apply(uint8.at(\PTPAnnounce.timeSource))

    static let announcedClock: BinaryCodec<AnnouncedClock> = Field.pure(curry(AnnouncedClock.init))
        .apply(uint8.at(\AnnouncedClock.priority1))
        .apply(clockQuality.at(\AnnouncedClock.quality))
        .apply(uint8.at(\AnnouncedClock.priority2))
        .apply(uint64.at(\AnnouncedClock.identity))

    /// One TLV: its type, then its value prefixed by a 16-bit length.
    static let tlv: BinaryCodec<PTPTLV> = Field.pure(curry(PTPTLV.init))
        .apply(uint16.at(\PTPTLV.type))
        .apply(BinaryCodec<[UInt8]>.remaining.lengthPrefixed(by: uint16).at(\PTPTLV.value))
}

/// The grandmaster fields in the middle of an Announce.
struct AnnouncedClock: Sendable {
    let priority1: UInt8
    let quality: PTPClockQuality
    let priority2: UInt8
    let identity: UInt64

    static func announce(
        origin: PTPTimestamp,
        utcOffset: Int16,
        clock: AnnouncedClock,
        stepsRemoved: UInt16,
        timeSource: UInt8
    ) -> PTPAnnounce {
        PTPAnnounce(
            originTimestamp: origin,
            currentUTCOffset: utcOffset,
            grandmasterPriority1: clock.priority1,
            grandmasterClockQuality: clock.quality,
            grandmasterPriority2: clock.priority2,
            grandmasterIdentity: clock.identity,
            stepsRemoved: stepsRemoved,
            timeSource: timeSource
        )
    }
}

extension PTPAnnounce {
    var announcedClock: AnnouncedClock {
        AnnouncedClock(
            priority1: grandmasterPriority1,
            quality: grandmasterClockQuality,
            priority2: grandmasterPriority2,
            identity: grandmasterIdentity
        )
    }
}
