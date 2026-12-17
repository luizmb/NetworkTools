// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// Why bytes could not be decoded into RTCP packets.
@Prisms([.prisms])
public enum RTCPDecodingError: Error, Sendable, Hashable {
    /// A byte-level failure: a packet shorter than its length field or its counts say.
    case binary(BinaryParseError)
    /// The version field is not 2.
    case unsupportedVersion(UInt8)
    /// The padding bit is set, but the last octet (the padding count) is 0 or larger than the packet.
    case invalidPadding(count: UInt8, available: Int)
}

/// A parser of RTCP wire data.
public typealias RTCPParser<A> = ByteParser<A, RTCPDecodingError>

/// A compound RTCP datagram: one or more packets back to back (RFC 3550 §6.1).
public enum RTCPCompound {
    /// Decodes every packet of a datagram.
    /// - Parameter bytes: A whole UDP payload.
    /// - Returns: The packets, in order, or why they could not be decoded.
    public static func decode(_ bytes: [UInt8]) -> Result<[RTCPPacket], RTCPDecodingError> {
        decoder.run(bytes)
    }

    /// The compound decoder as a composable `Convert`.
    public static let decoder = Convert<[UInt8], [RTCPPacket], RTCPDecodingError> { bytes in
        RTCPWire.compound.parse(bytes[...]).map(\.value)
    }
}

public extension RTCPPacket {
    /// Decodes exactly one packet.
    /// - Parameter bytes: The packet's bytes.
    /// - Returns: The packet, or why it could not be decoded (including bytes after it).
    static func decode(_ bytes: [UInt8]) -> Result<RTCPPacket, RTCPDecodingError> {
        decoder.run(bytes)
    }

    /// The single-packet decoder as a composable `Convert`.
    static let decoder = Convert<[UInt8], RTCPPacket, RTCPDecodingError> { bytes in
        RTCPWire.packet.parseAll(bytes[...], errors: RTCPWire.errors)
    }
}

/// The RTCP wire-format parsers (RFC 3550 §6.4–6.7).
public enum RTCPWire {
    static let errors = RTCPDecodingError.prism.binary
    static let uint8: RTCPParser<UInt8> = BinaryParser<UInt8>.byte.embed(errors)
    static let uint16: RTCPParser<UInt16> = BinaryParser<UInt16>.integer(.big).embed(errors)
    static let uint32: RTCPParser<UInt32> = BinaryParser<UInt32>.integer(.big).embed(errors)
    static let uint64: RTCPParser<UInt64> = BinaryParser<UInt64>.integer(.big).embed(errors)
    static let rest: RTCPParser<[UInt8]> = BinaryParser<[UInt8]>.rest.embed(errors)
    static let isAtEnd: RTCPParser<Bool> = BinaryParser<Bool>.isAtEnd.embed(errors)
    static let offset: RTCPParser<Int> = BinaryParser<Int>.offset.embed(errors)
    static func bytes(_ count: Int) -> RTCPParser<[UInt8]> { BinaryParser<[UInt8]>.bytes(count: count).embed(errors) }
    static func skip(_ count: Int) -> RTCPParser<Void> { BinaryParser<Void>.skip(count).embed(errors) }

    /// The first two octets through ``RTCPHeaderBits/iso``, rejecting any version but 2.
    public static let headerBits: RTCPParser<RTCPHeaderBits> = uint16
        .map(RTCPHeaderBits.iso.get)
        .ensure({ $0.version == 2 }, else: { .unsupportedVersion($0.version) })

    /// An NTP timestamp through ``NTPTimestamp/iso``.
    static let ntpTimestamp: RTCPParser<NTPTimestamp> = uint64.map(NTPTimestamp.iso.get)

    /// One packet: the header, then exactly as many 32-bit words as its length field says.
    public static let packet: RTCPParser<RTCPPacket> = (RTCPParser.pure(curry(PacketHeader.init)) <*> headerBits <*> uint16)
        >>- { header in
            let body = body(header.bits)
            return ByteParsers.isolate(Int(header.length) * 4, header.bits.hasPadding ? padded(body) : body, errors: errors)
        }

    /// One or more packets, to the end of the datagram.
    public static let compound: RTCPParser<[RTCPPacket]> =
        RTCPParser.pure(curry { (first: RTCPPacket, others: [RTCPPacket]) in [first] + others })
        <*> packet
        <*> ByteParsers.manyUntilEnd(packet, errors: errors)

