// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// An RTCP packet (RFC 3550 §6). Packets travel in compound datagrams; see ``RTCPCompound``.
///
/// RTCP padding (the P bit, used with encryption) is removed when decoding and never written, so
/// re-encoding a padded packet gives the same packet without it.
@Prisms([.prisms])
public enum RTCPPacket: Sendable, Hashable {
    /// SR, packet type 200.
    case senderReport(RTCPSenderReport)
    /// RR, packet type 201.
    case receiverReport(RTCPReceiverReport)
    /// SDES, packet type 202.
    case sourceDescription([RTCPSourceDescription])
    /// BYE, packet type 203.
    case goodbye(RTCPGoodbye)
    /// APP, packet type 204.
    case application(RTCPApplication)
    /// Any other packet type, kept as it is.
    case other(RTCPUnknownPacket)
}

/// RTCP packet types (RFC 3550 §12.1).
public enum RTCPPacketType {
    /// Sender report.
    public static let senderReport: UInt8 = 200
    /// Receiver report.
    public static let receiverReport: UInt8 = 201
    /// Source description.
    public static let sourceDescription: UInt8 = 202
    /// Goodbye.
    public static let goodbye: UInt8 = 203
    /// Application-defined.
    public static let application: UInt8 = 204
}

/// A 64-bit NTP timestamp: seconds since 1 January 1900 and a binary fraction of a second.
@Lenses(init: .public)
public struct NTPTimestamp: Sendable, Hashable {
    /// Whole seconds since 1900-01-01 00:00 UTC (wrapping in 2036).
    public var seconds: UInt32
    /// The fraction of a second, in units of 2⁻³² s.
    public var fraction: UInt32
}

public extension NTPTimestamp {
    /// Seconds from 1900-01-01 to the Unix epoch.
    static let unixEpochOffset: UInt64 = 2_208_988_800

    /// The 64-bit wire word ↔ seconds and fraction.
    static let iso: Iso<UInt64, NTPTimestamp> = CoreFP.iso(
        get: { NTPTimestamp(seconds: UInt32(truncatingIfNeeded: $0 >> 32), fraction: UInt32(truncatingIfNeeded: $0)) },
        reverseGet: { UInt64($0.seconds) << 32 | UInt64($0.fraction) }
    )

    /// The middle 32 bits, as receiver reports echo them in "last SR" (LSR).
    var middle32: UInt32 {
        UInt32(truncatingIfNeeded: NTPTimestamp.iso.reverseGet(self) >> 16)
    }

    /// The NTP time of a moment given as time since the Unix epoch. The caller reads the wall
    /// clock; this only converts.
    /// - Parameter unixTime: Time since 1970-01-01 00:00 UTC.
    /// - Returns: The NTP timestamp.
    static func since1970(_ unixTime: Duration) -> NTPTimestamp {
        let (seconds, attoseconds) = unixTime.components
        let fraction = (UInt64(attoseconds / 1_000_000_000) << 32) / 1_000_000_000
        return NTPTimestamp(
            seconds: UInt32(truncatingIfNeeded: UInt64(truncatingIfNeeded: seconds) &+ unixEpochOffset),
            fraction: UInt32(truncatingIfNeeded: fraction)
        )
    }
}

/// SR: what a sender has sent, and its reception reports (RFC 3550 §6.4.1).
@Lenses(init: .public)
public struct RTCPSenderReport: Sendable, Hashable {
    /// The sender's SSRC.
    public var ssrc: UInt32
    /// The wall-clock time the report was sent.
    public var ntpTimestamp: NTPTimestamp
    /// The same instant on the RTP media clock.
    public var rtpTimestamp: UInt32
    /// RTP data packets sent since the stream started.
    public var packetCount: UInt32
    /// RTP payload octets sent since the stream started (no headers, no padding).
    public var octetCount: UInt32
    /// Reception reports, at most 31.
    public var reports: [RTCPReportBlock] = []
    /// Profile-specific extension, a whole number of 32-bit words.
    public var extensions: [UInt8] = []
}

/// RR: reception reports from a participant that is not sending (RFC 3550 §6.4.2).
@Lenses(init: .public)
public struct RTCPReceiverReport: Sendable, Hashable {
    /// The reporter's SSRC.
    public var ssrc: UInt32
    /// Reception reports, at most 31.
    public var reports: [RTCPReportBlock] = []
    /// Profile-specific extension, a whole number of 32-bit words.
    public var extensions: [UInt8] = []
}

/// How one source has been received (RFC 3550 §6.4.1).
@Lenses(init: .public)
public struct RTCPReportBlock: Sendable, Hashable {
    /// The source reported on.
    public var ssrc: UInt32
    /// Packets lost since the last report, as a fraction of 256.
    public var fractionLost: UInt8
    /// Packets lost since reception began, a signed 24-bit value (duplicates can make it negative).
    public var cumulativeLost: Int32
    /// The highest sequence number received, with the wrap count in the high 16 bits.
    public var extendedHighestSequence: UInt32
    /// Interarrival jitter, in timestamp units.
    public var jitter: UInt32
    /// The middle 32 bits of the last SR's NTP timestamp (``NTPTimestamp/middle32``), or 0.
    public var lastSenderReport: UInt32
    /// The delay since that SR, in units of 1/65536 s, or 0.
    public var delaySinceLastSenderReport: UInt32
}

