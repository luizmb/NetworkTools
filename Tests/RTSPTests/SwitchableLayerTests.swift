// SPDX-License-Identifier: Apache-2.0

import FP
import TCP
import Testing

/// Stands in for a cipher: outbound prefixes the key and a running counter; inbound strips the key,
/// failing on bytes without it.
private let tagging: @Sendable (UInt8) -> ByteStreamLayer<UInt8, TCPError> = { key in
    ByteStreamLayer(
        initial: 0,
        outbound: { bytes in
            Stateful { counter in
                defer { counter &+= 1 }
                return .success([key, counter] + bytes)
            }
        },
        inbound: { bytes in
            .pure(bytes.first == key ? .success(Array(bytes.dropFirst())) : .failure(.connectionLost("untagged")))
        }
    )
}

private let layer = ByteStreamLayer.switchable(tagging)

private func send(_ chunks: [[UInt8]], from state: SwitchableLayerState<UInt8, UInt8>) -> ([[UInt8]], SwitchableLayerState<UInt8, UInt8>) {
    chunks.reduce(([[UInt8]](), state)) { fold, chunk in
        let (result, next) = layer.outbound(chunk).runStateful(fold.1)
        return (fold.0 + [(try? result.get()) ?? []], next)
    }
}

@Suite struct SwitchableLayerTests {
    @Test func bytesPassThroughUntilSwitched() {
        let (sent, state) = send([[1, 2], [3]], from: layer.initial)
        #expect(sent == [[1, 2], [3]])
        #expect(state == .plain)
        #expect(layer.inbound([9, 9]).runStateful(state).0 == .success([9, 9]))
    }

    @Test func afterSwitchingBothDirectionsGoThroughTheInnerLayerWithItsState() {
        let switched = Stateful.switchOn(0xEE, using: tagging).runStateful(.plain).1
        #expect(switched == .switched(keys: 0xEE, state: 0))
        let (sent, state) = send([[1], [2]], from: switched)
        #expect(sent == [[0xEE, 0, 1], [0xEE, 1, 2]])
        #expect(state == .switched(keys: 0xEE, state: 2))
        #expect(layer.inbound([0xEE, 7]).runStateful(state).0 == .success([7]))
        #expect(layer.inbound([7]).runStateful(state).0 == .failure(.connectionLost("untagged")))
    }

    @Test func switchingAgainStartsTheNewLayerAfresh() {
        let used = send([[1], [2]], from: Stateful.switchOn(0xEE, using: tagging).runStateful(.plain).1).1
        let rekeyed = Stateful.switchOn(0xAA, using: tagging).runStateful(used).1
        #expect(rekeyed == .switched(keys: 0xAA, state: 0))
        #expect(send([[3]], from: rekeyed).0 == [[0xAA, 0, 3]])
    }
}
