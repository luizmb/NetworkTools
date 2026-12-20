// SPDX-License-Identifier: Apache-2.0

#if canImport(Network) || os(Linux) || os(Android)
import BonjourService
import FP
import Hourglass
import PTPIP
import ReactiveConcurrency
import TCP

/// What discovery needs from the outside world: only effects.
public struct SonyDiscoveryWorld: Sendable {
    /// Browses and resolves `_ptp._tcp`.
    public let bonjour: BonjourWorld
    /// Opens the probe's PTP/IP handshake, and draws its GUID.
    public let ptpip: PTPIPWorld
    /// The wired interfaces present, each time they change.
    public let usbInterfaces: Publisher<[SonyUSBInterface], Never>
    /// Times the probes out.
    public let clock: AnyClock<Duration>

    public init(bonjour: BonjourWorld, ptpip: PTPIPWorld, usbInterfaces: Publisher<[SonyUSBInterface], Never>, clock: AnyClock<Duration>) {
        self.bonjour = bonjour
        self.ptpip = ptpip
        self.usbInterfaces = usbInterfaces
        self.clock = clock
    }
}

/// A Sony discovery entry point: a `Reader` over ``SonyDiscoveryWorld`` producing a `Publisher`.
public typealias SonyDiscovery<Output: Sendable, Failure: Error> = Reader<SonyDiscoveryWorld, Publisher<Output, Failure>>

public extension SonyDiscovery<SonyDiscoveryEvent, Never> {
    /// Finds Sony cameras on the network and behind USB tethering, and reports when they go away.
    ///
    /// Bonjour finds cameras advertising `_ptp._tcp`. For each wired interface that appears, a PTP/IP
    /// handshake is tried at ``SonyDiscoveryMachine/candidates(for:)``; a camera that answers within
    /// `probeTimeout` is found. Runs until cancelled.
    /// - Parameters:
    ///   - name: The name the probe gives cameras.
    ///   - probeTimeout: How long a probe waits for an answer.
    static func discover(name: String = "NetworkTools", probeTimeout: Duration = .seconds(3)) -> SonyDiscovery<SonyDiscoveryEvent, Never> {
        Reader { world in
            bonjourSightings(world)
                .merge(with: usbSightings(world, name: name, timeout: probeTimeout))
                .scan((found: [SonyDiscoveredCamera](), events: [SonyDiscoveryEvent]())) { fold, sighting in
                    let (events, found) = SonyDiscoveryMachine.events(sighting).run(fold.found)
                    return (found: found, events: events)
                }
                .flatMap { Publisher<SonyDiscoveryEvent, Never>.sequence($0.events) }
        }
    }

    /// Bonjour's `_ptp._tcp` services, resolved to an address.
    internal static func bonjourSightings(_ world: SonyDiscoveryWorld) -> Publisher<SonyDiscoverySighting, Never> {
        Bonjour.browse(serviceType: "_ptp._tcp")
            .run(world.bonjour)
            .tryCatch { _ in Publisher<BonjourBrowseEvent, Never>.empty() }
            // Merged: each resolve may wait for its timeout, and must not hold up the next camera.
            .mergeMap { event -> Publisher<SonyDiscoverySighting, Never> in
                switch event {
                case let .found(service),
                     let .updated(_, service): resolved(service, world)
                case let .removed(service): .just(.serviceGone(name: service.name))
                }
            }
    }

    internal static func resolved(
        _ service: BonjourServiceInfo,
        _ world: SonyDiscoveryWorld
    ) -> Publisher<SonyDiscoverySighting, Never> {
        Bonjour.resolve(service)
            .run(world.bonjour)
            .tryCatch { _ in Publisher<ResolvedServiceInfo, Never>.empty() }
            .compactMap { info in
                (info.ips.first ?? info.host).map { host in
                    let endpoint = TCPEndpoint(host: host, port: info.port ?? ptpIPPort)
                    return .seen(SonyDiscoveredCamera(name: service.name, endpoint: endpoint, method: .bonjour))
                }
            }
    }

    /// A probe at each candidate address of every wired interface that appears.
    internal static func usbSightings(
        _ world: SonyDiscoveryWorld,
        name: String,
        timeout: Duration
    ) -> Publisher<SonyDiscoverySighting, Never> {
        world.usbInterfaces
            .scan((seen: Set<SonyUSBInterface>(), added: [SonyUSBInterface](), removed: [SonyUSBInterface]())) { fold, current in
                let (change, seen) = SonyDiscoveryMachine.changes(current).run(fold.seen)
                return (seen: seen, added: change.added, removed: change.removed)
            }
            // Merged: a probe may wait for its timeout, and must not hold up later interface changes.
            .mergeMap { change in
                let gone = Publisher<SonyDiscoverySighting, Never>.sequence(change.removed.map { .interfaceGone(name: $0.name) })
                let probes = change.added.flatMap { interface in
                    SonyDiscoveryMachine.candidates(for: interface).map { host in
                        probe(host: host, on: interface, name: name, timeout: timeout, world)
                    }
                }
                return gone.merge(with: Publisher.merge(probes))
            }
    }

    /// A PTP/IP handshake at `host`: a camera if it answers in time, nothing otherwise.
    internal static func probe(
        host: String,
        on interface: SonyUSBInterface,
        name: String,
        timeout: Duration,
        _ world: SonyDiscoveryWorld
    ) -> Publisher<SonyDiscoverySighting, Never> {
        let endpoint = TCPEndpoint(host: host, port: ptpIPPort)
        return PTPIPIdentity.generate(name: name)
            .run(world.ptpip)
            .setFailureType(to: PTPIPError.self)
            .flatMap { identity in
                PTPIP.session(to: endpoint, identity: identity, operations: .empty())
                    .run(world.ptpip)
            }
            .compactMap(\.opened)
            .first()
            .timeout(timeout, clock: world.clock, error: .closedBeforeOpen(.command))
            .map { peer in
                .seen(SonyDiscoveredCamera(
                    name: peer.identity.name.isEmpty ? host : peer.identity.name,
                    endpoint: endpoint,
                    method: .usb(interface: interface.name)
                ))
            }
            .tryCatch { _ in Publisher<SonyDiscoverySighting, Never>.empty() }
    }
}
#endif
