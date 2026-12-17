// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// An RTP data packet (RFC 3550 §5.1).
///
/// The wire header's derived fields are not stored, so a packet can't contradict itself:
/// - the version is always ``RTPPacket/version`` (2);
/// - the padding bit is set exactly when ``paddingLength`` is not zero;
/// - the extension bit is set exactly when ``headerExtension`` is present;
/// - the CSRC count is `csrcs.count`.
///
/// Encoding fails rather than truncating when a field doesn't fit its wire width (see
/// ``RTPEncodingError``).
@Lenses(init: .public)
public struct RTPPacket: Sendable, Hashable {
    /// The marker bit; its meaning is defined by the profile (for audio, usually the first packet
    /// after silence).
    public var marker: Bool = false
    /// The payload type, 0...127.
    public var payloadType: UInt8
    /// The sequence number. It wraps from 65535 to 0.
    public var sequenceNumber: UInt16
    /// The sampling instant of the first octet of the payload, in the payload's clock rate. It
    /// wraps from 2³²−1 to 0.
    public var timestamp: UInt32
    /// The synchronization source.
    public var ssrc: UInt32
    /// The contributing sources, at most 15.
    public var csrcs: [UInt32] = []
    /// The header extension, if the extension bit is set.
    public var headerExtension: RTPHeaderExtension?
    /// The payload, without padding.
    public var payload: [UInt8]
    /// How many padding octets follow the payload, the count octet included; 0 means no padding.
    /// Padding is written as zeros followed by the count.
    public var paddingLength: UInt8 = 0
}

public extension RTPPacket {
    /// The only RTP version on the wire.
    static let version: UInt8 = 2
    /// The most contributing sources a packet can list.
    static let maximumCSRCCount = 15
    /// The largest payload type.
    static let maximumPayloadType: UInt8 = 127
}

/// An RTP header extension (RFC 3550 §5.3.1): a 16-bit profile-defined identifier and data whose
/// length is a whole number of 32-bit words. RFC 8285 one-byte (`0xBEDE`) and two-byte headers are
/// carried as this raw form.
@Lenses(init: .public)
public struct RTPHeaderExtension: Sendable, Hashable {
    /// The profile-defined identifier.
    public var profile: UInt16
    /// The extension data; its length must be a multiple of 4 and at most 65535 words.
    public var data: [UInt8]
}

public extension RTPHeaderExtension {
    /// The most data an extension can carry: 65535 32-bit words.
    static let maximumDataLength = Int(UInt16.max) * 4
}

/// The first two octets of the fixed header (RFC 3550 §5.1): version, padding, extension, CSRC
/// count, marker and payload type.
@Lenses(init: .public)
public struct RTPHeaderBits: Sendable, Hashable {
    /// The version, 2 bits.
    public var version: UInt8
    /// The padding bit.
    public var hasPadding: Bool
    /// The extension bit.
    public var hasExtension: Bool
    /// The CSRC count, 4 bits.
    public var csrcCount: UInt8
    /// The marker bit.
    public var marker: Bool
    /// The payload type, 7 bits.
    public var payloadType: UInt8
}

public extension RTPHeaderBits {
    /// The 16-bit word ↔ its fields. `reverseGet` masks each field to its width, so the word side is
    /// lossless; fields wider than their width lose their high bits.
    static let iso: Iso<UInt16, RTPHeaderBits> = CoreFP.iso(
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

public extension RTPPacket {
    /// The packet's first two octets.
    var headerBits: RTPHeaderBits {
        RTPHeaderBits(
            version: Self.version,
            hasPadding: paddingLength != 0,
            hasExtension: headerExtension != nil,
            csrcCount: UInt8(truncatingIfNeeded: csrcs.count),
            marker: marker,
            payloadType: payloadType
        )
    }
}
