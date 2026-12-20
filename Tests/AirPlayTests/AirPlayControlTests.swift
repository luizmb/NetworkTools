// SPDX-License-Identifier: Apache-2.0

import AirPlay
import FP
import RTP
import Testing

/// Bytes from a hex string (whitespace ignored). Test fixtures only.
private func bytes(_ hex: String) -> [UInt8] {
    let digits = Array(hex.filter(\.isHexDigit))
    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
}

private let time = NTPTimestamp(seconds: 0xEECE_C552, fraction: 0x5D70_A3D7)

// Layouts as shairport-sync's rtp.c (commit 89d589f) reads them; the values are made up.
@Suite struct AirPlayControlCodecTests {
    /// The first sync after a flush: `0x90`, then RTP-less-latency, NTP time, RTP timestamp.
    @Test func firstSync() {
        let wire = bytes("90d4 0007 00010000 eecec5525d70a3d7 00022d77")
        let sync = AirPlaySync(isFirst: true, rtpTimestampLessLatency: 0x0001_0000, time: time, rtpTimestamp: 0x0002_2D77)
        #expect(AirPlayControlCodec.decoder.run(wire) == .success(.sync(sync)))
        #expect(encoded(.sync(sync)) == wire)
        #expect(sync.latency == 77_175)
    }

    @Test func laterSyncHasNoExtensionBit() {
        let sync = AirPlaySync(rtpTimestampLessLatency: 1, time: time, rtpTimestamp: 2)
        #expect(encoded(.sync(sync)).prefix(4) == [0x80, 0xD4, 0x00, 0x07])
    }

    /// AirPlay 2 realtime anchor: RTP-less-latency, PTP nanoseconds, RTP timestamp, clock ID.
    @Test func anchor() {
        let wire = bytes("80d7 0007 00010000 0000000102030405 00022d77 a1b2c3d4e5f60718")
        let anchor = AirPlayAnchor(
            rtpTimestampLessLatency: 0x0001_0000,
            clockTime: 0x0000_0001_0203_0405,
            rtpTimestamp: 0x0002_2D77,
            clockID: 0xA1B2_C3D4_E5F6_0718
        )
        #expect(AirPlayControlCodec.decoder.run(wire) == .success(.anchor(anchor)))
        #expect(encoded(.anchor(anchor)) == wire)
        #expect(anchor.latency == 77_175)
    }

    @Test func resendRequest() {
        let wire = bytes("80d5 0001 0064 0003")
        let request = AirPlayResendRequest(sequence: 1, firstSequence: 100, count: 3)
        #expect(AirPlayControlCodec.decoder.run(wire) == .success(.resendRequest(request)))
        #expect(encoded(.resendRequest(request)) == wire)
    }

    /// The resent packet follows a 4-octet header and decodes as RTP.
    @Test func resendResponseCarriesTheOriginalPacket() {
        let original = RTPPacket(payloadType: 0x60, sequenceNumber: 100, timestamp: 35_200, ssrc: 0x1234_5678, payload: [1, 2, 3, 4])
        let originalBytes = (try? RTPCodec.encoder.run(original).get()) ?? []
        let wire = bytes("80d6 0001") + originalBytes
        let response = AirPlayResendResponse(sequence: 1, packet: originalBytes)
        #expect(AirPlayControlCodec.decoder.run(wire) == .success(.resendResponse(response)))
        #expect(encoded(.resendResponse(response)) == wire)
        #expect(RTPCodec.decoder.run(response.packet) == .success(original))
    }

    @Test func timingRequestAndReply() {
        let zero = NTPTimestamp(seconds: 0, fraction: 0)
        let request = AirPlayTiming(originate: zero, receive: zero, transmit: time)
        let requestBytes = bytes("80d2 0007 00000000 0000000000000000 0000000000000000 eecec5525d70a3d7")
        #expect(AirPlayControlCodec.decoder.run(requestBytes) == .success(.timingRequest(request)))
        #expect(encoded(.timingRequest(request)) == requestBytes)
        let reply = AirPlayTiming(originate: time, receive: NTPTimestamp(seconds: 0xEECE_C552, fraction: 0x6000_0000), transmit: time)
        #expect(encoded(.timingReply(reply)).prefix(2) == [0x80, 0xD3])
        #expect(AirPlayControlCodec.decoder.run(encoded(.timingReply(reply))) == .success(.timingReply(reply)))
    }

