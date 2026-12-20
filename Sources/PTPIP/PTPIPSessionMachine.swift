// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import TCP

/// One of a session's two TCP connections (CIPA DC-005 §2.2).
public enum PTPIPChannel: Sendable, Hashable {
    /// Operations, their data and their responses.
    case command
    /// Events from the device, and keep-alive probes.
    case event
}

/// A PTP operation to run: a code, its parameters, and any data to send to the device.
@Lenses(init: .public)
public struct PTPIPOperation: Sendable, Hashable {
    public var code: PTPIPOperationCode
    /// At most five.
    public var parameters: [UInt32] = []
    /// Data to send to the device (for `SetDevicePropValue`, `SendObject`…); empty for none.
    public var dataOut: [UInt8] = []
}

/// A finished operation: the device's response, and the data it sent, if any.
@Lenses(init: .public)
public struct PTPIPOperationResult: Sendable, Hashable {
    public var response: PTPIPOperationResponse
    /// The data phase from the device; empty when there was none.
    public var data: [UInt8] = []
}

/// The device a session reached, from its `InitCommandAck`.
@Lenses(init: .public)
public struct PTPIPPeer: Sendable, Hashable {
    public var connectionNumber: UInt32
    public var identity: PTPIPIdentity
    public var protocolVersion: UInt32
}

/// What a session reports.
@Prisms([.prisms])
public enum PTPIPSessionEvent: Sendable, Hashable {
    /// Both channels are open; operations run from here.
    case opened(PTPIPPeer)
    /// An operation finished. A response code other than OK still arrives here: it's the device's answer.
    case completed(PTPIPOperation, PTPIPOperationResult)
    /// An event from the device.
    case event(PTPIPEvent)
    /// An operation that couldn't be written, such as one with six parameters. Nothing was sent.
    case rejected(PTPIPOperation, PTPIPEncodingError)
}

/// Why a session ended early.
@Prisms([.prisms])
public enum PTPIPError: Error, Sendable, Hashable {
    /// A TCP connection failed.
    case connection(PTPIPChannel, TCPError)
    /// The device sent bytes that aren't PTP/IP.
    case decoding(PTPIPChannel, PTPIPDecodingError)
    /// The device refused the session (`InitFail`), with its reason code.
    case initFailed(reason: UInt32)
    /// The device sent a packet that doesn't fit where the session is.
    case unexpected(PTPIPChannel, PTPIPPacket)
    /// The device closed a channel before the handshake finished.
    case closedBeforeOpen(PTPIPChannel)
    /// The device closed a channel while an operation was running.
    case closedDuringOperation(PTPIPChannel)
    /// A packet this library writes couldn't be encoded.
    case encoding(PTPIPEncodingError)
}

/// What the runtime feeds the state machine.
public enum PTPIPSessionInput: Sendable, Hashable {
    /// Both TCP connections are open: say hello.
    case start
    /// The caller queued an operation.
    case operation(PTPIPOperation)
    /// The caller has no more operations; the session ends once they've run.
    case operationsFinished
    /// Bytes arrived on a channel.
    case received(PTPIPChannel, [UInt8])
    /// A channel closed.
    case closed(PTPIPChannel)
    /// A channel failed.
    case failed(PTPIPChannel, TCPError)
}

/// What the state machine asks the runtime to do.
public enum PTPIPSessionCommand: Sendable, Hashable {
    case send(PTPIPChannel, [UInt8])
    case emit(PTPIPSessionEvent)
    case fail(PTPIPError)
    /// Close both channels and complete.
    case finish
}

/// Where the handshake is (CIPA DC-005 §2.4).
public enum PTPIPSessionPhase: Sendable, Hashable {
    case connecting
    case awaitingCommandAck
    case awaitingEventAck(PTPIPPeer)
    case open(PTPIPPeer)
}

/// The operation on the wire, and the data it has received so far.
@Lenses(init: .public)
public struct PTPIPTransaction: Sendable, Hashable {
    public var operation: PTPIPOperation
    public var transactionID: UInt32
    public var data: [UInt8] = []
}

/// Everything a session remembers. A value: the runtime threads it through ``PTPIPSessionMachine/step(_:)``.
@Lenses(init: .public)
public struct PTPIPSessionState: Sendable, Hashable {
    /// Who this side says it is.
    public var identity: PTPIPIdentity
    public var phase: PTPIPSessionPhase = .connecting
    /// The next transaction ID. `OpenSession` always uses 0 and resets this to 1 (ISO 15740 §9.3.1).
    public var nextTransactionID: UInt32 = 1
    /// Operations waiting their turn: PTP runs one at a time.
    public var queue: [PTPIPOperation] = []
    public var inFlight: PTPIPTransaction?
    public var commandBuffer: [UInt8] = []
    public var eventBuffer: [UInt8] = []
    public var operationsFinished = false
}

/// PTP/IP's session as a pure state machine: no sockets, no clock. Each input becomes commands for the
/// runtime; every decision (handshake, transaction numbering, data phases, the queue) is made here.
public enum PTPIPSessionMachine {
    public typealias Step = Stateful<PTPIPSessionState, [PTPIPSessionCommand]>

    /// One step.
    /// - Parameter input: What happened.
    /// - Returns: The commands for the runtime, threading the state.
    public static func step(_ input: PTPIPSessionInput) -> Step {
        switch input {
        case .start: start
        case let .operation(operation): enqueue(operation)
        case .operationsFinished: finishOperations
        case let .received(channel, bytes): receive(bytes, on: channel)
        case let .closed(channel): closed(channel)
        case let .failed(channel, error): Step { _ in [.fail(.connection(channel, error))] }
        }
    }

