// SPDX-License-Identifier: Apache-2.0

import FP
import RTP
import Testing

private let cname = RTCPPacket.sourceDescription([
    RTCPSourceDescription(source: 0x1234_5678, items: [.text(RTCPSourceDescriptionItem.cname, "ffmpeg@test")]),
])

/// Laid out by hand from RFC 3550 §6.4.2: one report block whose cumulative loss is -2.
private let receiverReportBytes = bytes("81c9 0007 01020304 12345678 05fffffe 0001fffc 00000020 c5525d70 00010000")
private let reportBlock = RTCPReportBlock(
    ssrc: 0x1234_5678,
    fractionLost: 5,
    cumulativeLost: -2,
    extendedHighestSequence: 0x0001_FFFC,
    jitter: 32,
    lastSenderReport: 0xC552_5D70,
    delaySinceLastSenderReport: 0x0001_0000
)
private let receiverReport = RTCPPacket.receiverReport(RTCPReceiverReport(ssrc: 0x0102_0304, reports: [reportBlock]))

@Suite struct RTCPCodecTests {
    @Test func decodesFFmpegCompoundPackets() {
        let expected = RTCPPacket.senderReport(RTCPSenderReport(
            ssrc: 0x1234_5678,
            ntpTimestamp: NTPTimestamp(seconds: 0xEECE_C552, fraction: 0x5D70_A3D7),
            rtpTimestamp: 0x5E25_18F5,
            packetCount: 275,
            octetCount: 44_000
        ))
        #expect(RTCPCodec.decoder.run(ffmpegRTCP[1]) == .success([expected, cname]))
    }

    @Test func reencodesFFmpegCompoundPacketsByteForByte() {
        #expect(ffmpegRTCP.map { RTCPCodec.decoder.run($0).map(RTCPCodec.encoder.run) } == ffmpegRTCP.map { .success(.success($0)) })
    }

    @Test func receiverReportWithNegativeLoss() {
        #expect(RTCPCodec.packetDecoder.run(receiverReportBytes) == .success(receiverReport))
        #expect(RTCPCodec.packetEncoder.run(receiverReport) == .success(receiverReportBytes))
    }

    @Test func goodbyeWithReason() {
        let bytes = bytes("81cb 0002 12345678 03627965")
        let goodbye = RTCPPacket.goodbye(RTCPGoodbye(sources: [0x1234_5678], reason: Array("bye".utf8)))
        #expect(RTCPCodec.packetDecoder.run(bytes) == .success(goodbye))
        #expect(RTCPCodec.packetEncoder.run(goodbye) == .success(bytes))
    }

    @Test func goodbyeWithoutReason() {
        let bytes = bytes("82cb 0002 12345678 87654321")
        let goodbye = RTCPPacket.goodbye(RTCPGoodbye(sources: [0x1234_5678, 0x8765_4321], reason: nil))
        #expect(RTCPCodec.packetDecoder.run(bytes) == .success(goodbye))
        #expect(RTCPCodec.packetEncoder.run(goodbye) == .success(bytes))
    }

    @Test func applicationPacket() {
        let bytes = bytes("83cc 0003 12345678 41424344 01020304")
        let application = RTCPPacket.application(RTCPApplication(subtype: 3, ssrc: 0x1234_5678, name: 0x4142_4344, data: [1, 2, 3, 4]))
        #expect(RTCPCodec.packetDecoder.run(bytes) == .success(application))
        #expect(RTCPCodec.packetEncoder.run(application) == .success(bytes))
    }

    /// RFC 4585 PLI (PT 206, FMT 1), which this codec doesn't interpret, kept as it is.
    @Test func unknownPacketTypesAreKept() {
        let bytes = bytes("81ce 0002 12345678 87654321")
        let unknown = RTCPPacket.other(RTCPUnknownPacket(packetType: 206, count: 1, body: bytes.suffix(8)))
        #expect(RTCPCodec.packetDecoder.run(bytes) == .success(unknown))
        #expect(RTCPCodec.packetEncoder.run(unknown) == .success(bytes))
    }

    @Test func emptySourceDescriptionChunkIsOneWordOfNulls() {
        let chunk = RTCPPacket.sourceDescription([RTCPSourceDescription(source: 7)])
        #expect(RTCPCodec.packetEncoder.run(chunk) == .success(bytes("81ca 0002 00000007 00000000")))
        #expect(RTCPCodec.packetEncoder.run(chunk).map(RTCPCodec.packetDecoder.run) == .success(.success(chunk)))
    }

