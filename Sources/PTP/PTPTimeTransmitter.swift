// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// How a master port behaves, and what it announces.
@Lenses(init: .public)
public struct PTPTimeTransmitterConfiguration: Sendable, Hashable {
    /// This port; its clock identity is also the grandmaster identity announced.
    public var identity: PTPPortIdentity
    /// The PTP domain.
    public var domain: UInt8 = 0
    /// The announced priority 1 (lower wins).
    public var priority1: UInt8 = 128
    /// The announced priority 2 (lower wins).
    public var priority2: UInt8 = 128
    /// The announced clock quality.
    public var clockQuality: PTPClockQuality = .init()
    /// The announced time source (`0xA0`, internal oscillator).
    public var timeSource: UInt8 = 0xA0
    /// The announced offset between TAI and UTC, in seconds.
    public var currentUTCOffset: Int16 = 37
    /// The flags on Announce messages.
    public var announceFlags: PTPFlags = [.ptpTimescale]
    /// Sync every `2^logSyncInterval` seconds (−3: eight a second).
    public var logSyncInterval: Int8 = -3
    /// Announce every `2^logAnnounceInterval` seconds.
    public var logAnnounceInterval: Int8 = 0
    /// PTP time when the local clock reads zero; the master's time is the local time plus this.
    public var origin: Duration = .zero
}

/// What a master port knows.
@Lenses(init: .public)
public struct PTPTimeTransmitterState: Sendable, Hashable {
    /// The hosts it sends to (unicast, as AirPlay does).
    public var peers: [String] = []
    /// When the next Sync is due (local time); `nil` sends at the next tick.
    public var nextSync: Duration?
    /// When the next Announce is due (local time); `nil` sends at the next tick.
    public var nextAnnounce: Duration?
    /// The next Sync's sequence ID.
    public var syncSequence: UInt16 = 0
    /// The next Announce's sequence ID.
    public var announceSequence: UInt16 = 0
}

/// What a master port is told.
public enum PTPTimeTransmitterInput: Sendable, Hashable {
    /// Send to these hosts from now on.
    case peers([String])
    /// Time passed: Syncs and Announces that are due go out.
    case tick(Duration)
    /// A message arrived from `host` at `at` (local time).
    case received(PTPMessage, from: String, at: Duration)
}

/// An ordinary clock in the master state, as a pure step: two-step Syncs and Announces to every
/// peer on schedule, and a Delay_Resp to every Delay_Req.
///
/// A Sync's precise origin time (in its Follow_Up) is the local time of the tick that sent it, so
/// the driver should send at once.
public enum PTPTimeTransmitter {
    /// One step.
    /// - Parameter configuration: How the port behaves.
    /// - Returns: For each input, the messages to send, threading the state.
    public static func step(_ configuration: PTPTimeTransmitterConfiguration)
    -> @Sendable (PTPTimeTransmitterInput) -> Stateful<PTPTimeTransmitterState, PTPStep<Never>> {
        { input in
            Stateful { state in
                switch input {
                case let .peers(peers):
                    state.peers = peers
                    state.nextSync = nil
                    state.nextAnnounce = nil
                    return PTPStep()
                case let .tick(now):
                    return sync(at: now, configuration, &state) <> announce(at: now, configuration, &state)
                case let .received(message, host, at):
                    return respond(to: message, from: host, at: at, configuration)
                }
            }
        }
    }

    /// The master's time for a local time.
    /// - Parameters:
    ///   - local: The local time.
    ///   - configuration: Where PTP time starts.
    /// - Returns: The timestamp.
    public static func time(_ local: Duration, _ configuration: PTPTimeTransmitterConfiguration) -> PTPTimestamp {
        PTPTimestamp.iso.get(configuration.origin + local)
    }

    private static func sync(
        at now: Duration,
        _ configuration: PTPTimeTransmitterConfiguration,
        _ state: inout PTPTimeTransmitterState
    ) -> PTPStep<Never> {
        guard !state.peers.isEmpty, state.nextSync.map({ now >= $0 }) ?? true else { return PTPStep() }
        let header = PTPHeader.outgoing(
            from: configuration.identity,
            domain: configuration.domain,
            sequenceID: state.syncSequence,
            logMessageInterval: configuration.logSyncInterval
        )
        let time = time(now, configuration)
        let sync = PTPMessage(header: header.with(flags: [.twoStep]), body: .sync(originTimestamp: time))
        let followUp = PTPMessage(header: header, body: .followUp(preciseOriginTimestamp: time))
        state.syncSequence &+= 1
        state.nextSync = now + interval(log: configuration.logSyncInterval)
        return PTPStep(sends: state.peers.flatMap { [PTPOutgoing(message: sync, host: $0), PTPOutgoing(message: followUp, host: $0)] })
    }

    private static func announce(
        at now: Duration,
        _ configuration: PTPTimeTransmitterConfiguration,
        _ state: inout PTPTimeTransmitterState
    ) -> PTPStep<Never> {
        guard !state.peers.isEmpty, state.nextAnnounce.map({ now >= $0 }) ?? true else { return PTPStep() }
        let header = PTPHeader.outgoing(
            from: configuration.identity,
            domain: configuration.domain,
            sequenceID: state.announceSequence,
            flags: configuration.announceFlags,
            logMessageInterval: configuration.logAnnounceInterval
        )
        let body = PTPAnnounce(
            originTimestamp: time(now, configuration),
            currentUTCOffset: configuration.currentUTCOffset,
            grandmasterPriority1: configuration.priority1,
            grandmasterClockQuality: configuration.clockQuality,
            grandmasterPriority2: configuration.priority2,
            grandmasterIdentity: configuration.identity.clockIdentity,
            stepsRemoved: 0,
            timeSource: configuration.timeSource
        )
        state.announceSequence &+= 1
        state.nextAnnounce = now + interval(log: configuration.logAnnounceInterval)
        return PTPStep(sends: state.peers.map { PTPOutgoing(message: PTPMessage(header: header, body: .announce(body)), host: $0) })
    }

    private static func respond(
        to message: PTPMessage,
        from host: String,
        at now: Duration,
        _ configuration: PTPTimeTransmitterConfiguration
    ) -> PTPStep<Never> {
        guard message.header.domain == configuration.domain, case .delayRequest = message.body else { return PTPStep() }
        let response = PTPMessage(
            header: .outgoing(
                from: configuration.identity,
                domain: configuration.domain,
                sequenceID: message.header.sequenceID,
                correction: message.header.correction,
                logMessageInterval: 0
            ),
            body: .delayResponse(receiveTimestamp: time(now, configuration), requestingPortIdentity: message.header.sourcePortIdentity)
        )
        return PTPStep(sends: [PTPOutgoing(message: response, host: host)])
    }
}
