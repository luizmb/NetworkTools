// SPDX-License-Identifier: Apache-2.0

import FP
import Hourglass
import ReactiveConcurrency
import ReactiveConcurrencyTransformers
import UDP

/// The effects an mDNS session needs, supplied at the application's boundary through `Reader`,
/// and where they happen. Timing and other plain values are arguments (``MDNSQuerierConfiguration``).
public struct MDNSWorld: Sendable {
    /// Opens the multicast socket.
    public let transport: UDPTransport
    /// Times the session: input timestamps, ticks, query backoff, TTL expiry and resolve timeouts.
    /// Hourglass's `TestClock` / `ImmediateClock` make sessions deterministic in tests.
    public let clock: AnyClock<Duration>
    /// The IPv4 address of the network interface mDNS listens and sends on, or `nil` for the one
    /// the system picks. Name it when the machine has several, such as a Raspberry Pi with both
    /// Ethernet and Wi-Fi up, or a Mac on a VPN.
    public let interface: String?

    public init(transport: UDPTransport, clock: AnyClock<Duration>, interface: String? = nil) {
        self.transport = transport
        self.clock = clock
        self.interface = interface
    }
}

/// Why an mDNS session failed. Only failures that end the session live here; everything a
/// session survives is an ``MDNSDiagnostic`` on the success side.
public enum MDNSError: Error, Sendable, Hashable {
    /// The UDP socket could not be opened, or failed while receiving.
    case transport(UDPError)
    /// A resolve did not learn a port and an address in time.
    case timedOut
}

/// Something that went wrong without ending the session, reported as a value so a long-running
/// browse is never interrupted by one bad datagram or one failed send.
public enum MDNSDiagnostic: Sendable, Hashable {
    /// A datagram on port 5353 that is not a valid DNS message.
    case undecodable(Datagram, DNSDecodingError)
    /// A query that could not be encoded.
    case unencodable(DNSMessage, DNSEncodingError)
    /// A query that could not be sent; the next scheduled query retries.
    case sendFailed(DNSMessage, UDPError)
}

/// mDNS sessions over a ``MDNSWorld``: browse a service type or resolve an instance (RFC 6762,
/// RFC 6763), as a one-shot multicast querier on port 5353 over IPv4.
///
/// Session outputs are materialised as `Either<MDNSDiagnostic, A>`: diagnostics on the left,
/// values on the right, so the `Failure` side only carries what ends the session. Map the right
/// side with `PublisherTEither`; keep only the values with `.compactMap(\.right)`.
public enum MDNS {
    /// The IPv4 mDNS group and port.
    public static let group = UDPEndpoint(host: "224.0.0.251", port: 5_353)

    /// The socket mDNS needs on the interface the system picks: port 5353 shared with the system
    /// responder, the mDNS group joined, multicast TTL 255.
    public static let binding = binding(interface: nil)

    /// The socket mDNS needs, on one interface.
    /// - Parameter interface: The interface's IPv4 address, or `nil` for the system's choice.
    /// - Returns: Port 5353 shared with the system responder, the mDNS group joined on that
    ///   interface, multicast sent from it with TTL 255.
    public static func binding(interface: String?) -> UDPBinding {
        UDPBinding(
            host: "0.0.0.0",
            port: 5_353,
            reuseAddress: true,
            broadcast: false,
            multicast: UDPMulticast(groups: [group.host], ttl: 255, loopback: true, interface: interface)
        )
    }

    /// Runs a querier: binds the socket, multicasts the queries the state machine asks for, and
    /// emits the state after every received message and every tick, with diagnostics in between.
    /// - Parameters:
    ///   - query: What to look for.
    ///   - configuration: The query timing.
    /// - Returns: Diagnostics and querier states, waiting for their world.
    public static func session(
        _ query: MDNSQuery,
        configuration: MDNSQuerierConfiguration
    ) -> Reader<MDNSWorld, Publisher<Either<MDNSDiagnostic, MDNSQuerierState>, MDNSError>> {
        Reader { world in
            world.transport.bind(binding(interface: world.interface))
                .mapError(MDNSError.transport)
                .flatMap { socket in
                    Publisher.now(clock: world.clock)
                        .map { $0.offset }
                        .setFailureType(to: MDNSError.self)
                        .map { MDNSQuerier.initial(query, configuration: configuration, at: $0) }
                        .flatMap { initial in run(initial, configuration, socket: socket, world: world) }
                }
        }
    }

    /// Browses a service type.
    /// - Parameters:
    ///   - serviceType: E.g. `DNSName("_airplay._tcp.local")`.
    ///   - configuration: The query timing.
    /// - Returns: Diagnostics, and the known instances whenever they change.
    public static func browse(
        serviceType: DNSName,
        configuration: MDNSQuerierConfiguration
    ) -> Reader<MDNSWorld, Publisher<Either<MDNSDiagnostic, [MDNSServiceInstance]>, MDNSError>> {
        session(.browse(serviceType: serviceType), configuration: configuration).map { events in
            ReactiveConcurrencyTransformers.PublisherTEither(events.removeDuplicates(by: sameCache))
                .map(MDNSQuerier.services)
                .rawValue
                .removeDuplicates { previous, next in previous.right != nil && previous == next }
        }
    }

