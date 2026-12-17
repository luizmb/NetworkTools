// SPDX-License-Identifier: Apache-2.0

#if !canImport(Network) && canImport(MDNS) && canImport(UDPNIO)
import Foundation
import FP
import Hourglass
import MDNS
import ReactiveConcurrency
import UDP
import UDPNIO

/// What Bonjour needs on Linux and Android, where it runs the library's own mDNS querier over
/// SwiftNIO UDP instead of the system's DNS-SD service.
public struct BonjourParameters: Sendable {
    /// The UDP transport and the clock.
    public let world: MDNSWorld
    /// The query timing.
    public let configuration: MDNSQuerierConfiguration

    /// Creates parameters from an mDNS world.
    /// - Parameters:
    ///   - world: The UDP transport and the clock.
    ///   - configuration: The query timing.
    public init(world: MDNSWorld, configuration: MDNSQuerierConfiguration) {
        self.world = world
        self.configuration = configuration
    }

    /// Parameters over SwiftNIO UDP and a real clock, with the standard RFC 6762 query timing.
    ///
    /// ```swift
    /// let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    /// let params = BonjourParameters.nio(UDPNIOWorld(group: group), clock: ContinuousClock())
    /// ```
    /// - Parameters:
    ///   - udp: The event loop group the socket runs on.
    ///   - clock: The clock timers run on.
    ///   - tick: How often timers are checked.
    /// - Returns: The parameters.
    public static func nio<C: Clock>(_ udp: UDPNIOWorld, clock: C, tick: Duration = .milliseconds(250)) -> BonjourParameters
    where C.Duration == Duration {
        BonjourParameters(
            world: MDNSWorld(transport: UDPTransport.nio.runReader(udp), clock: clock.eraseToAnyClock(), tick: tick),
            configuration: .standard
        )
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
///   - params: The UDP transport, clock and query timing.
/// - Returns: The browse events. A failure (e.g. port 5353 cannot be bound) completes the stream
///   with ``BonjourBrowseError/didNotSearch(error:)`` wrapping an `MDNSError`.
public func bonjourBrowserStream(
    serviceType: String,
    domain: String? = nil,
    params: BonjourParameters
) -> Publisher<BonjourBrowseEvent, Error> {
    let type = DNSName(serviceType)
    let domainName = DNSName(domain ?? "local.")
    let info = { @Sendable (instance: MDNSServiceInstance) in
        BonjourServiceInfo(name: instance.instanceName, type: type.description, domain: domainName.description, txt: instance.txt)
    }
    return MDNS.browse(serviceType: DNSName(labels: type.labels + domainName.labels), configuration: params.configuration)
        .runReader(params.world)
        .compactMap { $0.right }
        .map { $0.map(info) }
        .scan((previous: [BonjourServiceInfo](), changes: [ListChange<BonjourServiceInfo>]())) { acc, current in
            (previous: current, changes: ListChange.changes(from: acc.previous, to: current, id: \.name))
        }
        .flatMap { Publisher.sequence($0.changes.map(BonjourBrowseEvent.init)).setFailureType(to: MDNSError.self) }
        .mapError { BonjourBrowseError.didNotSearch(error: $0) as Error }
}

/// Resolves a ``BonjourServiceInfo`` to its host, port, IP addresses and TXT record with the
/// library's mDNS querier (Linux and Android).
/// - Parameters:
///   - service: The service to resolve, typically from a ``bonjourBrowserStream(serviceType:domain:params:)`` event.
///   - timeout: Maximum time (seconds) to wait. If the port and an address are known by then but
///     the TXT record is not, the result has `txt == nil`.
///   - params: The UDP transport, clock and query timing.
/// - Returns: The resolved service, or an `MDNSError` (`.timedOut`, `.transport`).
public func bonjourResolve(
    _ service: BonjourServiceInfo,
    timeout: TimeInterval = 5,
    params: BonjourParameters
) -> Publisher<ResolvedServiceInfo, Error> {
    let instance = DNSName(labels: [service.name] + DNSName(service.type).labels + DNSName(service.domain).labels)
    return MDNS.resolve(instance: instance, timeout: .milliseconds(Int64(timeout * 1_000)), configuration: params.configuration)
        .runReader(params.world)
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
