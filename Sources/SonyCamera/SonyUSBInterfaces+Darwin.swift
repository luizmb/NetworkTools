// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import Darwin
import Foundation
import Network
import ReactiveConcurrency

public extension SonyUSBInterface {
    /// The wired interfaces present, from `NWPathMonitor`, each time they change. Nothing starts until
    /// subscribed; cancelling stops the monitor.
    /// - Parameter queue: Where the monitor delivers its updates.
    static func wired(queue: DispatchQueue) -> Publisher<[SonyUSBInterface], Never> {
        Publisher { continuation in
            let monitor = NWPathMonitor(requiredInterfaceType: .wiredEthernet)
            monitor.pathUpdateHandler = { path in
                let wired = path.status == .satisfied ? path.availableInterfaces.filter { $0.type == .wiredEthernet } : []
                continuation.yield(wired.map { SonyUSBInterface(name: $0.name, ipv4: ipv4Address(of: $0.name)) })
            }
            monitor.start(queue: queue)
            await continuation.suspendUntilCancelled()
            monitor.cancel()
        }
    }

    /// This machine's IPv4 address on the interface named `name`, read from `getifaddrs`.
    internal static func ipv4Address(of name: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0.pointee.ifa_next })
            .first { entry in
                String(cString: entry.pointee.ifa_name) == name && entry.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET)
            }
            .flatMap { entry in
                entry.pointee.ifa_addr.flatMap { address in
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { socket in
                        var inet = socket.pointee.sin_addr
                        _ = inet_ntop(AF_INET, &inet, &buffer, socklen_t(INET_ADDRSTRLEN))
                    }
                    return String(bytes: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), encoding: .utf8)
                }
            }
    }
}
#endif
