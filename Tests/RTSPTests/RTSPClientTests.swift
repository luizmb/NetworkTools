// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import ReactiveConcurrency
import RTSP
import TCP
import Testing

private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

private func step(_ inputs: [RTSPClientInput],
                  from state: RTSPClientState = RTSPClientState()) -> (commands: [RTSPClientCommand], state: RTSPClientState) {
    inputs.reduce((commands: [RTSPClientCommand](), state: state)) { fold, input in
        let (commands, state) = RTSPClientMachine.step(input).runStateful(fold.state)
        return (fold.commands + commands, state)
    }
}

@Suite struct RTSPClientMachineTests {
    @Test func numbersRequestsAndAddsPersistentHeaders() {
        let run = step(
            [.request(RTSPRequest(method: .options, uri: "*")), .request(RTSPRequest(method: .get, uri: "/info"))],
            from: RTSPClientState(headers: ["User-Agent": "test"])
        )
        #expect(run.commands == [
            .send(bytes("OPTIONS * RTSP/1.0\r\nUser-Agent: test\r\nCSeq: 1\r\n\r\n")),
            .send(bytes("GET /info RTSP/1.0\r\nUser-Agent: test\r\nCSeq: 2\r\n\r\n")),
        ])
        #expect(run.state.nextCSeq == 3)
        #expect(run.state.pending.keys.sorted() == [1, 2])
    }

    @Test func matchesResponsesByCSeqInAnyOrderAndAcrossChunks() {
        let options = RTSPRequest(method: .options, uri: "*")
        let info = RTSPRequest(method: .get, uri: "/info")
        let second = bytes("RTSP/1.0 200 OK\r\nCSeq: 2\r\nContent-Length: 1\r\n\r\nx")
        let first = bytes("RTSP/1.0 200 OK\r\nCSeq: 1\r\n\r\n")
        let chunks = [Array(second.prefix(20)), Array(second.dropFirst(20)) + first]
        let run = step([.request(options), .request(info)] + chunks.map(RTSPClientInput.received))
        let responses = run.commands.compactMap { command -> (Int?, String)? in
            if case let .emit(.response(response, request)) = command { (response.cseq, request.uri) } else { nil }
        }
        #expect(responses.map(\.0) == [2, 1])
        #expect(responses.map(\.1) == ["/info", "*"])
        #expect(run.state.pending.isEmpty)
        #expect(run.state.buffer.isEmpty)
    }

    @Test func remembersTheSessionIDWithoutItsTimeout() {
        let run = step([
            .request(RTSPRequest(method: .setup, uri: "rtsp://10.0.0.2/stream")),
            .received(bytes("RTSP/1.0 200 OK\r\nCSeq: 1\r\nSession: 12345678;timeout=60\r\n\r\n")),
            .request(RTSPRequest(method: .record, uri: "rtsp://10.0.0.2/stream")),
        ])
        #expect(run.state.headers["Session"] == "12345678")
        #expect(run.commands.last == .send(bytes("RECORD rtsp://10.0.0.2/stream RTSP/1.0\r\nSession: 12345678\r\nCSeq: 2\r\n\r\n")))
    }

    @Test func reportsServerRequestsAndUnmatchedResponses() {
        let run = step([.received(bytes("ANNOUNCE rtsp://x RTSP/1.0\r\nCSeq: 9\r\n\r\nRTSP/1.0 200 OK\r\nCSeq: 5\r\n\r\n"))])
        #expect(run.commands == [
            .emit(.serverRequest(RTSPRequest(method: .announce, uri: "rtsp://x", headers: ["CSeq": "9"]))),
            .emit(.unmatchedResponse(RTSPResponse(statusCode: 200, reason: "OK", headers: ["CSeq": "5"]))),
        ])
    }

    @Test func rejectsARequestItCantEncodeAndGoesOn() {
        let bad = RTSPRequest(method: "NO GOOD", uri: "*")
        let run = step([.request(bad), .request(RTSPRequest(method: .options, uri: "*"))])
        #expect(run.commands == [
            .emit(.rejected(bad, .invalidStartLine("NO GOOD * RTSP/1.0"))),
            .send(bytes("OPTIONS * RTSP/1.0\r\nCSeq: 1\r\n\r\n"))
        ])
    }

    @Test func finishesOnceRequestsAreDoneAndAnswered() {
        let waiting = step([.request(RTSPRequest(method: .options, uri: "*")), .requestsFinished])
        #expect(waiting.commands.last != .finish)
        let answered = step([.received(bytes("RTSP/1.0 200 OK\r\nCSeq: 1\r\n\r\n"))], from: waiting.state)
        #expect(answered.commands.last == .finish)
        #expect(step([.requestsFinished]).commands == [.finish])
    }

    @Test func failsWhenTheServerClosesWithResponsesOutstanding() {
        let run = step([.request(RTSPRequest(method: .options, uri: "*")), .closed])
        #expect(run.commands.last == .fail(.closedWithPending([1])))
        #expect(step([.closed]).commands == [.finish])
    }

    @Test func failsOnBytesThatArentRTSP() {
        #expect(step([.received(bytes("garbage\r\n\r\n"))]).commands == [.fail(.decoding(.malformedStartLine("garbage")))])
    }
}

