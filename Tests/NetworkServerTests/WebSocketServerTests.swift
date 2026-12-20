// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import Foundation
import FP
import NIOCore
import NIOPosix
import ReactiveConcurrency
import Testing
import WebSocketClient
import WebSocketClientNIO
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPRouting
@testable import NetworkServer

private struct Env: Sendable {
    let prefix: String
}

/// A server with one HTTP route and the given WebSocket routes, on a free port.
private func startServer(_ group: any EventLoopGroup, _ routes: [WebSocketRoute<Env>]) async throws -> any Channel {
    let env = Env(prefix: "> ")
    let http: @Sendable (Request) -> Publisher<Response, ResponseError> = { _ in .just(Response(body: Data("plain".utf8))) }
    return try await ServerBootstrap(group: group)
        .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
        .childChannelInitializer { channel in
            configure(channel, requestHandler: http, upgrader: webSocketUpgrader(routes, env: env, maximumMessageSize: 1 << 16))
        }
        .bind(host: "127.0.0.1", port: 0)
        .get()
}

private func connect(port: Int, path: String, protocols: [String] = [], group: any EventLoopGroup)
-> Publisher<WebSocketConnection, WebSocketNIOError> {
    WebSocketConnection
        .nio(host: "127.0.0.1", port: port, path: path, protocols: protocols, maximumMessageSize: 1 << 16, tls: nil)
        .run(WebSocketNIOWorld(group: group, random: SplitMix64(seed: 7)))
}

/// Sends `messages`, then collects what comes back until the server closes the connection.
private func exchange(_ messages: [WebSocketMessage], port: Int, path: String, group: any EventLoopGroup) async
-> Result<[WebSocketMessage], WebSocketNIOError>? {
    await connect(port: port, path: path, group: group)
        .flatMap { socket in
            Publisher<WebSocketMessage, WebSocketNIOError> { continuation async throws(WebSocketNIOError) in
                for message in messages {
                    _ = await socket.send(message).firstResultTask().run()
                }
                for await result in socket.receive.results {
                    switch result {
                    case let .success(value): continuation.yield(value)
                    case let .failure(error): throw WebSocketNIOError.connectionLost(String(describing: error))
                    }
                }
                continuation.finish()
            }
            .collect()
        }
        .firstResultTask()
        .run()
}

@Suite("WebSocket server")
struct WebSocketServerTests {
    @Test func runsTheSessionWithItsEnvironmentAndClosesWhenItFinishes() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let shoutRoute = Route.get.path("shout").capture(Route<String>.segment).end
        let shout = WebSocketRoute<Env>(shoutRoute) { room, request, messages in
            Reader { env in
                messages
                    .compactMap { message in
                        if case let .text(text) = message {
                            .text(env.prefix + text.uppercased() + " @" + request.path + " #" + room)
                        } else {
                            nil
                        }
                    }
                    .prefix(2)
            }
        }
        let server = try await startServer(group, [shout])
        let port = try #require(server.localAddress?.port)

        let replies = await exchange([.text("hi"), .data(Data([1])), .text("bye")], port: port, path: "/shout/kitchen", group: group)
        #expect(replies == .success([.text("> HI @/shout/kitchen #kitchen"), .text("> BYE @/shout/kitchen #kitchen")]))

        try await server.close().get()
        try await group.shutdownGracefully()
    }

    @Test func refusesUnknownPathsAndUnacceptedProtocols() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let server = try await startServer(
            group,
            [WebSocketRoute(Route.get.path("mcp").end, protocols: ["mcp"]) { _, messages in Reader { _ in messages } }]
        )
        let port = try #require(server.localAddress?.port)

        // Without an upgrade the request goes to the router, whose plain answer the client refuses.
        let unknown = await connect(port: port, path: "/other", protocols: ["mcp"], group: group).firstResultTask().run()
        #expect(unknown.map { (try? $0.get()) == nil } == true)
        let wrongProtocol = await connect(port: port, path: "/mcp", protocols: ["mqtt"], group: group).firstResultTask().run()
        #expect(wrongProtocol.map { (try? $0.get()) == nil } == true)
        let accepted = await connect(port: port, path: "/mcp", protocols: ["mcp"], group: group).firstResultTask().run()
        #expect(accepted.map { (try? $0.get()) != nil } == true)

        try await server.close().get()
        try await group.shutdownGracefully()
    }

    @Test func plainHTTPStillReachesTheRouter() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let server = try await startServer(group, [.echo(Route.get.path("echo").end)])
        let port = try #require(server.localAddress?.port)

        let url = try #require(URL(string: "http://127.0.0.1:\(port)/echo"))
        let (body, _) = try await URLSession.shared.data(from: url)
        #expect(String(bytes: body, encoding: .utf8) == "plain")

        try await server.close().get()
        try await group.shutdownGracefully()
    }

    @Test func negotiatesTheFirstAcceptedProtocol() {
        let route = WebSocketRoute<Env>(Route.get.path("x").end, protocols: ["b", "a"]) { _, messages in Reader { _ in messages } }
        #expect(route.negotiate(["a", "b"]) == .some("b"))
        #expect(route.negotiate(["c"]) == nil)
        #expect(WebSocketRoute<Env>.echo(Route.get.path("x").end).negotiate([]) == .some(nil))
        #expect(WebSocketRoute<Env>.echo(Route.get.path("x").end).negotiate(["a"]) == nil)
    }
}
#endif
