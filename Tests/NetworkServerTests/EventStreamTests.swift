// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import Foundation
import FP
import NIOCore
import NIOHTTP1
import NIOPosix
import ReactiveConcurrency
import SSE
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NetworkServer

@Suite("Event stream")
struct EventStreamTests {
    @Test func encodesEachMessageAndSetsTheHeaders() async {
        let response = Response.eventStream(.sequence([.comment("hi"), .event(ServerSentEvent(event: "tick", data: "1"))]))
        let chunks = await response.stream?.collect().firstResultTask().run()
        #expect(chunks == .success([Data(": hi\n".utf8), Data("event: tick\ndata: 1\n\n".utf8)]))
        #expect(response.headers.contains { $0 == ("Content-Type", "text/event-stream") })
    }

    @Test func stopsAtTheFirstMessageItCannotWrite() async {
        let response = Response.eventStream(.sequence([
            .event(ServerSentEvent(data: "a")),
            .event(ServerSentEvent(data: "b", id: "bad\n")),
            .event(ServerSentEvent(data: "c")),
        ]))
        let chunks = await response.stream?.collect().firstResultTask().run()
        #expect(chunks == .success([Data("data: a\n\n".utf8)]))
    }

    @Test func aServerStreamsChunksOverHTTP() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let events = (1...3).map { SSEMessage.event(ServerSentEvent(data: "event \($0)", id: String($0))) }
        let server = try await ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(HTTPChannelHandler { _ in .just(.eventStream(.sequence(events))) })
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        let port = try #require(server.localAddress?.port)

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/events"))
        let (body, response) = try await URLSession.shared.data(from: url)
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "Content-Type") == "text/event-stream")
        #expect(SSECodec.decoder.run(Array(body)).get() == events)

        try await server.close().get()
        try await group.shutdownGracefully()
    }
}
#endif
