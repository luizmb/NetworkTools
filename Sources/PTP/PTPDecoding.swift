// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// Why bytes aren't a PTP message.
@Prisms([.prisms])
public enum PTPDecodingError: Error, Sendable, Hashable {
    /// The bytes ran out, or another binary-level failure.
    case binary(BinaryParseError)
    /// The header's `versionPTP` isn't 2.
    case unsupportedVersion(UInt8)
    /// The header's message length is shorter than the header itself.
    case invalidLength(UInt16)
}

/// A parser of PTP wire values.
public typealias PTPParser<A> = ByteParser<A, PTPDecodingError>

/// The parsers behind ``PTPCodec``.
public enum PTPWire {
    static let errors = PTPDecodingError.prism.binary
    static let uint8: PTPParser<UInt8> = BinaryParser<UInt8>.byte.embed(errors)
    static let uint16: PTPParser<UInt16> = BinaryParser<UInt16>.integer(.big).embed(errors)
    static let uint32: PTPParser<UInt32> = BinaryParser<UInt32>.integer(.big).embed(errors)
    static let uint64: PTPParser<UInt64> = BinaryParser<UInt64>.integer(.big).embed(errors)
    static let rest: PTPParser<[UInt8]> = BinaryParser<[UInt8]>.rest.embed(errors)
    static func bytes(_ count: Int) -> PTPParser<[UInt8]> { BinaryParser<[UInt8]>.bytes(count: count).embed(errors) }
    static func skip(_ count: Int) -> PTPParser<Void> { bytes(count).map { _ in () } }
    static let nibbles: PTPParser<Nibbles> = uint8.map(PTPCodec.nibbles.get)

    /// A 10-byte timestamp.
    public static let timestamp: PTPParser<PTPTimestamp> =
        (PTPParser.pure(curry(TimestampFields.init)) <*> uint16 <*> uint32 <*> uint32).map(PTPCodec.timestampFields.get)

    /// A 10-byte port identity.
    public static let portIdentity: PTPParser<PTPPortIdentity> = PTPParser.pure(curry(PTPPortIdentity.init)) <*> uint64 <*> uint16

    /// A 4-byte clock quality.
    public static let clockQuality: PTPParser<PTPClockQuality> =
        PTPParser.pure(curry(PTPClockQuality.init)) <*> uint8 <*> uint8 <*> uint16

    static let versions: PTPParser<Nibbles> = nibbles.ensure({ $0.low == 2 }, else: { .unsupportedVersion($0.low) })
    static let lead: PTPParser<HeaderLead> = PTPParser.pure(curry(HeaderLead.init)) <*> nibbles <*> versions <*> uint16
    static let domain: PTPParser<UInt8> = uint8 <* skip(1)
    static let flags: PTPParser<PTPFlags> = uint16.map(PTPFlags.init(rawValue:))
    static let correction: PTPParser<Int64> = uint64.map(Int64.init(bitPattern:)) <* skip(4)
    static let sequenceID: PTPParser<UInt16> = uint16 <* skip(1)
    static let logInterval: PTPParser<Int8> = uint8.map(Int8.init(bitPattern:))

    static func header(_ lead: HeaderLead) -> PTPParser<PTPHeader> {
        PTPParser.pure(curry(lead.header)) <*> domain <*> flags <*> correction <*> portIdentity <*> sequenceID <*> logInterval
    }

    /// A whole message.
    public static let message: PTPParser<PTPMessage> = lead >>- { lead in
        Int(lead.length) < PTPMessage.headerLength
            ? .fail(.invalidLength(lead.length))
            : ByteParsers.isolate(Int(lead.length) - 4, contents(lead), errors: errors)
    }

    static func contents(_ lead: HeaderLead) -> PTPParser<PTPMessage> {
        PTPParser.pure(curry(PTPMessage.init)) <*> header(lead) <*> body(lead.typeNibbles.low) <*> rest
    }

    static func body(_ type: UInt8) -> PTPParser<PTPBody> {
        let prism = PTPBody.prism
        return switch type {
        case PTPMessageType.sync: timestamp.map(prism.sync.review)
        case PTPMessageType.delayRequest: timestamp.map(prism.delayRequest.review)
        case PTPMessageType.peerDelayRequest: timestamp.map(prism.peerDelayRequest.review) <* skip(10)
        case PTPMessageType.followUp: timestamp.map(prism.followUp.review)
        case PTPMessageType.peerDelayResponse: timestampAndPort.map(prism.peerDelayResponse.review)
        case PTPMessageType.delayResponse: timestampAndPort.map(prism.delayResponse.review)
        case PTPMessageType.peerDelayResponseFollowUp: timestampAndPort.map(prism.peerDelayResponseFollowUp.review)
        case PTPMessageType.announce: announce.map(prism.announce.review)
        case PTPMessageType.signaling: portIdentity.map(prism.signaling.review)
        default: rest.map { prism.other.review((messageType: type, body: $0)) }
        }
    }

    static let timestampAndPort: PTPParser<(PTPTimestamp, PTPPortIdentity)> =
        PTPParser.pure(curry { (time: PTPTimestamp, port: PTPPortIdentity) in (time, port) }) <*> timestamp <*> portIdentity

    static let utcOffset: PTPParser<Int16> = uint16.map(Int16.init(bitPattern:)) <* skip(1)
    static let announcedClock: PTPParser<AnnouncedClock> =
        PTPParser.pure(curry(AnnouncedClock.init)) <*> uint8 <*> clockQuality <*> uint8 <*> uint64

    /// An Announce body.
    public static let announce: PTPParser<PTPAnnounce> =
        PTPParser.pure(curry(AnnouncedClock.announce)) <*> timestamp <*> utcOffset <*> announcedClock <*> uint16 <*> uint8

    static let tlv: PTPParser<PTPTLV> = (PTPParser.pure(curry { (type: UInt16, length: UInt16) in (type, length) }) <*> uint16 <*> uint16)
        >>- { type, length in bytes(Int(length)).map { PTPTLV(type: type, value: $0) } }

    static let tlvs: PTPParser<[PTPTLV]> = ByteParsers.manyUntilEnd(tlv, errors: errors)
}

/// The header's first four bytes, which say how to read the rest.
struct HeaderLead: Sendable {
    let typeNibbles: Nibbles
    let versions: Nibbles
    let length: UInt16

    func header(
        domain: UInt8,
        flags: PTPFlags,
        correction: Int64,
        source: PTPPortIdentity,
        sequenceID: UInt16,
        logMessageInterval: Int8
    ) -> PTPHeader {
        PTPHeader(
            transportSpecific: typeNibbles.high,
            minorVersion: versions.high,
            domain: domain,
            flags: flags,
            correction: correction,
            sourcePortIdentity: source,
            sequenceID: sequenceID,
            logMessageInterval: logMessageInterval
        )
    }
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
