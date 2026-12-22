// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import FP
import Hourglass
import NIOCore
import NIOPosix
import ReactiveConcurrency
import UDP

/// The effects the SwiftNIO UDP transport needs, supplied at the application's boundary through `Reader`.
public struct UDPNIOWorld: Sendable {
    /// The event loop group sockets run on. The application owns its lifecycle.
    public let group: any EventLoopGroup
    /// Stamps each received datagram (`DatagramTimestamp.clock(_:)`) as it reaches the channel.
    /// SwiftNIO doesn't pass kernel timestamps on; `UDPPosix` has them.
    public let clock: AnyClock<Duration>

    /// Creates a world.
    /// - Parameters:
    ///   - group: The event loop group sockets run on.
    ///   - clock: The clock that stamps received datagrams.
    public init(group: any EventLoopGroup, clock: AnyClock<Duration>) {
        self.group = group
        self.clock = clock
    }
}

public extension UDPTransport {
    /// UDP over SwiftNIO (Apple platforms, Linux, Android).
    ///
    /// Every subscription to `bind` opens a new datagram channel. Inbound datagrams are buffered
    /// from the moment the channel is active, so nothing is lost before `UDPSocket/receive` is
    /// subscribed. Multicast groups are joined, and multicast sent, on `UDPMulticast.interface`, or
    /// on the interface the system picks when it is `nil`.
    ///
    /// ```swift
    /// let world = UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1), clock: ContinuousClock().eraseToAnyClock())
    /// let udp = UDPTransport.nio.run(world)
    /// ```
    static var nio: Reader<UDPNIOWorld, UDPTransport> {
        Reader { world in
            UDPTransport { binding in
                .future { () async -> Result<UDPSocket, UDPError> in
                    await openSocket(binding, world: world)
                }
            }
        }
    }
}

private func openSocket(_ binding: UDPBinding, world: UDPNIOWorld) async -> Result<UDPSocket, UDPError> {
    let (inbound, sink) = AsyncStream<Result<Datagram, UDPError>>.makeStream(bufferingPolicy: .bufferingNewest(UDPSocket.bufferLimit))
    let reuse: SocketOptionValue = binding.reuseAddress ? 1 : 0
    let bootstrap = DatagramBootstrap(group: world.group)
        .channelOption(ChannelOptions.socketOption(.so_reuseaddr), value: reuse)
        .channelOption(ChannelOptions.socketOption(.so_reuseport), value: reuse)
        .channelOption(ChannelOptions.socketOption(.so_broadcast), value: binding.broadcast ? 1 : 0)
        .channelInitializer { channel in
            channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(InboundDatagrams(sink, clock: world.clock))
            }
        }
    let channel: any Channel
    do {
        channel = try await bootstrap.bind(host: binding.host, port: Int(binding.port)).get()
    } catch {
        return .failure(.bindFailed(String(describing: error)))
    }
    switch await configureMulticast(binding.multicast, on: channel) {
    case .success:
        return .success(udpSocket(channel, inbound: inbound))
    case let .failure(error):
        try? await channel.close()
        return .failure(error)
    }
}

private func configureMulticast(_ multicast: UDPMulticast?, on channel: any Channel) async -> Result<Void, UDPError> {
    guard let multicast else { return .success(()) }
    guard let multicastChannel = channel as? any MulticastChannel else {
        return .failure(.joinFailed("the channel does not support multicast"))
    }
    do {
        try await channel.setOption(ChannelOptions.ipOption(.ip_multicast_ttl), value: SocketOptionValue(multicast.ttl)).get()
        try await channel.setOption(ChannelOptions.ipOption(.ip_multicast_loop), value: multicast.loopback ? 1 : 0).get()
        let device = try multicast.interface.map(networkDevice)
        if let interface = multicast.interface, let options = channel as? any SocketOptionProvider {
            try await options.setIPMulticastIF(ipv4(interface)).get()
        }
        for group in multicast.groups {
            let address = try SocketAddress(ipAddress: group, port: 0)
            try await multicastChannel.joinGroup(address, device: address.protocol == .inet ? device : nil).get()
        }
        return .success(())
    } catch {
        return .failure(.joinFailed(String(describing: error)))
    }
}

