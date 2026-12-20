// SPDX-License-Identifier: Apache-2.0

import FP
import RTP
import Testing

typealias TestGen<A> = Gen<SplitMix64, A>

let byte: TestGen<UInt8> = TestGen<UInt64>.uint64().map(UInt8.init(truncatingIfNeeded:))
let word: TestGen<UInt32> = TestGen<UInt64>.uint64().map(UInt32.init(truncatingIfNeeded:))

func byteArray(upTo maximum: Int) -> TestGen<[UInt8]> {
    byte.array(ofCount: TestGen<Int>.int(in: 0...maximum))
}

/// Any packet the encoder accepts.
let packets = TestGen<RTPPacket> { rng in
    RTPPacket(
        marker: TestGen<Bool>.bool().runInPlace(&rng),
        payloadType: byte.runInPlace(&rng) & 0x7F,
        sequenceNumber: UInt16(truncatingIfNeeded: word.runInPlace(&rng)),
        timestamp: word.runInPlace(&rng),
        ssrc: word.runInPlace(&rng),
        csrcs: word.array(ofCount: TestGen<Int>.int(in: 0...RTPPacket.maximumCSRCCount)).runInPlace(&rng),
        headerExtension: TestGen<RTPHeaderExtension> { rng in
            RTPHeaderExtension(
                profile: UInt16(truncatingIfNeeded: word.runInPlace(&rng)),
                data: byte.array(ofCount: TestGen<Int>.int(in: 0...8).map { $0 * 4 }).runInPlace(&rng)
            )
        }.optional().runInPlace(&rng),
        payload: byteArray(upTo: 200).runInPlace(&rng),
        paddingLength: TestGen<Bool>.bool().runInPlace(&rng) ? 0 : byte.runInPlace(&rng) | 1
    )
}

@Suite struct RTPPropertyTests {
    @Test func everyEncodablePacketDecodesBackToItself() {
        var rng = SplitMix64(seed: 3_550)
        let failures = packets.array(ofCount: 1_000).runInPlace(&rng).filter { packet in
            RTPCodec.encoder.run(packet)
                .mapError(CodecFailure.encoding)
                .flatMap { RTPCodec.decoder.run($0).mapError(CodecFailure.decoding) } != .success(packet)
        }
        #expect(failures.isEmpty)
    }

    /// Random bytes mostly fail to decode; whatever does decode must survive a second round trip
    /// unchanged (padding content is not kept, so the bytes themselves may differ).
    @Test func arbitraryBytesThatDecodeAreStable() {
        var rng = SplitMix64(seed: 1_889)
        let candidates = byteArray(upTo: 64).map { [0x80 | ($0.first ?? 0) & 0x3F] + $0.dropFirst() }.array(ofCount: 5_000).runInPlace(&rng)
        let decoded = candidates.compactMap { try? RTPCodec.decoder.run($0).get() }
        #expect(!decoded.isEmpty)
        #expect(decoded.allSatisfy { packet in RTPCodec.encoder.run(packet).map(RTPCodec.decoder.run) == .success(.success(packet)) })
    }
}
