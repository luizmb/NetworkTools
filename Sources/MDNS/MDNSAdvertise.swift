// SPDX-License-Identifier: Apache-2.0

import FP
import Hourglass
import ReactiveConcurrency
import UDP

public extension MDNS {
    /// Advertises `advertisement` until `stop` emits: probes for its names (renaming on
    /// conflict), announces, answers queries, then sends goodbyes and finishes.
    ///
    /// Waits for its world; nothing is bound until subscribed. Port 5353 is shared
    /// (`reuseAddress`), so a querier or another responder on the same host keeps working; on a
    /// Linux host already running Avahi, both will answer for their own records.
    /// - Parameters:
    ///   - advertisement: The host, its addresses and its services.
    ///   - configuration: Timing and TTLs; set `probeDelay` from
    ///     ``MDNSResponderConfiguration/randomProbeDelay()`` at the boundary.
    ///   - stop: Emits once to withdraw the records and finish.
    /// - Returns: Diagnostics and the responder's events.
    static func advertise(
        _ advertisement: MDNSAdvertisement,
        configuration: MDNSResponderConfiguration = .standard,
        until stop: Publisher<Void, Never>
    ) -> Reader<MDNSWorld, Publisher<Either<MDNSDiagnostic, MDNSResponderEvent>, MDNSError>> {
        Reader { world in
            world.transport.bind(binding(interface: world.interface))
                .mapError(MDNSError.transport)
                .flatMap { socket in
                    Publisher.now(clock: world.clock)
                        .map { $0.offset }
                        .setFailureType(to: MDNSError.self)
                        .flatMap { start in
                            respond(
                                MDNSResponder.initial(advertisement, configuration: configuration, at: start),
                                configuration,
                                stop: stop,
                                socket: socket,
                                world: world
                            )
                        }
                }
        }
    }

    // MARK: - Runtime

    private static func respond(
        _ initial: MDNSResponderState,
        _ configuration: MDNSResponderConfiguration,
        stop: Publisher<Void, Never>,
        socket: UDPSocket,
        world: MDNSWorld
    ) -> Publisher<Either<MDNSDiagnostic, MDNSResponderEvent>, MDNSError> {
        let step = MDNSResponder.step(configuration)
        let ticks = Publisher<AnyClock<Duration>.Instant, Never>.timer(every: configuration.tick, clock: world.clock)
            .map { Either<MDNSDiagnostic, MDNSResponderInput>.right(.tick(at: $0.offset)) }
            .setFailureType(to: MDNSError.self)
        let stopping = stop.first()
            .flatMap { _ in Publisher.now(clock: world.clock)
                .map { $0.offset }
            }
            .map { Either<MDNSDiagnostic, MDNSResponderInput>.right(.stop(at: $0)) }
            .setFailureType(to: MDNSError.self)
        let received = socket.receive
            .mapError(MDNSError.transport)
            .flatMap { datagram -> Publisher<Either<MDNSDiagnostic, MDNSResponderInput>, MDNSError> in
                switch DNSCodec.decoder.run(datagram.payload) {
                case let .success(message):
                    Publisher.now(clock: world.clock)
                        .map { .right(.received(message, from: datagram.remote, at: $0.offset)) }
                        .setFailureType(to: MDNSError.self)
                case let .failure(error):
                    .just(.left(.undecodable(datagram, error)))
                }
            }
        return Publisher.merge([ticks, received, stopping])
            .scan(ResponderTransition(state: initial, output: .left(nil), wasStopped: false)) { previous, input in
                switch input {
                case let .left(diagnostic):
                    ResponderTransition(state: previous.state, output: .left(diagnostic), wasStopped: previous.state.phase == .stopped)
                case let .right(input):
                    ResponderTransition(
                        stepped: step(input).run(previous.state),
                        wasStopped: previous.state.phase == .stopped
                    )
                }
            }
            .prefix { !$0.wasStopped }
            .flatMap { transition -> Publisher<Either<MDNSDiagnostic, MDNSResponderEvent>, MDNSError> in
                switch transition.output {
                case let .left(diagnostic):
                    Publisher.sequence(diagnostic.map { [Either.left($0)] } ?? []).setFailureType(to: MDNSError.self)
                case let .right(output):
                    send(output.messages, on: socket).map { diagnostics in
                        diagnostics.map(Either.left) + output.events.map(Either.right)
                    }
                    .flatMap { Publisher.sequence($0).setFailureType(to: MDNSError.self) }
                }
            }
    }

    private static func send(_ messages: [MDNSOutgoing], on socket: UDPSocket) -> Publisher<[MDNSDiagnostic], MDNSError> {
        Publisher<MDNSDiagnostic?, Never>.merge(messages.map { outgoing in
            switch DNSCodec.encoder.run(outgoing.message) {
            case let .success(payload):
                socket.send(Datagram(remote: outgoing.destination, payload: payload))
                    .map { MDNSDiagnostic?.none }
                    .catch { .just(MDNSDiagnostic.sendFailed(outgoing.message, $0)) }
            case let .failure(error):
                .just(MDNSDiagnostic.unencodable(outgoing.message, error))
            }
        })
        .collect()
        .map { $0.compactMap { $0 } }
        .setFailureType(to: MDNSError.self)
    }
}

/// One step of the session: the state after it, what it produced, and whether the responder had
/// already stopped before it (the stream ends at the first such step, after the goodbyes went out).
private struct ResponderTransition: Sendable {
    let state: MDNSResponderState
    let output: Either<MDNSDiagnostic?, MDNSResponderOutput>
    let wasStopped: Bool

    init(state: MDNSResponderState, output: Either<MDNSDiagnostic?, MDNSResponderOutput>, wasStopped: Bool) {
        self.state = state
        self.output = output
        self.wasStopped = wasStopped
    }

    init(stepped: (MDNSResponderOutput, MDNSResponderState), wasStopped: Bool) {
        self.init(state: stepped.1, output: .right(stepped.0), wasStopped: wasStopped)
    }
}
