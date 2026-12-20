// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import FP
import HTTPRouting
import ReactiveConcurrency
import WebSocketClient

/// A WebSocket endpoint: the requests it upgrades, and the session it runs on each connection.
///
/// A session is a stream transducer: from the request and the client's messages to the messages
/// sent back. The server subscribes to the result when the connection opens; when it finishes the
/// server closes the connection, and when the client closes, the client's messages finish.
public struct WebSocketRoute<Env: Sendable>: Sendable {
    /// The session of one connection.
    public typealias Session = @Sendable (Request, Publisher<WebSocketMessage, Never>) -> Reader<Env, Publisher<WebSocketMessage, Never>>

    /// The subprotocols accepted, in order of preference; empty accepts a client that offers none.
    public let protocols: [String]
    /// The session for a request target this route matches, given the value it matched.
    let accept: @Sendable (String) -> Session?

    /// A route whose session gets the value its route matched (a room name, an id, …).
    /// - Parameters:
    ///   - route: The requests to upgrade, matched as a `GET`.
    ///   - protocols: The subprotocols accepted (`Sec-WebSocket-Protocol`), most preferred first.
    ///   - session: What to send back, given the matched value, the request and the client's messages.
    public init<R: Sendable>(
        _ route: Route<R>,
        protocols: [String] = [],
        session: @escaping @Sendable (R, Request, Publisher<WebSocketMessage, Never>) -> Reader<Env, Publisher<WebSocketMessage, Never>>
    ) {
        self.protocols = protocols
        accept = { target in
            (try? route.match(RouteRequest(method: "GET", target: target)).get()).map { value in
                { request, messages in session(value, request, messages) }
            }
        }
    }

    /// A route that matches without a value (`Route.get.path("chat").end`).
    /// - Parameters:
    ///   - route: The requests to upgrade, matched as a `GET`.
    ///   - protocols: The subprotocols accepted (`Sec-WebSocket-Protocol`), most preferred first.
    ///   - session: What to send back, given the request and the client's messages.
    public init(_ route: Route<Void>, protocols: [String] = [], session: @escaping Session) {
        self.init(route, protocols: protocols) { _, request, messages in session(request, messages) }
    }

    /// The subprotocol to answer with for what the client offered: `.some(nil)` to accept without
    /// one, `nil` to refuse.
    func negotiate(_ offered: [String]) -> String?? {
        if protocols.isEmpty { return offered.isEmpty ? .some(nil) : nil }
        return protocols.first(where: offered.contains).map(Optional.some)
    }
}

public extension WebSocketRoute {
    /// Sends back whatever the client sends: handy for tests and health checks.
    static func echo(_ route: Route<Void>) -> WebSocketRoute {
        WebSocketRoute(route) { _, messages in Reader { _ in messages } }
    }
}
#endif
