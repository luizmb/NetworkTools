// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import PTPIP

typealias TestGen<A> = Gen<SplitMix64, A>

let byte: TestGen<UInt8> = TestGen<UInt64>.uint64().map(UInt8.init(truncatingIfNeeded:))
let half: TestGen<UInt16> = TestGen<UInt64>.uint64().map(UInt16.init(truncatingIfNeeded:))
let word: TestGen<UInt32> = TestGen<UInt64>.uint64().map(UInt32.init(truncatingIfNeeded:))
let guid: TestGen<UUID> = .uuid()

func words(upTo maximum: Int) -> TestGen<[UInt32]> {
    word.array(ofCount: TestGen<Int>.int(in: 0...maximum))
}

func bytes(upTo maximum: Int) -> TestGen<[UInt8]> {
    byte.array(ofCount: TestGen<Int>.int(in: 0...maximum))
}

/// Text with no NUL (the wire's terminator), including characters outside the BMP.
let text: TestGen<String> = .string(
    of: TestGen<Character>.one(of: NonEmpty(
        head: TestGen<Character>.alphanumeric(),
        tail: [TestGen<Character>.character(in: NonEmpty(head: "é", tail: ["🙂", "Ω", " "]))]
    )),
    count: TestGen<Int>.int(in: 0...20)
)

let identity = TestGen<PTPIPIdentity> { rng in PTPIPIdentity(guid: guid.run(&rng), name: text.run(&rng)) }

/// Any packet the encoder accepts.
let packets = TestGen<PTPIPPacket> { rng in
    switch TestGen<Int>.int(in: 0...14).run(&rng) {
    case 0: .initCommandRequest(identity.run(&rng), protocolVersion: word.run(&rng))
    case 1: .initCommandAck(connectionNumber: word.run(&rng), identity.run(&rng), protocolVersion: word.run(&rng))
    case 2: .initEventRequest(connectionNumber: word.run(&rng))
    case 3: .initEventAck
    case 4: .initFail(reason: word.run(&rng))
    case 5:
        .operationRequest(PTPIPOperationRequest(
            dataPhase: PTPIPDataPhase(rawValue: word.run(&rng)),
            code: PTPIPOperationCode(rawValue: half.run(&rng)),
            transactionID: word.run(&rng),
            parameters: words(upTo: 5).run(&rng)
        ))
    case 6:
        .operationResponse(PTPIPOperationResponse(
            code: PTPIPResponseCode(rawValue: half.run(&rng)),
            transactionID: word.run(&rng),
            parameters: words(upTo: 5).run(&rng)
        ))
    case 7:
        .event(PTPIPEvent(
            code: PTPIPEventCode(rawValue: half.run(&rng)),
            transactionID: word.run(&rng),
            parameters: words(upTo: 3).run(&rng)
        ))
    case 8: .startData(transactionID: word.run(&rng), totalLength: TestGen<UInt64>.uint64().run(&rng))
    case 9: .data(transactionID: word.run(&rng), payload: bytes(upTo: 64).run(&rng))
    case 10: .cancel(transactionID: word.run(&rng))
    case 11: .endData(transactionID: word.run(&rng), payload: bytes(upTo: 64).run(&rng))
    case 12: .probeRequest
    case 13: .probeResponse
    default: .other(type: PTPIPPacketType(rawValue: 0x1000 | word.run(&rng)), payload: bytes(upTo: 32).run(&rng))
    }
}

let deviceInfos = TestGen<PTPIPDeviceInfo> { rng in
    PTPIPDeviceInfo(
        standardVersion: half.run(&rng),
        vendorExtensionID: word.run(&rng),
        vendorExtensionVersion: half.run(&rng),
        vendorExtensionDescription: text.run(&rng),
        functionalMode: half.run(&rng),
        operationsSupported: half.map(PTPIPOperationCode.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...30)).run(&rng),
        eventsSupported: half.map(PTPIPEventCode.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...10)).run(&rng),
        devicePropertiesSupported: half.array(ofCount: TestGen<Int>.int(in: 0...30)).run(&rng),
        captureFormats: half.map(PTPIPObjectFormat.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...4)).run(&rng),
        imageFormats: half.map(PTPIPObjectFormat.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...4)).run(&rng),
        manufacturer: text.run(&rng),
        model: text.run(&rng),
        deviceVersion: text.run(&rng),
        serialNumber: text.run(&rng)
    )
}

let objectInfos = TestGen<PTPIPObjectInfo> { rng in
    PTPIPObjectInfo(
        storageID: word.run(&rng),
        objectFormat: PTPIPObjectFormat(rawValue: half.run(&rng)),
        protectionStatus: half.run(&rng),
        objectCompressedSize: word.run(&rng),
        thumbFormat: PTPIPObjectFormat(rawValue: half.run(&rng)),
        thumbCompressedSize: word.run(&rng),
        thumbPixWidth: word.run(&rng),
        thumbPixHeight: word.run(&rng),
        imagePixWidth: word.run(&rng),
        imagePixHeight: word.run(&rng),
        imageBitDepth: word.run(&rng),
        parentObject: word.run(&rng),
        associationType: half.run(&rng),
        associationDescription: word.run(&rng),
        sequenceNumber: word.run(&rng),
        filename: text.run(&rng),
        captureDate: text.run(&rng),
        modificationDate: text.run(&rng),
        keywords: text.run(&rng)
    )
}

/// Bytes from a hex string (whitespace ignored). Test fixtures only.
func hex(_ string: String) -> [UInt8] {
    let digits = Array(string.filter(\.isHexDigit))
    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
}