    @Test func paddingIsRemoved() {
        let padded = RTCPCodec.packetDecoder.run(bytes("a0c9 0002 01020304 00000004"))
        #expect(padded == .success(.receiverReport(RTCPReceiverReport(ssrc: 0x0102_0304))))
    }

    @Test func rejectsBadPackets() {
        #expect(RTCPCodec.packetDecoder.run(bytes("40c9 0001 01020304")) == .failure(.unsupportedVersion(1)))
        #expect(RTCPCodec.packetDecoder.run(bytes("a0c9 0001 01020300")) == .failure(.invalidPadding(count: 0, available: 4)))
        #expect(RTCPCodec.packetDecoder.run(bytes("80c9 0002 01020304")).isFailure)
        #expect(RTCPCodec.packetDecoder.run(bytes("81c9 0001 01020304")).isFailure)
        #expect(RTCPCodec.decoder.run([]).isFailure)
        #expect(RTCPCodec.packetDecoder.run(receiverReportBytes + receiverReportBytes).isFailure)
    }

    @Test func refusesFieldsWiderThanTheWire() {
        let block = RTCPReportBlock(
            ssrc: 1,
            fractionLost: 0,
            cumulativeLost: 0x80_0000,
            extendedHighestSequence: 0,
            jitter: 0,
            lastSenderReport: 0,
            delaySinceLastSenderReport: 0
        )
        let tooLost = RTCPPacket.receiverReport(RTCPReceiverReport(ssrc: 1, reports: [block]))
        #expect(RTCPCodec.packetEncoder.run(tooLost) == .failure(.cumulativeLostOutOfRange(0x80_0000)))
        let crowded = RTCPPacket.goodbye(RTCPGoodbye(sources: Array(repeating: 1, count: 32)))
        let subtype = RTCPPacket.application(RTCPApplication(subtype: 32, ssrc: 1, name: 0))
        let unaligned = RTCPPacket.receiverReport(RTCPReceiverReport(ssrc: 1, extensions: [1, 2]))
        #expect(RTCPCodec.packetEncoder.run(crowded) == .failure(.tooManyEntries(32)))
        #expect(RTCPCodec.packetEncoder.run(subtype) == .failure(.countOutOfRange(32)))
        #expect(RTCPCodec.packetEncoder.run(unaligned) == .failure(.notWordAligned(2)))
        let longReason = RTCPPacket.goodbye(RTCPGoodbye(sources: [], reason: Array(repeating: 65, count: 256)))
        #expect(RTCPCodec.packetEncoder.run(longReason) == .failure(.textTooLong(256)))
        let reserved = RTCPSourceDescription(source: 1, items: [RTCPSourceDescriptionItem(type: 0, value: [])])
        #expect(RTCPCodec.packetEncoder.run(RTCPPacket.sourceDescription([reserved])) == .failure(.reservedItemType))
    }
}

@Suite struct RTCPPropertyTests {
    private static let block = TestGen<RTCPReportBlock> { rng in
        RTCPReportBlock(
            ssrc: word.runInPlace(&rng),
            fractionLost: byte.runInPlace(&rng),
            cumulativeLost: Int32(TestGen<Int>.int(in: -0x80_0000...0x7F_FFFF).runInPlace(&rng)),
            extendedHighestSequence: word.runInPlace(&rng),
            jitter: word.runInPlace(&rng),
            lastSenderReport: word.runInPlace(&rng),
            delaySinceLastSenderReport: word.runInPlace(&rng)
        )
    }

    private static let words = byte.array(ofCount: TestGen<Int>.int(in: 0...4).map { $0 * 4 })
    private static let text = byteArray(upTo: 40)

