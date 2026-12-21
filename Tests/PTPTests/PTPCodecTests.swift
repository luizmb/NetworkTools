// SPDX-License-Identifier: Apache-2.0

import FP
import PTP
import Testing

typealias TestGen<A> = Gen<SplitMix64, A>

private func hex(_ text: String) -> [UInt8] {
    let digits = text.filter(\.isHexDigit)
    return stride(from: 0, to: digits.count, by: 2).compactMap { index in
        let start = digits.index(digits.startIndex, offsetBy: index)
        return UInt8(digits[start ..< digits.index(start, offsetBy: 2)], radix: 16)
    }
}

let transmitter = PTPPortIdentity(clockIdentity: 0x0011_22FF_FE33_4455, portNumber: 1)

/// What a failed coding expected.
private func expected<A>(_ result: Result<A, PTPCodecError>) -> [String] {
    result.failure.flatMap(PTPCodecError.prism.malformed.preview).map(\.expected) ?? []
}

/// Where a failed decoding stopped.
private func position<A>(_ result: Result<A, PTPCodecError>) -> Int? {
    result.failure.flatMap(PTPCodecError.prism.malformed.preview).flatMap(\.position)
}

@Suite struct PTPCodecTests {
    /// A two-step Sync laid out field by field from IEEE 1588-2008 §13.3 and §13.6.
    let sync = hex("""
    10 02 002c 00 00 0200 0000000000000000 00000000
    001122fffe334455 0001 1234 00 fd
    0000 00000000 00000000
    """)

    @Test func aTwoStepSyncDecodesFieldByField() throws {
        let message = try PTPCodec.decoder.run(sync).get()
        #expect(message.header.transportSpecific == 1)
        #expect(message.header.flags == [.twoStep])
        #expect(message.header.sourcePortIdentity == transmitter)
        #expect(message.header.sequenceID == 0x1234)
        #expect(message.header.logMessageInterval == -3)
        #expect(message.body == .sync(originTimestamp: .zero))
        #expect(message.suffix.isEmpty)
        #expect(PTPCodec.encoder.run(message) == .success(sync))
    }

    @Test func theControlFieldAndLengthComeFromTheBody() throws {
        let response = PTPMessage(
            header: PTPHeader(sourcePortIdentity: transmitter, sequenceID: 7, logMessageInterval: 0),
            body: .delayResponse(
                receiveTimestamp: PTPTimestamp(seconds: 0x0102_0304_0506, nanoseconds: 999_999_999),
                requestingPortIdentity: PTPPortIdentity(clockIdentity: 0xAABB_CCDD_EEFF_0011, portNumber: 2)
            )
        )
        let bytes = try PTPCodec.encoder.run(response).get()
        #expect(bytes.count == 54)
        #expect(Array(bytes[0 ..< 4]) == [0x09, 0x02, 0x00, 0x36])
        #expect(bytes[32] == 3)
        #expect(Array(bytes[34 ..< 44]) == hex("0102 03040506 3b9ac9ff"))
        #expect(PTPCodec.decoder.run(bytes) == .success(response))
    }

    @Test func anAnnounceRoundTrips() throws {
        let announce = PTPAnnounce(
            originTimestamp: PTPTimestamp(seconds: 1_700_000_000, nanoseconds: 5),
            currentUTCOffset: 37,
            grandmasterPriority1: 248,
            grandmasterClockQuality: PTPClockQuality(clockClass: 248, clockAccuracy: 0xFE, offsetScaledLogVariance: 0xFFFF),
            grandmasterPriority2: 239,
            grandmasterIdentity: transmitter.clockIdentity,
            stepsRemoved: 0,
            timeSource: 0xA0
        )
        let header = PTPHeader(flags: [.ptpTimescale], sourcePortIdentity: transmitter, sequenceID: 1)
        let message = PTPMessage(header: header, body: .announce(announce))
        let bytes = try PTPCodec.encoder.run(message).get()
        #expect(bytes.count == 64)
        #expect(bytes[0] == 0x0B)
        #expect(Array(bytes[44 ..< 47]) == [0x00, 0x25, 0x00])
        #expect(PTPCodec.decoder.run(bytes) == .success(message))
    }

