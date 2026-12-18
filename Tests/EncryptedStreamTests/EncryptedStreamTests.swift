// SPDX-License-Identifier: Apache-2.0

import EncryptedStream
import FP
import TCP
import Testing
#if canImport(CryptoKit)
import CryptoKit
import Foundation
#endif

/// A see-through cipher: the "ciphertext" is the plaintext, and the tag is the nonce and the
/// additional data it was given, so frames show what the framing passed in.
private let transparent = ChaChaPoly(
    seal: { _, nonce, aad, plaintext in .success(plaintext + nonce + aad + [0, 0]) },
    open: { _, nonce, aad, sealed in
        let tag = Array(sealed.suffix(16))
        return tag == nonce + aad + [0, 0] ? .success(Array(sealed.dropLast(16))) : .failure(.authenticationFailed)
    }
)

private func hex(_ text: String) -> [UInt8] {
    stride(from: 0, to: text.count, by: 2).compactMap { index in
        let start = text.index(text.startIndex, offsetBy: index)
        return UInt8(text[start ..< text.index(start, offsetBy: 2)], radix: 16)
    }
}

@Suite struct EncryptedFramingTests {
    @Test func theNonceIsFourZeroBytesAndTheCounterLittleEndian() {
        // RFC 8439 appendix A.5 uses this 12-byte nonce.
        #expect(EncryptedFraming.nonce(0x0807_0605_0403_0201) == hex("000000000102030405060708"))
        #expect(EncryptedFraming.nonce(0) == [UInt8](repeating: 0, count: 12))
    }

    @Test func aFrameIsTheLengthCiphertextAndTagWithTheLengthAsAdditionalData() {
        let (sealed, counter) = EncryptedFraming.seal([0xAA, 0xBB, 0xCC], key: [], cipher: transparent).runStateful(5)
        #expect(sealed == .success([0x03, 0x00] + [0xAA, 0xBB, 0xCC] + EncryptedFraming.nonce(5) + [0x03, 0x00, 0, 0]))
        #expect(counter == 6)
    }

    @Test func plaintextIsCutInto1024ByteFramesWithConsecutiveCounters() throws {
        let plaintext = (0 ..< 2_500).map { UInt8(truncatingIfNeeded: $0) }
        let (sealed, counter) = EncryptedFraming.seal(plaintext, key: [], cipher: transparent).runStateful(0)
        let bytes = try sealed.get()
        #expect(counter == 3)
        #expect(bytes.count == 2_500 + 3 * (2 + 16))
        #expect(Array(bytes[0 ..< 2]) == [0x00, 0x04])
        #expect(Array(bytes[1_042 ..< 1_044]) == [0x00, 0x04])
        #expect(Array(bytes[2_084 ..< 2_086]) == [0xC4, 0x01])
        #expect(Array(bytes[1_044 + 1_024 ..< 1_044 + 1_024 + 12]) == EncryptedFraming.nonce(1))
    }

    @Test func emptyPlaintextSendsNothing() {
        let (sealed, counter) = EncryptedFraming.seal([], key: [], cipher: transparent).runStateful(0)
        #expect(sealed == .success([]))
        #expect(counter == 0)
    }

    @Test func framesOpenAcrossAnyChunking() throws {
        let plaintext = (0 ..< 3_000).map { UInt8(truncatingIfNeeded: $0 * 7) }
        let sealed = try EncryptedFraming.seal(plaintext, key: [], cipher: transparent).runStateful(0).0.get()
        for size in [1, 2, 17, 1_000, 5_000] {
            let chunks = stride(from: 0, to: sealed.count, by: size).map { Array(sealed[$0 ..< min($0 + size, sealed.count)]) }
            let (opened, state) = chunks.reduce((
                Result<[UInt8], EncryptedStreamError>.success([]),
                InboundFrames(counter: 0, buffer: [])
            )) { fold, chunk in
                let (more, state) = EncryptedFraming.open(chunk, key: [], cipher: transparent).runStateful(fold.1)
                return (fold.0.flatMap { all in more.map { all + $0 } }, state)
            }
            #expect(opened == .success(plaintext))
            #expect(state == InboundFrames(counter: 3, buffer: []))
        }
    }

    @Test func aFrameFromTheWrongCounterFailsAuthentication() throws {
        let sealed = try EncryptedFraming.seal([1, 2, 3], key: [], cipher: transparent).runStateful(0).0.get()
        let (opened, _) = EncryptedFraming.open(sealed, key: [], cipher: transparent).runStateful(InboundFrames(counter: 1, buffer: []))
        #expect(opened == .failure(.cipher(.authenticationFailed, frame: 1)))
    }

    @Test func anOverlongLengthIsRejected() {
        let start = InboundFrames(counter: 0, buffer: [])
        let (opened, _) = EncryptedFraming.open([0x01, 0x04, 0, 0], key: [], cipher: transparent).runStateful(start)
        #expect(opened == .failure(.frameTooLong(1_025)))
    }

    @Test func anExhaustedCounterStops() {
        let (sealed, _) = EncryptedFraming.seal([1], key: [], cipher: transparent).runStateful(.max)
        #expect(sealed == .failure(.counterExhausted))
    }
}

@Suite struct EncryptedStreamLayerTests {
    private let world = EncryptedStreamWorld(cipher: transparent)

