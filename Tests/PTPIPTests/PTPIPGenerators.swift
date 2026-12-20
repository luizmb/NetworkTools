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

let identity = TestGen<PTPIPIdentity> { rng in PTPIPIdentity(guid: guid.runInPlace(&rng), name: text.runInPlace(&rng)) }

/// Any packet the encoder accepts.
let packets = TestGen<PTPIPPacket> { rng in
    switch TestGen<Int>.int(in: 0...14).runInPlace(&rng) {
    case 0: .initCommandRequest(identity.runInPlace(&rng), protocolVersion: word.runInPlace(&rng))
    case 1: .initCommandAck(connectionNumber: word.runInPlace(&rng), identity.runInPlace(&rng), protocolVersion: word.runInPlace(&rng))
    case 2: .initEventRequest(connectionNumber: word.runInPlace(&rng))
    case 3: .initEventAck
    case 4: .initFail(reason: word.runInPlace(&rng))
    case 5:
        .operationRequest(PTPIPOperationRequest(
            dataPhase: PTPIPDataPhase(rawValue: word.runInPlace(&rng)),
            code: PTPIPOperationCode(rawValue: half.runInPlace(&rng)),
            transactionID: word.runInPlace(&rng),
            parameters: words(upTo: 5).runInPlace(&rng)
        ))
    case 6:
        .operationResponse(PTPIPOperationResponse(
            code: PTPIPResponseCode(rawValue: half.runInPlace(&rng)),
            transactionID: word.runInPlace(&rng),
            parameters: words(upTo: 5).runInPlace(&rng)
        ))
    case 7:
        .event(PTPIPEvent(
            code: PTPIPEventCode(rawValue: half.runInPlace(&rng)),
            transactionID: word.runInPlace(&rng),
            parameters: words(upTo: 3).runInPlace(&rng)
        ))
    case 8: .startData(transactionID: word.runInPlace(&rng), totalLength: TestGen<UInt64>.uint64().runInPlace(&rng))
    case 9: .data(transactionID: word.runInPlace(&rng), payload: bytes(upTo: 64).runInPlace(&rng))
    case 10: .cancel(transactionID: word.runInPlace(&rng))
    case 11: .endData(transactionID: word.runInPlace(&rng), payload: bytes(upTo: 64).runInPlace(&rng))
    case 12: .probeRequest
    case 13: .probeResponse
    default: .other(type: PTPIPPacketType(rawValue: 0x1000 | word.runInPlace(&rng)), payload: bytes(upTo: 32).runInPlace(&rng))
    }
}

let deviceInfos = TestGen<PTPIPDeviceInfo> { rng in
    PTPIPDeviceInfo(
        standardVersion: half.runInPlace(&rng),
        vendorExtensionID: word.runInPlace(&rng),
        vendorExtensionVersion: half.runInPlace(&rng),
        vendorExtensionDescription: text.runInPlace(&rng),
        functionalMode: half.runInPlace(&rng),
        operationsSupported: half.map(PTPIPOperationCode.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...30)).runInPlace(&rng),
        eventsSupported: half.map(PTPIPEventCode.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...10)).runInPlace(&rng),
        devicePropertiesSupported: half.array(ofCount: TestGen<Int>.int(in: 0...30)).runInPlace(&rng),
        captureFormats: half.map(PTPIPObjectFormat.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...4)).runInPlace(&rng),
        imageFormats: half.map(PTPIPObjectFormat.init(rawValue:)).array(ofCount: TestGen<Int>.int(in: 0...4)).runInPlace(&rng),
        manufacturer: text.runInPlace(&rng),
        model: text.runInPlace(&rng),
        deviceVersion: text.runInPlace(&rng),
        serialNumber: text.runInPlace(&rng)
    )
}

let objectInfos = TestGen<PTPIPObjectInfo> { rng in
    PTPIPObjectInfo(
        storageID: word.runInPlace(&rng),
        objectFormat: PTPIPObjectFormat(rawValue: half.runInPlace(&rng)),
        protectionStatus: half.runInPlace(&rng),
        objectCompressedSize: word.runInPlace(&rng),
        thumbFormat: PTPIPObjectFormat(rawValue: half.runInPlace(&rng)),
        thumbCompressedSize: word.runInPlace(&rng),
        thumbPixWidth: word.runInPlace(&rng),
        thumbPixHeight: word.runInPlace(&rng),
        imagePixWidth: word.runInPlace(&rng),
        imagePixHeight: word.runInPlace(&rng),
        imageBitDepth: word.runInPlace(&rng),
        parentObject: word.runInPlace(&rng),
        associationType: half.runInPlace(&rng),
        associationDescription: word.runInPlace(&rng),
        sequenceNumber: word.runInPlace(&rng),
        filename: text.runInPlace(&rng),
        captureDate: text.runInPlace(&rng),
        modificationDate: text.runInPlace(&rng),
        keywords: text.runInPlace(&rng)
    )
}

/// Bytes from a hex string (whitespace ignored). Test fixtures only.
func hex(_ string: String) -> [UInt8] {
    let digits = Array(string.filter(\.isHexDigit))
    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
}
