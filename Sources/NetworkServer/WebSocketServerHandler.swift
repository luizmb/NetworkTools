// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Foundation
import FP
@preconcurrency import NIOCore
import NIOHTTP1
import NIOWebSocket
import ReactiveConcurrency
import WebSocketClient

/// Runs one WebSocket session on an upgraded channel: whole frames in as messages, the session's
/// messages out as frames, pings answered and the closing handshake handled.
///
/// `@unchecked Sendable`: `outgoing` is only touched on the channel's event loop. Closures that run
/// elsewhere reach the context through `NIOLoopBound`, which checks they are back on that loop.
final class WebSocketServerHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let incoming: AsyncStream<WebSocketMessage>.Continuation
    private let replies: Publisher<WebSocketMessage, Never>
    private var outgoing: AnyCancellable?

    /// - Parameters:
    ///   - request: The upgrade request.
    ///   - session: The session, its environment already given.
    init(
        request: Request,
        session: @escaping @Sendable (Request, Publisher<WebSocketMessage, Never>) -> Publisher<WebSocketMessage, Never>
    ) {
        let (stream, continuation) = AsyncStream<WebSocketMessage>.makeStream(bufferingPolicy: .bufferingNewest(1_024))
        incoming = continuation
        replies = session(request, Publisher { continuation in
            for await message in stream {
                continuation.yield(message)
            }
            continuation.finish()
        })
    }

    func handlerAdded(context: ChannelHandlerContext) {
        let eventLoop = context.eventLoop
        let boundContext = NIOLoopBound(context, eventLoop: eventLoop)
        outgoing = replies.sink(
            receiveCompletion: { [weak self] _ in
                eventLoop.execute { [weak self] in
                    guard let self, outgoing != nil else { return }
                    outgoing = nil
                    close(boundContext.value, code: .normalClosure)
                }
            },
            receiveValue: { [weak self] message in
                eventLoop.execute { [weak self] in
                    guard let self, outgoing != nil else { return }
                    boundContext.value.writeAndFlush(wrapOutboundOut(Self.frame(message)), promise: nil)
                }
            }
        )
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .text:
            incoming.yield(.text(String(buffer: frame.unmaskedData)))
        case .binary:
            incoming.yield(.data(Data(frame.unmaskedData.readableBytesView)))
        case .ping:
            context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)), promise: nil)
        case .connectionClose:
            incoming.finish()
            outgoing?.cancel()
            outgoing = nil
            let channel = context.channel
            context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: frame.unmaskedData)))
                .whenComplete { _ in channel.close(promise: nil) }
        default:
            break
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        incoming.finish()
        outgoing?.cancel()
        outgoing = nil
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        close(context, code: .unexpectedServerError)
    }

    private func close(_ context: ChannelHandlerContext, code: WebSocketErrorCode) {
        var data = context.channel.allocator.buffer(capacity: 2)
        data.write(webSocketErrorCode: code)
        let channel = context.channel
        context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: data)))
            .whenComplete { _ in channel.close(promise: nil) }
    }

    private static func frame(_ message: WebSocketMessage) -> WebSocketFrame {
        switch message {
        case let .text(text): WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: text))
        case let .data(data): WebSocketFrame(fin: true, opcode: .binary, data: ByteBuffer(bytes: data))
        }
    }
}

/// The upgrader for a server's WebSocket routes: the first route matching the path whose
/// subprotocols suit the client takes the connection.
func webSocketUpgrader<Env: Sendable>(
    _ routes: [WebSocketRoute<Env>],
    env: Env,
    maximumMessageSize: Int
) -> NIOWebSocketServerUpgrader {
    @Sendable func choose(_ head: HTTPRequestHead) -> (session: WebSocketRoute<Env>.Session, protocol: String?)? {
        let offered = head.headers["Sec-WebSocket-Protocol"]
            .flatMap { $0.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return routes.lazy
            .compactMap { route in
                route.accept(head.uri).flatMap { session in route.negotiate(offered).map { (session: session, protocol: $0) } }
            }
            .first
    }
    return NIOWebSocketServerUpgrader(
        maxFrameSize: maximumMessageSize,
        shouldUpgrade: { channel, head in
            channel.eventLoop.makeSucceededFuture(
                choose(head).map { chosen in chosen.protocol.map { HTTPHeaders([("Sec-WebSocket-Protocol", $0)]) } ?? HTTPHeaders() }
            )
        },
        upgradePipelineHandler: { channel, head in
            guard let chosen = choose(head) else { return channel.close() }
            let request = Request(method: head.method, uri: head.uri, headers: head.headers.map { ($0.name, $0.value) }, body: Data())
            return channel.eventLoop.makeCompletedFuture {
                try channel.pipeline.syncOperations.addHandlers([
                    NIOWebSocketFrameAggregator(
                        minNonFinalFragmentSize: 0,
                        maxAccumulatedFrameCount: 1_024,
                        maxAccumulatedFrameSize: maximumMessageSize
                    ),
                    WebSocketServerHandler(request: request) { request, messages in chosen.session(request, messages)(env) },
                ])
            }
        }
    )
}
#endif
