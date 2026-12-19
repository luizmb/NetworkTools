// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import FP
import NIOCore
import NIOPosix
import ReactiveConcurrency
import TCP

/// The effects the SwiftNIO TCP transport needs, supplied at the application's boundary through `Reader`.
public struct TCPNIOWorld: Sendable {
    /// The event loop group connections run on. The application owns its lifecycle.
    public let group: any EventLoopGroup

    /// Creates a world.
    /// - Parameter group: The event loop group connections run on.
    public init(group: any EventLoopGroup) {
        self.group = group
    }
}

public extension TCPTransport {
    /// TCP over SwiftNIO (Apple platforms, Linux, Android), with `TCP_NODELAY` set so small
    /// request/response messages aren't held back.
    ///
    /// Every subscription to `connect` opens a new connection. Inbound bytes are buffered from the
    /// moment it is open, so nothing is lost before `TCPConnection/receive` is subscribed.
    ///
    /// ```swift
    /// let tcp = TCPTransport.nio.runReader(TCPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1)))
    /// ```
    static var nio: Reader<TCPNIOWorld, TCPTransport> {
        Reader { world in
            TCPTransport { endpoint in
                .future { () async -> Result<TCPConnection, TCPError> in
                    await openConnection(endpoint, group: world.group)
                }
            }
        }
    }
}

public extension TCPListener {
    /// A SwiftNIO listener on the world's event loop group. It binds the IPv6 wildcard (which also takes
    /// IPv4 on Linux and Apple platforms) and falls back to the IPv4 wildcard where IPv6 is off.
    ///
    /// ```swift
    /// let listener = TCPListener.nio.runReader(TCPNIOWorld(group: group))
    /// ```
    static var nio: Reader<TCPNIOWorld, TCPListener> {
        Reader { world in
            TCPListener { port in
                Publisher<TCPListening, TCPError> { continuation async throws(TCPError) in
                    let (accepted, sink) = AsyncStream<TCPAccepted>.makeStream()
                    switch await bind(port, group: world.group, accepting: sink) {
                    case let .failure(error):
                        continuation.fail(error)
                    case let .success(server):
                        server.closeFuture.whenComplete { _ in sink.finish() }
                        continuation.yield(TCPListening(
                            port: server.localAddress?.port.flatMap(UInt16.init(exactly:)) ?? port,
                            accepted: Publisher { connections async throws(TCPError) in
                                for await connection in accepted {
                                    connections.yield(connection)
                                }
                            }
                        ))
                        await continuation.suspendUntilCancelled()
                        server.close(promise: nil)
                    }
                }
            }
        }
    }
}

private func bind(
    _ port: UInt16,
    group: any EventLoopGroup,
    accepting sink: AsyncStream<TCPAccepted>.Continuation
) async -> Result<any Channel, TCPError> {
    let bootstrap = ServerBootstrap(group: group)
        .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
        .childChannelOption(ChannelOptions.tcpOption(.tcp_nodelay), value: 1)
        .childChannelInitializer { channel in
            let (inbound, bytes) = AsyncStream<Result<[UInt8], TCPError>>.makeStream()
            return channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(InboundBytes(bytes))
                sink.yield(TCPAccepted(connection: tcpConnection(channel, inbound: inbound), remote: endpoint(channel.remoteAddress)))
            }
        }
    do {
        return try await .success(bootstrap.bind(host: "::", port: Int(port)).get())
    } catch {
        do {
            return try await .success(bootstrap.bind(host: "0.0.0.0", port: Int(port)).get())
        } catch {
            return .failure(.listenFailed(String(describing: error)))
        }
    }
}

private func endpoint(_ address: SocketAddress?) -> TCPEndpoint {
    TCPEndpoint(host: address?.ipAddress ?? "", port: address?.port.flatMap(UInt16.init(exactly:)) ?? 0)
}

private func openConnection(_ endpoint: TCPEndpoint, group: any EventLoopGroup) async -> Result<TCPConnection, TCPError> {
    let (inbound, sink) = AsyncStream<Result<[UInt8], TCPError>>.makeStream()
    let bootstrap = ClientBootstrap(group: group)
        .channelOption(ChannelOptions.tcpOption(.tcp_nodelay), value: 1)
        .channelInitializer { channel in
            channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandler(InboundBytes(sink))
            }
        }
    do {
        let channel = try await bootstrap.connect(host: endpoint.host, port: Int(endpoint.port)).get()
        return .success(tcpConnection(channel, inbound: inbound))
    } catch {
        return .failure(.connectionFailed(String(describing: error)))
    }
}

private func tcpConnection(_ channel: any Channel, inbound: AsyncStream<Result<[UInt8], TCPError>>) -> TCPConnection {
    TCPConnection(
        receive: Publisher<[UInt8], TCPError> { continuation async throws(TCPError) in
            await withTaskCancellationHandler {
                for await chunk in inbound {
                    switch chunk {
                    case let .success(bytes): continuation.yield(bytes)
                    case let .failure(error): return continuation.fail(error)
                    }
                }
                continuation.finish()
            } onCancel: {
                channel.close(promise: nil)
            }
        },
        send: { bytes in
            .future { () async -> Result<Void, TCPError> in
                do {
                    try await channel.writeAndFlush(ByteBuffer(bytes: bytes)).get()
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

/// Forwards inbound bytes to an `AsyncStream`, then finishes it when the channel goes inactive.
private final class InboundBytes: ChannelInboundHandler, Sendable {
    typealias InboundIn = ByteBuffer

    private let sink: AsyncStream<Result<[UInt8], TCPError>>.Continuation

    init(_ sink: AsyncStream<Result<[UInt8], TCPError>>.Continuation) {
        self.sink = sink
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buffer = unwrapInboundIn(data)
        sink.yield(.success(buffer.readBytes(length: buffer.readableBytes) ?? []))
    }

    func channelInactive(context: ChannelHandlerContext) {
        sink.finish()
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        sink.yield(.failure(.connectionLost(String(describing: error))))
        sink.finish()
        context.close(promise: nil)
    }
}
#endif
