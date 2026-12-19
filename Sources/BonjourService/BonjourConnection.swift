// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import ReactiveConcurrency

/// A TCP connection accepted by ``bonjourListenerStream(serviceType:serviceName:port:txt:until:)``,
/// the same value on every platform.
///
/// It is a plain value of three operations, like `TCPConnection`: nothing in it holds state, and
/// copying it doesn't copy the connection. The connection closes when the `receive` subscription
/// ends, or when the publisher from `close` runs.
///
/// ```swift
/// case let .newConnection(connection):
///     connection.receive
///         .flatMap { connection.send($0) } // echo
///         .sink(...)
/// ```
public struct BonjourConnection: Sendable {
    /// Inbound bytes. Subscribe once; ending the subscription closes the connection.
    public let receive: Publisher<Data, Error>

    /// Writes bytes, completing once they are handed to the network.
    public let send: @Sendable (Data) -> Publisher<Void, Error>

    /// Closes the connection when run.
    public let close: @Sendable () -> Publisher<Void, Never>

    /// Creates a connection from its operations.
    /// - Parameters:
    ///   - receive: Inbound bytes.
    ///   - send: Writes bytes.
    ///   - close: Closes the connection.
    public init(
        receive: Publisher<Data, Error>,
        send: @escaping @Sendable (Data) -> Publisher<Void, Error>,
        close: @escaping @Sendable () -> Publisher<Void, Never>
    ) {
        self.receive = receive
        self.send = send
        self.close = close
    }
}