    @Test func tlvsAfterTheBodyAreKeptAndReadable() throws {
        let tlvs = [PTPTLV(type: 0x0003, value: [0x00, 0x0D, 0x93, 0x00, 0x00, 0x01, 0xAA, 0xBB])]
        let suffix = try PTPCodec.tlvEncoder.run(tlvs).get()
        let followUp = PTPMessage(
            header: PTPHeader(sourcePortIdentity: transmitter, sequenceID: 9),
            body: .followUp(preciseOriginTimestamp: PTPTimestamp(seconds: 1, nanoseconds: 2)),
            suffix: suffix
        )
        let bytes = try PTPCodec.encoder.run(followUp).get()
        #expect(bytes.count == 44 + 12)
        let decoded = try PTPCodec.decoder.run(bytes + [0xEE, 0xEE]).get()
        #expect(decoded == followUp)
        #expect(PTPCodec.tlvs.run(decoded.suffix) == .success(tlvs))
    }

    @Test func malformedMessagesAreRejected() {
        var wrongVersion = sync
        wrongVersion[1] = 0x01
        #expect(expected(PTPCodec.decoder.run(wrongVersion)) == ["PTP version 2"])
        #expect(position(PTPCodec.decoder.run(wrongVersion)) == 1)
        var tooShort = sync
        tooShort[3] = 0x10
        #expect(expected(PTPCodec.decoder.run(tooShort)) == ["a message length from 34 to 65,535"])
        #expect(position(PTPCodec.decoder.run(tooShort)) == 2)
        #expect((try? PTPCodec.decoder.run(Array(sync.prefix(40))).get()) == nil)
    }

    @Test func valuesTheWireCantHoldAreRefused() {
        let header = PTPHeader(sourcePortIdentity: transmitter, sequenceID: 0)
        let late = PTPMessage(header: header, body: .sync(originTimestamp: PTPTimestamp(seconds: 1 << 48, nanoseconds: 0)))
        let timestampLimits = ["a timestamp of at most 48-bit seconds and nanoseconds below 1,000,000,000"]
        #expect(expected(PTPCodec.encoder.run(late)) == timestampLimits)
        let overfull = PTPMessage(header: header, body: .sync(originTimestamp: PTPTimestamp(seconds: 0, nanoseconds: 1_000_000_000)))
        #expect(expected(PTPCodec.encoder.run(overfull)) == timestampLimits)
        let wide = PTPMessage(header: header.with(transportSpecific: 16), body: .sync(originTimestamp: .zero))
        #expect(expected(PTPCodec.encoder.run(wide)) == ["two 4-bit fields"])
        let longTLV = PTPTLV(type: 3, value: [UInt8](repeating: 0, count: 65_536))
        #expect(expected(PTPCodec.tlvEncoder.run([longTLV])) == ["a length that fits UInt16"])
    }

    @Test func everyEncodableMessageDecodesBackToItself() {
        var rng = SplitMix64(seed: 1_588)
        let failures = messages.array(ofCount: 500).runInPlace(&rng).filter { message in
            PTPCodec.encoder.run(message).flatMap(PTPCodec.decoder.run) != .success(message)
        }
        #expect(failures.isEmpty)
    }

    @Test func randomBytesNeverCrashTheDecoder() {
        var rng = SplitMix64(seed: 319)
        for bytes in byte.array(ofCount: TestGen<Int>.int(in: 0...90)).array(ofCount: 2_000).runInPlace(&rng) {
            _ = PTPCodec.decoder.run(bytes)
        }
    }

    @Test func clockIdentitiesComeFromMACAddresses() {
        #expect(PTPPortIdentity.clockIdentity(mac: [0x00, 0x11, 0x22, 0x33, 0x44, 0x55]) == 0x0011_22FF_FE33_4455)
        #expect(PTPPortIdentity.clockIdentity(mac: [1, 2, 3]) == nil)
    }
}

