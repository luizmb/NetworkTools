// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// The RTP wire format (RFC 3550 §5.1), kept apart from the ``RTPPacket`` model: the packet is
/// data, and these `Convert` values and `Iso`s are the one place that knows its bytes.
public enum RTPCodec {
    /// Decodes one RTP packet: a whole UDP payload, or one frame from ``RTPFraming``
    /// (e.g. `RTPCodec.decoder.contramap(\.payload)` over datagrams).
    public static let decoder = Convert<[UInt8], RTPPacket, RTPDecodingError> { bytes in
        RTPWire.packet.parse(bytes[...]).map(\.value)
    }

    /// Encodes one RTP packet (``RTPWriter/packet``).
    public static let encoder: RTPEncoder<RTPPacket> = RTPWriter.packet

    /// The 16-bit word ↔ its fields. `reverseGet` masks each field to its width, so the word side is
    /// lossless; fields wider than their width lose their high bits.
    public static let headerBits: Iso<UInt16, RTPHeaderBits> = CoreFP.iso(
        get: { word in
            RTPHeaderBits(
                version: UInt8(truncatingIfNeeded: word >> 14),
                hasPadding: word & 0x2000 != 0,
                hasExtension: word & 0x1000 != 0,
                csrcCount: UInt8(truncatingIfNeeded: word >> 8) & 0x0F,
                marker: word & 0x0080 != 0,
                payloadType: UInt8(truncatingIfNeeded: word) & 0x7F
            )
        },
        reverseGet: { bits in
            UInt16(bits.version & 0x03) << 14
                | (bits.hasPadding ? 0x2000 : 0)
                | (bits.hasExtension ? 0x1000 : 0)
                | UInt16(bits.csrcCount & 0x0F) << 8
                | (bits.marker ? 0x0080 : 0)
                | UInt16(bits.payloadType & 0x7F)
        }
    )
}
