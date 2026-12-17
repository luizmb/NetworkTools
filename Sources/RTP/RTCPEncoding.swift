// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// Why RTCP packets could not be encoded: a field doesn't fit its wire width.
public enum RTCPEncodingError: Error, Sendable, Hashable {
    /// More than 31 reports, chunks or sources in one packet.
    case tooManyEntries(Int)
    /// An APP subtype or unknown packet's count above 31.
    case countOutOfRange(UInt8)
    /// A cumulative loss outside the 24-bit signed range.
    case cumulativeLostOutOfRange(Int32)
    /// An SDES item value or BYE reason longer than 255 octets.
    case textTooLong(Int)
    /// An SDES item of type 0, which would end the chunk's list.
    case reservedItemType
    /// Extension, APP data or an unknown body that is not a whole number of 32-bit words.
    case notWordAligned(Int)
    /// A packet longer than the 16-bit length field can describe.
    case packetTooLong(Int)
}

/// An encoder of RTCP wire data.
public typealias RTCPEncoder<A> = ByteEncoder<A, RTCPEncodingError>

public extension RTCPCompound {
    /// Encodes packets back to back as one datagram.
    /// - Parameter packets: The packets, in order (RFC 3550 asks for an SR or RR first).
    /// - Returns: The bytes, or why a packet can't be encoded.
    static func encode(_ packets: [RTCPPacket]) -> Result<[UInt8], RTCPEncodingError> {
        encoder.run(packets)
    }

    /// The compound encoder as a composable `Convert`.
    static var encoder: RTCPEncoder<[RTCPPacket]> { ByteEncoders.many(RTCPWriter.packet) }
}

public extension RTCPPacket {
    /// Encodes the packet, without padding.
    /// - Returns: The bytes, or why the packet can't be encoded.
    func encode() -> Result<[UInt8], RTCPEncodingError> {
        Self.encoder.run(self)
    }

    /// The single-packet encoder as a composable `Convert` (``RTCPWriter/packet``).
    static var encoder: RTCPEncoder<RTCPPacket> { RTCPWriter.packet }
}

/// The RTCP wire-format encoders.
public enum RTCPWriter {
    static let uint8: RTCPEncoder<UInt8> = .byte
    static let uint16: RTCPEncoder<UInt16> = .integer(.big)
    static let uint32: RTCPEncoder<UInt32> = .integer(.big)
    static let uint64: RTCPEncoder<UInt64> = .integer(.big)

    /// Bytes that must be a whole number of 32-bit words.
    static let words: RTCPEncoder<[UInt8]> = .raw
        .guarded { $0.count.isMultiple(of: 4) ? nil : .notWordAligned($0.count) }

    /// Octets up to 255, after their length.
    static let text: RTCPEncoder<[UInt8]> = (uint8.contramap { UInt8(truncatingIfNeeded: $0.count) } <> .raw)
        .guarded { $0.count > 255 ? .textTooLong($0.count) : nil }

    /// Zeros up to the next 32-bit boundary after `count` octets; at least one when `atLeastOne`.
    static func alignment(after count: Int, atLeastOne: Bool) -> [UInt8] {
        let pad = (4 - count % 4) % 4
        return Array(repeating: 0, count: pad == 0 && atLeastOne ? 4 : pad)
    }

    typealias Encoded = Result<[UInt8], RTCPEncodingError>

    /// One packet: its header (with the count and length its body implies) and its body.
    public static let packet = RTCPEncoder<RTCPPacket> { packet in
        switch packet {
        case let .senderReport(report):
            framed(RTCPPacketType.senderReport, count: report.reports.count, senderReport.run(report))
        case let .receiverReport(report):
            framed(RTCPPacketType.receiverReport, count: report.reports.count, receiverReport.run(report))
        case let .sourceDescription(chunks):
            framed(RTCPPacketType.sourceDescription, count: chunks.count, ByteEncoders.many(sourceDescription).run(chunks))
        case let .goodbye(goodbye):
            framed(RTCPPacketType.goodbye, count: goodbye.sources.count, RTCPWriter.goodbye.run(goodbye))
        case let .application(application):
            framed(RTCPPacketType.application, field: application.subtype, RTCPWriter.application.run(application))
        case let .other(unknown):
            framed(unknown.packetType, field: unknown.count, words.run(unknown.body))
        }
    }

    /// A header for a counted body.
    private static func framed(_ type: UInt8, count: Int, _ body: Encoded) -> Encoded {
        count > RTCPHeaderBits.maximumCount ? .failure(.tooManyEntries(count)) : framed(type, field: UInt8(count), body)
    }