    static let start = Step { state in
        state.phase = .awaitingCommandAck
        return send(.initCommandRequest(state.identity, protocolVersion: PTPIPPacket.protocolVersion), on: .command)
    }

    static func enqueue(_ operation: PTPIPOperation) -> Step {
        Step { state in
            state.queue.append(operation)
            return dispatch().runInPlace(&state)
        }
    }

    static let finishOperations = Step { state in
        state.operationsFinished = true
        return finishIfIdle(state)
    }

    static func closed(_ channel: PTPIPChannel) -> Step {
        Step { state in
            guard case .open = state.phase else { return [.fail(.closedBeforeOpen(channel))] }
            return state.inFlight == nil && state.queue.isEmpty ? [.finish] : [.fail(.closedDuringOperation(channel))]
        }
    }

    static func receive(_ bytes: [UInt8], on channel: PTPIPChannel) -> Step {
        Step { state in
            let buffer = channel == .command ? \PTPIPSessionState.commandBuffer : \PTPIPSessionState.eventBuffer
            let (framed, rest) = PTPIPCodec.frames(bytes).run(state[keyPath: buffer])
            state[keyPath: buffer] = rest
            switch framed {
            case let .failure(error):
                return [.fail(.decoding(channel, error))]
            case let .success(packets):
                return packets.reduce([PTPIPSessionCommand]()) { commands, packet in
                    commands.contains(where: \.isTerminal) ? commands : commands + deliver(packet, on: channel).runInPlace(&state)
                }
            }
        }
    }

    static func deliver(_ packet: PTPIPPacket, on channel: PTPIPChannel) -> Step {
        Step { state in
            switch (channel, state.phase, packet) {
            case let (_, _, .initFail(reason)):
                return [.fail(.initFailed(reason: reason))]
            case let (.command, .awaitingCommandAck, .initCommandAck(number, identity, version)):
                state.phase = .awaitingEventAck(PTPIPPeer(connectionNumber: number, identity: identity, protocolVersion: version))
                return send(.initEventRequest(connectionNumber: number), on: .event)
            case let (.event, .awaitingEventAck(peer), .initEventAck):
                state.phase = .open(peer)
                return [.emit(.opened(peer))] + dispatch().runInPlace(&state)
            case (.event, .open, .probeRequest):
                return send(.probeResponse, on: .event)
            case let (.event, .open, .event(event)):
                return [.emit(.event(event))]
            case (.command, .open, .startData),
                 (.command, .open, .cancel):
                return []
            case let (.command, .open, .data(id, payload)),
                 let (.command, .open, .endData(id, payload)):
                guard let transaction = state.inFlight, transaction.transactionID == id else {
                    return [.fail(.unexpected(channel, packet))]
                }
                state.inFlight = transaction.with(data: transaction.data + payload)
                return []
            case let (.command, .open, .operationResponse(response)):
                guard let transaction = state.inFlight, transaction.transactionID == response.transactionID else {
                    return [.fail(.unexpected(channel, packet))]
                }
                state.inFlight = nil
                let result = PTPIPOperationResult(response: response, data: transaction.data)
                return [.emit(.completed(transaction.operation, result))] + dispatch().runInPlace(&state)
            default:
                return [.fail(.unexpected(channel, packet))]
            }
        }
    }

    /// Sends the next queued operation, if the session is open and idle.
    static func dispatch() -> Step {
        Step { state in
            guard case .open = state.phase, state.inFlight == nil, let operation = state.queue.first else { return finishIfIdle(state) }
            state.queue.removeFirst()
            let id = operation.code == .openSession ? 0 : state.nextTransactionID
            state.nextTransactionID = id &+ 1
            switch encode(operation, transactionID: id) {
            case let .failure(error):
                return [.emit(.rejected(operation, error))] + dispatch().runInPlace(&state)
            case let .success(bytes):
                state.inFlight = PTPIPTransaction(operation: operation, transactionID: id)
                return bytes.map { .send(.command, $0) }
            }
        }
    }

    /// Finishes when the session is open, the caller is done, and nothing is left to run.
    static func finishIfIdle(_ state: PTPIPSessionState) -> [PTPIPSessionCommand] {
        guard case .open = state.phase else { return [] }
        return state.operationsFinished && state.inFlight == nil && state.queue.isEmpty ? [.finish] : []
    }

    /// The request, then for data to the device its `StartData` and `EndData`.
    static func encode(_ operation: PTPIPOperation, transactionID: UInt32) -> Result<[[UInt8]], PTPIPEncodingError> {
        let data = operation.dataOut
        let request = PTPIPOperationRequest(
            dataPhase: data.isEmpty ? .noneOrFromDevice : .toDevice,
            code: operation.code,
            transactionID: transactionID,
            parameters: operation.parameters
        )
        let dataPhase: [PTPIPPacket] = data.isEmpty ? [] : [
            .startData(transactionID: transactionID, totalLength: UInt64(data.count)),
            .endData(transactionID: transactionID, payload: data),
        ]
        return ([.operationRequest(request)] + dataPhase).traverse(PTPIPCodec.encoder.run)
    }

    static func send(_ packet: PTPIPPacket, on channel: PTPIPChannel) -> [PTPIPSessionCommand] {
        switch PTPIPCodec.encoder.run(packet) {
        case let .success(bytes): [.send(channel, bytes)]
        case let .failure(error): [.fail(.encoding(error))]
        }
    }
}

extension PTPIPSessionCommand {
    var isTerminal: Bool {
        switch self {
        case .fail,
             .finish: true
        case .send,
             .emit: false
        }
    }
}

extension PTPIPTransaction {
    func with(data: [UInt8]) -> PTPIPTransaction {
        PTPIPTransaction(operation: operation, transactionID: transactionID, data: data)
    }
}
