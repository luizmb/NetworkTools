// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// How a receiver port behaves.
@Lenses(init: .public)
public struct PTPTimeReceiverConfiguration: Sendable, Hashable {
    /// This port.
    public var identity: PTPPortIdentity
    /// The PTP domain to follow; messages from other domains are ignored.
    public var domain: UInt8 = 0
    /// A master not heard from (Announce) for this long is dropped.
    public var announceTimeout: Duration = .seconds(6)
    /// Whether to send Delay_Req and measure the path delay. When off, the delay is taken as
    /// zero, as AirPlay receivers do: the offset is then off by the one-way delay, the same for
    /// every receiver on a similar network path.
    public var measuresPathDelay: Bool = true
    /// The least time between two Delay_Req.
    public var delayRequestInterval: Duration = .seconds(1)
}

/// A master this port has heard announce itself.
@Lenses(init: .public)
public struct PTPForeignTimeTransmitter: Sendable, Hashable {
    /// Where it sends from.
    public var host: String
    /// Its port.
    public var port: PTPPortIdentity
    /// What it last announced.
    public var announce: PTPAnnounce
    /// When (local time) it last announced.
    public var lastSeen: Duration
}

/// A two-step Sync waiting for its Follow_Up.
@Lenses(init: .public)
public struct PTPPendingSync: Sendable, Hashable {
    /// The Sync's sequence ID.
    public var sequenceID: UInt16
    /// When it arrived (local time): `t2`.
    public var receivedAt: Duration
    /// Its correction field.
    public var correction: Duration
}

/// A Delay_Req waiting for its Delay_Resp, with the Sync times it will complete.
@Lenses(init: .public)
public struct PTPPendingDelay: Sendable, Hashable {
    /// The Delay_Req's sequence ID.
    public var sequenceID: UInt16
    /// The Sync's `t1` (master time).
    public var t1: Duration
    /// The Sync's `t2` (local time).
    public var t2: Duration
    /// When the Delay_Req was sent (local time): `t3`.
    public var t3: Duration
}

/// What a receiver port knows.
@Lenses(init: .public)
public struct PTPTimeReceiverState: Sendable, Hashable {
    /// Every master heard from recently.
    public var transmitters: [PTPForeignTimeTransmitter] = []
    /// The one followed: the best of ``transmitters``.
    public var timeTransmitter: PTPForeignTimeTransmitter?
    /// A two-step Sync waiting for its Follow_Up.
    public var sync: PTPPendingSync?
    /// A Delay_Req waiting for its Delay_Resp.
    public var delay: PTPPendingDelay?
    /// When the last Delay_Req was sent (local time).
    public var lastDelayRequest: Duration?
    /// The next Delay_Req's sequence ID.
    public var delaySequence: UInt16 = 0
    /// The last measured mean path delay.
    public var pathDelay: Duration?
}

/// What a receiver port is told.
public enum PTPTimeReceiverInput: Sendable, Hashable {
    /// A message arrived from `host` at `at` (local time).
    case received(PTPMessage, from: String, at: Duration)
    /// Time passed: transmitters that went quiet are dropped.
    case tick(Duration)
}

/// What a receiver port reports.
@Prisms([.prisms])
public enum PTPTimeReceiverEvent: Sendable, Hashable {
    /// It follows a different master now, or none.
    case timeTransmitterChanged(PTPForeignTimeTransmitter?)
    /// A new measurement of the master's clock.
    case measured(PTPMeasurement)
}

/// An ordinary clock in the receiver state (IEEE 1588 §9), end-to-end delay mechanism, as a pure
/// step: it picks the best announcing master, pairs Syncs with their Follow_Ups, sends Delay_Req
/// and measures the offset.
///
/// A Delay_Req's `t3` is the local time of the input that caused it, so the driver should send
/// at once.
public enum PTPTimeReceiver {
    /// One step.
    /// - Parameter configuration: How the port behaves.
    /// - Returns: For each input, the messages to send and the events to report, threading the state.
    public static func step(_ configuration: PTPTimeReceiverConfiguration)
    -> @Sendable (PTPTimeReceiverInput) -> Stateful<PTPTimeReceiverState, PTPStep<PTPTimeReceiverEvent>> {
        { input in
            Stateful { state in
                switch input {
                case let .tick(now):
                    return choose(state.transmitters.filter { now - $0.lastSeen <= configuration.announceTimeout }, &state)
                case let .received(message, host, at):
                    guard message.header.domain == configuration.domain,
                          message.header.sourcePortIdentity != configuration.identity
                    else { return PTPStep() }
                    return received(message, from: host, at: at, configuration, &state)
                }
            }
        }
    }