    @Test func rejectsWhatItDoesNotKnow() {
        #expect(AirPlayControlCodec.decoder.run(bytes("80d9 0007")) == .failure(.unknownType(0xD9)))
        #expect(AirPlayControlCodec.decoder.run(bytes("40d4 0007")) == .failure(.unsupportedVersion(1)))
        #expect(AirPlayControlCodec.decoder.run(bytes("80d4 0007 00010000")).isFailure)
        #expect(AirPlayControlCodec.decoder.run(bytes("80d5 0001 0064 0003 00")).isFailure)
    }

    @Test func everyPacketRoundTrips() {
        var rng = SplitMix64(seed: 2_018)
        let word = Gen<SplitMix64, UInt64>.uint64()
        let u32 = word.map(UInt32.init(truncatingIfNeeded:))
        let u16 = word.map(UInt16.init(truncatingIfNeeded:))
        let ntp = Gen<SplitMix64, NTPTimestamp> { rng in NTPTimestamp(seconds: u32.runInPlace(&rng), fraction: u32.runInPlace(&rng)) }
        let timing = Gen<SplitMix64, AirPlayTiming> { rng in
            AirPlayTiming(
                sequence: u16.runInPlace(&rng),
                originate: ntp.runInPlace(&rng),
                receive: ntp.runInPlace(&rng),
                transmit: ntp.runInPlace(&rng)
            )
        }
        let packet = Gen<SplitMix64, AirPlayControlPacket> { rng in
            switch Gen<SplitMix64, Int>.int(in: 0...5).runInPlace(&rng) {
            case 0:
                .sync(AirPlaySync(
                    isFirst: Gen<SplitMix64, Bool>.bool().runInPlace(&rng),
                    sequence: u16.runInPlace(&rng),
                    rtpTimestampLessLatency: u32.runInPlace(&rng),
                    time: ntp.runInPlace(&rng),
                    rtpTimestamp: u32.runInPlace(&rng)
                ))
            case 1:
                .anchor(AirPlayAnchor(
                    isFirst: Gen<SplitMix64, Bool>.bool().runInPlace(&rng),
                    sequence: u16.runInPlace(&rng),
                    rtpTimestampLessLatency: u32.runInPlace(&rng),
                    clockTime: word.runInPlace(&rng),
                    rtpTimestamp: u32.runInPlace(&rng),
                    clockID: word.runInPlace(&rng)
                ))
            case 2:
                .resendRequest(AirPlayResendRequest(
                    sequence: u16.runInPlace(&rng),
                    firstSequence: u16.runInPlace(&rng),
                    count: u16.runInPlace(&rng)
                ))
            case 3:
                .resendResponse(AirPlayResendResponse(
                    sequence: u16.runInPlace(&rng),
                    packet: word.map(UInt8.init(truncatingIfNeeded:)).array(ofCount: Gen<SplitMix64, Int>.int(in: 0...64)).runInPlace(&rng)
                ))
            case 4:
                .timingRequest(timing.runInPlace(&rng))
            default:
                .timingReply(timing.runInPlace(&rng))
            }
        }
        #expect(!packet.array(ofCount: 1_000).runInPlace(&rng).contains { AirPlayControlCodec.decoder.run(encoded($0)) != .success($0) })
    }
}

private extension Result {
    var isFailure: Bool {
        if case .failure = self { true } else { false }
    }
}

/// The packet's bytes; the encoder can't fail.
private func encoded(_ packet: AirPlayControlPacket) -> [UInt8] {
    AirPlayControlCodec.encoder.run(packet).get()
}
