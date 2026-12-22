// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import PTPIP
import ReactiveConcurrency
import SonyCamera
import TCP
import Testing

let client = PTPIPIdentity(guid: PTPIPCodec.uuid(Array(0...15)), name: "PhotoCulling")

func wire(_ packets: PTPIPPacket...) -> [UInt8] {
    packets.compactMap { try? PTPIPCodec.encoder.run($0).get() }.flatMap(\.self)
}

@Suite struct SonySessionTests {
    @Test func capturesAndDownloadsTheRAWOverPTPIP() async {
        let raw = objectInfo(.arw, name: "DSC00002.ARW")
        let world = PTPIPWorld(transport: fakeSonyCamera(captured: raw, data: [9, 8, 7]), entropy: .empty())
        let downloaded = await PTPIP.session(
            to: TCPEndpoint(host: "1.0.0.1", port: ptpIPPort),
            identity: client,
            commands: .just(.captureAndDownload)
        )
        .run(world)
        .collect()
        .firstResultTask()
        .run()
        let received = (try? downloaded?.get()) ?? []
        #expect(received.first == .connected(peer))
        #expect(received.contains(.captureDownloaded(handle: sonyCapturedObjectHandle, info: raw, data: [9, 8, 7])))
    }
}

/// A Sony camera on PTP/IP: accepts both channels, answers every operation with OK, and after the
/// shutter's last step announces the new object, which is `captured`, and serves `data` for it.
private func fakeSonyCamera(captured: PTPIPObjectInfo, data: [UInt8]) -> TCPTransport {
    let camera = FakeSonyCamera(captured: captured, data: data)
    return TCPTransport { _ in
        .future { () async -> Result<TCPConnection, TCPError> in
            let (inbound, sink) = AsyncStream<[UInt8]>.makeStream()
            let channel = await camera.connect(sink)
            return .success(TCPConnection(
                receive: DeferredStream { inbound }.eraseToPublisher().setFailureType(to: TCPError.self),
                send: { bytes in
                    .future { () async -> Result<Void, TCPError> in
                        await camera.received(bytes, on: channel)
                        return .success(())
                    }
                },
                close: { Publisher<Void, Never> { continuation async throws(Never) in sink.finish(); continuation.yield(()) } }
            ))
        }
    }
}

private actor FakeSonyCamera {
    let captured: PTPIPObjectInfo
    let data: [UInt8]
    var sinks: [AsyncStream<[UInt8]>.Continuation] = []
    var buffers: [[UInt8]] = []
    var eventChannel: Int?

    init(captured: PTPIPObjectInfo, data: [UInt8]) {
        self.captured = captured
        self.data = data
    }

    func connect(_ sink: AsyncStream<[UInt8]>.Continuation) -> Int {
        sinks.append(sink)
        buffers.append([])
        return sinks.count - 1
    }

    func received(_ bytes: [UInt8], on channel: Int) {
        let (result, rest) = PTPIPCodec.frames(bytes).run(buffers[channel])
        buffers[channel] = rest
        for packet in (try? result.get()) ?? [] {
            answer(packet, on: channel)
        }
    }

    func answer(_ packet: PTPIPPacket, on channel: Int) {
        switch packet {
        case .initCommandRequest:
            sinks[channel].yield(wire(.initCommandAck(connectionNumber: 7, cameraIdentity, protocolVersion: PTPIPPacket.protocolVersion)))
        case .initEventRequest:
            eventChannel = channel
            sinks[channel].yield(wire(.initEventAck))
        case let .operationRequest(request):
            let payload: [UInt8] = switch request.code {
            case .getObjectInfo: encoded(captured)
            case .getObject: data
            default: []
            }
            let dataPhase: [UInt8] = payload.isEmpty ? [] : wire(
                .startData(transactionID: request.transactionID, totalLength: UInt64(payload.count)),
                .endData(transactionID: request.transactionID, payload: payload)
            )
            let response = PTPIPOperationResponse(code: .ok, transactionID: request.transactionID)
            sinks[channel].yield(dataPhase + wire(.operationResponse(response)))
            if request == SonyOperations.control(.shutterHalfRelease).request(id: request.transactionID), let events = eventChannel {
                sinks[events].yield(wire(.event(PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [sonyCapturedObjectHandle]))))
            }
        default:
            break
        }
    }
}

extension PTPIPOperation {
    func request(id: UInt32) -> PTPIPOperationRequest {
        PTPIPOperationRequest(
            dataPhase: dataOut.isEmpty ? .noneOrFromDevice : .toDevice,
            code: code,
            transactionID: id,
            parameters: parameters
        )
    }
}

@Suite struct SonyOverLinkTests {
    @Test(.timeLimit(.minutes(1)))
    func theSonyDriverRunsOverALink() async {
        let storages: [UInt32] = [0x0001_0001]
        let storageData = (try? PTPIPCodec.uint32ArrayEncoder.run(storages).get()) ?? []
        let link = PTPLink(
            peer: peer,
            run: { operation, transactionID in
                .just(PTPIPOperationResult(
                    response: PTPIPOperationResponse(code: .ok, transactionID: transactionID),
                    data: operation.code == .getStorageIDs ? storageData : []
                ))
            },
            events: Publisher<PTPIPEvent, TCPError> { continuation in await continuation.suspendUntilCancelled() },
            close: { .just(()) }
        )
        let received = await link.sony(commands: .just(.storages)).collect().firstResult()
        #expect(received == .success([.connected(peer), .storages(storages)]))
    }
}
