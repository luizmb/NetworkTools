// SPDX-License-Identifier: Apache-2.0

import FP
import PTPIP
import ReactiveConcurrency
import TCP
import Testing

let cameraEndpoint = TCPEndpoint(host: "camera", port: ptpIPPort)

@Suite struct PTPIPSessionTests {
    let device = PTPIPDeviceInfo(
        standardVersion: 100,
        vendorExtensionID: 0x11,
        vendorExtensionVersion: 300,
        vendorExtensionDescription: "Sony PTP Extensions",
        functionalMode: 0,
        operationsSupported: [.getDeviceInfo, .openSession, .closeSession, .initiateCapture],
        eventsSupported: [.objectAdded],
        devicePropertiesSupported: [0x5001],
        captureFormats: [.exifJPEG],
        imageFormats: [.exifJPEG, .arw],
        manufacturer: "Sony Corporation",
        model: "ILCE-7M4",
        deviceVersion: "2.00",
        serialNumber: "0123456789"
    )

    @Test func opensBothChannelsRunsOperationsInOrderAndReportsEvents() async {
        let world = PTPIPWorld(transport: fakeCamera(device: device), entropy: .empty())
        let operations: [PTPIPOperation] = [
            PTPIPOperation(code: .openSession, parameters: [1]),
            PTPIPOperation(code: .getDeviceInfo),
            PTPIPOperation(code: .initiateCapture),
        ]
        let events = await PTPIP.session(to: cameraEndpoint, identity: client, operations: .sequence(operations))
            .runReader(world)
            .collect()
            .firstResultTask()
            .run()
        let received = (try? events?.get()) ?? []
        let completed = received.compactMap(\.completed)
        #expect(received.first == .opened(peer))
        #expect(completed.map(\.0) == operations)
        #expect(completed.map(\.1.response.transactionID) == [0, 1, 2])
        #expect(completed[safe: 1].map { PTPIPCodec.deviceInfoDecoder.run($0.1.data) } == .success(device))
    }

    @Test func reportsTheDevicesEventsWhileTheSessionIsOpen() async {
        let world = PTPIPWorld(transport: fakeCamera(device: device), entropy: .empty())
        let operations = Publisher<PTPIPOperation, Never>.sequence([
            PTPIPOperation(code: .openSession, parameters: [1]),
            PTPIPOperation(code: .initiateCapture)
        ])
        .append(Publisher<PTPIPOperation, Never> { continuation async throws(Never) in await continuation.suspendUntilCancelled() })
        let event = await PTPIP.session(to: TCPEndpoint(host: "camera", port: ptpIPPort), identity: client, operations: operations)
            .runReader(world)
            .compactMap(\.event)
            .firstResultTask()
            .run()
        #expect(event == .some(.success(PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [0xFFFF_C001]))))
    }

    @Test func endsWithTheDevicesRefusal() async {
        let refusingConnection = TCPConnection(
            receive: Publisher<[UInt8], Never>
                .just(wire(.initFail(reason: 0x1A)))
                .setFailureType(to: TCPError.self),
            send: { _ in Publisher<Void, Never>.just(()).setFailureType(to: TCPError.self) },
            close: { .just(()) }
        )
        let refusing = TCPTransport { _ in
            Publisher<TCPConnection, Never>.just(refusingConnection)
                .setFailureType(to: TCPError.self)
        }
        let world = PTPIPWorld(transport: refusing, entropy: .empty())
        let result = await PTPIP.session(to: TCPEndpoint(host: "camera", port: ptpIPPort), identity: client, operations: .empty())
            .runReader(world)
            .collect()
            .firstResultTask()
            .run()
        #expect(result == .some(.failure(PTPIPError.initFailed(reason: 0x1A))))
    }

    @Test func drawsAFreshGUIDFromTheWorld() async {
        let world = PTPIPWorld(transport: .unavailable, entropy: .just(AnyRandomNumberGenerator(SplitMix64(seed: 1))))
        let first = await PTPIPIdentity.generate(name: "PhotoCulling").runReader(world).firstResultTask().run()
        let again = await PTPIPIdentity.generate(name: "PhotoCulling").runReader(world).firstResultTask().run()
        #expect(first == again)
        #expect((try? first?.get())?.name == "PhotoCulling")
    }
}

/// A camera that accepts both channels and answers OpenSession, GetDeviceInfo and InitiateCapture,
/// announcing the captured object on the event channel.
private func fakeCamera(device: PTPIPDeviceInfo) -> TCPTransport {
    let camera = FakeCamera(device: device)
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

private actor FakeCamera {
    let device: PTPIPDeviceInfo
    var sinks: [AsyncStream<[UInt8]>.Continuation] = []
    var buffers: [[UInt8]] = []
    var eventChannel: Int?

    init(device: PTPIPDeviceInfo) {
        self.device = device
    }

    func connect(_ sink: AsyncStream<[UInt8]>.Continuation) -> Int {
        sinks.append(sink)
        buffers.append([])
        return sinks.count - 1
    }

    func received(_ bytes: [UInt8], on channel: Int) {
        let (result, rest) = PTPIPCodec.frames(bytes).runStateful(buffers[channel])
        buffers[channel] = rest
        for packet in (try? result.get()) ?? [] {
            answer(packet, on: channel)
        }
    }

    func answer(_ packet: PTPIPPacket, on channel: Int) {
        switch packet {
        case .initCommandRequest:
            sinks[channel].yield(wire(.initCommandAck(connectionNumber: 7, camera, protocolVersion: PTPIPPacket.protocolVersion)))
        case .initEventRequest:
            eventChannel = channel
            sinks[channel].yield(wire(.initEventAck))
        case let .operationRequest(request) where request.code == .getDeviceInfo:
            let data = (try? PTPIPCodec.deviceInfoEncoder.run(device).get()) ?? []
            sinks[channel].yield(wire(
                .startData(transactionID: request.transactionID, totalLength: UInt64(data.count)),
                .endData(transactionID: request.transactionID, payload: data),
                .operationResponse(PTPIPOperationResponse(code: .ok, transactionID: request.transactionID))
            ))
        case let .operationRequest(request):
            sinks[channel].yield(wire(.operationResponse(PTPIPOperationResponse(code: .ok, transactionID: request.transactionID))))
            if request.code == .initiateCapture, let events = eventChannel {
                sinks[events].yield(wire(.event(PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [0xFFFF_C001]))))
            }
        default:
            break
        }
    }
}
