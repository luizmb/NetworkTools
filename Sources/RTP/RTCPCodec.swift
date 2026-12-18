// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// The RTCP wire format (RFC 3550 §6), kept apart from the ``RTCPPacket`` model: packets are data,
/// and these `Convert` values and `Iso`s are the one place that knows their bytes.
public enum RTCPCodec {
    /// Decodes a compound datagram: every packet, back to back (RFC 3550 §6.1).
    public static let decoder = Convert<[UInt8], [RTCPPacket], RTCPDecodingError> { bytes in
        RTCPWire.compound.parse(bytes[...]).map(\.value)
    }

    /// Encodes packets back to back as one datagram, without padding (RFC 3550 asks for an SR or
    /// RR first).
    public static let encoder: RTCPEncoder<[RTCPPacket]> = ByteEncoders.many(RTCPWriter.packet)

    /// Decodes exactly one packet; bytes after it are an error.
    public static let packetDecoder = Convert<[UInt8], RTCPPacket, RTCPDecodingError> { bytes in
        RTCPWire.packet.parseAll(bytes[...], errors: RTCPWire.errors)
    }

    /// Encodes one packet, without padding (``RTCPWriter/packet``).
    public static let packetEncoder: RTCPEncoder<RTCPPacket> = RTCPWriter.packet

    /// The 16-bit word ↔ its fields; `reverseGet` masks each field to its width.
    public static let headerBits: Iso<UInt16, RTCPHeaderBits> = CoreFP.iso(
        get: { word in
            RTCPHeaderBits(
                version: UInt8(truncatingIfNeeded: word >> 14),
                hasPadding: word & 0x2000 != 0,
                count: UInt8(truncatingIfNeeded: word >> 8) & 0x1F,
                packetType: UInt8(truncatingIfNeeded: word)
            )
        },
        reverseGet: { bits in
            UInt16(bits.version & 0x03) << 14
                | (bits.hasPadding ? 0x2000 : 0)
                | UInt16(bits.count & 0x1F) << 8
                | UInt16(bits.packetType)
        }
    )

    /// The 64-bit wire word ↔ seconds and fraction.
    public static let ntpTimestamp: Iso<UInt64, NTPTimestamp> = CoreFP.iso(
        get: { NTPTimestamp(seconds: UInt32(truncatingIfNeeded: $0 >> 32), fraction: UInt32(truncatingIfNeeded: $0)) },
        reverseGet: { UInt64($0.seconds) << 32 | UInt64($0.fraction) }
    )

    /// The second word: fraction lost (8 bits) and cumulative lost (24-bit signed) ↔ the pair.
    /// `reverseGet` keeps the low 24 bits of the loss.
    public static let loss: Iso<UInt32, (fractionLost: UInt8, cumulativeLost: Int32)> = CoreFP.iso(
        get: { word in (fractionLost: UInt8(truncatingIfNeeded: word >> 24), cumulativeLost: Int32(bitPattern: word << 8) >> 8) },
        reverseGet: { loss in UInt32(loss.fractionLost) << 24 | UInt32(bitPattern: loss.cumulativeLost) & 0x00FF_FFFF }
    )
}
