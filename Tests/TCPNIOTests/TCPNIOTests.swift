// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import FP
import NIOCore
import NIOPosix
import ReactiveConcurrency
import TCP
import TCPNIO
import Testing

/// Writes back whatever it reads.
private final class Echo: ChannelInboundHandler, Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        context.writeAndFlush(data, promise: nil)
    }
}

@Suite struct TCPNIOTests {
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)

    @Test func bytesTravelToAServerAndBack() async throws {
        let server = try await ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture { try channel.pipeline.syncOperations.addHandler(Echo()) }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        let port = try #require(server.localAddress?.port.flatMap(UInt16.init(exactly:)))
        let result = await TCPTransport.nio.runReader(TCPNIOWorld(group: group))
            .connect(TCPEndpoint(host: "127.0.0.1", port: port))
            .flatMap { connection in
                connection.receive
                    .scan([UInt8]()) { $0 + $1 }
                    .first { $0.count >= 5 }
                    .merge(with: connection.send([1, 2, 3, 4, 5]).flatMap { _ in Publisher<[UInt8], TCPError>.empty() })
                    .first()
            }
            .firstResultTask()
            .run()
        #expect(try result?.get() == [1, 2, 3, 4, 5])
        try await server.close()
    }

    @Test func aListenerReportsItsPortAndEchoesAClient() async throws {
        let world = TCPNIOWorld(group: group)
        let connect = TCPTransport.nio.runReader(world).connect
        let result = await TCPListener.nio.runReader(world)
            .listen(0)
            .flatMap { listening -> Publisher<[UInt8], TCPError> in
                let echo = listening.accepted.flatMap { accepted in
                    accepted.connection.receive.flatMap { bytes in
                        accepted.connection.send(bytes).flatMap { _ in Publisher<[UInt8], TCPError>.empty() }
                    }
                }
                let client = connect(TCPEndpoint(host: "127.0.0.1", port: listening.port)).flatMap { client in
                    client.receive.merge(with: client.send([7, 8, 9]).flatMap { _ in Publisher<[UInt8], TCPError>.empty() })
                }
                return echo.merge(with: client)
            }
            .scan([UInt8]()) { $0 + $1 }
            .first { $0.count >= 3 }
            .firstResultTask()
            .run()
        #expect(try result?.get() == [7, 8, 9])
    }

    @Test func listeningOnATakenPortFails() async throws {
        // Like the listener: IPv6 when the machine has it, IPv4 otherwise (CI runners may have no IPv6).
        let bootstrap = ServerBootstrap(group: group)
        let ipv6 = try? await bootstrap.bind(host: "::", port: 0).get()
        let taken = if let ipv6 { ipv6 } else { try await bootstrap.bind(host: "0.0.0.0", port: 0).get() }
        let port = try #require(taken.localAddress?.port.flatMap(UInt16.init(exactly:)))
        let result = await TCPListener.nio.runReader(TCPNIOWorld(group: group))
            .listen(port)
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.listenFailed) = $0 { true } else { false } } == true)
        try await taken.close()
    }

    @Test func connectingWhereNothingListensFails() async {
        let result = await TCPTransport.nio.runReader(TCPNIOWorld(group: group))
            .connect(TCPEndpoint(host: "127.0.0.1", port: 1))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.connectionFailed) = $0 { true } else { false } } == true)
    }
}
#endif
