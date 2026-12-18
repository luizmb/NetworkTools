// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import FP
import ReactiveConcurrency
import WebSocketClient

/// A WebSocket endpoint: the path it upgrades, and the session it runs on each connection.
///
/// A session is a stream transducer: from the request and the client's messages to the messages
/// sent back. The server subscribes to the result when the connection opens; when it finishes the
/// server closes the connection, and when the client closes, the client's messages finish.
public struct WebSocketRoute<Env: Sendable>: Sendable {
    /// The session of one connection.
    public typealias Session = @Sendable (Request, Publisher<WebSocketMessage, Never>) -> Reader<Env, Publisher<WebSocketMessage, Never>>

    /// The path, as in ``Route`` (`:name` segments match anything).
    public let pattern: String
    /// The subprotocols accepted, in order of preference; empty accepts a client that offers none.
    public let protocols: [String]
    let session: Session
    private let path: PathPattern

    /// - Parameters:
    ///   - pattern: The path to upgrade.
    ///   - protocols: The subprotocols accepted (`Sec-WebSocket-Protocol`), most preferred first.
    ///   - session: What to send back, given the request and the client's messages.
    public init(_ pattern: String, protocols: [String] = [], session: @escaping Session) {
        self.pattern = pattern
        self.protocols = protocols
        self.session = session
        path = PathPattern(pattern)
    }

    /// Whether this route takes a request for `path`.
    func matches(_ path: String) -> Bool {
        self.path.match(path) != nil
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
    static func echo(_ pattern: String) -> WebSocketRoute {
        WebSocketRoute(pattern) { _, messages in Reader { _ in messages } }
    }
}
#endif
