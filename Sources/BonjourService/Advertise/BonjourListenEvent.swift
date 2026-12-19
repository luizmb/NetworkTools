// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What ``bonjourListenerStream(serviceType:serviceName:port:txt:until:)`` reports, the same on
/// every platform.
///
/// ```swift
/// switch event {
/// case let .ready(port): print("listening on", port ?? 0)
/// case let .registered(name): print("advertised as", name)
/// case let .newConnection(connection): serve(connection)
/// case .unregistered: print("withdrawn")
/// }
/// ```
public enum BonjourListenEvent: Sendable {
    /// The socket listens. `port` is the real port, also when the listener asked for port 0.
    case ready(port: UInt16?)
    /// A client connected.
    case newConnection(BonjourConnection)
    /// The service is on the network under `name`, which differs from the requested name after a
    /// name conflict.
    case registered(name: String)
    /// The service was withdrawn from the network.
    case unregistered
}

/// Why ``bonjourListenerStream(serviceType:serviceName:port:txt:until:)`` failed.
public enum BonjourListenError: Error {
    /// Local network access was denied by the OS or user.
    case permissionDenied
    /// The listener, the advertisement or the network failed.
    case failed(error: Error)
}
