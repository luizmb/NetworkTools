// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import RTSP
import Testing

private typealias TestGen<A> = Gen<SplitMix64, A>

private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

@Suite struct RTSPCodecTests {
    @Test func encodesARequestWithABody() {
        let request = RTSPRequest(
            method: .post,
            uri: "/pair-setup",
            headers: ["CSeq": "3", "Content-Type": "application/octet-stream"],
            body: [0x06, 0x01, 0x01]
        )
        let expected = bytes("POST /pair-setup RTSP/1.0\r\nCSeq: 3\r\nContent-Type: application/octet-stream\r\nContent-Length: 3\r\n\r\n")
            + [0x06, 0x01, 0x01]
        #expect(RTSPCodec.requestEncoder.run(request) == .success(expected))
    }

    @Test func encodesARequestWithoutABody() {
        let request = RTSPRequest(method: .options, uri: "*", headers: ["CSeq": "1"])
        #expect(RTSPCodec.requestEncoder.run(request) == .success(bytes("OPTIONS * RTSP/1.0\r\nCSeq: 1\r\n\r\n")))
    }

    @Test func theBodyDecidesContentLength() {
        let request = RTSPRequest(method: .options, uri: "*", headers: ["Content-Length": "99"])
        #expect(RTSPCodec.requestEncoder.run(request) == .success(bytes("OPTIONS * RTSP/1.0\r\n\r\n")))
    }