/// A server that answers each request with `200 OK`, echoing its `CSeq` and URI as the body.
private func echoServer() -> TCPTransport {
    TCPTransport { _ in
        .future { () async -> Result<TCPConnection, TCPError> in
            let (inbound, sink) = AsyncStream<[UInt8]>.makeStream()
            let buffer = Buffer()
            return .success(TCPConnection(
                receive: DeferredStream { inbound }.eraseToPublisher().setFailureType(to: TCPError.self),
                send: { request in
                    .future { () async -> Result<Void, TCPError> in
                        for message in await buffer.append(request) {
                            let body = Array(message.uri.utf8)
                            let head = "RTSP/1.0 200 OK\r\nCSeq: \(message.cseq)\r\nContent-Length: \(body.count)\r\n\r\n"
                            sink.yield(Array(head.utf8) + body)
                        }
                        return .success(())
                    }
                },
                close: { Publisher<Void, Never> { continuation async throws(Never) in sink.finish(); continuation.yield(()) } }
            ))
        }
    }
}

private actor Buffer {
    var bytes: [UInt8] = []

    func append(_ chunk: [UInt8]) -> [(cseq: String, uri: String)] {
        bytes += chunk
        guard let framed = try? RTSPCodec.framing.run(bytes).get() else { return [] }
        bytes = framed.rest
        return framed.messages.compactMap { try? RTSPCodec.decoder.run($0).get().request }.map { ($0.headers["CSeq"] ?? "", $0.uri) }
    }
}

private let server = TCPEndpoint(host: "10.0.0.2", port: 7_000)

@Suite struct RTSPClientSessionTests {
    @Test func aSessionSendsEveryRequestAndFinishesWhenAnswered() async {
        let requests = Publisher<RTSPRequest, Never>.sequence([
            RTSPRequest(method: .options, uri: "*"),
            RTSPRequest(method: .get, uri: "/info"),
        ])
        let events = await RTSPClient.session(to: server, requests: requests)
            .runReader(RTSPWorld(transport: echoServer()))
            .collect()
            .firstResultTask()
            .run()
        let bodies = (try? events?.get())?.compactMap { event -> String? in
            guard case let .response(response, request) = event else { return nil }
            return "\(request.uri)=\(String(response.body.map { Character(Unicode.Scalar($0)) }))"
        }
        #expect(bodies == ["*=*", "/info=/info"])
    }

    @Test func aLayerSeesEveryWriteInOrderWithItsStateKeptByTheSession() async {
        let requests = Publisher<RTSPRequest, Never>.sequence([
            RTSPRequest(method: .options, uri: "*"),
            RTSPRequest(method: .get, uri: "/info"),
            RTSPRequest(method: .get, uri: "/x"),
        ])
        let wire = Untagging()
        let events = await RTSPClient.session(to: server, layer: counterTagging, requests: requests)
            .runReader(RTSPWorld(transport: wire.wrapping(echoServer())))
            .collect()
            .firstResultTask()
            .run()
        #expect((try? events?.get())?.count == 3)
        #expect(wire.tags == [0, 1, 2])
    }

    @Test func aLayerFailureFailsTheSession() async {
        let refusing = ByteStreamLayer<NoLayerState, TCPError>(
            initial: NoLayerState(),
            outbound: { _ in .pure(.failure(.connectionLost("sealing failed"))) },
            inbound: { .pure(.success($0)) }
        )
        let result = await RTSPClient.session(to: server, layer: refusing, requests: .just(RTSPRequest(method: .options, uri: "*")))
            .runReader(RTSPWorld(transport: echoServer()))
            .collect()
            .firstResultTask()
            .run()
        #expect(result == .failure(.connection(.connectionLost("sealing failed"))))
    }

