// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros
import RTP

/// Why bytes could not be decoded into an ``AirPlayControlPacket``.
@Prisms([.prisms])
public enum AirPlayControlDecodingError: Error, Sendable, Hashable {
    /// A byte-level failure: a packet shorter (or longer) than its type's layout.
    case binary(BinaryParseError)
    /// The version field is not 2.
    case unsupportedVersion(UInt8)
    /// A second octet this codec doesn't know.
    case unknownType(UInt8)
}

/// A parser of AirPlay control packets.
public typealias AirPlayControlParser<A> = ByteParser<A, AirPlayControlDecodingError>
/// An encoder of AirPlay control packets. Every field fits its wire width, so it never fails.
public typealias AirPlayControlEncoder<A> = ByteEncoder<A, Never>

/// The 4-octet header every control packet starts with.
@Lenses(init: .public)
public struct AirPlayControlHeader: Sendable, Hashable {
    /// The extension bit of the first octet (`0x90` instead of `0x80`): the first sync after a flush.
    public var isFirst: Bool
    /// The second octet: marker bit and type (``AirPlayControlType``).
    public var type: UInt8
    /// The 16-bit field after it.
    public var sequence: UInt16
}

public extension AirPlayControlHeader {
    /// A header without the first-after-flush flag.
    /// - Parameters:
    ///   - type: The type octet.
    ///   - sequence: The 16-bit field.
    /// - Returns: The header.
    static func plain(_ type: UInt8, _ sequence: UInt16) -> AirPlayControlHeader {
        AirPlayControlHeader(isFirst: false, type: type, sequence: sequence)
    }
}

/// The AirPlay control-packet wire format, kept apart from the ``AirPlayControlPacket`` model:
/// packets are data, and these `Convert` values and `Iso`s are the one place that knows their bytes.
public enum AirPlayControlCodec {
    /// Decodes one control packet: a whole UDP payload.
    public static let decoder = Convert<[UInt8], AirPlayControlPacket, AirPlayControlDecodingError> { bytes in
        AirPlayControlWire.packet.parseAll(bytes[...], errors: AirPlayControlWire.errors)
    }

    /// Encodes one control packet (``AirPlayControlWriter/packet``). It can't fail, so
    /// `encoder.run(packet).get()` needs no `try`.
    public static let encoder: AirPlayControlEncoder<AirPlayControlPacket> = AirPlayControlWriter.packet

    /// The first two octets, read as RTP header bits (`RTPCodec.headerBits`) ↔ the
    /// first-after-flush flag and the type octet. Version 2, no padding, no CSRCs; the marker bit is
    /// the type's high bit.
    public static let headerFlags: Iso<RTPHeaderBits, (isFirst: Bool, type: UInt8)> = CoreFP.iso(
        get: { bits in (isFirst: bits.hasExtension, type: (bits.marker ? 0x80 : 0) | bits.payloadType) },
        reverseGet: { flags in
            RTPHeaderBits(
                version: 2,
                hasPadding: false,
                hasExtension: flags.isFirst,
                csrcCount: 0,
                marker: flags.type & 0x80 != 0,
                payloadType: flags.type & 0x7F
            )
        }
    )
}

/// The AirPlay control-packet parsers.
public enum AirPlayControlWire {
    static let errors = AirPlayControlDecodingError.prism.binary
    static let uint16: AirPlayControlParser<UInt16> = BinaryParser<UInt16>.integer(.big).embed(errors)
    static let uint32: AirPlayControlParser<UInt32> = BinaryParser<UInt32>.integer(.big).embed(errors)
    static let uint64: AirPlayControlParser<UInt64> = BinaryParser<UInt64>.integer(.big).embed(errors)
    static let rest: AirPlayControlParser<[UInt8]> = BinaryParser<[UInt8]>.rest.embed(errors)
    static let ntp: AirPlayControlParser<NTPTimestamp> = uint64.map(RTCPCodec.ntpTimestamp.get)

    /// The 4-octet header, rejecting any version but 2.
    public static let header: AirPlayControlParser<AirPlayControlHeader> = uint16
        .map(RTPCodec.headerBits.get)
        .ensure({ $0.version == 2 }, else: { .unsupportedVersion($0.version) })
        .map(AirPlayControlCodec.headerFlags.get)
        >>- { flags in uint16.map { AirPlayControlHeader(isFirst: flags.isFirst, type: flags.type, sequence: $0) } }

    /// A whole packet: the header, then the body its type calls for.
    public static let packet: AirPlayControlParser<AirPlayControlPacket> = header >>- body

