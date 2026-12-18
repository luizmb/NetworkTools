// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Foundation
import ReactiveConcurrency
import SSE

public extension Response {
    /// A Server-Sent Events response (`text/event-stream`) serving `messages` as they come.
    ///
    /// Each message is written with ``SSE/SSECodec/encoder``. A message the encoder rejects (an
    /// event type or ID with a line break, an ID with NUL, a negative retry) ends the stream there,
    /// since nothing after it could be read reliably; validate messages before they reach here to
    /// avoid it. Send ``SSE/SSEMessage/comment(_:)`` now and then to keep idle connections open.
    /// - Parameters:
    ///   - messages: The stream, subscribed when the response is written.
    ///   - headers: Extra headers, after `Content-Type` and `Cache-Control`.
    /// - Returns: The streamed response.
    static func eventStream(_ messages: Publisher<SSEMessage, Never>, headers: [(String, String)] = []) -> Response {
        Response(
            headers: [("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache")] + headers,
            stream: messages
                .map { SSECodec.encoder.run($0).map { Data($0.utf8) } }
                .prefix { (try? $0.get()) != nil }
                .compactMap { try? $0.get() }
        )
    }
}
#endif
