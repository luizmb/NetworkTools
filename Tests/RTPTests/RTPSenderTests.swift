// SPDX-License-Identifier: Apache-2.0

import FP
import RTP
import Testing

/// Runs one `next` per payload from `state`, returning the packets and the final state.
private func send(_ payloads: [[UInt8]], frames: UInt32, from state: RTPSenderState) -> (packets: [RTPPacket], state: RTPSenderState) {
    payloads.reduce((packets: [RTPPacket](), state: state)) { acc, payload in
        let (packet, next) = RTPSender.next(payload, frames: frames).runStateful(acc.state)
        return (packets: acc.packets + [packet], state: next)
    }
}

@Suite struct RTPSenderTests {
    /// Starting where ffmpeg started, the sender writes ffmpeg's packets exactly, across the
    /// sequence number's wrap from 65535 to 0.
    @Test func reproducesTheFFmpegStream() {
        let start = RTPSenderState(ssrc: 0x1234_5678, payloadType: 0, sequenceNumber: 65_532, timestamp: 3_772_047_243)
        let payloads = ffmpegPCMU.map { Array($0.dropFirst(12)) }
        let sent = send(payloads, frames: 40, from: start)
        #expect(sent.packets.map { RTPCodec.encoder.run($0) } == ffmpegPCMU.map(Result.success))
        #expect(sent.state == start.with(sequenceNumber: 6, timestamp: 3_772_047_243 + 400))
    }

    @Test func timestampWrapsAround() {
        let start = RTPSenderState(ssrc: 1, payloadType: 96, sequenceNumber: 0, timestamp: 0xFFFF_FFF0)
        let sent = send([[], []], frames: 352, from: start)
        #expect(sent.packets.map(\.timestamp) == [0xFFFF_FFF0, 0x0000_0150])
        #expect(sent.state.timestamp == 0x0000_02B0)
    }

    @Test func markerIsCarried() {
        let start = RTPSenderState(ssrc: 1, payloadType: 96, sequenceNumber: 0, timestamp: 0)
        #expect(RTPSender.next([1], frames: 1, marker: true).runStateful(start).0.marker)
    }

    @Test func skipMovesOnlyTheTimestamp() {
        let start = RTPSenderState(ssrc: 1, payloadType: 96, sequenceNumber: 7, timestamp: 100)
        #expect(RTPSender.skip(frames: 352).runStateful(start).1 == start.with(timestamp: 452))
    }

    /// SSRC, then sequence number, then timestamp, each from one 64-bit draw.
    @Test func randomStartComesFromTheGenerator() {
        var draws = SplitMix64(seed: 42)
        let words = (draws.next(), draws.next(), draws.next())
        var rng = SplitMix64(seed: 42)
        let state = RTPSenderState.random(payloadType: 96).run(&rng)
        #expect(state == RTPSenderState(
            ssrc: UInt32(truncatingIfNeeded: words.0),
            payloadType: 96,
            sequenceNumber: UInt16(truncatingIfNeeded: words.1),
            timestamp: UInt32(truncatingIfNeeded: words.2)
        ))
    }

    @Test func differentSeedsStartDifferently() {
        var first = SplitMix64(seed: 1)
        var second = SplitMix64(seed: 2)
        let gen: Gen<SplitMix64, RTPSenderState> = RTPSenderState.random(payloadType: 96)
        #expect(gen.run(&first) != gen.run(&second))
    }
}

@Suite struct RTPSerialTests {
    @Test func sequenceNumbersCompareAcrossTheWrap() {
        #expect(RTPSerial.distance(from: UInt16(65_535), to: 0) == 1)
        #expect(RTPSerial.distance(from: UInt16(0), to: 65_535) == -1)
        #expect(RTPSerial.isNewer(UInt16(2), than: 65_530))
        #expect(!RTPSerial.isNewer(UInt16(65_530), than: 2))
        #expect(!RTPSerial.isNewer(UInt16(5), than: 5))
    }

    @Test func halfTheCircleCountsAsBefore() {
        #expect(RTPSerial.distance(from: UInt16(0), to: 32_768) == -32_768)
        #expect(RTPSerial.distance(from: UInt16(0), to: 32_767) == 32_767)
    }

    @Test func timestampsCompareAcrossTheWrap() {
        #expect(RTPSerial.distance(from: UInt32.max, to: 351) == 352)
        #expect(RTPSerial.isNewer(UInt32(10), than: UInt32.max - 10))
        #expect(RTPSerial.distance(from: UInt32(0), to: 0x8000_0000) == -2_147_483_648)
    }
}
