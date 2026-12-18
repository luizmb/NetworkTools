// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Foundation
import NIOHTTP1
import ReactiveConcurrency

/// An HTTP response: a status, headers, and either a whole body or a stream of chunks.
///
/// `@unchecked Sendable` because `HTTPResponseStatus` and the header tuples are plain values; the
/// stream is a `Sendable` publisher.
public struct Response: @unchecked Sendable {
    public let status: HTTPResponseStatus
    public let headers: [(String, String)]
    public let body: Data
    /// When set, the body is sent chunk by chunk as the publisher emits (chunked transfer
    /// encoding), and the response ends when it finishes; `body` is ignored. The server subscribes
    /// when it writes the response and cancels when the client goes away.
    public let stream: Publisher<Data, Never>?

    public init(
        status: HTTPResponseStatus = .ok,
        headers: [(String, String)] = [],
        body: Data = Data()
    ) {
        self.init(status: status, headers: headers, body: body, stream: nil)
    }

    /// A streamed response.
    /// - Parameters:
    ///   - status: The status.
    ///   - headers: The headers; `Content-Length` is never sent.
    ///   - stream: The body's chunks.
    public init(status: HTTPResponseStatus = .ok, headers: [(String, String)] = [], stream: Publisher<Data, Never>) {
        self.init(status: status, headers: headers, body: Data(), stream: stream)
    }

    private init(status: HTTPResponseStatus, headers: [(String, String)], body: Data, stream: Publisher<Data, Never>?) {
        self.status = status
        self.headers = headers
        self.body = body
        self.stream = stream
    }

    init(_ error: ResponseError) {
        self.init(status: error.status, headers: error.headers, body: error.body)
    }
}
#endif