    /// Runs `writes` through one side's layer and the bytes, cut into `chunk`-sized pieces, through
    /// the other side's.
    private func roundTrip(_ writes: [[UInt8]], chunk: Int) -> Result<[UInt8], EncryptedStreamError> {
        let sender = EncryptedFraming.layer(EncryptedStreamKeys(sending: [1], receiving: [2])).runReader(world)
        let receiver = EncryptedFraming.layer(EncryptedStreamKeys(sending: [2], receiving: [1])).runReader(world)
        let wire = writes.reduce((bytes: Result<[UInt8], EncryptedStreamError>.success([]), state: sender.initial)) { fold, write in
            let (sealed, state) = sender.outbound(write).runStateful(fold.state)
            return (fold.bytes.flatMap { bytes in sealed.map { bytes + $0 } }, state)
        }.bytes
        return wire.flatMap { bytes in
            stride(from: 0, to: bytes.count, by: chunk)
                .map { Array(bytes[$0 ..< min($0 + chunk, bytes.count)]) }
                .reduce((opened: Result<[UInt8], EncryptedStreamError>.success([]), state: receiver.initial)) { fold, piece in
                    let (opened, state) = receiver.inbound(piece).runStateful(fold.state)
                    return (fold.opened.flatMap { done in opened.map { done + $0 } }, state)
                }.opened
        }
    }

    @Test func writesArriveInOrderAcrossAnyChunking() {
        let message = (0 ..< 1_500).map { UInt8(truncatingIfNeeded: $0) }
        for chunk in [1, 7, 1_024, 5_000] {
            #expect(roundTrip([message, [7, 8, 9]], chunk: chunk) == .success(message + [7, 8, 9]))
        }
    }

    @Test func theLayerCountsFramesAcrossWrites() {
        let layer = EncryptedFraming.layer(EncryptedStreamKeys(sending: [], receiving: [])).runReader(world)
        let (_, state) = (layer.outbound([1]) *> layer.outbound([UInt8](repeating: 0, count: 1_025))).runStateful(layer.initial)
        #expect(state.sending == 3)
        #expect(state.receiving == InboundFrames(counter: 0, buffer: []))
    }

    @Test func aBrokenStreamFailsAndReadsAsALostConnection() {
        let layer = EncryptedFraming.layer(EncryptedStreamKeys(sending: [], receiving: [])).runReader(world)
        let opened = layer.inbound([0x05, 0x00] + [UInt8](repeating: 0, count: 21)).eval(layer.initial)
        #expect(opened == .failure(.cipher(.authenticationFailed, frame: 0)))
        #expect(layer.mapError(\.tcpError).inbound([0x05, 0x00] + [UInt8](repeating: 0, count: 21)).eval(layer.initial)
            == .failure(.connectionLost("encrypted stream: cipher(EncryptedStream.AEADError.authenticationFailed, frame: 0)")))
    }
}

#if canImport(CryptoKit)
/// ChaCha20-Poly1305 from CryptoKit, in the shape the framing takes.
private let cryptoKit = ChaChaPoly(
    seal: { key, nonce, aad, plaintext in
        Result {
            try CryptoKit.ChaChaPoly.seal(
                plaintext,
                using: SymmetricKey(data: key),
                nonce: CryptoKit.ChaChaPoly.Nonce(data: nonce),
                authenticating: aad
            )
        }
        .map { Array($0.ciphertext) + Array($0.tag) }
        .mapError { .failed(String(describing: $0)) }
    },
    open: { key, nonce, aad, sealed in
        Result {
            let box = try CryptoKit.ChaChaPoly.SealedBox(
                nonce: CryptoKit.ChaChaPoly.Nonce(data: nonce),
                ciphertext: sealed.dropLast(16),
                tag: sealed.suffix(16)
            )
            return try Array(CryptoKit.ChaChaPoly.open(box, using: SymmetricKey(data: key), authenticating: aad))
        }
        .mapError { _ in .authenticationFailed }
    }
)

@Suite struct ChaChaPolyKnownVectorTests {
    /// RFC 8439 §2.8.2.
    @Test func theAdapterMatchesTheRFCsAEADVector() {
        let key = hex("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f")
        let nonce = hex("070000004041424344454647")
        let aad = hex("50515253c0c1c2c3c4c5c6c7")
        let text = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
        let plaintext = Array(text.utf8)
        let expected = hex(
            "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b"
                + "1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc"
                + "3ff4def08e4b7a9de576d26586cec64b6116"
                + "1ae10b594f09e26a7e902ecbd0600691"
        )
        #expect(cryptoKit.seal(key, nonce, aad, plaintext) == .success(expected))
        #expect(cryptoKit.open(key, nonce, aad, expected) == .success(plaintext))
    }

    @Test func realFramesRoundTripAndTamperingIsCaught() throws {
        let key = [UInt8](repeating: 0x42, count: 32)
        let plaintext = (0 ..< 2_100).map { UInt8(truncatingIfNeeded: $0) }
        let sealed = try EncryptedFraming.seal(plaintext, key: key, cipher: cryptoKit).runStateful(0).0.get()
        #expect(EncryptedFraming.open(sealed, key: key, cipher: cryptoKit).runStateful(InboundFrames(counter: 0, buffer: []))
            .0 == .success(plaintext))
        var tampered = sealed
        tampered[10] ^= 0x01
        #expect(EncryptedFraming.open(tampered, key: key, cipher: cryptoKit).runStateful(InboundFrames(counter: 0, buffer: [])).0
            == .failure(.cipher(.authenticationFailed, frame: 0)))
    }
}
#endif
