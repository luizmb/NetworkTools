// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import PTPIP
import SonyCamera
import Testing

let cameraIdentity = PTPIPIdentity(guid: PTPIPCodec.uuid(Array(0xF0...0xFF)), name: "ILCE-7M4")
let peer = PTPIPPeer(connectionNumber: 7, identity: cameraIdentity, protocolVersion: PTPIPPacket.protocolVersion)

func ok(_ id: UInt32 = 1, data: [UInt8] = []) -> PTPIPOperationResult {
    PTPIPOperationResult(response: PTPIPOperationResponse(code: .ok, transactionID: id), data: data)
}

func drive(_ inputs: [PTPIPDriverInput<SonyCommand>], from state: SonyDriverState = SonyDriverState())
-> (outputs: [PTPIPDriverOutput<SonyEvent>], state: SonyDriverState) {
    inputs.reduce((outputs: [PTPIPDriverOutput<SonyEvent>](), state: state)) { fold, input in
        let (outputs, next) = SonyDriverMachine.step(input).run(fold.state)
        return (fold.outputs + outputs, next)
    }
}

let handshakeDone: [PTPIPDriverInput<SonyCommand>] = SonyOperations.handshake.map { .session(.completed($0, ok())) }
let openDriver = drive([.session(.opened(peer)), .session(.completed(SonyOperations.openSession, ok(0)))] + handshakeDone).state

let shutterDone: [PTPIPDriverInput<SonyCommand>] = SonyOperations.shutter.map { .session(.completed($0, ok())) }

func objectInfo(_ format: PTPIPObjectFormat, name: String) -> PTPIPObjectInfo {
    PTPIPObjectInfo(
        storageID: 0x0001_0001,
        objectFormat: format,
        protectionStatus: 0,
        objectCompressedSize: 4,
        thumbFormat: .exifJPEG,
        thumbCompressedSize: 0,
        thumbPixWidth: 0,
        thumbPixHeight: 0,
        imagePixWidth: 7_008,
        imagePixHeight: 4_672,
        imageBitDepth: 0,
        parentObject: 0,
        associationType: 0,
        associationDescription: 0,
        sequenceNumber: 0,
        filename: name,
        captureDate: "20261219T120000",
        modificationDate: "",
        keywords: ""
    )
}

func encoded(_ info: PTPIPObjectInfo) -> [UInt8] {
    (try? PTPIPCodec.objectInfoEncoder.run(info).get()) ?? []
}

/// What the driver runs, in order.
func operations(_ outputs: [PTPIPDriverOutput<SonyEvent>]) -> [PTPIPOperation] {
    outputs.compactMap { if case let .run(operation) = $0 { operation } else { nil } }
}

func events(_ outputs: [PTPIPDriverOutput<SonyEvent>]) -> [SonyEvent] {
    outputs.compactMap { if case let .emit(event) = $0 { event } else { nil } }
}

@Suite struct SonyDriverTests {
    @Test func opensThePTPSessionThenRunsCommandsThatArrivedEarly() {
        let result = drive([.command(.deviceInfo), .session(.opened(peer))])
        #expect(events(result.outputs) == [.connected(peer)])
        #expect(operations(result.outputs) == [SonyOperations.openSession])
        let shaking = drive([.session(.completed(SonyOperations.openSession, ok(0)))], from: result.state)
        #expect(operations(shaking.outputs) == SonyOperations.handshake)
        let after = drive(handshakeDone, from: shaking.state)
        #expect(operations(after.outputs) == [SonyOperations.deviceInfo])
    }

    @Test func endsTheSessionWhenTheHandshakeIsRefused() {
        let opened = drive([.session(.opened(peer)), .session(.completed(SonyOperations.openSession, ok(0)))])
        let refused = PTPIPOperationResult(response: PTPIPOperationResponse(code: .operationNotSupported, transactionID: 2))
        let result = drive([.session(.completed(SonyOperations.handshake[0], refused))], from: opened.state)
        let refusal = SonyCameraError.response(SonyOperationCode.sdioConnect, .operationNotSupported)
        #expect(events(result.outputs) == [.failed(.run(SonyOperations.handshake[0]), refusal)])
        #expect(result.outputs.contains { if case .finish = $0 { true } else { false } })
        #expect(result.state.requests.isEmpty)
    }

    @Test func pressesTheShutterInFourStepsAndSaysSoOnce() {
        let started = drive([.command(.capture)], from: openDriver)
        #expect(operations(started.outputs) == SonyOperations.shutter)
        let done = drive(SonyOperations.shutter.map { .session(.completed($0, ok())) }, from: started.state)
        #expect(events(done.outputs) == [.captured])
    }

