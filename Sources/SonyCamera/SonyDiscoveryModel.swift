// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import PTPIP
import TCP

/// A wired network interface a camera can sit behind (USB tethering shows up as one).
@Lenses(init: .public)
public struct SonyUSBInterface: Sendable, Hashable {
    public var name: String
    /// This side's IPv4 address on it, when it has one.
    public var ipv4: String?
}

/// How a camera was found.
public enum SonyDiscoveryMethod: Sendable, Hashable {
    /// Advertised itself as `_ptp._tcp` over Bonjour (Wi-Fi, or USB acting as Ethernet).
    case bonjour
    /// Answered a PTP/IP handshake behind a wired interface.
    case usb(interface: String)
}

/// A camera found on the network.
@Lenses(init: .public)
public struct SonyDiscoveredCamera: Sendable, Hashable {
    public var name: String
    public var endpoint: TCPEndpoint
    public var method: SonyDiscoveryMethod
}

/// What discovery reports.
@Prisms([.prisms])
public enum SonyDiscoveryEvent: Sendable, Hashable {
    case found(SonyDiscoveredCamera)
    case lost(SonyDiscoveredCamera)
}

/// What discovery learns before it can say found or lost.
public enum SonyDiscoverySighting: Sendable, Hashable {
    case seen(SonyDiscoveredCamera)
    /// A Bonjour service went away, by name.
    case serviceGone(name: String)
    /// A wired interface went away.
    case interfaceGone(name: String)
}

/// Discovery's decisions, without any I/O.
public enum SonyDiscoveryMachine {
    /// Where a camera behind `interface` is likely to be: Sony's USB address `1.0.0.1`, and the
    /// interface's own subnet with the last octet 1.
    public static func candidates(for interface: SonyUSBInterface) -> [String] {
        let gateway = interface.ipv4.flatMap(lastOctetOne).filter { $0 != sonyUSBAddress }
        return [sonyUSBAddress] + (gateway.map { [$0] } ?? [])
    }

    /// The address Sony cameras take over USB tethering.
    public static let sonyUSBAddress = "1.0.0.1"

    static func lastOctetOne(_ address: String) -> String? {
        let octets = address.split(separator: ".").compactMap { UInt8($0) }
        return octets.count == 4 ? (octets.prefix(3).map(String.init) + ["1"]).joined(separator: ".") : nil
    }

    /// Splits the interfaces now present into the ones that appeared and the ones that went away.
    /// The state is the interfaces seen last time.
    public static func changes(_ current: [SonyUSBInterface]) -> Stateful<Set<SonyUSBInterface>, (
        added: [SonyUSBInterface],
        removed: [SonyUSBInterface]
    )> {
        Stateful { seen in
            let now = Set(current)
            defer { seen = now }
            let byName: (SonyUSBInterface, SonyUSBInterface) -> Bool = { $0.name < $1.name }
            return (added: now.subtracting(seen).sorted(by: byName), removed: seen.subtracting(now).sorted(by: byName))
        }
    }

    /// Turns sightings into found and lost, keeping each camera once. The state is the cameras found.
    public static func events(_ sighting: SonyDiscoverySighting) -> Stateful<[SonyDiscoveredCamera], [SonyDiscoveryEvent]> {
        Stateful { found in
            switch sighting {
            case let .seen(camera):
                guard !found.contains(camera) else { return [] }
                found.append(camera)
                return [.found(camera)]
            case let .serviceGone(name):
                let gone = found.filter { $0.method == .bonjour && $0.name == name }
                found.removeAll { gone.contains($0) }
                return gone.map(SonyDiscoveryEvent.lost)
            case let .interfaceGone(name):
                let gone = found.filter { $0.method == .usb(interface: name) }
                found.removeAll { gone.contains($0) }
                return gone.map(SonyDiscoveryEvent.lost)
            }
        }
    }
}
