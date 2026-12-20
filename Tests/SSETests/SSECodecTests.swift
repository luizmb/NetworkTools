// SPDX-License-Identifier: Apache-2.0

import FP
import SSE
import Testing

typealias TestGen<A> = Gen<SplitMix64, A>

private func decode(_ text: String) -> [SSEMessage] {
    SSECodec.decoder.run(Array(text.utf8)).get()
}

private func encode(_ messages: [SSEMessage]) -> String {
    messages.map { (try? SSECodec.encoder.run($0).get()) ?? "<invalid>" }.joined()
}

@Suite struct SSEDecodingTests {
    // The examples of WHATWG HTML §9.2.6.

    @Test func multiLineDataJoinsWithLineFeed() {
        #expect(decode("data: YHOO\ndata: +2\ndata: 10\n\n") == [.event(ServerSentEvent(data: "YHOO\n+2\n10"))])
    }

    @Test func idsBelongToTheirBlockAndTheLastOneIsKept() {
        let text = ": test stream\n\ndata: first event\nid: 1\n\ndata:second event\nid\n\ndata:  third event\n\n"
        let (messages, state) = SSECodec.feed(Array(text.utf8)).run(SSEDecoderState())
        #expect(messages == [
            .comment("test stream"),
            .event(ServerSentEvent(data: "first event", id: "1")),
            .event(ServerSentEvent(data: "second event", id: "")),
            .event(ServerSentEvent(data: " third event")),
        ])
        #expect(state.lastEventID?.isEmpty == true)
    }

    @Test func emptyDataLinesDispatchButBlocksWithoutDataDoNot() {
        #expect(decode("data\n\ndata\ndata\n\ndata:\n") == [
            .event(ServerSentEvent(data: "")),
            .event(ServerSentEvent(data: "\n")),
        ])
        #expect(decode("event: ping\n\n").isEmpty)
    }

    @Test func spaceAfterTheColonIsOptional() {
        #expect(decode("data:test\n\ndata: test\n\n") == [.event(ServerSentEvent(data: "test")), .event(ServerSentEvent(data: "test"))])
    }

    @Test func eventTypeRetryAndUnknownFields() {
        #expect(decode("retry: 3000\nretry: soon\nfoo: bar\nevent: update\ndata: x\n\n") == [
            .retry(milliseconds: 3_000),
            .event(ServerSentEvent(event: "update", data: "x")),
        ])
    }

    @Test func idsWithNulAreIgnored() {
        #expect(decode("id: a\0b\ndata: x\n\n") == [.event(ServerSentEvent(data: "x"))])
    }

    @Test func everyLineEndingAndALeadingByteOrderMark() {
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("data: a\r\ndata: b\rdata: c\n\r\n".utf8)
        #expect(SSECodec.decoder.run(bytes).get() == [.event(ServerSentEvent(data: "a\nb\nc"))])
    }

    @Test func carriageReturnAndLineFeedSplitAcrossChunks() {
        let step = SSECodec.feed(Array("data: a\r".utf8)) >>- { first in
            SSECodec.feed(Array("\n\r".utf8)).map { first + $0 }
        } >>- { soFar in
            SSECodec.feed(Array("\ndata: b\n\n".utf8)).map { soFar + $0 }
        }
        #expect(step.eval(SSEDecoderState()) == [.event(ServerSentEvent(data: "a")), .event(ServerSentEvent(data: "b"))])
    }

    @Test func anUnfinishedBlockWaitsInTheState() {
        let (messages, state) = SSECodec.feed(Array("data: half".utf8)).run(SSEDecoderState())
        #expect(messages.isEmpty)
        #expect(state.partialLine == Array("data: half".utf8))
    }
}

@Suite struct SSEEncodingTests {
    @Test func writesFieldsThenABlankLine() {
        #expect(encode([.event(ServerSentEvent(event: "update", data: "a\nb", id: "7"))]) == "event: update\nid: 7\ndata: a\ndata: b\n\n")
        #expect(encode([.event(ServerSentEvent(data: ""))]) == "data: \n\n")
        #expect(encode([.comment("keep-alive"), .retry(milliseconds: 1_500)]) == ": keep-alive\nretry: 1500\n")
    }

    @Test func rejectsWhatWouldBreakTheFormat() {
        #expect(SSECodec.encoder.run(.event(ServerSentEvent(event: "a\nb", data: ""))) == .failure(.lineBreak(field: "event")))
        #expect(SSECodec.encoder.run(.event(ServerSentEvent(data: "", id: "1\r"))) == .failure(.lineBreak(field: "id")))
        #expect(SSECodec.encoder.run(.event(ServerSentEvent(data: "", id: "a\0"))) == .failure(.nulInID))
        #expect(SSECodec.encoder.run(.retry(milliseconds: -1)) == .failure(.negativeRetry(-1)))
    }
}

// MARK: - Properties

private let character = TestGen<Character?>.element(of: Array("ab c:é😀\0") + ["\n"]).map { $0 ?? "a" }
private let singleLine = TestGen<String>.string(of: character.map { $0 == "\n" ? "x" : $0 }, count: TestGen<Int>.int(in: 0...8))
private let text = TestGen<String>.string(of: character, count: TestGen<Int>.int(in: 0...12))

/// Messages the encoder accepts and the decoder gives back unchanged: a comment's line breaks make
/// several comments, so comments are single lines.
private let messages = TestGen<SSEMessage> { rng in
    switch TestGen<Int>.int(in: 0...5).runInPlace(&rng) {
    case 0:
        .comment(singleLine.runInPlace(&rng))
    case 1:
        .retry(milliseconds: TestGen<Int>.int(in: 0...100_000).runInPlace(&rng))
    default:
        .event(ServerSentEvent(
            event: singleLine.optional().runInPlace(&rng),
            data: text.runInPlace(&rng),
            id: singleLine.map { $0.replacingOccurrences(of: "\0", with: "0") }.optional().runInPlace(&rng)
        ))
    }
}

@Suite struct SSEPropertyTests {
    @Test func encodedStreamsDecodeBackInAnyChunking() {
        var rng = SplitMix64(seed: 9_206)
        for _ in 0..<300 {
            let sent = messages.array(ofCount: TestGen<Int>.int(in: 0...6)).runInPlace(&rng)
            let bytes = Array(encode(sent).utf8)
            let cuts = TestGen<Int>.int(in: 1...7).array(ofCount: bytes.count).runInPlace(&rng)
            let chunks = cuts.reduce((chunks: [[UInt8]](), rest: bytes[...])) { acc, cut in
                (chunks: acc.chunks + (acc.rest.isEmpty ? [] : [Array(acc.rest.prefix(cut))]), rest: acc.rest.dropFirst(cut))
            }.chunks
            let received = chunks.reduce((messages: [SSEMessage](), state: SSEDecoderState())) { acc, chunk in
                let (new, state) = SSECodec.feed(chunk).run(acc.state)
                return (acc.messages + new, state)
            }.messages
            #expect(received == sent)
        }
    }
}
