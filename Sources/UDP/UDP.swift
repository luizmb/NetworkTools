// SPDX-License-Identifier: Apache-2.0

import ReactiveConcurrency

/// An address a datagram comes from or goes to.
public struct UDPEndpoint: Sendable, Hashable, CustomStringConvertible {
    /// An IPv4 or IPv6 address literal (e.g. `"224.0.0.251"`, `"ff02::fb"`).
    public let host: String
    /// The UDP port.
    public let port: UInt16

    /// Creates an endpoint.
    /// - Parameters:
    ///   - host: An IPv4 or IPv6 address literal.
    ///   - port: The UDP port.
    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    public var description: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
}

/// When a datagram was received, and by which clock.
public enum DatagramTimestamp: Sendable, Hashable {
    /// Taken by the kernel as the datagram arrived (`SO_TIMESTAMPNS` on Linux, `SO_TIMESTAMP` on
    /// Apple platforms): wall-clock time since the Unix epoch (`CLOCK_REALTIME`).
    case kernel(sinceEpoch: Duration)
    /// Read from the transport's injected clock when the datagram reached the transport: that
    /// clock's `AnyClock` offset, so comparable with other readings of the same erased clock (e.g.
    /// a world that shares it), not across clocks. Later than the arrival by however long the
    /// transport took to wake up.
    case clock(Duration)
}

/// One UDP datagram: its payload and the remote end (the sender when received, the destination when sent).
public struct Datagram: Sendable, Hashable {
    /// The sender of a received datagram, or the destination of one to send.
    public let remote: UDPEndpoint
    /// The datagram's bytes.
    public let payload: [UInt8]
    /// When a received datagram arrived; `nil` for one to send.
    public let receivedAt: DatagramTimestamp?

    /// Creates a datagram.
    /// - Parameters:
    ///   - remote: The sender or the destination.
    ///   - payload: The bytes.
    ///   - receivedAt: When it arrived, for a received datagram.
    public init(remote: UDPEndpoint, payload: [UInt8], receivedAt: DatagramTimestamp? = nil) {
        self.remote = remote
        self.payload = payload
        self.receivedAt = receivedAt
    }
}

/// Multicast membership and outbound settings for a bound socket.
public struct UDPMulticast: Sendable, Hashable {
    /// The groups to join (e.g. `["224.0.0.251"]` for mDNS, `["239.255.255.250"]` for SSDP).
    public let groups: [String]
    /// The IP TTL (hop limit) of outgoing multicast datagrams. mDNS requires 255.
    public let ttl: UInt8
    /// Whether this host's own multicast datagrams are looped back to local sockets.
    public let loopback: Bool
    /// The numeric IPv4 address of the local interface to join IPv4 groups on and send multicast
    /// from (e.g. a Raspberry Pi's Ethernet address when Wi-Fi is also up), or `nil` for the
    /// interface the system picks. IPv6 groups always use the system's choice.
    public let interface: String?

    /// Creates multicast settings.
    /// - Parameters:
    ///   - groups: The groups to join.
    ///   - ttl: The outgoing multicast TTL.
    ///   - loopback: Whether to receive this host's own multicast datagrams.
    ///   - interface: The local interface's IPv4 address, or `nil` for the system's choice.
    public init(groups: [String], ttl: UInt8, loopback: Bool, interface: String? = nil) {
        self.groups = groups
        self.ttl = ttl
        self.loopback = loopback
        self.interface = interface
    }
}

/// Where and how to bind a UDP socket.
public struct UDPBinding: Sendable, Hashable {
    /// The local address to bind (`"0.0.0.0"` for every IPv4 interface).
    public let host: String
    /// The local port, or `0` for an ephemeral one.
    public let port: UInt16
    /// Lets other sockets bind the same address and port (`SO_REUSEADDR` and, where it exists,
    /// `SO_REUSEPORT`). Needed to share well-known ports such as mDNS's 5353 with the system responder.
    public let reuseAddress: Bool
    /// Allows sending to broadcast addresses (`SO_BROADCAST`).
    public let broadcast: Bool
    /// Multicast settings, or `nil` for a unicast/broadcast socket.
    public let multicast: UDPMulticast?

