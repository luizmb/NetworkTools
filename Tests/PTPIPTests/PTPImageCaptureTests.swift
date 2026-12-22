// SPDX-License-Identifier: Apache-2.0

#if canImport(ImageCaptureCore)
import Foundation
@testable import PTPIP
import ReactiveConcurrency
import TCP
import Testing

@Suite struct PTPImageCaptureTests {
    @Test func anEmptyResponseIsTheCamerasOperationNotSupported() {
        let result = PTPImageCapture.result(dataIn: [], response: [], error: nil)
        #expect(result.map(\.response.code) == .success(.operationNotSupported))
        #expect(result.map(\.data) == .success([]))
    }

    @Test func aResponseContainerKeepsItsCodeAndTheDataIn() {
        let response: [UInt8] = [0x0C, 0, 0, 0, 3, 0, 0x01, 0x20, 2, 0, 0, 0]
        let result = PTPImageCapture.result(dataIn: [1, 2, 3], response: response, error: nil)
        #expect(result.map(\.response.code) == .success(.ok))
        #expect(result.map(\.data) == .success([1, 2, 3]))
    }

    @Test func aCameraIsKnownByItsUUIDThenItsName() {
        #expect(PTPImageCaptureCamera.id(uuid: "A1B2", name: "ILCE-7RM5") == "A1B2")
        #expect(PTPImageCaptureCamera.id(uuid: nil, name: "ILCE-7RM5") == "ILCE-7RM5")
        #expect(PTPImageCaptureCamera.id(uuid: nil, name: nil) == "Camera")
    }

    @Test func anEndIsToldToAListenerThatCameLate() {
        let ending = SessionEnding()
        let told = Told()
        ending.end(.connectionLost("unplugged"))
        ending.onEnd(told.record)
        #expect(told.reasons == [.connectionLost("unplugged")])
    }

    @Test func onlyTheFirstEndIsTold() {
        let ending = SessionEnding()
        let told = Told()
        ending.onEnd(told.record)
        ending.end(.connectionLost("closed"))
        ending.end(.connectionLost("unplugged"))
        #expect(told.reasons == [.connectionLost("closed")])
    }

    @Test func aListenerThatStoppedIsNotTold() {
        let ending = SessionEnding()
        let told = Told()
        ending.onEnd(told.record)
        ending.stopListening()
        ending.end(.connectionLost("unplugged"))
        #expect(told.reasons.isEmpty)
    }

    /// What `imageCapture(opening:)` relies on: events that fail end the driver's session, even with
    /// commands still open, and the link is closed.
    @Test(.timeLimit(.minutes(1))) func failingEventsEndTheDriverSessionAndCloseTheLink() async {
        let closed = Told()
        let link = PTPLink(
            peer: PTPIPPeer(connectionNumber: 0, identity: PTPIPIdentity(guid: UUID(), name: "Camera"), protocolVersion: 0),
            run: { _, transactionID in
                .just(PTPIPOperationResult(response: PTPIPOperationResponse(code: .ok, transactionID: transactionID)))
            },
            events: Publisher<PTPIPEvent, TCPError> { (continuation: Publisher<PTPIPEvent, TCPError>.Continuation) async throws(TCPError) in
                try? await Task.sleep(for: .milliseconds(50))
                continuation.fail(.connectionLost("The camera was disconnected"))
            },
            close: { .just(()).handleEvents(receiveOutput: { closed.record(.connectionLost("closed")) }) }
        )
        let commands = Publisher<PTPIPOperation, Never> { continuation in await continuation.suspendUntilCancelled() }
        let ended = await PTPIPDriver.operations.session(over: link, commands: commands).materialize().collect().firstResult()
        guard case let .success(events)? = ended else {
            Issue.record("The session never finished")
            return
        }
        #expect(events.last == .failure(.connection(.event, .connectionLost("The camera was disconnected"))))
        #expect(closed.reasons == [.connectionLost("closed")])
    }
}

/// Collects what it's told, from any thread.
final class Told: @unchecked Sendable {
    private let lock = NSLock()
    private var told: [TCPError] = []

    var reasons: [TCPError] {
        lock.withLock { told }
    }

    @Sendable func record(_ reason: TCPError) {
        lock.withLock { told.append(reason) }
    }
}
#endif
