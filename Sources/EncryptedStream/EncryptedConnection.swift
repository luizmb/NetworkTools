// SPDX-License-Identifier: Apache-2.0

import FP
import ReactiveConcurrency
import TCP

/// The effects an encrypted stream needs, supplied at the application's boundary through `Reader`:
/// the cipher (from CalxCrypto, CryptoKit or swift-crypto).
public struct EncryptedStreamWorld: Sendable {
    /// ChaCha20-Poly1305.
    public let cipher: ChaChaPoly

    /// Creates a world.
    /// - Parameter cipher: ChaCha20-Poly1305.
    public init(cipher: ChaChaPoly) {
        self.cipher = cipher
    }
}

/// Why an encrypted connection failed.
public enum EncryptedConnectionError: Error, Sendable, Hashable {
    /// The underlying connection failed.
    case transport(TCPError)
    /// The encrypted stream broke (a frame failed authentication, was too long…).
    case stream(EncryptedStreamError)
}

/// A connection whose bytes are sealed in ``EncryptedFraming`` frames on the way out and opened
/// on the way in.
public struct EncryptedConnection: Sendable {
    /// Decrypted inbound bytes. Ending the subscription closes the connection.
    public let receive: Publisher<[UInt8], EncryptedConnectionError>
    /// Seals and writes bytes. Send one at a time (wait for each to complete before the next): the
    /// frames' counters follow the order the sends are made.
    public let send: @Sendable ([UInt8]) -> Publisher<Void, EncryptedConnectionError>
    /// Closes the connection.
    public let close: @Sendable () -> Publisher<Void, Never>

    /// The connection as a plain `TCPConnection`, for protocols written against one (RTSP…). A
    /// broken stream becomes `TCPError.connectionLost`, describing why.
    public var tcpConnection: TCPConnection {
        TCPConnection(
            receive: receive.mapError(Self.tcpError),
            send: { send($0).mapError(Self.tcpError) },
            close: close
        )
    }

    static func tcpError(_ error: EncryptedConnectionError) -> TCPError {
        switch error {
        case let .transport(error): error
        case let .stream(error): .connectionLost("encrypted stream: \(error)")
        }
    }
}

public extension TCPConnection {
    /// This connection with HomeKit's encrypted-stream framing, as AirPlay 2 switches to after
    /// pair-verify. Each direction's frame counter starts at 0.
    /// - Parameter keys: The two directions' keys.
    /// - Returns: The encrypted connection, waiting for its cipher.
    func encrypted(with keys: EncryptedStreamKeys) -> Reader<EncryptedStreamWorld, EncryptedConnection> {
        Reader { world in
            let sealer = Sealer(key: keys.sending, cipher: world.cipher)
            let start = (state: InboundFrames(counter: 0, buffer: []), opened: Result<[UInt8], EncryptedStreamError>.success([]))
            let open = { @Sendable (chunk: [UInt8]) in EncryptedFraming.open(chunk, key: keys.receiving, cipher: world.cipher) }
            return EncryptedConnection(
                receive: receive
                    .mapError(EncryptedConnectionError.transport)
                    .scan(start) { fold, chunk in
                        let (opened, state) = open(chunk).runStateful(fold.state)
                        return (state: state, opened: opened)
                    }
                    .flatMap(maxPublishers: 1) { fold in
                        Publisher<[UInt8], EncryptedConnectionError>.from(fold.opened.mapError(EncryptedConnectionError.stream))
                    }
                    .filter { !$0.isEmpty },
                send: { plaintext in
                    Publisher<[UInt8], EncryptedConnectionError>
                        .future { await sealer.seal(plaintext).mapError(EncryptedConnectionError.stream) }
                        .flatMap { send($0).mapError(EncryptedConnectionError.transport) }
                },
                close: close
            )
        }
    }
}

/// The sending counter. Sealing is pure; only the counter lives here, so sends made one after
/// another get consecutive frames.
private actor Sealer {
    private let key: [UInt8]
    private let cipher: ChaChaPoly
    private var counter: UInt64 = 0

    init(key: [UInt8], cipher: ChaChaPoly) {
        self.key = key
        self.cipher = cipher
    }

    func seal(_ plaintext: [UInt8]) -> Result<[UInt8], EncryptedStreamError> {
        let (sealed, next) = EncryptedFraming.seal(plaintext, key: key, cipher: cipher).runStateful(counter)
        counter = next
        return sealed
    }
}

extension Publisher {
    static func from(_ result: Result<Output, Failure>) -> Publisher<Output, Failure> {
        switch result {
        case let .success(value): .just(value)
        case let .failure(error): .fail(error)
        }
    }
}