public extension RTCPReportBlock {
    /// The range a 24-bit signed cumulative loss can hold.
    static let cumulativeLostRange: ClosedRange<Int32> = -0x80_0000...0x7F_FFFF

    /// The second word: fraction lost (8 bits) and cumulative lost (24-bit signed) ↔ the pair.
    /// `reverseGet` keeps the low 24 bits of the loss.
    static let lossIso: Iso<UInt32, (fractionLost: UInt8, cumulativeLost: Int32)> = CoreFP.iso(
        get: { word in (fractionLost: UInt8(truncatingIfNeeded: word >> 24), cumulativeLost: Int32(bitPattern: word << 8) >> 8) },
        reverseGet: { loss in UInt32(loss.fractionLost) << 24 | UInt32(bitPattern: loss.cumulativeLost) & 0x00FF_FFFF }
    )
}

/// One SDES chunk: a source and its items (RFC 3550 §6.5).
@Lenses(init: .public)
public struct RTCPSourceDescription: Sendable, Hashable {
    /// The SSRC or CSRC described.
    public var source: UInt32
    /// Its items, in order.
    public var items: [RTCPSourceDescriptionItem] = []
}

/// One SDES item: a type and up to 255 octets of UTF-8 text.
@Lenses(init: .public)
public struct RTCPSourceDescriptionItem: Sendable, Hashable {
    /// The item type, 1...255 (0 ends a chunk's list on the wire).
    public var type: UInt8
    /// The value, at most 255 octets.
    public var value: [UInt8]
}

public extension RTCPSourceDescriptionItem {
    /// CNAME, the canonical end-point identifier.
    static let cname: UInt8 = 1
    /// NAME, the user's name.
    static let name: UInt8 = 2
    /// EMAIL.
    static let email: UInt8 = 3
    /// PHONE.
    static let phone: UInt8 = 4
    /// LOC, geographic location.
    static let location: UInt8 = 5
    /// TOOL, application or tool name.
    static let tool: UInt8 = 6
    /// NOTE.
    static let note: UInt8 = 7
    /// PRIV, private extension.
    static let `private`: UInt8 = 8

    /// A text item.
    /// - Parameters:
    ///   - type: The item type.
    ///   - text: The value, written as UTF-8.
    /// - Returns: The item.
    static func text(_ type: UInt8, _ text: String) -> RTCPSourceDescriptionItem {
        RTCPSourceDescriptionItem(type: type, value: Array(text.utf8))
    }
}

/// BYE: sources leaving, and an optional reason (RFC 3550 §6.6).
@Lenses(init: .public)
public struct RTCPGoodbye: Sendable, Hashable {
    /// The SSRCs or CSRCs leaving, at most 31.
    public var sources: [UInt32]
    // nil (no reason field) is distinct from an empty reason (a zero length octet) on the wire.
    // swiftlint:disable discouraged_optional_collection
    /// Why, as UTF-8 of at most 255 octets; `nil` when the packet has no reason field.
    public var reason: [UInt8]?
    // swiftlint:enable discouraged_optional_collection
}

/// APP: an application-defined packet (RFC 3550 §6.7).
@Lenses(init: .public)
public struct RTCPApplication: Sendable, Hashable {
    /// The subtype, 0...31.
    public var subtype: UInt8
    /// The sender's SSRC.
    public var ssrc: UInt32
    /// The four-character name, as its 32-bit word.
    public var name: UInt32
    /// The data, a whole number of 32-bit words.
    public var data: [UInt8] = []
}

/// A packet type this codec doesn't interpret.
@Lenses(init: .public)
public struct RTCPUnknownPacket: Sendable, Hashable {
    /// The packet type.
    public var packetType: UInt8
    /// The 5-bit count/subtype field.
    public var count: UInt8
    /// Everything after the 4-octet header, a whole number of 32-bit words.
    public var body: [UInt8]
}

/// The first two octets of every RTCP packet: version, padding, count and packet type.
@Lenses(init: .public)
public struct RTCPHeaderBits: Sendable, Hashable {
    /// The version, 2 bits.
    public var version: UInt8
    /// The padding bit.
    public var hasPadding: Bool
    /// The 5-bit count (reports, chunks or sources) or APP subtype.
    public var count: UInt8
    /// The packet type.
    public var packetType: UInt8
}

public extension RTCPHeaderBits {
    /// The 16-bit word ↔ its fields; `reverseGet` masks each field to its width.
    static let iso: Iso<UInt16, RTCPHeaderBits> = CoreFP.iso(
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

    /// The most reports, chunks or sources one packet can count.
    static let maximumCount = 31
}
