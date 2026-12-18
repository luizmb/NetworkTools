// SPDX-License-Identifier: Apache-2.0

import FP
import Hourglass
import ReactiveConcurrency
import UDP

/// The effects a PTP session needs, supplied at the application's boundary through `Reader`.
public struct PTPWorld: Sendable {
    /// Opens the event and general sockets.
    public let transport: UDPTransport
    /// Times the session: ticks, and the local time of messages that arrive without a clock
    /// timestamp. It must be the clock the transport stamps datagrams with, so that every local
    /// time is on one timeline.
    public let clock: AnyClock<Duration>

    /// Creates a world.
    /// - Parameters:
    ///   - transport: Opens the sockets.
    ///   - clock: The session's local clock.
    public init(transport: UDPTransport, clock: AnyClock<Duration>) {
        self.transport = transport
        self.clock = clock
    }
}

/// Where a session listens and sends.
public struct PTPNetwork: Sendable, Hashable {
    /// The event port (319).
    public let eventPort: UInt16
    /// The general port (320).
    public let generalPort: UInt16
    /// A multicast group to join, such as `224.0.1.129` for a standard multicast master; `nil`
    /// for unicast only, as AirPlay uses.
    public let multicastGroup: String?

    /// Creates a network setting.
    /// - Parameters:
    ///   - eventPort: The event port.
    ///   - generalPort: The general port.
    ///   - multicastGroup: A group to join, or `nil`.
    public init(eventPort: UInt16 = 319, generalPort: UInt16 = 320, multicastGroup: String? = nil) {
        self.eventPort = eventPort
        self.generalPort = generalPort
        self.multicastGroup = multicastGroup
    }

    /// Ports 319 and 320, unicast. Binding them needs root, or `CAP_NET_BIND_SERVICE` on Linux.
    public static let standard = PTPNetwork()

    func port(_ port: PTPPort) -> UInt16 {
        switch port {
        case .event: eventPort
        case .general: generalPort
        }
    }

    func binding(_ port: PTPPort) -> UDPBinding {
        UDPBinding(
            host: "0.0.0.0",
            port: self.port(port),
            reuseAddress: true,
            broadcast: false,
            multicast: multicastGroup.map { UDPMulticast(groups: [$0], ttl: 1, loopback: false) }
        )
    }
}

/// Why a session stopped.
public enum PTPSessionError: Error, Sendable, Hashable {
    /// A socket couldn't be opened, or failed.
    case transport(UDPError)
}

/// Something that went wrong without stopping the session.
public enum PTPDiagnostic: Sendable, Hashable {
    /// A datagram that isn't a PTP message.
    case undecodable(Datagram, PTPDecodingError)
    /// A message the codec couldn't write.
    case unencodable(PTPMessage, PTPEncodingError)
    /// A send that failed.
    case sendFailed(PTPOutgoing, UDPError)
}

/// Runs the PTP state machines on the event and general ports.
public enum PTPSession {
    /// A master: Syncs, Follow_Ups and Announces to the peers, Delay_Resp to their Delay_Req.
    /// - Parameters:
    ///   - configuration: What it announces, and how often.
    ///   - network: The ports.
    ///   - peers: The hosts to send to, as they change (AirPlay's `SETPEERS`).
    /// - Returns: Diagnostics and the master's state after each step, waiting for their world.
    public static func timeTransmitter(
        _ configuration: PTPTimeTransmitterConfiguration,
        network: PTPNetwork = .standard,
        peers: Publisher<[String], Never>
    ) -> Reader<PTPWorld, Publisher<Either<PTPDiagnostic, PTPTimeTransmitterState>, PTPSessionError>> {
        Reader { world in
            sockets(network, world).flatMap { sockets in
                run(
                    PTPTimeTransmitterState(),
                    step: PTPTimeTransmitter.step(configuration),
                    inputs: [
                        peers.map(PTPTimeTransmitterInput.peers).map(Either.right).setFailureType(to: PTPSessionError.self),
                        ticks(every: interval(log: configuration.logSyncInterval), world).map { .right(.tick($0)) },
                        received(on: sockets, world).map { $0.map(PTPTimeTransmitterInput.received) },
                    ],
                    report: { _, state in [state] },
                    sockets: sockets,
                    network: network
                )
            }
        }
    }

    /// A receiver: follows the best master it hears and measures its clock.
    /// - Parameters:
    ///   - configuration: How it behaves.
    ///   - network: The ports.
    /// - Returns: Diagnostics and the receiver's events, waiting for their world.
    public static func timeReceiver(
        _ configuration: PTPTimeReceiverConfiguration,
        network: PTPNetwork = .standard
    ) -> Reader<PTPWorld, Publisher<Either<PTPDiagnostic, PTPTimeReceiverEvent>, PTPSessionError>> {
        Reader { world in
            sockets(network, world).flatMap { sockets in
                run(
                    PTPTimeReceiverState(),
                    step: PTPTimeReceiver.step(configuration),
                    inputs: [
                        ticks(every: .seconds(1), world).map { .right(.tick($0)) },
                        received(on: sockets, world).map { $0.map(PTPTimeReceiverInput.received) },
                    ],
                    report: { events, _ in events },
                    sockets: sockets,
                    network: network
                )
            }
        }
    }