let byte: TestGen<UInt8> = TestGen<UInt64>.uint64().map(UInt8.init(truncatingIfNeeded:))
private let word: TestGen<UInt64> = .uint64()

private let timestamps = TestGen<PTPTimestamp> { rng in
    let nanoseconds = UInt32(TestGen<Int>.int(in: 0...999_999_999).runInPlace(&rng))
    return PTPTimestamp(seconds: word.runInPlace(&rng) & PTPTimestamp.maximumSeconds, nanoseconds: nanoseconds)
}

private let ports = TestGen<PTPPortIdentity> { rng in
    PTPPortIdentity(clockIdentity: word.runInPlace(&rng), portNumber: UInt16(truncatingIfNeeded: word.runInPlace(&rng)))
}

private let bodies = TestGen<PTPBody> { rng in
    switch TestGen<Int>.int(in: 0...9).runInPlace(&rng) {
    case 0: .sync(originTimestamp: timestamps.runInPlace(&rng))
    case 1: .delayRequest(originTimestamp: timestamps.runInPlace(&rng))
    case 2: .peerDelayRequest(originTimestamp: timestamps.runInPlace(&rng))
    case 3: .peerDelayResponse(requestReceiptTimestamp: timestamps.runInPlace(&rng), requestingPortIdentity: ports.runInPlace(&rng))
    case 4: .followUp(preciseOriginTimestamp: timestamps.runInPlace(&rng))
    case 5: .delayResponse(receiveTimestamp: timestamps.runInPlace(&rng), requestingPortIdentity: ports.runInPlace(&rng))
    case 6: .peerDelayResponseFollowUp(responseOriginTimestamp: timestamps.runInPlace(&rng), requestingPortIdentity: ports.runInPlace(&rng))
    case 7:
        .announce(PTPAnnounce(
            originTimestamp: timestamps.runInPlace(&rng),
            currentUTCOffset: Int16(truncatingIfNeeded: word.runInPlace(&rng)),
            grandmasterPriority1: byte.runInPlace(&rng),
            grandmasterClockQuality: PTPClockQuality(
                clockClass: byte.runInPlace(&rng),
                clockAccuracy: byte.runInPlace(&rng),
                offsetScaledLogVariance: UInt16(truncatingIfNeeded: word.runInPlace(&rng))
            ),
            grandmasterPriority2: byte.runInPlace(&rng),
            grandmasterIdentity: word.runInPlace(&rng),
            stepsRemoved: UInt16(truncatingIfNeeded: word.runInPlace(&rng)),
            timeSource: byte.runInPlace(&rng)
        ))
    case 8: .signaling(targetPortIdentity: ports.runInPlace(&rng))
    default: .other(
            messageType: [0x4, 0x5, 0x6, 0x7, 0xD, 0xE, 0xF][TestGen<Int>.int(in: 0...6).runInPlace(&rng)],
            body: byte.array(ofCount: TestGen<Int>.int(in: 0...20)).runInPlace(&rng)
        )
    }
}

private let messages = TestGen<PTPMessage> { rng in
    let body = bodies.runInPlace(&rng)
    let suffix: [UInt8] = if case .other = body { [] } else { byte.array(ofCount: TestGen<Int>.int(in: 0...12)).runInPlace(&rng) }
    return PTPMessage(
        header: PTPHeader(
            transportSpecific: byte.runInPlace(&rng) & 0x0F,
            minorVersion: byte.runInPlace(&rng) & 0x0F,
            domain: byte.runInPlace(&rng),
            flags: PTPFlags(rawValue: UInt16(truncatingIfNeeded: word.runInPlace(&rng))),
            correction: Int64(bitPattern: word.runInPlace(&rng)),
            sourcePortIdentity: ports.runInPlace(&rng),
            sequenceID: UInt16(truncatingIfNeeded: word.runInPlace(&rng)),
            logMessageInterval: Int8(bitPattern: byte.runInPlace(&rng))
        ),
        body: body,
        suffix: suffix
    )
}