    @Test func aLayerActionTakesEffectExactlyBetweenTheRequestsAroundIt() async {
        let tag: @Sendable (UInt8) -> ByteStreamLayer<NoLayerState, TCPError> = { key in
            ByteStreamLayer(
                initial: NoLayerState(),
                outbound: { .pure(.success([key] + $0)) },
                inbound: { bytes in .pure(bytes.first == key ? .success(Array(bytes.dropFirst())) : .failure(.connectionLost("untagged"))) }
            )
        }
        // As AirPlay does: send /pair-verify, and only once its (plaintext) response is in, switch and go on.
        let (later, application) = AsyncStream<RTSPClientAction<UInt8>>.makeStream()
        let actions = Publisher<RTSPClientAction<UInt8>, Never>.just(.request(RTSPRequest(method: .post, uri: "/pair-verify")))
            .append(DeferredStream { later }.eraseToPublisher())
        let wire = Tagged(key: 0xEE)
        let events = await RTSPClient.session(
            to: server,
            layer: .switchable(tag),
            control: { key in .switchOn(key, using: tag) },
            actions: actions
        )
        .runReader(RTSPWorld(transport: wire.wrapping(echoServer())))
        .handleEvents(receiveOutput: { event in
            guard case let .response(_, request) = event, request.uri == "/pair-verify" else { return }
            application.yield(.layer(0xEE))
            application.yield(.request(RTSPRequest(method: .get, uri: "/info")))
            application.yield(.request(RTSPRequest(method: .setup, uri: "/stream")))
            application.finish()
        })
        .collect()
        .firstResultTask()
        .run()
        let uris = (try? events?.get())?.compactMap { event -> String? in
            guard case let .response(_, request) = event else { return nil }
            return request.uri
        }
        #expect(uris == ["/pair-verify", "/info", "/stream"])
        #expect(wire.tagged == [false, true, true])
    }

    @Test func aFailedConnectionFailsTheSession() async {
        let result = await RTSPClient.session(to: server, requests: .empty())
            .runReader(RTSPWorld(transport: .unavailable))
            .collect()
            .firstResultTask()
            .run()
        #expect(result == .failure(.connection(.connectionFailed("this runtime does not open TCP connections"))))
    }
}

/// A layer that prefixes every write with a running counter: stands in for a cipher's nonce.
private let counterTagging = ByteStreamLayer<UInt8, TCPError>(
    initial: 0,
    outbound: { bytes in
        Stateful { counter in
            let tag = counter
            counter &+= 1
            return .success([tag] + bytes)
        }
    },
    inbound: { .pure(.success($0)) }
)

/// Strips the tag `counterTagging` adds and records it.
/// Test double shared between the session's send tasks and the test; state is guarded by `lock`.
private final class Untagging: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [UInt8] = []

    var tags: [UInt8] { lock.withLock { seen } }

    func wrapping(_ transport: TCPTransport) -> TCPTransport {
        TCPTransport { endpoint in
            transport.connect(endpoint).map { connection in
                TCPConnection(
                    receive: connection.receive,
                    send: { bytes in
                        self.lock.withLock { self.seen.append(bytes.first ?? 0xFF) }
                        return connection.send(Array(bytes.dropFirst()))
                    },
                    close: connection.close
                )
            }
        }
    }
}

/// The far side of a layer that prefixes `key` once switched: records whether each write carried it,
/// strips it before the server sees the bytes, and adds it to the server's replies from then on.
/// Test double shared between the session's tasks and the test; state is guarded by `lock`.
private final class Tagged: @unchecked Sendable {
    private let key: UInt8
    private let lock = NSLock()
    private var seen: [Bool] = []

    init(key: UInt8) {
        self.key = key
    }

    var tagged: [Bool] { lock.withLock { seen } }

    func wrapping(_ transport: TCPTransport) -> TCPTransport {
        TCPTransport { endpoint in
            transport.connect(endpoint).map { connection in
                TCPConnection(
                    receive: connection.receive.map { bytes in
                        self.lock.withLock { self.seen.contains(true) } ? [self.key] + bytes : bytes
                    },
                    send: { bytes in
                        let isTagged = bytes.first == self.key
                        self.lock.withLock { self.seen.append(isTagged) }
                        return connection.send(isTagged ? Array(bytes.dropFirst()) : bytes)
                    },
                    close: connection.close
                )
            }
        }
    }
}
