// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Foundation
import FP
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import ReactiveConcurrency

/// Running the HTTP server: a `Reader` of the routes' environment whose result is how the server ended.
///
/// ```swift
/// HTTPServer.start(port: 8080, router: myRouter).runReader(myEnv)
/// ```
public typealias HTTPServer<Env> = Reader<Env, Result<Void, Error>>

public extension Reader where Environment: Sendable, Output == Result<Void, Error> {
    /// Starts the HTTP server on `host:port` when run with an environment, and blocks until the server
    /// shuts down or an error occurs.
    ///
    /// ```swift
    /// HTTPServer.start(port: 8080, router: myRouter).runReader(myEnv)
    /// ```
    /// - Parameters:
    ///   - host: The address to listen on.
    ///   - port: The port to listen on.
    ///   - router: The HTTP routes.
    ///   - webSockets: Paths upgraded to WebSocket, each with its route.
    ///   - maximumWebSocketMessageSize: The largest WebSocket message accepted, in bytes.
    /// - Returns: The server, once run with the routes' environment.
    static func start(
        host: String = "127.0.0.1",
        port: Int,
        router: Router<Environment>,
        webSockets: [WebSocketRoute<Environment>] = [],
        maximumWebSocketMessageSize: Int = 1 << 20
    ) -> HTTPServer<Environment> {
        runServer(
            host: host,
            port: port,
            router: router,
            webSockets: webSockets,
            maximumWebSocketMessageSize: maximumWebSocketMessageSize
        )
    }
}

private func runServer<Env: Sendable>(
    host: String,
    port: Int,
    router: Router<Env>,
    webSockets: [WebSocketRoute<Env>],
    maximumWebSocketMessageSize: Int
) -> Reader<Env, Result<Void, Error>> {
    Reader { env in
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let requestHandler = SendableHandler(call: { router.handle($0)(env) })

        let result = Result<Void, Error> {
            let bootstrap = ServerBootstrap(group: group)
                .serverChannelOption(ChannelOptions.backlog, value: 256)
                .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
                .childChannelInitializer { channel in
                    configure(channel, requestHandler: requestHandler.call, upgrader: webSockets.isEmpty
                        ? nil
                        : webSocketUpgrader(webSockets, env: env, maximumMessageSize: maximumWebSocketMessageSize))
                }
                .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
                .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 1)

            let channel = try bootstrap.bind(host: host, port: port).wait()
            print("[NetworkServer] Listening on http://\(host):\(port)")
            try channel.closeFuture.wait()
        }

        if case let .failure(shutdownError) = Result(catching: { try group.syncShutdownGracefully() }) {
            print("[NetworkServer] Event loop shutdown error: \(shutdownError)")
        }

        return result
    }
}

/// An HTTP channel: routes through `requestHandler`, and when `upgrader` is given, WebSocket
/// upgrades too (the HTTP handler leaves the pipeline once a connection upgrades).
func configure(
    _ channel: any Channel,
    requestHandler: @escaping @Sendable (Request) -> Publisher<Response, ResponseError>,
    upgrader: NIOWebSocketServerUpgrader?
) -> EventLoopFuture<Void> {
    let http = HTTPChannelHandler(requestHandler)
    guard let upgrader else {
        return channel.pipeline.configureHTTPServerPipeline().flatMap { channel.pipeline.addHandler(http) }
    }
    let removeHTTP: @Sendable (ChannelHandlerContext) -> Void = { _ in channel.pipeline.removeHandler(http, promise: nil) }
    let upgrading = channel.pipeline.configureHTTPServerPipeline(withServerUpgrade: (upgraders: [upgrader], completionHandler: removeHTTP))
    return upgrading.flatMap { channel.pipeline.addHandler(http) }
}
#endif
