// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// A PTP version 2 message (IEEE 1588-2008 §13): the common header and a body by message type.
@Lenses(init: .public)
public struct PTPMessage: Sendable, Hashable {
    /// The 34-octet common header.
    public var header: PTPHeader
    /// The type-specific fields.
    public var body: PTPBody
    /// Octets after the body: TLVs such as Announce's path trace or organization extensions
    /// (Apple's Follow_Up carries one), kept as they are.
    public var suffix: [UInt8] = []
}

/// The common header (§13.3), less the fields that follow from the body: the message type, the
/// length and the control field are written from it.
public extension PTPMessage {
    /// The header's size: 34 bytes.
    static let headerLength = 34
    /// The protocol version this codec reads and writes: 2.
    static let version: UInt8 = 2
}

@Lenses(init: .public)
public struct PTPHeader: Sendable, Hashable {
    /// The transport-specific nibble (0 for UDP; gPTP uses 1).
    public var transportSpecific: UInt8 = 0
    /// The minor version (IEEE 1588-2019 sets 1; 2008 sets 0).
    public var minorVersion: UInt8 = 0
    /// The PTP domain.
    public var domain: UInt8 = 0
    /// The flag field.
    public var flags: PTPFlags = []
    /// Residence and path corrections, in units of 2⁻¹⁶ ns.
    public var correction: Int64 = 0
    /// The port that sent the message.
    public var sourcePortIdentity: PTPPortIdentity
    /// The sequence number, per message type and port.
    public var sequenceID: UInt16
    /// log₂ of the message interval in seconds (`0x7F` when not meaningful).
    public var logMessageInterval: Int8 = 0x7F
}

/// The 16-bit flag field (§13.3.2.6).
public struct PTPFlags: OptionSet, Sendable, Hashable {
    /// The raw flag word, as on the wire.
    public let rawValue: UInt16

    /// Creates flags from the wire word.
    /// - Parameter rawValue: The flag word.
    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    /// The last minute of the day has 61 seconds.
    public static let leap61 = PTPFlags(rawValue: 0x0001)
    /// The last minute of the day has 59 seconds.
    public static let leap59 = PTPFlags(rawValue: 0x0002)
    /// The UTC offset is known.
    public static let currentUTCOffsetValid = PTPFlags(rawValue: 0x0004)
    /// The timescale is PTP (TAI), not arbitrary.
    public static let ptpTimescale = PTPFlags(rawValue: 0x0008)
    /// The time is traceable to a primary reference.
    public static let timeTraceable = PTPFlags(rawValue: 0x0010)
    /// The frequency is traceable to a primary reference.
    public static let frequencyTraceable = PTPFlags(rawValue: 0x0020)
    /// The sender is a two-step clock: a Follow_Up carries the Sync's time.
    public static let twoStep = PTPFlags(rawValue: 0x0200)
    /// The message was sent unicast.
    public static let unicast = PTPFlags(rawValue: 0x0400)
}

/// A message body by type (§13.5–13.12). Signaling and management are kept raw.
@Prisms([.prisms])
public enum PTPBody: Sendable, Hashable {
    /// Sync (event): the origin time, or zero from a two-step clock.
    case sync(originTimestamp: PTPTimestamp)
    /// Delay_Req (event).
    case delayRequest(originTimestamp: PTPTimestamp)
    /// Pdelay_Req (event).
    case peerDelayRequest(originTimestamp: PTPTimestamp)
    /// Pdelay_Resp (event).
    case peerDelayResponse(requestReceiptTimestamp: PTPTimestamp, requestingPortIdentity: PTPPortIdentity)
    /// Follow_Up (general): when the Sync left.
    case followUp(preciseOriginTimestamp: PTPTimestamp)
    /// Delay_Resp (general): when the Delay_Req arrived.
    case delayResponse(receiveTimestamp: PTPTimestamp, requestingPortIdentity: PTPPortIdentity)
    /// Pdelay_Resp_Follow_Up (general).
    case peerDelayResponseFollowUp(responseOriginTimestamp: PTPTimestamp, requestingPortIdentity: PTPPortIdentity)
    /// Announce (general): the grandmaster this port offers.
    case announce(PTPAnnounce)
    /// Signaling (general): the port it's addressed to (all ones for every port); its TLVs (unicast
    /// negotiation, Apple's peer messages) are in the message's ``PTPMessage/suffix``.
    case signaling(targetPortIdentity: PTPPortIdentity)
    /// Any other message type (management, reserved), its body kept as it is.
    case other(messageType: UInt8, body: [UInt8])
}

/// PTP message types (§13.3.2.2).
public enum PTPMessageType {
    /// Sync.
    public static let sync: UInt8 = 0x0
    /// Delay_Req.
    public static let delayRequest: UInt8 = 0x1
    /// Pdelay_Req.
    public static let peerDelayRequest: UInt8 = 0x2
    /// Pdelay_Resp.
    public static let peerDelayResponse: UInt8 = 0x3
    /// Follow_Up.
    public static let followUp: UInt8 = 0x8
    /// Delay_Resp.
    public static let delayResponse: UInt8 = 0x9
    /// Pdelay_Resp_Follow_Up.
    public static let peerDelayResponseFollowUp: UInt8 = 0xA
    /// Announce.
    public static let announce: UInt8 = 0xB
    /// Signaling.
    public static let signaling: UInt8 = 0xC
    /// Management.
    public static let management: UInt8 = 0xD

