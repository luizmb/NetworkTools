// SPDX-License-Identifier: Apache-2.0

#if !canImport(Network) && canImport(MDNS) && canImport(UDPNIO)
import Foundation
import FP
import MDNS
import ReactiveConcurrency
import TCP

public extension Bonjour<BonjourListenEvent, BonjourListenError> {
    /// Listens for TCP connections on `port` and advertises them over Bonjour, with the library's mDNS
    /// responder (Linux and Android).
    ///
    /// Same arguments and events as the Network.framework version on Apple platforms. Every effect comes
    /// from ``BonjourWorld``: the TCP listener, the mDNS socket and clock, the host name and addresses,
    /// and the random number generator for the first probe's delay (which replaces
    /// `configuration.probeDelay`).
    ///
    /// The stream emits `.ready(port:)` once the socket listens, `.registered(name:)` once the responder
    /// has probed and announced (the name can differ from `serviceName` after a conflict), and
    /// `.newConnection` for each client. When `until` emits, the responder sends its goodbye packets and
    /// the stream emits `.unregistered` and finishes. Cancelling the subscription instead stops at once,
    /// without goodbyes: other hosts then drop the records when they expire.
    ///
    /// ```swift
    /// Bonjour.listen(serviceType: "_myapp._tcp", serviceName: "Kitchen", txt: ["v": "1"], until: quit)
    ///     .runReader(BonjourWorld.nio(UDPNIOWorld(group: group, clock: ContinuousClock())))
    /// ```
    ///
    /// - Parameters:
    ///   - serviceType: The DNS-SD service type, such as `_myapp._tcp`.
    ///   - serviceName: The instance name; `nil` uses the host name.
    ///   - port: The TCP port; 0 lets the system choose, reported by `.ready(port:)`.
    ///   - txt: The TXT record's key/value pairs.
    ///   - stop: Emits once to withdraw the service; the default never does.
    ///   - configuration: The responder's timing and TTLs.
    /// - Returns: A `Reader` that needs the ``BonjourWorld`` to listen.
    static func listen(
        serviceType: String,
        serviceName: String? = nil,
        port: UInt16 = 0,
        txt: [String: String] = [:],
        until stop: Publisher<Void, Never> = .empty(),
        configuration: MDNSResponderConfiguration = .standard
    ) -> Bonjour<BonjourListenEvent, BonjourListenError> {
        Reader { world in
            world.host.flatMap(maxPublishers: 1) { host in
                world.entropy.first().setFailureType(to: BonjourListenError.self).flatMap(maxPublishers: 1) { random in
                    world.listener.listen(port)
                        .mapError { BonjourListenError.failed(error: $0) }
                        .flatMap(maxPublishers: 1) { listening in
                            MDNS.advertise(
                                advertisement(serviceType, serviceName, port: listening.port, txt: txt, host: host),
                                configuration: MDNSResponderConfiguration.lens.probeDelay.set(
                                    configuration,
                                    MDNSResponderConfiguration.randomProbeDelay().runStateful(random).0
                                ),
                                until: stop
                            )
                            .runReader(world.mdns)
                            .compactMap { $0.right.flatMap(ListenStep.init) }
                            .mapError { BonjourListenError.failed(error: $0) }
                            .merge(with: listening.accepted
                                .map { ListenStep(event: .newConnection(BonjourConnection($0.connection)), isLast: false) }
                                .mapError { BonjourListenError.failed(error: $0) })
                            .prepend(ListenStep(event: .ready(port: listening.port), isLast: false))
                        }
                }
            }
            .prefix(through: \.isLast)
            .map(\.event)
        }
    }
}

/// What the responder advertises for one service on this host.
private func advertisement(
    _ serviceType: String,
    _ serviceName: String?,
    port: UInt16,
    txt: [String: String],
    host: BonjourHost
) -> MDNSAdvertisement {
    MDNSAdvertisement(
        host: host.name,
        addresses: host.addresses,
        services: [
            MDNSAdvertisedService(
                instance: serviceName ?? host.name,
                type: DNSName(labels: DNSName(serviceType).labels + ["local"]),
                port: port,
                txt: txt.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            ),
        ]
    )
}

private extension ListenStep {
    /// The responder events a listener reports; probing, answers and conflicts stay internal. The
    /// goodbye (`.stopped`) ends the stream, which closes the TCP listener.
    init?(_ event: MDNSResponderEvent) {
        switch event {
        case let .established(advertisement):
            guard let service = advertisement.services.first else { return nil }
            self.init(event: .registered(name: service.instance), isLast: false)
        case .stopped:
            self.init(event: .unregistered, isLast: true)
        case .probing,
             .renamed,
             .deferred,
             .conflict,
             .answered:
            return nil
        }
    }
}

private extension BonjourConnection {
    init(_ connection: TCPConnection) {
        self.init(
            receive: connection.receive.map { Data($0) }.mapError { $0 as Error },
            send: { data in connection.send([UInt8](data)).mapError { $0 as Error } },
            close: connection.close
        )
    }
}
#endif