    private static func received(
        _ message: PTPMessage,
        from host: String,
        at now: Duration,
        _ configuration: PTPTimeReceiverConfiguration,
        _ state: inout PTPTimeReceiverState
    ) -> PTPStep<PTPTimeReceiverEvent> {
        let fromTimeTransmitter = state.timeTransmitter.map { $0.host == host && $0.port == message.header.sourcePortIdentity } ?? false
        let correction = PTPMaths.correction(message.header.correction)
        switch message.body {
        case let .announce(announce):
            let heard = PTPForeignTimeTransmitter(host: host, port: message.header.sourcePortIdentity, announce: announce, lastSeen: now)
            return choose(state.transmitters.filter { $0.host != heard.host || $0.port != heard.port } + [heard], &state)
        case let .sync(origin) where fromTimeTransmitter:
            guard message.header.flags.contains(.twoStep) else {
                return synchronized(t1: origin.duration + correction, t2: now, at: now, configuration, &state)
            }
            state.sync = PTPPendingSync(sequenceID: message.header.sequenceID, receivedAt: now, correction: correction)
            return PTPStep()
        case let .followUp(precise) where fromTimeTransmitter:
            guard let sync = state.sync, sync.sequenceID == message.header.sequenceID else { return PTPStep() }
            state.sync = nil
            return synchronized(t1: precise.duration + sync.correction + correction, t2: sync.receivedAt, at: now, configuration, &state)
        case let .delayResponse(received, requester) where fromTimeTransmitter && requester == configuration.identity:
            guard let delay = state.delay, delay.sequenceID == message.header.sequenceID else { return PTPStep() }
            let measurement = PTPMaths.measurement(t1: delay.t1, t2: delay.t2, t3: delay.t3, t4: received.duration - correction)
            state.delay = nil
            state.pathDelay = measurement.meanPathDelay
            return PTPStep(events: [.measured(measurement)])
        default:
            return PTPStep()
        }
    }

    /// A Sync completed (at `now`, when its Follow_Up arrived for a two-step Sync): report what
    /// the known delay allows, and ask for a new delay when due.
    private static func synchronized(
        t1: Duration,
        t2: Duration,
        at now: Duration,
        _ configuration: PTPTimeReceiverConfiguration,
        _ state: inout PTPTimeReceiverState
    ) -> PTPStep<PTPTimeReceiverEvent> {
        guard configuration.measuresPathDelay else {
            return PTPStep(events: [.measured(PTPMaths.measurement(t1: t1, t2: t2, pathDelay: .zero))])
        }
        let known = state.pathDelay.map { delay in
            PTPStep<PTPTimeReceiverEvent>(events: [.measured(PTPMaths.measurement(t1: t1, t2: t2, pathDelay: delay))])
        }
            ?? PTPStep()
        let due = state.lastDelayRequest.map { now - $0 >= configuration.delayRequestInterval } ?? true
        guard due, let transmitter = state.timeTransmitter else { return known }
        let request = PTPMessage(
            header: .outgoing(from: configuration.identity, domain: configuration.domain, sequenceID: state.delaySequence),
            body: .delayRequest(originTimestamp: .zero)
        )
        state.delay = PTPPendingDelay(sequenceID: state.delaySequence, t1: t1, t2: t2, t3: now)
        state.lastDelayRequest = now
        state.delaySequence &+= 1
        return known <> PTPStep(sends: [PTPOutgoing(message: request, host: transmitter.host)])
    }

    /// Keeps `transmitters` and follows the best of them, reporting a change.
    private static func choose(
        _ transmitters: [PTPForeignTimeTransmitter],
        _ state: inout PTPTimeReceiverState
    ) -> PTPStep<PTPTimeReceiverEvent> {
        let best = transmitters.min(by: PTPBestTimeTransmitter.isBetter)
        let changed = best?.host != state.timeTransmitter?.host || best?.port != state.timeTransmitter?.port
        state.transmitters = transmitters
        state.timeTransmitter = best
        guard changed else { return PTPStep() }
        state.sync = nil
        state.delay = nil
        state.lastDelayRequest = nil
        state.pathDelay = nil
        return PTPStep(events: [.timeTransmitterChanged(best)])
    }
}

/// The dataset comparison of the best master clock algorithm (IEEE 1588 §9.3.4), for transmitters
/// heard directly.
public enum PTPBestTimeTransmitter {
    /// Whether `lhs` is a better master than `rhs`: lower priority 1, clock class, accuracy,
    /// variance, priority 2 and grandmaster identity, in that order; then fewer steps removed;
    /// then the lower port identity.
    /// - Parameters:
    ///   - lhs: One master.
    ///   - rhs: The other.
    /// - Returns: `true` when `lhs` wins.
    public static func isBetter(_ lhs: PTPForeignTimeTransmitter, _ rhs: PTPForeignTimeTransmitter) -> Bool {
        let left = rank(lhs.announce)
        let right = rank(rhs.announce)
        return left != right
            ? left.lexicographicallyPrecedes(right)
            : (lhs.announce.stepsRemoved, lhs.port) < (rhs.announce.stepsRemoved, rhs.port)
    }

    private static func rank(_ announce: PTPAnnounce) -> [UInt64] {
        [
            UInt64(announce.grandmasterPriority1),
            UInt64(announce.grandmasterClockQuality.clockClass),
            UInt64(announce.grandmasterClockQuality.clockAccuracy),
            UInt64(announce.grandmasterClockQuality.offsetScaledLogVariance),
            UInt64(announce.grandmasterPriority2),
            announce.grandmasterIdentity,
        ]
    }
}
