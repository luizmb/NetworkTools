// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import PTPIP
import Testing

@Suite struct PTPIPCodecTests {
    let client = PTPIPIdentity(guid: PTPIPCodec.uuid(Array(0...15)), name: "PC")

    @Test func writesInitCommandRequestAsCIPAShowsIt() {
        let bytes = PTPIPCodec.encoder.run(.initCommandRequest(client, protocolVersion: PTPIPPacket.protocolVersion))
        #expect(bytes == .success(hex("""
        22000000 01000000
        000102030405060708090a0b0c0d0e0f
        50004300 0000
        00000100
        """)))
    }

    @Test func readsAnOperationResponseWithParameters() {
        let packet = PTPIPCodec.decoder.run(hex("1a000000 07000000 0120 05000000 01000000 02000000 03000000"))
        #expect(packet == .success(.operationResponse(PTPIPOperationResponse(code: .ok, transactionID: 5, parameters: [1, 2, 3]))))
    }

    @Test func everyEncodablePacketDecodesBackToItself() {
        var rng = SplitMix64(seed: 15_740)
        let failures = packets.array(ofCount: 1_000).runInPlace(&rng).filter { packet in
            PTPIPCodec.encoder.run(packet).flatMap { PTPIPCodec.decoder.run($0).mapError { _ in .packetTooLong(0) } } != .success(packet)
        }
        #expect(failures.isEmpty)
    }

    @Test func datasetsDecodeBackToThemselves() {
        var rng = SplitMix64(seed: 5_005)
        let devices = deviceInfos.array(ofCount: 200).runInPlace(&rng).filter { info in
            PTPIPCodec.deviceInfoEncoder.run(info).map(PTPIPCodec.deviceInfoDecoder.run) != .success(.success(info))
        }
        let objects = objectInfos.array(ofCount: 200).runInPlace(&rng).filter { info in
            PTPIPCodec.objectInfoEncoder.run(info).map(PTPIPCodec.objectInfoDecoder.run) != .success(.success(info))
        }
        #expect(devices.isEmpty)
        #expect(objects.isEmpty)
    }

    @Test func writesDatasetStringsWithTheirCountAndTerminator() {
        #expect(PTPIPWriter.string.run("") == .success([0]))
        #expect(PTPIPWriter.string.run("Hi") == .success([3, 0x48, 0, 0x69, 0, 0, 0]))
        #expect(PTPIPWriter.string.run(String(repeating: "x", count: 255)) == .failure(.stringTooLong(255)))
    }

    @Test func refusesMoreParametersThanTheWireHolds() {
        let request = PTPIPOperationRequest(
            dataPhase: .noneOrFromDevice,
            code: .getObject,
            transactionID: 1,
            parameters: [1, 2, 3, 4, 5, 6]
        )
        #expect(PTPIPCodec.encoder.run(.operationRequest(request)) == .failure(.tooManyParameters(6)))
    }

    @Test func readsArraysOfHandles() {
        #expect(PTPIPCodec.uint32ArrayDecoder.run(hex("02000000 01000100 02000100")) == .success([0x0001_0001, 0x0001_0002]))
        #expect(PTPIPCodec.uint32ArrayEncoder.run([7]) == .success(hex("01000000 07000000")))
    }

    @Test func framesPacketsWhateverTheChunkBoundaries() {
        var rng = SplitMix64(seed: 42)
        for _ in 0..<50 {
            let sent = packets.array(ofCount: TestGen<Int>.int(in: 1...8)).runInPlace(&rng)
            let stream = sent.compactMap { try? PTPIPCodec.encoder.run($0).get() }.flatMap(\.self)
            let cuts = TestGen<Int>.int(in: 0...stream.count).array(ofCount: 5).runInPlace(&rng).sorted()
            let chunks = zip([0] + cuts, cuts + [stream.count]).map { Array(stream[$0.0..<$0.1]) }
            let (received, rest) = chunks.reduce((packets: [PTPIPPacket](), buffer: [UInt8]())) { fold, chunk in
                let (result, buffer) = PTPIPCodec.frames(chunk).run(fold.buffer)
                return (fold.packets + ((try? result.get()) ?? []), buffer)
            }
            #expect(received == sent)
            #expect(rest.isEmpty)
        }
    }

    @Test func failsOnALengthShorterThanTheHeader() {
        #expect(PTPIPCodec.frames(hex("04000000 01000000")).run([]).0 == .failure(.invalidLength(4)))
    }

    @Test func keepsAGUIDsBytesInOrder() {
        #expect(PTPIPCodec.bytes(of: client.guid) == Array(0...15))
        #expect(PTPIPCodec.uuid(Array(0...15)) == client.guid)
    }
}
