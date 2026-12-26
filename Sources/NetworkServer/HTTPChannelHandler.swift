// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Foundation
import FP
@preconcurrency import NIOCore
import NIOHTTP1
import ReactiveConcurrency

final class HTTPChannelHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let requestHandler: @Sendable (Request) -> Publisher<Response, ResponseError>
    private var method: HTTPMethod = .GET
    private var uri: String = "/"
    private var headers: [(String, String)] = []
    private var body: [UInt8] = []
    /// The streamed body being written, cancelled when the client goes away. Only touched on the
    /// channel's event loop; closures that run elsewhere reach the context through `NIOLoopBound`,
    /// which checks they are back on that loop.
    private var streaming: AnyCancellable?

    init(_ requestHandler: @escaping @Sendable (Request) -> Publisher<Response, ResponseError>) {
        self.requestHandler = requestHandler
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)
        switch part {
        case let .head(head):
            method = head.method
            uri = head.uri
            headers = head.headers.map { ($0.name, $0.value) }
            body = []
        case let .body(buf):
            body.append(contentsOf: buf.readableBytesView)
        case .end:
            let request = Request(method: method, uri: uri, headers: headers, body: Data(body))
            let publisher = requestHandler(request)
            let eventLoop = context.eventLoop
            let boundContext = NIOLoopBound(context, eventLoop: eventLoop)
            Task { [weak self] in
                guard let self else { return }
                // `.asEffect`-analog for the server boundary: run the response `Publisher` to its
                // first result. A handler that emits nothing (`nil`) is a server-side bug → 500.
                let response: Response = switch await publisher.firstResultTask().run() {
                case let .success(r)?: r
                case let .failure(e)?: Response(e)
                case nil: Response(.serverError("Handler produced no response"))
                }
                eventLoop.execute { [weak self] in
                    guard let self else { return }
                    writeResponse(response, context: boundContext.value)
                }
            }
        }
    }

    private func writeResponse(_ response: Response, context: ChannelHandlerContext) {
        if let stream = response.stream {
            writeStream(stream, response: response, context: context)
            return
        }
        var headers = HTTPHeaders()
        response.headers.forEach { name, value in headers.add(name: name, value: value) }
        headers.add(name: "Content-Length", value: "\(response.body.count)")

        let head = HTTPResponseHead(version: .http1_1, status: response.status, headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)

        var buf = context.channel.allocator.buffer(capacity: response.body.count)
        buf.writeBytes(response.body)
        context.write(wrapOutboundOut(.body(.byteBuffer(buf))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    /// Writes the head without a length (so HTTP/1.1 uses chunked encoding), then each chunk as
    /// the stream emits it, and the end when it finishes.
    private func writeStream(_ stream: Publisher<Data, Never>, response: Response, context: ChannelHandlerContext) {
        var headers = HTTPHeaders()
        response.headers.forEach { name, value in headers.add(name: name, value: value) }
        let head = HTTPResponseHead(version: .http1_1, status: response.status, headers: headers)
        context.writeAndFlush(wrapOutboundOut(.head(head)), promise: nil)
        let eventLoop = context.eventLoop
        let boundContext = NIOLoopBound(context, eventLoop: eventLoop)
        streaming = stream.sink(
            receiveCompletion: { [weak self] _ in
                eventLoop.execute { [weak self] in
                    guard let self, streaming != nil else { return }
                    streaming = nil
                    boundContext.value.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
                }
            },
            receiveValue: { [weak self] chunk in
                eventLoop.execute { [weak self] in
                    guard let self, streaming != nil else { return }
                    let context = boundContext.value
                    var buffer = context.channel.allocator.buffer(capacity: chunk.count)
                    buffer.writeBytes(chunk)
                    context.writeAndFlush(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
                }
            }
        )
    }

    func channelInactive(context: ChannelHandlerContext) {
        streaming?.cancel()
        streaming = nil
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
#endif
