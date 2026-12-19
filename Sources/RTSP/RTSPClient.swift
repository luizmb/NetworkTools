// SPDX-License-Identifier: Apache-2.0

import FP
import ReactiveConcurrency
import TCP

/// The effects an RTSP client needs, supplied at the application's boundary through `Reader`.
public struct RTSPWorld: Sendable {
    /// Opens the TCP connection.
    public let transport: TCPTransport

    /// Creates a world.
    /// - Parameter transport: Opens the TCP connection.
    public init(transport: TCPTransport) {
        self.transport = transport
    }
}

/// An RTSP client session as a stream transducer, like `MQTTClient`.
///
/// ```swift
/// let world = RTSPWorld(transport: TCPTransport.nio.runReader(TCPNIOWorld(group: group)))
/// let events = RTSPClient.session(
///     to: TCPEndpoint(host: "192.168.1.30", port: 7000),
///     headers: ["User-Agent": "AirPlay/680.6"],
///     requests: requests
/// ).runReader(world)
/// ```
///
/// Subscribing connects; every request from `requests` is sent in order with the next `CSeq`
/// and the session's persistent headers (`headers`, plus the `Session` id once a response gives
/// one), and comes back as ``RTSPClientEvent/response(_:to:)`` when its response arrives, so
/// requests may be pipelined. The session finishes, closing the connection, once `requests` has
/// finished and every response has arrived; cancelling it closes the connection too. It fails
/// when the connection does, when the server sends bytes that aren't RTSP, or when the server
/// closes with responses outstanding.
///
/// The protocol is ``RTSPClientMachine/step(_:)``; this function only connects it to the network.
public enum RTSPClient {
    /// Builds a client session.
    /// - Parameters:
    ///   - endpoint: The server.
    ///   - headers: Headers sent with every request (`User-Agent`…).
    ///   - requests: The requests to send, in order.
    /// - Returns: The session, waiting for its world.
    public static func session(
        to endpoint: TCPEndpoint,
        headers: RTSPHeaders = [:],
        requests: Publisher<RTSPRequest, Never>
    ) -> Reader<RTSPWorld, Publisher<RTSPClientEvent, RTSPClientError>> {
        session(to: endpoint, headers: headers, layer: .plain, requests: requests)
    }

    /// Builds a client session whose bytes go through `layer` (AirPlay 2's encrypted stream…).
    /// - Parameters:
    ///   - endpoint: The server.
    ///   - headers: Headers to send with every request.
    ///   - layer: Transforms the connection's bytes; its state is kept with the session's.
    ///   - requests: The requests to send, in order.
    /// - Returns: The session's events, given the world.
    public static func session<LayerState>(
        to endpoint: TCPEndpoint,
        headers: RTSPHeaders = [:],
        layer: ByteStreamLayer<LayerState, TCPError>,
        requests: Publisher<RTSPRequest, Never>
    ) -> Reader<RTSPWorld, Publisher<RTSPClientEvent, RTSPClientError>> {
        session(to: endpoint, headers: headers, layer: layer, control: absurd, actions: requests.map(RTSPClientAction<Never>.request))
    }

    /// Builds a client session whose layer the application steers in step with its requests: each
    /// ``RTSPClientAction/layer(_:)`` runs `control` over the layer's state after everything before it
    /// in `actions` and before everything after it. AirPlay 2 switches a
    /// `ByteStreamLayer.switchable` layer to encryption this way, between the `/pair-verify` response
    /// and the next request.
    ///
    /// Send a switch only once the response to the last request before it has arrived: a response
    /// still on its way would otherwise reach the new layer. AirPlay does so naturally, since the keys
    /// come from the `/pair-verify` response.
    ///
    /// ```swift
    /// RTSPClient.session(to: speaker, layer: .switchable(encrypted), control: { .switchOn($0, using: encrypted) }, actions: actions)
    /// ```
    /// - Parameters:
    ///   - endpoint: The server.
    ///   - headers: Headers to send with every request.
    ///   - layer: Transforms the connection's bytes; its state is kept with the session's.
    ///   - control: What a layer action does to the layer's state.
    ///   - actions: The requests to send and the layer actions, in order.
    /// - Returns: The session's events, given the world.
    public static func session<LayerState, Control>(
        to endpoint: TCPEndpoint,
        headers: RTSPHeaders = [:],
        layer: ByteStreamLayer<LayerState, TCPError>,
        control: @escaping @Sendable (Control) -> Stateful<LayerState, Void>,
        actions: Publisher<RTSPClientAction<Control>, Never>
    ) -> Reader<RTSPWorld, Publisher<RTSPClientEvent, RTSPClientError>> {
        Reader { world in
            world.transport.connect(endpoint)
                .mapError(RTSPClientError.connection)
                .flatMap(maxPublishers: 1) { connection in
                    run(connection, layer: layer, control: control, initial: RTSPClientState(headers: headers), actions: actions)
                }
        }
    }

    static func run<LayerState, Control>(
        _ connection: TCPConnection,
        layer: ByteStreamLayer<LayerState, TCPError>,
        control: @escaping @Sendable (Control) -> Stateful<LayerState, Void>,
        initial: RTSPClientState,
        actions: Publisher<RTSPClientAction<Control>, Never>
    ) -> Publisher<RTSPClientEvent, RTSPClientError> {
        let received = connection.receive
            .map(RTSPClientInput.received)
            .append(.closed)
            .tryCatch { Publisher<RTSPClientInput, Never>.just(.failed($0)) }
            .map(RTSPLayeredInput<Control>.client)
        let step = RTSPLayered.step(layer, control: control)
        return actions.map(RTSPLayeredInput.action)
            .append(.client(.requestsFinished))
            .merge(with: received)
            .scan((state: RTSPLayered(client: initial, layer: layer.initial), commands: [RTSPClientCommand]())) { fold, input in
                let (commands, state) = step(input).runStateful(fold.state)
                return (state: state, commands: commands)
            }
            .setFailureType(to: RTSPClientError.self)
            .flatMap(maxPublishers: 1) { fold in perform(fold.commands, on: connection) }
            .prefix { $0 != nil }
            .compactMap { $0 }
    }

    static func perform(_ commands: [RTSPClientCommand], on connection: TCPConnection) -> Publisher<RTSPClientEvent?, RTSPClientError> {
        commands
            .map { command in
                switch command {
                case let .send(bytes): connection.send(bytes).mapError(RTSPClientError.connection).flatMap { _ in .empty() }
                case let .emit(event): .just(event)
                case let .fail(error): .fail(error)
                case .finish: connection.close().setFailureType(to: RTSPClientError.self).map { _ in nil }
                }
            }
            .reduce(Publisher<RTSPClientEvent?, RTSPClientError>.empty()) { $0.append($1) }
    }
}