    /// A packet's body by its type.
    /// - Parameter bits: The packet's header bits.
    /// - Returns: The body parser.
    static func body(_ bits: RTCPHeaderBits) -> RTCPParser<RTCPPacket> {
        let count = Int(bits.count)
        let prism = RTCPPacket.prism
        return switch bits.packetType {
        case RTCPPacketType.senderReport: senderReport(count).map(prism.senderReport.review)
        case RTCPPacketType.receiverReport: receiverReport(count).map(prism.receiverReport.review)
        case RTCPPacketType.sourceDescription: ByteParsers.count(count, sourceDescription).map(prism.sourceDescription.review)
        case RTCPPacketType.goodbye: goodbye(count).map(prism.goodbye.review)
        case RTCPPacketType.application: application(subtype: bits.count).map(prism.application.review)
        default: rest.map { prism.other.review(RTCPUnknownPacket(packetType: bits.packetType, count: bits.count, body: $0)) }
        }
    }

    /// A body whose last octet counts the padding (itself included), which is dropped.
    static func padded(_ body: RTCPParser<RTCPPacket>) -> RTCPParser<RTCPPacket> {
        rest.refine { bytes in
            let count = bytes.last ?? 0
            return count == 0 || Int(count) > bytes.count
                ? .failure(.invalidPadding(count: count, available: bytes.count))
                : body.parseAll(bytes.dropLast(Int(count)), errors: errors)
        }
    }

    /// SR: sender info, then `count` report blocks, then any profile extension.
    static func senderReport(_ count: Int) -> RTCPParser<RTCPSenderReport> {
        RTCPParser.pure(curry(RTCPSenderReport.init))
            <*> uint32
            <*> ntpTimestamp
            <*> uint32
            <*> uint32
            <*> uint32
            <*> ByteParsers.count(count, reportBlock)
            <*> rest
    }

    /// RR: the reporter, then `count` report blocks, then any profile extension.
    static func receiverReport(_ count: Int) -> RTCPParser<RTCPReceiverReport> {
        RTCPParser.pure(curry(RTCPReceiverReport.init)) <*> uint32 <*> ByteParsers.count(count, reportBlock) <*> rest
    }

    /// A 24-octet report block; its second word through ``RTCPReportBlock/lossIso``.
    public static let reportBlock: RTCPParser<RTCPReportBlock> = RTCPParser.pure(curry(RTCPReportBlock.withLoss))
        <*> uint32
        <*> uint32.map(RTCPReportBlock.lossIso.get)
        <*> uint32
        <*> uint32
        <*> uint32
        <*> uint32

    /// An SDES chunk: the source, its items up to the null type octet, then null octets up to the
    /// next 32-bit boundary.
    public static let sourceDescription: RTCPParser<RTCPSourceDescription> =
        (RTCPParser.pure(curry(RTCPSourceDescription.init)) <*> uint32 <*> items())
        <* (offset >>- { position in skip((4 - position % 4) % 4) })

    /// SDES items until the null type octet (consumed).
    static func items() -> RTCPParser<[RTCPSourceDescriptionItem]> {
        sourceDescriptionItem >>- { item in item.map { first in items().map { [first] + $0 } } ?? .pure([]) }
    }

    /// One SDES item, or `nil` for the null octet that ends the list.
    static let sourceDescriptionItem: RTCPParser<RTCPSourceDescriptionItem?> = uint8 >>- { type in
        type == 0 ? .pure(nil) : (uint8 >>- { length in bytes(Int(length)) }).map { RTCPSourceDescriptionItem(type: type, value: $0) }
    }

    /// BYE: `count` sources, then an optional length-prefixed reason and its padding.
    static func goodbye(_ count: Int) -> RTCPParser<RTCPGoodbye> {
        let reason = isAtEnd >>- { atEnd in
            atEnd ? .pure(nil) : (uint8 >>- { length in bytes(Int(length)) }).map(Optional.some) <* rest
        }
        return RTCPParser.pure(curry(RTCPGoodbye.init)) <*> ByteParsers.count(count, uint32) <*> reason
    }

    /// APP: the SSRC, the name word, then the data.
    static func application(subtype: UInt8) -> RTCPParser<RTCPApplication> {
        RTCPParser.pure(curry { ssrc, name, data in RTCPApplication(subtype: subtype, ssrc: ssrc, name: name, data: data) })
            <*> uint32
            <*> uint32
            <*> rest
    }
}

/// A packet's fixed header: its bits and its length in 32-bit words minus one.
struct PacketHeader: Sendable {
    let bits: RTCPHeaderBits
    let length: UInt16
}

extension RTCPReportBlock {
    /// The block from its words, the loss word already split.
    static func withLoss(
        ssrc: UInt32,
        loss: (fractionLost: UInt8, cumulativeLost: Int32),
        extendedHighestSequence: UInt32,
        jitter: UInt32,
        lastSenderReport: UInt32,
        delaySinceLastSenderReport: UInt32
    ) -> RTCPReportBlock {
        RTCPReportBlock(
            ssrc: ssrc,
            fractionLost: loss.fractionLost,
            cumulativeLost: loss.cumulativeLost,
            extendedHighestSequence: extendedHighestSequence,
            jitter: jitter,
            lastSenderReport: lastSenderReport,
            delaySinceLastSenderReport: delaySinceLastSenderReport
        )
    }
}
