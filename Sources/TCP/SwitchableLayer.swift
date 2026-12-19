// SPDX-License-Identifier: Apache-2.0

import FP

/// The state of a ``ByteStreamLayer/switchable(_:)`` layer: passing bytes through until switched,
/// then the inner layer's state alongside the keys it was built from.
public enum SwitchableLayerState<Keys: Sendable, Inner: Sendable>: Sendable {
    /// Not switched yet: bytes pass through unchanged.
    case plain
    /// Switched: bytes go through the layer built from `keys`, whose state is `state`.
    case switched(keys: Keys, state: Inner)
}

extension SwitchableLayerState: Equatable where Keys: Equatable, Inner: Equatable {}
extension SwitchableLayerState: Hashable where Keys: Hashable, Inner: Hashable {}

public extension ByteStreamLayer {
    /// A layer that starts plain and, once `Stateful.switchOn(_:using:)` runs, sends
    /// every later byte through the layer `make` builds from the keys. AirPlay 2 uses this: RTSP
    /// starts in plaintext and turns on `EncryptedFraming` once `/pair-verify` has given the keys.
    ///
    /// ```swift
    /// let encrypted: @Sendable (EncryptedStreamKeys) -> ByteStreamLayer<EncryptedStreamState, TCPError> = { keys in
    ///     EncryptedFraming.layer(keys).runReader(world).mapError { $0.tcpError }
    /// }
    /// let layer = ByteStreamLayer.switchable(encrypted)
    /// ```
    ///
    /// Switching is a step over the layer's state, so whatever drives the layer decides when it
    /// happens relative to the bytes: `Stateful.switchOn(_:using:)` between the last
    /// plaintext message and the first encrypted one.
    /// - Parameter make: Builds the layer to switch to from its keys.
    /// - Returns: The layer, starting plain.
    static func switchable<Keys, Inner>(
        _ make: @escaping @Sendable (Keys) -> ByteStreamLayer<Inner, Failure>
    ) -> ByteStreamLayer<SwitchableLayerState<Keys, Inner>, Failure> where State == SwitchableLayerState<Keys, Inner> {
        ByteStreamLayer(
            initial: .plain,
            outbound: { bytes in SwitchableLayerState.through(make, bytes, \.outbound) },
            inbound: { bytes in SwitchableLayerState.through(make, bytes, \.inbound) }
        )
    }
}

public extension Stateful where A == Void {
    /// Switches a ``ByteStreamLayer/switchable(_:)`` layer to the layer built from `keys`, starting
    /// from its initial state. Switching again (re-keying) starts the new layer afresh.
    /// - Parameters:
    ///   - keys: The keys the next layer is built from.
    ///   - make: The same builder the layer was made with.
    /// - Returns: The step over the layer's state.
    static func switchOn<Keys, Inner, Failure>(
        _ keys: Keys,
        using make: @escaping @Sendable (Keys) -> ByteStreamLayer<Inner, Failure>
    ) -> Stateful<SwitchableLayerState<Keys, Inner>, Void> where S == SwitchableLayerState<Keys, Inner> {
        .put(.switched(keys: keys, state: make(keys).initial))
    }
}

public extension SwitchableLayerState {
    /// Whether the layer has switched.
    var isSwitched: Bool {
        if case .switched = self { true } else { false }
    }
}

extension SwitchableLayerState {
    /// Runs one direction: unchanged while plain, else through the switched layer with its state.
    static func through<Failure>(
        _ make: @escaping @Sendable (Keys) -> ByteStreamLayer<Inner, Failure>,
        _ bytes: [UInt8],
        _ direction: KeyPath<ByteStreamLayer<Inner, Failure>, @Sendable ([UInt8]) -> Stateful<Inner, Result<[UInt8], Failure>>>
    ) -> Stateful<SwitchableLayerState, Result<[UInt8], Failure>> {
        Stateful { state in
            switch state {
            case .plain:
                return .success(bytes)
            case let .switched(keys, inner):
                let (result, next) = make(keys)[keyPath: direction](bytes).runStateful(inner)
                state = .switched(keys: keys, state: next)
                return result
            }
        }
    }
}
