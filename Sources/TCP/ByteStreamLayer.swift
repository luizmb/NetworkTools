// SPDX-License-Identifier: Apache-2.0

import FP

/// A pure transformation of a connection's bytes in both directions, with its own state: framing,
/// encryption, compression. Protocols that run a connection through a `scan` (RTSP…) keep the
/// layer's state next to their own, so a layer never needs a reference type to remember anything
/// between writes, and outbound bytes are transformed in the order they are written.
public struct ByteStreamLayer<State: Sendable, Failure: Error>: Sendable {
    /// The state before the first byte.
    public let initial: State
    /// Transforms bytes about to be written.
    public let outbound: @Sendable ([UInt8]) -> Stateful<State, Result<[UInt8], Failure>>
    /// Transforms bytes as they arrive; may hold some back until a frame is complete.
    public let inbound: @Sendable ([UInt8]) -> Stateful<State, Result<[UInt8], Failure>>

    /// Creates a layer.
    /// - Parameters:
    ///   - initial: The state before the first byte.
    ///   - outbound: Transforms bytes about to be written.
    ///   - inbound: Transforms bytes as they arrive.
    public init(
        initial: State,
        outbound: @escaping @Sendable ([UInt8]) -> Stateful<State, Result<[UInt8], Failure>>,
        inbound: @escaping @Sendable ([UInt8]) -> Stateful<State, Result<[UInt8], Failure>>
    ) {
        self.initial = initial
        self.outbound = outbound
        self.inbound = inbound
    }

    /// The same layer with its errors transformed.
    public func mapError<NewFailure: Error>(
        _ transform: @escaping @Sendable (Failure) -> NewFailure
    ) -> ByteStreamLayer<State, NewFailure> {
        ByteStreamLayer<State, NewFailure>(
            initial: initial,
            outbound: { bytes in outbound(bytes).map { $0.mapError(transform) } },
            inbound: { bytes in inbound(bytes).map { $0.mapError(transform) } }
        )
    }
}

/// The state of a layer that has none.
public struct NoLayerState: Sendable, Hashable {
    public init() {}
}

public extension ByteStreamLayer where State == NoLayerState {
    /// Bytes as they are.
    static var plain: ByteStreamLayer<NoLayerState, Failure> {
        ByteStreamLayer(initial: NoLayerState(), outbound: { .pure(.success($0)) }, inbound: { .pure(.success($0)) })
    }
}
