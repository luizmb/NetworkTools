// SPDX-License-Identifier: Apache-2.0

#if !canImport(Network) && canImport(MDNS) && canImport(UDPNIO)
import Foundation
import FP
import MDNS
import NIOCore
import ReactiveConcurrency
import TCP
import TCPNIO
import UDP
import UDPNIO

/// The machine as the network should know it: its host name (one label, without `.local`) and the
/// addresses its A and AAAA records carry.
public struct BonjourHost: Sendable, Hashable {
    /// The host label, such as `raspberrypi`.
    public let name: String
    /// IPv4 (4 bytes) and IPv6 (16 bytes) addresses.
    public let addresses: [[UInt8]]

    /// Creates a host identity.
    /// - Parameters:
    ///   - name: The host label.
    ///   - addresses: IPv4 and IPv6 addresses.
    public init(name: String, addresses: [[UInt8]]) {
        self.name = name
        self.addresses = addresses
    }
}

/// The effects Bonjour needs on Linux and Android, supplied at the application's boundary through
/// `Reader`. Apple platforms have their own `BonjourWorld` (Network.framework factories); the
/// functions that take it have the same names, arguments and events on every platform.
///
/// Nothing here runs by itself: each field is a value whose effect happens only when a Bonjour
/// publisher is subscribed, so tests replace any of them (an in-memory UDP link, a test clock, a
/// fixed host, a seeded random number generator).
public struct BonjourWorld: Sendable {
    /// The mDNS session's UDP transport and clock.
    public let mdns: MDNSWorld
    /// Accepts the TCP connections an advertised service receives.
    public let listener: TCPListener
    /// Reads the host name and addresses to advertise, on each subscription.
    public let host: Publisher<BonjourHost, BonjourListenError>
    /// The random number generator for the responder's random first-probe delay (RFC 6762 §8.1).
    /// `SystemRandomNumberGenerator` in production, a seeded `SplitMix64` in tests.
    public let entropy: Publisher<AnyRandomNumberGenerator, Never>

    /// Creates a world from its effects.
    /// - Parameters:
    ///   - mdns: The mDNS session's UDP transport and clock.
    ///   - listener: Accepts TCP connections.
    ///   - host: Reads the host name and addresses.
    ///   - entropy: The random number generator for probe delays.
    public init(
        mdns: MDNSWorld,
        listener: TCPListener,
        host: Publisher<BonjourHost, BonjourListenError>,
        entropy: Publisher<AnyRandomNumberGenerator, Never>
    ) {
        self.mdns = mdns
        self.listener = listener
        self.host = host
        self.entropy = entropy
    }
}

public extension BonjourWorld {
    /// The world over SwiftNIO (UDP for mDNS, TCP for the listener) on one event loop group, the
    /// machine's host name and network interfaces, and the system's random number generator.
    ///
    /// ```swift
    /// let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    /// let world = BonjourWorld.nio(UDPNIOWorld(group: group, clock: ContinuousClock().eraseToAnyClock()))
    /// Bonjour.browse(serviceType: "_airplay._tcp").run(world)
    /// ```
    ///
    /// On a machine with several networks up, name the one to use by its IPv4 address:
    /// `BonjourWorld.nio(udp, interface: "192.168.1.30")`.
    /// - Parameters:
    ///   - udp: The event loop group sockets run on, and the clock that both stamps datagrams and
    ///     times the mDNS querier and responder.
    ///   - interface: The IPv4 address of the interface mDNS uses, or `nil` for the system's choice.
    /// - Returns: The world.
    static func nio(_ udp: UDPNIOWorld, interface: String? = nil) -> BonjourWorld {
        BonjourWorld(
            mdns: MDNSWorld(transport: UDPTransport.nio.run(udp), clock: udp.clock, interface: interface),
            listener: TCPListener.nio.run(TCPNIOWorld(group: udp.group)),
            host: .systemHost,
            entropy: Publisher { continuation async throws(Never) in
                continuation.yield(AnyRandomNumberGenerator(SystemRandomNumberGenerator()))
            }
        )
    }
}

public extension Publisher<BonjourHost, BonjourListenError> {
    /// Reads the machine's host name and the addresses of its interfaces (loopback excluded), on
    /// each subscription.
    static var systemHost: Publisher<BonjourHost, BonjourListenError> {
        Publisher { continuation async throws(BonjourListenError) in
            do {
                let addresses = try System.enumerateDevices().flatMap { $0.address.map(bytes) ?? [] }.filter { !isLoopback($0) }
                continuation.yield(BonjourHost(name: hostLabel(ProcessInfo.processInfo.hostName), addresses: unique(addresses)))
            } catch {
                continuation.fail(.failed(error: error))
            }
        }
    }
}

/// The first label of a host name, as mDNS wants it: `raspberrypi.local` → `raspberrypi`.
func hostLabel(_ hostName: String) -> String {
    hostName.split(separator: ".").first.map(String.init) ?? hostName
}

/// An interface address's raw bytes: one IPv4 or IPv6 address, or none for other kinds.
private func bytes(_ address: SocketAddress) -> [[UInt8]] {
    switch address {
    case let .v4(ipv4):
        [withUnsafeBytes(of: ipv4.address.sin_addr) { Array($0) }]
    case let .v6(ipv6):
        [withUnsafeBytes(of: ipv6.address.sin6_addr) { Array($0) }]
    case .unixDomainSocket:
        []
    }
}

private func isLoopback(_ address: [UInt8]) -> Bool {
    address.count == 4 ? address.first == 127 : address == [UInt8](repeating: 0, count: 15) + [1]
}

private func unique(_ addresses: [[UInt8]]) -> [[UInt8]] {
    addresses.enumerated().filter { !addresses[..<$0.offset].contains($0.element) }.map(\.element)
}
#endif
