// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import PTPIP
import Testing

let client = PTPIPIdentity(guid: PTPIPCodec.uuid(Array(0...15)), name: "PhotoCulling")
let camera = PTPIPIdentity(guid: PTPIPCodec.uuid(Array(0xF0...0xFF)), name: "ILCE-7M4")
let peer = PTPIPPeer(connectionNumber: 7, identity: camera, protocolVersion: PTPIPPacket.protocolVersion)

func wire(_ packets: PTPIPPacket...) -> [UInt8] {
    packets.compactMap { try? PTPIPCodec.encoder.run($0).get() }.flatMap(\.self)
}

/// Runs inputs through the machine from a fresh state, keeping every command.
func step(_ inputs: [PTPIPSessionInput], from state: PTPIPSessionState = PTPIPSessionState(identity: client))
-> (commands: [PTPIPSessionCommand], state: PTPIPSessionState) {
    inputs.reduce((commands: [PTPIPSessionCommand](), state: state)) { fold, input in
        let (commands, next) = PTPIPSessionMachine.step(input).runStateful(fold.state)
        return (fold.commands + commands, next)
    }
}

let handshake: [PTPIPSessionInput] = [
    .start,
    .received(.command, wire(.initCommandAck(connectionNumber: 7, camera, protocolVersion: PTPIPPacket.protocolVersion))),
    .received(.event, wire(.initEventAck)),
]

let openState = step(handshake).state

func fromDevice(_ code: PTPIPOperationCode, id: UInt32) -> PTPIPOperationRequest {
    PTPIPOperationRequest(dataPhase: .noneOrFromDevice, code: code, transactionID: id)
}

@Suite struct PTPIPSessionMachineTests {
    @Test func saysHelloOnTheCommandChannelThenOpensTheEventChannelWithTheAckedNumber() {
        let result = step(handshake)
        #expect(result.commands == [
            .send(.command, wire(.initCommandRequest(client, protocolVersion: PTPIPPacket.protocolVersion))),
            .send(.event, wire(.initEventRequest(connectionNumber: 7))),
            .emit(.opened(peer)),
        ])
        #expect(result.state.phase == .open(peer))
    }

    @Test func holdsOperationsUntilOpenThenRunsOpenSessionAsTransactionZero() {
        let open = PTPIPOperation(code: .openSession, parameters: [1])
        let result = step([.start, .operation(open)] + handshake.dropFirst())
        #expect(result.commands.last == .send(.command, wire(.operationRequest(PTPIPOperationRequest(
            dataPhase: .noneOrFromDevice, code: .openSession, transactionID: 0, parameters: [1]
        )))))
        #expect(result.state.nextTransactionID == 1)
    }

    @Test func runsOneOperationAtATimeAndGathersItsDataPhase() {
        let info = PTPIPOperation(code: .getDeviceInfo)
        let storage = PTPIPOperation(code: .getStorageIDs)
        let response = PTPIPOperationResponse(code: .ok, transactionID: 1)
        let result = step(
            [
                .operation(info),
                .operation(storage),
                .received(.command, wire(.startData(transactionID: 1, totalLength: 4), .data(transactionID: 1, payload: [1, 2]))),
                .received(.command, wire(.endData(transactionID: 1, payload: [3, 4]), .operationResponse(response))),
            ],
            from: openState
        )
        #expect(result.commands == [
            .send(.command, wire(.operationRequest(fromDevice(.getDeviceInfo, id: 1)))),
            .emit(.completed(info, PTPIPOperationResult(response: response, data: [1, 2, 3, 4]))),
            .send(.command, wire(.operationRequest(fromDevice(.getStorageIDs, id: 2)))),
        ])
    }

    @Test func sendsDataToTheDeviceAfterTheRequest() {
        let set = PTPIPOperation(code: .setDevicePropValue, parameters: [0xD21B], dataOut: [2, 0])
        #expect(step([.operation(set)], from: openState).commands == [
            .send(.command, wire(.operationRequest(PTPIPOperationRequest(
                dataPhase: .toDevice, code: .setDevicePropValue, transactionID: 1, parameters: [0xD21B]
            )))),
            .send(.command, wire(.startData(transactionID: 1, totalLength: 2))),
            .send(.command, wire(.endData(transactionID: 1, payload: [2, 0]))),
        ])
    }

    @Test func reportsEventsAndAnswersProbes() {
        let added = PTPIPEvent(code: .objectAdded, transactionID: 0, parameters: [0xFFFF_C001])
        #expect(step([.received(.event, wire(.event(added), .probeRequest))], from: openState).commands == [
            .emit(.event(added)),
            .send(.event, wire(.probeResponse)),
        ])
    }

    @Test func failsWhenTheDeviceRefusesTheSession() {
        #expect(step([.start, .received(.command, wire(.initFail(reason: 1)))]).commands.last == .fail(.initFailed(reason: 1)))
    }

    @Test func failsOnAResponseToAnotherTransaction() {
        let stray = PTPIPPacket.operationResponse(PTPIPOperationResponse(code: .ok, transactionID: 9))
        #expect(step([.operation(PTPIPOperation(code: .getDeviceInfo)), .received(.command, wire(stray))], from: openState).commands.last
            == .fail(.unexpected(.command, stray)))
    }

    @Test func rejectsAnOperationItCannotWriteAndRunsTheNext() {
        let bad = PTPIPOperation(code: .getObject, parameters: [1, 2, 3, 4, 5, 6])
        let commands = step([.operation(bad), .operation(PTPIPOperation(code: .getDeviceInfo))], from: openState).commands
        #expect(commands.first == .emit(.rejected(bad, .tooManyParameters(6))))
        #expect(commands.count == 2)
    }

    @Test func finishesOnceTheLastOperationIsDone() {
        let response = PTPIPOperationResponse(code: .ok, transactionID: 1)
        let commands = step(
            [.operation(PTPIPOperation(code: .closeSession)), .operationsFinished, .received(.command, wire(.operationResponse(response)))],
            from: openState
        ).commands
        #expect(commands.last == .finish)
        #expect(commands.filter { $0 == .finish }.count == 1)
    }

    @Test func aChannelClosingMidOperationIsAnError() {
        #expect(step([.operation(PTPIPOperation(code: .getDeviceInfo)), .closed(.command)], from: openState).commands.last
            == .fail(.closedDuringOperation(.command)))
        #expect(step([.closed(.event)], from: openState).commands == [.finish])
        #expect(step([.start, .closed(.command)]).commands.last == .fail(.closedBeforeOpen(.command)))
    }

    @Test func waitsForTheHandshakeBeforeFinishingWithNoOperations() {
        let early = step([.start, .operationsFinished])
        #expect(!early.commands.contains(.finish))
        #expect(step(Array(handshake.dropFirst()), from: early.state).commands.last == .finish)
    }
}
