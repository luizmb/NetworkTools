// SPDX-License-Identifier: Apache-2.0

import Core
import RTP
import Testing

/// Every header feature at once, laid out by hand from RFC 3550 §5.1 and §5.3.1.
private let fullPacket = bytes(
    """
    b2 e0 1234 deadbeef 01020304
    0a0b0c0d 11121314
    bede 0001 10aa0000
    010203
    00000004
    """
)

private let fullPacketValue = RTPPacket(
    marker: true,
    payloadType: 96,
    sequenceNumber: 0x1234,
    timestamp: 0xDEAD_BEEF,
    ssrc: 0x0102_0304,
    csrcs: [0x0A0B_0C0D, 0x1112_1314],
    headerExtension: RTPHeaderExtension(profile: 0xBEDE, data: [0x10, 0xAA, 0x00, 0x00]),
    payload: [0x01, 0x02, 0x03],
    paddingLength: 4
)

@Suite struct RTPCodecTests {
    @Test func decodesFFmpegPackets() {
        let packets = ffmpegPCMU.compactMap { try? RTPPacket.decode($0).get() }
        let sequenceNumbers: [UInt16] = [65_532, 65_533, 65_534, 65_535, 0, 1, 2, 3, 4, 5]
        let timestamps: [UInt32] = (0..<10).map { 3_772_047_243 + UInt32($0) * 40 }
        #expect(packets.count == 10)
        #expect(packets.map(\.sequenceNumber) == sequenceNumbers)
        #expect(packets.map(\.timestamp) == timestamps)
        #expect(Set(packets.map(\.payloadType)) == [0])
        #expect(Set(packets.map(\.ssrc)) == [0x1234_5678])
        #expect(packets.allSatisfy { $0.payload.count == 40 && !$0.marker && $0.csrcs.isEmpty && $0.headerExtension == nil })
    }

    @Test func reencodesFFmpegPacketsByteForByte() {
        #expect(ffmpegPCMU.map(roundTrip) == ffmpegPCMU.map(Result.success))
    }

    @Test func decodesEveryHeaderFeature() {
        #expect(RTPPacket.decode(fullPacket) == .success(fullPacketValue))
    }

    @Test func encodesEveryHeaderFeature() {
        #expect(fullPacketValue.encode() == .success(fullPacket))
    }

    @Test func headerBitsIsoIsLosslessForEveryWord() {
        #expect((0...UInt16.max).allSatisfy { RTPHeaderBits.iso.reverseGet(RTPHeaderBits.iso.get($0)) == $0 })
    }

    @Test func rejectsShortHeaders() {
        #expect(RTPPacket.decode(Array(fullPacket.prefix(11))) == .failure(.binary(.unexpectedEnd(needed: 4, offset: 8))))
    }

    @Test func rejectsOtherVersions() {
        #expect(RTPPacket.decode([0x40] + ffmpegPCMU[0].dropFirst()) == .failure(.unsupportedVersion(1)))
    }

    @Test func rejectsMissingCSRCs() {
        // CC = 3, but only two CSRCs and nothing else follow.
        #expect(RTPPacket.decode(bytes("83 00 0001 00000000 00000000 0a0b0c0d 11121314")).isFailure)
    }

    @Test func rejectsAnExtensionLongerThanThePacket() {
        #expect(RTPPacket.decode(bytes("90 00 0001 00000000 00000000 bede 0002 00000000")).isFailure)
    }

    @Test func rejectsPaddingOfZero() {
        #expect(RTPPacket.decode(bytes("a0 00 0001 00000000 00000000 0102 00")) == .failure(.invalidPadding(count: 0, available: 3)))
    }

    @Test func rejectsPaddingLongerThanTheBody() {
        #expect(RTPPacket.decode(bytes("a0 00 0001 00000000 00000000 0102 09")) == .failure(.invalidPadding(count: 9, available: 3)))
    }

    @Test func acceptsAPacketThatIsAllPadding() {
        let packet = RTPPacket.decode(bytes("a0 00 0001 00000000 00000000 000002"))
        #expect(packet.map(\.payload) == .success([0x00]))
        #expect(packet.map(\.paddingLength) == .success(2))
    }

    @Test func refusesFieldsWiderThanTheWire() {
        let packet = RTPPacket(payloadType: 0, sequenceNumber: 0, timestamp: 0, ssrc: 0, payload: [])
        #expect(packet.with(payloadType: 128).encode() == .failure(.payloadTypeOutOfRange(128)))
        #expect(packet.with(csrcs: Array(repeating: 1, count: 16)).encode() == .failure(.tooManyCSRCs(16)))
        #expect(
            packet.with(headerExtension: RTPHeaderExtension(profile: 1, data: [1, 2, 3])).encode() == .failure(.extensionNotWordAligned(3))
        )
        let tooLong = RTPHeaderExtension.maximumDataLength + 4
        #expect(
            packet.with(headerExtension: RTPHeaderExtension(profile: 1, data: Array(repeating: 0, count: tooLong))).encode()
                == .failure(.extensionTooLong(tooLong))
        )
    }
}

/// Decoding or encoding, for comparing a round trip as one `Result`.
enum CodecFailure: Error, Equatable {
    case decoding(RTPDecodingError)
    case encoding(RTPEncodingError)
}

/// Decodes, then encodes again.
func roundTrip(_ bytes: [UInt8]) -> Result<[UInt8], CodecFailure> {
    RTPPacket.decode(bytes).mapError(CodecFailure.decoding).flatMap { $0.encode().mapError(CodecFailure.encoding) }
}

extension Result {
    var isFailure: Bool {
        if case .failure = self { true } else { false }
    }
}