/// The network device that has this IPv4 address.
private func networkDevice(_ interface: String) throws -> NIONetworkDevice {
    guard let device = try System.enumerateDevices().first(where: { $0.address?.ipAddress == interface }) else {
        throw UnknownInterface(address: interface)
    }
    return device
}

private func ipv4(_ interface: String) throws -> in_addr {
    guard case let .v4(address) = try SocketAddress(ipAddress: interface, port: 0) else { throw UnknownInterface(address: interface) }
    return address.address.sin_addr
}

private struct UnknownInterface: Error, CustomStringConvertible {
    let address: String
    var description: String { "no IPv4 interface has the address \(address)" }
}

private func udpSocket(_ channel: any Channel, inbound: AsyncStream<Result<Datagram, UDPError>>) -> UDPSocket {
    UDPSocket(
        localPort: channel.localAddress?.port.flatMap(UInt16.init(exactly:)) ?? 0,
        receive: Publisher<Datagram, UDPError> { continuation async throws(UDPError) in
            await withTaskCancellationHandler {
                for await event in inbound {
                    switch event {
                    case let .success(datagram): continuation.yield(datagram)
                    case let .failure(error): return continuation.fail(error)
                    }
                }
                continuation.finish()
            } onCancel: {
                channel.close(promise: nil)
            }
        },
        send: { datagram in
            .future { () async -> Result<Void, UDPError> in
                do {
                    let remote = try SocketAddress(ipAddress: datagram.remote.host, port: Int(datagram.remote.port))
                    let envelope = AddressedEnvelope(remoteAddress: remote, data: ByteBuffer(bytes: datagram.payload))
                    try await channel.writeAndFlush(envelope).get()
                    return .success(())
                } catch {
                    return .failure(.sendFailed(String(describing: error)))
                }
            }
        },
        sendAll: { datagrams in
            .future { () async -> Result<Void, UDPError> in
                do {
                    let envelopes = try datagrams.map { datagram in
                        AddressedEnvelope(
                            remoteAddress: try SocketAddress(ipAddress: datagram.remote.host, port: Int(datagram.remote.port)),
                            data: ByteBuffer(bytes: datagram.payload)
                        )
                    }
                    let writes = envelopes.map { channel.write($0) }
                    channel.flush()
                    try await EventLoopFuture.andAllSucceed(writes, on: channel.eventLoop).get()
                    return .success(())
                } catch {
                    return .failure(.sendFailed(String(describing: error)))
                }
            }
        },
        close: {
            Publisher<Void, Never> { continuation async throws(Never) in
                channel.close(promise: nil)
                continuation.yield(())
            }
        }
    )
}

/// Forwards every inbound datagram, stamped with the world's clock, to an `AsyncStream`, then
/// finishes it when the channel goes inactive.
private final class InboundDatagrams: ChannelInboundHandler, Sendable {
    typealias InboundIn = AddressedEnvelope<ByteBuffer>

    private let sink: AsyncStream<Result<Datagram, UDPError>>.Continuation
    private let clock: AnyClock<Duration>

    init(_ sink: AsyncStream<Result<Datagram, UDPError>>.Continuation, clock: AnyClock<Duration>) {
        self.sink = sink
        self.clock = clock
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let arrived = DatagramTimestamp.clock(clock.now.offset)
        var envelope = unwrapInboundIn(data)
        let remote = UDPEndpoint(
            host: envelope.remoteAddress.ipAddress ?? "",
            port: envelope.remoteAddress.port.flatMap(UInt16.init(exactly:)) ?? 0
        )
        let payload = envelope.data.readBytes(length: envelope.data.readableBytes) ?? []
        sink.yield(.success(Datagram(remote: remote, payload: payload, receivedAt: arrived)))
    }

    func channelInactive(context: ChannelHandlerContext) {
        sink.finish()
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        sink.yield(.failure(.receiveFailed(String(describing: error))))
        sink.finish()
        context.close(promise: nil)
    }
}
#endif
