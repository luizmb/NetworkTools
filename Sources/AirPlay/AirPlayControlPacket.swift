// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import RTP

/// A packet on an AirPlay control or timing port.
///
/// These look like RTP (version 2, a marker bit and a 7-bit type in the second octet) but are
/// Apple's own, not RTCP. Layouts follow shairport-sync's `rtp.c` (commit 89d589f), which reads
/// what AirPlay 1 and 2 senders send.
@Prisms([.prisms])
public enum AirPlayControlPacket: Sendable, Hashable {
    /// `0xD4`, AirPlay 1: ties the RTP timestamp now playing to an NTP time.
    case sync(AirPlaySync)
    /// `0xD7`, AirPlay 2 realtime: ties the RTP timestamp now playing to a PTP clock time.
    case anchor(AirPlayAnchor)
    /// `0xD5`: asks the sender to resend lost audio packets.
    case resendRequest(AirPlayResendRequest)
    /// `0xD6`: a resent audio packet.
    case resendResponse(AirPlayResendResponse)
    /// `0xD2`, AirPlay 1 timing port: a clock request.
    case timingRequest(AirPlayTiming)
    /// `0xD3`, AirPlay 1 timing port: a clock reply.
    case timingReply(AirPlayTiming)
}

/// The second octet of each control packet: the marker bit and type.
public enum AirPlayControlType {
    /// AirPlay 1 timing request.
    public static let timingRequest: UInt8 = 0xD2
    /// AirPlay 1 timing reply.
    public static let timingReply: UInt8 = 0xD3
    /// AirPlay 1 sync.
    public static let sync: UInt8 = 0xD4
    /// Resend request (AirPlay 1 and 2).
    public static let resendRequest: UInt8 = 0xD5
    /// Resend response (AirPlay 1 and 2).
    public static let resendResponse: UInt8 = 0xD6
    /// AirPlay 2 realtime anchor.
    public static let anchor: UInt8 = 0xD7
}

/// AirPlay 1 sync (`0xD4`, 20 octets). Sent about once a second, and first right after a flush.
@Lenses(init: .public)
public struct AirPlaySync: Sendable, Hashable {
    /// Set on the first sync after a flush (the extension bit of the first octet, `0x90`).
    public var isFirst: Bool = false
    /// The header's 16-bit field; senders send 7.
    public var sequence: UInt16 = 7
    /// The RTP timestamp playing at `time`, minus the latency.
    public var rtpTimestampLessLatency: UInt32
    /// The sender's clock.
    public var time: NTPTimestamp
    /// The RTP timestamp playing at `time`.
    public var rtpTimestamp: UInt32
}

public extension AirPlaySync {
    /// The latency the sender asks for, in frames (wrap-aware).
    var latency: UInt32 { rtpTimestamp &- rtpTimestampLessLatency }
}

/// AirPlay 2 realtime anchor (`0xD7`, 28 octets): like ``AirPlaySync`` but on the sender's PTP
/// clock, which it names.
@Lenses(init: .public)
public struct AirPlayAnchor: Sendable, Hashable {
    /// Set on the first anchor after a flush.
    public var isFirst: Bool = false
    /// The header's 16-bit field.
    public var sequence: UInt16 = 7
    /// The RTP timestamp playing at `clockTime`, minus the latency (77175 frames by default).
    public var rtpTimestampLessLatency: UInt32
    /// Nanoseconds on the PTP clock `clockID`.
    public var clockTime: UInt64
    /// The RTP timestamp playing at `clockTime`.
    public var rtpTimestamp: UInt32
    /// The PTP clock identity of the timeline.
    public var clockID: UInt64
}

public extension AirPlayAnchor {
    /// The latency the sender asks for, in frames (wrap-aware).
    var latency: UInt32 { rtpTimestamp &- rtpTimestampLessLatency }
}

/// Resend request (`0xD5`, 8 octets): `count` packets from `firstSequence` were lost.
@Lenses(init: .public)
public struct AirPlayResendRequest: Sendable, Hashable {
    /// The header's 16-bit field: the requester's own counter.
    public var sequence: UInt16
    /// The first missing RTP sequence number.
    public var firstSequence: UInt16
    /// How many consecutive packets are missing.
    public var count: UInt16
}

/// Resend response (`0xD6`): a 4-octet header, then the original RTP packet.
@Lenses(init: .public)
public struct AirPlayResendResponse: Sendable, Hashable {
    /// The header's 16-bit field.
    public var sequence: UInt16
    /// The original packet's bytes (its payload may be encrypted); decode it with
    /// `RTPCodec.decoder` when it is plain RTP.
    public var packet: [UInt8]
}

/// AirPlay 1 timing request or reply (`0xD2` / `0xD3`, 32 octets), NTP-style.
@Lenses(init: .public)
public struct AirPlayTiming: Sendable, Hashable {
    /// The header's 16-bit field; senders send 7.
    public var sequence: UInt16 = 7
    /// When the request left its sender (a reply copies the request's transmit time here).
    public var originate: NTPTimestamp
    /// When the request arrived (zero in a request).
    public var receive: NTPTimestamp
    /// When this packet left.
    public var transmit: NTPTimestamp
}