    /// Whether messages of `type` are event messages, timestamped and sent on port 319.
    /// - Parameter type: A message type.
    /// - Returns: `true` for types 0–3.
    public static func isEvent(_ type: UInt8) -> Bool {
        type < 0x8
    }
}

public extension PTPBody {
    /// The message type this body is sent as.
    var messageType: UInt8 {
        switch self {
        case .sync: PTPMessageType.sync
        case .delayRequest: PTPMessageType.delayRequest
        case .peerDelayRequest: PTPMessageType.peerDelayRequest
        case .peerDelayResponse: PTPMessageType.peerDelayResponse
        case .followUp: PTPMessageType.followUp
        case .delayResponse: PTPMessageType.delayResponse
        case .peerDelayResponseFollowUp: PTPMessageType.peerDelayResponseFollowUp
        case .announce: PTPMessageType.announce
        case .signaling: PTPMessageType.signaling
        case let .other(messageType, _): messageType
        }
    }

    /// The version 1 control field still written for compatibility (§13.3.2.10).
    var controlField: UInt8 {
        switch self {
        case .sync: 0
        case .delayRequest: 1
        case .followUp: 2
        case .delayResponse: 3
        case let .other(type, _) where type == PTPMessageType.management: 4
        default: 5
        }
    }
}

/// A PTP timestamp: 48-bit seconds and nanoseconds (§5.3.3).
@Lenses(init: .public)
public struct PTPTimestamp: Sendable, Hashable {
    /// Seconds, 48 bits on the wire.
    public var seconds: UInt64
    /// Nanoseconds, below 10⁹.
    public var nanoseconds: UInt32
}

extension PTPTimestamp: Comparable {
    public static func < (lhs: PTPTimestamp, rhs: PTPTimestamp) -> Bool {
        (lhs.seconds, lhs.nanoseconds) < (rhs.seconds, rhs.nanoseconds)
    }
}

public extension PTPTimestamp {
    /// Zero, as two-step Syncs carry.
    static let zero = PTPTimestamp(seconds: 0, nanoseconds: 0)

    /// The largest seconds a timestamp holds: 48 bits.
    static let maximumSeconds: UInt64 = 0xFFFF_FFFF_FFFF

    /// A non-negative duration since the epoch ↔ the timestamp. `get` keeps 48 bits of seconds and
    /// truncates below a nanosecond.
    static let iso: Iso<Duration, PTPTimestamp> = CoreFP.iso(
        get: { duration in
            let (seconds, attoseconds) = duration.components
            return PTPTimestamp(
                seconds: UInt64(truncatingIfNeeded: seconds) & 0xFFFF_FFFF_FFFF,
                nanoseconds: UInt32(truncatingIfNeeded: attoseconds / 1_000_000_000)
            )
        },
        reverseGet: { .seconds(Int64(truncatingIfNeeded: $0.seconds)) + .nanoseconds(Int64($0.nanoseconds)) }
    )

    /// The timestamp as a duration since the epoch.
    var duration: Duration { Self.iso.reverseGet(self) }
}

/// A clock identity (EUI-64) and port number (§5.3.5).
@Lenses(init: .public)
public struct PTPPortIdentity: Sendable, Hashable {
    /// The clock identity.
    public var clockIdentity: UInt64
    /// The port, from 1.
    public var portNumber: UInt16 = 1
}

extension PTPPortIdentity: Comparable {
    public static func < (lhs: PTPPortIdentity, rhs: PTPPortIdentity) -> Bool {
        (lhs.clockIdentity, lhs.portNumber) < (rhs.clockIdentity, rhs.portNumber)
    }
}

/// How good a clock is (§5.3.7, §7.6.2).
@Lenses(init: .public)
public struct PTPClockQuality: Sendable, Hashable {
    /// The clock class: 6 is a primary reference locked to GPS; 248 is the default; 255 receiver-only.
    public var clockClass: UInt8 = 248
    /// The accuracy code (`0x20` = 25 ns … `0xFE` = unknown).
    public var clockAccuracy: UInt8 = 0xFE
    /// The offset-scaled log variance (`0xFFFF` = not computed).
    public var offsetScaledLogVariance: UInt16 = 0xFFFF
}

// The fields keep IEEE 1588's names (grandmasterPriority1, grandmasterIdentity…), which every
// implementation and capture tool uses; IEEE 1588g-2022 renamed the port roles, not these fields.
// swiftlint:disable inclusive_language

/// The Announce body (§13.5): the grandmaster offered and the path to it.
@Lenses(init: .public)
public struct PTPAnnounce: Sendable, Hashable {
    /// The time the Announce left (may be zero).
    public var originTimestamp: PTPTimestamp = .zero
    /// TAI − UTC, in seconds.
    public var currentUTCOffset: Int16 = 0
    /// The grandmaster's priority 1 (lower wins).
    public var grandmasterPriority1: UInt8 = 128
    /// The grandmaster's quality.
    public var grandmasterClockQuality: PTPClockQuality = .init()
    /// The grandmaster's priority 2 (lower wins).
    public var grandmasterPriority2: UInt8 = 128
    /// The grandmaster's clock identity.
    public var grandmasterIdentity: UInt64
    /// How many boundary clocks between the grandmaster and the sender.
    public var stepsRemoved: UInt16 = 0
    /// Where the grandmaster's time comes from (`0xA0` internal oscillator).
    public var timeSource: UInt8 = 0xA0
}

// swiftlint:enable inclusive_language