    private static let packet = TestGen<RTCPPacket> { rng in
        let blocks = block.array(ofCount: TestGen<Int>.int(in: 0...3)).runInPlace(&rng)
        return switch TestGen<Int>.int(in: 0...5).runInPlace(&rng) {
        case 0:
            .senderReport(RTCPSenderReport(
                ssrc: word.runInPlace(&rng),
                ntpTimestamp: NTPTimestamp(seconds: word.runInPlace(&rng), fraction: word.runInPlace(&rng)),
                rtpTimestamp: word.runInPlace(&rng),
                packetCount: word.runInPlace(&rng),
                octetCount: word.runInPlace(&rng),
                reports: blocks,
                extensions: words.runInPlace(&rng)
            ))
        case 1:
            .receiverReport(RTCPReceiverReport(ssrc: word.runInPlace(&rng), reports: blocks, extensions: words.runInPlace(&rng)))
        case 2:
            .sourceDescription(TestGen<RTCPSourceDescription> { rng in
                RTCPSourceDescription(
                    source: word.runInPlace(&rng),
                    items: TestGen<RTCPSourceDescriptionItem> { rng in
                        RTCPSourceDescriptionItem(type: byte.runInPlace(&rng) | 1, value: text.runInPlace(&rng))
                    }.array(ofCount: TestGen<Int>.int(in: 0...3)).runInPlace(&rng)
                )
            }.array(ofCount: TestGen<Int>.int(in: 0...3)).runInPlace(&rng))
        case 3:
            .goodbye(RTCPGoodbye(
                sources: word.array(ofCount: TestGen<Int>.int(in: 0...3)).runInPlace(&rng),
                reason: text.optional().runInPlace(&rng)
            ))
        case 4:
            .application(RTCPApplication(
                subtype: byte.runInPlace(&rng) & 0x1F,
                ssrc: word.runInPlace(&rng),
                name: word.runInPlace(&rng),
                data: words.runInPlace(&rng)
            ))
        default:
            .other(RTCPUnknownPacket(
                packetType: 205 + byte.runInPlace(&rng) % 40,
                count: byte.runInPlace(&rng) & 0x1F,
                body: words.runInPlace(&rng)
            ))
        }
    }

    @Test func everyEncodableCompoundDecodesBackToItself() {
        var rng = SplitMix64(seed: 6_550)
        let compounds = Self.packet.array(ofCount: TestGen<Int>.int(in: 1...4)).array(ofCount: 500).runInPlace(&rng)
        #expect(!compounds.contains { RTCPCodec.encoder.run($0).map(RTCPCodec.decoder.run) != .success(.success($0)) })
    }

    @Test func lossWordIsoIsLosslessOnTheWord() {
        var rng = SplitMix64(seed: 24)
        let iso = RTCPCodec.loss
        #expect(word.array(ofCount: 10_000).runInPlace(&rng).allSatisfy { iso.reverseGet(iso.get($0)) == $0 })
    }

    @Test func headerBitsIsoIsLosslessForEveryWord() {
        #expect((0...UInt16.max).allSatisfy { RTCPCodec.headerBits.reverseGet(RTCPCodec.headerBits.get($0)) == $0 })
    }
}

@Suite struct RTCPTimeAndStatisticsTests {
    @Test func ntpFromUnixTime() {
        #expect(NTPTimestamp.since1970(.zero) == NTPTimestamp(seconds: 2_208_988_800, fraction: 0))
        #expect(NTPTimestamp.since1970(.milliseconds(1_500)) == NTPTimestamp(seconds: 2_208_988_801, fraction: 0x8000_0000))
        #expect(NTPTimestamp(seconds: 0xEECE_C552, fraction: 0x5D70_A3D7).middle32 == 0xC552_5D70)
    }

    @Test func countsPacketsAndPayloadOctets() {
        let packets = ffmpegPCMU.compactMap { try? RTPCodec.decoder.run($0).get() }
        let counted = packets.reduce(RTCPSenderStatistics()) { RTCPSenderStatistics.count($1).run($0).1 }
        #expect(counted == RTCPSenderStatistics(packetCount: 10, octetCount: 400))
        let time = NTPTimestamp(seconds: 1, fraction: 2)
        #expect(counted.senderReport(ssrc: 9, at: time, rtpTimestamp: 3) == RTCPSenderReport(
            ssrc: 9,
            ntpTimestamp: time,
            rtpTimestamp: 3,
            packetCount: 10,
            octetCount: 400
        ))
    }

    @Test func countsWrap() {
        let near = RTCPSenderStatistics(packetCount: .max, octetCount: .max - 1)
        let packet = RTPPacket(payloadType: 0, sequenceNumber: 0, timestamp: 0, ssrc: 0, payload: [1, 2, 3])
        #expect(RTCPSenderStatistics.count(packet).run(near).1 == RTCPSenderStatistics(packetCount: 0, octetCount: 1))
    }
}
