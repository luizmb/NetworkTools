// SPDX-License-Identifier: Apache-2.0

#if canImport(ImageCaptureCore)
import Foundation
import ImageCaptureCore
import ReactiveConcurrency
import TCP

public extension PTPLink {
    /// A camera reached through ImageCaptureCore, usually over USB.
    ///
    /// Find the camera with an `ICDeviceBrowser` (on iOS, after `requestControlAuthorization`), open
    /// its session with `requestOpenSession()`, then build the link. ImageCaptureCore opens the PTP
    /// session itself, so the driver's `OpenSession` and `CloseSession` are answered here without
    /// reaching the camera. Events come through the camera's `ptpEventHandler`, which the link owns
    /// while its events are subscribed. They never finish by themselves: watch the browser for the
    /// camera going away, and cancel the session then.
    static func imageCapture(_ camera: ICCameraDevice) -> PTPLink {
        imageCapture(CameraDevice(camera), ending: nil, close: { .just(()) })
    }

    /// The link over an open camera; `ending`, when given, fails its events once the session is over.
    internal static func imageCapture(
        _ device: CameraDevice,
        ending: SessionEnding?,
        close: @escaping @Sendable () -> Publisher<Void, Never>
    ) -> PTPLink {
        PTPLink(
            peer: PTPIPPeer(
                connectionNumber: 0,
                identity: PTPIPIdentity(guid: UUID(uuid: UUID.zero), name: device.camera.name ?? "Camera"),
                protocolVersion: 0
            ),
            run: { operation, transactionID in
                PTPImageCapture.locallyAnswered.contains(operation.code)
                    ? .just(PTPImageCapture.ok(transactionID))
                    : PTPImageCapture.send(operation, transactionID: transactionID, to: device)
            },
            events: Publisher<PTPIPEvent, TCPError> { continuation in
                device.camera.ptpEventHandler = { data in
                    if case let .success(event) = PTPUSBContainer.event.run(Array(data)) {
                        continuation.yield(event)
                    }
                }
                ending?.onEnd { continuation.fail($0) }
                await continuation.suspendUntilCancelled()
                ending?.stopListening()
                device.camera.ptpEventHandler = { _ in }
            },
            close: close
        )
    }
}

enum PTPImageCapture {
    /// Session operations ImageCaptureCore owns.
    static let locallyAnswered: Set<PTPIPOperationCode> = [.openSession, .closeSession]

    static func ok(_ transactionID: UInt32) -> PTPIPOperationResult {
        PTPIPOperationResult(response: PTPIPOperationResponse(code: .ok, transactionID: transactionID))
    }

    static func send(
        _ operation: PTPIPOperation,
        transactionID: UInt32,
        to device: CameraDevice
    ) -> Publisher<PTPIPOperationResult, TCPError> {
        switch PTPUSBContainer.command(operation, transactionID: transactionID) {
        case let .failure(error):
            .fail(.sendFailed(String(describing: error)))
        case let .success(command):
            .future { () async -> Result<PTPIPOperationResult, TCPError> in
                await withCheckedContinuation { finished in
                    device.camera.requestSendPTPCommand(
                        Data(command),
                        outData: operation.dataOut.isEmpty ? nil : Data(operation.dataOut)
                    ) { dataIn, response, error in
                        finished.resume(returning: result(dataIn: Array(dataIn), response: Array(response), error: error))
                    }
                }
            }
        }
    }

    /// ImageCaptureCore answers an operation the camera doesn't know with no response at all and no
    /// error: that reads as the camera's own `OperationNotSupported`, so the session goes on.
    static func result(dataIn: [UInt8], response: [UInt8], error: (any Error)?) -> Result<PTPIPOperationResult, TCPError> {
        switch (error, PTPUSBContainer.response.run(response)) {
        case (.none, _) where response.isEmpty:
            .success(PTPIPOperationResult(response: PTPIPOperationResponse(code: .operationNotSupported, transactionID: 0)))
        case let (.some(error), _):
            .failure(.connectionLost(error.localizedDescription))
        case let (.none, .failure(decoding)):
            .failure(.connectionLost("Unreadable PTP response: \(decoding)"))
        case let (.none, .success(answer)):
            .success(PTPIPOperationResult(response: answer, data: PTPUSBContainer.payload(dataIn)))
        }
    }
}

/// The camera, carried into the link's `@Sendable` closures.
///
/// `@unchecked Sendable`: `ICCameraDevice` isn't marked `Sendable`, but ImageCaptureCore serializes the
/// requests sent to it on its own queue, and the link only sends requests and sets the event handler.
final class CameraDevice: @unchecked Sendable {
    let camera: ICCameraDevice

    init(_ camera: ICCameraDevice) {
        self.camera = camera
    }
}

extension UUID {
    static let zero: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}
#endif
