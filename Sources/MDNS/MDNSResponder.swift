// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import UDP

/// A DNS-SD service to advertise (RFC 6763): `<instance>.<type>`, on the host's port.
@Lenses(init: .public)
public struct MDNSAdvertisedService: Sendable, Hashable {
    /// The instance name, as people see it ("Living Room").
    public var instance: String
    /// The service type with its domain, e.g. `_airplay._tcp.local.`.
    public var type: DNSName
    /// The port the service listens on.
    public var port: UInt16
    /// The TXT record's strings (`"key=value"`), in order.
    public var txt: [String] = []

    /// The instance's full name.
    public var name: DNSName { type.prepending(instance) }
}

/// What a responder advertises: one host, its addresses, and its services.
@Lenses(init: .public)
public struct MDNSAdvertisement: Sendable, Hashable {
    /// The host's label, e.g. `raspberrypi` for `raspberrypi.local.`.
    public var host: String
    /// The domain, `local.` for Multicast DNS.
    public var domain: DNSName = .init("local")
    /// The host's addresses: 4 bytes (A) or 16 (AAAA) each.
    public var addresses: [[UInt8]]
    /// The services on the host.
    public var services: [MDNSAdvertisedService] = []

    /// The host's full name.
    public var hostName: DNSName { domain.prepending(host) }
}

/// The responder's timing and record lifetimes (RFC 6762 §8, §10).
@Lenses(init: .public)
public struct MDNSResponderConfiguration: Sendable, Hashable {
    /// Before the first probe. RFC 6762 asks for a random 0–250 ms, so hosts starting together
    /// don't probe in step: draw it with ``randomProbeDelay()`` at the boundary.
    public var probeDelay: Duration = .zero
    /// Between probes (250 ms), and from the last probe to the first announcement.
    public var probeInterval: Duration = .milliseconds(250)
    /// How many probes before the names are taken (3).
    public var probes: Int = 3
    /// Between announcements (1 s).
    public var announceInterval: Duration = .seconds(1)
    /// How many announcements (2).
    public var announcements: Int = 2
    /// How long to wait after losing a simultaneous-probe tie-break before probing again (1 s).
    public var tieBreakDelay: Duration = .seconds(1)
    /// The TTL of records naming the host (A, AAAA, SRV): 120 s.
    public var hostTTL: UInt32 = 120
    /// The TTL of the other records (PTR, TXT): 4,500 s.
    public var otherTTL: UInt32 = 4_500
    /// The most TTL a legacy (non-5353) querier is given: 10 s.
    public var legacyTTL: UInt32 = 10
    /// How often the session checks its timers.
    public var tick: Duration = .milliseconds(50)

    public static let standard = MDNSResponderConfiguration()

    /// A random first-probe delay of 0–250 ms, as RFC 6762 §8.1 asks.
    public static func randomProbeDelay<R: RandomNumberGenerator & Sendable>() -> Gen<R, Duration> {
        Gen<R, Int>.int(in: 0...250).map { .milliseconds($0) }
    }
}

/// Where a responder is in claiming its names.
@Prisms([.prisms])
public enum MDNSResponderPhase: Sendable, Hashable {
    /// Asking whether the names are free: `sent` probes so far, the next one due at `nextAt`.
    case probing(sent: Int, nextAt: Duration)
    /// Telling the network about the records: `sent` announcements so far.
    case announcing(sent: Int, nextAt: Duration)
    /// The names are ours; answering queries.
    case established
    /// Stopped; goodbyes sent.
    case stopped
}

@Lenses(init: .public)
public struct MDNSResponderState: Sendable, Hashable {
    /// What is advertised, with any names changed after conflicts.
    public var advertisement: MDNSAdvertisement
    public var phase: MDNSResponderPhase
    public var now: Duration
}

public enum MDNSResponderInput: Sendable, Hashable {
    case tick(at: Duration)
    case received(DNSMessage, from: UDPEndpoint, at: Duration)
    /// Withdraw the records (goodbye packets) and stop.
    case stop(at: Duration)
}

/// What happened, for the caller to see.
@Prisms([.prisms])
public enum MDNSResponderEvent: Sendable, Hashable {
    /// Probing started for these names.
    case probing([DNSName])
    /// Another host holds `name`, so the responder took `to`.
    case renamed(from: DNSName, to: DNSName)
    /// Another host probed for the same name at the same time and won the tie-break; probing
    /// again after ``MDNSResponderConfiguration/tieBreakDelay``.
    case deferred(DNSName)
    /// Another host answered with different data for a name already claimed; probing again.
    case conflict(DNSName)
    /// The names are claimed and announced.
    case established(MDNSAdvertisement)
    /// A query was answered.
    case answered([DNSQuestion], to: UDPEndpoint)
    /// The records were withdrawn.
    case stopped
}

/// A message and where it goes: the multicast group, or a querier asking for a unicast reply.
public struct MDNSOutgoing: Sendable, Hashable {
    public let message: DNSMessage
    public let destination: UDPEndpoint

    public init(message: DNSMessage, destination: UDPEndpoint) {
        self.message = message
        self.destination = destination
    }
}

/// What one step produces.
public struct MDNSResponderOutput: Sendable, Hashable, Monoid {
    public var messages: [MDNSOutgoing]
    public var events: [MDNSResponderEvent]

    public init(messages: [MDNSOutgoing] = [], events: [MDNSResponderEvent] = []) {
        self.messages = messages
        self.events = events
    }

    public static var identity: MDNSResponderOutput { MDNSResponderOutput() }

    public static func combine(_ lhs: MDNSResponderOutput, _ rhs: MDNSResponderOutput) -> MDNSResponderOutput {
        MDNSResponderOutput(messages: lhs.messages + rhs.messages, events: lhs.events + rhs.events)
    }
}
