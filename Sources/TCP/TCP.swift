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
/// A connection a listening socket accepted, and where it came from.
public struct TCPAccepted: Sendable {
    /// The connection.
    public let connection: TCPConnection
    /// The peer's address and port.
    public let remote: TCPEndpoint

    /// Creates an accepted connection.
    /// - Parameters:
    ///   - connection: The connection.
    ///   - remote: The peer's address and port.
    public init(connection: TCPConnection, remote: TCPEndpoint) {
        self.connection = connection
        self.remote = remote
    }
}

/// A bound, listening socket: its port, and the connections it accepts.
///
/// Like `UDPSocket`, it arrives once the socket is ready, so its port is known before any connection.
public struct TCPListening: Sendable {
    /// The real port, also when the listener asked for port 0.
    public let port: UInt16
    /// The connections the socket accepts, in order. Subscribe once; it finishes when the socket closes.
    public let accepted: Publisher<TCPAccepted, TCPError>

    /// Creates a listening socket from its port and connections.
    /// - Parameters:
    ///   - port: The bound port.
    ///   - accepted: The connections the socket accepts.
    public init(port: UInt16, accepted: Publisher<TCPAccepted, TCPError>) {
        self.port = port
        self.accepted = accepted
    }
}

/// Accepts TCP connections. Like ``TCPTransport``, a protocol depends on this value, never on a socket
/// library; a backend such as `TCPNIO` supplies it at the application's boundary.
public struct TCPListener: Sendable {
    /// Binds a port (0 for any) on every subscription and emits the listening socket once it is ready.
    /// Ending the subscription closes the socket; connections already accepted stay open until their
    /// own `receive` subscription ends.
    public let listen: @Sendable (_ port: UInt16) -> Publisher<TCPListening, TCPError>

    /// Creates a listener.
    /// - Parameter listen: Binds a port and emits the listening socket.
    public init(listen: @escaping @Sendable (_ port: UInt16) -> Publisher<TCPListening, TCPError>) {
        self.listen = listen
    }
}

public extension TCPListener {
    /// A listener for runtimes without TCP: every listen fails.
    static let unavailable = TCPListener { _ in .fail(.listenFailed("this runtime does not listen for TCP connections")) }
}

public enum TCPError: Error, Sendable, Hashable {
    /// The connection could not be opened.
    case connectionFailed(String)
    /// The open connection failed.
    case connectionLost(String)
    /// Bytes could not be written.
    case sendFailed(String)
    /// The port could not be bound, or the listening socket failed.
    case listenFailed(String)
}
