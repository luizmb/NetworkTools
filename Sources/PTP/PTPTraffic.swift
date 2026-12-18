// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// The two PTP ports: event messages (Sync, Delay_Req…) on one, general ones (Follow_Up,
/// Announce, Delay_Resp…) on the other.
public enum PTPPort: Sendable, Hashable {
    /// Port 319: messages whose send and receive times are measured.
    case event
    /// Port 320: everything else.
    case general

    /// The port a message type goes to.
    /// - Parameter messageType: The type.
    /// - Returns: ``event`` for types below 8, ``general`` otherwise.
    public static func of(_ messageType: UInt8) -> PTPPort {
        PTPMessageType.isEvent(messageType) ? .event : .general
    }
}

/// A message to send, and where.
@Lenses(init: .public)
public struct PTPOutgoing: Sendable, Hashable {
    /// The message.
    public var message: PTPMessage
    /// The receiving host.
    public var host: String

    /// The port it goes to, from its type.
    public var port: PTPPort {
        PTPPort.of(message.body.messageType)
    }
}

/// What one step of a state machine asks for: messages to send, and events to report.
@Lenses(init: .public)
public struct PTPStep<Event: Sendable & Hashable>: Sendable, Hashable {
    /// Messages to send.
    public var sends: [PTPOutgoing] = []
    /// Events to report.
    public var events: [Event] = []
}

extension PTPStep: Semigroup {
    public static func combine(_ lhs: PTPStep, _ rhs: PTPStep) -> PTPStep {
        PTPStep(sends: lhs.sends + rhs.sends, events: lhs.events + rhs.events)
    }
}

extension PTPStep: Monoid {
    public static var identity: PTPStep { PTPStep() }
}

public extension PTPPortIdentity {
    /// The EUI-64 clock identity IEEE 1588 derives from a 48-bit MAC address: its first three
    /// bytes, `FF FE`, then its last three.
    /// - Parameter mac: The six bytes of a MAC address.
    /// - Returns: The clock identity, or `nil` when `mac` isn't six bytes.
    static func clockIdentity(mac: [UInt8]) -> UInt64? {
        mac.count == 6
            ? (Array(mac.prefix(3)) + [0xFF, 0xFE] + Array(mac.suffix(3))).reduce(0) { $0 << 8 | UInt64($1) }
            : nil
    }
}

extension PTPHeader {
    /// A header for a message this port sends.
    static func outgoing(
        from source: PTPPortIdentity,
        domain: UInt8,
        sequenceID: UInt16,
        flags: PTPFlags = [],
        correction: Int64 = 0,
        logMessageInterval: Int8 = 0x7F
    ) -> PTPHeader {
        PTPHeader(
            domain: domain,
            flags: flags,
            correction: correction,
            sourcePortIdentity: source,
            sequenceID: sequenceID,
            logMessageInterval: logMessageInterval
        )
    }
}

/// `2^log` seconds, as message intervals are written.
/// - Parameter log: The base-2 logarithm.
/// - Returns: The interval.
func interval(log: Int8) -> Duration {
    .nanoseconds(Int64((1_000_000_000 as Double) * pow2(Int(log))))
}

private func pow2(_ exponent: Int) -> Double {
    exponent >= 0 ? Double(1 << min(exponent, 62)) : 1 / Double(1 << min(-exponent, 62))
}
