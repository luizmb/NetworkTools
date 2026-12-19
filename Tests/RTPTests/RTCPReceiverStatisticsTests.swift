// SPDX-License-Identifier: Apache-2.0

import FP
import RTP
import Testing

/// Feeds packets with these sequence numbers, 160 media ticks apart and arriving exactly on time.
private func receive(_ sequences: [UInt16], from start: RTCPReceiverStatistics = RTCPReceiverStatistics()) -> RTCPReceiverStatistics {
    sequences.enumerated().reduce(start) { state, item in
        let tick = UInt32(item.offset) * 160
        let packet = RTPPacket(payloadType: 96, sequenceNumber: item.element, timestamp: tick, ssrc: 7, payload: [])
        return RTCPReceiverStatistics.received(packet, arrival: tick &+ 1_000).runStateful(state).1
    }
}

private func block(_ state: RTCPReceiverStatistics, at now: Duration = .zero) -> (RTCPReportBlock, RTCPReceiverStatistics) {
    RTCPReceiverStatistics.reportBlock(ssrc: 7, at: now).runStateful(state)
}

@Suite struct RTCPReceiverStatisticsTests {
    @Test func aNewSourceIsOnProbationForItsFirstPacket() {
        let (report, _) = block(receive(Array(100 ... 109)))
        // MIN_SEQUENTIAL = 2: the run starts at the second packet.
        #expect(report.extendedHighestSequence == 109)
        #expect(report.cumulativeLost == 0)
        #expect(report.fractionLost == 0)
    }

    @Test func aMissingPacketIsLost() {
        let (report, _) = block(receive([100, 101, 102, 104, 105]))
        // Expected 101…105 = 5, received 4.
        #expect(report.cumulativeLost == 1)
        #expect(report.fractionLost == 51) // 256 × 1 / 5
    }

    @Test func fractionLostCoversOnlyTheLastInterval() {
        let (_, afterFirst) = block(receive([100, 101, 102, 104, 105]))
        let (second, _) = block(receive([106, 107, 108, 109], from: afterFirst))
        #expect(second.fractionLost == 0)
        #expect(second.cumulativeLost == 1)
        #expect(second.extendedHighestSequence == 109)
    }

    @Test func sequenceNumbersWrapIntoTheNextCycle() {
        let (report, _) = block(receive([65_534, 65_535, 0, 1]))
        #expect(report.extendedHighestSequence == 65_536 + 1)
        #expect(report.cumulativeLost == 0)
    }

    @Test func duplicatesMakeLossNegative() {
        let (report, _) = block(receive([100, 101, 102, 102]))
        #expect(report.cumulativeLost == -1)
        #expect(report.fractionLost == 0)
    }

    @Test func aLargeJumpRestartsTheRunOnItsSecondPacket() {
        let before = receive(Array(100 ... 105))
        let jumped = receive([40_000], from: before)
        #expect(jumped.receivedCount == before.receivedCount) // the first packet of a jump isn't counted
        let (report, _) = block(receive([40_001], from: jumped))
        #expect(report.extendedHighestSequence == 40_001)
        #expect(report.cumulativeLost == 0)
    }

    @Test func steadyArrivalsHaveNoJitter() {
        #expect(block(receive(Array(100 ... 120))).0.jitter == 0)
    }

    @Test func jitterFollowsTheRFCEstimate() {
        // Two packets on time, then one 32 ticks late: |D| = 32, J = 0 + (32 - 0) / 16 = 2.
        let onTime = receive([100, 101])
        let late = RTPPacket(payloadType: 96, sequenceNumber: 102, timestamp: 320, ssrc: 7, payload: [])
        let state = RTCPReceiverStatistics.received(late, arrival: 320 + 1_000 + 32).runStateful(onTime).1
        #expect(block(state).0.jitter == 2)
    }

    @Test func transitTimesThatWrapStillGiveTheirDifference() {
        let first = RTPPacket(payloadType: 96, sequenceNumber: 1, timestamp: 10, ssrc: 7, payload: [])
        let second = RTPPacket(payloadType: 96, sequenceNumber: 2, timestamp: 170, ssrc: 7, payload: [])
        let third = RTPPacket(payloadType: 96, sequenceNumber: 3, timestamp: 330, ssrc: 7, payload: [])
        // Transit (arrival − timestamp) is 2³² − 11 for the first two and wraps to 37 for the third: 48 ticks late.
        let steps = RTCPReceiverStatistics.received(first, arrival: UInt32.max)
            *> RTCPReceiverStatistics.received(second, arrival: UInt32.max &+ 160)
            *> RTCPReceiverStatistics.received(third, arrival: 367)
        #expect(block(steps.runStateful(RTCPReceiverStatistics()).1).0.jitter == 3) // 48 / 16
    }

    @Test func lastSenderReportAndItsDelay() {
        let report = RTCPSenderReport(
            ssrc: 7,
            ntpTimestamp: NTPTimestamp(seconds: 0x0001_0002, fraction: 0x0003_0004),
            rtpTimestamp: 0,
            packetCount: 0,
            octetCount: 0
        )
        let state = RTCPReceiverStatistics.senderReport(report, arrival: .seconds(10)).runStateful(receive([1, 2])).1
        let (block, _) = block(state, at: .milliseconds(11_500))
        #expect(block.lastSenderReport == 0x0002_0003)
        #expect(block.delaySinceLastSenderReport == 98_304) // 1.5 s in 1/65 536 s
    }

    @Test func nothingReceivedReportsNothing() {
        let (report, _) = block(RTCPReceiverStatistics())
        #expect(report == RTCPReportBlock(
            ssrc: 7,
            fractionLost: 0,
            cumulativeLost: 0,
            extendedHighestSequence: 0,
            jitter: 0,
            lastSenderReport: 0,
            delaySinceLastSenderReport: 0
        ))
    }

    @Test func mediaTimeConvertsToClockTicks() {
        #expect(RTCPReceiverStatistics.mediaTime(.milliseconds(1_500), clockRate: 90_000) == 135_000)
        #expect(RTCPReceiverStatistics.mediaTime(.seconds(1), clockRate: 44_100) == 44_100)
    }
}