    /// A body by its header's type.
    /// - Parameter header: The packet's header.
    /// - Returns: The body parser.
    static func body(_ header: AirPlayControlHeader) -> AirPlayControlParser<AirPlayControlPacket> {
        let prism = AirPlayControlPacket.prism
        return switch header.type {
        case AirPlayControlType.sync:
            (AirPlayControlParser.pure(curry(AirPlaySync.init)(header.isFirst)(header.sequence)) <*> uint32 <*> ntp <*> uint32)
                .map(prism.sync.review)
        case AirPlayControlType.anchor:
            (AirPlayControlParser.pure(curry(AirPlayAnchor.init)(header.isFirst)(header.sequence))
                <*> uint32
                <*> uint64
                <*> uint32
                <*> uint64)
                .map(prism.anchor.review)
        case AirPlayControlType.resendRequest:
            (AirPlayControlParser.pure(curry(AirPlayResendRequest.init)(header.sequence)) <*> uint16 <*> uint16)
                .map(prism.resendRequest.review)
        case AirPlayControlType.resendResponse:
            rest.map { prism.resendResponse.review(AirPlayResendResponse(sequence: header.sequence, packet: $0)) }
        case AirPlayControlType.timingRequest:
            timing(header.sequence).map(prism.timingRequest.review)
        case AirPlayControlType.timingReply:
            timing(header.sequence).map(prism.timingReply.review)
        default:
            .fail(.unknownType(header.type))
        }
    }

    /// Timing: four unused octets, then the three NTP times.
    static func timing(_ sequence: UInt16) -> AirPlayControlParser<AirPlayTiming> {
        uint32 *> (AirPlayControlParser.pure(curry(AirPlayTiming.init)(sequence)) <*> ntp <*> ntp <*> ntp)
    }
}

/// The AirPlay control-packet encoders.
public enum AirPlayControlWriter {
    static let uint16: AirPlayControlEncoder<UInt16> = .integer(.big)
    static let uint32: AirPlayControlEncoder<UInt32> = .integer(.big)
    static let uint64: AirPlayControlEncoder<UInt64> = .integer(.big)
    static let ntp: AirPlayControlEncoder<NTPTimestamp> = uint64.contramap(RTCPCodec.ntpTimestamp.reverseGet)

    /// The 4-octet header.
    public static let header: AirPlayControlEncoder<AirPlayControlHeader> = uint16
        .contramap(RTPCodec.headerBits.reverseGet)
        .contramap(AirPlayControlCodec.headerFlags.reverseGet)
        .contramap { ($0.isFirst, $0.type) }
        <> uint16.contramap(AirPlayControlHeader.lens.sequence.get)

    /// A whole packet.
    public static let packet: AirPlayControlEncoder<AirPlayControlPacket> = header.contramap(header(of:)) <> Convert { packet in
        switch packet {
        case let .sync(sync): syncBody.run(sync)
        case let .anchor(anchor): anchorBody.run(anchor)
        case let .resendRequest(request): resendRequest.run(request)
        case let .resendResponse(response): .success(response.packet)
        case let .timingRequest(timing),
             let .timingReply(timing): timingBody.run(timing)
        }
    }

    static let syncBody: AirPlayControlEncoder<AirPlaySync> = uint32.contramap(AirPlaySync.lens.rtpTimestampLessLatency.get)
        <> ntp.contramap(AirPlaySync.lens.time.get)
        <> uint32.contramap(AirPlaySync.lens.rtpTimestamp.get)

    static let anchorBody: AirPlayControlEncoder<AirPlayAnchor> = uint32.contramap(AirPlayAnchor.lens.rtpTimestampLessLatency.get)
        <> uint64.contramap(AirPlayAnchor.lens.clockTime.get)
        <> uint32.contramap(AirPlayAnchor.lens.rtpTimestamp.get)
        <> uint64.contramap(AirPlayAnchor.lens.clockID.get)

    static let resendRequest: AirPlayControlEncoder<AirPlayResendRequest> = uint16.contramap(AirPlayResendRequest.lens.firstSequence.get)
        <> uint16.contramap(AirPlayResendRequest.lens.count.get)

    static let timingBody: AirPlayControlEncoder<AirPlayTiming> = uint32.contramap { _ in 0 }
        <> ntp.contramap(AirPlayTiming.lens.originate.get)
        <> ntp.contramap(AirPlayTiming.lens.receive.get)
        <> ntp.contramap(AirPlayTiming.lens.transmit.get)

    /// The packet's header: its flag, type octet and 16-bit field.
    static func header(of packet: AirPlayControlPacket) -> AirPlayControlHeader {
        switch packet {
        case let .sync(sync): AirPlayControlHeader(isFirst: sync.isFirst, type: AirPlayControlType.sync, sequence: sync.sequence)
        case let .anchor(anchor): AirPlayControlHeader(isFirst: anchor.isFirst, type: AirPlayControlType.anchor, sequence: anchor.sequence)
        case let .resendRequest(request): .plain(AirPlayControlType.resendRequest, request.sequence)
        case let .resendResponse(response): .plain(AirPlayControlType.resendResponse, response.sequence)
        case let .timingRequest(timing): .plain(AirPlayControlType.timingRequest, timing.sequence)
        case let .timingReply(timing): .plain(AirPlayControlType.timingReply, timing.sequence)
        }
    }
}
