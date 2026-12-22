// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import PTPIP
import ReactiveConcurrency
import TCP
import Testing

private let device = PTPIPPeer(
    connectionNumber: 0,
    identity: PTPIPIdentity(guid: PTPIPCodec.uuid(Array(repeating: 0, count: 16)), name: "Camera"),
    protocolVersion: 0
)
private let deviceInfo = PTPIPOperation(code: .getDeviceInfo)
private let storageIDs = PTPIPOperation(code: .getStorageIDs)

private func answer(_ transactionID: UInt32, data: [UInt8] = []) -> PTPIPOperationResult {
    PTPIPOperationResult(response: PTPIPOperationResponse(code: .ok, transactionID: transactionID), data: data)
}

private func step(
    _ inputs: [PTPLinkInput<PTPIPOperation>],
    from state: PTPLinkDriven<Void> = PTPLinkDriven(driver: ())
) -> (commands: [PTPLinkCommand<PTPIPSessionEvent>], state: PTPLinkDriven<Void>) {
    inputs.reduce((commands: [PTPLinkCommand<PTPIPSessionEvent>](), state: state)) { fold, input in
        let (commands, next) = PTPLinkMachine.step(PTPIPDriver.operations, peer: device, input).run(fold.state)
        return (fold.commands + commands, next)
    }
}

private func runs(_ commands: [PTPLinkCommand<PTPIPSessionEvent>]) -> [UInt32] {
    commands.compactMap { if case let .run(_, transactionID) = $0 { transactionID } else { nil } }
}

private func emitted(_ commands: [PTPLinkCommand<PTPIPSessionEvent>]) -> [PTPIPSessionEvent] {
    commands.compactMap { if case let .emit(event) = $0 { event } else { nil } }
}

private func finished(_ commands: [PTPLinkCommand<PTPIPSessionEvent>]) -> Bool {
    commands.contains { if case .finish = $0 { true } else { false } }
}

@Suite struct PTPUSBContainerTests {
    @Test func writesACommandContainerAsTheUSBClassShowsIt() {
        #expect(PTPUSBContainer.command(deviceInfo, transactionID: 1) == .success(hex("0c000000 0100 0110 01000000")))
        #expect(
            PTPUSBContainer.command(PTPIPOperation(code: .openSession, parameters: [1]), transactionID: 2)
                == .success(hex("10000000 0100 0210 02000000 01000000"))
        )
    }

    @Test func refusesMoreThanFiveParameters() {
        #expect(
            PTPUSBContainer.command(PTPIPOperation(code: .getObject, parameters: [1, 2, 3, 4, 5, 6]), transactionID: 1)
                == .failure(.tooManyParameters(6))
        )
    }

    @Test func readsResponsesAndEvents() {
        #expect(
            PTPUSBContainer.response.run(hex("10000000 0300 0120 05000000 01000000"))
                == .success(PTPIPOperationResponse(code: .ok, transactionID: 5, parameters: [1]))
        )
        #expect(
            PTPUSBContainer.event.run(hex("10000000 0400 0240 00000000 34120000"))
                == .success(PTPIPEvent(code: PTPIPEventCode(rawValue: 0x4002), transactionID: 0, parameters: [0x1234]))
        )
    }

    @Test func unwrapsAWholeDataContainerOnly() {
        #expect(PTPUSBContainer.payload(hex("0e000000 0200 0110 01000000 abcd")) == [0xAB, 0xCD])
        #expect(PTPUSBContainer.payload([0xAB, 0xCD]) == [0xAB, 0xCD])
        #expect(PTPUSBContainer.payload(hex("ff000000 0200 0110 01000000 abcd")) == hex("ff000000 0200 0110 01000000 abcd"))
    }
}

@Suite struct PTPLinkMachineTests {
    @Test func opensWithThePeerAndRunsOneOperationAtATime() {
        let started = step([.start, .command(deviceInfo), .command(storageIDs)])
        #expect(emitted(started.commands) == [.opened(device)])
        #expect(runs(started.commands) == [1])

        let first = step([.completed(deviceInfo, answer(1))], from: started.state)
        #expect(emitted(first.commands) == [.completed(deviceInfo, answer(1))])
        #expect(runs(first.commands) == [2])
    }

    @Test func finishesOnceTheDriverIsDoneAndNothingWaits() {
        let busy = step([.start, .command(deviceInfo), .commandsFinished])
        #expect(!finished(busy.commands))
        let done = step([.completed(deviceInfo, answer(1))], from: busy.state)
        #expect(finished(done.commands))
        let late = PTPIPEvent(code: PTPIPEventCode(rawValue: 0x4002), transactionID: 0)
        #expect(step([.event(late)], from: done.state).commands.isEmpty)
    }

    @Test func aLinkFailureEndsTheSession() {
        let failed = step([.start, .command(deviceInfo), .failed(.command, .connectionLost("unplugged"))])
        let unplugged = PTPIPError.connection(.command, .connectionLost("unplugged"))
        #expect(failed.commands.contains { if case let .fail(error) = $0 { error == unplugged } else { false } })
        #expect(step([.command(storageIDs)], from: failed.state).commands.isEmpty)
    }

    @Test func eventsReachTheDriver() {
        let event = PTPIPEvent(code: PTPIPEventCode(rawValue: 0x4002), transactionID: 0, parameters: [7])
        #expect(emitted(step([.start, .event(event)]).commands) == [.opened(device), .event(event)])
    }
}

@Suite struct PTPLinkSessionTests {
    /// A device answering every operation with OK and its transaction ID as data, with no events.
    private let link = PTPLink(
        peer: device,
        run: { _, transactionID in .just(answer(transactionID, data: [UInt8(transactionID)])) },
        events: Publisher<PTPIPEvent, TCPError> { continuation in await continuation.suspendUntilCancelled() },
        close: { .just(()) }
    )

    @Test(.timeLimit(.minutes(1)))
    func runsTheDriverOverTheLink() async {
        let received = await PTPIPDriver.operations
            .session(over: link, commands: .sequence([deviceInfo, storageIDs]))
            .collect()
            .firstResult()
        #expect(received == .success([
            .opened(device),
            .completed(deviceInfo, answer(1, data: [1])),
            .completed(storageIDs, answer(2, data: [2])),
        ]))
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailedOperationFailsTheSession() async {
        let failing = PTPLink(
            peer: device,
            run: { _, _ in .fail(.connectionLost("unplugged")) },
            events: link.events,
            close: { .just(()) }
        )
        let received = await PTPIPDriver.operations.session(over: failing, commands: .just(deviceInfo)).collect().firstResult()
        #expect(received == .failure(.connection(.command, .connectionLost("unplugged"))))
    }
}
