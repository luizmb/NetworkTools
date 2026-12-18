// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import TCP

/// The effects an encrypted stream needs, supplied at the application's boundary through `Reader`:
/// the cipher (from CryptoKit, swift-crypto or another library; this package depends on none).
public struct EncryptedStreamWorld: Sendable {
    /// ChaCha20-Poly1305.
    public let cipher: ChaChaPoly

    /// Creates a world.
    /// - Parameter cipher: ChaCha20-Poly1305.
    public init(cipher: ChaChaPoly) {
        self.cipher = cipher
    }
}

/// Both directions' frame counters: the layer's whole state.
@Lenses(init: .public)
public struct EncryptedStreamState: Sendable, Hashable {
    /// The next outbound frame's counter.
    public var sending: UInt64 = 0
    /// The next inbound frame's counter, and bytes of a frame not yet complete.
    public var receiving: InboundFrames = .init(counter: 0, buffer: [])
}

public extension EncryptedFraming {
    /// HomeKit's encrypted-stream framing as a `ByteStreamLayer`, as AirPlay 2 switches to
    /// after pair-verify: writes are sealed, arriving bytes opened. Each direction's counter starts
    /// at 0 and lives in the layer's state, which the protocol running the connection keeps.
    /// - Parameter keys: The two directions' keys.
    /// - Returns: The layer, waiting for its cipher.
    static func layer(
        _ keys: EncryptedStreamKeys
    ) -> Reader<EncryptedStreamWorld, ByteStreamLayer<EncryptedStreamState, EncryptedStreamError>> {
        Reader { world in
            ByteStreamLayer(
                initial: EncryptedStreamState(),
                outbound: { bytes in EncryptedStreamState.lens.sending.zoom(seal(bytes, key: keys.sending, cipher: world.cipher)) },
                inbound: { bytes in EncryptedStreamState.lens.receiving.zoom(open(bytes, key: keys.receiving, cipher: world.cipher)) }
            )
        }
    }
}

public extension EncryptedStreamError {
    /// The error as a `TCPError`, for protocols whose layer fails with one (RTSP…): a broken
    /// stream is a lost connection, saying why.
    var tcpError: TCPError {
        .connectionLost("encrypted stream: \(self)")
    }
}