    /// The master's clock as a receiver measures it: a new ``PTPClock`` with every measurement.
    /// - Parameters:
    ///   - configuration: How the receiver behaves.
    ///   - network: The ports.
    /// - Returns: The clocks, waiting for their world; diagnostics are dropped.
    public static func clock(
        _ configuration: PTPTimeReceiverConfiguration,
        network: PTPNetwork = .standard
    ) -> Reader<PTPWorld, Publisher<PTPClock, PTPSessionError>> {
        Reader { world in
            timeReceiver(configuration, network: network)
                .runReader(world)
                .compactMap { $0.right.flatMap(PTPTimeReceiverEvent.prism.measured.preview) }
                .map { PTPClock(local: world.clock, offset: $0.offset) }
        }
    }

    // MARK: - Runtime

    private struct Sockets: Sendable {
        let event: UDPSocket
        let general: UDPSocket

        func socket(_ port: PTPPort) -> UDPSocket {
            switch port {
            case .event: event
            case .general: general
            }
        }
    }

    private struct Transition<State: Sendable, Report: Sendable>: Sendable {
        let state: State
        let output: Either<PTPDiagnostic, (sends: [PTPOutgoing], reports: [Report])>
    }

    private static func sockets(_ network: PTPNetwork, _ world: PTPWorld) -> Publisher<Sockets, PTPSessionError> {
        world.transport.bind(network.binding(.event))
            .flatMap { event in world.transport.bind(network.binding(.general)).map { Sockets(event: event, general: $0) } }
            .mapError(PTPSessionError.transport)
    }

    private static func run<State: Sendable, Input: Sendable, Event: Sendable & Hashable, Report: Sendable>(
        _ initial: State,
        step: @escaping @Sendable (Input) -> Stateful<State, PTPStep<Event>>,
        inputs: [Publisher<Either<PTPDiagnostic, Input>, PTPSessionError>],
        report: @escaping @Sendable ([Event], State) -> [Report],
        sockets: Sockets,
        network: PTPNetwork
    ) -> Publisher<Either<PTPDiagnostic, Report>, PTPSessionError> {
        Publisher.merge(inputs)
            .scan(Transition<State, Report>(state: initial, output: .right((sends: [], reports: [])))) { previous, input in
                switch input {
                case let .left(diagnostic):
                    return Transition(state: previous.state, output: .left(diagnostic))
                case let .right(input):
                    let (result, state) = step(input).runStateful(previous.state)
                    return Transition(state: state, output: .right((sends: result.sends, reports: report(result.events, state))))
                }
            }
            .flatMap(maxPublishers: 1) { transition in
                switch transition.output {
                case let .left(diagnostic):
                    .just(.left(diagnostic))
                case let .right(output):
                    send(output.sends, on: sockets, network).flatMap { diagnostics in
                        Publisher.sequence(diagnostics.map(Either.left) + output.reports.map(Either.right))
                            .setFailureType(to: PTPSessionError.self)
                    }
                }
            }
    }

    /// The session clock, read when subscribed: a one-shot effect, not a value captured early.
    private static func now(_ clock: AnyClock<Duration>) -> Publisher<Duration, Never> {
        Publisher { continuation in continuation.yield(clock.now.offset) }
    }

    /// A tick now, then one every `tick`.
    private static func ticks(every tick: Duration, _ world: PTPWorld) -> Publisher<Duration, PTPSessionError> {
        now(world.clock)
            .append(Publisher<AnyClock<Duration>.Instant, Never>.timer(every: tick, clock: world.clock).map(\.offset))
            .setFailureType(to: PTPSessionError.self)
    }

    /// Messages from both sockets, stamped with their local arrival time: the transport's clock
    /// stamp when it has one, otherwise the session clock when the message is read.
    private static func received(
        on sockets: Sockets,
        _ world: PTPWorld
    ) -> Publisher<Either<PTPDiagnostic, (PTPMessage, from: String, at: Duration)>, PTPSessionError> {
        sockets.event.receive.merge(with: sockets.general.receive)
            .mapError(PTPSessionError.transport)
            .flatMap(maxPublishers: 1) { datagram in
                switch PTPCodec.decoder.run(datagram.payload) {
                case let .success(message):
                    arrival(of: datagram, world.clock)
                        .map { .right((message, from: datagram.remote.host, at: $0)) }
                        .setFailureType(to: PTPSessionError.self)
                case let .failure(error):
                    .just(.left(.undecodable(datagram, error)))
                }
            }
    }

    private static func arrival(of datagram: Datagram, _ clock: AnyClock<Duration>) -> Publisher<Duration, Never> {
        switch datagram.receivedAt {
        case let .clock(time): .just(time)
        case .kernel,
             .none: now(clock)
        }
    }

    /// Sends every message in order, collecting what failed as diagnostics.
    private static func send(
        _ sends: [PTPOutgoing],
        on sockets: Sockets,
        _ network: PTPNetwork
    ) -> Publisher<[PTPDiagnostic], PTPSessionError> {
        Publisher<PTPOutgoing, Never>
            .sequence(sends)
            .flatMap(maxPublishers: 1) { outgoing -> Publisher<PTPDiagnostic?, Never> in
                switch PTPCodec.encoder.run(outgoing.message) {
                case let .success(payload):
                    sockets.socket(outgoing.port)
                        .send(Datagram(remote: UDPEndpoint(host: outgoing.host, port: network.port(outgoing.port)), payload: payload))
                        .map { PTPDiagnostic?.none }
                        .catch { .just(PTPDiagnostic.sendFailed(outgoing, $0)) }
                case let .failure(error):
                    .just(PTPDiagnostic.unencodable(outgoing.message, error))
                }
            }
            .collect()
            .map { $0.compactMap(\.self) }
            .setFailureType(to: PTPSessionError.self)
    }
}