    /// Creates a binding.
    /// - Parameters:
    ///   - host: The local address.
    ///   - port: The local port, `0` for ephemeral.
    ///   - reuseAddress: Whether the address and port may be shared.
    ///   - broadcast: Whether broadcast sends are allowed.
    ///   - multicast: Multicast settings, if any.
    public init(host: String, port: UInt16, reuseAddress: Bool, broadcast: Bool, multicast: UDPMulticast?) {
        self.host = host
        self.port = port
        self.reuseAddress = reuseAddress
        self.broadcast = broadcast
        self.multicast = multicast
    }
}

/// A bound UDP socket.
///
/// `receive` emits every inbound datagram from the moment the socket is bound and closes the socket
/// when its subscription ends. Until it is subscribed, and while its subscriber falls behind, the
/// newest ``UDPSocket/bufferLimit`` datagrams are kept and older ones dropped, so a stalled reader
/// can't grow memory without bound.
public struct UDPSocket: Sendable {
    /// The local port actually bound (useful after binding port `0`).
    public let localPort: UInt16
    /// Inbound datagrams. Subscribe once; ending the subscription closes the socket.
    public let receive: Publisher<Datagram, UDPError>
    /// Sends one datagram to its `remote` endpoint.
    public let send: @Sendable (Datagram) -> Publisher<Void, UDPError>
    /// Sends datagrams in order as one batch: a backend writes them all and flushes once, so a
    /// burst (a paced audio stream, say) costs one hop to the socket instead of one per datagram.
    /// Fails with the first datagram that couldn't be sent; the ones before it were sent.
    public let sendAll: @Sendable ([Datagram]) -> Publisher<Void, UDPError>
    /// Closes the socket.
    public let close: @Sendable () -> Publisher<Void, Never>

    /// How many unread datagrams a socket keeps before dropping the oldest.
    public static let bufferLimit = 4_096

    /// Creates a socket from its operations.
    /// - Parameters:
    ///   - localPort: The bound local port.
    ///   - receive: Inbound datagrams.
    ///   - send: Sends a datagram.
    ///   - sendAll: Sends a batch of datagrams in order; by default, `send` for each in turn.
    ///   - close: Closes the socket.
    public init(
        localPort: UInt16,
        receive: Publisher<Datagram, UDPError>,
        send: @escaping @Sendable (Datagram) -> Publisher<Void, UDPError>,
        sendAll: (@Sendable ([Datagram]) -> Publisher<Void, UDPError>)? = nil,
        close: @escaping @Sendable () -> Publisher<Void, Never>
    ) {
        self.localPort = localPort
        self.receive = receive
        self.send = send
        self.sendAll = sendAll ?? { datagrams in UDPSocket.sequentially(datagrams, send) }
        self.close = close
    }

    /// Sends each datagram after the previous one, stopping at the first failure. Each `send` is
    /// only called once the one before it succeeded.
    static func sequentially(_ datagrams: [Datagram],
                             _ send: @escaping @Sendable (Datagram) -> Publisher<Void, UDPError>) -> Publisher<Void, UDPError> {
        datagrams.reversed().reduce(Publisher<Void, UDPError>.just(())) { rest, datagram in
            Publisher<Void, UDPError>.just(()).flatMap { send(datagram) }.flatMap { _ in rest }
        }
    }
}

/// Opens UDP sockets. A protocol (mDNS, SSDP, SDCP…) depends on this value, never on a socket
/// library; a backend such as `UDPNIO` supplies it at the application's boundary.
public struct UDPTransport: Sendable {
    /// Binds a new socket on every subscription.
    public let bind: @Sendable (UDPBinding) -> Publisher<UDPSocket, UDPError>

    /// Creates a transport.
    /// - Parameter bind: Binds a socket.
    public init(bind: @escaping @Sendable (UDPBinding) -> Publisher<UDPSocket, UDPError>) {
        self.bind = bind
    }
}

public extension UDPTransport {
    /// A transport that cannot open sockets, for platforms or tests without one.
    static let unavailable = UDPTransport { _ in .fail(.bindFailed("this runtime does not open UDP sockets")) }
}

/// Why a UDP operation failed. The strings carry the backend's description of the cause.
public enum UDPError: Error, Sendable, Hashable {
    /// The socket could not be created or bound.
    case bindFailed(String)
    /// A multicast group could not be joined.
    case joinFailed(String)
    /// A datagram could not be sent.
    case sendFailed(String)
    /// The socket failed while receiving.
    case receiveFailed(String)
}
