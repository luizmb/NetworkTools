// SPDX-License-Identifier: Apache-2.0

import ReactiveConcurrency

/// The host and port a TCP connection goes to.
public struct TCPEndpoint: Sendable, Hashable, CustomStringConvertible {
    /// A host name or an IPv4 or IPv6 address literal.
    public let host: String
    /// The TCP port.
    public let port: UInt16

    /// Creates an endpoint.
    /// - Parameters:
    ///   - host: A host name or address literal.
    ///   - port: The TCP port.
    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    public var description: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
}

/// An open TCP connection: a byte stream each way.
///
/// `receive` emits the bytes as they arrive, in chunks of whatever size the network delivers,
/// and finishes when the peer closes. Ending its subscription closes the connection.
public struct TCPConnection: Sendable {
    /// Inbound bytes. Subscribe once; ending the subscription closes the connection.
    public let receive: Publisher<[UInt8], TCPError>
    /// Writes bytes, completing once they are handed to the network.
    public let send: @Sendable ([UInt8]) -> Publisher<Void, TCPError>
    /// Closes the connection.
    public let close: @Sendable () -> Publisher<Void, Never>

    /// Creates a connection from its operations.
    /// - Parameters:
    ///   - receive: Inbound bytes.
    ///   - send: Writes bytes.
    ///   - close: Closes the connection.
    public init(
        receive: Publisher<[UInt8], TCPError>,
        send: @escaping @Sendable ([UInt8]) -> Publisher<Void, TCPError>,
        close: @escaping @Sendable () -> Publisher<Void, Never>
    ) {
        self.receive = receive
        self.send = send
        self.close = close
    }
}

/// Opens TCP connections. A protocol (RTSP…) depends on this value, never on a socket library; a
/// backend such as `TCPNIO` supplies it at the application's boundary.
public struct TCPTransport: Sendable {
    /// Connects on every subscription.
    public let connect: @Sendable (TCPEndpoint) -> Publisher<TCPConnection, TCPError>

    /// Creates a transport.
    /// - Parameter connect: Opens a connection.
    public init(connect: @escaping @Sendable (TCPEndpoint) -> Publisher<TCPConnection, TCPError>) {
        self.connect = connect
    }
}

public extension TCPTransport {
    /// A transport that cannot open connections, for platforms or tests without one.
    static let unavailable = TCPTransport { _ in .fail(.connectionFailed("this runtime does not open TCP connections")) }
}

/// Why a TCP operation failed. The strings carry the backend's description of the cause.
public enum TCPError: Error, Sendable, Hashable {
    /// The connection could not be opened.
    case connectionFailed(String)
    /// The open connection failed.
    case connectionLost(String)
    /// Bytes could not be written.
    case sendFailed(String)
}