    @Test func downloadsTheRAWACaptureProducesSkippingTheJPEG() {
        let jpeg = objectInfo(.exifJPEG, name: "DSC00001.JPG")
        let raw = objectInfo(.arw, name: "DSC00001.ARW")
        let started = drive([.command(.captureAndDownload)] + shutterDone, from: openDriver)
        #expect(started.state.awaitingCaptures == 1)
        let firstAdded = drive([.session(.event(PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [10])))], from: started.state)
        #expect(operations(firstAdded.outputs) == [SonyOperations.objectInfo(10)])
        let jpegInfo = drive([.session(.completed(SonyOperations.objectInfo(10), ok(data: encoded(jpeg))))], from: firstAdded.state)
        #expect(events(jpegInfo.outputs) == [.objectAdded(handle: 10, info: jpeg)])
        let rawAdded = drive(
            [
                .session(.event(PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [11]))),
                .session(.completed(SonyOperations.objectInfo(11), ok(data: encoded(raw)))),
            ],
            from: jpegInfo.state
        )
        #expect(operations(rawAdded.outputs) == [SonyOperations.objectInfo(11), SonyOperations.object(11)])
        let downloaded = drive([.session(.completed(SonyOperations.object(11), ok(data: [1, 2, 3, 4])))], from: rawAdded.state)
        #expect(events(downloaded.outputs) == [.captureDownloaded(handle: 11, info: raw, data: [1, 2, 3, 4])])
        #expect(downloaded.state.awaitingCaptures == 0)
    }

    @Test func reportsObjectsItWasntWaitingFor() {
        let result = drive([.session(.event(PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [12])))], from: openDriver)
        #expect(events(result.outputs) == [.objectAdded(handle: 12, info: nil)])
    }

    @Test func streamsLiveViewOneFrameAtATime() {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0xFF, 0xD9]
        let started = drive([.command(.startLiveView)], from: openDriver)
        #expect(events(started.outputs) == [.liveViewStarted])
        #expect(operations(started.outputs).isEmpty)
        let ticks = drive([.command(.liveViewFrame), .command(.liveViewFrame)], from: started.state)
        #expect(operations(ticks.outputs) == [SonyOperations.liveViewFrame])
        let frame = drive([.session(.completed(SonyOperations.liveViewFrame, ok(data: [0, 0, 0, 8] + jpeg)))], from: ticks.state)
        #expect(events(frame.outputs) == [.liveViewFrame(jpeg: jpeg)])
        #expect(operations(drive([.command(.liveViewFrame)], from: frame.state).outputs) == [SonyOperations.liveViewFrame])
    }

    @Test func ignoresLiveViewTicksWhenLiveViewIsOff() {
        #expect(drive([.command(.liveViewFrame)], from: openDriver).outputs.isEmpty)
    }

    @Test func reportsAFailedResponseAndGoesOn() {
        let busy = PTPIPOperationResult(response: PTPIPOperationResponse(code: .deviceBusy, transactionID: 1))
        let result = drive([.command(.storages), .session(.completed(SonyOperations.storageIDs, busy))], from: openDriver)
        #expect(events(result.outputs) == [.failed(.storages, .response(.getStorageIDs, .deviceBusy))])
    }

    @Test func stopsLiveViewAndClosesTheSessionWhenTheCallerIsDone() {
        let streaming = drive([.command(.startLiveView)], from: openDriver).state
        let closing = drive([.commandsFinished], from: streaming)
        #expect(operations(closing.outputs) == [SonyOperations.closeSession])
        #expect(!closing.state.liveView)
        let closed = drive([.session(.completed(SonyOperations.closeSession, ok()))], from: closing.state)
        #expect(closed.outputs.contains { if case .finish = $0 { true } else { false } })
    }

    @Test func waitsForAPendingCaptureBeforeClosing() {
        let started = drive([.command(.captureAndDownload)] + shutterDone, from: openDriver)
        #expect(operations(drive([.commandsFinished], from: started.state).outputs).isEmpty)
    }

    @Test func findsTheJPEGInsideALiveViewFrame() {
        #expect(SonyCodec.liveViewJPEG.run([1, 2, 0xFF, 0x00, 0xFF, 0xD8, 9]) == .success([0xFF, 0xD8, 9]))
        #expect(SonyCodec.liveViewJPEG.run([1, 2, 3]) == .failure(.noLiveViewImage))
    }

    @Test func readsTheLiveViewJPEGWhereItsHeaderSays() {
        // As the a7R V sends it: offset 12 and size 4, then padding, then the JPEG and trailing bytes.
        let frame: [UInt8] = [12, 0, 0, 0, 4, 0, 0, 0, 0xFF, 0xD8, 0, 0, 0xFF, 0xD8, 0xFF, 0xD9, 7, 7]
        #expect(SonyCodec.liveViewJPEG.run(frame) == .success([0xFF, 0xD8, 0xFF, 0xD9]))
    }

    @Test func decodesEveryPropertyTheCameraDescribes() {
        let bytes: [UInt8] = [2, 0, 0, 0, 0, 0, 0, 0]
            // White balance: u16, writable, enabled, default 0x0002, current 0x8012, two allowed values.
            + [0x05, 0x50, 4, 0, 1, 1, 0x02, 0x00, 0x12, 0x80, 2, 2, 0, 0x04, 0x00, 0x12, 0x80]
            // Shutter speed: u32, read-only, a range 1/8000 to 30", step 1.
            + [0x0D, 0xD2, 6, 0, 0, 1, 0, 0, 0, 0, 0xE2, 0x04, 0x01, 0x00, 1]
            + [0x40, 0x1F, 0x01, 0x00, 0x01, 0x00, 0x1E, 0x00, 1, 0, 0, 0]
        let decoded = SonyCodec.properties.run(bytes)
        #expect(decoded.map { $0.map(\.property) } == .success([.whiteBalance, .shutterSpeed]))
        #expect(decoded.map { $0.map(\.writable) } == .success([true, false]))
        #expect(decoded.map { $0.map(\.currentValue) } == .success([0x8012, 0x0001_04E2]))
        #expect(decoded.map { $0.first?.form } == .success(.enumeration([[0x04, 0x00], [0x12, 0x80]])))
        let shutterRange = SonyPropertyInfo.Form.range(
            minimum: [0x40, 0x1F, 0x01, 0x00],
            maximum: [0x01, 0x00, 0x1E, 0x00],
            step: [1, 0, 0, 0]
        )
        #expect(decoded.map { $0.last?.form } == .success(shutterRange))
    }

    @Test func aTruncatedPropertyListFailsToDecode() {
        let truncated: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 0x05, 0x50, 4, 0]
        #expect(SonyCodec.properties.run(truncated) == .failure(.decoding(.binary(.unexpectedEnd(needed: 9, offset: 8)))))
    }

    @Test func aPropertyCountTheBytesCantHoldFailsWithoutBuildingAnything() {
        let huge: [UInt8] = Array(repeating: 0xFF, count: 8) + [0x05, 0x50, 4, 0]
        #expect(SonyCodec.properties.run(huge) == .failure(.decoding(.binary(.unexpectedEnd(needed: .max, offset: 8)))))
        let tooMany: [UInt8] = [2, 0, 0, 0, 0, 0, 0, 0] + Array(repeating: 0, count: 17)
        #expect(SonyCodec.properties.run(tooMany) == .failure(.decoding(.binary(.unexpectedEnd(needed: 18, offset: 8)))))
    }

    @Test func anAllowedValueCountTheBytesCantHoldFails() {
        // One u16 property whose enumeration claims 0xFFFF values with only one left.
        let bytes: [UInt8] = [1, 0, 0, 0, 0, 0, 0, 0, 0x05, 0x50, 4, 0, 1, 1, 0, 0, 0, 0, 2, 0xFF, 0xFF, 0x04, 0x00]
        #expect(SonyCodec.properties.run(bytes) == .failure(.decoding(.binary(.unexpectedEnd(needed: 0x1FFFE, offset: 21)))))
    }

    @Test func liveViewIsGetObjectOfTheLiveViewHandle() {
        #expect(SonyOperations.liveViewFrame == PTPIPOperation(code: .getObject, parameters: [0xFFFF_C002]))
    }

    @Test func takesAPhotoWithTheSDIOControls() {
        #expect(SonyOperations.shutter.map(\.code) == Array(repeating: SonyOperationCode.controlDevice, count: 4))
        #expect(SonyOperations.shutter.map(\.parameters) == [[0xD2C1], [0xD2C2], [0xD2C2], [0xD2C1]])
        #expect(SonyOperations.shutter.map(\.dataOut) == [[2, 0], [2, 0], [1, 0], [1, 0]])
    }

    @Test func downloadsACaptureAnnouncedBySonysObjectAddedEvent() {
        let started = drive([.command(.captureAndDownload)] + shutterDone, from: openDriver)
        let event = PTPIPEvent(code: SonyEventCode.objectAdded, transactionID: 0, parameters: [sonyCapturedObjectHandle])
        let added = drive([.session(.event(event))], from: started.state)
        #expect(operations(added.outputs) == [SonyOperations.objectInfo(sonyCapturedObjectHandle)])
    }
}
