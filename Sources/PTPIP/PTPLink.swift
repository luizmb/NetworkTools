// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import ReactiveConcurrency
import TCP

/// A PTP session over a transport that carries whole operations instead of bytes, such as USB
/// through ImageCaptureCore. A ``PTPIPDriver`` (``PTPIPDriver/sony`` among them) runs over it with
/// ``PTPIPDriver/session(over:commands:)`` as it runs over PTP/IP.
///
/// Failures use ``TCPError`` so they surface as the existing ``PTPIPError/connection(_:_:)``:
/// `.command` for an operation, `.event` for the event stream.
public struct PTPLink: Sendable {
    /// Who the driver is told it's talking to, in its ``PTPIPSessionEvent/opened(_:)`` event.
    public let peer: PTPIPPeer
    /// Runs one operation under a transaction ID: its command and data out, then its response and data in.
    /// The runtime runs one at a time.
    public let run: @Sendable (PTPIPOperation, UInt32) -> Publisher<PTPIPOperationResult, TCPError>
    /// The device's events, for as long as they're subscribed. Finishing means the device is gone.
    public let events: Publisher<PTPIPEvent, TCPError>
    /// Lets go of the device, once the session ends.
    public let close: @Sendable () -> Publisher<Void, Never>

    public init(
        peer: PTPIPPeer,
        run: @escaping @Sendable (PTPIPOperation, UInt32) -> Publisher<PTPIPOperationResult, TCPError>,
        events: Publisher<PTPIPEvent, TCPError>,
        close: @escaping @Sendable () -> Publisher<Void, Never>
    ) {
        self.peer = peer
        self.run = run
        self.events = events
        self.close = close
    }
}

/// What reaches a session over a ``PTPLink``.
public enum PTPLinkInput<Command: Sendable>: Sendable {
    case start
    case command(Command)
    case commandsFinished
    case completed(PTPIPOperation, PTPIPOperationResult)
    case event(PTPIPEvent)
    case failed(PTPIPChannel, TCPError)
    case eventsClosed
}

/// What a session over a ``PTPLink`` does next.
public enum PTPLinkCommand<Output: Sendable>: Sendable {
    case run(PTPIPOperation, transactionID: UInt32)
    case emit(Output)
    case fail(PTPIPError)
    case finish
}

/// A driver's state, and the link's: the operations waiting, the one running, and the next transaction ID.
public struct PTPLinkDriven<DriverState: Sendable>: Sendable {
    public var driver: DriverState
    public var waiting: [PTPIPOperation] = []
    public var running: PTPIPOperation?
    public var nextTransactionID: UInt32 = 1
    public var finishing = false
    public var ended = false

    public init(driver: DriverState) {
        self.driver = driver
    }
}

/// The session over a ``PTPLink`` as a pure machine: the driver's operations run one at a time, in
/// the order it asked for them; it hears every result and event; it finishes once it has asked to and
/// nothing is left to run.
public enum PTPLinkMachine {
    public static func step<State, Command, Output>(
        _ driver: PTPIPDriver<State, Command, Output>,
        peer: PTPIPPeer,
        _ input: PTPLinkInput<Command>
    ) -> Stateful<PTPLinkDriven<State>, [PTPLinkCommand<Output>]> {
        Stateful { state in
            guard !state.ended else { return [] }
            switch input {
            case .start:
                return drive(driver, .session(.opened(peer)), &state)
            case let .command(command):
                return drive(driver, .command(command), &state)
            case .commandsFinished:
                return drive(driver, .commandsFinished, &state)
            case let .completed(operation, result):
                state.running = nil
                return drive(driver, .session(.completed(operation, result)), &state)
            case let .event(event):
                return drive(driver, .session(.event(event)), &state)
            case let .failed(channel, error):
                state.ended = true
                return [.fail(.connection(channel, error))]
            case .eventsClosed:
                state.ended = true
                return [.fail(.closedDuringOperation(.event))]
            }
        }
    }

