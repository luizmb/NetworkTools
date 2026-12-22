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
/// HTTPServer.start(port: 8080, router: myRouter).run(myEnv)
/// ```
public typealias HTTPServer<Env> = Reader<Env, Result<Void, Error>>

/// Where a served server listens. The port is the one actually bound, so port 0 tells you which port
/// the system picked.
public struct HTTPServerListening: Sendable, Hashable {
    public var host: String
    public var port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

/// Why a served server couldn't run.
public enum HTTPServerError: Error, Sendable, Hashable {
    /// The address couldn't be bound: in use, out of range, or not this machine's.
    case bindFailed(String)
}

public extension Reader where Environment: Sendable, Output == Result<Void, Error> {
    /// Starts the HTTP server on `host:port` when run with an environment, and blocks until the server
    /// shuts down or an error occurs.
    ///
    /// ```swift
    /// HTTPServer.start(port: 8080, router: myRouter).run(myEnv)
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

    /// The HTTP server as a lazy, cancellable publisher: subscribing binds `host:port`, cancelling
    /// stops the server.
    ///
    /// The publisher emits once, when the server listens, with the port actually bound. It finishes
    /// if the listening channel closes, and fails with ``HTTPServerError/bindFailed(_:)`` if it can't
    /// bind. Unlike ``start(host:port:router:webSockets:maximumWebSocketMessageSize:)`` it blocks no
    /// thread, so an app can serve only while its state asks for it.
    ///
    /// ```swift
    /// let server = HTTPServer.serve(port: 8080, router: myRouter).run(myEnv)
    /// // subscribe to start; cancel the subscription to stop
    /// ```
    /// - Parameters:
    ///   - host: The address to listen on.
    ///   - port: The port to listen on; 0 picks a free one.
    ///   - router: The HTTP routes.
    ///   - webSockets: Paths upgraded to WebSocket, each with its route.
    ///   - maximumWebSocketMessageSize: The largest WebSocket message accepted, in bytes.
    /// - Returns: The server, once run with the routes' environment.
    static func serve(
        host: String = "127.0.0.1",
        port: Int,
        router: Router<Environment>,
        webSockets: [WebSocketRoute<Environment>] = [],
        maximumWebSocketMessageSize: Int = 1 << 20
    ) -> Reader<Environment, Publisher<HTTPServerListening, HTTPServerError>> {
        Reader<Environment, Publisher<HTTPServerListening, HTTPServerError>> { env in
            Publisher<HTTPServerListening, HTTPServerError> { continuation async throws(HTTPServerError) in
                let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
                let bootstrap = serverBootstrap(
                    group: group,
                    env: env,
                    router: router,
                    webSockets: webSockets,
                    maximumWebSocketMessageSize: maximumWebSocketMessageSize
                )
                switch await bindServer(bootstrap, host: host, port: port) {
                case let .failure(error):
                    await shutDown(group)
                    continuation.fail(error)
                case let .success(channel):
                    continuation.yield(HTTPServerListening(host: host, port: channel.localAddress?.port ?? port))
                    await withTaskCancellationHandler {
                        _ = try? await channel.closeFuture.get()
                    } onCancel: {
                        channel.close(promise: nil)
                    }
                    await shutDown(group)
                    continuation.finish()
                }
            }
        }
    }
}

private func bindServer(_ bootstrap: ServerBootstrap, host: String, port: Int) async -> Result<any Channel, HTTPServerError> {
    do {
        return try await .success(bootstrap.bind(host: host, port: port).get())
    } catch {
        return .failure(.bindFailed(String(describing: error)))
    }
}

private func shutDown(_ group: MultiThreadedEventLoopGroup) async {
    do {
        try await group.shutdownGracefully()
    } catch {
        print("[NetworkServer] Event loop shutdown error: \(error)")
    }
}

private func serverBootstrap<Env: Sendable>(
    group: MultiThreadedEventLoopGroup,
    env: Env,
    router: Router<Env>,
    webSockets: [WebSocketRoute<Env>],
    maximumWebSocketMessageSize: Int
) -> ServerBootstrap {
    let requestHandler = SendableHandler(call: { router.handle($0)(env) })
    return ServerBootstrap(group: group)
        .serverChannelOption(ChannelOptions.backlog, value: 256)
        .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
        .childChannelInitializer { channel in
            configure(channel, requestHandler: requestHandler.call, upgrader: webSockets.isEmpty
                ? nil
                : webSocketUpgrader(webSockets, env: env, maximumMessageSize: maximumWebSocketMessageSize))
        }
        .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
        .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 1)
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

        let result = Result<Void, Error> {
            let bootstrap = serverBootstrap(
                group: group,
                env: env,
                router: router,
                webSockets: webSockets,
                maximumWebSocketMessageSize: maximumWebSocketMessageSize
            )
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
