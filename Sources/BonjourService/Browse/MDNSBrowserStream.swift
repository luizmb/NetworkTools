// SPDX-License-Identifier: Apache-2.0

#if !canImport(Network) && canImport(MDNS) && canImport(UDPNIO)
import Foundation
import FP
import Hourglass
import MDNS
import ReactiveConcurrency
import UDP
import UDPNIO

/// The effects Bonjour needs on Linux and Android: the mDNS session's UDP transport and clock.
/// Apple platforms have their own `BonjourWorld` (browser and resolver factories); the
/// functions that take it have the same names and shapes on every platform.
public typealias BonjourWorld = MDNSWorld

public extension MDNSWorld {
    /// The world over SwiftNIO UDP and a real clock, for ``bonjourBrowserStream(serviceType:domain:configuration:)``
    /// and ``bonjourResolve(_:timeout:configuration:)`` on Linux and Android.
    ///
    /// ```swift
    /// let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    /// let world = BonjourWorld.nio(UDPNIOWorld(group: group), clock: ContinuousClock())
    /// bonjourBrowserStream(serviceType: "_airplay._tcp").runReader(world)
    /// ```
    /// - Parameters:
    ///   - udp: The event loop group the socket runs on.
    ///   - clock: The clock timers run on.
    /// - Returns: The world.
    static func nio<C: Clock>(_ udp: UDPNIOWorld, clock: C) -> MDNSWorld where C.Duration == Duration {
        MDNSWorld(transport: UDPTransport.nio.runReader(udp), clock: clock.eraseToAnyClock())
    }
}

/// Browses for Bonjour services with the library's mDNS querier (Linux and Android).
///
/// Same events as the Network.framework version on Apple platforms: `.found` when an instance's
/// PTR record arrives, `.updated` when its TXT record changes, `.removed` on a goodbye packet or
/// when its record expires. The mDNS session's diagnostics (undecodable datagrams, failed sends)
/// never interrupt the browse; `BonjourBrowseEvent` has no case for them, so they are dropped
/// here. Use `MDNS.browse` directly to observe them.
/// - Parameters:
///   - serviceType: E.g. `"_airplay._tcp"` or `"_airplay._tcp."`.
///   - domain: The domain; `nil` means `local.`.
///   - configuration: The query timing.
/// - Returns: The browse events, once run with a ``BonjourWorld`` (the UDP transport and
///   clock). A failure (e.g. port 5353 cannot be bound) completes the stream
///   with ``BonjourBrowseError/didNotSearch(error:)`` wrapping an `MDNSError`.
public func bonjourBrowserStream(
    serviceType: String,
    domain: String? = nil,
    configuration: MDNSQuerierConfiguration = .standard
) -> Reader<BonjourWorld, Publisher<BonjourBrowseEvent, Error>> {
    let type = DNSName(serviceType)
    let domainName = DNSName(domain ?? "local.")
    let info = { @Sendable (instance: MDNSServiceInstance) in
        BonjourServiceInfo(name: instance.instanceName, type: type.description, domain: domainName.description, txt: instance.txt)
    }
    return MDNS.browse(serviceType: DNSName(labels: type.labels + domainName.labels), configuration: configuration)
        .map { session in
            session
                .compactMap { $0.right }
                .map { $0.map(info) }
                .scan((previous: [BonjourServiceInfo](), changes: [ListChange<BonjourServiceInfo>]())) { acc, current in
                    (previous: current, changes: ListChange.changes(from: acc.previous, to: current, id: \.name))
                }
                .flatMap { Publisher.sequence($0.changes.map(BonjourBrowseEvent.init)).setFailureType(to: MDNSError.self) }
                .mapError { BonjourBrowseError.didNotSearch(error: $0) as Error }
        }
}

/// Resolves a ``BonjourServiceInfo`` to its host, port, IP addresses and TXT record with the
/// library's mDNS querier (Linux and Android).
/// - Parameters:
///   - service: The service to resolve, typically from a ``bonjourBrowserStream(serviceType:domain:configuration:)`` event.
///   - timeout: Maximum time (seconds) to wait. If the port and an address are known by then but
///     the TXT record is not, the result has `txt == nil`.
///   - configuration: The query timing.
/// - Returns: Once run with a ``BonjourWorld``, the resolved service, or an `MDNSError` (`.timedOut`, `.transport`).
public func bonjourResolve(
    _ service: BonjourServiceInfo,
    timeout: TimeInterval = 5,
    configuration: MDNSQuerierConfiguration = .standard
) -> Reader<BonjourWorld, Publisher<ResolvedServiceInfo, Error>> {
    let instance = DNSName(labels: [service.name] + DNSName(service.type).labels + DNSName(service.domain).labels)
    return MDNS.resolve(instance: instance, timeout: .milliseconds(Int64(timeout * 1_000)), configuration: configuration)
        .map { session in
            session
                .map { resolved in
                    ResolvedServiceInfo(
                        name: service.name,
                        type: service.type,
                        domain: service.domain,
                        host: resolved.host?.description,
                        port: resolved.port,
                        ips: resolved.addresses,
                        txt: resolved.txt
                    )
                }
                .mapError { $0 as Error }
        }
}

private extension BonjourBrowseEvent {
    init(_ change: ListChange<BonjourServiceInfo>) {
        switch change {
        case let .added(info): self = .found(info)
        case let .removed(info): self = .removed(info)
        case let .changed(old, new): self = .updated(from: old, to: new)
        }
    }
}
#endif
