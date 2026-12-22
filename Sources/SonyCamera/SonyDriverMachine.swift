// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import PTPIP

/// The Sony driver's decisions: a pure step over ``SonyDriverState``.
public enum SonyDriverMachine {
    public typealias Outputs = [PTPIPDriverOutput<SonyEvent>]
    public typealias Step = Stateful<SonyDriverState, Outputs>

    public static func step(_ input: PTPIPDriverInput<SonyCommand>) -> Step {
        Step { state in
            switch input {
            case let .command(command) where state.open: perform(command).runInPlace(&state)
            case let .command(command): wait(command, &state)
            case .commandsFinished: finishCommands(&state)
            case let .session(.opened(peer)): opened(peer, &state)
            case let .session(.completed(operation, result)): answer(operation, result, &state)
            case let .session(.rejected(_, error)): rejected(error, &state)
            case let .session(.event(event)): deviceEvent(event, &state)
            }
        }
    }

    static func wait(_ command: SonyCommand, _ state: inout SonyDriverState) -> Outputs {
        state.waiting.append(command)
        return []
    }

    static func finishCommands(_ state: inout SonyDriverState) -> Outputs {
        state.commandsFinished = true
        return closeIfIdle(&state)
    }

    static func opened(_ peer: PTPIPPeer, _ state: inout SonyDriverState) -> Outputs {
        [.emit(.connected(peer))] + queue(SonyOperations.openSession, as: .openSession, &state)
    }

    /// Queues the operations for a command, remembering why.
    static func perform(_ command: SonyCommand) -> Step {
        Step { state in
            switch command {
            case .startLiveView:
                state.liveView = true
                return [.emit(.liveViewStarted)]
            case .stopLiveView:
                state.liveView = false
                return [.emit(.liveViewStopped)] + closeIfIdle(&state)
            case .liveViewFrame:
                guard state.liveView, !state.framePending else { return [] }
                state.framePending = true
                return queue(SonyOperations.liveViewFrame, as: .command(command), &state)
            case .capture,
                 .captureAndDownload:
                let download = command == .captureAndDownload
                state.awaitingCaptures += download ? 1 : 0
                let last = SonyOperations.shutter.count - 1
                return SonyOperations.shutter.enumerated().flatMap { index, operation in
                    queue(operation, as: .shutterStep(last: index == last, download: download), &state)
                }
            default:
                return operation(for: command).map { queue($0, as: .command(command), &state) } ?? []
            }
        }
    }

    static func operation(for command: SonyCommand) -> PTPIPOperation? {
        switch command {
        case .deviceInfo: SonyOperations.deviceInfo
        case .storages: SonyOperations.storageIDs
        case let .objects(storage): SonyOperations.objectHandles(storage: storage)
        case let .objectInfo(handle): SonyOperations.objectInfo(handle)
        case let .download(handle): SonyOperations.object(handle)
        case let .thumbnail(handle): SonyOperations.thumbnail(handle)
        case let .setProperty(property, value): SonyOperations.set(property, to: value)
        case let .run(operation): operation
        case .capture,
             .captureAndDownload,
             .startLiveView,
             .stopLiveView,
             .liveViewFrame: nil
        }
    }

    static func queue(_ operation: PTPIPOperation, as request: SonyRequest, _ state: inout SonyDriverState) -> Outputs {
        state.requests.append(request)
        return [.run(operation)]
    }

    /// Reads an operation's result in the light of why it was queued.
    static func answer(_ operation: PTPIPOperation, _ result: PTPIPOperationResult, _ state: inout SonyDriverState) -> Outputs {
        guard let request = state.requests.first else { return [] }
        state.requests.removeFirst()
        let reply = SonyReply(operation: operation, result: result)
        switch request {
        case .openSession: return openedSession(reply, &state)
        case let .handshake(last): return handshake(reply, last: last, &state)
        case .closeSession: return [.finish]
        case let .shutterStep(last, download): return shutterStep(reply, last: last, download: download, &state)
        case let .capturedInfo(handle): return capturedInfo(reply, handle: handle, &state)
        case let .capturedObject(handle, info):
            let event = reply.whenOK(.captureDownloaded(handle: handle, info: info, data: result.data)).event(for: .captureAndDownload)
            return [.emit(event)] + closeIfIdle(&state)
        case let .command(command):
            track(command, ok: reply.ok, &state)
            return [.emit(reply.event(for: command).event(for: command))] + closeIfIdle(&state)
        }
    }

    static func openedSession(_ reply: SonyReply, _ state: inout SonyDriverState) -> Outputs {
        // A camera that kept the last session open says so; the session is open either way.
        guard reply.ok || reply.result.response.code == .sessionAlreadyOpen else {
            return [.emit(.failed(.run(reply.operation), reply.failure)), .finish]
        }
        let last = SonyOperations.handshake.count - 1
        return SonyOperations.handshake.enumerated().flatMap { index, operation in
            queue(operation, as: .handshake(last: index == last), &state)
        }
    }

    /// PC Remote opens once the handshake's last step answers; then the commands that waited run.
    static func handshake(_ reply: SonyReply, last: Bool, _ state: inout SonyDriverState) -> Outputs {
        guard reply.ok else {
            state.requests.removeAll { if case .handshake = $0 { true } else { false } }
            return [.emit(.failed(.run(reply.operation), reply.failure)), .finish]
        }
        guard last else { return [] }
        state.open = true
        let waiting = state.waiting
        state.waiting = []
        return waiting.flatMap { perform($0).runInPlace(&state) } + closeIfIdle(&state)
    }

