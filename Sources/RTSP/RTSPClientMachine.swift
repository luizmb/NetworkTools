// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros
import TCP

/// What happened on an RTSP client session.
@Prisms([.prisms])
public enum RTSPClientEvent: Sendable, Hashable {
    /// The response to a request, matched by `CSeq`. `request` is as sent, with its `CSeq` and the
    /// session's persistent headers.
    case response(RTSPResponse, to: RTSPRequest)
    /// A request the server sent (RFC 2326 allows `ANNOUNCE`, `REDIRECT`… from the server).
    case serverRequest(RTSPRequest)
    /// A response whose `CSeq` matches no request awaiting one.
    case unmatchedResponse(RTSPResponse)
    /// A request that couldn't be encoded, so wasn't sent; the session goes on.
    case rejected(RTSPRequest, RTSPEncodingError)
}

/// Why an RTSP client session ended early.
public enum RTSPClientError: Error, Sendable, Hashable {
    /// Connecting, receiving or sending failed.
    case connection(TCPError)
    /// The server sent bytes that aren't RTSP; the stream can't be followed past them.
    case decoding(RTSPDecodingError)
    /// The server closed the connection while these requests (by `CSeq`) awaited responses.
    case closedWithPending([Int])
}

/// What the application sends into a layered session: a request, or an action on the session's
/// byte-stream layer, kept in order with the requests.
public enum RTSPClientAction<Control: Sendable>: Sendable {
    /// Send a request.
    case request(RTSPRequest)
    /// Run the session's layer control with this value (switching on encryption…).
    case layer(Control)
}

extension RTSPClientAction: Equatable where Control: Equatable {}
extension RTSPClientAction: Hashable where Control: Hashable {}

/// A client session's inputs.
public enum RTSPClientInput: Sendable, Hashable {
    /// The application asks for a request to be sent.
    case request(RTSPRequest)
    /// The application has no more requests; the session ends once every response has arrived.
    case requestsFinished
    /// Bytes arrived.
    case received([UInt8])
    /// The server closed the connection.
    case closed
    /// The connection failed.
    case failed(TCPError)
}

/// What the session's driver does.
public enum RTSPClientCommand: Sendable, Hashable {
    /// Write bytes.
    case send([UInt8])
    /// Report an event.
    case emit(RTSPClientEvent)
    /// End the session with an error.
    case fail(RTSPClientError)
    /// End the session (closing the connection).
    case finish
}

/// A client session's state.
@Lenses(.lensesOnly)
public struct RTSPClientState: Sendable, Hashable {
    /// The `CSeq` the next request gets.
    public let nextCSeq: Int
    /// Headers added to every request: the session's own and the `Session` id the server gave.
    public let headers: RTSPHeaders
    /// Requests awaiting a response, by `CSeq`.
    public let pending: [Int: RTSPRequest]
    /// Received bytes not yet a whole message.
    public let buffer: [UInt8]
    /// Whether the application has finished asking.
    public let requestsFinished: Bool

    /// Creates a state.
    /// - Parameters:
    ///   - nextCSeq: The next `CSeq`.
    ///   - headers: The persistent headers.
    ///   - pending: Requests awaiting a response.
    ///   - buffer: Partial bytes.
    ///   - requestsFinished: Whether the application has finished asking.
    public init(
        nextCSeq: Int = 1,
        headers: RTSPHeaders = [:],
        pending: [Int: RTSPRequest] = [:],
        buffer: [UInt8] = [],
        requestsFinished: Bool = false
    ) {
        self.nextCSeq = nextCSeq
        self.headers = headers
        self.pending = pending
        self.buffer = buffer
        self.requestsFinished = requestsFinished
    }
}

/// The RTSP client protocol as a pure state machine: numbering requests, adding persistent
/// headers, framing and decoding what arrives, and matching responses to requests.
public enum RTSPClientMachine {
    /// One step.
    /// - Parameter input: What happened.
    /// - Returns: The commands for the driver, threading the state.
    public static func step(_ input: RTSPClientInput) -> Stateful<RTSPClientState, [RTSPClientCommand]> {
        switch input {
        case let .request(request): send(request)
        case .requestsFinished: finishRequests
        case let .received(bytes): receive(bytes)
        case .closed: closed
        case let .failed(error): Stateful { _ in [.fail(.connection(error))] }
        }
    }

    static func send(_ request: RTSPRequest) -> Stateful<RTSPClientState, [RTSPClientCommand]> {
        Stateful { state in
            let numbered = request.with(headers: state.headers.merging(request.headers).setting("CSeq", to: String(state.nextCSeq)))
            switch RTSPCodec.requestEncoder.run(numbered) {
            case let .success(bytes):
                state = state.with(nextCSeq: state.nextCSeq + 1, pending: state.pending.merging([state.nextCSeq: numbered]) { $1 })
                return [.send(bytes)]
            case let .failure(error):
                return [.emit(.rejected(request, error))]
            }
        }
    }

    static let finishRequests = Stateful<RTSPClientState, [RTSPClientCommand]> { state in
        state = state.with(requestsFinished: true)
        return state.pending.isEmpty ? [.finish] : []
    }

    static let closed = Stateful<RTSPClientState, [RTSPClientCommand]> { state in
        state.pending.isEmpty ? [.finish] : [.fail(.closedWithPending(state.pending.keys.sorted()))]
    }

    static func receive(_ bytes: [UInt8]) -> Stateful<RTSPClientState, [RTSPClientCommand]> {
        Stateful { state in
            switch RTSPCodec.framing.run(state.buffer + bytes) {
            case let .failure(error):
                return [.fail(.decoding(error))]
            case let .success(framed):
                state = state.with(buffer: framed.rest)
                let commands = framed.messages.flatMap { message in deliver(message).runInPlace(&state) }
                let done = state.requestsFinished && state.pending.isEmpty && !commands.contains { $0.isFailure }
                return commands + (done ? [.finish] : [])
            }
        }
    }

    static func deliver(_ bytes: [UInt8]) -> Stateful<RTSPClientState, [RTSPClientCommand]> {
        Stateful { state in
            switch RTSPCodec.decoder.run(bytes) {
            case let .failure(error):
                return [.fail(.decoding(error))]
            case let .success(.request(request)):
                return [.emit(.serverRequest(request))]
            case let .success(.response(response)):
                guard let cseq = response.cseq, let request = state.pending[cseq] else { return [.emit(.unmatchedResponse(response))] }
                state = state.with(
                    headers: response.headers["Session"].map(sessionID).map { state.headers.setting("Session", to: $0) } ?? state.headers,
                    pending: state.pending.filter { $0.key != cseq }
                )
                return [.emit(.response(response, to: request))]
            }
        }
    }

    /// A `Session` header's id, without its `;timeout=` parameter.
    static func sessionID(_ value: String) -> String {
        String(value.prefix { $0 != ";" })
    }
}

extension RTSPClientCommand {
    var isFailure: Bool {
        if case .fail = self { true } else { false }
    }
}
