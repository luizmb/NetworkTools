# ``EncryptedStream``

HomeKit's encrypted-stream framing, as AirPlay 2 uses on its control connection after pairing.
The framing is pure; the cipher is injected. Every platform.

## Overview

After pair-verify, both directions of the connection are sealed with ChaCha20-Poly1305, each with
its own key and frame counter. ``EncryptedFraming`` is the format, as two pure `Stateful` steps
whose state is the counter:

- **Frames:** a 2-byte little-endian length, that many bytes of ciphertext, and a 16-byte tag.
  The length bytes are also the AEAD's additional data.
- **Size:** plaintext is cut into frames of at most ``EncryptedFraming/maximumFrame`` (1,024) bytes.
- **Nonce:** 4 zero bytes and the frame counter, least significant byte first, counting from 0
  in each direction.

``ChaChaPoly`` is the cipher, as a pair of pure functions supplied at the application's boundary
(CalxCrypto, CryptoKit or swift-crypto), so this library depends on no crypto package.

```swift
let world = EncryptedStreamWorld(cipher: ChaChaPoly(seal: calxSeal, open: calxOpen))
let secure = connection.encrypted(with: EncryptedStreamKeys(sending: writeKey, receiving: readKey)).runReader(world)

secure.send(bytes)                 // sealed into frames
secure.receive                     // frames opened; a failed tag ends the stream
secure.tcpConnection               // the same, for protocols written against TCPConnection
```

Sends must be made one at a time, waiting for each before the next: frame counters follow the
order sends are made.

## Topics

- ``EncryptedFraming``
- ``ChaChaPoly``
- ``EncryptedStreamKeys``
- ``InboundFrames``
- ``EncryptedStreamWorld``
- ``EncryptedConnection``
- ``EncryptedStreamError``
- ``EncryptedConnectionError``
- ``AEADError``