    @Test func decodesTheRFCsOptionsResponse() {
        let text = "RTSP/1.0 200 OK\r\nCSeq: 1\r\nPublic: DESCRIBE, SETUP, TEARDOWN, PLAY, PAUSE\r\n\r\n"
        #expect(RTSPCodec.decoder.run(bytes(text)) == .success(.response(RTSPResponse(
            statusCode: 200,
            reason: "OK",
            headers: ["CSeq": "1", "Public": "DESCRIBE, SETUP, TEARDOWN, PLAY, PAUSE"]
        ))))
    }

    @Test func decodesAResponseBodyAndDropsContentLength() throws {
        let text = bytes("RTSP/1.0 200 OK\r\nContent-Length: 2\r\nCSeq: 4\r\n\r\n") + [0xAB, 0xCD]
        let response = RTSPCodec.decoder.run(text).map(RTSPMessage.prism.response.preview)
        #expect(response == .success(RTSPResponse(statusCode: 200, reason: "OK", headers: ["CSeq": "4"], body: [0xAB, 0xCD])))
        #expect(try RTSPCodec.decoder.run(text).get().response?.cseq == 4)
    }

    @Test func decodesARequestAndHeaderNamesIgnoreCase() throws {
        let message = try RTSPCodec.decoder.run(bytes("GET /info RTSP/1.0\r\ncseq:  7 \r\n\r\n")).get()
        let request = try #require(message.request)
        #expect(request.method == .get)
        #expect(request.uri == "/info")
        #expect(request.headers["CSeq"] == "7")
    }

    @Test func rejectsMalformedMessages() {
        #expect(RTSPCodec.decoder.run(bytes("RTSP/1.0 abc OK\r\n\r\n")) == .failure(.malformedStartLine("RTSP/1.0 abc OK")))
        #expect(RTSPCodec.decoder.run(bytes("NONSENSE\r\n\r\n")) == .failure(.malformedStartLine("NONSENSE")))
        #expect(RTSPCodec.decoder.run(bytes("RTSP/1.0 200 OK\r\nno colon\r\n\r\n")) == .failure(.malformedHeader("no colon")))
        #expect(RTSPCodec.decoder.run(bytes("RTSP/1.0 200 OK\r\nContent-Length: -1\r\n\r\n")) == .failure(.invalidContentLength("-1")))
        #expect(RTSPCodec.decoder
            .run(bytes("RTSP/1.0 200 OK\r\nContent-Length: 4\r\n\r\nab")) == .failure(.lengthMismatch(expected: 4, available: 2)))
        #expect(RTSPCodec.decoder.run([0x52, 0xFF, 13, 10, 13, 10]) == .failure(.invalidText))
    }

    @Test func refusesToEncodeWhatTheTextFormatCantHold() {
        let badMethod = RTSPRequest(method: "BAD METHOD", uri: "*")
        #expect(RTSPCodec.requestEncoder.run(badMethod) == .failure(.invalidStartLine("BAD METHOD * RTSP/1.0")))
        let injected = RTSPHeader(name: "X", value: "a\r\nEvil: 1")
        #expect(RTSPCodec.requestEncoder
            .run(RTSPRequest(method: .options, uri: "*", headers: RTSPHeaders([injected]))) == .failure(.invalidHeader(injected)))
        let badCode = RTSPResponse(statusCode: 42, reason: "Nope")
        #expect(RTSPCodec.responseEncoder.run(badCode) == .failure(.invalidStartLine("RTSP/1.0 42 Nope")))
    }

    @Test func startLinesParseAndPrintFromOneDescription() {
        let options = RTSPStartLine.request(method: "OPTIONS", uri: "*", version: "RTSP/1.0")
        let ok = RTSPStartLine.status(version: "RTSP/1.0", code: 200, reason: "OK")
        #expect(RTSPCodec.startLine.parseAll("OPTIONS * RTSP/1.0") == .success(options))
        #expect(RTSPCodec.startLine.print(options).map(String.init) == .success("OPTIONS * RTSP/1.0"))
        #expect(RTSPCodec.startLine.parseAll("RTSP/1.0 200 OK") == .success(ok))
        #expect(RTSPCodec.startLine.print(ok).map(String.init) == .success("RTSP/1.0 200 OK"))
        let spacedReason = RTSPStartLine.status(version: "HTTP/1.1", code: 404, reason: "Not Found")
        #expect(RTSPCodec.startLine.parseAll("HTTP/1.1 404 Not Found") == .success(spacedReason))
    }

    @Test func startLinesRefuseWhatTheFormatCantHold() {
        #expect((try? RTSPCodec.startLine.parseAll("RTSP/1.0 abc OK").get()) == nil)
        #expect((try? RTSPCodec.startLine.parseAll("OPTIONS  RTSP/1.0").get()) == nil)
        #expect((try? RTSPCodec.startLine.parseAll("OPTIONS * RTSP/1.0 extra").get()) == nil)
        #expect((try? RTSPCodec.startLine.print(.request(method: "", uri: "*", version: "RTSP/1.0")).get()) == nil)
        #expect((try? RTSPCodec.startLine.print(.status(version: "SIP/2.0", code: 200, reason: "OK")).get()) == nil)
        #expect((try? RTSPCodec.startLine.print(.status(version: "RTSP/1.0", code: 200, reason: "O\r\nK")).get()) == nil)
    }

    @Test func framingSplitsAStreamIntoMessages() throws {
        let first = bytes("RTSP/1.0 200 OK\r\nCSeq: 1\r\nContent-Length: 3\r\n\r\nabc")
        let second = bytes("RTSP/1.0 200 OK\r\nCSeq: 2\r\n\r\n")
        let stream = first + second + bytes("RTSP/1.0 2")
        let framed = try RTSPCodec.framing.run(stream).get()
        #expect(framed.messages == [first, second])
        #expect(framed.rest == bytes("RTSP/1.0 2"))
        let partialBody = try RTSPCodec.framing.run(Array(first.dropLast())).get()
        #expect(partialBody.messages.isEmpty)
        #expect(partialBody.rest == Array(first.dropLast()))
    }

    @Test func headersSetReplaceAndMerge() {
        let headers: RTSPHeaders = ["CSeq": "1", "User-Agent": "a", "cseq": "9"]
        let updated = headers.setting("CSeq", to: "2").fields
        #expect(updated == [RTSPHeader(name: "CSeq", value: "2"), RTSPHeader(name: "User-Agent", value: "a")])
        #expect(headers.removing("cseq").fields == [RTSPHeader(name: "User-Agent", value: "a")])
        #expect((["A": "1"] as RTSPHeaders).merging(["a": "2", "B": "3"])
            .fields == [RTSPHeader(name: "a", value: "2"), RTSPHeader(name: "B", value: "3")])
    }

    @Test func generatedMessagesRoundTrip() {
        var rng = SplitMix64(seed: 2_326)
        let token = TestGen<String> { rng in
            let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_/.*")
            return String((0 ..< TestGen<Int>.int(in: 1...12).runInPlace(&rng)).map { _ in
                letters[TestGen<Int>.int(in: 0 ... letters.count - 1).runInPlace(&rng)]
            })
        }
        let value = token.array(ofCount: TestGen<Int>.int(in: 1...3)).map { $0.joined(separator: " ") }
        let header = TestGen<RTSPHeader> { rng in RTSPHeader(name: token.runInPlace(&rng).replacingColons, value: value.runInPlace(&rng)) }
        let headers = header.array(ofCount: TestGen<Int>.int(in: 0...5)).map(RTSPHeaders.init)
        let body = TestGen<UInt64>.uint64().map(UInt8.init(truncatingIfNeeded:)).array(ofCount: TestGen<Int>.int(in: 0...64))
        for _ in 0 ..< 300 {
            let request = RTSPRequest(
                method: RTSPMethod(rawValue: token.runInPlace(&rng)),
                uri: token.runInPlace(&rng),
                headers: headers.runInPlace(&rng),
                body: body.runInPlace(&rng)
            )
            let response = RTSPResponse(
                statusCode: TestGen<Int>.int(in: 100...599).runInPlace(&rng),
                reason: value.runInPlace(&rng),
                headers: headers.runInPlace(&rng),
                body: body.runInPlace(&rng)
            )
            let cleanRequest = request.with(headers: request.headers.removing("Content-Length"))
            let cleanResponse = response.with(headers: response.headers.removing("Content-Length"))
            let looksLikeAResponse = request.method.rawValue.hasPrefix("RTSP/") || request.method.rawValue.hasPrefix("HTTP/")
            let decodedRequest = RTSPCodec.requestEncoder.run(request).flatMap { RTSPCodec.decoder.run($0).mapError(RoundTrip.decoding) }
            #expect(decodedRequest == .success(.request(cleanRequest)) || looksLikeAResponse)
            #expect(RTSPCodec.responseEncoder.run(response).flatMap { RTSPCodec.decoder.run($0).mapError(RoundTrip.decoding) }
                == .success(.response(cleanResponse)))
        }
    }
}

private enum RoundTrip {
    static func decoding(_ error: RTSPDecodingError) -> RTSPEncodingError {
        .invalidStartLine("decoding failed: \(error)")
    }
}

private extension String {
    var replacingColons: String { String(map { $0 == ":" ? "-" : $0 }) }
}
