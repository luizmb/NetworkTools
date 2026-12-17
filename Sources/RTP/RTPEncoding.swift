// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// Why an ``RTPPacket`` could not be encoded: a field doesn't fit its wire width.
public enum RTPEncodingError: Error, Sendable, Hashable {
    /// The payload type is above 127.
    case payloadTypeOutOfRange(UInt8)
    /// More than 15 contributing sources.
    case tooManyCSRCs(Int)
    /// The header extension's data is not a whole number of 32-bit words.
    case extensionNotWordAligned(Int)
    /// The header extension's data is longer than 65535 words.
    case extensionTooLong(Int)
}

/// An encoder of RTP wire data.
public typealias RTPEncoder<A> = ByteEncoder<A, RTPEncodingError>

public extension RTPPacket {
    /// Encodes the packet.
    /// - Returns: The bytes, or why the packet can't be encoded.
    func encode() -> Result<[UInt8], RTPEncodingError> {
        Self.encoder.run(self)
    }

    /// The encoder as a composable `Convert` (``RTPWriter/packet``).
    static var encoder: RTPEncoder<RTPPacket> { RTPWriter.packet }
}

/// The RTP wire-format encoders.
public enum RTPWriter {
    static let uint16: RTPEncoder<UInt16> = .integer(.big)
    static let uint32: RTPEncoder<UInt32> = .integer(.big)

    /// The first two octets through ``RTPHeaderBits/iso``, once the payload type and CSRC count
    /// are known to fit.
    public static let headerBits: RTPEncoder<RTPPacket> = uint16
        .contramap(RTPHeaderBits.iso.reverseGet)
        .contramap(\.headerBits)
        .guarded { packet in
            packet.payloadType > RTPPacket.maximumPayloadType ? .payloadTypeOutOfRange(packet.payloadType)
                : packet.csrcs.count > RTPPacket.maximumCSRCCount ? .tooManyCSRCs(packet.csrcs.count)
                : nil
        }

    /// A header extension: profile, length in 32-bit words, data.
    public static let headerExtension: RTPEncoder<RTPHeaderExtension> =
        (uint16.contramap(RTPHeaderExtension.lens.profile.get)
            <> uint16.contramap { UInt16(truncatingIfNeeded: $0.data.count / 4) }
            <> RTPEncoder<[UInt8]>.raw.contramap(RTPHeaderExtension.lens.data.get))
        .guarded { headerExtension in
            !headerExtension.data.count.isMultiple(of: 4) ? .extensionNotWordAligned(headerExtension.data.count)
                : headerExtension.data.count > RTPHeaderExtension.maximumDataLength ? .extensionTooLong(headerExtension.data.count)
                : nil
        }

    /// Padding: zeros, then the count (which includes itself). Nothing for 0.
    static let padding = RTPEncoder<UInt8> { count in
        .success(count == 0 ? [] : Array(repeating: 0, count: Int(count) - 1) + [count])
    }

    /// A whole packet.
    public static let packet: RTPEncoder<RTPPacket> = headerBits
        <> uint16.contramap(RTPPacket.lens.sequenceNumber.get)
        <> uint32.contramap(RTPPacket.lens.timestamp.get)
        <> uint32.contramap(RTPPacket.lens.ssrc.get)
        <> ByteEncoders.many(uint32).contramap(RTPPacket.lens.csrcs.get)
        <> ByteEncoders.optional(headerExtension).contramap(RTPPacket.lens.headerExtension.get)
        <> RTPEncoder<[UInt8]>.raw.contramap(RTPPacket.lens.payload.get)
        <> padding.contramap(RTPPacket.lens.paddingLength.get)
}

extension Convert {
    /// Fails with `check`'s error before running the conversion, when there is one.
    func guarded(_ check: @escaping @Sendable (Input) -> Failure?) -> Convert {
        Convert { input in check(input).map(Result.failure) ?? run(input) }
    }
}