    /// Whether two querier states hold the same cache. Instances depend on the cache only, and an
    /// idle tick leaves it untouched (the very same buffer), so this skips rebuilding and comparing
    /// the instances for it. Diagnostics are never equal.
    private static func sameCache(
        _ previous: Either<MDNSDiagnostic, MDNSQuerierState>,
        _ next: Either<MDNSDiagnostic, MDNSQuerierState>
    ) -> Bool {
        switch (previous.right, next.right) {
        case let (previous?, next?): previous.cache == next.cache
        default: false
        }
    }

    /// Resolves one instance to its host, port, addresses and TXT record.
    /// - Parameters:
    ///   - instance: E.g. `DNSName(labels: ["Kitchen", "_airplay", "_tcp", "local"])`.
    ///   - timeout: How long to wait. If the port and an address are known by then but the TXT
    ///     record is not, the instance is returned without it.
    ///   - configuration: The query timing.
    /// - Returns: One instance, or ``MDNSError/timedOut``. Diagnostics are dropped: a resolve is
    ///   one answer, so only its outcome matters.
    public static func resolve(
        instance: DNSName,
        timeout: Duration,
        configuration: MDNSQuerierConfiguration
    ) -> Reader<MDNSWorld, Publisher<MDNSServiceInstance, MDNSError>> {
        session(.resolve(instance: instance), configuration: configuration).map { events in
            ReactiveConcurrencyTransformers.PublisherTEither(events)
                .map { MDNSQuerier.resolution($0, timeout: timeout) }
                .rawValue
                .compactMap { $0.right }
                .first { $0 != .pending }
                .flatMap { resolution in
                    MDNSResolution.prism.resolved.preview(resolution).map(Publisher.just) ?? .fail(.timedOut)
                }
        }
    }

    // MARK: - Runtime

    private static func run(
        _ initial: MDNSQuerierState,
        _ configuration: MDNSQuerierConfiguration,
        socket: UDPSocket,
        world: MDNSWorld
    ) -> Publisher<Either<MDNSDiagnostic, MDNSQuerierState>, MDNSError> {
        let step = MDNSQuerier.step(configuration)
        return Publisher.merge([ticks(every: configuration.tick, world), inputs(from: socket, clock: world.clock)])
            .scan(Transition(state: initial, output: .right([]))) { previous, input in
                switch input {
                case let .left(diagnostic): Transition(state: previous.state, output: .left(diagnostic))
                case let .right(input): Transition(step(input).run(previous.state))
                }
            }
            .flatMap { transition in
                switch transition.output {
                case let .left(diagnostic):
                    .just(.left(diagnostic))
                case let .right(messages):
                    multicast(messages, on: socket).flatMap { diagnostics in
                        Publisher.sequence(diagnostics.map(Either.left) + [.right(transition.state)]).setFailureType(to: MDNSError.self)
                    }
                }
            }
    }

    /// A tick now, then one every `tick`.
    private static func ticks(
        every tick: Duration,
        _ world: MDNSWorld
    ) -> Publisher<Either<MDNSDiagnostic, MDNSQuerierInput>, MDNSError> {
        Publisher<AnyClock<Duration>.Instant, Never>.timer(every: tick, clock: world.clock, firstTick: .immediately)
            .map { .right(.tick(at: $0.offset)) }
            .setFailureType(to: MDNSError.self)
    }

    /// Received datagrams: DNS messages stamped with the session clock, or a diagnostic.
    private static func inputs(
        from socket: UDPSocket,
        clock: AnyClock<Duration>
    ) -> Publisher<Either<MDNSDiagnostic, MDNSQuerierInput>, MDNSError> {
        socket.receive
            .mapError(MDNSError.transport)
            .flatMap { datagram in
                switch DNSCodec.decoder.run(datagram.payload) {
                case let .success(message):
                    Publisher.now(clock: clock).map { .right(.received(message, at: $0.offset)) }.setFailureType(to: MDNSError.self)
                case let .failure(error):
                    .just(.left(.undecodable(datagram, error)))
                }
            }
    }

    /// Sends every message, collecting what failed as diagnostics.
    private static func multicast(_ messages: [DNSMessage], on socket: UDPSocket) -> Publisher<[MDNSDiagnostic], MDNSError> {
        Publisher<MDNSDiagnostic?, Never>.merge(messages.map { message in
            switch DNSCodec.encoder.run(message) {
            case let .success(payload):
                socket.send(Datagram(remote: group, payload: payload))
                    .map { MDNSDiagnostic?.none }
                    .catch { .just(MDNSDiagnostic.sendFailed(message, $0)) }
            case let .failure(error):
                .just(MDNSDiagnostic.unencodable(message, error))
            }
        })
        .collect()
        .map { $0.compactMap { $0 } }
        .setFailureType(to: MDNSError.self)
    }
}

/// One step of the session fold: the state after an input, and what that input produced.
private struct Transition: Sendable {
    let state: MDNSQuerierState
    let output: Either<MDNSDiagnostic, [DNSMessage]>

    init(state: MDNSQuerierState, output: Either<MDNSDiagnostic, [DNSMessage]>) {
        self.state = state
        self.output = output
    }

    /// From a querier step's `run` result.
    init(_ stepped: ([DNSMessage], MDNSQuerierState)) {
        self.init(state: stepped.1, output: .right(stepped.0))
    }
}