    static func drive<State, Command, Output>(
        _ driver: PTPIPDriver<State, Command, Output>,
        _ input: PTPIPDriverInput<Command>,
        _ state: inout PTPLinkDriven<State>
    ) -> [PTPLinkCommand<Output>] {
        let emitted = driver.step(input).runInPlace(&state.driver).compactMap { output -> PTPLinkCommand<Output>? in
            switch output {
            case let .run(operation):
                state.waiting.append(operation)
                return nil
            case let .emit(value):
                return .emit(value)
            case .finish:
                state.finishing = true
                return nil
            }
        }
        return emitted + next(&state)
    }

    /// The next operation, when none is running; the end, when the driver is done and nothing waits.
    static func next<State, Output>(_ state: inout PTPLinkDriven<State>) -> [PTPLinkCommand<Output>] {
        switch (state.running, state.waiting.first) {
        case let (.none, .some(operation)):
            state.waiting.removeFirst()
            state.running = operation
            let transactionID = state.nextTransactionID
            state.nextTransactionID = transactionID == UInt32.max ? 1 : transactionID + 1
            return [.run(operation, transactionID: transactionID)]
        case (.none, .none) where state.finishing:
            state.ended = true
            return [.finish]
        default:
            return []
        }
    }
}

public extension PTPIPDriver {
    /// Runs this driver over `link`, fed by `commands`. The session ends when the driver finishes (the
    /// link is then closed), when an operation or the event stream fails, or when the subscription is
    /// cancelled.
    func session(over link: PTPLink, commands: Publisher<Command, Never>) -> Publisher<Output, PTPIPError> {
        Publisher<Output, PTPIPError> { continuation async throws(PTPIPError) in
            let (mailbox, post) = AsyncStream<PTPLinkInput<Command>>.makeStream()
            post.yield(.start)
            let feeds = [
                commands
                    .map { PTPLinkInput<Command>.command($0) }
                    .append(.commandsFinished)
                    .sink(receiveCompletion: { _ in }, receiveValue: { post.yield($0) }),
                link.events
                    .map { PTPLinkInput<Command>.event($0) }
                    .append(.eventsClosed)
                    .tryCatch { Publisher<PTPLinkInput<Command>, Never>.just(.failed(.event, $0)) }
                    .sink(receiveCompletion: { _ in }, receiveValue: { post.yield($0) }),
            ]
            let ending = await withTaskCancellationHandler {
                await PTPLinkRuntime.drive(self, link: link, mailbox: mailbox, initial: PTPLinkDriven(driver: initial)) {
                    continuation.yield($0)
                }
            } onCancel: {
                post.finish()
            }
            feeds.forEach { $0.cancel() }
            _ = await link.close().firstResult()
            switch ending {
            case let .some(error): continuation.fail(error)
            case .none: continuation.finish()
            }
        }
    }
}

enum PTPLinkRuntime {
    /// Steps the machine for each input and performs what it says, until it finishes (`nil`), fails
    /// (the error), or the mailbox closes (`nil`). Operation results go back in before the next input.
    static func drive<State, Command, Output>(
        _ driver: PTPIPDriver<State, Command, Output>,
        link: PTPLink,
        mailbox: AsyncStream<PTPLinkInput<Command>>,
        initial: PTPLinkDriven<State>,
        emit: (Output) -> Void
    ) async -> PTPIPError? {
        var state = initial
        for await input in mailbox {
            var pending = [input]
            while !pending.isEmpty {
                for command in PTPLinkMachine.step(driver, peer: link.peer, pending.removeFirst()).runInPlace(&state) {
                    switch command {
                    case let .emit(output):
                        emit(output)
                    case let .run(operation, transactionID):
                        pending.append(await result(of: operation, transactionID: transactionID, on: link))
                    case let .fail(error):
                        return error
                    case .finish:
                        return nil
                    }
                }
            }
        }
        return nil
    }

    static func result<Command>(of operation: PTPIPOperation, transactionID: UInt32, on link: PTPLink) async -> PTPLinkInput<Command> {
        switch await link.run(operation, transactionID).firstResult() {
        case let .success(result): .completed(operation, result)
        case let .failure(error): .failed(.command, error)
        case .none: .failed(.command, .connectionLost("The operation ended without a response."))
        }
    }
}