    /// A header with `field` in its 5-bit count/subtype position.
    private static func framed(_ type: UInt8, field: UInt8, _ body: Encoded) -> Encoded {
        body.flatMap { body in
            field > UInt8(RTCPHeaderBits.maximumCount) ? .failure(.countOutOfRange(field))
                : body.count / 4 > Int(UInt16.max) ? .failure(.packetTooLong(body.count + 4))
                : (uint16.contramap(RTCPHeaderBits.iso.reverseGet) <> uint16.contramap { _ in UInt16(body.count / 4) })
                .run(RTCPHeaderBits(version: 2, hasPadding: false, count: field, packetType: type))
                .map { $0 + body }
        }
    }

    /// SR body.
    static let senderReport: RTCPEncoder<RTCPSenderReport> = uint32.contramap(RTCPSenderReport.lens.ssrc.get)
        <> uint64.contramap(NTPTimestamp.iso.reverseGet).contramap(RTCPSenderReport.lens.ntpTimestamp.get)
        <> uint32.contramap(RTCPSenderReport.lens.rtpTimestamp.get)
        <> uint32.contramap(RTCPSenderReport.lens.packetCount.get)
        <> uint32.contramap(RTCPSenderReport.lens.octetCount.get)
        <> ByteEncoders.many(reportBlock).contramap(RTCPSenderReport.lens.reports.get)
        <> words.contramap(RTCPSenderReport.lens.extensions.get)

    /// RR body.
    static let receiverReport: RTCPEncoder<RTCPReceiverReport> = uint32.contramap(RTCPReceiverReport.lens.ssrc.get)
        <> ByteEncoders.many(reportBlock).contramap(RTCPReceiverReport.lens.reports.get)
        <> words.contramap(RTCPReceiverReport.lens.extensions.get)

    /// A 24-octet report block; its second word through ``RTCPReportBlock/lossIso``.
    public static let reportBlock: RTCPEncoder<RTCPReportBlock> = (uint32.contramap(RTCPReportBlock.lens.ssrc.get)
        <> uint32.contramap(RTCPReportBlock.lossIso.reverseGet).contramap(RTCPReportBlock.loss)
        <> uint32.contramap(RTCPReportBlock.lens.extendedHighestSequence.get)
        <> uint32.contramap(RTCPReportBlock.lens.jitter.get)
        <> uint32.contramap(RTCPReportBlock.lens.lastSenderReport.get)
        <> uint32.contramap(RTCPReportBlock.lens.delaySinceLastSenderReport.get))
        .guarded { RTCPReportBlock.cumulativeLostRange.contains($0.cumulativeLost) ? nil : .cumulativeLostOutOfRange($0.cumulativeLost) }

    /// An SDES chunk: the source, its items, then the null octet and alignment.
    public static let sourceDescription: RTCPEncoder<RTCPSourceDescription> =
        uint32.contramap(RTCPSourceDescription.lens.source.get)
        <> ByteEncoders.many(sourceDescriptionItem).contramap(RTCPSourceDescription.lens.items.get)
        <> RTCPEncoder<[UInt8]>.raw.contramap { chunk in
            alignment(after: 4 + chunk.items.reduce(0) { $0 + 2 + $1.value.count }, atLeastOne: true)
        }

    /// One SDES item: type, length, value.
    static let sourceDescriptionItem: RTCPEncoder<RTCPSourceDescriptionItem> =
        (uint8.contramap(RTCPSourceDescriptionItem.lens.type.get) <> text.contramap(RTCPSourceDescriptionItem.lens.value.get))
        .guarded { $0.type == 0 ? .reservedItemType : nil }

    /// BYE body: the sources, then the reason (if any) padded to a word.
    static let goodbye: RTCPEncoder<RTCPGoodbye> = ByteEncoders.many(uint32).contramap(RTCPGoodbye.lens.sources.get)
        <> ByteEncoders.optional(text <> RTCPEncoder<[UInt8]>.raw.contramap { alignment(after: 1 + $0.count, atLeastOne: false) })
        .contramap(RTCPGoodbye.lens.reason.get)

    /// APP body: SSRC, name, data.
    static let application: RTCPEncoder<RTCPApplication> = uint32.contramap(RTCPApplication.lens.ssrc.get)
        <> uint32.contramap(RTCPApplication.lens.name.get)
        <> words.contramap(RTCPApplication.lens.data.get)
}

extension RTCPReportBlock {
    /// The two fields that share the second word.
    static func loss(_ block: RTCPReportBlock) -> (fractionLost: UInt8, cumulativeLost: Int32) {
        (fractionLost: block.fractionLost, cumulativeLost: block.cumulativeLost)
    }
}
