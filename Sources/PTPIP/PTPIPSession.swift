// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import ReactiveConcurrency
import TCP

/// What a PTP/IP session needs from the outside world: only effects.
public struct PTPIPWorld: Sendable {
    /// Opens TCP connections.
    public let transport: TCPTransport
    /// Random numbers, read when a fresh client GUID is needed.
    public let entropy: Publisher<AnyRandomNumberGenerator, Never>

    public init(transport: TCPTransport, entropy: Publisher<AnyRandomNumberGenerator, Never>) {
        self.transport = transport
        self.entropy = entropy
    }
}

/// A PTP/IP entry point: a `Reader` over ``PTPIPWorld`` producing a `Publisher`.
public typealias PTPIP<Output: Sendable, Failure: Error> = Reader<PTPIPWorld, Publisher<Output, Failure>>

public extension PTPIP<PTPIPSessionEvent, PTPIPError> {
    /// Runs a PTP/IP session (CIPA DC-005) with a device: opens the command and event channels, does
    /// the handshake, then runs `operations` one at a time and reports their results and the device's events.
    ///
    /// Completes after `operations` finishes and every operation has run; cancelling closes both channels.
    /// - Parameters:
    ///   - endpoint: The device, usually on port ``ptpIPPort``.
    ///   - identity: Who this side is. Keep the GUID stable so the device recognises you; see
    ///     ``PTPIPIdentity/generate(name:)`` for a fresh one.
    ///   - operations: The operations to run, in order. Send `OpenSession` first.
    static func session(
        to endpoint: TCPEndpoint,
        identity: PTPIPIdentity,
        operations: Publisher<PTPIPOperation, Never>
    ) -> PTPIP<PTPIPSessionEvent, PTPIPError> {
        PTPIPDriver.operations.session(to: endpoint, identity: identity, commands: operations)
    }
}

public extension PTPIPDriver {
    /// Runs a PTP/IP session driven by this driver: the caller's `commands` and the session's events go
    /// to the driver, which decides the operations and what to report.
    ///
    /// Completes when the driver finishes and every operation has run; cancelling closes both channels.
    /// - Parameters:
    ///   - endpoint: The device, usually on port ``ptpIPPort``.
    ///   - identity: Who this side is.
    ///   - commands: What the caller asks for.
    func session(
        to endpoint: TCPEndpoint,
        identity: PTPIPIdentity,
        commands: Publisher<Command, Never>
    ) -> PTPIP<Output, PTPIPError> {
        Reader { world in
            world.transport.connect(endpoint)
                .mapError { PTPIPError.connection(.command, $0) }
                .flatMap(maxPublishers: 1) { command in
                    world.transport.connect(endpoint)
                        .mapError { PTPIPError.connection(.event, $0) }
                        .flatMap(maxPublishers: 1) { event in
                            PTPIPRuntime.run(
                                command: command,
                                event: event,
                                driver: self,
                                initial: PTPIPDriven(session: PTPIPSessionState(identity: identity), driver: initial),
                                commands: commands
                            )
                        }
                }
        }
    }
}

/// The effectful half of a session: two connections, a fold, and the commands it yields.
enum PTPIPRuntime {
    static func run<State, Command, Output>(
        command: TCPConnection,
        event: TCPConnection,
        driver: PTPIPDriver<State, Command, Output>,
        initial: PTPIPDriven<State>,
        commands: Publisher<Command, Never>
    ) -> Publisher<Output, PTPIPError> {
        typealias Input = Either<PTPIPDriverInput<Command>, PTPIPSessionInput>
        let inputs = Publisher<Input, Never>.just(.right(.start))
            .append(commands.map { Input.left(.command($0)) }.append(.left(.commandsFinished)))
            .merge(with: received(command, on: .command).map(Input.right))
            .merge(with: received(event, on: .event).map(Input.right))
        return inputs
            .scan((state: initial, commands: [PTPIPDrivenCommand<Output>]())) { fold, input in
                let (commands, state) = PTPIPDrivenMachine.step(driver, input).runStateful(fold.state)
                return (state: state, commands: commands)
            }
            .setFailureType(to: PTPIPError.self)
            .flatMap(maxPublishers: 1) { fold in perform(fold.commands, command: command, event: event) }
            .prefix { $0 != nil }
            .compactMap { $0 }
    }

    static func received(_ connection: TCPConnection, on channel: PTPIPChannel) -> Publisher<PTPIPSessionInput, Never> {
        connection.receive
            .map { PTPIPSessionInput.received(channel, $0) }
            .append(.closed(channel))
            .tryCatch { Publisher<PTPIPSessionInput, Never>.just(.failed(channel, $0)) }
    }

    /// Runs one step's commands in order. `nil` marks the end of the session.
    static func perform<Output>(
        _ commands: [PTPIPDrivenCommand<Output>],
        command: TCPConnection,
        event: TCPConnection
    ) -> Publisher<Output?, PTPIPError> {
        commands
            .map { step -> Publisher<Output?, PTPIPError> in
                switch step {
                case let .send(.command, bytes): command.send(bytes).mapError { .connection(.command, $0) }.flatMap { _ in .empty() }
                case let .send(.event, bytes): event.send(bytes).mapError { .connection(.event, $0) }.flatMap { _ in .empty() }
                case let .emit(output): .just(output)
                case let .fail(error): .fail(error)
                case .finish: event.close().append(command.close()).setFailureType(to: PTPIPError.self).collect().map { _ in nil }
                }
            }
            .reduce(Publisher<Output?, PTPIPError>.empty()) { $0.append($1) }
    }
}

public extension PTPIPIdentity {
    /// A fresh identity: a GUID drawn from the world's random numbers, and `name`.
    /// - Parameter name: The name the device shows.
    static func generate(name: String) -> PTPIP<PTPIPIdentity, Never> {
        Reader { world in
            world.entropy.first().map { random in
                PTPIPIdentity(guid: Gen<AnyRandomNumberGenerator, UUID>.uuid().runStateful(random).0, name: name)
            }
        }
    }
}