    static func shutterStep(_ reply: SonyReply, last: Bool, download: Bool, _ state: inout SonyDriverState) -> Outputs {
        guard reply.ok else {
            state.awaitingCaptures -= download && last ? 1 : 0
            return [.emit(.failed(download ? .captureAndDownload : .capture, reply.failure))] + closeIfIdle(&state)
        }
        return last && !download ? [.emit(.captured)] : []
    }

    static func capturedInfo(_ reply: SonyReply, handle: UInt32, _ state: inout SonyDriverState) -> Outputs {
        switch reply.decoded(by: PTPIPCodec.objectInfoDecoder) {
        case let .success(info) where info.objectFormat == .arw:
            state.awaitingCaptures -= 1
            return queue(SonyOperations.object(handle), as: .capturedObject(handle: handle, info: info), &state)
        case let .success(info):
            return [.emit(.objectAdded(handle: handle, info: info))]
        case let .failure(error):
            state.awaitingCaptures -= 1
            return [.emit(.failed(.captureAndDownload, error))] + closeIfIdle(&state)
        }
    }

    /// What live view's state learns from a command's answer.
    static func track(_ command: SonyCommand, ok: Bool, _ state: inout SonyDriverState) {
        switch command {
        case .liveViewFrame: state.framePending = false
        default: break
        }
    }

    static func rejected(_ error: PTPIPEncodingError, _ state: inout SonyDriverState) -> Outputs {
        guard let request = state.requests.first else { return [] }
        state.requests.removeFirst()
        guard case let .command(command) = request else { return closeIfIdle(&state) }
        track(command, ok: false, &state)
        return [.emit(.failed(command, .rejected(error)))] + closeIfIdle(&state)
    }

    static func deviceEvent(_ event: PTPIPEvent, _ state: inout SonyDriverState) -> Outputs {
        guard [PTPIPEventCode.objectAdded, SonyEventCode.objectAdded].contains(event.code), let handle = event.parameters.first else {
            return [.emit(.deviceEvent(event))]
        }
        guard state.awaitingCaptures > state.requests.count(where: \.isCapturedInfo) else {
            return [.emit(.objectAdded(handle: handle, info: nil))]
        }
        return queue(SonyOperations.objectInfo(handle), as: .capturedInfo(handle: handle), &state)
    }

    /// Stops live view and closes the session once the caller is done and nothing is pending.
    static func closeIfIdle(_ state: inout SonyDriverState) -> Outputs {
        guard state.open, state.commandsFinished, !state.closing, state.requests.isEmpty, state.awaitingCaptures == 0 else { return [] }
        state.closing = true
        state.liveView = false
        return queue(SonyOperations.closeSession, as: .closeSession, &state)
    }
}

/// An operation's answer, read in the terms of a command.
struct SonyReply {
    let operation: PTPIPOperation
    let result: PTPIPOperationResult

    var ok: Bool { result.response.code.isSuccess }
    var failure: SonyCameraError { .response(operation.code, result.response.code) }

    func whenOK(_ event: SonyEvent) -> Result<SonyEvent, SonyCameraError> {
        ok ? .success(event) : .failure(failure)
    }

    func decoded<A>(by decoder: Convert<[UInt8], A, PTPIPDecodingError>) -> Result<A, SonyCameraError> {
        ok ? decoder.run(result.data).mapError(SonyCameraError.decoding) : .failure(failure)
    }

    /// What a command's answer means.
    func event(for command: SonyCommand) -> Result<SonyEvent, SonyCameraError> {
        switch command {
        case .deviceInfo: decoded(by: PTPIPCodec.deviceInfoDecoder).map(SonyEvent.deviceInfo)
        case .storages: decoded(by: PTPIPCodec.uint32ArrayDecoder).map(SonyEvent.storages)
        case let .objects(storage): decoded(by: PTPIPCodec.uint32ArrayDecoder).map { .objects(storage: storage, handles: $0) }
        case let .objectInfo(handle): decoded(by: PTPIPCodec.objectInfoDecoder).map { .objectInfo(handle: handle, $0) }
        case .liveViewFrame: (ok ? SonyCodec.liveViewJPEG.run(result.data) : .failure(failure)).map { .liveViewFrame(jpeg: $0) }
        default: plainEvent(for: command)
        }
    }

    func plainEvent(for command: SonyCommand) -> Result<SonyEvent, SonyCameraError> {
        switch command {
        case let .download(handle): whenOK(.downloaded(handle: handle, data: result.data))
        case let .thumbnail(handle): whenOK(.thumbnail(handle: handle, jpeg: result.data))
        case let .setProperty(property, _): whenOK(.propertySet(property))
        case .run: .success(.completed(operation, result))
        default: whenOK(.captured)
        }
    }
}

extension Result where Success == SonyEvent, Failure == SonyCameraError {
    /// The event, or the command's failure as an event.
    func event(for command: SonyCommand) -> SonyEvent {
        switch self {
        case let .success(event): event
        case let .failure(error): .failed(command, error)
        }
    }
}

extension SonyRequest {
    var isCapturedInfo: Bool {
        if case .capturedInfo = self { true } else { false }
    }
}
