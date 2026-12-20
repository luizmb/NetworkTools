// SPDX-License-Identifier: Apache-2.0

import FP
import RTP
import Testing

/// Feeds chunks one after another from an empty buffer.
private func feed(_ chunks: [[UInt8]], _ framing: RTPFraming) -> (frames: Result<[[UInt8]], RTPFramingError>, buffer: RTPFrameBuffer) {
    chunks.reduce((frames: Result<[[UInt8]], RTPFramingError>.success([]), buffer: RTPFrameBuffer())) { acc, chunk in
        let (frames, buffer) = framing.feed(chunk).run(acc.buffer)
        return (frames: acc.frames.flatMap { earlier in frames.map { earlier + $0 } }, buffer: buffer)
    }
}

@Suite struct RTPFramingTests {
    @Test func rfc4571LengthCountsThePacketOnly() {
        #expect(RTPFraming.rfc4571.encoder.run([0xAA, 0xBB, 0xCC]) == .success([0x00, 0x03, 0xAA, 0xBB, 0xCC]))
    }

    @Test func inclusiveLengthCountsItself() {
        #expect(RTPFraming.inclusiveLength.encoder.run([0xAA, 0xBB, 0xCC]) == .success([0x00, 0x05, 0xAA, 0xBB, 0xCC]))
        #expect(RTPFraming.inclusiveLength.encoder.run([]) == .success([0x00, 0x02]))
    }

    @Test func refusesFramesTheLengthCannotDescribe() {
        #expect(RTPFraming.rfc4571.encoder.run(Array(repeating: 0, count: 65_536)) == .failure(.frameTooLarge(65_536, maximum: 65_535)))
        let tooLarge = RTPFraming.inclusiveLength.encoder.run(Array(repeating: 0, count: 65_534))
        #expect(tooLarge == .failure(.frameTooLarge(65_534, maximum: 65_533)))
        #expect(RTPFraming.inclusiveLength.encoder.run(Array(repeating: 0, count: 65_533)).map(\.count) == .success(65_535))
    }

    @Test func framesSplitAcrossChunksArriveWhole() {
        let stream = [0x00, 0x03, 0xAA, 0xBB, 0xCC, 0x00, 0x01, 0xDD] as [UInt8]
        let result = feed(stream.map { [$0] }, .rfc4571)
        #expect(result.frames == .success([[0xAA, 0xBB, 0xCC], [0xDD]]))
        #expect(result.buffer.pending.isEmpty)
    }

    @Test func anIncompleteFrameWaitsInTheBuffer() {
        let result = feed([[0x00, 0x05, 0x01, 0x02, 0x03]], .inclusiveLength)
        #expect(result.frames == .success([[0x01, 0x02, 0x03]]))
        let partial = feed([[0x00, 0x05, 0x01]], .inclusiveLength)
        #expect(partial.frames == .success([]))
        #expect(partial.buffer.pending == [0x00, 0x05, 0x01])
    }

    @Test func inclusiveLengthBelowTwoIsInvalid() {
        #expect(feed([[0x00, 0x01, 0xFF]], .inclusiveLength).frames == .failure(.invalidLength(1)))
    }

    @Test func manyEmptyFramesInOneChunk() {
        let result = feed([Array(repeating: 0x00, count: 200_000)], .rfc4571)
        #expect(result.frames.map(\.count) == .success(100_000))
    }

    @Test func randomFramesSurviveRandomChunking() {
        var rng = SplitMix64(seed: 4_571)
        for framing in [RTPFraming.rfc4571, .inclusiveLength] {
            let frames = byteArray(upTo: 300).array(ofCount: 200).runInPlace(&rng)
            let stream = frames.flatMap { (try? framing.encoder.run($0).get()) ?? [] }
            let cuts = TestGen<Int>.int(in: 1...97).array(ofCount: stream.count).runInPlace(&rng)
            let chunks = cuts.reduce((chunks: [[UInt8]](), rest: stream[...])) { acc, cut in
                (chunks: acc.chunks + (acc.rest.isEmpty ? [] : [Array(acc.rest.prefix(cut))]), rest: acc.rest.dropFirst(cut))
            }.chunks
            #expect(feed(chunks, framing).frames == .success(frames))
        }
    }
}
