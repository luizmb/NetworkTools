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

public extension RTPPacket {
    /// Decodes one RTP packet: a whole UDP payload, or one frame from ``RTPFraming``.
    /// - Parameter bytes: The packet's bytes.
    /// - Returns: The packet, or why it could not be decoded.
    static func decode(_ bytes: [UInt8]) -> Result<RTPPacket, RTPDecodingError> {
        decoder.run(bytes)
    }

    /// The decoder as a composable `Convert` (e.g. `RTPPacket.decoder.contramap(\.payload)` over
    /// datagrams).
    static let decoder = Convert<[UInt8], RTPPacket, RTPDecodingError> { bytes in
        RTPWire.packet.parse(bytes[...]).map(\.value)
    }
}

/// The RTP wire-format parsers (RFC 3550 §5.1, §5.3.1).
public enum RTPWire {
    static let errors = RTPDecodingError.prism.binary
    static let uint16: RTPParser<UInt16> = BinaryParser<UInt16>.integer(.big).embed(errors)
    static let uint32: RTPParser<UInt32> = BinaryParser<UInt32>.integer(.big).embed(errors)
    static func bytes(_ count: Int) -> RTPParser<[UInt8]> { BinaryParser<[UInt8]>.bytes(count: count).embed(errors) }
    static let rest: RTPParser<[UInt8]> = BinaryParser<[UInt8]>.rest.embed(errors)

    /// The first two octets through ``RTPHeaderBits/iso``, rejecting any version but 2.
    public static let headerBits: RTPParser<RTPHeaderBits> = uint16
        .map(RTPHeaderBits.iso.get)
        .ensure({ $0.version == RTPPacket.version }, else: { .unsupportedVersion($0.version) })

    /// The 12-octet fixed header, applicatively.
    static let fixedHeader: RTPParser<FixedHeader> = RTPParser.pure(FixedHeader.curried) <*> headerBits <*> uint16 <*> uint32 <*> uint32

    /// A header extension: its profile, then as many 32-bit words of data as its length says.
    public static let headerExtension: RTPParser<RTPHeaderExtension> =
        RTPParser.pure(RTPHeaderExtension.curried) <*> uint16 <*> (uint16 >>- { words in bytes(Int(words) * 4) })

    /// Everything after the header: the payload, then the padding if the padding bit is set.
    /// - Parameter padded: The header's padding bit.
    /// - Returns: The body parser.
    static func body(padded: Bool) -> RTPParser<PaddedPayload> {
        rest.refine { bytes in padded ? PaddedPayload.split(bytes) : .success(PaddedPayload(payload: bytes, paddingLength: 0)) }
    }

    /// A whole packet: the fixed header, then the CSRC list, extension and padding it announces.
    public static let packet: RTPParser<RTPPacket> = fixedHeader >>- { header in
        RTPParser.pure(header.packet)
            <*> ByteParsers.count(Int(header.bits.csrcCount), uint32)
            <*> ByteParsers.when(header.bits.hasExtension, headerExtension)
            <*> body(padded: header.bits.hasPadding)
    }
}

/// The fixed header's four fields, before what they announce.
struct FixedHeader: Sendable {
    let bits: RTPHeaderBits
    let sequenceNumber: UInt16
    let timestamp: UInt32
    let ssrc: UInt32

    typealias Curried = @Sendable (RTPHeaderBits) -> @Sendable (UInt16) -> @Sendable (UInt32) -> @Sendable (UInt32) -> FixedHeader

    static let curried: Curried = { bits in
        { sequenceNumber in
            { timestamp in
                { ssrc in FixedHeader(bits: bits, sequenceNumber: sequenceNumber, timestamp: timestamp, ssrc: ssrc) }
            }
        }
    }

    /// Completes the packet from what follows the fixed header.
    var packet: @Sendable ([UInt32]) -> @Sendable (RTPHeaderExtension?) -> @Sendable (PaddedPayload) -> RTPPacket {
        { csrcs in
            { headerExtension in
                { body in
                    RTPPacket(
                        marker: bits.marker,
                        payloadType: bits.payloadType,
                        sequenceNumber: sequenceNumber,
                        timestamp: timestamp,
                        ssrc: ssrc,
                        csrcs: csrcs,
                        headerExtension: headerExtension,
                        payload: body.payload,
                        paddingLength: body.paddingLength
                    )
                }
            }
        }
    }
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

extension RTPHeaderExtension {
    static let curried: @Sendable (UInt16) -> @Sendable ([UInt8]) -> RTPHeaderExtension = { profile in
        { data in RTPHeaderExtension(profile: profile, data: data) }
    }
}
