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
        let (outputs, next) = SonyDriverMachine.step(input).runStateful(fold.state)
        return (fold.outputs + outputs, next)
    }
}

let openDriver = drive([.session(.opened(peer)), .session(.completed(SonyOperations.openSession, ok(0)))]).state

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
        let after = drive([.session(.completed(SonyOperations.openSession, ok(0)))], from: result.state)
        #expect(operations(after.outputs) == [SonyOperations.deviceInfo])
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
        let started = drive([.command(.startLiveView), .session(.completed(SonyOperations.liveView(true), ok()))], from: openDriver)
        #expect(events(started.outputs) == [.liveViewStarted])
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
        let streaming = drive([.command(.startLiveView), .session(.completed(SonyOperations.liveView(true), ok()))], from: openDriver).state
        let closing = drive([.commandsFinished], from: streaming)
        #expect(operations(closing.outputs) == [SonyOperations.liveView(false), SonyOperations.closeSession])
        let closed = drive(
            [.session(.completed(SonyOperations.liveView(false), ok())), .session(.completed(SonyOperations.closeSession, ok()))],
            from: closing.state
        )
        #expect(events(closed.outputs) == [.liveViewStopped])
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
}
