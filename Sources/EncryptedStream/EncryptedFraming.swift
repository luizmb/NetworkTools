// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// An AEAD cipher with a 32-byte key, 12-byte nonce and 16-byte tag (ChaCha20-Poly1305,
/// RFC 8439), injected so this library depends on no crypto package. Both functions are pure:
/// the same inputs always give the same output.
public struct ChaChaPoly: Sendable {
    /// Encrypts `plaintext`, authenticating it and `aad`; returns the ciphertext followed by the tag.
    public let seal: @Sendable (_ key: [UInt8], _ nonce: [UInt8], _ aad: [UInt8], _ plaintext: [UInt8]) -> Result<[UInt8], AEADError>
    /// Checks and decrypts a ciphertext followed by its tag.
    public let open: @Sendable (_ key: [UInt8], _ nonce: [UInt8], _ aad: [UInt8], _ sealed: [UInt8]) -> Result<[UInt8], AEADError>

    /// Creates the cipher from its two functions.
    /// - Parameters:
    ///   - seal: Encrypts and authenticates.
    ///   - open: Checks and decrypts.
    public init(
        seal: @escaping @Sendable (_ key: [UInt8], _ nonce: [UInt8], _ aad: [UInt8], _ plaintext: [UInt8]) -> Result<[UInt8], AEADError>,
        open: @escaping @Sendable (_ key: [UInt8], _ nonce: [UInt8], _ aad: [UInt8], _ sealed: [UInt8]) -> Result<[UInt8], AEADError>
    ) {
        self.seal = seal
        self.open = open
    }
}

/// Why the injected cipher refused.
public enum AEADError: Error, Sendable, Hashable {
    /// The tag didn't match: wrong key or nonce, or the bytes were changed.
    case authenticationFailed
    /// The cipher failed for another reason, which the string describes.
    case failed(String)
}

/// Why an encrypted stream can't go on.
@Prisms([.prisms])
public enum EncryptedStreamError: Error, Sendable, Hashable {
    /// The cipher refused the frame with this counter.
    case cipher(AEADError, frame: UInt64)
    /// A frame's length field is larger than ``EncryptedFraming/maximumFrame``.
    case frameTooLong(Int)
    /// A direction's counter ran out (2⁶⁴ frames).
    case counterExhausted
}

/// The two directions' keys, from the pairing that set the stream up.
@Lenses(init: .public)
public struct EncryptedStreamKeys: Sendable, Hashable {
    /// Seals what this side sends.
    public let sending: [UInt8]
    /// Opens what this side receives.
    public let receiving: [UInt8]
}

/// What has arrived of the inbound stream: the next frame's counter and the bytes of an
/// incomplete frame.
@Lenses(init: .public)
public struct InboundFrames: Sendable, Hashable {
    /// The counter the next frame is opened with.
    public let counter: UInt64
    /// Bytes of a frame not yet complete.
    public let buffer: [UInt8]
}

/// HomeKit's encrypted-stream framing, as AirPlay 2 uses on its control connection after pairing:
/// each frame is a 2-byte little-endian length (also the AEAD's additional data), that many bytes
/// of ciphertext, and a 16-byte tag. Plaintext is cut into frames of at most ``maximumFrame``
/// bytes. Each direction counts its frames from 0, and the nonce is 4 zero bytes followed by the
/// counter in little-endian order.
///
/// Both directions are pure `Stateful` steps; the counter is their state.
public enum EncryptedFraming {
    /// The most plaintext one frame carries.
    public static let maximumFrame = 1_024
    /// The size of the tag after each frame's ciphertext.
    public static let tagSize = 16

    /// The 12-byte nonce for a frame counter.
    /// - Parameter counter: The frame's counter.
    /// - Returns: 4 zero bytes, then the counter, least significant byte first.
    public static func nonce(_ counter: UInt64) -> [UInt8] {
        [0, 0, 0, 0] + littleEndian(counter, size: 8)
    }

    /// Seals plaintext into frames, advancing the sending counter by one per frame.
    /// - Parameters:
    ///   - plaintext: The bytes to send; empty plaintext gives no frames.
    ///   - key: The sending key.
    ///   - cipher: The cipher.
    /// - Returns: The frames' bytes, threading the counter.
    public static func seal(
        _ plaintext: [UInt8],
        key: [UInt8],
        cipher: ChaChaPoly
    ) -> Stateful<UInt64, Result<[UInt8], EncryptedStreamError>> {
        Stateful { counter in
            stride(from: 0, to: plaintext.count, by: maximumFrame)
                .map { Array(plaintext[$0 ..< min($0 + maximumFrame, plaintext.count)]) }
                .reduce(Result<[UInt8], EncryptedStreamError>.success([])) { result, chunk in
                    result.flatMap { sealed in
                        guard counter < .max else { return .failure(.counterExhausted) }
                        let length = littleEndian(UInt64(chunk.count), size: 2)
                        let frame = cipher.seal(key, nonce(counter), length, chunk)
                            .map { length + $0 }
                            .mapError { EncryptedStreamError.cipher($0, frame: counter) }
                        counter += frame.isSuccess ? 1 : 0
                        return frame.map { sealed + $0 }
                    }
                }
        }
    }

    /// Opens every whole frame that has arrived, keeping a partial one for the next chunk.
    /// - Parameters:
    ///   - chunk: Bytes as they arrived.
    ///   - key: The receiving key.
    ///   - cipher: The cipher.
    /// - Returns: The plaintext of the frames completed, threading the inbound state.
    public static func open(
        _ chunk: [UInt8],
        key: [UInt8],
        cipher: ChaChaPoly
    ) -> Stateful<InboundFrames, Result<[UInt8], EncryptedStreamError>> {
        Stateful { state in
            var buffer = state.buffer + chunk
            var counter = state.counter
            var plaintext: [UInt8] = []
            while buffer.count >= 2 {
                let length = Int(buffer[0]) | Int(buffer[1]) << 8
                guard length <= maximumFrame else { return .failure(.frameTooLong(length)) }
                guard buffer.count >= 2 + length + tagSize else { break }
                guard counter < .max else { return .failure(.counterExhausted) }
                switch cipher.open(key, nonce(counter), Array(buffer[0 ..< 2]), Array(buffer[2 ..< 2 + length + tagSize])) {
                case let .success(opened):
                    plaintext += opened
                    buffer = Array(buffer.dropFirst(2 + length + tagSize))
                    counter += 1
                case let .failure(error):
                    return .failure(.cipher(error, frame: counter))
                }
            }
            state = InboundFrames(counter: counter, buffer: buffer)
            return .success(plaintext)
        }
    }

    static func littleEndian(_ value: UInt64, size: Int) -> [UInt8] {
        (0 ..< size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { true } else { false }
    }
}
