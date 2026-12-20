// SPDX-License-Identifier: Apache-2.0

import FP

/// What a driver hears: the caller's commands and the session's events.
public enum PTPIPDriverInput<Command: Sendable>: Sendable {
    case command(Command)
    /// The caller has no more commands.
    case commandsFinished
    case session(PTPIPSessionEvent)
}

/// What a driver decides.
public enum PTPIPDriverOutput<Output: Sendable>: Sendable {
    /// Queue an operation on the session.
    case run(PTPIPOperation)
    /// Report something to the caller.
    case emit(Output)
    /// No more operations: the session ends once the queued ones have run.
    case finish
}

/// A protocol on top of PTP/IP, as a pure state machine: it turns the caller's commands and the
/// session's events into operations and outputs. A vendor's flows (capture, then wait for the new
/// object, then download it) are drivers; they never see a socket.
///
/// The session runs the driver in the same fold as its own state, so an event can queue the next
/// operation without any feedback channel.
public struct PTPIPDriver<State: Sendable, Command: Sendable, Output: Sendable>: Sendable {
    public let initial: State
    public let step: @Sendable (PTPIPDriverInput<Command>) -> Stateful<State, [PTPIPDriverOutput<Output>]>

    public init(
        initial: State,
        step: @escaping @Sendable (PTPIPDriverInput<Command>) -> Stateful<State, [PTPIPDriverOutput<Output>]>
    ) {
        self.initial = initial
        self.step = step
    }
}

public extension PTPIPDriver where State == Void, Command == PTPIPOperation, Output == PTPIPSessionEvent {
    /// Runs each command as an operation and reports every session event.
    static let operations = PTPIPDriver(initial: ()) { input in
        Stateful { _ in
            switch input {
            case let .command(operation): [.run(operation)]
            case .commandsFinished: [.finish]
            case let .session(event): [.emit(event)]
            }
        }
    }
}

/// A session's state and its driver's, folded together.
public struct PTPIPDriven<DriverState: Sendable>: Sendable {
    public var session: PTPIPSessionState
    public var driver: DriverState

    public init(session: PTPIPSessionState, driver: DriverState) {
        self.session = session
        self.driver = driver
    }
}

/// What the driven runtime does: the session's commands, with the driver's outputs in place of session events.
public enum PTPIPDrivenCommand<Output: Sendable>: Sendable {
    case send(PTPIPChannel, [UInt8])
    case emit(Output)
    case fail(PTPIPError)
    case finish
}

/// Runs a driver over the session machine in one pure step.
public enum PTPIPDrivenMachine {
    /// One step: the input goes to the session or the driver, and everything each says to the other
    /// is delivered before the step ends.
    public static func step<State, Command, Output>(
        _ driver: PTPIPDriver<State, Command, Output>,
        _ input: Either<PTPIPDriverInput<Command>, PTPIPSessionInput>
    ) -> Stateful<PTPIPDriven<State>, [PTPIPDrivenCommand<Output>]> {
        Stateful { state in
            var pending = [input]
            var commands: [PTPIPDrivenCommand<Output>] = []
            // The session's last word (finish or fail) goes out after the driver has heard every event
            // that came before it; once the session has ended, nothing more is fed to it.
            var last: PTPIPDrivenCommand<Output>?
            while !pending.isEmpty {
                switch pending.removeFirst() {
                case let .left(driverInput):
                    for output in driver.step(driverInput).runInPlace(&state.driver) {
                        route(output, into: &pending, &commands)
                    }
                case let .right(sessionInput) where last == nil:
                    for command in PTPIPSessionMachine.step(sessionInput).runInPlace(&state.session) where last == nil {
                        last = route(command, into: &pending, &commands)
                    }
                case .right:
                    break
                }
            }
            return commands + (last.map { [$0] } ?? [])
        }
    }
}

extension PTPIPDrivenMachine {
    /// A driver's output: operations and finishing go to the session, outputs to the caller.
    static func route<Command, Output>(
        _ output: PTPIPDriverOutput<Output>,
        into pending: inout [Either<PTPIPDriverInput<Command>, PTPIPSessionInput>],
        _ commands: inout [PTPIPDrivenCommand<Output>]
    ) {
        switch output {
        case let .run(operation): pending.append(.right(.operation(operation)))
        case let .emit(value): commands.append(.emit(value))
        case .finish: pending.append(.right(.operationsFinished))
        }
    }

    /// A session command: sends go out, events go to the driver; the session's last word is returned.
    static func route<Command, Output>(
        _ command: PTPIPSessionCommand,
        into pending: inout [Either<PTPIPDriverInput<Command>, PTPIPSessionInput>],
        _ commands: inout [PTPIPDrivenCommand<Output>]
    ) -> PTPIPDrivenCommand<Output>? {
        switch command {
        case let .send(channel, bytes):
            commands.append(.send(channel, bytes))
            return nil
        case let .emit(event):
            pending.append(.left(.session(event)))
            return nil
        case let .fail(error):
            return .fail(error)
        case .finish:
            return .finish
        }
    }
}
