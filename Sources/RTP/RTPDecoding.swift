// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// Why bytes could not be decoded into an ``RTPPacket``.
@Prisms([.prisms])
public enum RTPDecodingError: Error, Sendable, Hashable {
    /// A byte-level failure: the fixed header, the CSRC list or the header extension is cut short.
    case binary(BinaryParseError)
    /// The version field is not 2.
    case unsupportedVersion(UInt8)
    /// The padding bit is set, but the last octet (the padding count) is 0 or larger than what
    /// follows the header.
    case invalidPadding(count: UInt8, available: Int)
}

/// A parser of RTP wire data.
public typealias RTPParser<A> = ByteParser<A, RTPDecodingError>

/// The RTP wire-format parsers (RFC 3550 §5.1, §5.3.1).
public enum RTPWire {
    static let errors = RTPDecodingError.prism.binary
    static let uint16: RTPParser<UInt16> = BinaryParser<UInt16>.integer(.big).embed(errors)
    static let uint32: RTPParser<UInt32> = BinaryParser<UInt32>.integer(.big).embed(errors)
    static func bytes(_ count: Int) -> RTPParser<[UInt8]> { BinaryParser<[UInt8]>.bytes(count: count).embed(errors) }
    static let rest: RTPParser<[UInt8]> = BinaryParser<[UInt8]>.rest.embed(errors)

    /// The first two octets through ``RTPCodec/headerBits``, rejecting any version but 2.
    public static let headerBits: RTPParser<RTPHeaderBits> = uint16
        .map(RTPCodec.headerBits.get)
        .ensure({ $0.version == RTPPacket.version }, else: { .unsupportedVersion($0.version) })

    /// The 12-octet fixed header, applicatively.
    static let fixedHeader: RTPParser<FixedHeader> = RTPParser.pure(curry(FixedHeader.init)) <*> headerBits <*> uint16 <*> uint32 <*> uint32

    /// A header extension: its profile, then as many 32-bit words of data as its length says.
    public static let headerExtension: RTPParser<RTPHeaderExtension> =
        RTPParser.pure(curry(RTPHeaderExtension.init)) <*> uint16 <*> (uint16 >>- { words in bytes(Int(words) * 4) })

    /// Everything after the header: the payload, then the padding if the padding bit is set.
    /// - Parameter padded: The header's padding bit.
    /// - Returns: The body parser.
    static func body(padded: Bool) -> RTPParser<PaddedPayload> {
        rest.refine { bytes in padded ? PaddedPayload.split(bytes) : .success(PaddedPayload(payload: bytes, paddingLength: 0)) }
    }

    /// A whole packet: the fixed header, then the CSRC list, extension and padding it announces.
    public static let packet: RTPParser<RTPPacket> = fixedHeader >>- { header in
        RTPParser.pure(curry(assemble)(header))
            <*> ByteParsers.count(Int(header.bits.csrcCount), uint32)
            <*> ByteParsers.when(header.bits.hasExtension, headerExtension)
            <*> body(padded: header.bits.hasPadding)
    }

    /// The packet from its fixed header and what follows it.
    static func assemble(
        _ header: FixedHeader,
        csrcs: [UInt32],
        headerExtension: RTPHeaderExtension?,
        body: PaddedPayload
    ) -> RTPPacket {
        RTPPacket(
            marker: header.bits.marker,
            payloadType: header.bits.payloadType,
            sequenceNumber: header.sequenceNumber,
            timestamp: header.timestamp,
            ssrc: header.ssrc,
            csrcs: csrcs,
            headerExtension: headerExtension,
            payload: body.payload,
            paddingLength: body.paddingLength
        )
    }
}

/// The fixed header's four fields, before what they announce.
struct FixedHeader: Sendable {
    let bits: RTPHeaderBits
    let sequenceNumber: UInt16
    let timestamp: UInt32
    let ssrc: UInt32
}

/// A payload and the padding that followed it.
struct PaddedPayload: Sendable {
    let payload: [UInt8]
    let paddingLength: UInt8

    /// Splits padded bytes: the last octet counts the padding octets, itself included.
    static func split(_ bytes: [UInt8]) -> Result<PaddedPayload, RTPDecodingError> {
        let count = bytes.last ?? 0
        return count == 0 || Int(count) > bytes.count
            ? .failure(.invalidPadding(count: count, available: bytes.count))
            : .success(PaddedPayload(payload: Array(bytes.dropLast(Int(count))), paddingLength: count))
    }
}
