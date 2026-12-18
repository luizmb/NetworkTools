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
        marker: TestGen<Bool>.bool().run(&rng),
        payloadType: byte.run(&rng) & 0x7F,
        sequenceNumber: UInt16(truncatingIfNeeded: word.run(&rng)),
        timestamp: word.run(&rng),
        ssrc: word.run(&rng),
        csrcs: word.array(ofCount: TestGen<Int>.int(in: 0...RTPPacket.maximumCSRCCount)).run(&rng),
        headerExtension: TestGen<RTPHeaderExtension> { rng in
            RTPHeaderExtension(
                profile: UInt16(truncatingIfNeeded: word.run(&rng)),
                data: byte.array(ofCount: TestGen<Int>.int(in: 0...8).map { $0 * 4 }).run(&rng)
            )
        }.optional().run(&rng),
        payload: byteArray(upTo: 200).run(&rng),
        paddingLength: TestGen<Bool>.bool().run(&rng) ? 0 : byte.run(&rng) | 1
    )
}

@Suite struct RTPPropertyTests {
    @Test func everyEncodablePacketDecodesBackToItself() {
        var rng = SplitMix64(seed: 3_550)
        let failures = packets.array(ofCount: 1_000).run(&rng).filter { packet in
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
        let candidates = byteArray(upTo: 64).map { [0x80 | ($0.first ?? 0) & 0x3F] + $0.dropFirst() }.array(ofCount: 5_000).run(&rng)
        let decoded = candidates.compactMap { try? RTPCodec.decoder.run($0).get() }
        #expect(!decoded.isEmpty)
        #expect(decoded.allSatisfy { packet in RTPCodec.encoder.run(packet).map(RTPCodec.decoder.run) == .success(.success(packet)) })
    }
}
